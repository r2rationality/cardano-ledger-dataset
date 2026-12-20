# Status
> ⚠️ **Warning**
>
> This dataset is a work in progress. It is incomplete and may contain errors.
>
> It has been shared publicly to accelerate the development of more comprehensive tests for alternative Cardano node implementations.
>
> If you encounter any problems, please open a GitHub issue.

# Cardano ledger dataset

Test a Conway implementation against the [executable Agda model][spec] with [protocol 10.0 fixtures](app/Generation/Fixtures.hs). The [corpus](dataset/conway) has **23,753 cases across 25 rules**. It specifies 8,228 successor states and 15,525 rejections. A full pass establishes agreement on these cases under the comparison rules below.

[Verify](#verify-an-implementation) · [Generate Haskell results](#generate-haskell-results) · [Regenerate](#check-and-regenerate-the-dataset) · [Compare suites](#how-the-suites-compare) · [Proofs](#what-the-agda-proofs-establish) · [Gaps](#gaps-in-the-conway-agda-specification)

## Read a case

From the repository root with Python 3.11+, inspect a transaction with named fields.

```powershell
python scripts/dataset.py inspect dataset/conway/utxo/valid/interval-00000/input/signal.spec-transaction.cbor
```

Cases live in `dataset/conway/<rule>/{valid,invalid}/<name>/`. Start each case from its supplied state. Give the implementation only the rule and `input/`. **Invalid cases must also decode.** Their expected outcome is a rule rejection.

Each `role.type.cbor` contains one value. [Rule signatures](scripts/conway.py) define the roles. The [CDDL](cddl/conway) supplies field order and the constructor names used by the [encoder generator](scripts/oracle.py). Records are positional arrays. Tagged constructors start with a numeric tag. Preserve input order.

## Verify an implementation

Write **one file per case** under `<actual>/<rule>/<name>/`, omitting `valid` or `invalid`. [The verifier](scripts/verify.py) reads these files without invoking your implementation.

| Outcome | File |
|---|---|
| [Accept](dataset/conway/utxo/valid/interval-00000) | Write the complete modeled successor using the input state's filename and type. For [RUPD without an update](dataset/conway/rupd/valid/reward-window-00000), write CBOR null (`f6`). |
| [Reject](dataset/conway/utxo/invalid/interval-00001) | Empty `rejected` file. The corpus omits `expected/` for these cases. |
| Unsupported input or execution error | Write a UTF-8 diagnostic containing non-whitespace text in `unsupported` or `error`. Both count as failures. |

```powershell
python scripts/verify.py dataset/conway --actual .cache/actual --implementation my-ledger --preview
```

Exit codes are `0` for all passes, `1` for case failures and `2` for argument or validation errors, including missing, extra or malformed results.

### Canonical expected states

The [verifier](scripts/dataset.py) checks that expected states are canonical and compares submitted bytes. On mismatch it [normalizes typed collections](scripts/typed.py) and retries. **Only map, set and deposit order may vary.** Follow the CDDL and [CBOR encoding rules](scripts/cbor.py).

- Use definite lengths and shortest encodings for integers, lengths and tags. Beyond native CBOR integers, use tag 2 or 3 with minimal big-endian magnitude. Tag 3 means `-1 - magnitude`. Encode fractions with tag 30 over reduced `[numerator, denominator]`, numerator ≥ 0 and denominator > 0. Encode zero as `[0, 1]`.
- Normalize children first. Sort maps by encoded key, `deposits` by encoded purpose and `spec-set<T>` by encoded member, in unsigned lexicographic byte order. Reject duplicate keys, purposes and members, including duplicates exposed by normalization.
- Preserve other array order, including certificates and governance procedures.

### Reports

The example writes [version 2 `results.json`](schema/report.schema.json) and `results.md` to `.cache/previews/my-ledger/`. JSON maps corpus paths such as `utxo/valid/interval-00000` to `true` or a diagnostic. Markdown summarizes results by rule, family and failure reason.

- `--work DIR` places previews in `DIR/<implementation>/`. Without `--implementation`, previews use `actual`.
- For a subset, repeat `--rule` for exactly the rules submitted, e.g. `--rule GOV --rule GOVS`. Filtered runs always produce previews.
- `--implementation-commit` and `--dataset-commit` take 40 or 64 lowercase hex digits. With a dataset revision, an unfiltered run without `--preview` requires `--implementation` and writes `dataset/reports/conway/<implementation>-latest.{json,md}`.

Render an existing report against the whole corpus. Missing cases count as failures.

```powershell
python scripts/make-report.py dataset/conway .cache/previews/my-ledger/results.json
```

### Generate Haskell results

Build the [adapter image](Dockerfile.verify) and [generate results](scripts/replay_haskell.py) in a new directory outside the corpus. The Docker builds here and below target Linux amd64 and use network access.

```powershell
docker build --platform linux/amd64 -f Dockerfile.verify -t ledger-verify:local .
python scripts/replay_haskell.py dataset/conway --output .cache/haskell
```

Verify the results without Docker.

```powershell
python scripts/verify.py dataset/conway --actual .cache/haskell --implementation haskell --preview
```

Use the same `--rule` filters for generation and verification. The generator accepts `--image TAG` and prints the image ID and ledger revision when labeled. Record that revision with `--implementation-commit`. `--reasons FILE` also writes a new JSON file with the image ID, the revision and Haskell's rejection text for each rejected case, keyed by corpus path. The verifier does not read it.

The [Haskell adapter](app/Verification) constructs native signatures and recomputes block body sizes and hashes. It submits complete modeled successors only for `CERT`, `CERTS`, `DELEG`, `POOL`, `GOVCERT` and `PRE-CERT`. It [runs `CERTS` with an empty list for `PRE-CERT`](app/Verification/Certificates.hs#L126-L134). Partial or decision-only acceptances and skipped translations, including abstract Plutus inputs, produce `unsupported`. Explicit rejections can still pass.

## Check and regenerate the dataset

Run unit tests and validate all cases against the CDDL.

```powershell
python -m unittest discover -s test
python test/check.py dataset/conway
```

Check selected native translations. The [Docker check](build.nix) compares two generations and checks the generated proof files against the repository.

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

For a full comparison with the checked-in corpus, use `diff -qr dataset/conway .cache/generated/conway` in a Unix shell.

## Coverage and limits

A pass checks the final modeled successor or rejection. The verifier cannot identify the binary, see intermediate states or native-only fields, or distinguish rejection reasons. Rejecting for the wrong reason can pass. Report decoding failures and crashes as errors.

Success is local to the rule. `UTXO` alone leaves witness checks to `UTXOW`. [`RATIFY-Reject`][ratification-removals] succeeds by marking an expired action for removal.

### How the suites compare

Counts refer to the linked snapshots.

| Dataset | Inputs | Expected result |
|---|---|---|
| [This corpus](dataset/conway) | 23,753 synthetic cases at [25 rule boundaries](dataset/conway/proofs/obligations.agda), including sequences, blocks and epochs | Agda-derived successors for all 25 rules and rejections for 17. Rejection reasons are omitted. |
| [Cardano Blueprint][blueprint] | 2,574 Conway transactions from [Haskell tests][blueprint-export], including minting and Plutus. The export excludes protocol 9 and two large tests. | 2,408 resulting `LEDGER` states and 166 rejections without predicates. Nested rules have no separate expected states. |
| [Amaru transaction fixtures][amaru] | 368 scenarios with initial state and transaction CBOR, 351 at protocol 10 and 17 at protocol 9 | 126 passes, 237 rejections across 79 named predicates and 5 decode failures. The [runner][amaru-runner] checks outcomes across [both phases][amaru-phases], including six `ValidationTagMismatch` cases. |

[PRAGMA's ledger scenario][pragma-fixtures] describes a phase-one comparison. Its snapshot has the same 368 IDs and expected outcome categories as Amaru's. Transaction bytes differ for `00034` and `00055`–`00057`.

### Rules inside a transaction

Expected successes in **each suite span 12 of the 25 Agda rules**. The table infers [`LEDGER` branches][ledger-rule] from [transaction fields][tx-fields] without tracing execution. Rows count distinct transactions and can overlap. [Haskell][native-ledger] groups governance procedures in one `GOV` call.

| Agda path or condition | Blueprint | Amaru |
|---|---:|---:|
| `LEDGER` → [`UTXOW`][utxow-rule] → [`UTXO` → `UTXOS`][utxos-rule] | 2,408 | 126 |
| With redeemers | 167 | 25 |
| `isValid = false`, collateral branch without `CERTS` or `GOVS` | 22 | 20 |
| `isValid = true`, [`CERTS` → `PRE-CERT`][cert-rules] and [`GOVS`][gov-rules] even for empty lists | 2,386 | 106 |
| `PRE-CERT` with withdrawals or DRep votes | 148 | 10 |
| `CERTS` → `CERT` with certificates | 1,161 | 33 |
| `CERT` → `DELEG` / `POOL` / `GOVCERT` | 818 / 115 / 228 | 16 / 1 / 16 |
| `GOVS` → `GOV` (proposals / votes) | 689 (277 / 412) | 47 (26 / 21) |

Both suites include all seven proposal types. A single success maps to at most nine rules in Blueprint and ten in Amaru. [Amaru 00167][amaru-hot-key] authorizes a committee hot key and uses it to vote. `LEDGERS`, ratification, enactment, epoch, block and chain transitions lie outside `LEDGER`.

Amaru's [expected predicates][amaru-predicates] include 51 certificate, 39 proposal and 37 voting failures. [Case 00201][amaru-unknown-committee] expects `CommitteeIsUnknown` [before proposal processing][amaru-order]. Blueprint's rejection flag alone cannot locate a failure.

### Finite input coverage

The [generator](app/Generation) varies selected inputs across [99 families](scripts/dataset.py) with [fixed defaults](app/Generation/Fixtures.hs). Synthetic states may be unreachable. Generation checks 47 success labels and rejections for 17 rules. Most labels come from fixtures. [`RATIFY` reads the derivation](app/Oracle/Oracle.agda#L111-L115). A label need not cover every premise or failure mode.

- `UTXO` interval tests use slots 0–2 with each bound absent or 0–2.
- `CERTS`, `GOVS`, `RATIFIES` and `CHAINS` enumerate lengths 0–2. Four extra [`CERTS` cases](app/Generation/Certificates.hs#L51-L60) include one length-three sequence.
- `LEDGERS` enumerates 40 sequences of [three fixed transactions](app/Generation/Transactions.hs#L202-L206) up to length three. [All 27 length-three cases reject](dataset/conway/ledgers/invalid). Longer sequences over those transactions would fail before the fourth step.

## What the Agda proofs establish

The [Conway catalogue][properties] at [`fdb12c13`][agda-revision] lists **16 proved properties, four statements awaiting proof and two ideas**. The following results concern the model.

| Result | Scope |
|---|---|
| [Deterministic evaluation][evaluator-laws] | For a rule with a `Computational` instance, success supplies a derivation, failure excludes every successor and all derivations agree on the successor. This includes [`CHAIN`][chain-computation]. The local [`POOLREAP` wrapper](app/Oracle/Rules.agda#L43-L44) selects a successor from a totality proof. |
| [Transaction ADA conservation][ledger-freshness] | `LEDGER` preserves UTxO coin, fees, deposits, donations and reward balances **in aggregate**, including the collateral branch, subject to [freshness and remapping](#coin-preservation-and-total-supply). |
| [Reward accounting][reward-update] | `Δtreasury + Δreserves + Δfees + sum(rewards) = 0`. The [calculation][reward-flow] proves `Δtreasury ≥ 0` and `Δfees ≤ 0`. Affordability is a separate condition. |
| [Deposit representations][split-deposit-storage] | Two Agda models with unified and split deposit storage agree on `LEDGER` and `LEDGERS` transitions from related states. |
| [Governance deposits][ledger-deposits] | `LEDGER` preserves an initial match between action IDs and deposit keys. The predicate omits amounts. |
| [Reward accounts][reward-domain-theorem] | `POOLREAP`, `EPOCH` and `NEWEPOCH` preserve account membership. Balances may change. |
| [Delegations][vote-delegations] | `CERTS` preserves an initial restriction to registered DReps, abstention or no confidence. |
| [DRep expiry][expired-dreps] | `EPOCH` preserves the stated equivalence between states that can differ in expired DRep entries. |
| [Votes][ledger-proof] and [parameters][parameter-groups] | An accepted `isValid = true` transaction records the last vote per voter and action. Each parameter-update proposal touches at least one group. |

### Evidence outside Agda

The evidence below covers specific properties. It leaves whole-chain ADA conservation, authorization and prevention of double spending open for the production Conway node.

| Scope | Evidence and limits |
|---|---|
| Haskell conformance | At [`a4219528`][haskell-revision], [generators][generators] compare 12 native rules, including [`RATIFY`][native-ratify], against a [pinned Agda artifact][native-agda]. [Scenario tests][hooks] start at protocol 11 and [compare translated results][hook-rules] for `LEDGER` and `NEWEPOCH`. |
| ADA supply | The Shelley specification marks its [hand proof][shelley-conservation] as [outdated][shelley-proof-warning]. Haskell [includes a reward-balance assertion][native-reward-balance] and [tests total ADA][native-epochs] including donations across sampled epoch boundaries. |
| Double spending | [Mempool tests][native-duplicates] exercise duplicate and overlapping transactions. A [node test][node-duplicate] resubmits the same signed transaction. |
| Authorization | [Witness tests][native-witnesses] cover missing witnesses. [Signature tests][crypto-signatures] cover wrong keys and messages. |
| Assets and scripts | The [Mary hand proof][mary-conservation] accounts for net minting. Conway [includes minting policies in required scripts][native-policies]. [Node tests][node-minting] exercise minting and burning. [Amaru evaluator tests][amaru-evaluator] compare program results and budgets. |
| Accounts and governance | Haskell stores deposits with [accounts][native-account] and [proposals][native-proposal]. Tests cover [bootstrap delegation and cleanup][native-delegation], [expired proposal refunds][native-refund-test], [withdrawals and unclaimed deposits][native-treasury-test]. |
| Upgrades | [Migration tests][native-fork] check pool VRF key hashes at the 10→11 transition. [Node 10.5.1][node-pv10] reports successful protocol 10 regressions. [Node 10.7.1][node-fork] reports a successful Byron-to-Conway 10 upgrade. |
| Consensus | [Praos Theorem 11][praos-security] gives probabilistic persistence and liveness bounds for a protocol model under assumptions about honest stake, delay, stake shifts and randomness. |

## Gaps in the Conway Agda specification

The illustrations below are based on source inspection. They have not been run or type-checked. A production finding would also require a reachable state and evidence from the deployed implementation.

### Coin preservation and total supply

- **[Fresh transaction IDs][utxo-freshness].** The proof requires the ID to be absent from the current UTxO. The [update][left-biased-union] gives surviving outputs priority over new outputs at the same key. If a surviving output of 700 shadows a new one of 900 funded by an input of 1,000 and a fee of 100, the total falls from 1,700 to 800. Prove disjointness for outputs and collateral returns or enforce freshness. State the hashing and replay assumptions.
- **[Withdrawal accounting][injective-key-remapping].** Combining `UTXO` and `CERTS` assumes that an injective change of keys preserves the sum. Prove this by pairing entries with their images. Restricting withdrawals to one network makes dropping network IDs injective.
- **Affordable debits.** [`applyRUpd`][applyrupd] clips negative balances at zero. At zero reserves, a hypothetical balanced update of +1 treasury and −1 reserves would increase total ADA. Prove affordability of generated and pending updates, then conservation from the initial supply through blocks, epoch accounting, payouts and migrations.

### Governance deposits and refunds

[Deposit growth][deposit-growth] and [minimum spend][minimum-spend] assume coin sums distribute over pointwise map addition. Prove the identity by splitting shared and exclusive keys. The spend bound excludes stake and DRep deregistrations. Under [net accounting][net-deposits], a 100 deposit, 60 refund and 1 fee need only 41 in other funding.

[`govDepsMatch`][govdepsmatch] compares keys. The [epoch theorem][epoch-deposits] assumes deposits exist for removed actions, including orphans. The [chain theorem][chain-theorem] specifies a successor retaining the prior epoch state outside the ledger field. The [transition][chain-step] uses the ticked epoch state. To cover arbitrary successors, follow the tick and block derivations, establish the removal premise and prove amounts separately.

The [refund theorem][refund-deadline] assumes that in every state along the trace, either the deposit is absent or the epoch is at most one past expiry. Two epochs after expiry this assumption already implies absence. A [refund guarantee][cip-refunds] needs three further steps.

1. Derive when [ratification][ratification-removals] and [removal][next-epoch] clear the deposit, including orphaned actions and ID reuse.
2. Establish progress through the required epochs or prove catch-up after skipped boundaries.
3. Prove [payment][epoch-accounting] to the eligible reward account or transfer of unclaimed funds to treasury. Check equal deposits sharing one address. [Haskell][haskell-refunds] processes each action separately.

### Open properties

The first four entries are [pending statements][properties]. The last two are ideas awaiting formalization.

| Property | Remaining work |
|---|---|
| [Credential deposits and reward accounts][credential-deposits] | The statement uses representation equality (`≡`). For membership, use extensional equality or prove ordering survives [withdrawals][withdrawal] and [certificates][credential-certificates]. Show both domains change together. |
| [Well-formed parameters][parameter-invariant] | The [invariant][definition-of-invariant] ranges over arbitrary states. Valid current parameters alone leave [staged parameters][staged-enactment] unrestricted. A staged `maxTxSize = 0` would violate [positivity][positive-parameters] on installation. Cover initialization, [admission][proposal-admission], ratification, enactment and migration. |
| [Epoch-only enactment changes][epoch-step] | Follow [`CHAIN`][chain-step] through [`TICK`][tick] and [`NEWEPOCH`][newepoch]. Relate `lastEpoch + 1` to `sucᵉ lastEpoch` for the [clock][abstract-clock]. |
| [Active DReps without proposals][dormant-dreps] | The formula queries the same state twice. A DRep expiring at 10 is [active at 10 and inactive at 11][drep-activity]. Compare pre- and post-epoch states across the [expiry extension][epoch-transition], using the filtered proposal set. |
| Last vote across a chain | Define the last effective vote per voter and action. Prove persistence until replacement, [deregistration][orphan-votes] or action removal. The [`GOVS` lemma][govs-result] requires distinct voting and proposing transaction IDs. |
| Voting power after a self-funded proposal | [Deposit stake][voting-stake] counts toward the return credential. Moving 100 from its UTxO to its own deposit preserves that subtotal. Fees, delegation, other flows and the denominator matter for relative voting power. |

### Limits of the executable oracle

These limits concern the [local oracle](app/Oracle/Oracle.agda) and its [chosen Agda interfaces][functions].

| Area | What remains to establish |
|---|---|
| [Encoding](cddl/conway) and [addresses][addresses] | Structured cases omit raw ledger bytes, pointer addresses and bootstrap attribute contents. Test era-specific decoding, malformed inputs and preservation of signing bytes. [Pointer addresses][pointer-staking] can still hold spendable funds. |
| [Configuration][network-constants] and [hard forks][era-transitions] | The profile uses network ID 0, 4,320 slots per epoch, 10-slot stability windows and a maximum supply parameter of 1. Bind production constants and verify migrations independently of version-field updates. |
| [Value][values] and [arithmetic](cddl/conway/primitives.cddl) | The coin model assigns value size 1 and has no policies. Extend the [algebra][value-algebra] for native assets, minting, burning and collateral. Check bounds and rounding in native code. [Coin cases](app/Generation/Transactions.hs#L144-L146) cross the 64-bit boundary. |
| [External answers](app/Generation/Wire.hs#L70-L94) | Where supplied, the same signature verdict, Plutus verdict and output size apply throughout a case. The proof-of-possession callback returns true. Vary answers per argument to expose mixed results and wrong lookups. |
| [Cryptography][hashes-and-signatures] | Numeric IDs, supplied hashes and a constant script-integrity hash cannot establish ownership or byte commitments. Derive and verify these from the original bytes under explicit cryptographic assumptions. |
| [Sizes and fees][sizes-and-fees] | Recompute serialized sizes, minimum coin and fees from real transactions, scripts and outputs, including collateral returns. |
| [Plutus][plutus-interface] and [time][plutus-execution-budgets-and-time] | [`UTXOW`][utxow-rule] evaluates required native timelocks. Plutus V1–V3 scripts carry language, hash and size. The model fixes the context, slot-to-UTC result and script fee at zero. Test actual evaluation, budgets, cost models and time conversion. |
| [Redeemers][redeemer-indexing] and [governance IDs][gov] | Check purpose-specific indexing under permutations. Conversion discards unused predecessors for information actions and treasury withdrawals. Prove these projections preserve observable behavior. |
| [Pools][pool-records-and-retirement] | [Pool inputs](cddl/conway/certificates.cddl) omit VRF keys, relays and metadata. Agda's retirement rule has no registration or date premise. The [Haskell Conway rule][haskell-conway-pool-rule] [checks registration and dates][haskell-retirement] using `current < retirement ≤ current + Emax`. Model those conditions and test both bounds. |
| [Rewards][tick] and [epochs][newepoch] | [Reward updates](cddl/conway/epoch.cddl) are absent or complete. `NEWEPOCH` advances only at `lastEpoch + 1`. Prove incremental schedules agree and process each boundary once, including catch-up. |
| [Blocks][bbody] and [chains][chain-step] | `BBODY` compares supplied size and hash with the header and bounds total execution units. `CHAIN` limits block-wide reference-script size. Recompute commitments from bytes and verify header and block size limits. |
| [Consensus][consensus-and-node-behavior] | `CHAINS` processes supplied blocks. Finality, inclusion and rollback safety also depend on header validation, chain selection, networking and consensus. |

### Transferring proofs to implementations

- **[Parameter updates][protocol-update-decision-procedure].** The foreign instance postulates both directions of the [field test][optional-field-test]. Prove its equivalence to preserving well-formed parameters.
- **[Signatures][signature-correctness].** The foreign signing function returns 0 and its correctness proof raises an error if forced. An always-false verdict violates the [signing law][signing-law]. Separate mock verification from a lawful signing implementation.
- **Conversions.** Justify [timelock recursion][timelock-conversion] and [trusted coercions](app/Oracle/Oracle.agda#L148-L200). [Block][block-conversion] and [reward][reward-conversion] conversions can fail on structurally valid inputs. Distinguish those failures from rule rejection.
- **Execution.** Verify [serialization](app/Generation/Wire.hs), [normalization](scripts/typed.py), extraction, adapters and scoring. Prove that ignored ordering cannot change later observations. Bind reports to the binary and configuration tested.

### What an implementation must still prove

The generated [obligations](dataset/conway/proofs/obligations.agda) give row counts and [evidence types](dataset/conway/proofs/rules.agda). Applying [`complete`](dataset/conway/proofs/completeness.agda) requires implementation-specific proofs.

1. Define the admissible inputs, external profile, decoder, observable successor and deterministic implementation function. Justify correspondence to real code.
2. Bind `rows` to the corpus and prove `replay` equality for every row.
3. Map each input to a representative with `index`. Prove `spec-law` and `cpp-law` reconstruct both results with the same `restore` function.

Then `conforms` gives equality on that input domain. [`traces`](app/Oracle/Completeness.agda) lifts agreement for every state and signal to finite sequences from a common state, with rejection absorbing.

The [C++ helper](dataset/conway/proofs/reduction.hpp) asserts the implementation law for a supplied input. The [interval example](dataset/conway/proofs/interval.cpp) reduces optional bounds on unsigned 64-bit slots to [48 outcomes](dataset/conway/proofs/interval.inc) by relative order. It covers the inclusive lower and exclusive upper bounds only. The [build check](build.nix) type-checks Agda and syntax-checks C++. It supplies no model-checking result or full `UTXO` proof.

[ledger-rule]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Ledger.lagda.md?plain=1#L170-L192
[utxow-rule]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxow.lagda.md?plain=1#L230-L276
[utxos-rule]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Utxo.lagda.md?plain=1#L508-L608
[cert-rules]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Certs.lagda.md?plain=1#L550-L611
[gov-rules]: https://github.com/IntersectMBO/formal-ledger-specifications/blob/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification/Gov.lagda.md?plain=1#L501-L542
[native-ledger]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/src/Cardano/Ledger/Conway/Rules/Ledger.hs#L378-L458
[tx-fields]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/eras/conway/impl/cddl/data/conway.cddl#L107-L128
[blueprint]: https://github.com/cardano-scaling/cardano-blueprint/tree/c2fa291497806b23fa74dcdc79fa41e1cc5159bf/src/ledger/conformance-test-vectors
[pragma-fixtures]: https://github.com/pragma-org/node-diversity-conformance/tree/8ab3e9946e185ff3521eb884590446aab93822a5/scenarios/ledger-rules
[amaru]: https://github.com/pragma-org/amaru/tree/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/tests/data/transaction
[amaru-runner]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/src/rules/transaction/mod.rs#L229-L261
[amaru-phases]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/src/rules/transaction/mod.rs#L61-L127
[amaru-order]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/src/rules/transaction/phase_one/mod.rs#L143-L270
[amaru-predicates]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/src/rules/transaction/fixture.rs#L358-L575
[amaru-hot-key]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/tests/data/transaction/scenarios/00167-pass-vote-cast-by-a-committee-hot-key-authorized-earlier-in-the-same-transaction.json
[amaru-unknown-committee]: https://github.com/pragma-org/amaru/blob/9c87283c3d23a2dbc8a71fe921007c2f1f6e46a1/crates/amaru-ledger/tests/data/transaction/scenarios/00201-fail-hot-key-authorization-for-a-cold-credential-the-same-transaction-proposes-to-elect.json
[generators]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Spec/Conway.hs#L32-L61
[hooks]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Conway.hs#L42-L51
[hook-rules]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Imp/Core.hs#L88-L117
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
[blueprint-export]: https://github.com/SundaeSwap-finance/cardano-ledger-conformance-tests/commit/34365e427e6507442fd8079ddece9f4a565bf1b9
[native-ratify]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/libs/cardano-ledger-conformance/test/Test/Cardano/Ledger/Conformance/Spec/Conway/Ratify.hs#L79-L89
[native-agda]: https://github.com/IntersectMBO/cardano-ledger/blob/a421952868e225edda780cc4b297c69a3843f1d0/cabal.project#L13-L19
[cip-refunds]: https://cips.cardano.org/cip/CIP-1694
[spec]: https://github.com/IntersectMBO/formal-ledger-specifications/tree/fdb12c13ab647f4d30959961a88c7f01869f25ef/src/Ledger/Conway/Specification
