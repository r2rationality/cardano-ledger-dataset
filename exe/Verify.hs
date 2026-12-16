{-# LANGUAGE OverloadedStrings #-}
module Main where

import Blocks
import Certificates
import Common
import Epochs
import Governance
import Transactions
import Codec.CBOR.Read (deserialiseFromBytes)
import Codec.CBOR.Term (Term(..), decodeTerm, encodeTerm)
import Codec.CBOR.Write (toStrictByteString)
import Control.Exception (SomeException, displayException, evaluate, try)
import Control.Monad (unless)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Text (Text)
import Data.Text qualified as Text

dispatch :: Text -> Term -> Term -> Term -> Term -> Outcome
dispatch r env s sig external
  | r `elem` ["CERT","CERTS","DELEG","GOVCERT","POOL","PRE-CERT"] = certRow r env s sig
  | r `elem` ["ENACT","GOV","GOVS","RATIFY","RATIFIES"] = govRow r env s sig
  | r `elem` ["UTXOS","UTXO","UTXOW","LEDGER","LEDGERS"] = txRow r env s sig external
  | r `elem` ["BBODY","CHAIN","CHAINS"] = blockRow r env s sig external
  | otherwise = epochRow r env s sig

text :: String -> Term
text = TString . Text.pack

reply :: Outcome -> [Term]
reply (Skipped why) = [TString "skip",text why]
reply (Compared scope result) = case result of
  Left why -> [TString "rejected",text scope,text why]
  Right st -> [TString "accepted",text scope,st]

replay :: BL.ByteString -> IO ()
replay bytes = unless (BL.null bytes) $ do
  case deserialiseFromBytes decodeTerm bytes of
    Left err -> fail (show err)
    Right (rest,TList [TString ident,env,s,sig,external]) -> do
      let rule = Text.takeWhile (/= '/') ident
          encode = toStrictByteString . encodeTerm . TList . (TString ident :)
      result <- try $ evaluate $ encode $ reply $ dispatch rule env s sig external
      BS.putStr $ case result of
        Left (e :: SomeException) -> encode [TString "error",text $ displayException e]
        Right response -> response
      replay rest
    Right _ -> fail "expected a five-field CBOR request"

main :: IO ()
main = BL.getContents >>= replay
