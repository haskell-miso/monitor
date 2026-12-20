-----------------------------------------------------------------------------
{-# LANGUAGE LambdaCase        #-}
{-# LANGUAGE OverloadedStrings #-}
-----------------------------------------------------------------------------
-- | State transitions, the subscriptions that feed them, and the calls into
-- the Node host.
--
-- The card talks to the main process (@desktop/main.js@) over
-- "Miso.Native.Lynxtron":
--
-- * @stats@ / @resize@ / @command@ global events arrive through 'nodeEventSub';
-- * @system-info@, @window-size@ and @kill@ are request\/reply ('invokeNode');
-- * @set-paused@ and @set-interval@ are fire-and-forget ('sendNode').
module Pulse.Update
  ( updateModel
  , subscriptions
  , visibleProcs
  , maxRows
  ) where
-----------------------------------------------------------------------------
import           Control.Concurrent (threadDelay)
import           Control.Monad (when)
import           Data.List (find, sortBy)
import           Data.Maybe (fromMaybe)
import           Data.Ord (comparing)
-----------------------------------------------------------------------------
import           Miso
import           Miso.JSON (object, (.=))
import           Miso.Native.Lynxtron (invokeNode, isLynxtron, nodeEventSub, sendNode)
import qualified Miso.String as MS
-----------------------------------------------------------------------------
import           Pulse.Types
-----------------------------------------------------------------------------
subscriptions :: [Sub Model Action]
subscriptions =
  [ bootSub
  , nodeEventSub "stats"   (either BridgeError GotSample)
  , nodeEventSub "resize"  (either BridgeError Resized)
  , nodeEventSub "command" (either BridgeError HostCommand)
  ]
-----------------------------------------------------------------------------
-- | Runs once at start-up. Subscriptions start on both Lynx threads; the
-- bridge only exists on the background one.
bootSub :: Sub Model Action
bootSub sink _ = do
  background <- onBTS
  when background (sink . HostDetected =<< isLynxtron)
-----------------------------------------------------------------------------
updateModel :: Action -> Effect () () Model Action
updateModel = \case
  HostDetected desktop -> do
    modify $ \m -> m { onDesktop = Just desktop }
    when desktop $ withSink $ \sink -> do
      invokeNode "system-info" (object []) (sink . either BridgeError GotInfo)
      invokeNode "window-size" (object []) (sink . either BridgeError Resized)

  GotInfo info ->
    modify $ \m -> m { sysInfo = Just info }

  GotSample s ->
    modify $ \m -> if paused m then m else record s m

  Resized size ->
    modify $ \m -> m { windowSize = size }

  HostCommand command -> case command of
    "sort-cpu"      -> updateModel (SortBy ByCpu)
    "sort-mem"      -> updateModel (SortBy ByMem)
    "sort-name"     -> updateModel (SortBy ByName)
    "sort-pid"      -> updateModel (SortBy ByPid)
    "toggle-pause"  -> updateModel TogglePause
    "interval-500"  -> updateModel (SetInterval 500)
    "interval-1000" -> updateModel (SetInterval 1000)
    "interval-2000" -> updateModel (SetInterval 2000)
    "interval-5000" -> updateModel (SetInterval 5000)
    _               -> pure ()

  BridgeError err ->
    showToast False err

  SortBy key ->
    modify $ \m ->
      if sortKey m == key
        then m { sortDesc = not (sortDesc m) }
        else m { sortKey = key, sortDesc = key == ByCpu || key == ByMem }

  SetFilter value ->
    modify $ \m -> m { filterText = value }

  Select p ->
    modify $ \m -> m { selectedPid = if selectedPid m == Just p then Nothing else Just p }

  AskKill ->
    modify $ \m -> m { pendingKill = selectedProc m }

  CancelKill ->
    modify $ \m -> m { pendingKill = Nothing }

  ConfirmKill -> do
    target <- gets pendingKill
    modify $ \m -> m { pendingKill = Nothing }
    case target of
      Nothing -> pure ()
      Just p -> withSink $ \sink ->
        invokeNode "kill" (object [ "pid" .= pid p ]) (sink . either BridgeError KillDone)

  KillDone reply -> do
    when (ok reply) $ modify $ \m -> m { selectedPid = Nothing }
    showToast (ok reply) (message reply)

  DismissToast n ->
    modify $ \m -> if fmap toastId (toast m) == Just n then m { toast = Nothing } else m

  TogglePause -> do
    next <- gets (not . paused)
    modify $ \m -> m { paused = next }
    io_ (sendNode "set-paused" next)

  SetInterval millis -> do
    modify $ \m -> m { intervalMs = millis }
    io_ (sendNode "set-interval" millis)
-----------------------------------------------------------------------------
-- | Show a message and take it down again a few seconds later, unless a
-- newer one has replaced it by then.
showToast :: Bool -> MisoString -> Effect () () Model Action
showToast good msg = do
  n <- gets ((+ 1) . toastSeq)
  modify $ \m -> m { toast = Just (Toast n good msg), toastSeq = n }
  io (threadDelay 3500000 >> pure (DismissToast n))
-----------------------------------------------------------------------------
-- | Fold a new sample into the model's histories.
record :: Sample -> Model -> Model
record s m = m
  { latest      = Just s
  , beat        = not (beat m)
  , cpuHistory  = push (cpuTotal s) (cpuHistory m)
  , coreHistory = zipWith push (cpuCores s) (coreHistory m ++ repeat [])
  , rxHistory   = push (fromMaybe 0 (netRx s)) (rxHistory m)
  , txHistory   = push (fromMaybe 0 (netTx s)) (txHistory m)
  , selectedPid = selectedPid m >>= \p -> if any ((== p) . pid) (procs s) then Just p else Nothing
  }
  where
    push x xs = take historyLength (x : xs)
-----------------------------------------------------------------------------
selectedProc :: Model -> Maybe Proc
selectedProc m = do
  p <- selectedPid m
  s <- latest m
  find ((== p) . pid) (procs s)
-----------------------------------------------------------------------------
-- | Rows drawn in the process table at most.
maxRows :: Int
maxRows = 60
-----------------------------------------------------------------------------
-- | The process table's rows: filtered by name or pid, sorted, and capped.
visibleProcs :: Model -> [Proc]
visibleProcs m = take maxRows (order (filter matches (maybe [] procs (latest m))))
  where
    needle = MS.toLower (MS.strip (filterText m))
    matches p =
      MS.null needle
        || needle `MS.isInfixOf` MS.toLower (pname p)
        || needle `MS.isInfixOf` ms (show (pid p))
    order = sortBy (if sortDesc m then flip cmp else cmp)
    cmp = case sortKey m of
      ByCpu  -> comparing pcpu <> comparing rss
      ByMem  -> comparing rss
      ByName -> comparing (MS.toLower . pname) <> comparing pid
      ByPid  -> comparing pid
-----------------------------------------------------------------------------
