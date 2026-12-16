{-# LANGUAGE DataKinds, AllowAmbiguousTypes, TypeFamilies #-}
module Common where

import Cardano.Crypto.Hash.Class qualified as H
import Cardano.Crypto.DSIGN.Class qualified as D
import Cardano.Crypto.Seed (mkSeedFromBytes)
import Cardano.Ledger.Address
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Coin
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Conway.Governance
import Cardano.Ledger.Conway.PParams (ppMinFeeRefScriptCostPerByteL)
import Cardano.Ledger.Plutus.ExUnits (ExUnits(..))
import Cardano.Ledger.Credential
import Cardano.Ledger.Hashes
import Cardano.Ledger.Keys
import Cardano.Ledger.TxIn
import Cardano.Slotting.EpochInfo (fixedEpochInfo)
import Cardano.Slotting.Time (SystemStart(..), mkSlotLength)
import Codec.CBOR.Term (Term(..), encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Control.Monad.Reader (runReader)
import Control.State.Transition.Extended qualified as ST
import Data.ByteString qualified as BS
import Data.Default
import Data.List (sortOn)
import Data.Map.Strict qualified as M
import Data.Maybe
import Data.Ratio ((%), numerator, denominator)
import Data.Time.Clock.POSIX (posixSecondsToUTCTime)
import Lens.Micro

type E = ConwayEra

num :: Term -> Integer
num (TInt n) = toInteger n
num (TInteger n) = n
num v = error ("expected integer " ++ show v)

narrow :: forall a. (Bounded a, Integral a) => Term -> a
narrow x
  | toInteger (minBound @a) <= n && n <= toInteger (maxBound @a) = fromInteger n
  | otherwise = error "integer out of range"
  where n = num x

number :: Integral a => a -> Term
number = TInteger . toInteger

fraction :: Term -> Rational
fraction (TTagged 30 (TList [n,d])) = num n % num d
fraction _ = error "expected fraction"

fractionTerm :: Rational -> Term
fractionTerm r = TTagged 30 (TList [TInteger (numerator r),TInteger (denominator r)])

arr :: Term -> [Term]
arr (TList xs) = xs
arr v = error ("expected array " ++ show v)

pairs :: Term -> [(Term,Term)]
pairs (TMap xs) = xs
pairs v = error ("expected map " ++ show v)

entries :: Ord a => (Term -> a) -> (Term -> b) -> Term -> M.Map a b
entries f g = M.fromList . map (\(k,v) -> (f k,g v)) . pairs

mapping :: (k -> Term) -> (v -> Term) -> M.Map k v -> Term
mapping f g m = TMap $ sortOn (toStrictByteString . encodeTerm . fst) [(f k,g v) | (k,v) <- M.toList m]

optional :: (Term -> a) -> Term -> Maybe a
optional _ TNull = Nothing
optional f v = Just (f v)

strict :: (Term -> a) -> Term -> StrictMaybe a
strict f = maybe SNothing SJust . optional f

bounded :: BoundedRational a => Rational -> a
bounded = fromJust . boundRational

globals :: Globals
globals = Globals (fixedEpochInfo (EpochSize 4320) (mkSlotLength 1))
  864 10 10 (knownNonZeroBounded @1) 10 1 1 (mkActiveSlotCoeff (bounded (1/20)))
  Testnet (SystemStart $ posixSecondsToUTCTime 0)

hashAt :: H.HashAlgorithm h => Int -> Integer -> H.Hash h a
hashAt width n
  | 0 <= n && n < 256 = fromJust $ H.hashFromBytes (BS.replicate width (fromInteger n))
  | otherwise = error "identifier outside fixture alphabet"

fixtureKeys :: M.Map Integer (D.SignKeyDSIGN DSIGN)
fixtureKeys = M.fromList [(n,D.genKeyDSIGN $ mkSeedFromBytes $ BS.replicate 32 $ fromInteger n)
                         | n <- [1,2,3,4,8,9,99]]

signingKey :: Integer -> D.SignKeyDSIGN DSIGN
signingKey = (fixtureKeys M.!)

verificationKey :: Integer -> VKey r
verificationKey = VKey . D.deriveVerKeyDSIGN . signingKey

key :: Integer -> KeyHash r
key n = KeyHash (fixtureHashes M.! n)

fixtureHashes :: M.Map Integer (H.Hash ADDRHASH (D.VerKeyDSIGN DSIGN))
fixtureHashes = M.mapWithKey (\n _ -> unKeyHash $ hashKey $ verificationKey n) fixtureKeys
keyId :: KeyHash r -> Term
keyId (KeyHash h) = fixtureIds M.! h

fixtureIds :: M.Map (H.Hash ADDRHASH (D.VerKeyDSIGN DSIGN)) Term
fixtureIds = M.fromList [(h,number n) | (n,h) <- M.toList fixtureHashes]

cred :: Term -> Credential r
cred (TList [TInt 0,k]) = KeyHashObj $ key (num k)
cred (TList [TInt 1,h]) = ScriptHashObj $ ScriptHash (hashAt 28 (num h))
cred _ = error "unknown credential"

credential :: Credential r -> Term
credential (KeyHashObj h) = TList [TInt 0,keyId h]
credential (ScriptHashObj (ScriptHash h)) = TList [TInt 1,number $ BS.head (H.hashToBytes h)]

epoch :: Term -> EpochNo
epoch = EpochNo . narrow
epochTerm :: EpochNo -> Term
epochTerm (EpochNo n) = number n
coin :: Term -> Coin
coin = Coin . num
coinTerm :: Coin -> Term
coinTerm (Coin n) = number n

network :: Term -> Network
network x = case num x of
  0 -> Testnet
  1 -> Mainnet
  _ -> error "unknown network"
account :: Term -> AccountAddress
account (TList [net,stake]) = AccountAddress (network net) (AccountId $ cred stake)
account _ = error "expected reward address"

txIdAt :: Integer -> TxId
txIdAt = TxId . unsafeMakeSafeHash . hashAt 32
actionId :: Term -> GovActionId
actionId (TList [k,i]) = GovActionId (txIdAt $ num k) (GovActionIx $ narrow i)
actionId _ = error "expected governance action ID"

voterOf :: Term -> Voter
voterOf (TList [TInt 0,k]) = CommitteeVoter (cred k)
voterOf (TList [TInt 1,k]) = DRepVoter (cred k)
voterOf (TList [TInt 2,TList [TInt 0,k]]) = StakePoolVoter (key $ num k)
voterOf _ = error "unknown voter"

voteOf :: Term -> Vote
voteOf (TInt 0) = VoteNo
voteOf (TInt 1) = VoteYes
voteOf (TInt 2) = Abstain
voteOf x = error ("unknown vote " ++ show x)

votes :: [Term] -> VotingProcedures E
votes = VotingProcedures . M.fromListWith (flip M.union) . map entry
  where
    entry (TList [gid,voter,vote,_]) =
      (voterOf voter, M.singleton (actionId gid) (VotingProcedure (voteOf vote) SNothing))
    entry _ = error "expected vote"

baseParams :: PParams E
baseParams = def & ppProtocolVersionL .~ ProtVer (natVersion @10) 0

readParams :: Term -> PParams E
readParams (TList
  [blockSize,txSize,headerSize,valueSize,collateralInputs,txUnits,blockUnits,TList [TInt 10,TInt 0],
   feeRate,fixedFee,keyDeposit,poolDeposit,rho,tau,perByte,TList [],refCost,
   TInt 12,TInt 16,TInt 5,multiplier,TInt 0,a0,maxEpoch,poolCount,collateralPercent,
   TList [TList models],dreps,pools,lifetime,actionDeposit,drepDeposit,activity,minSize,maxTerm])
  | fraction multiplier == 6/5 && models == [TList [TInt i,TList []] | i <- [0..2]] =
    baseParams
      & ppMaxBBSizeL .~ narrow blockSize
      & ppMaxTxSizeL .~ narrow txSize
      & ppMaxBHSizeL .~ narrow headerSize
      & ppMaxValSizeL .~ narrow valueSize
      & ppMaxCollateralInputsL .~ narrow collateralInputs
      & ppMaxTxExUnitsL .~ units txUnits
      & ppMaxBlockExUnitsL .~ units blockUnits
      & ppTxFeePerByteL .~ rate feeRate
      & ppTxFeeFixedL .~ coin fixedFee
      & ppKeyDepositL .~ coin keyDeposit
      & ppPoolDepositL .~ coin poolDeposit
      & ppRhoL .~ bounded (fraction rho)
      & ppTauL .~ bounded (fraction tau)
      & ppCoinsPerUTxOByteL .~ rate perByte
      & ppMinFeeRefScriptCostPerByteL .~ bounded (fraction refCost)
      & ppA0L .~ bounded (fraction a0)
      & ppEMaxL .~ EpochInterval (narrow maxEpoch)
      & ppNOptL .~ narrow poolCount
      & ppCollateralPercentageL .~ narrow collateralPercent
      & ppDRepVotingThresholdsL .~ DRepVotingThresholds p1 p2a p2b p3 p4 p5a p5b p5c p5d p6
      & ppPoolVotingThresholdsL .~ PoolVotingThresholds q1 q2a q2b q4 q5
      & ppGovActionLifetimeL .~ EpochInterval (narrow lifetime)
      & ppGovActionDepositL .~ coin actionDeposit
      & ppDRepDepositL .~ coin drepDeposit
      & ppDRepActivityL .~ EpochInterval (narrow activity)
      & ppCommitteeMinSizeL .~ narrow minSize
      & ppCommitteeMaxTermLengthL .~ EpochInterval (narrow maxTerm)
  where
    rate = CoinPerByte . compactCoinOrError . coin
    units x = let [mem,steps] = arr x in ExUnits (fromInteger $ num mem) (fromInteger $ num steps)
    [p1,p2a,p2b,p3,p4,p5a,p5b,p5c,p5d,p6] = map (bounded . fraction) (arr dreps)
    [q1,q2a,q2b,q4,q5] = map (bounded . fraction) (arr pools)
readParams _ = error "unsupported Conway parameter profile"

enactParams :: Term -> Term
enactParams (TList [_,_,_,TList [params,_],_]) = params
enactParams _ = error "expected enactment state"

data Outcome = Skipped String | Compared String (Either String Term)

type NativeRule r = (ST.STS r, ST.BaseM r ~ ShelleyBase, Show (ST.PredicateFailure r))

applyRule :: forall r. NativeRule r => ST.Environment r -> ST.State r -> ST.Signal r -> Either String (ST.State r)
applyRule env st sig = either (Left . show) Right $ runReader (ST.applySTS @r (ST.TRC (env,st,sig))) globals

runRule :: forall r. NativeRule r
        => String -> ST.Environment r -> ST.State r -> ST.Signal r -> (ST.State r -> Term) -> Outcome
runRule scope env st sig view = Compared scope (view <$> applyRule @r env st sig)
