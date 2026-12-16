module Governance (families, approved) where

import qualified Data.Text as Text
import Fixtures
import Wire
import MAlonzo.Code.Ledger.Conway.Foreign.API hiding (gid, vote)
import qualified MAlonzo.Code.Ledger.Conway.Foreign.API as C
import qualified MAlonzo.Code.Oracle as O

emptyUpdate :: PParamsUpdate
emptyUpdate = MkPParamsUpdate
  { ppuMaxBlockSize = Nothing, ppuMaxTxSize = Nothing, ppuMaxHeaderSize = Nothing
  , ppuMaxValSize = Nothing, ppuMaxCollateralInputs = Nothing, ppuMaxTxExUnits = Nothing
  , ppuMaxBlockExUnits = Nothing, ppuPv = Nothing, ppuA = Nothing
  , ppuB = Nothing, ppuKeyDeposit = Nothing, ppuPoolDeposit = Nothing
  , ppuMonetaryExpansion = Nothing, ppuTreasuryCut = Nothing, ppuCoinsPerUTxOByte = Nothing
  , ppuPrices = Nothing, ppuMinFeeRefScriptCoinsPerByte = Nothing, ppuMaxRefScriptSizePerTx = Nothing
  , ppuMaxRefScriptSizePerBlock = Nothing, ppuRefScriptCostStride = Nothing, ppuRefScriptCostMultiplier = Nothing
  , ppuMinUTxOValue = Nothing, ppuA0 = Nothing, ppuEmax = Nothing
  , ppuNopt = Nothing, ppuCollateralPercentage = Nothing, ppuCostmdls = Nothing
  , ppuDrepThresholds = Nothing, ppuPoolThresholds = Nothing, ppuGovActionLifetime = Nothing
  , ppuGovActionDeposit = Nothing, ppuDrepDeposit = Nothing, ppuDrepActivity = Nothing
  , ppuCcMinSize = Nothing, ppuCcMaxTermLength = Nothing }

actions :: [(String,GovAction)]
actions =
  [ ("Enact-NoConf", NoConfidence)
  , ("Enact-NewConst", NewConstitution 4 (Just 55))
  , ("Enact-Info", Info) ] ++
  [ ("Enact-UpdComm", UpdateCommittee (one other term) (MkHSSet rems) (1/2))
    | term <- [2,3,6,7,8], rems <- [[],[other],[cold]] ] ++
  [ ("Enact-HF", TriggerHardFork version)
    | version <- [(10,0),(10,1),(10,2),(11,0),(11,1),(12,0)]] ++
  [ ("Enact-PParams", ChangePParams u)
    | u <- [emptyUpdate, emptyUpdate {ppuMaxTxSize = Just 0}, emptyUpdate {ppuA = Just 2},
            emptyUpdate {ppuMaxTxSize = Just 101}, emptyUpdate {ppuDrepActivity = Just 2},
            emptyUpdate {ppuNopt = Just 3, ppuGovActionDeposit = Just 9}]] ++
  [ ("Enact-Wdrl", TreasuryWithdrawal (one r amt))
    | r <- [reward,RewardAddress 1 key,RewardAddress 0 other], amt <- [0,99,100,101]]

representatives :: [GovAction]
representatives = [NoConfidence,UpdateCommittee (one other 5) (MkHSSet []) (1/2),
  NewConstitution 2 Nothing,TriggerHardFork (11,0),ChangePParams (emptyUpdate {ppuA = Just 2}),
  TreasuryWithdrawal (one reward 100),Info]

env cs e = O.SpecGovEnv 17 e params Nothing enacted cs (MkHSSet [key])

propose (_,a) prev d policy r =
  sample defaults O.govStep (env registered 2,1) [(gid,actionState NoConfidence)]
    (Right (MkGovProposal a prev policy d r anchor0)) "GOV-Propose"

vote a cs e role v target =
  sample defaults O.govStep (env cs e,0) [(gid,actionState a)]
    (Left ((voteFor role v) {C.gid = target})) "GOV-Vote"

ratEnv yes no end hotKeys delegatees =
  MkRatifyEnv (StakeDistrs (MkHSMap [(VDelegCredential key,yes),(VDelegCredential other,no)])
                           (MkHSMap [(pid,yes),(9,no)]))
    2 (MkHSMap [(key,end),(other,8)]) hotKeys 100 (MkHSMap [(pid,pool),(9,pool)]) delegatees

voted a cc dr spo expiry prev =
  MkGovActionState (GovVotes (ballot hot cc) (ballot key dr) (ballot pid spo)) reward expiry a prev
  where ballot k = maybe empty (one k)

