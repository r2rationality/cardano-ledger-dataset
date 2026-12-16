{-# OPTIONS --safe #-}
module Completeness where

open import Data.Nat.Base using (ℕ)
open import Data.Fin.Base using (Fin)
open import Data.List.Base using (List; []; _∷_)
open import Data.Maybe.Base using (Maybe; nothing; just)
open import Relation.Binary.PropositionalEquality using (_≡_; cong; refl; sym; trans)

-- X contains all admissible inputs. Y includes rejection and the complete observable state.
module _ {X Y : Set} {n : ℕ} (input : Fin n → X) (spec cpp : X → Y) where
  record Reduction : Set where
    field
      index : X → Fin n
      restore : X → Y → Y
      spec-law : ∀ x → spec x ≡ restore x (spec (input (index x)))
      cpp-law  : ∀ x → cpp  x ≡ restore x (cpp  (input (index x)))

  complete : Reduction → (∀ i → cpp (input i) ≡ spec (input i)) → ∀ x → cpp x ≡ spec x
  complete r replay x = trans (cpp-law x)
    (trans (cong (restore x) (replay (index x))) (sym (spec-law x)))
    where open Reduction r

module _ {S A : Set} where
  run : (S → A → Maybe S) → Maybe S → List A → Maybe S
  run step s [] = s
  run step nothing (_ ∷ _) = nothing
  run step (just s) (a ∷ as) = run step (step s a) as

  traces : ∀ (f g : S → A → Maybe S) → (∀ s a → f s a ≡ g s a)
         → ∀ s as → run f s as ≡ run g s as
  traces f g agree s [] = refl
  traces f g agree nothing (a ∷ as) = refl
  traces f g agree (just s) (a ∷ as) rewrite agree s a = traces f g agree (g s a) as
