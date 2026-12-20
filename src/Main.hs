-----------------------------------------------------------------------------
{-# LANGUAGE StaticPointers #-}
-----------------------------------------------------------------------------
-- | Pulse: a desktop system monitor written in miso and hosted by Lynxtron.
--
-- This is the Lynx card. It owns all of the state and draws all of the UI;
-- the Node main process in @desktop/@ only samples the machine and owns the
-- window, tray and menus.
module Main (main) where
-----------------------------------------------------------------------------
import Miso
import Miso.Native
-----------------------------------------------------------------------------
import Pulse.Types (Action, Model, initialModel)
import Pulse.Update (subscriptions, updateModel)
import Pulse.View (viewModel)
-----------------------------------------------------------------------------
main :: IO ()
main = native (nativeEvents <> nativeXEvents) (static (mountStatic pulse))
-----------------------------------------------------------------------------
pulse :: Component () () Model Action
pulse = (component initialModel updateModel viewModel) { subs = subscriptions }
-----------------------------------------------------------------------------
