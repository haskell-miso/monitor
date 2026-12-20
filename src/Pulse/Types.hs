-----------------------------------------------------------------------------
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
import Miso.JSON (FromJSON, ToJSON)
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
    deriving anyclass (ToJSON, FromJSON)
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
    deriving anyclass (ToJSON, FromJSON)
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
    deriving anyclass (ToJSON, FromJSON)
-----------------------------------------------------------------------------
-- | Content size of the window in CSS pixels. The charts are drawn from
-- rotated views, which need real pixel geometry, so the host reports it.
data WindowSize = WindowSize
  { width  :: Double
  , height :: Double
  } deriving stock (Eq, Show, Generic)
    deriving anyclass (ToJSON, FromJSON)
-----------------------------------------------------------------------------
-- | The host's answer to a request to end a process.
data KillReply = KillReply
  { ok      :: Bool
  , message :: MisoString
  } deriving stock (Eq, Show, Generic)
    deriving anyclass (ToJSON, FromJSON)
-----------------------------------------------------------------------------
data SortKey = ByCpu | ByMem | ByName | ByPid
  deriving stock (Eq, Show, Generic)
  deriving anyclass (ToJSON, FromJSON)
-----------------------------------------------------------------------------
-- | A transient message at the bottom of the window.
data Toast = Toast
  { toastId   :: Int
  , toastGood :: Bool
  , toastText :: MisoString
  } deriving stock (Eq, Show, Generic)
    deriving anyclass (ToJSON, FromJSON)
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
    deriving anyclass (ToJSON, FromJSON)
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
  deriving anyclass (ToJSON, FromJSON)
-----------------------------------------------------------------------------
