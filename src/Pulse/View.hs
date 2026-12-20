-----------------------------------------------------------------------------
{-# LANGUAGE OverloadedStrings #-}
-----------------------------------------------------------------------------
-- | The whole window, as a pure function of the model.
--
-- Layout is flexbox, with one exception: the charts need pixel sizes (see
-- "Pulse.Chart"), so card widths are worked out here from the window size the
-- host reports rather than left to the layout engine.
module Pulse.View
  ( viewModel
  ) where
-----------------------------------------------------------------------------
import           Data.Maybe (fromMaybe, isJust)
-----------------------------------------------------------------------------
import           Miso hiding (text_)
import           Miso.Native
import qualified Miso.Native.Element.ScrollView.Property as SP
import qualified Miso.Native.Element.View.Event as VE
import           Miso.Native.X.Element (input_, titleBarView_)
import qualified Miso.Native.X.Element.Input.Event as InE
import           Miso.Native.X.Element.Input.Property (placeholder_)
import           Miso.Native.X.Element.TitleBarView.Property (moveable_)
-----------------------------------------------------------------------------
import           Pulse.Chart
import           Pulse.Format
import           Pulse.Types
import           Pulse.Update (maxRows, visibleProcs)
-----------------------------------------------------------------------------
type V = View () () Model Action
type Css = [(MisoString, MisoString)]
-----------------------------------------------------------------------------
-- Palette

ink, muted, faint :: MisoString
ink   = "#e8ecf6"
muted = "#8491b0"
faint = "#566080"

cyan, violet, pink, green, amber, orange, red :: Rgb
cyan   = (34, 211, 238)
violet = (167, 139, 250)
pink   = (244, 114, 182)
green  = (52, 211, 153)
amber  = (251, 191, 36)
orange = (251, 146, 60)
red    = (248, 113, 113)

-- Named first, then what each desktop OS ships, so the app looks right with
-- or without the fonts installed.
uiFont, monoFont :: MisoString
uiFont   = "Inter, SF Pro Text, Segoe UI, Helvetica Neue"
monoFont = "JetBrains Mono, SF Mono, Menlo, Cascadia Mono, Consolas"
-----------------------------------------------------------------------------
-- Building blocks

row, col :: Css -> [V] -> V
row extra = view_ [ st ([ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "center" ] ++ extra) ]
col extra = view_ [ st ([ "display" =: "flex", "flex-direction" =: "column" ] ++ extra) ]

spacer :: V
spacer = view_ [ st [ "flex-grow" =: "1" ] ] []

-- | Text in the interface font.
label :: Css -> MisoString -> V
label extra s =
  text_ [ st ([ "font-family" =: uiFont, "font-size" =: "13px", "color" =: ink ] ++ extra) ] [ text s ]

-- | Text in the monospaced font, for figures that should not jiggle.
figure :: Css -> MisoString -> V
figure extra s =
  text_ [ st ([ "font-family" =: monoFont, "font-size" =: "12px", "color" =: ink ] ++ extra) ] [ text s ]

-- | A small capitals heading.
caption :: MisoString -> V
caption = label [ "font-size" =: "11px", "font-weight" =: "600", "letter-spacing" =: "1.4px", "color" =: muted ]

card :: Css -> [V] -> V
card extra =
  col
    ( [ "flex-shrink" =: "0", "padding" =: "16px", "border-radius" =: "16px"
      , "border" =: "1px solid rgba(255,255,255,0.07)"
      , "background-image" =: "linear-gradient(180deg, rgba(255,255,255,0.05), rgba(255,255,255,0.018))"
      ] ++ extra )

-- | A number with its unit set smaller beside it.
quantity :: MisoString -> Css -> (MisoString, MisoString) -> V
quantity size extra (n, u) =
  row [ "align-items" =: "flex-end" ]
    [ figure ([ "font-size" =: size, "font-weight" =: "600" ] ++ extra) n
    , figure [ "font-size" =: "11px", "color" =: muted, "margin-left" =: "4px", "margin-bottom" =: "1px" ] u
    ]
-----------------------------------------------------------------------------
-- Layout

gap, edge, cardPad :: Double
gap = 12
edge = 16
cardPad = 17   -- padding plus the 1px border

-- | Width available to the cards.
contentWidth :: Model -> Double
contentWidth m = max 900 (width (windowSize m)) - 2 * edge

memWidth, netWidth, diskWidth :: Double
memWidth = 224
netWidth = 304
diskWidth = 188

cpuWidth :: Model -> Double
cpuWidth m = max 280 (contentWidth m - memWidth - netWidth - diskWidth - 3 * gap)
-----------------------------------------------------------------------------
viewModel :: Model -> V
viewModel m =
  view_
    [ st [ "position" =: "relative", "display" =: "flex", "flex-direction" =: "column"
         , "width" =: "100%", "height" =: "100vh"
         , "background-image" =: "linear-gradient(165deg, #101729 0%, #090c16 55%, #07090f 100%)" ] ]
    ( [ titleBar m
      , col [ "flex-grow" =: "1", "padding-left" =: px edge, "padding-right" =: px edge, "overflow" =: "hidden" ]
          [ row [ "align-items" =: "stretch", "flex-shrink" =: "0" ]
              [ cpuCard m, memoryCard m, networkCard m, diskCard m ]
          , coresCard m
          , processCard m
          ]
      , statusBar m
      ]
      ++ [ hostMissing | onDesktop m == Just False ]
      ++ maybe [] (pure . killDialog) (pendingKill m)
      ++ maybe [] (pure . toastView) (toast m)
    )
-----------------------------------------------------------------------------
-- Title bar

titleBar :: Model -> V
titleBar m =
  row [ "flex-shrink" =: "0", "height" =: "52px", "width" =: "100%", "padding-right" =: px edge ]
    [ -- the draggable part of the window; the controls sit outside it
      titleBarView_
        [ moveable_ True
        , st [ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "center"
             , "flex-grow" =: "1", "height" =: "52px", "padding-left" =: px inset ] ]
        [ logo
        , label [ "font-size" =: "15px", "font-weight" =: "700", "margin-left" =: "10px" ] "Pulse"
        , label [ "font-size" =: "12px", "color" =: muted, "margin-left" =: "14px" ] hostLine
        ]
    , liveBadge (paused m) (isJust (latest m)) (beat m)
    , intervalControl (intervalMs m)
    , pauseButton (paused m)
    ]
  where
    -- leave room for the traffic lights, which macOS draws over the content
    inset = if fmap osPlatform (sysInfo m) == Just "darwin" then 86 else edge
    hostLine = case sysInfo m of
      Nothing -> "connecting\8230"
      Just i ->
        hostname i <> "  \183  " <> osPlatform i <> " " <> osArch i
          <> maybe "" (\s -> "  \183  up " <> duration (uptime s)) (latest m)

-- | Three bars on a gradient tile.
logo :: V
logo =
  row
    [ "width" =: "24px", "height" =: "24px", "border-radius" =: "7px", "justify-content" =: "center"
    , "background-image" =: "linear-gradient(135deg, #22d3ee, #a78bfa)"
    , "box-shadow" =: "0px 0px 14px 0px rgba(34,211,238,0.45)" ]
    [ view_ [ st [ "width" =: "3px", "height" =: px h, "border-radius" =: "1.5px", "margin-left" =: "1.5px"
                 , "margin-right" =: "1.5px", "background-color" =: "#0b0f1a" ] ] []
    | h <- [7, 13, 9 :: Double]
    ]

-- | The dot dims and brightens once per sample: a heartbeat driven by the
-- data. (A free-running CSS animation would redraw the window sixty times a
-- second for a monitor that changes once a second.)
liveBadge :: Bool -> Bool -> Bool -> V
liveBadge isPaused hasData tick =
  row [ "margin-right" =: "14px" ]
    [ view_
        [ st [ "width" =: "8px", "height" =: "8px", "border-radius" =: "4px", "background-color" =: rgb tint
             , "box-shadow" =: ("0px 0px 8px 1px " <> rgba tint 0.7)
             , "opacity" =: (if beating && tick then "0.35" else "1"), "transition" =: "opacity 0.45s ease" ] ]
        []
    , label [ "font-size" =: "11px", "font-weight" =: "600", "letter-spacing" =: "1.2px"
            , "margin-left" =: "8px", "color" =: rgb tint ] word
    ]
  where
    beating = hasData && not isPaused
    (tint, word)
      | isPaused = (amber, "PAUSED")
      | hasData = (green, "LIVE")
      | otherwise = ((132, 145, 176), "WAITING")

intervalControl :: Int -> V
intervalControl current =
  row [ "height" =: "30px", "padding" =: "3px", "border-radius" =: "10px", "margin-right" =: "10px"
      , "background-color" =: "rgba(255,255,255,0.05)", "border" =: "1px solid rgba(255,255,255,0.06)" ]
    [ view_
        [ VE.onTap (SetInterval millis)
        , st [ "display" =: "flex", "align-items" =: "center", "justify-content" =: "center"
             , "height" =: "22px", "width" =: "40px", "border-radius" =: "7px"
             , "background-color" =: (if active then "rgba(255,255,255,0.13)" else "rgba(255,255,255,0)") ] ]
        [ figure [ "font-size" =: "11px", "color" =: (if active then ink else muted) ] name ]
    | (millis, name) <- [ (500, "0.5s"), (1000, "1s"), (2000, "2s"), (5000, "5s") ]
    , let active = millis == current
    ]

pauseButton :: Bool -> V
pauseButton isPaused =
  view_
    [ VE.onTap TogglePause
    , st [ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "center", "justify-content" =: "center"
         , "height" =: "30px", "width" =: "92px", "border-radius" =: "10px"
         , "background-color" =: (if isPaused then rgba amber 0.16 else "rgba(255,255,255,0.05)")
         , "border" =: ("1px solid " <> (if isPaused then rgba amber 0.45 else "rgba(255,255,255,0.06)")) ] ]
    [ if isPaused
        then label [ "font-size" =: "10px", "color" =: rgb amber, "margin-right" =: "7px" ] "\9654"
        else row [ "margin-right" =: "7px" ] [ bar, bar ]
    , label [ "font-size" =: "12px", "font-weight" =: "600", "color" =: (if isPaused then rgb amber else ink) ]
        (if isPaused then "Resume" else "Pause")
    ]
  where
    bar = view_ [ st [ "width" =: "3px", "height" =: "10px", "border-radius" =: "1px", "margin-right" =: "2px"
                     , "background-color" =: ink ] ] []
-----------------------------------------------------------------------------
-- CPU

cpuCard :: Model -> V
cpuCard m =
  card [ "width" =: px (cpuWidth m), "margin-right" =: px gap ]
    [ row []
        [ caption "CPU"
        , spacer
        , text_
            [ textProp "text-maxline" "1"
            , st [ "font-family" =: uiFont, "font-size" =: "11px", "color" =: faint, "text-overflow" =: "ellipsis"
                 , "text-align" =: "right", "max-width" =: px (chartW - 60) ] ]
            [ text (maybe "" cpuModel (sysInfo m)) ]
        ]
    , row [ "align-items" =: "flex-end", "margin-top" =: "6px", "height" =: "50px" ]
        [ label [ "font-size" =: "46px", "font-weight" =: "700", "line-height" =: "50px", "letter-spacing" =: "-1.5px" ]
            (maybe "\8211" (fixed 0 . cpuTotal) (latest m))
        , label [ "font-size" =: "18px", "font-weight" =: "600", "color" =: rgb cyan, "margin-left" =: "4px"
                , "margin-bottom" =: "7px" ] "%"
        , spacer
        , col [ "align-items" =: "flex-end", "margin-bottom" =: "6px" ]
            [ caption "LOAD"
            , row [ "margin-top" =: "4px" ]
                [ figure [ "font-size" =: "12px", "margin-left" =: "10px", "color" =: tint ] (fixed 2 v)
                | (v, tint) <- zip (maybe [0, 0, 0] loadAvg (latest m)) [ ink, muted, faint ]
                ]
            ]
        ]
    , view_ [ st [ "margin-top" =: "10px" ] ]
        [ lineChart chartW 84 100 historyLength [ Series cyan (cpuHistory m) True True ] ]
    ]
  where
    chartW = cpuWidth m - 2 * cardPad
-----------------------------------------------------------------------------
-- Memory and disk

memoryCard :: Model -> V
memoryCard m =
  gaugeCard memWidth "MEMORY" violet pink fraction
    [ usage (bytes used) (bytes total)
    , row [ "margin-top" =: "5px" ]
        [ label [ "font-size" =: "11px", "color" =: faint, "margin-right" =: "6px" ] "Swap"
        , figure [ "font-size" =: "11px", "color" =: muted ]
            (if swapT > 0 then join (bytes swapU) <> " / " <> join (bytes swapT) else "none")
        ]
    ]
  where
    s = latest m
    used = maybe 0 memUsed s
    total = maybe 0 memTotal s
    swapU = maybe 0 swapUsed s
    swapT = maybe 0 swapTotal s
    fraction = if total > 0 then Just (used / total) else Nothing
    join (n, u) = n <> " " <> u

diskCard :: Model -> V
diskCard m =
  gaugeCard diskWidth "DISK" amber orange fraction
    [ case (used, total) of
        (Just u, Just t) -> usage (bytes u) (bytes t)
        _ -> label [ "font-size" =: "12px", "color" =: faint ] "not available"
    , label [ "font-size" =: "11px", "color" =: faint, "margin-top" =: "5px" ] "root volume"
    ]
  where
    used = latest m >>= diskUsed
    total = latest m >>= diskTotal
    fraction = case (used, total) of
      (Just u, Just t) | t > 0 -> Just (u / t)
      _ -> Nothing

-- | "14.8 GB of 31.2 GB"
usage :: (MisoString, MisoString) -> (MisoString, MisoString) -> V
usage used (totalN, totalU) =
  row [ "align-items" =: "flex-end" ]
    [ quantity "14px" [] used
    , figure [ "font-size" =: "11px", "color" =: faint, "margin-left" =: "6px", "margin-bottom" =: "1px" ]
        ("of " <> totalN <> " " <> totalU)
    ]

gaugeCard :: Double -> MisoString -> Rgb -> Rgb -> Maybe Double -> [V] -> V
gaugeCard w title from to fraction footer =
  card [ "width" =: px w, "margin-right" =: (if title == "DISK" then "0px" else px gap), "align-items" =: "center" ]
    ( row [ "width" =: "100%" ] [ caption title ]
    : view_ [ st [ "margin-top" =: "4px", "margin-bottom" =: "2px" ] ]
        [ tickRing 104 40 (fromMaybe 0 fraction) from to
            [ row [ "align-items" =: "flex-end" ]
                [ label [ "font-size" =: "26px", "font-weight" =: "700", "line-height" =: "30px", "letter-spacing" =: "-0.5px" ]
                    (maybe "\8211" (fixed 0 . (* 100)) fraction)
                , label [ "font-size" =: "12px", "font-weight" =: "600", "color" =: rgb to, "margin-left" =: "2px"
                        , "margin-bottom" =: "4px" ] "%"
                ]
            ]
        ]
    : footer
    )
-----------------------------------------------------------------------------
-- Network

networkCard :: Model -> V
networkCard m =
  card [ "width" =: px netWidth, "margin-right" =: px gap ]
    [ row []
        [ caption "NETWORK"
        , spacer
        , figure [ "font-size" =: "10px", "color" =: faint ]
            (if available then "peak " <> fst peak <> " " <> snd peak else "")
        ]
    , if available
        then row [ "margin-top" =: "8px", "height" =: "48px" ]
          [ direction "\8595" green "DOWN" (latest m >>= netRx)
          , direction "\8593" pink "UP" (latest m >>= netTx)
          ]
        else row [ "margin-top" =: "8px", "height" =: "48px" ]
          [ label [ "font-size" =: "12px", "color" =: faint ] (if isJust (latest m) then "No interface counters on this platform" else "") ]
    , view_ [ st [ "margin-top" =: "10px" ] ]
        [ lineChart chartW 84 scale historyLength
            [ Series pink (txHistory m) False False
            , Series green (rxHistory m) True False
            ]
        ]
    ]
  where
    chartW = netWidth - 2 * cardPad
    available = isJust (latest m >>= netRx)
    highest = maximum (0 : rxHistory m ++ txHistory m)
    peak = rate highest
    -- keep an idle link from drawing noise at full height
    scale = max 16384 (highest * 1.15)
    direction arrow tint name value =
      row [ "width" =: px (chartW / 2) ]
        [ row [ "width" =: "26px", "height" =: "26px", "border-radius" =: "8px", "justify-content" =: "center"
              , "background-color" =: rgba tint 0.14 ]
            [ label [ "font-size" =: "14px", "font-weight" =: "700", "color" =: rgb tint ] arrow ]
        , col [ "margin-left" =: "9px" ]
            [ label [ "font-size" =: "10px", "font-weight" =: "600", "letter-spacing" =: "1px", "color" =: faint ] name
            , quantity "15px" [] (maybe ("\8211", "") rate value)
            ]
        ]
-----------------------------------------------------------------------------
-- Cores

coresCard :: Model -> V
coresCard m =
  card [ "margin-top" =: px gap ]
    [ row []
        [ caption "CORES"
        , spacer
        , label [ "font-size" =: "11px", "color" =: faint ]
            (if n > 0 then ms (show n) <> " logical \183 busiest " <> percent (maximum (0 : current)) else "")
        ]
    , view_
        [ st [ "display" =: "flex", "flex-direction" =: "row", "flex-wrap" =: "wrap", "margin-top" =: "10px"
             , "min-height" =: "50px" ] ]
        [ tile i v h | (i, v, h) <- zip3 [0 :: Int ..] current (coreHistory m ++ repeat []) ]
    ]
  where
    current = maybe [] cpuCores (latest m)
    n = length current
    -- one row up to 16 cores, then as many rows as it takes at 16 across
    perRow = max 1 (min 16 n)
    tileGap = 8
    innerW = contentWidth m - 2 * cardPad
    tileW = (innerW - tileGap * fromIntegral (perRow - 1)) / fromIntegral perRow - 0.1
    tile i v history =
      col
        [ "width" =: px tileW, "height" =: "50px", "padding" =: "7px 8px", "border-radius" =: "9px"
        , "margin-right" =: (if (i + 1) `mod` perRow == 0 then "0px" else px tileGap)
        , "margin-bottom" =: (if i + perRow < n then px tileGap else "0px")
        , "background-color" =: rgba (heat v) (0.05 + 0.10 * v / 100)
        , "border" =: ("1px solid " <> rgba (heat v) (0.10 + 0.30 * v / 100))
        , "transition" =: "background-color 0.4s ease, border-color 0.4s ease" ]
        [ row []
            [ figure [ "font-size" =: "10px", "color" =: faint ] (ms (show i))
            , spacer
            , figure [ "font-size" =: "11px", "font-weight" =: "600", "color" =: rgb (mix 0.25 (heat v) (255, 255, 255)) ]
                (percent v)
            ]
        , view_ [ st [ "margin-top" =: "5px" ] ] [ sparkBars (tileW - 18) 16 (barsFor tileW) history ]
        ]
    barsFor w = max 6 (min 24 (floor ((w - 18) / 3.5)))
-----------------------------------------------------------------------------
-- Processes

pidW, barW, cpuW, memW :: Double
pidW = 78
barW = 150
cpuW = 78
memW = 96

processCard :: Model -> V
processCard m =
  card [ "margin-top" =: px gap, "flex-grow" =: "1", "flex-shrink" =: "1", "padding-bottom" =: "10px", "min-height" =: "150px" ]
    [ row [ "flex-shrink" =: "0", "height" =: "30px" ]
        [ caption "PROCESSES"
        , row [ "height" =: "18px", "padding-left" =: "7px", "padding-right" =: "7px", "border-radius" =: "9px"
              , "margin-left" =: "8px", "background-color" =: "rgba(255,255,255,0.07)" ]
            [ figure [ "font-size" =: "10px", "color" =: muted ] (maybe "0" (ms . show . procCount) (latest m)) ]
        , spacer
        , input_
            [ placeholder_ "Filter by name or PID"
              -- Only the value is needed. ('InE.onInput' decodes the whole event,
              -- and its decoder rejects what Lynxtron 0.0.34 sends.)
            , on "input" InE.inputValueDecoder (\value _ _ -> SetFilter value)
            , st [ "width" =: "230px", "height" =: "30px", "padding-left" =: "12px", "padding-right" =: "12px"
                 , "border-radius" =: "9px", "font-family" =: uiFont, "font-size" =: "12px", "color" =: ink
                 , "background-color" =: "rgba(0,0,0,0.28)", "border" =: "1px solid rgba(255,255,255,0.08)" ] ]
        ]
    , row [ "flex-shrink" =: "0", "height" =: "28px", "margin-top" =: "8px", "padding-left" =: "10px"
          , "padding-right" =: "10px", "border-bottom" =: "1px solid rgba(255,255,255,0.06)" ]
        [ heading ByPid "PID" pidW False
        , view_ [ st [ "width" =: "16px" ] ] []
        , heading ByName "NAME" (nameW - 16) False
        , view_ [ st [ "width" =: px (barW + 16) ] ] []
        , heading ByCpu "CPU %" cpuW True
        , heading ByMem "MEMORY" memW True
        ]
    , scrollView_
        [ SP.scrollOrientation_ "vertical"
        , st [ "flex-grow" =: "1", "flex-shrink" =: "1", "height" =: "40px", "width" =: "100%", "margin-top" =: "4px" ] ]
        ( if null rows
            then [ row [ "height" =: "60px", "justify-content" =: "center" ]
                     [ label [ "font-size" =: "12px", "color" =: faint ] emptyText ] ]
            else zipWith processRow [0 :: Int ..] rows )
    , actionBar
    ]
  where
    rows = visibleProcs m
    scaleMax = maximum (100 : map pcpu rows)
    nameW = contentWidth m - 2 * cardPad - 20 - pidW - (barW + 16) - cpuW - memW
    emptyText
      | not (isJust (latest m)) = "Waiting for the first sample\8230"
      | otherwise = "No process matches \8220" <> filterText m <> "\8221"

    heading key title w rightAligned =
      view_
        [ VE.onTap (SortBy key)
        , st [ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "center", "width" =: px w
             , "height" =: "28px", "justify-content" =: (if rightAligned then "flex-end" else "flex-start") ] ]
        [ label [ "font-size" =: "10px", "font-weight" =: "600", "letter-spacing" =: "1.1px"
                , "color" =: (if active then ink else faint) ] title
        , label [ "font-size" =: "8px", "margin-left" =: "5px", "color" =: rgb cyan, "opacity" =: (if active then "1" else "0") ]
            (if sortDesc m then "\9660" else "\9650")
        ]
      where active = sortKey m == key

    processRow i p =
      view_
        [ VE.onTap (Select (pid p))
        , st [ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "center", "height" =: "30px"
             , "padding-left" =: "10px", "padding-right" =: "10px", "border-radius" =: "8px"
             , "background-color" =: background ] ]
        [ figure [ "width" =: px pidW, "color" =: (if chosen then rgb cyan else muted) ] (ms (show (pid p)))
        , view_ [ st [ "width" =: "6px", "height" =: "6px", "border-radius" =: "3px", "margin-right" =: "10px"
                     , "background-color" =: stateColor (pstate p) ] ] []
        , text_
            [ textProp "text-maxline" "1"
            , st [ "width" =: px (nameW - 16), "padding-right" =: "12px", "font-family" =: uiFont, "font-size" =: "13px"
                 , "font-weight" =: "500", "color" =: ink, "text-overflow" =: "ellipsis" ] ]
            [ text (pname p) ]
        , view_ [ st [ "width" =: px barW, "height" =: "5px", "border-radius" =: "2.5px", "margin-right" =: "16px"
                     , "background-color" =: "rgba(255,255,255,0.06)" ] ]
            [ view_ [ st [ "width" =: px (barW * min 1 (pcpu p / scaleMax)), "height" =: "5px", "border-radius" =: "2.5px"
                         , "background-image" =: ("linear-gradient(90deg," <> rgb cyan <> "," <> rgb (heat load) <> ")") ] ] []
            ]
        , figure [ "width" =: px cpuW, "text-align" =: "right"
                 , "color" =: (if pcpu p >= 0.05 then ink else faint) ] (fixed 1 (pcpu p))
        , view_ [ st [ "display" =: "flex", "flex-direction" =: "row", "justify-content" =: "flex-end"
                     , "align-items" =: "flex-end", "width" =: px memW ] ]
            [ figure [] (fst size)
            , figure [ "font-size" =: "10px", "color" =: muted, "margin-left" =: "4px", "width" =: "20px" ] (snd size)
            ]
        ]
      where
        chosen = selectedPid m == Just (pid p)
        load = min 100 (pcpu p / scaleMax * 100)
        size = bytes (rss p)
        background
          | chosen = rgba cyan 0.12
          | odd i = "rgba(255,255,255,0.025)"
          | otherwise = "rgba(255,255,255,0)"

    actionBar = case selectedPid m >>= \p -> lookupProc p of
      Nothing ->
        row [ "flex-shrink" =: "0", "height" =: "40px", "margin-top" =: "6px", "padding-left" =: "10px" ]
          [ label [ "font-size" =: "11px", "color" =: faint ]
              ( if length rows >= maxRows
                  then "Showing the top " <> ms (show maxRows) <> " \183 select a process to act on it"
                  else "Select a process to act on it" ) ]
      Just p ->
        row [ "flex-shrink" =: "0", "height" =: "40px", "margin-top" =: "6px", "padding-left" =: "12px"
            , "padding-right" =: "6px", "border-radius" =: "10px", "background-color" =: rgba cyan 0.08
            , "border" =: ("1px solid " <> rgba cyan 0.22) ]
          [ view_ [ st [ "width" =: "7px", "height" =: "7px", "border-radius" =: "3.5px", "background-color" =: rgb cyan ] ] []
          , label [ "font-size" =: "13px", "font-weight" =: "600", "margin-left" =: "10px" ] (pname p)
          , figure [ "color" =: muted, "margin-left" =: "12px" ] ("PID " <> ms (show (pid p)))
          , figure [ "color" =: muted, "margin-left" =: "14px" ] (fixed 1 (pcpu p) <> "% CPU")
          , figure [ "color" =: muted, "margin-left" =: "14px" ] (let (a, b) = bytes (rss p) in a <> " " <> b)
          , spacer
          , view_
              [ VE.onTap AskKill
              , st [ "display" =: "flex", "align-items" =: "center", "justify-content" =: "center", "height" =: "28px"
                   , "padding-left" =: "14px", "padding-right" =: "14px", "border-radius" =: "8px"
                   , "background-color" =: rgba red 0.14, "border" =: ("1px solid " <> rgba red 0.5) ] ]
              [ label [ "font-size" =: "12px", "font-weight" =: "600", "color" =: "#fca5a5" ] "End process" ]
          ]
    -- the first letter of ps's state column: running, zombie, stopped, or asleep
    stateColor s
      | s == "R" = rgb green
      | s == "Z" = rgb red
      | s == "T" = rgb amber
      | otherwise = "rgba(255,255,255,0.16)"

    lookupProc p = case filter ((== p) . pid) (maybe [] procs (latest m)) of
      found : _ -> Just found
      [] -> Nothing
-----------------------------------------------------------------------------
-- Status bar

statusBar :: Model -> V
statusBar m =
  row [ "flex-shrink" =: "0", "height" =: "30px", "padding-left" =: px (edge + 4), "padding-right" =: px (edge + 4) ]
    [ label small "Haskell + miso"
    , dot
    , label small (maybe "no host" (const "Lynxtron") (sysInfo m))
    , dot
    , label small (maybe "" (\i -> "Node " <> nodeVersion i) (sysInfo m))
    , spacer
    , label small ("sampling every " <> seconds)
    ]
  where
    small = [ "font-size" =: "11px", "color" =: faint ]
    dot = label [ "font-size" =: "11px", "color" =: faint, "margin-left" =: "8px", "margin-right" =: "8px" ] "\183"
    seconds = fixed (if intervalMs m `mod` 1000 == 0 then 0 else 1) (fromIntegral (intervalMs m) / 1000) <> "s"
-----------------------------------------------------------------------------
-- Layers above the dashboard

overlay :: Css -> [V] -> V
overlay extra =
  view_
    [ st ([ "position" =: "absolute", "left" =: "0px", "top" =: "0px", "width" =: "100%", "height" =: "100%"
          , "display" =: "flex", "flex-direction" =: "column", "align-items" =: "center", "justify-content" =: "center"
          ] ++ extra) ]

-- | Shown when the bundle is opened somewhere other than its desktop host.
hostMissing :: V
hostMissing =
  overlay [ "background-color" =: "rgba(7,9,15,0.86)" ]
    [ label [ "font-size" =: "18px", "font-weight" =: "700" ] "No desktop host"
    , label [ "font-size" =: "13px", "color" =: muted, "margin-top" =: "8px" ]
        "Pulse reads the machine through its Lynxtron main process. Start it with npm start in desktop/."
    ]

killDialog :: Proc -> V
killDialog p =
  overlay []
    [ -- the scrim is a sibling of the dialog, so a tap inside the dialog never reaches it
      view_
        [ VE.onTap CancelKill
        , st [ "position" =: "absolute", "left" =: "0px", "top" =: "0px", "width" =: "100%", "height" =: "100%"
             , "background-color" =: "rgba(5,7,12,0.66)" ] ]
        []
    , col
        [ "width" =: "400px", "padding" =: "22px", "border-radius" =: "18px", "background-color" =: "#141b2e"
        , "border" =: "1px solid rgba(255,255,255,0.10)", "box-shadow" =: "0px 24px 60px 0px rgba(0,0,0,0.6)" ]
        [ label [ "font-size" =: "16px", "font-weight" =: "700" ] ("End \8220" <> pname p <> "\8221?")
        , label [ "font-size" =: "13px", "color" =: muted, "margin-top" =: "8px", "line-height" =: "19px" ]
            ("Process " <> ms (show (pid p)) <> " will be asked to quit. Anything it has not saved may be lost.")
        , row [ "margin-top" =: "20px", "justify-content" =: "flex-end" ]
            [ dialogButton CancelKill "Cancel" ink "rgba(255,255,255,0.07)" "rgba(255,255,255,0.10)"
            , view_ [ st [ "width" =: "10px" ] ] []
            , dialogButton ConfirmKill "End process" "#ffffff" (rgba red 0.85) (rgb red)
            ]
        ]
    ]
  where
    dialogButton action title textColor fill stroke =
      view_
        [ VE.onTap action
        , st [ "display" =: "flex", "align-items" =: "center", "justify-content" =: "center", "height" =: "34px"
             , "padding-left" =: "16px", "padding-right" =: "16px", "border-radius" =: "10px"
             , "background-color" =: fill, "border" =: ("1px solid " <> stroke) ] ]
        [ label [ "font-size" =: "13px", "font-weight" =: "600", "color" =: textColor ] title ]

toastView :: Toast -> V
toastView t =
  view_
    [ st [ "position" =: "absolute", "left" =: "0px", "bottom" =: "44px", "width" =: "100%"
         , "display" =: "flex", "flex-direction" =: "row", "justify-content" =: "center" ] ]
    [ row [ "height" =: "38px", "padding-left" =: "14px", "padding-right" =: "16px", "border-radius" =: "19px"
          , "background-color" =: "#1a2238", "border" =: ("1px solid " <> rgba tint 0.45)
          , "box-shadow" =: "0px 12px 30px 0px rgba(0,0,0,0.5)" ]
        [ view_ [ st [ "width" =: "8px", "height" =: "8px", "border-radius" =: "4px", "background-color" =: rgb tint ] ] []
        , label [ "font-size" =: "12px", "font-weight" =: "500", "margin-left" =: "10px" ] (toastText t)
        ]
    ]
  where
    tint = if toastGood t then green else red
-----------------------------------------------------------------------------
