# Cardano ledger dataset

Test a Conway ledger implementation against the executable [Agda specification](https://github.com/IntersectMBO/formal-ledger-specifications/tree/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification) at protocol version **10.0**. The [dataset](dataset/conway) covers **25 rules** with **23,753 cases**. Agda accepts 8,228 and rejects 15,525.

**A full pass establishes agreement on the recorded cases.** See [Coverage and limits](#coverage-and-limits) for what the oracle abstracts and what remains to prove for other inputs.

## Read a case

Use Python 3.11+ from the repository root. This command displays a transaction with named fields.

```powershell
python scripts/dataset.py inspect dataset/conway/utxo/valid/interval-00000/input/signal.spec-transaction.cbor
```

Each case lives at `dataset/conway/rule/{valid,invalid}/name/`. Path components use only lowercase ASCII letters, digits, hyphens and dots. Rule IDs such as `UTXO` map to lowercase directories such as `utxo`. Start each case from its supplied state. Pass only the rule and the files in `input/` to the implementation. **All inputs must decode.**

| Case | Required outcome |
|---|---|
| [Valid UTXO](dataset/conway/utxo/valid/interval-00000) | Accept and match the complete successor in `expected/`. |
| [Invalid UTXO](dataset/conway/utxo/invalid/interval-00001) | Reject the transition. The case contains only `input/`. |
| [Valid RUPD without a reward update](dataset/conway/rupd/valid/reward-window-00000) | Accept and return CBOR null (`f6`). |

Each `role.type.cbor` file holds one [deterministically encoded CBOR value](scripts/cbor.py). The [rule signatures](scripts/conway.py) specify which roles are present. Python reads the layouts directly from the [Conway CDDL](cddl/conway). Field order and constructor names in choice comments also drive the [Haskell encoder](scripts/oracle.py).

Records are positional arrays. Constructor arrays start with a numeric tag. Read inputs in their supplied order.

## Canonical expected states

Each valid case contains one complete Agda successor in `expected/state.<type>.cbor`. The [generator](scripts/dataset.py) canonicalizes only the successor. The [verifier](scripts/verify.py) checks that the stored bytes are canonical.

**Implementations can emit maps, sets and deposits in their natural order.** The verifier first compares bytes. If they differ, it applies the following rules to the submitted state using the [CDDL types](cddl/conway) and compares again.

- Encode one CBOR value with definite lengths and the shortest encodings of integers, lengths and tags. Use tags 2 and 3 only for integers outside the CBOR native range, with a minimal big-endian magnitude and no leading zeros. Tag 3 represents `-1 - magnitude`. Encode fractions as tag 30 over a reduced `[numerator, denominator]` with a nonnegative numerator and positive denominator. Zero is `[0, 1]`.
- Canonicalize children first. Sort CBOR maps by encoded key, `deposits` pairs by encoded deposit purpose, and `spec-set<T>` arrays by the entire encoded member. Compare bytes lexicographically as unsigned bytes, with no length comparison first. Duplicate keys or members are invalid, including duplicates revealed by canonicalizing nested sets.
- Preserve the order of every other array, including record fields, constructor arguments, certificates and governance procedures. For example, pool owners `[2, 1]` become `[1, 2]`, while reversing two certificates changes the sequence.

Only collection order is flexible. Both expected and submitted states must already use the required CBOR encodings and satisfy the CDDL.

## Verify an implementation

Write exactly one file per case under `.cache/actual/rule/name/`. Omit the `valid` or `invalid` directory.

- On acceptance, write the complete successor using the input state's filename and type. CBOR null (`f6`) is an accepted value for an absent reward update.
- On ledger rejection, create an empty file named `rejected`.
- If a case cannot be evaluated, write a nonempty UTF-8 diagnostic to `unsupported` or `error`. Both always fail, even for an invalid case.

```powershell
python scripts/verify.py dataset/conway --actual .cache/actual --implementation my-ledger --preview
```

The verifier writes two reports under `.cache/previews/my-ledger/`.

- `results.json` records each case's verdict and any failure message.
- `results.md` shows pass and failure counts by rule and test family, pass rates for valid and invalid inputs, and counts by failure reason.

Use `--work DIR` to write under `DIR/my-ledger/`. The local implementation name defaults to `actual`. For a filtered run, repeat `--rule` for exactly the rules submitted, for example `--rule GOV --rule GOVS`. Filtered reports are always local.

The verifier generates the report version and timestamp. Optional `--implementation-commit` and `--dataset-commit` record full Git revisions (40 hexadecimal characters for SHA-1 or 64 for SHA-256). Supplying a dataset revision without `--preview` publishes a full report under `dataset/reports/conway/`.

A complete run exits with `0` for all passes or `1` for case failures. Missing, extra or malformed files stop scoring with exit code `2`.

### Render an existing report

[Version 2 JSON reports](schema/report.schema.json) use the full case path as the result key. A pass is `true` and a failure is a diagnostic string. Missing cases count as failures.

| Output | Example for the same case |
|---|---|
| CBOR file | `.cache/actual/utxo/interval-00000/state.utxo-state.cbor` |
| JSON result key | `utxo/valid/interval-00000` |

```powershell
python scripts/make-report.py dataset/conway .cache/previews/my-ledger/results.json
```

### Replay the Haskell ledger

The [verifier](Dockerfile.verify) and [generator](Dockerfile) require Docker with Linux amd64 containers and network access during builds.

```powershell
docker build --platform linux/amd64 -f Dockerfile.verify -t ledger-verify:local .
python scripts/verify.py dataset/conway --preview
```

The replay writes the Docker image ID and each rule's comparison scope to `results.md`. These details are available only during replay, so rendering the JSON report separately omits them.

The [Haskell adapter](app/Verification) constructs native signatures and recomputes block body sizes and hashes. It skips inputs it cannot translate, including abstract Plutus scripts. A discrepancy can arise in translation or in the ledger itself.

The [scorer](scripts/haskell.py) credits matching rejections for any rule. On acceptance, only the six certificate rules qualify for a full state match. Other rules expose selected fields or only the decision (`UTXOS`). Even a matching projection counts as incomplete. Skips, exceptions and incomplete results fail.

## Coverage and limits

### How the suites compare

**For rule-level verification across implementations, prioritize this dataset.** It isolates rules and gives each implementation the same expected states independently of the Haskell ledger. First close gaps in [state comparison](#replay-the-haskell-ledger) and add paired cases that vary one rule condition. For example, Haskell replay of `LEDGER` [counts proposals](scripts/haskell.py) and can miss a change to their contents.

**Direct rule coverage** counts each of the [25 Conway transitions](dataset/conway/proofs/obligations.agda) once if the suite supplies an expected successor for that rule or enables a comparison against one. This measures the checks available at the linked revisions. It gives no credit for nested calls, individual conditions or rejection reasons.

| Suite | Direct rules | Current coverage | What limits further coverage |
|---|---:|---|---|
| [This dataset](dataset/conway) | 25/25 (100%) | 8,228 accepted cases across all 25 rules and 15,525 rejections across all 17 that can fail. `--actual` checks the full model successor or rejection regardless of reason. | Input combinations multiply and [trace counts grow exponentially](#finite-input-coverage), increasing storage and replay time. Enumeration cannot cover [unmodeled behavior](#what-the-executable-model-leaves-out). Generalizing from representative cases requires [proofs for each implementation](#what-an-implementation-must-still-prove). |
| [Cardano Blueprint][blueprint] | 1/25 (4%) | 2,574 transactions including minting and Plutus. Haskell supplies 2,408 successors and 166 rejections at the `LEDGER` boundary. | Repeated state snapshots increase I/O. Blueprint already omits two long tests for little added coverage. Even a full transaction export could reproduce Haskell bugs and would omit standalone subrule and epoch transitions. |
| [PRAGMA Ledger Rules][pragma] | 0/25 (0%) | [368 Amaru fixtures][amaru] specify 126 phase-one passes, 237 rejections across 79 named predicates and 5 decoding failures. None specifies a successor. | Each new combination needs a fixture and another validation. Even complete phase-one coverage would miss phase-two execution and incorrect state updates. Both require new observations and scoring. |
| [Haskell ledger tests][native] at the [replay revision](Dockerfile.verify) | 13/25 (52%) | [Generated tests][generators] compare 12 rules with Agda. The [scenario hooks][hooks] recheck `LEDGER` and add [`NEWEPOCH`][hook-rules]. Native Plutus, codec and golden tests fall outside this count. | More samples take longer to generate and evaluate. They can miss rare cases and cannot reach inputs excluded by the generators. Other nodes need adapters or exported cases. |

One [`LEDGER` transaction][ledger-rule] can involve up to 12 of the 25 rules including nested checks. A suite can therefore exercise many rules while checking only the final transaction result. Measuring which rules actually ran requires execution traces.

Extend **Blueprint** for native transaction effects such as minting and Plutus, and **PRAGMA** for malformed bytes and specific rejection reasons. Use **Haskell generators** to discover counterexamples and export small reproductions. [Node integration tests](https://github.com/IntersectMBO/cardano-node-tests) also exercise running clusters.

The recommendation rests on what each suite can observe. To compare cost effectiveness, count distinct faults detected from the same set of known bugs under equal replay time budgets. Report adapter effort and storage separately.

### What a pass establishes

With `--actual`, the [verifier](scripts/verify.py) compares submitted files with recorded outcomes. It cannot verify which binary produced them or whether it ran the rules. Even a perfect score gives no guarantee for untested inputs or other revisions.

- **Acceptance** requires the complete [typed successor](scripts/typed.py) after normalization. Only the final result is compared. Intermediate states, implementation-specific fields, events and side effects are invisible.
- **Rejection** discards the reason, order of checks and failing step. Rejecting for the wrong reason can pass. Report decode failures, crashes and unsupported inputs separately.
- **Validity is local to the rule.** A successful `UTXO` step says nothing about the additional witness checks in `UTXOW`. A transaction with `isValid = false` can succeed by spending collateral. `RATIFY-Reject` is a successful transition that rejects a governance action.

### Finite input coverage

The [generator](app/Generation) exhausts the declared Cartesian product **within each of [99 families](scripts/dataset.py)**. Other fields come from [fixed fixtures](app/Generation/Fixtures.hs). Coverage does not extend to all combinations across families, parameters, amounts, identifiers, collection sizes, orderings or histories. Synthetic states can violate invariants or be unreachable from genesis. Case counts do not measure the likelihood of agreement on live traffic.

For example, the `UTXO` interval family uses slots 0–2 and bounds that are absent or 0–2. The generator enumerates sequences of length 0–2 for `CERTS`, `GOVS`, `RATIFIES` and `CHAINS`. Four extra `CERTS` cases include one three-certificate sequence.

With [three fixed transactions](app/Generation/Transactions.hs), raising the `LEDGERS` maximum length from 3 to 10 would grow the family from 40 to 88,573 cases. [All 27 length-three sequences already fail](dataset/conway/ledgers/invalid), so Agda would never reach a fourth transaction. To test deeper state changes, generate transactions that spend outputs of earlier successful steps.

Generation requires all 47 success labels and a rejection for each of the 17 rules that can fail. Most constructor labels come from fixture code. `RATIFY` reads the Agda derivation, and each sequence rule has one label. The printed counts cannot establish coverage of every premise, failure reason or implementation branch. For example, `POOL` can reject a certificate simply because it belongs to a different rule.

### What the executable model leaves out

The [oracle](app/Oracle/Oracle.agda) instantiates the pinned Conway rules with [specific types and functions][functions]. The [case format](cddl/conway) encodes structured model values. Even invalid cases must decode. The comparison excludes production transaction and block codecs, malformed wire data and the exact bytes used for hashing and signing.

Where present, [`external.external-answers.cbor`](app/Generation/Wire.hs) supplies **one signature verdict, one Plutus verdict and one output size per case**. All calls share the corresponding answer, even across a block sequence. This excludes mixed signature results, mixed Plutus results and varying output sizes within a case. The proof-of-possession callback always returns true.

| Area | Scope of the oracle |
|---|---|
| Network and version | The [global constants][globals] fix network ID 0, 4,320 slots per epoch, 10-slot stability windows and a maximum supply parameter of 1. The fixtures start at protocol 10.0. Hard-fork actions can change a version field without executing another era's rules or migrating state. |
| Assets | The [coin algebra][values] assigns size 1 to every value and has no policies. `UTXO` requires the minted coin amount to be zero. Multi-asset balances, token minting and burning, minting policies and their redeemer indices are out of scope. |
| Arithmetic | Agda uses unbounded naturals, integers and exact fractions. The [case types](cddl/conway/primitives.cddl) bound slots, epochs and execution units, while some coin cases exceed 64 bits. These examples cannot establish freedom from overflow, truncation or rounding errors. |
| Cryptography and sizes | Transaction IDs, keys, signatures, datums and redeemers use numbers. Key and script hashes are supplied. Datum and auxiliary-data hashing return the input. The computed script integrity hash is 0 whenever required. Fees use declared transaction and script sizes. Minimum coin uses the shared output size. |
| Scripts and time | The oracle evaluates [native timelocks][scripts]. Plutus V1–V3 scripts carry only language, hash and size. The rules can check witnesses, languages, collateral and declared execution units, but cannot verify Plutus execution or actual resource use. Cost models, prices, language views and POSIX ranges are placeholders. The validation context, slot-to-UTC result and script execution fee are zero. |
| Addresses and pools | [Addresses](cddl/conway/transactions.cddl) omit stake pointers and reduce bootstrap attributes to a size. [Pool records][certs] omit VRF keys, relays and metadata. `POOL` records a retirement without checking registration or the retirement epoch range. |
| Governance and deposits | [Conversion][gov] discards previous action IDs for information and treasury withdrawal actions. Redeemer indices depend on the oracle's [ordering and lookup functions][functions]. Adapters with split deposits must reconstruct the specification's single UTxO deposit map wherever required. |
| Epochs | [Reward updates](cddl/conway/epoch.cddl) are absent or complete, with no incremental computation state. `NEWEPOCH` advances only for the immediate successor epoch. A single tick cannot replay multiple missed epoch boundaries. |
| Blocks and consensus | [Block conversion][blocks] checks agreement of supplied body sizes and hashes with header fields before the rule runs. It never derives them from transactions. [`BBODY`][bbody] does not enforce maximum header or block byte sizes. `CHAIN` and `CHAINS` cover ledger updates. Header authentication, leader election, chain selection, rollback, networking and mempool policy are outside the model. |

### What the Agda proofs establish

For well-typed inputs and the assumed parameters, the [computational proofs][computational] establish that the evaluator returns the unique successor exactly when the formal rule permits one. Failure rules out any successor. [`POOLREAP`](app/Oracle/Rules.agda) takes its successor directly from a totality proof. This guarantee is **relative to the formal rules**. Even perfect agreement cannot reveal a check missing from both the model and the implementation.

The upstream [bisimulation][equivalence] relates two Agda models of `LEDGER` and `LEDGERS` with corresponding deposit representations. It establishes no equivalence with a Haskell or C++ binary. The [property catalogue][properties] distinguishes proved results from open claims. A passing implementation does not automatically inherit those results.

- [Value preservation][preservation] for `LEDGER` requires a transaction ID absent from the current UTxO and assumes that injective key remapping preserves coin totals. The oracle does not enforce ID freshness. The [minimum-spend bound][spend] assumes additive deposit totals and excludes refund certificates.
- [Governance deposit matching][deposits] requires initial consistency and premises about removed actions. [Eventual refunds][refunds] assume a deadline invariant along the trace and sufficient epoch progress. Deriving that invariant from `CHAIN` remains open.
- Four claims are stated without proofs at this revision. They concern matching credential deposits to reward accounts, preservation of well-formed protocol parameters, enactment changes only at epoch boundaries and unchanged active DReps without proposals. The catalogue also lists two ideas without formal statements, covering last votes at the chain level and voting power after a self-funded proposal.

The `--safe` proofs do not cover the whole executable oracle. The [foreign code][functions] postulates that its protocol-update test decides preservation of parameter well-formedness. The [signature correctness proof][crypto] raises an error if evaluated. [Timelock conversion][conversion] bypasses termination checking, and the oracle uses `TrustMe` coercions. Some CDDL-shaped inputs, such as inconsistent blocks or [unbalanced reward updates][rewards], can fail conversion before any ledger decision.

The [generator](app/Generation/Wire.hs) evaluates Haskell fixtures and serializes their inputs and results separately. There is no end-to-end proof that reading those files reconstructs the same Agda inputs or that normalized CBOR equality captures the intended state equality. Extraction, GHC, conversions, adapters and scoring remain trusted. Repeatability and schema checks can miss a shared semantic mistake.

### What an implementation must still prove

The generated [obligations](dataset/conway/proofs/obligations.agda) specify an [`Evidence` type](dataset/conway/proofs/rules.agda) for each rule and its row count. **The repository supplies no implementation-specific proof.** Applying the [`complete` theorem](dataset/conway/proofs/completeness.agda) requires three steps for each rule.

1. Define the admissible inputs `X`, profile, decoder, observable state `Y` and implementation function `cpp`. Justify that they represent the intended inputs, external answers and actual code. The theorem models a total, deterministic function returning rejection or an observed successor. Restricting `X` or dropping fields in `observe` weakens the conclusion.
2. Bind `rows` to the actual corpus and prove `replay` equality on every row. The count alone fixes neither row contents nor order. A passing report supplies no Agda proof.
3. Map every input to a representative row with `index`. Prove both `spec-law` and `cpp-law` for every input. The same `restore` function must reconstruct each side's result from its result on that representative. For example, proving that slot comparisons depend only on relative order in Agda leaves open whether the implementation overflows near the largest slot.

Given that evidence, `conforms` gives equality for all of `X`. The separate `traces` theorem lifts equality **at every state and signal** to finite sequences from a common initial state, stopping at rejection. Applying it to native states requires showing that the state correspondence survives each step. Bounded replay alone cannot establish that premise or any liveness guarantee.

The [C++ helper](dataset/conway/proofs/reduction.hpp) asserts the implementation law for a supplied input. The [interval harness](dataset/conway/proofs/interval.cpp) uses relative order to select one of [48 outcomes](dataset/conway/proofs/interval.inc) for unsigned 64-bit slots. Its assertions cover only the inclusive lower and exclusive upper bounds. The [integration check](build.nix) type-checks the Agda obligations and syntax-checks the C++ files. It supplies no implementation, runs no model checker and proves no reduction for the full `UTXO` rule.

[blueprint]: https://github.com/cardano-scaling/cardano-blueprint/tree/c2fa291497806b23fa74dcdc79fa41e1cc5159bf/src/ledger/conformance-test-vectors
[pragma]: https://pragma-org.github.io/node-diversity-conformance/scenarios/ledger-rules/
[amaru]: https://github.com/pragma-org/node-diversity-conformance/tree/8ab3e9946e185ff3521eb884590446aab93822a5/scenarios/ledger-rules
[native]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/test/Main.hs
[generators]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Spec/Conway.hs
[hooks]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Conway.hs
[hook-rules]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Core.hs
[ledger-rule]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger.lagda.md
[globals]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Epoch.agda
[values]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/TokenAlgebra/Coin.lagda.md
[crypto]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Crypto/Structure.agda
[scripts]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Script/Structure.agda
[functions]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda
[certs]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md
[gov]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Gov.agda
[blocks]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Chain.agda
[bbody]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/BlockBody.lagda.md
[conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Transaction.agda
[rewards]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Rewards.agda
[computational]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Interface/ComputationalRelation.lagda.md
[equivalence]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Conformance/Equivalence.lagda.md
[properties]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/build-tools/static/mkdocs/docs/ledger-properties-dashboard.md
[preservation]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/PoV.lagda.md
[spend]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/MinSpend.lagda.md
[deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/GovDepsMatch.lagda.md
[refunds]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/EventuallyRefunded.lagda.md

## Check and regenerate the dataset

Run the unit tests and check every input and expected state against the CDDL.

```powershell
python -m unittest discover -s test
python test/check.py dataset/conway
```

Use Docker to check native translation, repeatable generation and the published proof files.

```powershell
docker build --platform linux/amd64 -f Dockerfile.verify -t ledger-verify:local .
python test/native.py
docker build --platform linux/amd64 --target check --output type=cacheonly .
```

To regenerate the dataset in PowerShell, choose a destination without an existing `conway` directory.

```powershell
docker build --platform linux/amd64 -t ledger:local .
New-Item -ItemType Directory -Force .cache/generated
docker run --rm --network none --mount "type=bind,source=$PWD/.cache/generated,target=/output" ledger:local generate /output
```

Compare the entire generated tree with the checked-in files using `diff -qr dataset/conway .cache/generated/conway` in a Unix shell. Structural checks alone can miss changes to valid CBOR values.

## Gaps in the Conway Agda specification

The [property catalogue][properties] for [Agda revision `fdb12c13`][agda-revision] lists **16 proved results, four statements awaiting proof and two ideas**. The [dashboard](https://intersectmbo.github.io/formal-ledger-specifications/site/ledger-properties-dashboard.html) counts properties by proof status. It gives no measure of how much of a running node is verified.

**The transaction-level proofs leave whole-chain ADA conservation open.** The refund theorem also assumes the deadline condition along the trace and concludes that a deposit entry disappears. Establishing who receives the money requires a separate proof.

This analysis covers the [documented limits](#coverage-and-limits) at protocol 10.0 and compares the rules with [Haskell revision `a4219528`][haskell-revision]. The counterexamples below follow from reading the definitions. They have not been executed or type-checked in Agda. A synthetic state can refute a claim about all well-typed states. Demonstrating a production fault would also require a reachable history and evidence about the deployed code.

- [Conditions on proved properties](#conditions-on-proved-properties)
- [Open properties](#open-properties)
- [Gaps in the executable oracle](#gaps-in-the-executable-oracle)
- [Transferring proofs to implementations](#transferring-proofs-to-implementations)
- [Recommended priorities](#recommended-priorities)

### Conditions on proved properties

#### Coin preservation and total supply

| Gap | Can it be closed? | Consequence for the claim |
|---|---|---|
| [Fresh transaction IDs][ledger-freshness] | **Yes in the model.** Check freshness explicitly or adapt the proof to require only that new output keys, including collateral returns, are disjoint from surviving keys. For real transactions, justify the bytes hashed and rule out replay. A finite digest cannot be injective over arbitrary bodies. | [`UTXO`][utxo-freshness] and `LEDGER` assume the ID is absent from the current UTxO. The oracle accepts an ID as data. Colliding output keys can cause coin loss outside this assumption. Historical non-reuse of governance IDs requires a separate argument. |
| [Injective key remapping][injective-key-remapping] | **Yes.** Prove that remapping keys injectively on the finite domain preserves the sum, by pairing each original entry with its image. The single-network premise makes dropping the network part of withdrawal addresses injective on the relevant keys. | The `CERTS` withdrawal equation and thus the combined `LEDGER` proof depend on this mathematical lemma. `UTXO` alone accounts for withdrawals entering its state on the valid path. The certificate side accounts for those coins leaving rewards. |
| Whole-chain ADA conservation | **Yes for suitably constrained states.** Define the total including treasury and reserves. Prove the initial total, sufficient balances for every debit, and conservation through reward updates, pool reaping, governance payouts, donations, blocks and migrations. | [`LEDGER`][ledger-freshness] sums UTxO coin, fees, deposits, donations and reward balances. It proves a transaction equation. The [reward-domain theorem][reward-domain-theorem] preserves account membership across epoch processing. Neither result fixes reward amounts or proves the supply cap over a chain. |

**Why freshness matters.** Suppose a surviving output `(X, 0)` holds 700. Another input worth 1,000 is spent to create 900 at `(X, 0)` with a fee of 100. The balance equation sees 1,000 on each side. The [left-biased union][left-biased-union] keeps the existing 700 and discards the new 900. With all other pots unchanged, the total falls from 1,700 to 800. This example uses a freely supplied ID. It gives no evidence that a corresponding hash collision occurred.

**Why balanced updates alone are insufficient.** A [reward update][reward-update] with treasury change +1, reserve change −1, zero fee change and no rewards satisfies the flow and sign checks. On a synthetic state with zero reserves, [`applyRUpd`][applyrupd] clips the reserve result to zero while crediting the treasury. A supply proof must establish that generated and pending updates are affordable when applied.

#### Proposal spending and deposits

**Deposit growth and minimum spend.** Both [growth][deposit-growth] and [minimum spend][minimum-spend] take additivity of coin totals under pointwise map addition as a premise. Prove this by partitioning keys into those present in just one map and those shared by both. The growth lemma concerns the proposal update function. It does not say that every accepted transaction commits its proposals. A transaction marked `isValid = false` can take the collateral path.

**Refund certificates.** The lower bound excludes stake and DRep deregistrations. **Keep the restriction or change the bound.** The [accounting][net-deposits] nets deposits against refunds. A proposal deposit of 100 and a deregistration refund of 60 require only 40 of net deposits. With a fee of 1 and no other payments, the equation can balance at 41. A general result should count gross refunds as funding or bound the net requirement. The existing theorem says nothing about a minimum amount of fresh wallet funds when refunds or withdrawals are available.

**Matching governance deposits.** [`govDepsMatch`][govdepsmatch] compares sets of action keys. [`LEDGER`][ledger-deposits] preserves an initial match. [`EPOCH`][epoch-deposits] also assumes that actions marked for removal, including orphans, have deposits. Prove the initial relation, track queued removals through intervening transactions and establish uniqueness and amounts separately. Two states with the same deposit keys but different amounts pass the key comparison.

The [`CHAIN` theorem][chain-theorem] has a further restriction. Its named successor `cs'` reinstates the **old** epoch state except for the ledger field. The [actual rule][chain-step] retains the **ticked** epoch state with the updated ledger field. If the tick changes the enactment state or snapshots, the theorem’s successor cannot represent that result. The theorem also carries a separate reference-script-size bound. Generalize it to arbitrary successors and use the actual tick and block derivations, with the size bound at the appropriate state. The published type alone cannot justify matching across every boundary.

#### Eventual governance refunds

The [formal theorem][refund-deadline] starts with a matching state and a present, unexpired action. For expiry epoch `E`, it assumes that **each state on the trace**, including the final one, satisfies either “the deposit is gone” or “the last processed epoch is at most `E + 1`.” It also assumes the final epoch is at least `E + 2`. At that point the second alternative is impossible. The proof is valid, but the premise supplies the central fact about the deadline.

Three distinct guarantees require different work.

1. **Removal by a deadline looks provable by induction.** Show that a surviving expired action enters [the removal set of `RATIFIES`][ratification-removals] at `E + 1`, that the [next epoch][next-epoch] removes the associated deposit, and that later transactions cannot reuse the same action ID. Handle earlier enactment and orphan removal too.
2. **Progress needs an external assumption.** A finite trace may end before the deadline. A later slot does not ensure [`NEWEPOCH`][newepoch] advances over a missed epoch. Require processing of the intervening boundaries or specify and verify catch-up. A wall-clock guarantee also needs chain progress.
3. **Correct payout needs a separate proof.** [Epoch accounting][epoch-accounting] credits eligible reward accounts and routes unclaimed value to the treasury. Registration at proposal time does not ensure registration at payout. Prove the amount and destination for both paths, including two equal deposits returned to one address. Check that grouping preserves multiplicity when it drops action IDs. The [Haskell rule][haskell-refunds] processes each removed action separately.

A missing deposit key alone cannot distinguish a correct refund, a treasury transfer, or a bookkeeping loss. A proof of the [CIP-1694 lifecycle](https://cips.cardano.org/cip/CIP-1694#lifecycle) would need to specify both timing and payout.

### Open properties

The catalogue states the first four properties in Agda. The last two still need formal statements.

#### Credential deposits match reward accounts

**Likely provable as equality of membership.** The [claim][credential-deposits] uses Agda equality `≡`. For sets represented by lists, identical membership does not in general imply identical order or representation. Use extensional equality `≡ᵉ` as in the governance-deposit predicate, or prove that both representations remain identical. A [withdrawal][withdrawal] can put zeroed accounts first without changing the deposit keys.

Prove the two domains change together under [registration, delegation and deregistration][credential-certificates], then lift through certificate lists, transactions, blocks and epochs. Handle collateral-only transitions by showing both domains stay fixed. Until then, a proof of total coin alone cannot rule out a reward account with no corresponding deposit or an orphaned credential deposit. Domain equality would still leave deposit amounts open.

#### Well-formed protocol parameters

**False over arbitrary states as written.** The [predicate][parameter-invariant] checks current parameters only. Choose a well-formed current set and a pending `fut.es` with `maxTxSize = 0`. At the next boundary [`EPOCH` installs the pending enactment state][staged-enactment]. An empty block need not exercise any transaction-size check. The new parameters violate [the positivity test][positive-parameters]. The [definition of invariant][definition-of-invariant] ranges over all related states, including synthetic states.

**Repair.** Prove a stronger invariant covering current and staged parameters and all pending parameter updates, starting from a valid initial or migrated state. Use [proposal admission][proposal-admission] and preservation under ratification and enactment. Separately prove the foreign update test below. The [nonempty update-group theorem][parameter-groups] establishes that an accepted update belongs to a parameter group. It leaves positivity of the updated fields and economic safety open.

#### Enactment changes only at an epoch boundary

**Likely provable for the concrete clock.** Inspect [`CHAIN`][chain-step], [`TICK`][tick] and [`NEWEPOCH`][newepoch]. The non-advancing branch leaves enactment untouched. Block processing changes the ledger and block counts. The two advancing branches require `lastEpoch + 1`. The [claim][epoch-step] uses `sucᵉ lastEpoch`. For the [abstract clock][abstract-clock], supply the law equating these expressions, prove it for the concrete clock, or align the statement with the rule.

The missing result concerns **when** a change can occur. It would leave open whether the right action was selected, whether every required change happens, and whether a hard fork migrates state correctly.

#### Active DReps remain unchanged without proposals

**False as written.** The [formula][dormant-dreps] applies both queries to the same state. With no proposals and one delegated representative (DRep) expiring at epoch 10, [`activeInEpoch`][drep-activity] includes that DRep at 10 and excludes it at 11.

**Repair.** Compare the state before and after the [epoch transition][epoch-transition] that increments expiry dates when no active actions remain. Use the actual post-removal and expiry filter, show successor preserves and reflects order, and isolate the boundary from later registrations and retirements. [Equivalence on non-expired DReps][expired-dreps] and [delegation to registered DReps or special choices][vote-delegations] remain useful. Neither guarantees that a dormant epoch preserves active voting eligibility.

#### Last vote at chain level

**Likely provable with qualifications.** The [`GOVS` result][govs-result] assumes the transaction ID differs from the action’s originating ID. The [`LEDGER` proof][ledger-proof] exploits proposals preceding votes and requires `isValid = true`. It establishes the immediate transaction result.

Define the last effective vote for a voter, role and action on a particular trace. Prove its persistence through subsequent steps that preserve that action and voter, and specify reset events. A later transaction can [discard deregistered DRep votes][orphan-votes], and an epoch can remove the action entirely. Unconditional retention is too strong. Correct recording alone establishes neither voting weight at ratification nor the outcome of the tally.

#### Voting power after a self-funded proposal

**Plausible for the deposit component. False as an unconditional claim about an entire transaction.** [The stake calculation][voting-stake] adds UTxO coin, reward balance and governance deposits attributed to the return credential. If 100 leaves that credential’s UTxO and 100 is credited as its deposit, the transfer alone is neutral. If the same credential also pays a fee of 1, it loses 101 in spendable coin and gains 100 in deposit stake. Its voting stake falls by 1.

Compare equivalent snapshots with the same credential, delegation, active representative and other flows. Isolate the deposit from fees, transfers and changes in the voting denominator. A proof of unchanged absolute stake under those conditions would still leave relative voting power open.

### Gaps in the executable oracle

Some gaps require changing the transition rules. Others arise when the dataset chooses concrete values for abstract Agda interfaces. A replacement instance must satisfy the interface laws. Changing a rule also requires revisiting its computational proof and affected invariants.

| Documented gap | Can it be closed? | What remains outside the evidence |
|---|---|---|
| [Structured cases and production CBOR](#what-the-executable-model-leaves-out) | **Yes, as a separate layer.** Specify decoding, era-specific acceptance, malformed cases and preservation of the original bytes that feed hashes and signatures. Relate successful decodes to model values. | A ledger rejection occurs after decoding. Agreement on structured values cannot establish wire acceptance, agreement on signed bytes or safe handling of malformed data. |
| [Network constants][network-constants] | **Yes.** Bind the configuration to the target chain and test the transition points. The instance fixes network 0, 4,320 slots per epoch, 10-slot windows and a maximum-supply parameter of 1. | The fixture outcomes cannot validate production address filtering, reward calculations, timing or monetary parameters. A theorem quantified over lawful configurations can still apply when instantiated appropriately. |
| [Era transitions][era-transitions] | **Yes, across specifications.** Define the version-dependent rules and state translations, then prove invariants across each migration. | Changing a version field says little about the first state or transaction in another era. Conway proofs do not automatically extend to other eras. |
| [Coin-only values][values] | **Yes, with a richer [value algebra][value-algebra].** Model policy and asset IDs, signed mint and burn quantities, bundle sizes, policies and redeemer indices. Prove a per-asset balance equation allowing authorized supply changes. | The oracle uses size 1 and no policies. `coin mint = 0` constrains ADA. It cannot certify native-token conservation, minting authorization or multi-asset collateral returns. |
| [Arithmetic](cddl/conway/primitives.cddl) | **Yes, per implementation.** Prove bounds on intermediate operations as well as stored values, or use checked arithmetic with specified failure behavior. Match rounding and conversion points. | Mathematical integers and exact fractions hide overflow, narrowing, underflow and rounding differences in fees, balances, votes, rewards and slot boundaries. Some model coin cases exceed 64 bits. |
| [Shared external answers](app/Generation/Wire.hs#L70-L94) | **Yes.** Key verdicts by actual verification inputs and sizes by output. Extend the [Plutus interface][plutus-interface] beyond its single Boolean. The always-true proof-of-possession callback has no identified Conway consumer. | One verdict per kind and one size per case exclude mixed witnesses, mixed script results and heterogeneous output sizes, even across a trace. They can conceal a call on the wrong input. |
| [Hashes and signatures][hashes-and-signatures] | **Partly.** Derive IDs, key and script hashes, datum, auxiliary-data and script-integrity commitments from the right bytes. Connect real verification. State collision resistance and unforgeability as cryptographic assumptions. | Numeric IDs, supplied hashes, identity hashes and a constant integrity hash allow tests of which witnesses the rules require. They cannot establish body binding, ownership or authorization. Conservation is compatible with transferring the correct sum to the wrong party. |
| [Sizes and fees][sizes-and-fees] | **Yes.** Compute actual transaction, script, value and output sizes, including collateral returns, and use the protocol fee schedule. | The checks operate on supplied or simplified sizes. Acceptance cannot certify the real minimum fee, minimum output coin, or byte limits. |
| [Plutus, execution budgets and time][plutus-execution-budgets-and-time] | **Yes, with substantial integration.** Connect a versioned evaluator, script bytes, cost models, language views, transaction contexts, prices and slot-to-time translation, including conversion failures. Verify that interface against the intended semantics. | Native timelocks are evaluated. Witness selection, declared units and the collateral branch can be tested. The oracle uses placeholder contexts and times and a zero execution fee. It cannot establish actual script success, budget sufficiency, correct time ranges or the right collateral decision for a real script. |
| [Addresses][addresses] | **Yes.** Retain raw address data where observable and prove any projection valid for each use. [Conway retires pointer staking][pointer-staking] while keeping funds spendable. | Omitting pointers and keeping only bootstrap attribute size prevents full address, encoding and witness fidelity. The omission alone gives no reason to count pointer stake in Conway. |
| [Pool records and retirement][pool-records-and-retirement] | **Yes, by extending the rule.** Include relevant VRF keys, relays and metadata. Supply the current epoch to `POOL` and check registration and the retirement interval. | The [Haskell Conway pool rule][haskell-conway-pool-rule] [requires registration and `current < retirement ≤ current + Emax`][haskell-retirement]. Agda can schedule an unknown pool or an invalid epoch. This is a concrete acceptance difference with potential downstream effects on retirement and deposit scheduling. |
| [Previous governance IDs][gov] | **Yes.** Restrict or normalize unused fields and prove the projection is harmless. Information and treasury withdrawal actions have no meaningful predecessor in this type. | Distinct input records can represent the same action. Raw round-trip fidelity is lost. No broken parent check follows for action types that require a predecessor. |
| [Redeemer indexing][redeemer-indexing] | **Yes.** Specify the order and lookup for every purpose and prove agreement with the production representation, especially when permuting a set. | An adapter can associate the wrong redeemer with a spend, withdrawal, certificate, vote or proposal. A constant script verdict can mask that difference. |
| [Split deposit storage][split-deposit-storage] | **Yes, per adapter.** Reconstruct the unified map by purpose and amount and prove the relation survives every relevant rule. | The bisimulation relates two Agda representations for `LEDGER` and `LEDGERS`. A correct total can hide a wrong owner or purpose. Equivalence with a native implementation or its epoch processing remains open. |
| [Incremental rewards][tick] | **Yes, by a refinement proof.** Show all permitted schedules of partial computation produce the same completed update, applied exactly once at the right boundary. | The model represents absent or complete updates. It cannot detect errors in resuming, completing or timing an incremental update. |
| [Skipped epochs][newepoch] | **Yes with an explicit contract.** Require the caller to deliver each boundary or define and prove repeated ticking, including empty epochs. | From last epoch 10, a direct tick into 12 takes the non-advancing branch. Later slots alone cannot establish progress of rewards, retirements, enactments or refunds. |
| [Block commitments and limits][bbody] | **Yes at the validation boundary.** Compute the size and hash from the body and enforce header and block limits in the responsible layer. | Two matching supplied fields can both be wrong about the transactions. Declared execution-unit and reference-script checks remain, but `BBODY` success cannot establish complete block validity. |
| [Consensus and node behavior][consensus-and-node-behavior] | **Only by composition.** Relate the ledger to header verification, leader election, chain selection, rollback, networking and mempool rules under their own assumptions. | `CHAIN` and `CHAINS` describe ledger effects of supplied blocks. They do not prove finality, chain growth, transaction inclusion, rollback safety, propagation or mempool acceptance. |

### Transferring proofs to implementations

| Gap | Can it be closed? | Consequence today |
|---|---|---|
| [Protocol-update decision procedure][protocol-update-decision-procedure] | **Likely yes.** Prove the [optional-field test][optional-field-test] agrees with preservation. For a passing update each protected field stays positive or receives a positive value. For a failing one, exhibit a well-formed record on which the update installs zero. | Both directions are postulated in the foreign instance. The computed test has no checked link to the abstract condition. Proving it would still leave the [chain invariant](#well-formed-protocol-parameters) open. |
| [Signature correctness][signature-correctness] | **Impossible for some current mocks.** The signer returns 0. With the constant-false verifier even that signature fails for a matching key pair, contradicting [the required law][signing-law]. Separate arbitrary test verdicts from a lawful signing instance or prove the evaluator needs only a decidable predicate. | The proof field raises an error if forced. Even a lawful sign-and-verify round trip alone would not prove resistance to forgery. |
| [Timelock conversion][timelock-conversion] and [coercions](app/Oracle/Oracle.agda#L148-L200) | **Yes.** Give a structurally recursive converter and replace `TrustMe` with typed conversions or proofs of representation equality. | Termination and representation compatibility of those wrappers are trusted. These escape hatches do not by themselves refute a proof in a separate safe module. |
| Partial conversion of [blocks][block-conversion] and [reward updates][reward-conversion] | **Yes.** Check dependent constraints in a total decoder and distinguish malformed input, conversion failure, rule rejection and execution failure. | A schema-shaped record can fail before the rule runs. That failure gives no evidence that a ledger predicate rejected the input. |
| [Fixture serialization](app/Generation/Wire.hs) and [normalization](scripts/typed.py) | **Yes for a defined format.** Prove decode-after-encode and that normalized equality captures exactly the intended state equivalence. Justify ignored order under subsequent rules. | Fixtures and answers are serialized separately. Repeatability can reproduce a shared error. Equal normalized files need not imply identical behavior on the next step if an operation observes discarded order. |
| Extraction, GHC, adapters and scoring | **Reduce the trusted base.** Verify translations or validate outputs with an independent proof checker. Tie the executable, configuration and submitted outputs to the reviewed revision. | Agda’s safe proofs alone cannot certify the generated program, the binary that produced a submission, or the report. |
| [Finite coverage](#finite-input-coverage) | **Not by enumeration alone.** Add paired boundary cases, reachable histories and traces that spend prior outputs. Use induction or a justified finite abstraction for universal results. | The 23,753 cases span 25 rules and 99 families. Constructor labels and rule counts cannot show all premises or branches were checked. All 27 length-three `LEDGERS` fixtures fail, so extending those prefixes cannot exercise a fourth transaction. |
| [Observations and rejection reasons](scripts/haskell.py) | **Yes for specified observations.** Compare full successors, including deposits and proposals, and model error classes, failing positions and events where required. | The generic verifier compares final modeled states or rejection. The Haskell replay compares full successes only for six certificate rules, counts proposals at `LEDGER` and sees only the `UTXOS` decision. Partial matches are incomplete. A rejection for the wrong reason can pass. |
| [Implementation proof](app/Oracle/Rules.agda) and [finite traces](app/Oracle/Completeness.agda) | **Possible for a specified implementation and domain.** Bind the actual corpus, input decoding, external profile, full observation and native semantics. Prove row agreement and both reduction laws with the same reconstruction, or prove direct forward and backward simulation. Establish and preserve the state relation. | Generated obligations provide types and counts. The [interval example](dataset/conway/proofs/interval.cpp) covers a slot predicate. Neither supplies universal conformance. The trace theorem assumes step agreement at every state and signal and yields finite-sequence agreement, leaving liveness open. |

### Recommended priorities

1. **Make the strongest claims precise.** Correct the DRep statement, strengthen the parameter invariant and generalize the chain deposit theorem. Separate deposit removal, payment and progress.
2. **Close the accounting argument.** Prove the two finite-map lemmas, justify freshness, and establish sufficient balances and conservation through epoch processing.
3. **Address known acceptance differences and trust assumptions.** Start with pool retirement, lawful external interfaces, the update decision proof and total conversions. Add size, multi-asset and script semantics where production validity is required.
4. **Prove that each property carries over to the implementation.** A property concerning coin totals needs a relation that preserves those totals. A refund or voting property also needs identities, amounts, eligibility and history. Full conformance demands both acceptance directions and preservation of the state relation across steps.

**Agda proves specific conditional properties of the Conway transition system. The dataset tests agreement on recorded examples.** A corresponding claim about production Cardano must also identify the initial states, external assumptions, implementation correspondence and progress assumptions on which it relies.

[agda-revision]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/README.md
[haskell-revision]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/README.md
[ledger-freshness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/PoV.lagda.md?plain=1#L35-L66
[utxo-freshness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/PoV.lagda.md?plain=1#L51-L57
[injective-key-remapping]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs/Properties/PoV.lagda.md?plain=1#L48-L78
[reward-domain-theorem]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/ConstRwds.lagda.md?plain=1#L71-L112
[left-biased-union]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L516-L540
[reward-update]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Rewards.lagda.md?plain=1#L487-L498
[applyrupd]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L385-L405
[deposit-growth]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/GenMinSpend.lagda.md?plain=1#L54-L91
[minimum-spend]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo/Properties/MinSpend.lagda.md?plain=1#L53-L66
[net-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L462-L481
[govdepsmatch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/Base.lagda.md?plain=1#L56-L67
[ledger-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/GovDepsMatch.lagda.md?plain=1#L45-L68
[epoch-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/GovDepsMatch.lagda.md?plain=1#L78-L99
[chain-theorem]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/GovDepsMatch.lagda.md?plain=1#L53-L108
[chain-step]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain.lagda.md?plain=1#L91-L113
[refund-deadline]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/EventuallyRefunded.lagda.md?plain=1#L108-L184
[ratification-removals]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ratify.lagda.md?plain=1#L732-L759
[next-epoch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L640-L657
[newepoch]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L814-L840
[epoch-accounting]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L724-L748
[haskell-refunds]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Rules/Epoch.hs#L183-L197
[credential-deposits]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/CredDepsEqualDomRwds.lagda.md?plain=1#L49-L59
[withdrawal]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L597-L612
[credential-certificates]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L444-L465
[parameter-invariant]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/PParamsWellFormed.lagda.md?plain=1#L44-L48
[staged-enactment]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L775-L805
[positive-parameters]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/PParams.lagda.md?plain=1#L261-L276
[definition-of-invariant]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Interface/STS.lagda.md?plain=1#L184-L188
[proposal-admission]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov.lagda.md?plain=1#L511-L529
[parameter-groups]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/ChangePPGroup.lagda.md?plain=1#L51-L61
[tick]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/RewardUpdate.lagda.md
[epoch-step]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Chain/Properties/EpochStep.lagda.md
[abstract-clock]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Epoch.lagda.md?plain=1#L33-L87
[dormant-dreps]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/NoPropSameDReps.lagda.md?plain=1#L39-L43
[drep-activity]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov/Actions.lagda.md?plain=1#L524-L529
[epoch-transition]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L691-L698
[expired-dreps]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch/Properties/ExpiredDReps.lagda.md
[vote-delegations]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs/Properties/VoteDelegsVDeleg.lagda.md
[govs-result]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov/Properties/LastVoteApplied.lagda.md?plain=1#L78-L90
[ledger-proof]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger/Properties/LastVoteApplied.lagda.md?plain=1#L109-L143
[orphan-votes]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger.lagda.md?plain=1#L136-L144
[voting-stake]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Epoch.lagda.md?plain=1#L448-L491
[network-constants]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Epoch.agda#L12-L29
[era-transitions]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Enact.lagda.md?plain=1#L172-L181
[value-algebra]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/TokenAlgebra/Base.lagda.md
[plutus-interface]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Script/Structure.agda#L48-L66
[hashes-and-signatures]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L64-L84
[sizes-and-fees]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L579-L604
[plutus-execution-budgets-and-time]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L89-L119
[addresses]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Address.lagda.md?plain=1#L90-L107
[pointer-staking]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L382-L396
[pool-records-and-retirement]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L482-L515
[haskell-conway-pool-rule]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Era.hs#L254
[haskell-retirement]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/shelley/impl/src/Cardano/Ledger/Shelley/Rules/Pool.hs#L307-L323
[redeemer-indexing]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L92-L114
[split-deposit-storage]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Conformance/Equivalence.lagda.md?plain=1#L415-L450
[consensus-and-node-behavior]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Introduction.lagda.md?plain=1#L87-L106
[protocol-update-decision-procedure]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/ExternalStructures.agda#L39-L60
[optional-field-test]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/PParams.lagda.md?plain=1#L334-L342
[signature-correctness]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Foreign/Crypto/Structure.agda#L17-L30
[signing-law]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Core/Specification/Crypto.lagda.md?plain=1#L59-L63
[timelock-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Transaction.agda#L22-L31
[block-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Chain.agda#L60-L74
[reward-conversion]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Foreign/Rewards.agda#L60-L82
