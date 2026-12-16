module Oracle where

import Rules
import Data.List.Base as BaseList
open import Class.Convertible
open import Class.Convertible.Foreign
open import Class.HasHsType
open import Class.HasHsType.Foreign
open import Foreign.Haskell
open import Foreign.Haskell.Coerce
open import Tactic.Derive.Convertible
open import Tactic.Derive.HsType
open import Ledger.Prelude
open import Ledger.Prelude.Foreign.HSTypes
open import Ledger.Core.Foreign.ExternalFunctions
open import Ledger.Conway.Foreign.HSStructures
open import Ledger.Core.Foreign.Address
open import Ledger.Conway.Foreign.Chain using (HSBlock; convBlock; HsTy-HSBlock; Conv-HSBlock)
open import Ledger.Conway.Foreign.Cert
open import Ledger.Conway.Foreign.Utxo
open import Ledger.Conway.Foreign.Ledger
open import Ledger.Conway.Foreign.Gov
open import Ledger.Conway.Foreign.Gov.Core
open import Ledger.Conway.Foreign.Gov.Actions using (HsTy-GovAction; Conv-GovAction)
open import Ledger.Conway.Foreign.Ratify
open import Ledger.Conway.Foreign.Rewards
open import Ledger.Conway.Foreign.Transaction
open import Ledger.Conway.Foreign.PParams
open import Ledger.Conway.Foreign.Enact

open import Ledger.Conway.Specification.Enact govStructure using (EnactState; EnactEnv)
open import Ledger.Conway.Specification.Gov govStructure using (GovEnv; GovState)
open import Ledger.Conway.Specification.Ratify govStructure
  using (RatifyEnv; RatifyState; RATIFY-Accept; RATIFY-Reject; RATIFY-Continue)
open import Ledger.Conway.Specification.Utxo it it using (UTxOEnv; UTxOState)
open import Ledger.Conway.Specification.Ledger it it using (LState; LEnv)
open import Ledger.Conway.Specification.Rewards it it using (Snapshots; RewardUpdate)
open import Ledger.Conway.Specification.PoolReap it it using (PoolReapState)
open import Ledger.Conway.Specification.Epoch it it using (EpochState; NewEpochState)
open import Ledger.Conway.Specification.Chain it it using (Block; BBodyEnv; BBodyState; ChainState)
open import Ledger.Conway.Specification.RewardUpdate it it using (RUpdEnv)

open import Ledger.Conway.Specification.Certs.Properties.Computational govStructure
open import Ledger.Conway.Specification.Gov.Properties.Computational it
open import Ledger.Conway.Specification.Ratify.Properties.Computational it
open import Ledger.Conway.Specification.Enact.Properties.Computational govStructure
open import Ledger.Conway.Specification.Rewards.Properties.Computational it it
open import Ledger.Conway.Specification.Epoch.Properties.Computational it it
open import Ledger.Conway.Specification.RewardUpdate.Properties.Computational it it

-- Keep the specification's single deposit map at every rule boundary.
instance
  Hs-DState = autoHsType DState ⊣ withName "SpecDState" • withConstructor "SpecDState" • fieldPrefix "ds"
  Conv-Spec-DState = autoConvert DState
  Hs-GState = autoHsType GState ⊣ withName "SpecGState" • withConstructor "SpecGState" • fieldPrefix "gs"
  Conv-Spec-GState = autoConvert GState
  Hs-CertState = autoHsType CertState ⊣ withName "SpecCertState" • withConstructor "SpecCertState" • fieldPrefix "cs"
  Conv-Spec-CertState = autoConvert CertState
  Hs-GovEnv = autoHsType GovEnv ⊣ withName "SpecGovEnv" • withConstructor "SpecGovEnv" • fieldPrefix "ge"
  Conv-Spec-GovEnv = autoConvert GovEnv
  Hs-LState = autoHsType LState ⊣ withName "SpecLState" • withConstructor "SpecLState" • fieldPrefix "ls"
  Conv-Spec-LState = autoConvert LState
  Hs-PoolReapState = autoHsType PoolReapState ⊣ withName "SpecPoolReapState" • withConstructor "SpecPoolReapState" • fieldPrefix "pr"
  Conv-Spec-PoolReapState = autoConvert PoolReapState
  Hs-EpochState = autoHsType EpochState ⊣ withName "SpecEpochState" • withConstructor "SpecEpochState" • fieldPrefix "ep"
  Conv-Spec-EpochState = autoConvert EpochState
  Hs-NewEpochState = autoHsType NewEpochState ⊣ withName "SpecNewEpochState" • withConstructor "SpecNewEpochState" • fieldPrefix "ne"
  Conv-Spec-NewEpochState = autoConvert NewEpochState
  Hs-ChainState = autoHsType ChainState ⊣ withName "SpecChainState" • withConstructor "SpecChainState" • fieldPrefix "ch"
  Conv-Spec-ChainState = autoConvert ChainState

