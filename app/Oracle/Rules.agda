{-# OPTIONS --safe #-}
module Rules where

open import Ledger.Prelude
open import Ledger.Conway.Specification.Transaction using (TransactionStructure)
open import Ledger.Conway.Specification.Abstract using (AbstractFunctions)
open import Data.Fin.Base using (Fin)
import Data.Maybe.Base as M
import Completeness as Proof

record Transition : Set₁ where
  constructor transition
  field
    Input State : Set
    apply : Input → Maybe State

asTransition : ∀ {E S A Err : Set} → (E → S → A → ComputationResult Err S) → Transition
asTransition {E} {S} {A} f = transition (E × S × A) S λ { (e , s , a) → success-maybe (f e s a) }

module Semantics (txs : TransactionStructure) (abs : AbstractFunctions txs) where
  private
    gs = TransactionStructure.govStructure txs
    open import Ledger.Conway.Specification.Certs.Properties.Computational gs
    open import Ledger.Conway.Specification.Enact.Properties.Computational gs
    open import Ledger.Conway.Specification.Gov.Properties.Computational txs
    open import Ledger.Conway.Specification.Ratify.Properties.Computational txs
    open import Ledger.Conway.Specification.Rewards.Properties.Computational txs abs
    open import Ledger.Conway.Specification.PoolReap.Properties.Computational txs abs
    open import Ledger.Conway.Specification.PoolReap txs abs using (PoolReapState)
    open import Ledger.Conway.Specification.Epoch.Properties.Computational txs abs
    open import Ledger.Conway.Specification.RewardUpdate.Properties.Computational txs abs
    open import Ledger.Conway.Specification.Utxo.Properties.Computational txs abs
    open import Ledger.Conway.Specification.Utxow.Properties.Computational txs abs
    open import Ledger.Conway.Specification.Ledger.Properties.Computational txs abs
    open import Ledger.Conway.Specification.BlockBody.Properties.Computational txs abs
    open import Ledger.Conway.Specification.Chain.Properties.Computational txs abs
    open import Ledger.Conway.Specification.Chain txs abs using (_⊢_⇀⦇_,CHAINS⦈_)
    open Computational

  chains : Computational _⊢_⇀⦇_,CHAINS⦈_ String
  chains = it

  reap : ⊤ → PoolReapState → TransactionStructure.Epoch txs → PoolReapState
  reap _ s e = proj₁ (POOLREAP-total {e = e} {prs = s})

  DELEG     = asTransition (compute Computational-DELEG)
  POOL      = asTransition (compute Computational-POOL)
  GOVCERT   = asTransition (compute Computational-GOVCERT)
  CERT      = asTransition (compute Computational-CERT)
  PRE-CERT  = asTransition (compute Computational-PRE-CERT)
  CERTS     = asTransition (compute Computational-CERTS)
  GOV       = asTransition (compute Computational-GOV)
  GOVS      = asTransition (compute Computational-GOVS)
  ENACT     = asTransition (compute Computational-ENACT)
  RATIFY    = asTransition (compute Computational-RATIFY)
  RATIFIES  = asTransition (compute Computational-RATIFIES)
  SNAP      = asTransition (compute Computational-SNAP)
  POOLREAP  = asTransition (λ e s a → success {Err = ⊥} (reap e s a))
  EPOCH     = asTransition (compute Computational-EPOCH)
  NEWEPOCH  = asTransition (compute Computational-NEWEPOCH)
  RUPD      = asTransition (compute Computational-RUPD)
  TICK      = asTransition (compute Computational-TICK)
  UTXOS     = asTransition (compute Computational-UTXOS)
  UTXO      = asTransition (compute Computational-UTXO)
  UTXOW     = asTransition (compute Computational-UTXOW)
  LEDGER    = asTransition (compute Computational-LEDGER)
  LEDGERS   = asTransition (compute Computational-LEDGERS)
  BBODY     = asTransition (compute Computational-BBODY)
  CHAIN     = asTransition (compute Computational-CHAIN)
  CHAINS    = asTransition (compute chains)

record Evidence {P : Set} (n : ℕ) (rule : P → Transition) : Set₁ where
  open Transition
  field
    X Y : Set
    rows : Fin n → X
    profile : X → P
    decode : (x : X) → Input (rule (profile x))
    observe : (p : P) → State (rule p) → Y
    cpp : X → Maybe Y

  spec : X → Maybe Y
  spec x = M.map (observe (profile x)) (apply (rule (profile x)) (decode x))

  field
    reduction : Proof.Reduction rows spec cpp
    replay : ∀ i → cpp (rows i) ≡ spec (rows i)

  conforms : ∀ x → cpp x ≡ spec x
  conforms = Proof.complete rows spec cpp reduction replay
