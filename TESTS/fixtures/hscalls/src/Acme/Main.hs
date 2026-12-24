module Acme.Main (run) where

import qualified Data.Map as M
import Acme.Util (shout)
import qualified Acme.Text as T
import Acme.Math

-- | Run.
run :: Int -> String
run n = shout (T.pad n) ++ helper n ++ M.findWithDefault "" n table
  where
    local k = k `add` 1
    other = double $ local n

-- | Two equations; `twice` is not exported by its module.
helper :: Int -> String
helper 0 = ""
helper n = T.pad (double (twice n))

-- | An argument named like an imported function.
each add n = add n
