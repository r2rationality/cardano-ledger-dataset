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
