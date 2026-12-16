{-# OPTIONS --safe #-}
module Obligations where

open import Ledger.Conway.Specification.Transaction using (TransactionStructure)
open import Ledger.Conway.Specification.Abstract using (AbstractFunctions)
open import Rules using (Evidence; module Semantics)

module For (P : Set) (tx : P → TransactionStructure)
           (functions : (p : P) → AbstractFunctions (tx p)) where
  BBODY : Set₁
  BBODY = Evidence {P} 45 (λ p → Semantics.BBODY (tx p) (functions p))

  CERT : Set₁
  CERT = Evidence {P} 2916 (λ p → Semantics.CERT (tx p) (functions p))

  CERTS : Set₁
  CERTS = Evidence {P} 2194 (λ p → Semantics.CERTS (tx p) (functions p))

  CHAIN : Set₁
  CHAIN = Evidence {P} 48 (λ p → Semantics.CHAIN (tx p) (functions p))

  CHAINS : Set₁
  CHAINS = Evidence {P} 21 (λ p → Semantics.CHAINS (tx p) (functions p))

  DELEG : Set₁
  DELEG = Evidence {P} 972 (λ p → Semantics.DELEG (tx p) (functions p))

  ENACT : Set₁
  ENACT = Evidence {P} 129 (λ p → Semantics.ENACT (tx p) (functions p))

  EPOCH : Set₁
  EPOCH = Evidence {P} 36 (λ p → Semantics.EPOCH (tx p) (functions p))

  GOV : Set₁
  GOV = Evidence {P} 3045 (λ p → Semantics.GOV (tx p) (functions p))

  GOVCERT : Set₁
  GOVCERT = Evidence {P} 2916 (λ p → Semantics.GOVCERT (tx p) (functions p))

  GOVS : Set₁
  GOVS = Evidence {P} 133 (λ p → Semantics.GOVS (tx p) (functions p))

  LEDGER : Set₁
  LEDGER = Evidence {P} 2179 (λ p → Semantics.LEDGER (tx p) (functions p))

  LEDGERS : Set₁
  LEDGERS = Evidence {P} 40 (λ p → Semantics.LEDGERS (tx p) (functions p))

  NEWEPOCH : Set₁
  NEWEPOCH = Evidence {P} 432 (λ p → Semantics.NEWEPOCH (tx p) (functions p))

  POOL : Set₁
  POOL = Evidence {P} 162 (λ p → Semantics.POOL (tx p) (functions p))

  POOLREAP : Set₁
  POOLREAP = Evidence {P} 12 (λ p → Semantics.POOLREAP (tx p) (functions p))

  PRE-CERT : Set₁
  PRE-CERT = Evidence {P} 543 (λ p → Semantics.PRE-CERT (tx p) (functions p))

  RATIFIES : Set₁
  RATIFIES = Evidence {P} 57 (λ p → Semantics.RATIFIES (tx p) (functions p))

  RATIFY : Set₁
  RATIFY = Evidence {P} 1814 (λ p → Semantics.RATIFY (tx p) (functions p))

  RUPD : Set₁
  RUPD = Evidence {P} 432 (λ p → Semantics.RUPD (tx p) (functions p))

  SNAP : Set₁
  SNAP = Evidence {P} 4 (λ p → Semantics.SNAP (tx p) (functions p))

  TICK : Set₁
  TICK = Evidence {P} 1008 (λ p → Semantics.TICK (tx p) (functions p))

  UTXO : Set₁
  UTXO = Evidence {P} 1531 (λ p → Semantics.UTXO (tx p) (functions p))

  UTXOS : Set₁
  UTXOS = Evidence {P} 1531 (λ p → Semantics.UTXOS (tx p) (functions p))

  UTXOW : Set₁
  UTXOW = Evidence {P} 1553 (λ p → Semantics.UTXOW (tx p) (functions p))
