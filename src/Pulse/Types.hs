-----------------------------------------------------------------------------
{-# LANGUAGE CPP                #-}
{-# LANGUAGE DeriveAnyClass     #-}
{-# LANGUAGE DeriveGeneric      #-}
{-# LANGUAGE DerivingStrategies #-}
{-# LANGUAGE OverloadedStrings  #-}
-----------------------------------------------------------------------------
-- | Model, actions and the wire types shared with the Node host.
--
-- 'SysInfo', 'Proc', 'Sample', 'WindowSize' and 'KillReply' are decoded by
-- their generic 'FromJSON' instances from what @desktop/sampler.js@ and
-- @desktop/main.js@ send, so their field names are the JSON keys: rename one
-- here and it must be renamed there too.
--
-- Everything also needs 'ToJSON': on Lynx the model and every action cross
-- between the background and main threads as JSON.
module Pulse.Types
  ( -- * From the host
    SysInfo (..)
  , Proc (..)
  , Sample (..)
  , WindowSize (..)
  , KillReply (..)
    -- * Model
  , Model (..)
  , SortKey (..)
  , Toast (..)
  , initialModel
  , historyLength
    -- * Actions
  , Action (..)
  ) where
-----------------------------------------------------------------------------
import GHC.Generics (Generic)
#ifdef __MHS__
import Miso.JSON (FromJSON (..), ToJSON (..), Object, Parser, Value, object, withObject, (.!=), (.:), (.:?), (.=))
import Miso.String (ms)
#else
import Miso.JSON (FromJSON, ToJSON)
#endif
import Miso.String (MisoString)
-----------------------------------------------------------------------------
-- | Facts about the machine that do not change while the app runs.
data SysInfo = SysInfo
  { hostname    :: MisoString
  , osPlatform  :: MisoString
  -- ^ Node's @process.platform@: @linux@, @darwin@ or @win32@
  , osArch      :: MisoString
  , cpuModel    :: MisoString
  , nodeVersion :: MisoString
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | One row of the process table.
data Proc = Proc
  { pid    :: Int
  , pname  :: MisoString
  , pcpu   :: Double
  -- ^ Percent of a single core, so a busy multi-threaded process exceeds 100
  , rss    :: Double
  -- ^ Resident memory in bytes ('Int' is 32 bits on the JS backend)
  , pstate :: MisoString
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | One reading of everything, pushed by the host on each tick.
data Sample = Sample
  { uptime    :: Double
  -- ^ Seconds
  , cpuTotal  :: Double
  -- ^ Percent, averaged over all cores
  , cpuCores  :: [Double]
  , loadAvg   :: [Double]
  , memTotal  :: Double
  , memUsed   :: Double
  , swapTotal :: Double
  , swapUsed  :: Double
  , netRx     :: Maybe Double
  -- ^ Bytes per second; 'Nothing' where the platform has no counter
  , netTx     :: Maybe Double
  , diskTotal :: Maybe Double
  , diskUsed  :: Maybe Double
  , procCount :: Int
  -- ^ Every process on the machine; 'procs' only carries the busiest
  , procs     :: [Proc]
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | Content size of the window in CSS pixels. The charts are drawn from
-- rotated views, which need real pixel geometry, so the host reports it.
data WindowSize = WindowSize
  { width  :: Double
  , height :: Double
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | The host's answer to a request to end a process.
data KillReply = KillReply
  { ok      :: Bool
  , message :: MisoString
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
data SortKey = ByCpu | ByMem | ByName | ByPid
  deriving stock (Eq, Show, Generic)
#ifndef __MHS__
  deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | A transient message at the bottom of the window.
data Toast = Toast
  { toastId   :: Int
  , toastGood :: Bool
  , toastText :: MisoString
  } deriving stock (Eq, Show, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
data Model = Model
  { onDesktop   :: Maybe Bool
  -- ^ 'Nothing' until we know whether a Lynxtron host is on the other side
  , sysInfo     :: Maybe SysInfo
  , latest      :: Maybe Sample
  , windowSize  :: WindowSize
  , cpuHistory  :: [Double]
  -- ^ Histories are newest first and capped at 'historyLength'
  , coreHistory :: [[Double]]
  , rxHistory   :: [Double]
  , txHistory   :: [Double]
  , sortKey     :: SortKey
  , sortDesc    :: Bool
  , filterText  :: MisoString
  , selectedPid :: Maybe Int
  , pendingKill :: Maybe Proc
  -- ^ The process named in the open confirmation dialog
  , toast       :: Maybe Toast
  , toastSeq    :: Int
  , beat        :: Bool
  -- ^ Flips with every sample; the live indicator pulses on it
  , paused      :: Bool
  , intervalMs  :: Int
  } deriving stock (Eq, Generic)
#ifndef __MHS__
    deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
-- | Samples kept per series: one minute at the default one-second interval.
historyLength :: Int
historyLength = 60
-----------------------------------------------------------------------------
initialModel :: Model
initialModel = Model
  { onDesktop   = Nothing
  , sysInfo     = Nothing
  , latest      = Nothing
  , windowSize  = WindowSize 1200 780
  , cpuHistory  = []
  , coreHistory = []
  , rxHistory   = []
  , txHistory   = []
  , sortKey     = ByCpu
  , sortDesc    = True
  , filterText  = ""
  , selectedPid = Nothing
  , pendingKill = Nothing
  , toast       = Nothing
  , toastSeq    = 0
  , beat        = False
  , paused      = False
  , intervalMs  = 1000
  }
-----------------------------------------------------------------------------
data Action
  = HostDetected Bool
  | GotInfo SysInfo
  | GotSample Sample
  | Resized WindowSize
  | HostCommand MisoString
  -- ^ A menu or tray item chosen in the main process
  | BridgeError MisoString
  | SortBy SortKey
  | SetFilter MisoString
  | Select Int
  | AskKill
  | CancelKill
  | ConfirmKill
  | KillDone KillReply
  | DismissToast Int
  | TogglePause
  | SetInterval Int
  deriving stock (Generic)
#ifndef __MHS__
  deriving anyclass (ToJSON, FromJSON)
#endif
-----------------------------------------------------------------------------
#ifdef __MHS__
-----------------------------------------------------------------------------
-- MicroHs has no Generic metadata, so the generic 'ToJSON' and 'FromJSON'
-- defaults do not work there. These are written out with the same keys (the
-- field names), so the host's messages decode the same way under both
-- compilers. The host never sends 'Model', 'Action', 'SortKey' or 'Toast',
-- so their encoding only has to round-trip: 'SortKey' is its constructor's
-- name, and 'Action' is an object with a @tag@ and, for a constructor with
-- a field, its @contents@.
-----------------------------------------------------------------------------
-- | A key that may be absent or @null@.
(.:~) :: FromJSON a => Object -> MisoString -> Parser (Maybe a)
o .:~ k = o .:? k .!= Nothing
-----------------------------------------------------------------------------
instance ToJSON SysInfo where
  toJSON s = object
    [ "hostname" .= hostname s, "osPlatform" .= osPlatform s, "osArch" .= osArch s
    , "cpuModel" .= cpuModel s, "nodeVersion" .= nodeVersion s ]
instance FromJSON SysInfo where
  parseJSON = withObject "SysInfo" $ \o -> SysInfo
    <$> o .: "hostname" <*> o .: "osPlatform" <*> o .: "osArch"
    <*> o .: "cpuModel" <*> o .: "nodeVersion"
-----------------------------------------------------------------------------
instance ToJSON Proc where
  toJSON p = object
    [ "pid" .= pid p, "pname" .= pname p, "pcpu" .= pcpu p, "rss" .= rss p
    , "pstate" .= pstate p ]
instance FromJSON Proc where
  parseJSON = withObject "Proc" $ \o -> Proc
    <$> o .: "pid" <*> o .: "pname" <*> o .: "pcpu" <*> o .: "rss" <*> o .: "pstate"
-----------------------------------------------------------------------------
instance ToJSON Sample where
  toJSON s = object
    [ "uptime" .= uptime s, "cpuTotal" .= cpuTotal s, "cpuCores" .= cpuCores s
    , "loadAvg" .= loadAvg s, "memTotal" .= memTotal s, "memUsed" .= memUsed s
    , "swapTotal" .= swapTotal s, "swapUsed" .= swapUsed s, "netRx" .= netRx s
    , "netTx" .= netTx s, "diskTotal" .= diskTotal s, "diskUsed" .= diskUsed s
    , "procCount" .= procCount s, "procs" .= procs s ]
instance FromJSON Sample where
  parseJSON = withObject "Sample" $ \o -> Sample
    <$> o .: "uptime" <*> o .: "cpuTotal" <*> o .: "cpuCores" <*> o .: "loadAvg"
    <*> o .: "memTotal" <*> o .: "memUsed" <*> o .: "swapTotal" <*> o .: "swapUsed"
    <*> o .:~ "netRx" <*> o .:~ "netTx" <*> o .:~ "diskTotal" <*> o .:~ "diskUsed"
    <*> o .: "procCount" <*> o .: "procs"
-----------------------------------------------------------------------------
instance ToJSON WindowSize where
  toJSON w = object [ "width" .= width w, "height" .= height w ]
instance FromJSON WindowSize where
  parseJSON = withObject "WindowSize" $ \o -> WindowSize <$> o .: "width" <*> o .: "height"
-----------------------------------------------------------------------------
instance ToJSON KillReply where
  toJSON k = object [ "ok" .= ok k, "message" .= message k ]
instance FromJSON KillReply where
  parseJSON = withObject "KillReply" $ \o -> KillReply <$> o .: "ok" <*> o .: "message"
-----------------------------------------------------------------------------
instance ToJSON SortKey where
  toJSON k = toJSON (ms (show k))
instance FromJSON SortKey where
  parseJSON v = do
    n <- parseJSON v
    case (n :: MisoString) of
      "ByCpu"  -> pure ByCpu
      "ByMem"  -> pure ByMem
      "ByName" -> pure ByName
      "ByPid"  -> pure ByPid
      _        -> fail ("unknown SortKey " <> show n)
-----------------------------------------------------------------------------
instance ToJSON Toast where
  toJSON t = object
    [ "toastId" .= toastId t, "toastGood" .= toastGood t, "toastText" .= toastText t ]
instance FromJSON Toast where
  parseJSON = withObject "Toast" $ \o -> Toast
    <$> o .: "toastId" <*> o .: "toastGood" <*> o .: "toastText"
-----------------------------------------------------------------------------
instance ToJSON Model where
  toJSON m = object
    [ "onDesktop" .= onDesktop m, "sysInfo" .= sysInfo m, "latest" .= latest m
    , "windowSize" .= windowSize m, "cpuHistory" .= cpuHistory m
    , "coreHistory" .= coreHistory m, "rxHistory" .= rxHistory m
    , "txHistory" .= txHistory m, "sortKey" .= sortKey m, "sortDesc" .= sortDesc m
    , "filterText" .= filterText m, "selectedPid" .= selectedPid m
    , "pendingKill" .= pendingKill m, "toast" .= toast m, "toastSeq" .= toastSeq m
    , "beat" .= beat m, "paused" .= paused m, "intervalMs" .= intervalMs m ]
instance FromJSON Model where
  parseJSON = withObject "Model" $ \o -> Model
    <$> o .:~ "onDesktop" <*> o .:~ "sysInfo" <*> o .:~ "latest" <*> o .: "windowSize"
    <*> o .: "cpuHistory" <*> o .: "coreHistory" <*> o .: "rxHistory" <*> o .: "txHistory"
    <*> o .: "sortKey" <*> o .: "sortDesc" <*> o .: "filterText" <*> o .:~ "selectedPid"
    <*> o .:~ "pendingKill" <*> o .:~ "toast" <*> o .: "toastSeq" <*> o .: "beat"
    <*> o .: "paused" <*> o .: "intervalMs"
-----------------------------------------------------------------------------
instance ToJSON Action where
  toJSON a = case a of
    HostDetected b -> with "HostDetected" b
    GotInfo i      -> with "GotInfo" i
    GotSample s    -> with "GotSample" s
    Resized w      -> with "Resized" w
    HostCommand c  -> with "HostCommand" c
    BridgeError e  -> with "BridgeError" e
    SortBy k       -> with "SortBy" k
    SetFilter t    -> with "SetFilter" t
    Select p       -> with "Select" p
    AskKill        -> bare "AskKill"
    CancelKill     -> bare "CancelKill"
    ConfirmKill    -> bare "ConfirmKill"
    KillDone r     -> with "KillDone" r
    DismissToast i -> with "DismissToast" i
    TogglePause    -> bare "TogglePause"
    SetInterval n  -> with "SetInterval" n
    where
      bare :: MisoString -> Value
      bare t = object [ "tag" .= t ]
      with :: ToJSON b => MisoString -> b -> Value
      with t x = object [ "tag" .= t, "contents" .= x ]
instance FromJSON Action where
  parseJSON = withObject "Action" $ \o -> do
    tag <- o .: "tag"
    let arg :: FromJSON b => (b -> Action) -> Parser Action
        arg f = f <$> o .: "contents"
    case (tag :: MisoString) of
      "HostDetected" -> arg HostDetected
      "GotInfo"      -> arg GotInfo
      "GotSample"    -> arg GotSample
      "Resized"      -> arg Resized
      "HostCommand"  -> arg HostCommand
      "BridgeError"  -> arg BridgeError
      "SortBy"       -> arg SortBy
      "SetFilter"    -> arg SetFilter
      "Select"       -> arg Select
      "AskKill"      -> pure AskKill
      "CancelKill"   -> pure CancelKill
      "ConfirmKill"  -> pure ConfirmKill
      "KillDone"     -> arg KillDone
      "DismissToast" -> arg DismissToast
      "TogglePause"  -> pure TogglePause
      "SetInterval"  -> arg SetInterval
      _              -> fail ("unknown Action " <> show tag)
-----------------------------------------------------------------------------
#endif
