module Main where

import Codec.CBOR.Term (Term(..), encodeTerm)
import Codec.CBOR.Write (toLazyByteString, toStrictByteString)
import Control.Monad (unless)
import qualified Data.ByteString.Lazy as BS
import qualified Data.Text as Text
import qualified Certificates
import qualified Epochs
import qualified Governance
import qualified Transactions
import Wire

send :: [Term] -> IO ()
send = BS.putStr . toLazyByteString . encodeTerm . TList

text :: String -> Term
text = TString . Text.pack

emit :: Family -> IO ()
emit (Family rule name (Domain axes rows)) = do
  unless (all ((>0) . snd) axes && length rows == product (map snd axes)) $
    fail ("invalid domain " ++ rule ++ "/" ++ name)
  send [text rule, text name, TList [TList [text k,TInt n] | (k,n) <- axes]]
  mapM_ emitRow rows
  where
    payload = TBytes . toStrictByteString . encodeTerm
    emitRow (Row env st sig ext result) = send
      [payload env,payload st,payload sig,payload ext,TList $ case result of
        Nothing -> []
        Just (branch,out) -> [text branch,payload out]]

main :: IO ()
main = mapM_ emit (Certificates.families ++ Transactions.families ++
                   Governance.families ++ Epochs.families)
