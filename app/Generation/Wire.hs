{-# LANGUAGE CPP, FlexibleInstances, TypeSynonymInstances #-}
module Wire where

import Codec.CBOR.Term (Term(..), encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Control.Monad (replicateM)
import Data.List (group, sortOn)
import Data.Ratio (numerator, denominator)
import qualified Data.Text as Text
import Data.Word (Word32, Word64)
import Numeric.Natural (Natural)
import qualified MAlonzo.Code.Ledger.Conway.Foreign.API as C
import qualified MAlonzo.Code.Ledger.Conway.Foreign.Chain as B
import qualified MAlonzo.Code.Oracle as O

data Mode = InputValue | Successor

class ToTerm a where
  term :: Mode -> a -> Term

instance ToTerm Integer where term _ = TInteger
instance ToTerm Natural where term _ = TInteger . toInteger
instance ToTerm Word64 where term _ = TInteger . toInteger
instance ToTerm Word32 where term _ = TInteger . toInteger
instance ToTerm Int where term _ = TInt
instance ToTerm Bool where term _ = TBool
instance ToTerm Text.Text where term _ = TString
instance ToTerm () where term _ () = TList []
instance ToTerm Rational where
  term _ r = TTagged 30 (TList [TInteger (numerator r), TInteger (denominator r)])
instance ToTerm a => ToTerm (Maybe a) where
  term mode = maybe TNull (term mode)
instance ToTerm a => ToTerm [a] where
  term mode = TList . map (term mode)
instance (ToTerm a, ToTerm b) => ToTerm (a,b) where
  term mode (a,b) = TList [term mode a, term mode b]
instance (ToTerm a, ToTerm b) => ToTerm (Either a b) where
  term mode = either (\x -> TList [TInt 0,term mode x]) (\x -> TList [TInt 1,term mode x])

-- Extraction can repeat identical entries. Conflicting keys still fail CBOR validation.
unique :: Eq a => Mode -> [a] -> [a]
unique InputValue = id
unique Successor = map head . group

instance (ToTerm k, ToTerm v) => ToTerm (C.HSMap k v) where
  term mode (C.MkHSMap xs) = TMap $ unique mode $ sortOn (toStrictByteString . encodeTerm . fst)
    [(term mode k,term mode v) | (k,v) <- xs]

instance ToTerm a => ToTerm (C.HSSet a) where
  term mode (C.MkHSSet xs) = TList $ unique mode $ order $ map (term mode) xs
    where order = case mode of
            InputValue -> id
            Successor -> sortOn (toStrictByteString . encodeTerm)

-- Deposits are pairs. Keep input order and the published successor order.
instance ToTerm C.UTxOState where
  term mode (C.MkUTxOState u fees (C.MkHSMap ds) donations) =
    TList [term mode u,term mode fees,term mode deposits,term mode donations]
    where
      deposits = case mode of
        InputValue -> ds
        Successor -> unique mode $ sortOn (priority . fst) ds
      priority (C.PoolDeposit p) = (0 :: Int, term mode p)
      priority (C.GovActionDeposit g) = (1,term mode g)
      priority (C.CredentialDeposit c) = (2,term mode c)
      priority (C.DRepDeposit c) = (3,term mode c)

#include "Instances.inc"

data External = External Bool Bool Integer

defaults :: External
defaults = External True True 20

functions :: External -> C.ExternalFunctions
functions (External signed valid bytes) =
  C.MkExternalFunctions (\_ _ _ -> signed) (\_ _ -> True) valid (\_ _ -> bytes)

data Row = Row Term Term Term Term (Maybe (String,Term))

sample :: (ToTerm e, ToTerm s, ToTerm a) =>
          External -> (e -> s -> a -> C.ComputationResult err s) ->
          e -> s -> a -> String -> Row
sample (External signed valid bytes) step env st sig label =
  Row (term InputValue env) (term InputValue st) (term InputValue sig)
      (TList [TBool signed,TBool valid,TInteger bytes]) result
  where
    result = case step env st sig of
      C.Failure _ -> Nothing
      C.Success out -> Just (label,term Successor out)

-- Cartesian product in declaration order. The rightmost coordinate varies fastest.
data Domain a = Domain [(String, Int)] [a]

instance Functor Domain where
  fmap f (Domain axes xs) = Domain axes (map f xs)

instance Applicative Domain where
  pure a = Domain [] [a]
  Domain as fs <*> Domain bs xs = Domain (as ++ bs) [f x | f <- fs, x <- xs]

sequencesUpTo :: Int -> [a] -> [[a]]
sequencesUpTo limit alphabet = concatMap (`replicateM` alphabet) [0..limit]

axis :: String -> [a] -> Domain a
axis name xs = Domain [(name, length xs)] xs

data Family = Family String String (Domain Row)
