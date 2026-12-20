-----------------------------------------------------------------------------
{-# LANGUAGE OverloadedStrings #-}
-----------------------------------------------------------------------------
-- | Turning numbers into the short strings a dashboard shows.
module Pulse.Format
  ( fixed
  , percent
  , bytes
  , rate
  , duration
  , px
  ) where
-----------------------------------------------------------------------------
import Miso.String (MisoString, ms)
-----------------------------------------------------------------------------
-- | A number with exactly @n@ decimals: @fixed 1 3.14159 == "3.1"@.
--
-- This sticks to 'Int' and joins already-converted pieces. On the GHC JS
-- backend used here, 'show' on an 'Integer' can fail at run time, and 'ms' of
-- a 'String' whose tail does so comes out silently cut short.
fixed :: Int -> Double -> MisoString
fixed n x
  | isNaN x || isInfinite x = "\8211"
  | n <= 0 = int (round x)
  | otherwise = sign <> int whole <> "." <> ms (replicate (n - length digits) '0') <> ms digits
  where
    scale = 10 ^ n :: Int
    scaled = round (abs x * fromIntegral scale) :: Int
    (whole, frac) = scaled `divMod` scale
    digits = show frac
    sign = if x < 0 && scaled /= 0 then "-" else ""
-----------------------------------------------------------------------------
int :: Int -> MisoString
int = ms . show
-----------------------------------------------------------------------------
-- | A whole percentage: @percent 37.4 == "37%"@.
percent :: Double -> MisoString
percent x = fixed 0 x <> "%"
-----------------------------------------------------------------------------
-- | A byte count in binary units, as @(number, unit)@ so the two can be set
-- in different weights: @bytes 3328599654 == ("3.1", "GB")@.
bytes :: Double -> (MisoString, MisoString)
bytes b = go b ["B", "KB", "MB", "GB", "TB", "PB"]
  where
    go x (u : us)
      | x < 1024 || null us = (digits x u, u)
      | otherwise = go (x / 1024) us
    go x [] = (fixed 0 x, "")
    -- three significant figures, except whole bytes
    digits x u
      | u == "B" = fixed 0 x
      | x < 10 = fixed 2 x
      | x < 100 = fixed 1 x
      | otherwise = fixed 0 x
-----------------------------------------------------------------------------
-- | A transfer rate: @rate 2202009 == ("2.10", "MB/s")@.
rate :: Double -> (MisoString, MisoString)
rate r = let (n, u) = bytes r in (n, u <> "/s")
-----------------------------------------------------------------------------
-- | Seconds as the two largest units: @duration 34020 == "9h 27m"@.
duration :: Double -> MisoString
duration secs
  | d > 0 = unit d "d" <> " " <> unit h "h"
  | h > 0 = unit h "h" <> " " <> unit m "m"
  | m > 0 = unit m "m" <> " " <> unit s "s"
  | otherwise = unit s "s"
  where
    total = max 0 (floor secs) :: Int
    (d, r1) = total `divMod` 86400
    (h, r2) = r1 `divMod` 3600
    (m, s) = r2 `divMod` 60
    unit n u = int n <> u
-----------------------------------------------------------------------------
-- | A CSS pixel length, to a tenth of a pixel.
px :: Double -> MisoString
px x = fixed 1 x <> "px"
-----------------------------------------------------------------------------
