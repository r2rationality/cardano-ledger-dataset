{-# LANGUAGE DataKinds, MultiParamTypeClasses, OverloadedStrings, RankNTypes #-}
module Blocks where

import Common
import Codec.CBOR.Term (Term(..))
import Transactions
import Epochs
import Cardano.Ledger.BaseTypes
import Cardano.Ledger.Block
import Cardano.Ledger.Conway.Core
import Cardano.Ledger.Shelley.LedgerState
import Cardano.Ledger.Shelley.Rules qualified as S
import Control.Monad (foldM)
import Data.Sequence.Strict qualified as Seq
import Data.Text (Text)
import Data.Word
import Lens.Micro

data Header = Header
  { issuer :: KeyHash BlockIssuer, slot :: SlotNo, version :: ProtVer,
    size :: Word32, digest :: Hash HASH EraIndependentBlockBody }

field :: Lens' Header a -> Lens' (Block Header E) a
field l = lens blockHeader (\b h -> b {blockHeader=h}) . l

instance EraBlockHeader Header E where
  blockIssuerBlockHeaderG = to (issuer . blockHeader)
  blockHeaderSizeBlockHeaderG = to (const 10)
  blockBodySizeBlockHeaderL = field $ lens size (\h n -> h {size=n})
  blockBodyHashBlockHeaderL = field $ lens digest (\h n -> h {digest=n})
  slotNoBlockHeaderL = field $ lens slot (\h n -> h {slot=n})
  protVerBlockHeaderL = field $ lens version (\h n -> h {version=n})

type NativeBlock = Block Header E

blockTransactions :: Term -> [Term]
blockTransactions (TList [_,TList ts,_,_]) = ts
blockTransactions _ = error "expected block"

readBlock :: PParams E -> Bool -> ScriptIds -> Term -> Either String NativeBlock
readBlock pp signed hashes j = do
  txs <- transactions signed hashes (blockTransactions j)
  let [TList [h,_],_,_,_] = arr j
      [TList [_,issuerId],_,slotNo,_,_] = arr h
      body = mkBasicBlockBody & txSeqBlockBodyL .~ Seq.fromList txs
      pv = pp ^. ppProtocolVersionL
      header = Header (key $ num issuerId) (SlotNo $ narrow slotNo)
        pv (fromIntegral $ blockBodySize pv body) (hashBlockBody body)
  pure (Block header body)

viewBody :: ScriptIds -> S.ShelleyBbodyState E -> Term
viewBody hashes (S.BbodyState ls made) = TList [viewLedger hashes ls,viewBlocks made]

blockRow :: Text -> Term -> Term -> Term -> Term -> Outcome
blockRow r env s sig external = either Skipped id $ do
  hashes <- scriptIds (head $ arr initialLedger) (concatMap blockTransactions signals)
  bs <- traverse (readBlock p signed hashes) signals
  pure $ case bs of
    [b] | r == "BBODY" -> runRule @(EraRule "BBODY" E) "block"
      (S.BbodyEnv p (chainAcnt $ last $ arr env))
      (S.BbodyState (ledger p hashes initialLedger) (blocks $ last $ arr s)) (BbodySignal b) (viewBody hashes)
    _ -> Compared "chain" $ fmap (viewNE hashes) $ foldM tickAndApply (readNE p hashes initial) bs
  where
    [TBool signed,_,_] = arr external
    signals = if r == "CHAINS" then arr sig else [sig]
    initial = head $ arr s
    initialLedger = if r == "BBODY" then initial else epochLedger
    [_,_,_,TList [_,_,epochLedger,_,_],_,_] = arr initial
    p = readParams $ if r == "BBODY" then enactParams (head $ arr env) else newEpochParams initial
    tickAndApply :: NewEpochState E -> NativeBlock -> Either String (NewEpochState E)
    tickAndApply n b = do
      ticked <- applyRule @(EraRule "TICK" E) () n (slot $ blockHeader b)
      let e = nesEs ticked
          before = S.BbodyState (esLState e) (nesBcur ticked)
          env' = S.BbodyEnv p (esChainAccountState e)
      S.BbodyState ls made <- applyRule @(EraRule "BBODY" E) env' before (BbodySignal b)
      pure ticked {nesEs=e {esLState=ls}, nesBcur=made}
