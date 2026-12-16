{-# LANGUAGE DataKinds, OverloadedStrings #-}
module Epochs where

import Common
import Codec.CBOR.Term (Term(..))
import Certificates
import Governance
import Transactions
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Coin
import Cardano.Ledger.Compactible (fromCompact)
import Control.Monad.Reader (runReader)
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Conway.Governance
import Cardano.Ledger.Conway.State
import Cardano.Ledger.Rewards (Reward(..), RewardType(..))
import Cardano.Ledger.Shelley.LedgerState
import Cardano.Ledger.Shelley.Rules qualified as S
import Data.Default
import Data.Map.Strict qualified as M
import Data.Sequence.Strict qualified as Seq
import Data.Sequence qualified as L
import Data.Set qualified as Set
import Data.Text (Text)
import Data.VMap qualified as V
import Lens.Micro ((&), (.~))

blocks :: Term -> BlocksMade
blocks = BlocksMade . entries (key . num) (fromInteger . num)
viewBlocks :: BlocksMade -> Term
viewBlocks = mapping keyId number . unBlocksMade

rewards :: Term -> StrictMaybe PulsingRewUpdate
rewards = strict $ \x ->
  let [t,r,f,rs] = arr x
      delta = DeltaCoin . num
  in Complete $ RewardUpdate (delta t) (delta r)
       (entries cred (Set.singleton . Reward MemberReward (key 8) . coin) rs) (delta f) def

viewReward :: StrictMaybe PulsingRewUpdate -> Term
viewReward SNothing = TNull
viewReward (SJust ru) = TList [number t,number r,number f,
  mapping credential (coinTerm . foldMap rewardAmount) rewardsByAccount]
  where
    (RewardUpdate (DeltaCoin t) (DeltaCoin r) rewardsByAccount (DeltaCoin f) _,_) = runReader (completeRupd ru) globals

snapshot :: PParams E -> Term -> SnapShot
snapshot p v = snapShotFromInstantStake @E def ds (conwayCertPState $ withDelegators def ps ds)
  where
    [stake,delegations,pools] = arr v
    ps = def {psStakePools=poolState p pools}
    ds = readD p $ TList [TMap [],delegations,stake]

snapshots :: PParams E -> Term -> SnapShots E
snapshots p v = SnapShots mark (calculatePoolDistr mark) (snapshot p current) (snapshot p old) (coin fees)
  where [latest,current,old,fees] = arr v
        mark = snapshot p latest

viewSnap :: SnapShots E -> Term
viewSnap ss = TList [coinTerm (ssFee ss), TList $ map stake [ssStakeMark ss,ssStakeSet ss,ssStakeGo ss]]
  where stake = mapping credential (coinTerm . fromCompact . unNonZero . swdStake) . V.toMap . unActiveStake . ssActiveStake

chainAcnt :: Term -> ChainAccountState
chainAcnt a = ChainAccountState (coin treasury) (coin reserves)
  where [treasury,reserves] = arr a

ledger :: PParams E -> ScriptIds -> Term -> LedgerState E
ledger p hashes x = LedgerState (readUS p hashes (proposals p $ arr gov) u) (readCS p cs)
  where [u,gov,cs] = arr x

epochParams :: Term -> Term
epochParams (TList [_,_,_,current,TList [future,_,_]])
  | enactParams current == enactParams future = enactParams current
epochParams _ = error "inconsistent epoch parameters"

newEpochParams :: Term -> Term
newEpochParams (TList [_,_,_,state,_,_]) = epochParams state
newEpochParams _ = error "expected new epoch state"

readEpoch :: PParams E -> ScriptIds -> Term -> EpochState E
readEpoch p hashes x = EpochState (chainAcnt acnt) ls (snapshots p ss) def
  where
    [acnt,ss,state,_,TList [future,removed,TBool delay]] = arr x
    [_,gov,_] = arr state
    [committee,_] = arr $ head $ arr future
    LedgerState u (ConwayCertState vs ps ds) = ledger p hashes state
    accountWithoutDeposit (ConwayAccountState b _ stake vote) = ConwayAccountState b mempty stake vote
    cs = ConwayCertState (vs {vsDReps=M.map (\d -> d {drepDeposit=mempty}) (vsDReps vs)}) ps
      (ds {dsAccounts=ConwayAccounts (M.map accountWithoutDeposit $ caStates $ dsAccounts ds)})
    ls = LedgerState (u {utxosGovState=(utxosGovState u) {cgsDRepPulsingState=pulse}}) cs
    es = (enacted p) {ensCommittee=if committee == TNull then SNothing else committee0,
                      ensTreasury=casTreasury (chainAcnt acnt)}
    pulse = DRComplete (PulsingSnapshot (Seq.fromList $ map (gas p) $ arr gov) mempty mempty mempty)
      (RatifyState es (L.fromList $ map (gas p) $ arr removed) mempty delay)

readNE :: PParams E -> ScriptIds -> Term -> NewEpochState E
readNE p hashes x = NewEpochState (epoch lastEpoch) (blocks prevBlocks) (blocks current)
  (readEpoch p hashes state) (rewards updateTerm) def ()
  where [lastEpoch,prevBlocks,current,state,updateTerm,_] = arr x

viewReap :: S.ShelleyPoolreapState E -> Term
viewReap (S.PoolreapState u a (ConwayCertState _ ps ds)) =
  TList [coinTerm (casTreasury a), viewUS mempty u, writeP ps, last $ arr $ writeD ds]

viewEpoch :: ScriptIds -> EpochState E -> Term
viewEpoch hashes e = TList [coinTerm (casTreasury $ esChainAccountState e),
  viewLedger hashes (esLState e), viewSnap (esSnapshots e)]

viewNE :: ScriptIds -> NewEpochState E -> Term
viewNE hashes n = TList [epochTerm (nesEL n), viewBlocks (nesBprev n), viewBlocks (nesBcur n),
                 viewReward (nesRu n), viewEpoch hashes (nesEs n)]

epochRow :: Text -> Term -> Term -> Term -> Outcome
epochRow r env s sig = case r of
  "SNAP" -> runRule @(EraRule "SNAP" E) "snap" (S.SnapEnv (ledger pp mempty env) pp) (snapshots pp s) () viewSnap
  "POOLREAP" -> runRule @(EraRule "POOLREAP" E) "reap" () reap (epoch sig) viewReap
  "EPOCH" -> runRule @(EraRule "EPOCH" E) "epoch" () (readEpoch pp mempty s) (epoch sig) (viewEpoch mempty)
  "NEWEPOCH" -> runRule @(EraRule "NEWEPOCH" E) "newEpoch" () (readNE pp mempty s) (epoch sig) (viewNE mempty)
  "TICK" -> runRule @(EraRule "TICK" E) "newEpoch" () (readNE pp mempty s) slot (viewNE mempty)
  "RUPD" -> runRule @(EraRule "RUPD" E) "reward"
    (S.RupdEnv (blocks $ head $ arr env) (readEpoch pp mempty $ last $ arr env)) (rewards s) slot viewReward
  _ -> Skipped "no equivalent native boundary"
  where
    pp = case r of
      "SNAP" -> baseParams
      "POOLREAP" -> baseParams & ppPoolDepositL .~ poolDeposit
      "RUPD" -> readParams (epochParams $ last $ arr env)
      "EPOCH" -> readParams (epochParams s)
      _ -> readParams (newEpochParams s)
    [u,acnt,ds,ps] = arr s
    [_,_,TList deposits,_] = arr u
    poolDeposit = case [coin d | TList [TList [TInt 1,_],d] <- deposits] of
      d:rest | all (== d) rest -> d
      _ -> error "expected uniform pool deposits"
    reap = S.PoolreapState (readUS pp mempty def u) (chainAcnt acnt)
      (withDelegators def (readP pp ps) (readD pp ds))
    slot = SlotNo $ narrow sig
