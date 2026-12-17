# Cardano ledger dataset

Test a Conway ledger implementation against the executable [Agda specification](https://github.com/IntersectMBO/formal-ledger-specifications/tree/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification) at protocol **10.0**. The [dataset](dataset/conway) covers **25 rules** in **23,753 cases** (8,228 accepted, 15,525 rejected). A full pass establishes agreement on these cases only.

[Verify an implementation](#verify-an-implementation) · [Generate Haskell results](#generate-haskell-results) · [Regenerate](#check-and-regenerate-the-dataset) · [Coverage](#coverage-and-limits) · [Proved properties](#the-most-important-proved-properties-for-a-blockchain) · [Gaps](#gaps-in-the-conway-agda-specification)

## Read a case

Inspect a transaction with named fields using Python 3.11+ from the repository root.

```powershell
python scripts/dataset.py inspect dataset/conway/utxo/valid/interval-00000/input/signal.spec-transaction.cbor
```

Cases live under `dataset/conway/rule/{valid,invalid}/name/`. Path components use lowercase ASCII letters, digits, hyphens and dots (`UTXO` → `utxo`). Start each case from its supplied state. Give the implementation only the rule and `input/`. **Even invalid cases must decode.**

Each `role.type.cbor` holds one [deterministically encoded value](scripts/cbor.py). [Rule signatures](scripts/conway.py) define the roles. Python reads the [CDDL](cddl/conway) directly. Field order and constructor names in choice comments drive the [Haskell encoder](scripts/oracle.py). Records are positional arrays. Constructor arrays start with a numeric tag. Preserve input order.

## Verify an implementation

[`verify.py`](scripts/verify.py) scores an existing results directory without running the implementation. Every implementation, including [Haskell](#generate-haskell-results), must write **one file per case** under `<actual>/rule/name/`, omitting `valid` or `invalid`.

| Outcome | File |
|---|---|
| [Accept](dataset/conway/utxo/valid/interval-00000) | Write the complete successor using the input state's filename and type. For [RUPD without an update](dataset/conway/rupd/valid/reward-window-00000), write CBOR null (`f6`). |
| [Reject](dataset/conway/utxo/invalid/interval-00001) | Empty `rejected` file. Invalid cases have no `expected/` directory. |
| Unsupported input or execution error | Nonempty UTF-8 diagnostic in `unsupported` or `error`. Both always fail. |

```powershell
python scripts/verify.py dataset/conway --actual .cache/actual --implementation my-ledger --preview
```

Exit codes are `0` for all passes, `1` for case failures and `2` for errors that stop scoring, including missing, extra or malformed files.

### Canonical expected states

The [generator](scripts/dataset.py) canonicalizes only `expected/state.<type>.cbor`. The [verifier](scripts/verify.py) checks that file is canonical and compares bytes. On mismatch it normalizes [typed collections](scripts/typed.py) in the submission and retries. **Only map, set and deposit order may vary.** Both states must satisfy the CDDL and these encoding rules.

- Use definite lengths and the shortest encodings for integers, lengths and tags. Outside CBOR's native integer range, use tag 2 or 3 with minimal big-endian magnitude and no leading zeros. Tag 3 means `-1 - magnitude`. Encode fractions as tag 30 over reduced `[numerator, denominator]` with numerator ≥ 0, denominator > 0 and zero `[0, 1]`.
- Normalize children first. Sort maps by encoded key, `deposits` by encoded purpose and `spec-set<T>` by encoded member, using unsigned lexicographic byte order with no length-first comparison. Reject duplicates, including those exposed by nested normalization.
- Preserve all other array order, including record fields, constructor arguments, certificates and governance procedures.

### Reports

The preview above writes to `.cache/previews/my-ledger/`. [Version 2 `results.json`](schema/report.schema.json) maps full case paths to `true` or a failure diagnostic. For example, `.cache/actual/utxo/interval-00000/state.utxo-state.cbor` maps to `utxo/valid/interval-00000`. Missing results count as failures when rendering. `results.md` summarizes counts by rule, family and failure reason, plus valid and invalid pass rates.

- `--work DIR` puts previews in `DIR/<implementation>/`. The preview name defaults to `actual`.
- For filtered `--actual` runs, repeat `--rule` for exactly the rules submitted, e.g. `--rule GOV --rule GOVS`. These reports stay local.
- The verifier sets version and timestamp. `--implementation-commit` and `--dataset-commit` take full Git hashes (40 or 64 hex digits). With a dataset revision, an unfiltered run without `--preview` publishes under `dataset/reports/conway/`.

#### Render an existing report

```powershell
python scripts/make-report.py dataset/conway .cache/previews/my-ledger/results.json
```

### Generate Haskell results

Build the [adapter image](Dockerfile.verify) and [generate results](scripts/replay_haskell.py) from case inputs into a new directory. Both this and [dataset generation](Dockerfile) require Docker with Linux amd64 containers and network access during builds.

```powershell
docker build --platform linux/amd64 -f Dockerfile.verify -t ledger-verify:local .
python scripts/replay_haskell.py dataset/conway --output .cache/haskell
```

Verify the directory without Docker. The preview goes to `.cache/previews/haskell/`.

```powershell
python scripts/verify.py dataset/conway --actual .cache/haskell --implementation haskell --preview
```

For a subset, pass the same `--rule` options to both commands. The generator accepts `--image TAG` and prints the image ID and available ledger revision. Pass that revision to `verify.py --implementation-commit` to record it.

The [adapter](app/Verification) constructs native signatures and recomputes block body sizes and hashes. Only `CERT`, `CERTS`, `DELEG`, `POOL`, `GOVCERT` and `PRE-CERT` return complete successors. The generator writes `unsupported` for partial or decision-only acceptances and untranslatable inputs such as abstract Plutus scripts. These fail verification. Explicit rejections can pass for any rule.

## Check and regenerate the dataset

Run unit tests and validate all cases against the CDDL.

```powershell
python -m unittest discover -s test
python test/check.py dataset/conway
```

Check native translation, reproducible generation and published proof files.

```powershell
docker build --platform linux/amd64 -f Dockerfile.verify -t ledger-verify:local .
python test/native.py
docker build --platform linux/amd64 --target check --output type=cacheonly .
```

Regenerate in PowerShell with no existing `.cache/generated/conway` directory.

```powershell
docker build --platform linux/amd64 -t ledger:local .
New-Item -ItemType Directory -Force .cache/generated
docker run --rm --network none --mount "type=bind,source=$PWD/.cache/generated,target=/output" ledger:local generate /output
```

Compare the trees in a Unix shell with `diff -qr dataset/conway .cache/generated/conway`. Schema checks can miss changed values.

## Coverage and limits

### What a pass establishes

`--actual` checks the final modeled successor or rejection. It cannot authenticate the binary, observe intermediate states, native-only fields, events or side effects, or distinguish rejection reasons, check order or failing steps. Rejecting for the wrong reason can pass. Report decoding failures and crashes separately.

Validity is local. `UTXO` success leaves `UTXOW` witness checks open. An `isValid = false` transaction can succeed by spending collateral. `RATIFY-Reject` is a successful transition that rejects an action.

### How the suites compare

**Direct coverage** counts [rules](dataset/conway/proofs/obligations.agda) with an expected successor or a comparison against one. One [`LEDGER` transaction][ledger-rule] can exercise up to 12 rules. Nested calls require traces to measure and earn no separate credit.

| Suite | Direct rules | Best use and limits |
|---|---:|---|
| [This dataset](dataset/conway) | 25/25 (100%) | Use for rule-level checks independent of Haskell. Full Agda successors for all rules and rejections for all 17 that can fail. Add paired cases varying one condition. |
| [Blueprint][blueprint] | 1/25 (4%) | 2,574 `LEDGER` transactions including minting and Plutus. Haskell supplies 2,408 successors and 166 rejections, so shared bugs can pass. Repeated snapshots increase I/O. Two long tests are omitted. |
| [PRAGMA][pragma] | 0/25 (0%) | [368 Amaru fixtures][amaru] cover 126 phase-one passes, 237 rejections across 79 named predicates and 5 decode failures. No successors or phase-two checks. |
| [Haskell tests][native] | 13/25 (52%) | [Generators][generators] compare 12 rules to Agda. [Scenario hooks][hooks] recheck `LEDGER` and add [`NEWEPOCH`][hook-rules]. The count excludes native Plutus, codec and golden tests. Generators can miss rare or excluded inputs. Export counterexamples for other clients. |

[Node tests](https://github.com/IntersectMBO/cardano-node-tests) exercise running clusters. To compare cost effectiveness, count distinct known faults detected in equal replay time. Report storage and adapter effort separately.

### Finite input coverage

The [generator](app/Generation) exhausts the declared combinations **within each of [99 families](scripts/dataset.py)**, fixing [other fields](app/Generation/Fixtures.hs). Synthetic states may violate invariants or be unreachable from genesis. Counts cannot predict mainnet agreement.

- `UTXO` interval slots span 0–2 with bounds absent or 0–2. `CERTS`, `GOVS`, `RATIFIES` and `CHAINS` enumerate lengths 0–2. Four extra `CERTS` cases include one length-three sequence.
- With [three fixed transactions](app/Generation/Transactions.hs), raising the `LEDGERS` length limit from 3 to 10 increases the case count from 40 to 88,573. [All 27 length-three prefixes fail](dataset/conway/ledgers/invalid). To reach a fourth step, spend outputs from earlier successes.
- Generation requires 47 success labels and rejection coverage for all 17 fallible rules. Most labels come from fixtures. `RATIFY` reads the derivation. Each sequence rule has one label. Labels cannot establish premise, branch or error coverage. Even a certificate for another rule can trigger `POOL` rejection.

## The most important proved properties for a blockchain

The [property catalogue][properties] at [Agda revision `fdb12c13`][agda-revision] lists **16 proved results, four unproved statements and two ideas**. The [dashboard](https://intersectmbo.github.io/formal-ledger-specifications/site/ledger-properties-dashboard.html) counts model properties. It cannot measure how much of a node is verified.

### What the Agda proofs establish

1. **Deterministic execution.** For fixed well-typed inputs and lawful external functions, every [evaluator][evaluator-laws] success is valid (soundness), failure excludes all successors (completeness) and valid derivations agree (uniqueness). This extends to finite sequences of transactions and [blocks][chain-computation]. [`POOLREAP`](app/Oracle/Rules.agda) uses a totality proof. Consensus selects the chain.
2. **Transaction-level ADA conservation.** [`LEDGER`][ledger-freshness] preserves the sum of UTxO coin, fees, deposits, donations and reward balances on normal and collateral paths, subject to [ID freshness and withdrawal remapping](#coin-preservation-and-total-supply).
3. **Balanced rewards.** Each [update][reward-update] satisfies `Δtreasury + Δreserves + Δfees + sum(rewards) = 0`. The [calculation][reward-flow] proves `Δtreasury ≥ 0` and `Δfees ≤ 0`. [Haskell][native-reward-balance] asserts the equation. Debit affordability remains open.
4. **Equivalent deposit representations.** [Bisimulation][split-deposit-storage] proves that two Agda models using unified and split deposits agree on acceptance, rejection and corresponding successors for `LEDGER` and `LEDGERS`. Each native adapter must preserve purpose, owner and amount across steps, including epochs.
5. **Governance and account integrity.** Each guarantee applies to specific transitions.

| Property | Proved scope |
|---|---|
| [Governance deposits][ledger-deposits] | `LEDGER` preserves an initial match between action IDs and deposit keys. Amounts are separate. |
| [Reward accounts][reward-domain-theorem] | `POOLREAP`, `EPOCH` and `NEWEPOCH` preserve account membership. Balances may change. |
| [Delegations][vote-delegations] | Certificate processing preserves an initial restriction to registered DReps, abstention or no confidence. |
| [Last vote][ledger-proof] | For each voter and action, an accepted `isValid = true` transaction records its last vote. |
| [Expired DReps][expired-dreps] | Epoch processing preserves the specified equivalence of states agreeing on non-expired DReps. |
| [Parameter groups][parameter-groups] | Every proposed change in an accepted `isValid = true` transaction belongs to at least one group. |

[Haskell `a4219528`][haskell-revision] pairs staking deposits with [account balances][native-account] and proposal deposits with [actions][native-proposal] by construction. [Delegation tests][native-delegation] document the bootstrap exception for unregistered DReps and cleanup on exit.

### Which blockchain guarantees remain open?

The sources reviewed provide **no end-to-end proof for the production Conway node**. The highest priorities are **whole-chain ADA conservation, prevention of double spending and authorization**. A balanced payment can still debit the wrong owner.

| Guarantee | Evidence outside Agda and its limits |
|---|---|
| Total supply | The [Shelley proof][shelley-conservation] is [outdated][shelley-proof-warning]. [Conway tests][native-epochs] compare total ADA including donations across sampled epoch boundaries. |
| No double spending | [Mempool tests][native-duplicates] check duplicate and overlapping transactions. A [node test][node-duplicate] resubmits a signed transaction. Arbitrary histories remain unproved. |
| Authorization | Tests cover [missing or invalid witnesses][native-witnesses] as well as [wrong keys and altered messages][crypto-signatures]. |
| Native assets | [Mary's proof][mary-conservation] relates value changes to net minting. [Conway requires minting scripts][native-policies]. [Node tests][node-minting] exercise minting and burning. |
| Plutus execution | [Amaru tests][amaru-evaluator] compare program results and execution budgets on reference cases. |
| Enactment and refunds | Tests check [refund amounts and recipients][native-refund-test], [withdrawal timing and treasury transfers after deregistration][native-treasury-test]. |
| Hard forks | [Migration tests][native-fork] check pool VRF key hashes across protocol versions 10 and 11. |
| Implementation equivalence | [Cross-client suites](#how-the-suites-compare) compare finite observations. A shared omission can pass every case. |
| Consensus | [Praos Theorem 11][praos-security] proves probabilistic persistence and liveness for the protocol model under assumptions on honest stake, delay, stake shifts and randomness. |

[Node 10.5.1][node-pv10] reports successful Conway protocol 10 regressions on two UTxO backends. [Node 10.7.1][node-fork] reports a successful Byron-to-Conway 10 hard fork. Neither report establishes which tests passed at the pinned ledger revision.

## Gaps in the Conway Agda specification

The counterexamples below come from reading the definitions. They have not been executed or type-checked. A synthetic state can refute a universal claim. A production fault also requires a reachable history and evidence about the deployed code.

### Conditions on proved properties

#### Coin preservation and total supply

- **[Fresh IDs][utxo-freshness].** The proof assumes the transaction ID is absent from the current UTxO. The oracle accepts arbitrary IDs. Suppose `(X, 0)` holds 700 and another input of 1,000 funds 900 at that same key plus a fee of 100. The [left-biased union][left-biased-union] keeps 700, dropping the total from 1,700 to 800 despite balanced flows. Check freshness or prove that new output keys, including collateral returns, cannot overlap surviving keys. Production also needs correct hashing, collision assumptions and replay protection. Finite hashes cannot be globally injective. Governance ID reuse needs separate treatment.
- **[Withdrawal remapping][injective-key-remapping].** `UTXO` counts withdrawals received and `CERTS` accounts for rewards debited. Their combined proof assumes injective key remapping preserves sums. Prove this by pairing each entry with its image. A single network makes dropping network IDs injective on the relevant keys.
- **Affordable debits.** With zero reserves, changes of +1 to treasury and −1 to reserves balance with no other flows. [`applyRUpd`][applyrupd] clips reserves at zero while crediting treasury. To prove the supply cap, establish the initial total including treasury and reserves, affordability of pending updates, and conservation across blocks, rewards, pool reaping, donations, governance payouts and migrations.

#### Proposal spending and deposits

[Deposit growth][deposit-growth] and [minimum spend][minimum-spend] assume sums distribute over pointwise map addition. Prove this by separating shared and exclusive keys. Growth concerns the proposal update function. Collateral-only transactions need not commit proposals.

The minimum excludes stake and DRep deregistrations. A deposit of 100, refund of 60 and fee of 1 require only 41 under [net accounting][net-deposits]. Keep the restriction or count refunds as funding. Withdrawals also reduce fresh wallet funds required.

[`govDepsMatch`][govdepsmatch] compares keys. [`EPOCH`][epoch-deposits] assumes removed actions, including orphans, have deposits. Establish the initial match, track queued removals through transactions and prove uniqueness and amounts separately.

The [`CHAIN` theorem][chain-theorem] updates the ledger in the **old** epoch state. The [rule][chain-step] uses the **ticked** state. Changes to snapshots or enactment can therefore fall outside the theorem. Generalize to arbitrary successors using actual tick and block derivations, with the reference-script-size bound at the appropriate state.

#### Eventual governance refunds

For an initially matched state with an unexpired action expiring at `E`, the [theorem][refund-deadline] assumes every state, including the last, has either lost the deposit or processed at most epoch `E + 1`. Reaching `E + 2` forces absence by assumption. Proving the [CIP-1694 lifecycle](https://cips.cardano.org/cip/CIP-1694#lifecycle) requires three further results.

1. **Removal.** Derive the deadline by induction through [ratification][ratification-removals] at `E + 1` and [removal][next-epoch] at `E + 2`. Cover earlier enactment, orphan removal and ID non-reuse.
2. **Progress.** Require processing every intervening epoch or prove catch-up. A finite trace may stop early. Wall-clock deadlines also require chain progress.
3. **Payment.** [Epoch accounting][epoch-accounting] credits eligible accounts and sends unclaimed amounts to the treasury. Prove eligibility at payout, destination and amount, including equal deposits grouped under one address. [Haskell][haskell-refunds] processes each action separately.

### Open properties

The first four have Agda statements. The last two still need formalization.

#### Credential deposits match reward accounts

**Likely provable for membership.** The [claim][credential-deposits] uses `≡` on list representations. [Withdrawals][withdrawal] can move zeroed accounts first. Use extensional equality `≡ᵉ` or prove identical ordering. Show both domains change together under [certificates][credential-certificates], stay fixed on collateral paths and remain equal through transactions, blocks and epochs. Total coin alone cannot exclude orphan deposits.

#### Well-formed protocol parameters

**False over [arbitrary states][definition-of-invariant].** The [predicate][parameter-invariant] checks current parameters only. An empty block crossing an epoch can [install staged parameters][staged-enactment] with `maxTxSize = 0`, violating [positivity][positive-parameters]. Cover current and staged parameters and pending updates from initialization or migration through [admission][proposal-admission], ratification and enactment. Group membership alone cannot establish validity.

#### Enactment changes only at an epoch boundary

**Likely provable.** In [`CHAIN`][chain-step], block processing leaves enactment untouched. [`TICK`][tick] can change it through [`NEWEPOCH`][newepoch] only at `lastEpoch + 1`. Equate this with [`sucᵉ lastEpoch`][epoch-step] for the [clock][abstract-clock]. Timing leaves selection, progress and migration open.

#### Active DReps remain unchanged without proposals

**False as written.** The [formula][dormant-dreps] queries one state twice. A DRep expiring at epoch 10 is [active at 10 but inactive at 11][drep-activity]. Compare states across the [expiry extension][epoch-transition], using the post-removal filter, proving successor preserves and reflects order, and excluding later registrations and retirements.

#### Last vote at chain level

**Conditional.** [`GOVS`][govs-result] assumes the voting transaction ID differs from the one that created the action. `LEDGER` processes proposals before votes. Define the last effective vote by voter, role and action. Prove persistence until replacement, [deregistration][orphan-votes] or action removal. Recording alone leaves voting weight and tally open.

#### Voting power after a self-funded proposal

**The deposit transfer alone is neutral.** Moving 100 from a credential's UTxO to its own [deposit stake][voting-stake] preserves absolute stake. Paying a fee of 1 reduces it by 1. Compare equivalent snapshots holding delegation, active representative and other flows fixed. Relative voting power also depends on the denominator.

### Gaps in the executable oracle

The [oracle](app/Oracle/Oracle.agda) instantiates Conway with [specific external functions][functions]. Replacements must satisfy their interface laws. Rule changes require revisiting computational proofs and affected invariants.

| Area | Current limit and consequence | How to close the gap |
|---|---|---|
| [Wire format](cddl/conway) | Structured inputs exclude production codecs, malformed bytes and exact signing data. | Specify era-specific decoding, preserve original bytes and relate decoded values to the model. |
| [Configuration][network-constants] | Network 0, 4,320 slots per epoch, 10-slot stability windows and maximum supply parameter 1 cannot validate production timing or economics. | Bind chain parameters and test transition points. |
| [Hard forks][era-transitions] | Fixtures start at 10.0. Updating a version field skips migration and the next era's rules. | Specify each migration and prove invariants across it. |
| [Assets][values] | All values have size 1 and no policies. `UTXO` requires zero minted coin. Token accounting, policy enforcement and multi-asset collateral remain open. | Extend the [algebra][value-algebra] with asset and policy IDs, bundle sizes, signed mint/burn quantities and redeemer indices. Prove authorized per-asset changes. |
| [Arithmetic](cddl/conway/primitives.cddl) | Agda uses unbounded integers and exact fractions. Cases bound slots, epochs and execution units but some coins exceed 64 bits. | Prove intermediate and stored bounds or specify checked failures. Match conversions and rounding. |
| [External answers](app/Generation/Wire.hs#L70-L94) | When present, `external.external-answers.cbor` supplies one signature verdict, one Plutus verdict and one output size per case, even across blocks. This excludes mixed results and can hide wrong arguments. The proof-of-possession callback always succeeds and has no known Conway caller. | Key answers by verification inputs and sizes by output. Extend the [Boolean Plutus interface][plutus-interface]. |
| [Cryptography][hashes-and-signatures] | IDs, keys, signatures, datums and redeemers are numbers. Key and script hashes are supplied, datum and auxiliary hashes are identities, and required integrity hashes are zero. Witness checks cannot establish ownership. | Derive commitments from actual bytes, verify signatures and state collision resistance and unforgeability assumptions. |
| [Sizes and fees][sizes-and-fees] | Declared transaction and script sizes and shared output size cannot certify fees, byte limits or minimum coin. | Measure encoded transactions, scripts, values and outputs including collateral returns. Apply the protocol fee schedule. |
| [Scripts][scripts] and [time][plutus-execution-budgets-and-time] | Native timelocks run. Plutus V1–V3 scripts carry only language, hash and size. Context, slot-to-UTC result and script fee are zero. Declared units and collateral paths cannot establish actual execution or cost. | Verify a versioned evaluator with script bytes, contexts, cost models, prices, language views and POSIX ranges, including conversion failures. |
| [Addresses][addresses] | [Omitted pointers and size-only bootstrap attributes](cddl/conway/transactions.cddl) limit encoding and witness fidelity. [Pointer funds remain spendable][pointer-staking] without pointer staking. | Retain observable address bytes or prove each projection sufficient. |
| [Pools][pool-records-and-retirement] | VRF keys, relays and metadata are absent. Agda can schedule unknown pools or invalid retirement epochs. | Add relevant fields and current epoch. Match the [Conway rule][haskell-conway-pool-rule] on [registration and retirement dates][haskell-retirement] (`current < retirement ≤ current + Emax`). |
| [Governance IDs][gov] | Conversion drops unused predecessors for information and treasury withdrawals. Distinct inputs can coincide without violating parent checks. | Restrict or normalize unused fields and prove the projection harmless. |
| [Redeemers][redeemer-indexing] | Ordering and lookup differences can select a wrong redeemer despite matching script verdicts. | Prove indexing agreement for every purpose, including set permutations. |
| [Incremental rewards][tick] | [Updates](cddl/conway/epoch.cddl) are absent or complete. Interrupted computations are invisible. | Prove every valid schedule completes identically and applies once at the right boundary. |
| [Skipped epochs][newepoch] | A tick from epoch 10 directly to 12 leaves the epoch unchanged, delaying rewards, retirements, enactment and refunds. | Require each boundary or verify repeated ticking through empty epochs. |
| [Blocks][block-conversion] | Conversion compares supplied sizes and hashes with headers. Both can be wrong. [`BBODY`][bbody] checks declared execution units and reference scripts but omits header and block byte limits. | Derive commitments from transactions and enforce byte limits at validation. |
| [Consensus][consensus-and-node-behavior] | `CHAIN` and `CHAINS` update a supplied history. They cannot establish finality, inclusion, propagation or rollback safety. | Compose with header verification, leader election, chain selection, rollback, networking and mempool rules. |

### Transferring proofs to implementations

Agda's `--safe` results leave these parts of the executable path trusted.

| Gap | Consequence and remedy |
|---|---|
| [Protocol updates][protocol-update-decision-procedure] | Equivalence of the [field test][optional-field-test] to preservation of well-formedness is postulated. Show passing updates preserve positivity and each failure installs zero in some well-formed record. The chain invariant is separate. |
| [Signature correctness][signature-correctness] | The proof errors if forced. A signer returning 0 and a constant-false verifier contradict the [signing law][signing-law] even for matching keys. Separate mock verdicts from lawful signing or weaken the interface to a decidable predicate. |
| [Timelocks][timelock-conversion] and [coercions](app/Oracle/Oracle.agda#L148-L200) | Replace unchecked termination with structural recursion and `TrustMe` with typed conversions or equality proofs. |
| [Block][block-conversion] and [reward conversion][reward-conversion] | Inconsistent blocks and unbalanced updates can pass CDDL checks but fail before evaluation. Use total decoders and distinguish malformed data, conversion failure, rule rejection and execution failure. |
| [Serialization](app/Generation/Wire.hs) and [normalization](scripts/typed.py) | The generator serializes fixtures and answers separately. Prove round trips and that normalized equality captures exactly the intended equivalence, including order observed by later steps. |
| Extraction, GHC, adapters and scoring | Verify translations or independently check outputs. Bind the binary, configuration and submitted results to the reviewed revision. Compare complete states and, where required, errors, positions and events. |

### What an implementation must still prove

Generated [obligations](dataset/conway/proofs/obligations.agda) provide [evidence types](dataset/conway/proofs/rules.agda) and row counts. **No implementation-specific proof is supplied.** Applying [`complete`](dataset/conway/proofs/completeness.agda) requires three steps per rule.

1. Define admissible inputs `X`, external profile, decoder, observable state `Y` and total deterministic `cpp` returning rejection or an observed successor. Justify correspondence to real code. Restricting inputs or observations weakens the claim.
2. Bind `rows` to the actual ordered corpus and prove `replay` equality on every row. Counts and passing reports cannot supply this proof.
3. Map every input to a representative via `index`. Prove `spec-law` and `cpp-law` with the same `restore` function reconstructing each result from its representative.

Then `conforms` gives equality on `X`. [`traces`](app/Oracle/Completeness.agda) lifts agreement at **every state and signal** to finite sequences from a common state until rejection. Preserve the state relation at every step. Liveness needs separate assumptions.

The [C++ helper](dataset/conway/proofs/reduction.hpp) asserts the implementation law for a supplied input. The [interval example](dataset/conway/proofs/interval.cpp) selects among [48 outcomes](dataset/conway/proofs/interval.inc) by relative order of unsigned 64-bit slots. It covers only inclusive lower and exclusive upper bounds. The [integration check](build.nix) type-checks Agda and syntax-checks C++. It runs no model checker and proves no full `UTXO` reduction.

### Recommended priorities

1. Correct the DRep and parameter statements, generalize the chain deposit theorem and separate removal, progress and payment.
2. Prove ID freshness, both finite-map lemmas, debit affordability and epoch conservation.
3. Align pool retirement with Haskell. Verify external interfaces and conversions. Add production sizes, asset and script semantics.
4. Prove each client's correspondence by reduction or two-way simulation. Preserve totals for supply claims and identities, amounts, eligibility and history for refunds and votes.

[ledger-rule]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger.lagda.md
[blueprint]: https://github.com/cardano-scaling/cardano-blueprint/tree/c2fa291497806b23fa74dcdc79fa41e1cc5159bf/src/ledger/conformance-test-vectors
[pragma]: https://pragma-org.github.io/node-diversity-conformance/scenarios/ledger-rules/
[amaru]: https://github.com/pragma-org/node-diversity-conformance/tree/8ab3e9946e185ff3521eb884590446aab93822a5/scenarios/ledger-rules
[native]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/test/Main.hs
[generators]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Spec/Conway.hs
[hooks]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Conway.hs
[hook-rules]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Core.hs
[properties]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/build-tools/static/mkdocs/docs/ledger-properties-dashboard.md
[agda-revision]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/README.md
[evaluator-laws]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Interface/ComputationalRelation.lagda.md?plain=1#L326-L400
[chain-computation]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/Computational.lagda.md
[ledger-freshness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/PoV.lagda.md?plain=1#L35-L66
[reward-update]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Rewards.lagda.md?plain=1#L487-L498
[reward-flow]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L220-L295
[native-reward-balance]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Rules/NewEpoch.hs#L199-L213
[split-deposit-storage]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Conformance/Equivalence.lagda.md?plain=1#L415-L450
[ledger-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/GovDepsMatch.lagda.md?plain=1#L45-L68
[reward-domain-theorem]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/ConstRwds.lagda.md?plain=1#L71-L112
[vote-delegations]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs/Properties/VoteDelegsVDeleg.lagda.md
[ledger-proof]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/LastVoteApplied.lagda.md?plain=1#L109-L143
[expired-dreps]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/ExpiredDReps.lagda.md
[parameter-groups]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/ChangePPGroup.lagda.md?plain=1#L51-L61
[haskell-revision]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/README.md
[native-account]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/State/Account.hs#L60-L90
[native-proposal]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Governance/Procedures.hs#L232-L269
[native-delegation]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/testlib/Test/Cardano/Ledger/Conway/Imp/DelegSpec.hs#L273-L298
[shelley-conservation]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/formal-spec/hand_proofs.tex#L266-L334
[shelley-proof-warning]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/formal-spec/properties.tex#L10-L16
[native-epochs]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/impl/testlib/Test/Cardano/Ledger/Shelley/ImpTest.hs#L1738-L1771
[native-duplicates]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/testlib/Test/Cardano/Ledger/Conway/Imp/LedgerSpec.hs#L255-L286
[node-duplicate]: https://tests.cardano.intersectmbo.org/cardano_node_tests.tests.html#cardano_node_tests.tests.test_tx_negative.TestNegative.test_duplicated_tx
[native-witnesses]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/impl/testlib/Test/Cardano/Ledger/Shelley/Imp/UtxowSpec.hs#L47-L94
[crypto-signatures]: https://github.com/IntersectMBO/cardano-base/blob/a4b01d1b990fab63505f2c20b79ccbbed033f3fc/cardano-crypto-tests/src/Test/Crypto/DSIGN.hs#L262-L271
[mary-conservation]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley-ma/formal-spec/properties.tex#L41-L89
[native-policies]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/UTxO.hs#L62-L74
[node-minting]: https://tests.cardano.intersectmbo.org/cardano_node_tests.tests.html#cardano_node_tests.tests.test_native_tokens.TestMinting
[amaru-evaluator]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-uplc/tests/conformance.rs#L146-L214
[native-refund-test]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/testlib/Test/Cardano/Ledger/Conway/Imp/EpochSpec.hs#L85-L106
[native-treasury-test]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/testlib/Test/Cardano/Ledger/Conway/Imp/EpochSpec.hs#L441-L490
[native-fork]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/testlib/Test/Cardano/Ledger/Conway/Imp/HardForkSpec.hs#L27-L106
[praos-security]: https://eprint.iacr.org/2017/573.pdf#page=29
[node-pv10]: https://tests.cardano.intersectmbo.org/test_results/node/tag_10_5_1.html
[node-fork]: https://tests.cardano.intersectmbo.org/test_results/node/tag_10_7_1.html
[utxo-freshness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/PoV.lagda.md?plain=1#L51-L57
[left-biased-union]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L516-L540
[injective-key-remapping]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs/Properties/PoV.lagda.md?plain=1#L48-L78
[applyrupd]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L385-L405
[deposit-growth]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/GenMinSpend.lagda.md?plain=1#L54-L91
[minimum-spend]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/MinSpend.lagda.md?plain=1#L53-L66
[net-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L462-L481
[govdepsmatch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/Base.lagda.md?plain=1#L56-L67
[epoch-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/GovDepsMatch.lagda.md?plain=1#L78-L99
[chain-theorem]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/GovDepsMatch.lagda.md?plain=1#L53-L108
[chain-step]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain.lagda.md?plain=1#L91-L113
[refund-deadline]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/EventuallyRefunded.lagda.md?plain=1#L108-L184
[ratification-removals]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ratify.lagda.md?plain=1#L732-L759
[next-epoch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L640-L657
[epoch-accounting]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L724-L748
[haskell-refunds]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Rules/Epoch.hs#L183-L197
[credential-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/CredDepsEqualDomRwds.lagda.md?plain=1#L49-L59
[withdrawal]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L597-L612
[credential-certificates]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L444-L465
[definition-of-invariant]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Interface/STS.lagda.md?plain=1#L184-L188
[parameter-invariant]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/PParamsWellFormed.lagda.md?plain=1#L44-L48
[staged-enactment]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L775-L805
[positive-parameters]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/PParams.lagda.md?plain=1#L261-L276
[proposal-admission]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov.lagda.md?plain=1#L511-L529
[tick]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/RewardUpdate.lagda.md
[newepoch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L814-L840
[epoch-step]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/EpochStep.lagda.md
[abstract-clock]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Epoch.lagda.md?plain=1#L33-L87
[dormant-dreps]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/NoPropSameDReps.lagda.md?plain=1#L39-L43
[drep-activity]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov/Actions.lagda.md?plain=1#L524-L529
[epoch-transition]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L691-L698
[govs-result]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov/Properties/LastVoteApplied.lagda.md?plain=1#L78-L90
[orphan-votes]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger.lagda.md?plain=1#L136-L144
[voting-stake]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L448-L491
[functions]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda
[network-constants]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Epoch.agda#L12-L29
[era-transitions]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Enact.lagda.md?plain=1#L172-L181
[values]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/TokenAlgebra/Coin.lagda.md
[value-algebra]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/TokenAlgebra/Base.lagda.md
[plutus-interface]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Script/Structure.agda#L48-L66
[hashes-and-signatures]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L64-L84
[sizes-and-fees]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L579-L604
[scripts]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Script/Structure.agda
[plutus-execution-budgets-and-time]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L89-L119
[addresses]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Address.lagda.md?plain=1#L90-L107
[pointer-staking]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L382-L396
[pool-records-and-retirement]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L482-L515
[haskell-conway-pool-rule]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Era.hs#L254
[haskell-retirement]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/impl/src/Cardano/Ledger/Shelley/Rules/Pool.hs#L307-L323
[gov]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Gov.agda
[redeemer-indexing]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L92-L114
[block-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Chain.agda#L60-L74
[bbody]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/BlockBody.lagda.md
[consensus-and-node-behavior]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Introduction.lagda.md?plain=1#L87-L106
[protocol-update-decision-procedure]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L39-L60
[optional-field-test]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/PParams.lagda.md?plain=1#L334-L342
[signature-correctness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Crypto/Structure.agda#L17-L30
[signing-law]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Crypto.lagda.md?plain=1#L59-L63
[timelock-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Transaction.agda#L22-L31
[reward-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Rewards.agda#L60-L82