open Computational

step-DELEG : HsType (DelegEnv → DState → DCert → ComputationResult String DState)
step-DELEG = to (compute Computational-DELEG)
{-# COMPILE GHC step-DELEG as delegStep #-}

step-POOL : HsType (PParams → PState → DCert → ComputationResult String PState)
step-POOL = to (compute Computational-POOL)
{-# COMPILE GHC step-POOL as poolStep #-}

step-GOVCERT : HsType (CertEnv → CertState → DCert → ComputationResult String CertState)
step-GOVCERT = to (compute Computational-GOVCERT)
{-# COMPILE GHC step-GOVCERT as govCertStep #-}

step-CERT : HsType (CertEnv → CertState → DCert → ComputationResult String CertState)
step-CERT = to (compute Computational-CERT)
{-# COMPILE GHC step-CERT as certStep #-}

step-PRE-CERT : HsType (CertEnv → CertState → ⊤ → ComputationResult String CertState)
step-PRE-CERT = to (compute Computational-PRE-CERT)
{-# COMPILE GHC step-PRE-CERT as preCertStep #-}

step-CERTS : HsType (CertEnv → CertState → List DCert → ComputationResult String CertState)
step-CERTS = to (compute Computational-CERTS)
{-# COMPILE GHC step-CERTS as certsStep #-}

step-GOV : HsType ((GovEnv × ℕ) → GovState → (GovVote ⊎ GovProposal) → ComputationResult String GovState)
step-GOV = to (compute Computational-GOV)
{-# COMPILE GHC step-GOV as govStep #-}

step-GOVS : HsType (GovEnv → GovState → List (GovVote ⊎ GovProposal) → ComputationResult String GovState)
step-GOVS = to (compute Computational-GOVS)
{-# COMPILE GHC step-GOVS as govsStep #-}

step-ENACT : HsType (EnactEnv → EnactState → GovAction → ComputationResult String EnactState)
step-ENACT = to (compute Computational-ENACT)
{-# COMPILE GHC step-ENACT as enactStep #-}

classified : RatifyEnv → RatifyState → (GovActionID × GovActionState) → ComputationResult ⊥ (RatifyState × String)
classified Γ s a with computeProof Computational-RATIFY Γ s a
... | failure err = failure err
... | success (s′ , RATIFY-Accept _)   = success (s′ , "RATIFY-Accept")
... | success (s′ , RATIFY-Reject _)   = success (s′ , "RATIFY-Reject")
... | success (s′ , RATIFY-Continue _) = success (s′ , "RATIFY-Continue")

step-RATIFY : HsType (RatifyEnv → RatifyState → (GovActionID × GovActionState) → ComputationResult ⊥ (RatifyState × String))
step-RATIFY = to classified
{-# COMPILE GHC step-RATIFY as ratifyStep #-}

step-RATIFIES : HsType (RatifyEnv → RatifyState → List (GovActionID × GovActionState) → ComputationResult ⊥ RatifyState)
step-RATIFIES = to (compute Computational-RATIFIES)
{-# COMPILE GHC step-RATIFIES as ratifiesStep #-}

step-SNAP : HsType (LState → Snapshots → ⊤ → ComputationResult ⊥ Snapshots)
step-SNAP = to (compute Computational-SNAP)
{-# COMPILE GHC step-SNAP as snapStep #-}

step-EPOCH : HsType (⊤ → EpochState → Epoch → ComputationResult ⊥ EpochState)
step-EPOCH = to (compute Computational-EPOCH)
{-# COMPILE GHC step-EPOCH as epochRuleStep #-}

step-NEWEPOCH : HsType (⊤ → NewEpochState → Epoch → ComputationResult ⊥ NewEpochState)
step-NEWEPOCH = to (compute Computational-NEWEPOCH)
{-# COMPILE GHC step-NEWEPOCH as newEpochStep #-}

step-RUPD : HsType (RUpdEnv → (Maybe RewardUpdate) → Slot → ComputationResult ⊥ (Maybe RewardUpdate))
step-RUPD = to (compute Computational-RUPD)
{-# COMPILE GHC step-RUPD as rupdStep #-}

step-TICK : HsType (⊤ → NewEpochState → Slot → ComputationResult ⊥ NewEpochState)
step-TICK = to (compute Computational-TICK)
{-# COMPILE GHC step-TICK as tickStep #-}

step-POOLREAP : HsType (⊤ → PoolReapState → Epoch → PoolReapState)
step-POOLREAP = to (Rules.Semantics.reap DummyTransactionStructure DummyAbstractFunctions)
{-# COMPILE GHC step-POOLREAP as poolReapStep #-}

module _ (ext : ExternalFunctions) where
  open import Ledger.Conway.Foreign.ExternalStructures ext
    using (HSTransactionStructure; HSAbstractFunctions)
  open import Ledger.Conway.Specification.Utxo.Properties.Computational HSTransactionStructure HSAbstractFunctions
  open import Ledger.Conway.Specification.Utxow.Properties.Computational HSTransactionStructure HSAbstractFunctions
  open import Ledger.Conway.Specification.Ledger.Properties.Computational HSTransactionStructure HSAbstractFunctions
  open import Ledger.Conway.Specification.BlockBody.Properties.Computational HSTransactionStructure HSAbstractFunctions
  open import Ledger.Conway.Specification.Chain.Properties.Computational HSTransactionStructure HSAbstractFunctions

  step-UTXOS : HsType (UTxOEnv → UTxOState → Tx → ComputationResult String UTxOState)
  step-UTXOS = to (coerce ⦃ TrustMe ⦄ $ compute Computational-UTXOS)
  {-# COMPILE GHC step-UTXOS as utxosStep #-}

  step-UTXO : HsType (UTxOEnv → UTxOState → Tx → ComputationResult String UTxOState)
  step-UTXO = to (coerce ⦃ TrustMe ⦄ $ compute Computational-UTXO)
  {-# COMPILE GHC step-UTXO as utxoStep #-}

  step-UTXOW : HsType (UTxOEnv → UTxOState → Tx → ComputationResult String UTxOState)
  step-UTXOW = to (coerce ⦃ TrustMe ⦄ $ compute Computational-UTXOW)
  {-# COMPILE GHC step-UTXOW as utxowStep #-}

  step-LEDGER : HsType (LEnv → LState → Tx → ComputationResult String LState)
  step-LEDGER = to (coerce ⦃ TrustMe ⦄ $ compute Computational-LEDGER)
  {-# COMPILE GHC step-LEDGER as ledgerStep #-}

  step-LEDGERS : HsType (LEnv → LState → List Tx → ComputationResult String LState)
  step-LEDGERS = to (coerce ⦃ TrustMe ⦄ $ compute Computational-LEDGERS)
  {-# COMPILE GHC step-LEDGERS as ledgersStep #-}

  bbody : BBodyEnv → BBodyState → Block → ComputationResult String BBodyState
  bbody = coerce ⦃ TrustMe ⦄ $ compute Computational-BBODY

  chain : ⊤ → ChainState → Block → ComputationResult String ChainState
  chain = coerce ⦃ TrustMe ⦄ $ compute Computational-CHAIN

  applyBody : BBodyEnv → BBodyState → HSBlock → ComputationResult String BBodyState
  applyBody env st b = bbody env st (convBlock b)

  step-BBODY : HsType (BBodyEnv → BBodyState → HSBlock → ComputationResult String BBodyState)
  step-BBODY = to applyBody
  {-# COMPILE GHC step-BBODY as bbodyStep #-}

  applyChain : ⊤ → ChainState → HSBlock → ComputationResult String ChainState
  applyChain env st b = chain env st (convBlock b)

  step-CHAIN : HsType (⊤ → ChainState → HSBlock → ComputationResult String ChainState)
  step-CHAIN = to applyChain
  {-# COMPILE GHC step-CHAIN as chainStep #-}

  chains : ⊤ → ChainState → List Block → ComputationResult String ChainState
  chains = coerce ⦃ TrustMe ⦄ $ compute (Rules.Semantics.chains HSTransactionStructure HSAbstractFunctions)

  applyChains : ⊤ → ChainState → List HSBlock → ComputationResult String ChainState
  applyChains env st bs = chains env st (BaseList.map convBlock bs)

  step-CHAINS : HsType (⊤ → ChainState → List HSBlock → ComputationResult String ChainState)
  step-CHAINS = to applyChains
  {-# COMPILE GHC step-CHAINS as chainsStep #-}
