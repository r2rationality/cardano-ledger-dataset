{-# LANGUAGE OverloadedStrings #-}
module Fixtures where

import MAlonzo.Code.Ledger.Conway.Foreign.API hiding (gid)
import MAlonzo.Code.Oracle (SpecDState(..), SpecGState(..), SpecCertState(..), SpecLState(..))

empty :: HSMap k v
empty = MkHSMap []

one :: k -> v -> HSMap k v
one k v = MkHSMap [(k,v)]

key, other, cold, hot :: Credential
key = KeyHashObj 1
other = KeyHashObj 2
cold = KeyHashObj 3
hot = KeyHashObj 4

addr :: Addr
addr = Left (BaseAddr 0 key (Just key))

out :: Integer -> TxOut
out n = (addr, (n, (Nothing, Nothing)))

pid :: Integer
pid = 8

pool :: StakePoolParams
pool = StakePoolParams (MkHSSet [1]) 1 (1/10) 1 key

anchor0 :: Anchor
anchor0 = Anchor "urn:fixture" 12

reward :: RewardAddress
reward = RewardAddress 0 key

params :: PParams
params = MkPParams
  { ppMaxBlockSize = 1000, ppMaxTxSize = 100, ppMaxHeaderSize = 100
  , ppMaxTxExUnits = (10,10), ppMaxBlockExUnits = (15,15)
  , ppMaxValSize = 4, ppMaxCollateralInputs = 1, ppPv = (10,0)
  , ppA = 1, ppB = 5, ppKeyDeposit = 2, ppPoolDeposit = 5
  , ppMonetaryExpansion = 1/5, ppTreasuryCut = 1/10, ppCoinsPerUTxOByte = 1
  , ppPrices = (), ppMinFeeRefScriptCoinsPerByte = 3/2
  , ppMaxRefScriptSizePerTx = 12, ppMaxRefScriptSizePerBlock = 16
  , ppRefScriptCostStride = 5, ppRefScriptCostMultiplier = 6/5
  , ppMinUTxOValue = 0, ppEmax = 10, ppNopt = 2, ppA0 = 1/2
  , ppCollateralPercentage = 150
  , ppCostmdlsAssoc = MkLanguageCostModels [(PV1,()),(PV2,()),(PV3,())]
  , ppPoolThresholds = MkPoolThresholds t t t t t
  , ppDrepThresholds = MkDrepThresholds t t t t t t t t t t
  , ppCcMinSize = 1, ppCcMaxTermLength = 5
  , ppGovActionLifetime = 3, ppGovActionDeposit = 7, ppDrepDeposit = 3
  , ppDrepActivity = 4 }
  where t = 1/2

parent, gid :: GovActionID
parent = (0,0)
gid = (5,0)

enacted :: EnactState
enacted = MkEnactState (Just (one cold 10, 1/2),parent)
            ((1,Nothing),parent) ((10,0),parent) (params,parent) empty

d0 :: SpecDState
d0 = SpecDState empty empty empty

p0 :: PState
p0 = MkPState empty empty empty

g0 :: SpecGState
g0 = SpecGState empty empty

c0 :: SpecCertState
c0 = SpecCertState d0 p0 g0

registered :: SpecCertState
registered = SpecCertState
  (SpecDState (one key (VDelegCredential key)) (one key pid) (one key 0))
  (MkPState (one pid pool) empty empty)
  (SpecGState (one key 10) (one cold (Just hot)))

certEnv :: CertEnv
certEnv = MkCertEnv 2 params [] empty (MkHSSet [cold])

initial :: UTxOState
initial = MkUTxOState (one (1,0) (out 1000)) 5 empty 3

initialL :: SpecLState
initialL = SpecLState initial [] c0

lenv :: LEnv
lenv = MkLEnv 2 Nothing params enacted 100

uenv :: UTxOEnv
uenv = MkUTxOEnv 2 params 100

payment :: Tx
payment = MkTx
  (MkTxBody (MkHSSet [(1,0)]) (MkHSSet []) (MkHSSet []) Nothing Nothing
    [out 990] 2 [] 10 empty (Nothing,Nothing) Nothing 0 [] []
    Nothing Nothing 0 (MkHSSet []) Nothing)
  (MkTxWitnesses (one (MkHSVKey 1 1) 7) (MkHSSet []) (MkHSSet []) empty)
  5 True Nothing

voteFor :: GovRole -> Vote -> GovVote
voteFor role v = MkGovVote gid (role,who) v Nothing
  where who = case role of
          CC -> hot
          DRep -> key
          SPO -> KeyHashObj pid

noVotes :: GovVotes
noVotes = GovVotes empty empty empty

actionState :: GovAction -> GovActionState
actionState action = MkGovActionState noVotes reward 2 action parent

proposal :: GovAction -> GovProposal
proposal action = MkGovProposal action parent Nothing 7 reward anchor0
