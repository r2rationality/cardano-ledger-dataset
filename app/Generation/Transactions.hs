module Transactions (families, reference, phase2) where

import Certificates (certCases)
import Fixtures
import Wire
import MAlonzo.Code.Ledger.Conway.Foreign.API hiding (gid)
import qualified MAlonzo.Code.Oracle as O

data Input = Input External UTxOEnv UTxOState Tx

basic :: Tx -> Input
basic = Input defaults uenv initial

run :: String -> Input -> Row
run r (Input x e@(MkUTxOEnv slot pp treasury) s t) =
  case r of
    "UTXOS" -> sample x (O.utxosStep f) e s t (if isValid t then "Scripts-Yes" else "Scripts-No")
    "UTXO" -> sample x (O.utxoStep f) e s t "UTXO-inductive"
    "UTXOW" -> sample x (O.utxowStep f) e s t "UTXOW-inductive"
    "LEDGER" -> sample x (O.ledgerStep f) (MkLEnv slot Nothing pp (enacted {esPparams = (pp,parent)}) treasury)
                  (O.SpecLState s [] c0) t (if isValid t then "LEDGER-V" else "LEDGER-I")
    _ -> error r
  where f = functions x

change :: (TxBody -> TxBody) -> Tx
change f = payment {body = f (body payment)}

limits :: Integer -> [Integer]
limits x = [x-1,x,x+1]

interval slot l u = Input defaults (uenv {ueSlot = slot}) initial $
  change (\b -> b {txVldt = (l,u)})

feesCase size delta mismatch donation = basic $
  (change (\b -> b {txFee = fee, txDonation = donation,
                    txOuts = [out (1000 - fee - donation + mismatch)]})) {txsize = size}
  where fee = size + 5 + delta

minCoin bytes delta collateral = Input (External True True bytes) uenv initial $
  change (\b -> if collateral then b {collateralReturn = Just (out amount)}
                  else b {txOuts = [out amount, out (990 - amount)]})
  where amount = 160 + bytes + delta

reference :: Integer -> Integer -> (UTxOState,Tx)
reference size fee = (st,t)
  where
    script = Left (HSTimelock (RequireSig 1) 23 size)
    st = initial {utxo = MkHSMap [((1,0),out 1000), ((1,1),(addr,(500,(Nothing,Just script))))]}
    t = change (\b -> b {refInputs = MkHSSet [(1,1)], txFee = fee, txOuts = [out (1000-fee)]})

native lock present bounds = Input defaults uenv s t
  where
    s = initial {utxo = one (1,0) (Left (BaseAddr 0 (ScriptObj 23) Nothing),(1000,(Nothing,Nothing)))}
    script = Left (HSTimelock lock 23 5)
    keys = if present then vkSigs (wits payment) else empty
    t = (change (\b -> b {txVldt = bounds}))
          {wits = (wits payment) {vkSigs = keys, scripts = MkHSSet [script]}}

phase2 :: HSLanguage -> Maybe (Either Integer Integer) -> Integer -> (UTxOState, Tx)
phase2 lang datum charge = (st,tx)
  where
    script = Right (MkHSPlutusScript 23 5 lang)
    locked = (Left (BaseAddr 0 (ScriptObj 23) Nothing), (1000,(datum,Nothing)))
    st = initial {utxo = MkHSMap [((1,0),locked), ((1,1),out 500)]}
    dats = case datum of
      Just (Right h) -> [h]
      _ -> []
    tx = (change (\b -> b {collateralInputs = MkHSSet [(1,1)], totalCollateral = Just charge,
                           collateralReturn = Just (out (500-charge)), scriptIntegrityHash = Just 0}))
      {wits = MkTxWitnesses (vkSigs (wits payment)) (MkHSSet [script]) (MkHSSet dats)
                (one (Spend,0) (9,(10,10)))}

scriptCase lang datum charge valid flag = Input (External True valid 20) uenv s (t {isValid = flag})
  where (s,t) = phase2 lang datum charge

collateralCase charge total inputs units =
  Input defaults uenv s (t {body = (body t) {totalCollateral = total, collateralInputs = MkHSSet inputs},
                           wits = (wits t) {txrdmrs = one (Spend,0) (9,units)}})
  where (s,t) = phase2 PV3 Nothing charge

