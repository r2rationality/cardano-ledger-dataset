{-# LANGUAGE DataKinds, OverloadedStrings, PatternSynonyms #-}
module Governance where

import Common
import Codec.CBOR.Term (Term(..))
import Certificates
import Cardano.Crypto.Hash.Class qualified as H
import Cardano.Ledger.Address
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Coin
import Cardano.Ledger.Compactible (fromCompact)
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Conway.Governance
import Cardano.Ledger.Conway.Rules
import Cardano.Ledger.Conway.State
import Cardano.Ledger.Credential (Credential(..))
import Cardano.Ledger.Hashes
import Cardano.Ledger.TxIn
import Data.ByteString qualified as BS
import Data.Default
import Data.Foldable (toList)
import Data.List (foldl')
import Data.Map.Strict qualified as M
import Data.Maybe
import Data.OSet.Strict qualified as OS
import Data.Sequence.Strict qualified as Seq
import Data.Set qualified as Set
import Data.Text (Text)
import Lens.Micro hiding (strict)

aid :: GovActionId -> Term
aid (GovActionId (TxId h) (GovActionIx i)) =
  TList [number $ BS.head $ H.hashToBytes $ extractHash h,number i]

origin :: Term
origin = TList [TInt 0,TInt 0]
prev :: Term -> StrictMaybe (GovPurposeId p)
prev j | j == origin = SNothing
       | otherwise = SJust (GovPurposeId $ actionId j)
prevTerm :: StrictMaybe (GovPurposeId p) -> Term
prevTerm SNothing = origin
prevTerm (SJust p) = aid (unGovPurposeId p)
policy :: Term -> StrictMaybe ScriptHash
policy = strict (ScriptHash . hashAt 28 . num)
committee0 :: StrictMaybe (Committee E)
committee0 = SJust $ Committee (M.singleton (KeyHashObj $ key 3) (EpochNo 10)) (bounded (1/2))

update :: Term -> PParamsUpdate E
update = foldl' setField def . zip [0 :: Int ..] . arr
  where
    setField :: PParamsUpdate E -> (Int,Term) -> PParamsUpdate E
    setField p (_,TNull) = p
    setField p (1,n) = p & ppuMaxTxSizeL .~ SJust (narrow n)
    setField p (8,n) = p & ppuTxFeePerByteL .~ SJust (CoinPerByte $ compactCoinOrError $ coin n)
    setField p (24,n) = p & ppuNOptL .~ SJust (narrow n)
    setField p (30,n) = p & ppuGovActionDepositL .~ SJust (coin n)
    setField p (32,n) = p & ppuDRepActivityL .~ SJust (EpochInterval $ narrow n)
    setField _ (i,_) = error ("unsupported protocol update field " ++ show i)

action :: Term -> Term -> Term -> GovAction E
action x parent pol = case arr x of
  [TInt 0,u] -> ParameterChange (prev parent) (update u) (policy pol)
  [TInt 1,TList [v,i]] ->
    HardForkInitiation (prev parent) $ ProtVer (fromJust $ mkVersion32 $ narrow v) (narrow i)
  [TInt 2,w] -> TreasuryWithdrawals (entries account coin w) (policy pol)
  [TInt 3] -> NoConfidence (prev parent)
  [TInt 4,m,r,q] -> UpdateCommittee (prev parent) (Set.fromList $ map cred $ arr r)
                           (entries cred epoch m) (bounded $ fraction q)
  [TInt 5,h,s] -> NewConstitution (prev parent) $ Constitution
    (def {anchorDataHash = unsafeMakeSafeHash $ hashAt 32 (num h)}) (policy s)
  [TInt 6] -> InfoAction
  _ -> error "unknown governance action"

proposal :: Term -> ProposalProcedure E
proposal p = ProposalProcedure (coin deposit) (account reward) (action a parent pol) def
  where [a,parent,pol,deposit,reward,_] = arr p

gas :: PParams E -> Term -> GovActionState E
gas pp x = GovActionState (actionId k)
  (entries cred voteOf cc) (entries cred voteOf dreps) (entries (key . num) voteOf pools)
  (ProposalProcedure (pp ^. ppGovActionDepositL) (account reward) (action a parent TNull) def)
  (EpochNo 0) (epoch expiry)
  where [k,TList [TList [cc,dreps,pools],reward,expiry,a,parent]] = arr x

proposals :: PParams E -> [Term] -> Proposals E
proposals pp = foldl' (\p x -> fromJust $ proposalsAddAction (gas pp x) p) def

viewVote :: Vote -> Term
viewVote VoteNo = TInt 0
viewVote VoteYes = TInt 1
viewVote Abstain = TInt 2

viewGov :: Proposals E -> Term
viewGov ps = TList (map view $ toList $ proposalsActions ps)
  where
    view g = TList [aid (gasId g),epochTerm (gasExpiresAfter g),
                    mapping credential viewVote (gasCommitteeVotes g),
                    mapping credential viewVote (gasDRepVotes g),
                    mapping keyId viewVote (gasStakePoolVotes g)]

enacted :: PParams E -> EnactState E
enacted pp = (def :: EnactState E) {ensCommittee=committee0, ensCurPParams=pp, ensPrevPParams=pp,
               ensConstitution=Constitution
                 (def {anchorDataHash=unsafeMakeSafeHash (hashAt 32 1)}) SNothing}

viewEnact :: EnactState E -> Term
viewEnact es = TList
  [TList [prevTerm (grPParamUpdate roots), prevTerm (grHardFork roots),
          prevTerm (grCommittee roots), prevTerm (grConstitution roots)],
   case ensCommittee es of
     SNothing -> TNull
     SJust c -> mapping credential epochTerm (committeeMembers c),
   mapping credential coinTerm (ensWithdrawals es),
   number $ BS.head (H.hashToBytes $ extractHash $ anchorDataHash $ constitutionAnchor $ ensConstitution es),
   TList [number (getVersion32 major),number minor],
   TList [coinTerm (fromCompact $ unCoinPerByte $ p ^. ppTxFeePerByteL), number (p ^. ppMaxTxSizeL),
          number (p ^. ppNOptL), coinTerm (p ^. ppGovActionDepositL), number activity]]
  where
    roots = ensPrevGovActionIds es
    p = ensCurPParams es
    ProtVer major minor = p ^. ppProtocolVersionL
    EpochInterval activity = p ^. ppDRepActivityL

ratEnv :: PParams E -> Term -> RatifyEnv E
ratEnv pp e = RatifyEnv def pd (entries rep (compactCoinOrError . coin) stake)
  (entries cred (drep pp . epoch) dreps) (epoch current)
  (CommitteeState (entries cred auth hotKeys)) accounts (poolState pp pools)
  where
    [TList [stake,distribution],current,dreps,hotKeys,_,pools,delegatees] = arr e
    ps = pairs distribution
    total = max 1 (sum $ map (num . snd) ps)
    pd = PoolDistr (M.fromList [(key (num i),IndividualPoolStake
          (fromInteger (num v) / fromInteger total) (compactCoinOrError (coin v))
          (VRFVerKeyHash (hashAt 32 (num i))) SNothing) | (i,v) <- ps]) (unsafeNonZero (Coin total))
    auth TNull = CommitteeMemberResigned SNothing
    auth h = CommitteeHotCredential (cred h)
    accounts = ConwayAccounts $ entries cred
      (\v -> ConwayAccountState mempty (compactCoinOrError (pp ^. ppKeyDepositL)) Nothing (Just (rep v))) delegatees

viewRat :: RatifyState E -> Term
viewRat r = TList [viewEnact (rsEnactState r), TBool (rsDelayed r),
  TList $ map aid (map gasId (toList $ rsEnacted r) ++ Set.toList (rsExpired r))]

govRow :: Text -> Term -> Term -> Term -> Outcome
govRow "ENACT" env s sig = runRule @(EraRule "ENACT" E) "enact" ()
  initial (EnactSignal (actionId gid) (action sig origin TNull)) viewEnact
  where
    [gid,treasury,_] = arr env
    initial = (enacted (readParams $ enactParams s))
      {ensTreasury=coin treasury, ensWithdrawals=entries (unAccountId . aaId . account) coin (last $ arr s)}
govRow r env s sig
  | r == "RATIFY" || r == "RATIFIES" = runRule @(EraRule "RATIFY" E) "ratify" (ratEnv pp env)
        (RatifyState initial mempty mempty delayed)
        (RatifySignal $ Seq.fromList $ map (gas pp) signals) viewRat
  where
    [prior,TList [],TBool delayed] = arr s
    [_,_,_,_,treasury,_,_] = arr env
    pp = readParams (enactParams prior)
    initial = (enacted pp) {ensTreasury=coin treasury}
    signals = if r == "RATIFIES" then arr sig else [sig]
govRow r env s sig
  | params /= enactParams enact = Skipped "inconsistent governance parameters"
  | any unsupportedPolicy proposalsIn = Skipped "action cannot carry a policy hash"
  | length proposalsIn /= length props = Skipped "duplicate proposal collapsed by native ordered set"
  | length votesIn /= sum (map M.size (M.elems (unVotingProcedures vs))) = Skipped "duplicate native voter and action"
  | otherwise = runRule @(EraRule "GOV" E) "gov"
      (GovEnv (txIdAt (num txid)) (epoch current) pp SNothing (readCS pp cs) committee0)
      (proposals pp (arr s)) (GovSignal vs props mempty) viewGov
  where
    pp = readParams params
    signals = if r == "GOVS" then arr sig else [sig]
    e = if r == "GOV" then head (arr env) else env
    [txid,current,params,_,enact,cs,_] = arr e
    proposalsIn = [p | TList [TInt 1,p] <- signals]
    unsupportedPolicy x = pol /= TNull && kind `notElem` [0,2]
      where TList (TList (TInt kind:_) : _ : pol : _) = x
    votesIn = [v | TList [TInt 0,v] <- signals]
    props = OS.fromList $ map proposal proposalsIn
    vs = votes votesIn
