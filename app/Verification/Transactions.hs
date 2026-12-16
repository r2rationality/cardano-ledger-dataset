{-# LANGUAGE DataKinds, OverloadedStrings, PatternSynonyms #-}
module Transactions where

import Common
import Codec.CBOR.Term (Term(..), encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Data.List (sortOn)
import Certificates
import Governance
import Cardano.Ledger.Address
import Cardano.Ledger.Allegra.Scripts qualified as A
import Cardano.Ledger.Shelley.Scripts qualified as S
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Coin
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Conway.Governance
import Cardano.Ledger.Conway.State
import Cardano.Ledger.Credential
import Cardano.Ledger.Hashes
import Cardano.Ledger.Keys
import Cardano.Ledger.Mary.Value (MaryValue(..))
import Cardano.Ledger.Shelley.API.Mempool (ApplyTx(..))
import Cardano.Ledger.Shelley.LedgerState
import Cardano.Ledger.Shelley.Rules qualified as S
import Cardano.Ledger.TxIn
import Data.Coerce
import Data.Default
import Data.Maybe (maybeToList)
import Data.Map.Strict qualified as M
import Data.OSet.Strict qualified as OS
import Data.Sequence qualified as Seq
import Data.Sequence.Strict qualified as SeqS
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Word
import Lens.Micro hiding (strict)

timelock :: Term -> NativeScript E
timelock t = case arr t of
  [TInt 0,k] -> S.RequireSignature (key (num k))
  [TInt 1,xs] -> S.RequireAllOf (children xs)
  [TInt 2,xs] -> S.RequireAnyOf (children xs)
  [TInt 3,n,xs] -> S.RequireMOf (narrow n) (children xs)
  [TInt 4,x] -> A.RequireTimeStart (SlotNo $ narrow x)
  [TInt 5,x] -> A.RequireTimeExpire (SlotNo $ narrow x)
  _ -> error "unknown timelock"
  where children = SeqS.fromList . map timelock . arr

type ScriptIds = M.Map Integer ScriptHash

nativeScript :: Term -> Script E
nativeScript (TList [TInt 0,TList [lock,_,_]]) = fromNativeScript (timelock lock)
nativeScript _ = error "expected timelock"

out :: ScriptIds -> Term -> TxOut E
out hashes x = mkBasicTxOut address (MaryValue (coin value) mempty)
  & referenceScriptTxOutL .~ strict nativeScript ref
  where
    [TList [TInt 0,TList [net,payment,stake]],TList [value,TList [TNull,ref]]] = arr x
    pay = case payment of
      TList [TInt 1,i] | Just h <- M.lookup (num i) hashes -> ScriptHashObj h
      _ -> cred payment
    address = Addr (network net) pay (maybe StakeRefNull StakeRefBase (optional cred stake))

txIn :: M.Map Integer TxId -> Term -> TxIn
txIn ids x = mkTxInPartial (M.findWithDefault (txIdAt i) i ids) (num index)
  where [tx,index] = arr x
        i = num tx

readUS :: PParams E -> ScriptIds -> Proposals E -> Term -> UTxOState E
readUS p hashes ps u = smartUTxOState p utxo total (coin fees) gs (coin donations)
  where
    [outputs,fees,deposits,donations] = arr u
    utxo = UTxO $ entries (txIn mempty) (out hashes) outputs
    total = foldMap (coin . last . arr) $ arr deposits
    gs = (def :: ConwayGovState E) {cgsProposals=ps, cgsCommittee=committee0,
          cgsCurPParams=p, cgsPrevPParams=p, cgsConstitution=ensConstitution (enacted p)}

viewUS :: ScriptIds -> UTxOState E -> Term
viewUS hashes u = TList [coinTerm (utxosFees u),coinTerm (utxosDonation u),coinTerm (utxosDeposited u),
  TList $ sortOn (toStrictByteString . encodeTerm) [viewOutput inverse i o | (TxIn _ i,o) <- M.toList $ unUTxO $ utxosUtxo u]]
  where inverse = M.fromList [(h,i) | (i,h) <- M.toList hashes]

viewOutput :: M.Map ScriptHash Integer -> TxIx -> TxOut E -> Term
viewOutput inverse i o = case o ^. addrTxOutL of
  Addr net pay stake -> TList [number (unTxIx i), TInt (if net == Testnet then 0 else 1),
                               payment pay, staking stake, coinTerm (o ^. coinTxOutL)]
  _ -> error "unexpected bootstrap output"
  where
    payment (ScriptHashObj h) | Just n <- M.lookup h inverse = TList [TInt 1,number n]
    payment c = credential c
    staking StakeRefNull = TNull
    staking (StakeRefBase c) = credential c
    staking _ = error "unexpected pointer output"

viewLedger :: ScriptIds -> LedgerState E -> Term
viewLedger hashes ls = TList [viewUS hashes (lsUTxOState ls),writeCS (lsCertState ls),
   TInt $ length (proposalsActions $ cgsProposals $ utxosGovState $ lsUTxOState ls)]

type NativeTx = Tx TopTx E

transaction :: Bool -> ScriptIds -> M.Map Integer TxId -> Term -> Either String (Integer,NativeTx)
transaction signed hashes ids tx
  | integrity /= TNull = Left "abstract Plutus script and integrity hash"
  | num mint /= 0 = Left "native coin cannot be minted"
  | otherwise = do
      certs <- traverse certificate $ arr certificates
      let body = mkBasicTxBody
            & inputsTxBodyL .~ inputs spend
            & referenceInputsTxBodyL .~ inputs refs
            & collateralInputsTxBodyL .~ inputs collateral
            & collateralReturnTxBodyL .~ strict (out hashes) change
            & totalCollateralTxBodyL .~ strict coin total
            & feeTxBodyL .~ coin fee
            & outputsTxBodyL .~ SeqS.fromList (map (out hashes) outputs)
            & vldtTxBodyL .~ ValidityInterval (slot lower) (slot upper)
            & certsTxBodyL .~ SeqS.fromList certs
            & withdrawalsTxBodyL .~ Withdrawals (entries account coin withdrawals)
            & reqSignerHashesTxBodyL .~ Set.fromList (map (key . num) $ arr signers)
            & networkIdTxBodyL .~ strict network net
            & currentTreasuryValueTxBodyL .~ strict coin treasury
            & treasuryDonationTxBodyL .~ coin donation
            & votingProceduresTxBodyL .~ votes (arr ballots)
            & proposalProceduresTxBodyL .~ OS.fromList (map proposal $ arr proposalsIn)
            & auxDataHashTxBodyL .~ strict auxHash declaredHash
          hash = if signed then hashAnnotated body else unsafeMakeSafeHash (hashAt 32 0)
          wit k = WitVKey (verificationKey k) (coerce $ signedDSIGN (signingKey k) (extractHash hash))
          native = mkBasicTx body
            & auxDataTxL .~ strict (const aux) auxiliary
            & isPhase2ValidTxL .~ (if valid then Phase2Valid else Phase2Invalid)
            & witsTxL . addrTxWitsL .~ Set.fromList [wit (num $ head $ arr k) | (k,_) <- pairs signatures]
            & witsTxL . scriptTxWitsL .~ M.fromList [(hashScript a,a) | a <- map nativeScript scripts]
      pure (num txid,native)
  where
    [b,TList [signatures,TList scripts,_,_],TBool valid,auxiliary,_] = arr tx
    [spend,refs,TList outputs,fee,mint,TList [lower,upper],certificates,withdrawals,
     ballots,proposalsIn,donation,treasury,declaredHash,net,txid,collateral,change,total,
     signers,integrity] = arr b
    inputs = Set.fromList . map (txIn ids) . arr
    slot = strict (SlotNo . narrow)
    aux = mkBasicTxAuxData @E
    auxHash x | x == auxiliary = hashTxAuxData aux
              | otherwise = TxAuxDataHash (unsafeMakeSafeHash (hashAt 32 (num x)))

scriptIds :: Term -> [Term] -> Either String ScriptIds
scriptIds u signals = do
  refs <- traverse reference (map snd (pairs $ head $ arr u) ++ concatMap created signals)
  scripts <- traverse identify (concatMap witnesses signals ++ concat refs)
  let hashes = M.fromList scripts
  if any (\(i,h) -> hashes M.! i /= h) scripts || Set.size (Set.fromList $ M.elems hashes) /= M.size hashes
    then Left "ambiguous timelock identifier"
    else Right hashes
  where
    created tx = arr (body !! 2) ++ maybeToList (optional id $ body !! 16)
      where body = arr $ head $ arr tx
    reference (TList [TList [TInt 0,_],TList [value,TList [TNull,ref]]])
      | num value > toInteger (maxBound :: Word64) = Left "coin exceeds Word64"
      | otherwise = Right $ maybeToList (optional id ref)
    reference (TList [TList [TInt 1,_],_]) = Left "bootstrap address attributes"
    reference _ = Left "abstract Plutus datum"
    witnesses (TList [_,TList [_,TList xs,_,_],_,_,_]) = xs
    witnesses _ = error "malformed transaction"
    identify x@(TList [TInt 0,TList [_,i,_]]) = Right (num i,hashScript $ nativeScript x)
    identify _ = Left "abstract Plutus script and integrity hash"

transactions :: Bool -> ScriptIds -> [Term] -> Either String [NativeTx]
transactions signed hashes = go mempty
  where
    go _ [] = Right []
    go ids (j:js) = do
      (txid,t) <- transaction signed hashes ids j
      rest <- go (M.insert txid (txIdTx t) ids) js
      pure (t:rest)

txRow :: Text -> Term -> Term -> Term -> Term -> Outcome
txRow r env s sig external = either Skipped id $ do
  hashes <- scriptIds u signals
  ts <- transactions signed hashes signals
  pure $ replay hashes ts
  where
    replay hashes ts
      | r == "LEDGERS" = runRule @(EraRule "LEDGERS" E) "ledger"
          (S.LedgersEnv slot (EpochNo 0) p acnt) ls (Seq.fromList ts) (viewLedger hashes)
      | [t] <- ts =
          let ann = mkStAnnTx (epochInfo globals) (systemStart globals) p (utxosUtxo us) mempty t
              ue = S.UtxoEnv slot p cs
          in case r of
            "UTXOS" -> runRule @(EraRule "UTXOS" E) "decision" () () ann (const TNull)
            "UTXO" -> runRule @(EraRule "UTXO" E) "utxo" ue us ann (viewUS hashes)
            "UTXOW" -> runRule @(EraRule "UTXOW" E) "utxo" ue us ann (viewUS hashes)
            "LEDGER" -> runRule @(EraRule "LEDGER" E) "ledger"
              (S.LedgerEnv slot Nothing (mkTxIxPartial 0) p acnt) ls ann (viewLedger hashes)
            _ -> error "unknown transaction rule"
      | otherwise = error "expected one transaction"
      where
        us = readUS p hashes ps u
        ls = LedgerState us cs
    ledger = r == "LEDGER" || r == "LEDGERS"
    signals = if r == "LEDGERS" then arr sig else [sig]
    [TBool signed,_,_] = arr external
    (u,ps,cs) = if ledger then let [us,gov,cert] = arr s in (us,proposals p $ arr gov,readCS p cert)
                          else (s,def,def)
    acnt = ChainAccountState (coin $ last $ arr env) (Coin 0)
    slot = SlotNo $ narrow $ head $ arr env
    params = case arr env of
      [_,paramsIn,_] -> paramsIn
      [_,_,paramsIn,es,_] | paramsIn == enactParams es -> paramsIn
      _ -> error "inconsistent transaction parameters"
    p = readParams params