scriptWitness lang variant feature = Input defaults env st (t {body = b, wits = w})
  where
    (st,t) = phase2 lang (Just (Right 7)) 15
    b0 = body t
    w0 = wits t
    env = if variant == "cost" then uenv {uePparams = params {ppCostmdlsAssoc = MkLanguageCostModels []}} else uenv
    b1 = case feature of
      "donation" -> b0 {txDonation = 1, txOuts = [out 989]}
      "treasury" -> b0 {currentTreasury = Just 100}
      "overlap" -> b0 {refInputs = txIns b0}
      _ -> b0
    b = if variant == "hash" then b1 {scriptIntegrityHash = Just 1} else b1
    w = case variant of
      "missing" -> w0 {scripts = MkHSSet []}
      "dats" -> w0 {txdats = MkHSSet []}
      "extra" -> w0 {txdats = MkHSSet [7,8]}
      "pointer" -> w0 {txrdmrs = one (Spend,1) (9,(10,10))}
      "redeemer" -> w0 {txrdmrs = empty}
      _ -> w0

witness signed signer keys ad hash0 = Input (External signed True 20) uenv initial tx
  where
    tx = (change (\b -> b {reqSignerHashes = MkHSSet signer, txADhash = hash0}))
           {txAD = ad, wits = (wits payment) {vkSigs = MkHSMap [(MkHSVKey k k,7) | k <- keys]}}

txDomains :: [(String,Domain Input)]
txDomains =
  [ ("interval", interval <$> axis "slot" [0..2] <*> bound "lower" <*> bound "upper")
  , ("conservation", feesCase <$> axis "bytes" ([5] ++ limits 100)
      <*> edge "fee" <*> edge "balance" <*> axis "donation" [0,1])
  , ("min-output", minCoin <$> axis "outputBytes" [0,20,255] <*> edge "amount" <*> flag "return")
  , ("refs", (\n fee -> uncurry (Input defaults uenv) (reference n fee))
      <$> axis "size" [0,4,5,6,9,10,11,12,13] <*> axis "fee" [9..34])
  , ("domains", (\ins refs coll -> basic (change (\b -> b {txIns = MkHSSet ins,
       refInputs = MkHSSet refs, collateralInputs = MkHSSet coll})))
       <$> inputs "spend" <*> inputs "reference" <*> inputs "collateral")
  , ("network", (\net tr a -> basic (change (\b -> b {txNetworkId = net, currentTreasury = tr,
       txOuts = [(a,(990,(Nothing,Nothing)))]})))
       <$> axis "network" [Nothing,Just 0,Just 1] <*> axis "treasury" [Nothing,Just 99,Just 100,Just 101]
       <*> axis "address" (addr : Left (BaseAddr 1 key Nothing) :
                           [Right (BootstrapAddr 0 1 n) | n <- limits 64]))
  , ("withdrawal", (\n x -> basic (change (\b -> b {txWithdrawals = one (RewardAddress n key) x,
       txOuts = [out (990+x)]}))) <$> axis "network" [0,1] <*> axis "amount" [0,1])
  , ("mint", (\m -> basic (change (\b -> b {mint = m, txOuts = [out (990+m)]}))) <$> axis "coin" [0,1])
  , ("value-size", (\n -> Input defaults (uenv {uePparams = params {ppMaxValSize = n}}) initial payment)
        <$> axis "limit" [0,1,2])
  , ("signatures", witness <$> flag "signed" <*> axis "required" [[],[1],[2]]
       <*> axis "witnesses" [[],[1],[2],[1,2]] <*> aux "data" <*> aux "hash")
  , ("timelocks", native <$> axis "script" locks <*> flag "key"
       <*> axis "interval" [(Nothing,Nothing),(Just 2,Just 3),(Just 1,Just 4)])
  , ("plutus", scriptCase <$> languages <*> axis "datum" [Nothing,Just (Left 7),Just (Right 7)]
       <*> axis "charge" (limits 15) <*> flag "plutus" <*> flag "isValid")
  , ("collateral", collateralCase <$> axis "charge" [14,15,16,500]
       <*> axis "total" [Nothing,Just 14,Just 15,Just 16]
       <*> axis "inputs" [[],[(1,1)],[(1,0),(1,1)]]
       <*> axis "units" [(9,10),(10,9),(10,10),(11,10),(10,11)])
  , ("script-witness", scriptWitness <$> languages
       <*> axis "variant" ["base","cost","hash","missing","dats","extra","pointer","redeemer"]
       <*> axis "feature" ["base","donation","treasury","overlap"])
  , ("deposits", (\deps c -> Input defaults uenv (initial {deposits = deps})
         (change (\b -> b {txCerts = [c]})))
       <$> axis "deposit" [empty, one (CredentialDeposit key) 2, one (DRepDeposit key) 3]
       <*> axis "cert" (map snd certCases))
  , ("width", (\amount -> Input defaults uenv (initial {utxo = one (1,0) (out amount)})
          (change (\b -> b {txOuts = [out (amount-10)]})))
       <$> axis "coin" (concatMap (limits . (2^)) [31,32,53,63,64 :: Int]))
  ]
  where
    bound k = axis k [Nothing,Just 0,Just 1,Just 2]
    aux k = axis k [Nothing,Just 7,Just 8]
    edge k = axis k [-1,0,1]
    flag k = axis k [False,True]
    languages = axis "language" [PV1,PV2,PV3]
    inputs k = axis k [[],[(1,0)],[(9,0)],[(1,0),(9,0)]]
    pair = [RequireSig 1, RequireSig 2]
    locks = [RequireAllOf [],RequireAnyOf [],RequireAllOf pair,RequireAnyOf pair,
             RequireSig 1,RequireSig 2] ++ [RequireMOf m pair | m <- [0..3]] ++
            [f i | f <- [RequireTimeStart,RequireTimeExpire], i <- [1..4]]

