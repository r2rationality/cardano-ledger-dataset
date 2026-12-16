module Epochs (families) where

import Fixtures
import Governance (approved)
import Transactions (phase2, reference)
import Wire
import MAlonzo.Code.Ledger.Conway.Foreign.API hiding (gid)
import qualified MAlonzo.Code.Ledger.Conway.Foreign.Chain as B
import qualified MAlonzo.Code.Oracle as O

account = MkAcnt 100 0
blank = MkSnapshot empty empty empty
snapshot n = MkSnapshot (one key n) (one key pid) (one pid pool)
snaps = MkSnapshots (snapshot 3) (snapshot 2) (snapshot 1) 4
future = MkRatifyState enacted (MkHSSet []) False

updates :: Domain (Maybe HsRewardUpdate)
updates = axis "reward" [Nothing,Just (MkRewardUpdate 0 0 0 empty),
  Just (MkRewardUpdate 1 0 (-3) (one key 2)),Just (MkRewardUpdate 0 0 (-1) (one other 1))]

reapInputs = make <$> axis "retire" [1,2,3] <*> axis "registered" [False,True]
                  <*> axis "pools" [[pid],[pid,9]]
  where
    make e reg ids = O.SpecPoolReapState
      (initial {deposits = MkHSMap [(PoolDeposit i,5) | i <- ids]}) account
      (O.SpecDState empty (one key pid) (if reg then one key 2 else empty))
      (MkPState (MkHSMap [(i,pool) | i <- ids]) empty (MkHSMap [(i,e) | i <- ids]))

epochs = build <$> reapInputs <*> axis "governance" [0,1,2 :: Int]
  where
    build (O.SpecPoolReapState u ac ds ps) g =
      O.SpecEpochState ac snaps (O.SpecLState u' proposals cs) enacted next
      where
        cs = O.SpecCertState ds ps (O.SpecGState (one key 2) (one cold (Just hot)))
        proposals = [(gid,approved NoConfidence) | g > 0]
        MkHSMap deps = deposits u
        u' = u {deposits = MkHSMap ([(GovActionDeposit gid,7) | g > 0] ++ deps)}
        next = if g == 2 then MkRatifyState (enacted {esCc = (Nothing,gid)})
                                (MkHSSet proposals) True else future

nes eps ru = O.SpecNewEpochState 1 (one pid 3) (one 9 2) eps ru empty

newEpoch eps ru e = sample defaults O.newEpochStep () (nes eps ru) e tag
  where tag | e /= 2 = "NEWEPOCH-Not-New"
            | Just _ <- ru = "NEWEPOCH-New"
            | otherwise = "NEWEPOCH-No-Reward-Update"

rewardUpdate eps ru offset = sample defaults O.rupdStep (one pid 3,eps) ru (4320+offset) tag
  where tag | Just _ <- ru = "RUPD-Reward-Update-Exists"
            | offset <= 10 = "RUPD-Reward-Too-Early"
            | otherwise = "RUPD-Create-Reward-Update"

block slot ts = B.HSBlock (B.BHeader (B.BHBody (MkHSVKey 1 pid) 10 slot 99 40) 7) ts 40 99

blockCases :: Domain (UTxOState, [Tx])
blockCases = axis "block" $
  [(initial,ts) | ts <- [[],[payment],[payment,payment],[payment {isValid = False}]]] ++
  [(s,[t]) | (s,t) <- [reference 12 50,phase2 PV3 Nothing 15]]

blockState u = O.SpecChainState (nes (O.SpecEpochState account snaps (O.SpecLState u [] c0)
                                    enacted future) Nothing)

blockChecks rule slot (u,ts) = case rule of
  "BBODY" -> sample defaults (O.bbodyStep f) (enacted,account)
             (O.SpecLState u [] c0,one pid 3) b "BBODY-Block-Body"
  _ -> sample defaults (O.chainStep f) () (blockState u) b "CHAIN"
  where
    b = block slot ts
    f = functions defaults

aggregate rule size = blockChecks rule 4321 (st,[t,second])
  where
    (st0,t) = reference size 50
    MkHSMap entries = utxo st0
    st = st0 {utxo = MkHSMap (entries ++ [((1,2),out 1000)])}
    second = t {body = (body t) {txIns = MkHSSet [(1,2)], txId = 3}}

budget rule n = blockChecks rule 4321 (s,[t,second])
  where
    (s0,t) = phase2 PV3 Nothing 15
    MkHSMap entries = utxo s0
    s = s0 {utxo = MkHSMap (entries ++ [((4,i),o) | ((_,i),o) <- entries])}
    second = t {body = (body t) {txIns = MkHSSet [(4,0)], collateralInputs = MkHSSet [(4,1)], txId = 3},
                wits = (wits t) {txrdmrs = one (Spend,0) (9,(n,n))}}

chains bs = sample defaults (O.chainsStep (functions defaults)) ()
              (blockState initial) bs "CHAINS"

families :: [Family]
families =
  [ Family "SNAP" "shift" ((\cs ss -> sample defaults O.snapStep (O.SpecLState initial [] cs) ss () "SNAP")
       <$> axis "stake" [c0,registered] <*> axis "snapshots" [snaps,MkSnapshots blank blank blank 0])
  , Family "POOLREAP" "refund" ((\s -> sample defaults
       (\e st i -> Success (O.poolReapStep e st i)) () s 2 "POOLREAP") <$> reapInputs)
  , Family "EPOCH" "boundary" ((\eps -> sample defaults O.epochRuleStep () eps 2 "EPOCH") <$> epochs)
  , Family "NEWEPOCH" "rotate" (newEpoch <$> epochs <*> updates <*> axis "epoch" [1,2,3])
  , Family "RUPD" "window" (rewardUpdate <$> epochs <*> updates <*> axis "offset" [9,10,11])
  , Family "TICK" "slots" ((\eps ru slot -> sample defaults O.tickStep () (nes eps ru) slot "TICK")
       <$> epochs <*> updates <*> slots)
  , Family "CHAINS" "sequences" (chains <$> axis "blocks" (sequencesUpTo 2 alphabet))
  ] ++
  [Family r "blocks" (blockChecks r <$> slots <*> blockCases) | r <- rules] ++
  [Family r "sum-units" (budget r <$> axis "units" [4,5,6]) | r <- rules] ++
  [Family "CHAIN" "sum-refs" (aggregate "CHAIN" <$> axis "bytes" [7,8,9])]
  where
    slots = axis "slot" [4320,4330,4331,8639,8640,8650,8651]
    rules = ["BBODY","CHAIN"]
    alphabet = [block 4321 [],block 4331 [payment],block 8640 [],block 8641 [payment,payment]]