approved :: GovAction -> GovActionState
approved a = voted a (Just Yes) (Just Yes) (Just Yes) 3 parent

standard = ratEnv 2 0 3 (one cold (Just hot)) empty
start = MkRatifyState enacted (MkHSSet []) False

ratify e delay ga = case O.ratifyStep e s (gid,ga) of
    Success (out,tag) -> sample defaults (\_ _ _ -> Success out) e s (gid,ga) (Text.unpack tag)
    Failure _ -> error "RATIFY is total"
  where
    s = MkRatifyState enacted (MkHSSet []) delay

families :: [Family]
families =
  [ Family "GOV" "proposals" (propose <$> axis "action" actions <*> axis "parent" [parent,gid,(3,0)]
       <*> axis "deposit" [6,7,8] <*> axis "policy" [Nothing,Just 1]
       <*> axis "return" [reward,RewardAddress 1 key,RewardAddress 0 other])
  , Family "GOV" "votes" (vote <$> kinds <*> axis "state" [c0,registered] <*> axis "epoch" [1,2,3]
       <*> axis "role" [CC,DRep,SPO] <*> axis "vote" [Yes,No,Abstain] <*> axis "target" [gid,(9,0)])
  , Family "GOV" "pending-parent" ((\a b -> sample defaults O.govStep (env registered 2,1)
        [(gid,actionState a)] (Right ((proposal b) {gpPrevAction = gid})) "GOV-Propose")
        <$> axis "parent" representatives <*> axis "child" [TriggerHardFork (11,1),
            UpdateCommittee (one other 5) (MkHSSet []) (1/2), NewConstitution 4 Nothing])
  , Family "GOVS" "sequences" ((\xs -> sample defaults O.govsStep (env registered 2)
        [(gid, actionState NoConfidence)] xs "GOVS") <$> axis "signals" (sequencesUpTo 2 alphabet))
  , Family "ENACT" "actions" ((\(tag,a) w -> sample defaults O.enactStep (MkEnactEnv gid 100 2)
        (enacted {esWithdrawals = w}) a tag) <$> axis "action" actions
        <*> axis "withdrawals" [empty,one reward 1,one (RewardAddress 0 other) 1])
  , Family "ENACT" "vacant" ((\term -> sample defaults O.enactStep (MkEnactEnv gid 100 2)
        (enacted {esCc = (Nothing,parent)}) (UpdateCommittee (one other term) (MkHSSet []) (1/2))
        "Enact-UpdComm") <$> axis "term" [6,7,8])
  , Family "RATIFY" "limits" ((\a expiry -> ratify standard False
        (voted a (Just Yes) (Just Yes) (Just Yes) expiry parent))
        <$> axis "action" [UpdateCommittee (one other 8) (MkHSSet []) (1/2),
            TreasuryWithdrawal (one reward 101), ChangePParams (emptyUpdate {ppuMaxTxSize = Just 101}),
            ChangePParams (emptyUpdate {ppuDrepActivity = Just 2})]
        <*> axis "expires" [1,2])
  , Family "RATIFY" "votes" ((\a cc d p y -> ratify (ratEnv y (4-y) 2 (one cold (Just hot)) empty)
        False (voted a cc d p 2 parent)) <$> kinds <*> votes "cc" <*> votes "drep"
        <*> votes "spo" <*> axis "yes" [1,2,3])
  , Family "RATIFY" "delay" ((\a delay expiry prev ->
        ratify standard delay (voted a (Just Yes) (Just Yes) (Just Yes) expiry prev))
        <$> kinds <*> axis "delay" [False,True] <*> axis "expires" [1,2,3]
        <*> axis "parent" [parent,gid])
  , Family "RATIFY" "defaults" ((\a n end keys v -> ratify (ratEnv n 0 end keys v)
        False (actionState a)) <$> kinds <*> axis "stake" [0,1] <*> axis "end" [1,2,3]
        <*> axis "hot" [empty,one cold Nothing,one cold (Just hot)]
        <*> axis "delegation" [empty,one key VDelegAbstain,one key VDelegNoConfidence])
  , Family "RATIFIES" "sequences" ((\xs -> sample defaults O.ratifiesStep standard start
        (zipWith (\i a -> ((5,i),approved a)) [0..] xs) "RATIFIES") <$> axis "actions"
        (sequencesUpTo 2 representatives))
  ]
  where
    kinds = axis "kind" representatives
    votes k = axis k [Nothing,Just Yes,Just No,Just Abstain]
    alphabet = map (Left . voteFor DRep) [Yes,No,Abstain] ++ map (Right . proposal) representatives
      ++ [Left ((voteFor DRep Yes) {C.gid = (9,0)})]
