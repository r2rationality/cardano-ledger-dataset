{-# LANGUAGE DataKinds, OverloadedStrings, PatternSynonyms #-}
module Certificates where

import Common
import Codec.CBOR.Term (Term(..))
import Cardano.Ledger.Address
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Coin
import Cardano.Ledger.Compactible
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Conway.Governance
import Cardano.Ledger.Conway.Rules
import Cardano.Ledger.Conway.State
import Cardano.Ledger.Conway.TxCert
import Cardano.Ledger.Shelley.Rules qualified as S
import Data.Default
import Data.Map.Strict qualified as M
import Data.Sequence qualified as Seq
import Data.Set qualified as Set
import Data.Text (Text)
import Lens.Micro hiding (strict)

rep :: Term -> DRep
rep (TList [TInt 0,c]) = DRepCredential (cred c)
rep (TList [TInt 1]) = DRepAlwaysAbstain
rep (TList [TInt 2]) = DRepAlwaysNoConfidence
rep _ = error "invalid delegatee"

repTerm :: DRep -> Term
repTerm (DRepCredential c) = TList [TInt 0,credential c]
repTerm DRepAlwaysAbstain = TList [TInt 1]
repTerm DRepAlwaysNoConfidence = TList [TInt 2]

pool :: Integer -> Term -> StakePoolParams
pool n v = StakePoolParams (key n) (VRFVerKeyHash (hashAt 32 n)) SNothing
  (coin pledge) (coin cost) (bounded $ fraction margin)
  (AccountAddress Testnet (AccountId $ cred reward))
  (Set.fromList (map (key . num) (arr owners))) mempty SNothing
  where [owners,cost,margin,pledge,reward] = arr v

poolTerm :: StakePoolParams -> Term
poolTerm p = TList
  [TList $ map keyId (Set.toList $ sppOwners p), coinTerm (sppCost p),
   fractionTerm (unboundRational $ sppMargin p), coinTerm (sppPledge p),
   credential (unAccountId $ aaId $ sppAccountAddress p)]

certificate :: Term -> Either String (ConwayTxCert E)
certificate x = case arr x of
  [TInt 2,c,v,p,d] -> case mkDelegatee (optional (key . num) p) (optional rep v) of
    Nothing -> Left "delegation has neither target"
    Just delegatee -> deleg $ if num d == 0 then ConwayDelegCert (cred c) delegatee
                            else ConwayRegDelegCert (cred c) delegatee (coin d)
  [TInt 0,c,d] -> deleg $ ConwayRegCert (cred c) (if num d == 0 then SNothing else SJust $ coin d)
  [TInt 1,c,d] -> deleg $ ConwayUnRegCert (cred c) (strict coin d)
  [TInt 3,p,v] -> Right $ ConwayTxCertPool $ RegPool (pool (num p) v)
  [TInt 4,p,e] -> Right $ ConwayTxCertPool $ RetirePool (key (num p)) (epoch e)
  [TInt 5,c,d,_] -> gov $ if num d == 0 then ConwayUpdateDRep (cred c) SNothing
                              else ConwayRegDRep (cred c) (coin d) SNothing
  [TInt 6,c,d] -> gov $ ConwayUnRegDRep (cred c) (coin d)
  [TInt 7,c,TNull] -> gov $ ConwayResignCommitteeColdKey (cred c) SNothing
  [TInt 7,c,h] -> gov $ ConwayAuthCommitteeHotKey (cred c) (cred h)
  _ -> error "unknown certificate"
  where
    deleg = Right . ConwayTxCertDeleg
    gov = Right . ConwayTxCertGov

poolState :: PParams E -> Term -> M.Map (KeyHash StakePool) StakePoolState
poolState pp pools = M.fromList
  [(key (num k),mkStakePoolState (compactCoinOrError $ pp ^. ppPoolDepositL) mempty (pool (num k) v)) | (k,v) <- pairs pools]

readP :: PParams E -> Term -> PState E
readP pp p = def {psStakePools=poolState pp pools, psRetiring=entries (key . num) epoch retiring,
               psFutureStakePoolParams=M.fromList [(key (num k),pool (num k) v) | (k,v) <- pairs future]}
  where [pools,future,retiring] = arr p

readD :: PParams E -> Term -> DState E
readD pp d = (def :: DState E) {dsAccounts=ConwayAccounts (M.mapWithKey make balances)}
  where
    [voteDelegs,stakeDelegs,rewards] = arr d
    balances = entries cred (compactCoinOrError . coin) rewards
    stakes = entries cred (key . num) stakeDelegs
    dreps = entries cred rep voteDelegs
    make k b = ConwayAccountState b (compactCoinOrError $ pp ^. ppKeyDepositL) (M.lookup k stakes) (M.lookup k dreps)

drep :: PParams E -> EpochNo -> DRepState
drep pp e = DRepState e SNothing (compactCoinOrError $ pp ^. ppDRepDepositL) mempty

readCS :: PParams E -> Term -> ConwayCertState E
readCS pp x = withDelegators vs (readP pp ps) (readD pp ds)
  where
    [ds,ps,TList [dreps,hotKeys]] = arr x
    vs = VState (entries cred (drep pp . epoch) dreps) (CommitteeState (entries cred auth hotKeys)) (EpochNo 0)
    auth TNull = CommitteeMemberResigned SNothing
    auth h = CommitteeHotCredential (cred h)

withDelegators :: VState E -> PState E -> DState E -> ConwayCertState E
withDelegators vs ps ds = ConwayCertState
  (vs {vsDReps=M.mapWithKey addDrep (vsDReps vs)})
  (ps {psStakePools=M.mapWithKey addPool (psStakePools ps)}) ds
  where
    accounts = caStates (dsAccounts ds)
    addPool k p = p {spsDelegators=M.keysSet $ M.filter ((== Just k) . casStakePoolDelegation) accounts}
    addDrep k d = d {drepDelegs=M.keysSet $ M.filter ((== Just (DRepCredential k)) . casDRepDelegation) accounts}

writeP :: PState E -> Term
writeP p = TList
  [mapping keyId poolTerm (M.mapWithKey (stakePoolStateToStakePoolParams Testnet) $ psStakePools p),
   mapping keyId poolTerm (psFutureStakePoolParams p), mapping keyId epochTerm (psRetiring p)]

writeD :: DState E -> Term
writeD d = TList
  [mapping credential repTerm (M.mapMaybe casDRepDelegation accounts),
   mapping credential keyId (M.mapMaybe casStakePoolDelegation accounts),
   mapping credential (coinTerm . fromCompact . casBalance) accounts]
  where accounts = caStates (dsAccounts d)

writeCS :: ConwayCertState E -> Term
writeCS (ConwayCertState vs ps ds) =
  TList [writeD ds,writeP ps,TList
    [mapping credential (epochTerm . binOpEpochNo (+) (vsNumDormantEpochs vs) . drepExpiry) (vsDReps vs),
     mapping credential auth (csCommitteeCreds $ vsCommitteeState vs)]]
  where
    auth (CommitteeMemberResigned _) = TNull
    auth (CommitteeHotCredential c) = credential c

certRow :: Text -> Term -> Term -> Term -> Outcome
certRow r env s sig
  | r == "CERTS" || r == "PRE-CERT" = either Skipped runCerts (traverse certificate signals)
  | otherwise = either Skipped runCert (certificate sig)
  where
    signals = if r == "CERTS" then arr sig else []
    runCerts certs = runRule @(EraRule "CERTS" E) "state"
      (CertsEnv tx pp now committee mempty) cs (Seq.fromList certs) writeCS
    runCert cert = case (r,cert) of
      ("DELEG",ConwayTxCertDeleg c) ->
        runRule @(EraRule "DELEG" E) "state" (ConwayDelegEnv pp pools) delegState c (writeD . conwayCertDState)
      ("POOL",ConwayTxCertPool c) ->
        runRule @(EraRule "POOL" E) "state" (S.PoolEnv (EpochNo 2) pp) (readP pp s) c writeP
      ("GOVCERT",ConwayTxCertGov c) ->
        runRule @(EraRule "GOVCERT" E) "state" (ConwayGovCertEnv pp now committee mempty) cs c writeCS
      ("CERT",_) -> runRule @(EraRule "CERT" E) "state" (CertEnv pp now committee mempty) cs cert writeCS
      _ -> Skipped "outside native certificate signal type"
    pp = readParams $ case r of
      "POOL" -> env
      "DELEG" -> head (arr env)
      _ -> params
    cs = readCS pp s
    [current,params,ballots,withdrawals,cold] = arr env
    now = epoch current
    committee = SJust (Committee (M.fromList [(cred c,EpochNo 10) | c <- arr cold]) (bounded (1/2)))
    [_,registered,delegatees] = arr env
    pools = poolState pp registered
    ds = M.fromList [(cred c,drep pp (EpochNo 2)) | c <- arr delegatees]
    delegState = withDelegators (def {vsDReps=ds}) (def {psStakePools=pools}) (readD pp s)
    tx = mkBasicTx $ mkBasicTxBody
      & withdrawalsTxBodyL .~ Withdrawals (entries account coin withdrawals)
      & votingProceduresTxBodyL .~ votes (arr ballots)
