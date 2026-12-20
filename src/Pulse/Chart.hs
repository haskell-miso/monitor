-----------------------------------------------------------------------------
{-# LANGUAGE OverloadedStrings #-}
-----------------------------------------------------------------------------
-- | Charts drawn with nothing but @\<view\>@ elements.
--
-- Lynxtron's renderer has no canvas, and its @\<svg\>@ element draws nothing in
-- the builds this was developed against, so every mark here is a plain view:
-- a line chart is a run of thin views each rotated to join two points, a gauge
-- is a ring of ticks rotated about the centre. The geometry is ordinary pure
-- Haskell, which is rather the point.
--
-- All sizes are CSS pixels, and all series are newest sample first.
module Pulse.Chart
  ( -- * Colour
    Rgb
  , rgb
  , rgba
  , mix
  , heat
    -- * Charts
  , Series (..)
  , lineChart
  , tickRing
  , sparkBars
    -- * Styling
  , st
  ) where
-----------------------------------------------------------------------------
import           Miso (Attribute, MisoString, View, ms, (=:))
import qualified Miso.CSS as CSS
import           Miso.Native (view_)
-----------------------------------------------------------------------------
import           Pulse.Format (fixed, px)
-----------------------------------------------------------------------------
-- | Inline styles from raw CSS property\/value pairs.
st :: [(MisoString, MisoString)] -> Attribute model action
st = CSS.style_
-----------------------------------------------------------------------------
-- | Red, green and blue, each 0–255.
type Rgb = (Double, Double, Double)
-----------------------------------------------------------------------------
rgb :: Rgb -> MisoString
rgb c = rgba c 1
-----------------------------------------------------------------------------
rgba :: Rgb -> Double -> MisoString
rgba (r, g, b) a =
  "rgba(" <> channel r <> "," <> channel g <> "," <> channel b <> "," <> fixed 2 a <> ")"
  where
    channel = ms . show . (round :: Double -> Int) . max 0 . min 255
-----------------------------------------------------------------------------
-- | Linear blend: @mix 0 a b == a@, @mix 1 a b == b@.
mix :: Double -> Rgb -> Rgb -> Rgb
mix t (r1, g1, b1) (r2, g2, b2) = (go r1 r2, go g1 g2, go b1 b2)
  where
    k = max 0 (min 1 t)
    go a b = a + (b - a) * k
-----------------------------------------------------------------------------
-- | A colour for a load from 0 to 100: cool when idle, hot when pegged.
heat :: Double -> Rgb
heat v
  | v < 50 = mix (v / 50) cool warm
  | otherwise = mix ((v - 50) / 50) warm hot
  where
    cool = (34, 211, 238)
    warm = (167, 139, 250)
    hot  = (251, 113, 133)
-----------------------------------------------------------------------------
data Series = Series
  { seriesColor  :: Rgb
  , seriesValues :: [Double]
  -- ^ Newest first
  , seriesFill   :: Bool
  -- ^ Shade the area under the line
  , seriesGlow   :: Bool
  -- ^ Draw a soft halo behind the line
  }
-----------------------------------------------------------------------------
-- | A line chart that scrolls right to left: the newest sample sits on the
-- right edge and each older one a slot further left.
lineChart
  :: Double
  -- ^ Width
  -> Double
  -- ^ Height
  -> Double
  -- ^ Value at the top of the chart; the bottom is zero
  -> Int
  -- ^ Slots across the width (at least two)
  -> [Series]
  -> View context props model action
lineChart w h top slots series =
  view_
    [ st [ "position" =: "relative", "width" =: px w, "height" =: px h, "overflow" =: "hidden" ] ]
    (gridLines ++ concatMap fills series ++ concatMap halos series ++ concatMap strokes series ++ concatMap heads series)
  where
    step = w / fromIntegral (max 1 (slots - 1))

    -- oldest to newest, left to right; y grows downwards
    points s =
      [ (xOf k, yOf v)
      | (k, v) <- reverse (zip [0 :: Int ..] (take slots (seriesValues s)))
      ]
    -- snapped to half pixels so the fill's columns meet without seams
    xOf k = fromIntegral (round ((w - fromIntegral k * step) * 2) :: Int) / 2
    yOf v = (h - 1.5) - max 0 (min 1 (v / max 1e-9 top)) * (h - 3)
    pairs s = let ps = points s in zip ps (drop 1 ps)

    gridLines =
      [ view_
          [ st [ "position" =: "absolute", "left" =: "0px", "top" =: px (h * f)
               , "width" =: px w, "height" =: "1px", "background-color" =: "rgba(255,255,255,0.045)" ] ]
          []
      | f <- [0.25, 0.5, 0.75]
      ]

    fills s
      | seriesFill s =
          [ view_
              [ st [ "position" =: "absolute", "left" =: px x1, "bottom" =: "0px"
                   , "width" =: px (x2 - x1), "height" =: px (h - (y1 + y2) / 2)
                   , "background-image" =:
                       ("linear-gradient(180deg," <> rgba (seriesColor s) 0.30 <> "," <> rgba (seriesColor s) 0 <> ")")
                   ] ]
              []
          | ((x1, y1), (x2, y2)) <- pairs s
          ]
      | otherwise = []

    halos s
      | seriesGlow s = [ segment 6 (rgba (seriesColor s) 0.16) a b | (a, b) <- pairs s ]
      | otherwise = []

    strokes s = [ segment 2 (rgb (seriesColor s)) a b | (a, b) <- pairs s ]

    -- a dot on the newest point
    heads s = case reverse (points s) of
      (x, y) : _ ->
        [ view_
            [ st [ "position" =: "absolute", "left" =: px (x - 6), "top" =: px (y - 3)
                 , "width" =: "6px", "height" =: "6px", "border-radius" =: "3px"
                 , "background-color" =: "#ffffff"
                 , "box-shadow" =: ("0px 0px 8px 2px " <> rgba (seriesColor s) 0.9) ] ]
            []
        ]
      [] -> []
-----------------------------------------------------------------------------
-- | A straight stroke between two points: a thin view anchored at the first
-- point and rotated about it to reach the second.
segment :: Double -> MisoString -> (Double, Double) -> (Double, Double) -> View context props model action
segment thickness color (x1, y1) (x2, y2) =
  view_
    [ st [ "position" =: "absolute", "left" =: px x1, "top" =: px (y1 - thickness / 2)
         , "width" =: px (len + thickness / 3), "height" =: px thickness
         , "border-radius" =: px (thickness / 2), "background-color" =: color
         , "transform-origin" =: ("0px " <> px (thickness / 2))
         , "transform" =: ("rotate(" <> fixed 2 degrees <> "deg)") ] ]
    []
  where
    dx = x2 - x1
    dy = y2 - y1
    len = sqrt (dx * dx + dy * dy)
    degrees = atan2 dy dx * 180 / pi
-----------------------------------------------------------------------------
-- | A dial: ticks around three quarters of a circle, lit up to a fraction,
-- with room in the middle for a label.
tickRing
  :: Double
  -- ^ Diameter
  -> Int
  -- ^ Number of ticks
  -> Double
  -- ^ Fraction lit, 0 to 1
  -> Rgb
  -- ^ Colour of the first tick
  -> Rgb
  -- ^ Colour of the last tick
  -> [View context props model action]
  -- ^ Centre content
  -> View context props model action
tickRing size ticks fraction from to center =
  view_
    [ st [ "position" =: "relative", "width" =: px size, "height" =: px size ] ]
    ( [ tick i | i <- [0 .. ticks - 1] ]
   ++ [ view_
          [ st [ "position" =: "absolute", "left" =: "0px", "top" =: "0px"
               , "width" =: px size, "height" =: px size
               , "display" =: "flex", "flex-direction" =: "column"
               , "align-items" =: "center", "justify-content" =: "center" ] ]
          center
      ]
    )
  where
    tickW = max 3 (size * 0.036)
    tickH = size * 0.125
    sweep = 270 :: Double
    lit = ceiling (max 0 (min 1 fraction) * fromIntegral ticks - 1e-6) :: Int
    along i = fromIntegral i / fromIntegral (max 1 (ticks - 1)) :: Double
    tick i =
      view_
        [ st [ "position" =: "absolute", "left" =: px (size / 2 - tickW / 2), "top" =: "0px"
             , "width" =: px tickW, "height" =: px tickH, "border-radius" =: px (tickW / 2)
             , "background-color" =: (if i < lit then rgb (mix (along i) from to) else "rgba(255,255,255,0.075)")
             , "transition" =: "background-color 0.35s ease"
             , "transform-origin" =: (px (tickW / 2) <> " " <> px (size / 2))
             , "transform" =: ("rotate(" <> fixed 2 (along i * sweep - sweep / 2) <> "deg)") ] ]
        []
-----------------------------------------------------------------------------
-- | A row of bars for a 0–100 series, oldest on the left. Always draws the
-- same number of bars, so a short history reads as a flat run-in.
sparkBars
  :: Double
  -- ^ Width
  -> Double
  -- ^ Height
  -> Int
  -- ^ Number of bars
  -> [Double]
  -- ^ Newest first
  -> View context props model action
sparkBars w h bars values =
  view_
    [ st [ "display" =: "flex", "flex-direction" =: "row", "align-items" =: "flex-end"
         , "width" =: px w, "height" =: px h ] ]
    [ view_
        [ st [ "width" =: px barW, "height" =: px (max 2 (h * max 0 (min 100 v) / 100))
             , "margin-right" =: (if i == bars then "0px" else px gap)
             , "border-radius" =: "1px"
             , "background-color" =: rgba (heat v) (0.35 + 0.65 * fromIntegral i / fromIntegral bars) ] ]
        []
    | (i, v) <- zip [1 :: Int ..] (reverse (take bars (values ++ repeat 0)))
    ]
  where
    gap = 1.5
    barW = max 1 ((w - gap * fromIntegral (bars - 1)) / fromIntegral bars)
-----------------------------------------------------------------------------
