module Certificates (families, certCases) where

import Fixtures
import Wire
import MAlonzo.Code.Ledger.Conway.Foreign.API
import qualified MAlonzo.Code.Oracle as O

certCases :: [(String, DCert)]
certCases =
  [("DELEG-delegate", Delegate key v p d)
  | v <- [Nothing, Just VDelegAbstain, Just VDelegNoConfidence,
          Just (VDelegCredential key), Just (VDelegCredential other)]
  , p <- [Nothing, Just pid, Just 99], d <- [0,1,2,3]] ++
  [("DELEG-reg", Reg key d) | d <- [0,1,2,3]] ++
  [("DELEG-dereg", Dereg key d) | d <- [Nothing, Just 1, Just 2, Just 3]] ++
  [("POOL-regpool", Regpool pid pool), ("POOL-retirepool", Retirepool pid 3)] ++
  [("GOVCERT-regdrep", Regdrep key d anchor0) | d <- [0,2,3,4]] ++
  [("GOVCERT-deregdrep", Deregdrep key d) | d <- [2,3,4]] ++
  [("GOVCERT-ccreghot", Ccreghot c h) | c <- [cold,other], h <- [Nothing,Just hot]]

poolStates = axis "pool" [p0, MkPState (one pid pool) empty (one pid 3)]

states :: String -> Domain O.SpecCertState
states "POOL" = (\ps -> O.SpecCertState d0 ps g0) <$> poolStates
states rule = O.SpecCertState
  <$> axis "stake" [d0, O.SpecDState empty empty (one key 0),
                      O.SpecDState (one key VDelegAbstain) (one key pid) (one key 1)]
  <*> poolStates
  <*> (O.SpecGState <$> axis "dreps" [empty, one key 2] <*> committee)
  where
    committee | rule == "DELEG" = pure empty
              | otherwise = axis "committee" [empty, one cold Nothing, one cold (Just hot)]

single :: String -> O.SpecCertState -> (String, DCert) -> Row
single r cs@(O.SpecCertState ds ps@(MkPState pools _ _) (O.SpecGState (MkHSMap dr) _)) (tag,c) =
  case r of
    "DELEG" -> sample defaults O.delegStep (MkDelegEnv params pools (MkHSSet (map fst dr))) ds c tag
    "POOL" -> sample defaults O.poolStep params ps c tag
    "GOVCERT" -> sample defaults O.govCertStep certEnv cs c tag
    _ -> sample defaults O.certStep certEnv cs c $ case takeWhile (/= '-') tag of
      "DELEG" -> "CERT-deleg"
      "POOL" -> "CERT-pool"
      _ -> "CERT-vdel"

families :: [Family]
families =
  [ Family r "dispatch" (single r <$> states r <*> axis "certificate" certCases)
  | r <- ["DELEG","POOL","GOVCERT","CERT"] ] ++
  [ Family "PRE-CERT" "withdraw-refresh"
      ((\e s -> sample defaults O.preCertStep e s () "CERT-pre") <$> envs <*> states "PRE-CERT")
  , Family "CERTS" "sequences"
      ((\e s xs -> sample defaults O.certsStep e s xs "CERTS") <$> envs
          <*> axis "pre" [c0, registered] <*> axis "sequence" (sequencesUpTo 2 alphabet))
  , Family "CERTS" "redelegation" ((\xs -> sample defaults O.certsStep certEnv registered xs "CERTS")
        <$> axis "sequence"
          [[Regpool pid pool, Regpool pid (pool {cost = 2})],
           [Regpool 9 pool, Delegate key Nothing (Just 9) 0],
           [Dereg key Nothing, Reg key 2],
           [Regdrep other 3 anchor0, Delegate key (Just (VDelegCredential other)) Nothing 0,
            Deregdrep key 3]])
  , Family "PRE-CERT" "script-rewards" ((\n -> sample defaults O.preCertStep
        (certEnv {ceWdrls = one (RewardAddress 0 script) n})
        (O.SpecCertState (O.SpecDState empty empty (one script 2)) p0 g0) () "CERT-pre")
        <$> axis "amount" [1,2,3]) ]
  where
    script = ScriptObj 9
    envs = (\votes wd -> MkCertEnv 2 params votes wd (MkHSSet [cold]))
      <$> axis "votes" [[],[voteFor DRep Yes],[voteFor SPO No]]
      <*> axis "withdrawals" [empty, one reward 0, one reward 1, one reward 2,
                              one (RewardAddress 0 other) 1]
    alphabet = [Reg key 2, Dereg key (Just 2), Regpool pid pool, Retirepool pid 3,
                Regdrep key 3 anchor0, Deregdrep key 3, Ccreghot cold Nothing,
                Delegate key (Just (VDelegCredential key)) (Just pid) 0]