ledgerAction (cs,csDeposits) (certs,cost) vs ps delta signed =
  sample x (O.ledgerStep (functions x)) lenv st tx "LEDGER-V"
  where
    x = External signed True 20
    u = initial {deposits = MkHSMap ((GovActionDeposit gid,7) : csDeposits)}
    st = O.SpecLState u [(gid,actionState NoConfidence)] cs
    amount = 990 - cost - 7 * toInteger (length ps) + delta
    tx = change (\b -> b {txOuts = [out amount], txCerts = certs,
                           txGovVotes = vs, txGovProposals = ps})

contextCase lang feature = Input defaults uenv s (t {body = b})
  where
    (s,t) = phase2 lang (Just (Right 7)) 15
    b0 = body t
    b = case feature of
      "drep" -> b0 {txCerts = [Regdrep key 3 anchor0], txOuts = [out 987]}
      "delegate" -> b0 {txCerts = [Delegate key (Just VDelegAbstain) Nothing 0]}
      "committee" -> b0 {txCerts = [Ccreghot key Nothing]}
      "vote" -> b0 {txGovVotes = [voteFor DRep Yes]}
      "bootstrap" -> b0 {txOuts = [(Right (BootstrapAddr 0 1 32),(990,(Nothing,Nothing)))]}
      _ -> b0

poolKeys keys = basic $ (change (\b -> b
  {txCerts = [Regpool pid (pool {owners = MkHSSet [1,2]})], txOuts = [out 985]}))
  {wits = (wits payment) {vkSigs = MkHSMap [(MkHSVKey k k,7) | k <- keys]}}

families :: [Family]
families = [Family r n (run r <$> d) | r <- ["UTXOS","UTXO","UTXOW","LEDGER"], (n,d) <- txDomains] ++
  [ Family "UTXOW" "plutus-context" (run "UTXOW" <$> (contextCase
       <$> axis "language" [PV1,PV2,PV3]
       <*> axis "feature" ["base","drep","delegate","committee","vote","bootstrap"]))
  , Family "UTXOW" "pool-keys" (run "UTXOW" <$> (poolKeys
       <$> axis "keys" [[1],[1,2],[1,pid],[1,2,pid]]))
  , Family "LEDGER" "governance" (ledgerAction
      <$> axis "registration" [(c0,[]),(registered,[(CredentialDeposit key,2),
                                 (PoolDeposit pid,5),(DRepDeposit key,3)])]
      <*> axis "certificates" [([],0),([Reg key 2],2),([Dereg key (Just 2)],-2),
            ([Regdrep key 3 anchor0],3),([Deregdrep key 3],-3),
            ([Delegate key (Just VDelegAbstain) (Just pid) 0],0)]
      <*> axis "votes" [[],[voteFor DRep Yes],[voteFor DRep Abstain]]
      <*> axis "proposals" [[],[proposal Info],[proposal NoConfidence,proposal Info]]
      <*> axis "balance" [-1,0,1] <*> axis "signed" [False,True])
  , Family "LEDGERS" "sequences" (sequenceRow <$> axis "transactions" (sequencesUpTo 3 alphabet)) ]
  where
    alphabet = [payment, change (\b -> b {txIns = MkHSSet [(2,0)], txId = 3, txOuts = [out 980]}),
                payment {isValid = False}]
    sequenceRow xs = sample defaults (O.ledgersStep (functions defaults)) lenv initialL xs "LEDGERS"
