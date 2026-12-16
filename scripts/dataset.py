"""Produce a complete Cartesian run of the declared finite Conway domains."""
import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from collections import Counter
from functools import cache
from typing import NamedTuple

import cbor
import typed
from conway import RULES
from typed import require

PROOFS = ("completeness.agda", "rules.agda", "obligations.agda", "domains.inc",
          "interval.inc", "interval.cpp", "reduction.hpp")
ROOT = Path(__file__).resolve().parent
TOTAL = set("RATIFY RATIFIES SNAP POOLREAP RUPD TICK NEWEPOCH EPOCH".split())
TRACES = set("CERTS GOVS LEDGERS RATIFIES CHAINS".split())

# Reviewed independently of the enumerator. Axis order fixes each case ID.
TRANSACTIONS = {
    "interval": {"slot": 3, "lower": 4, "upper": 4},
    "conservation": {"bytes": 4, "fee": 3, "balance": 3, "donation": 2},
    "min-output": {"outputBytes": 3, "amount": 3, "return": 2},
    "refs": {"size": 9, "fee": 26},
    "domains": {"spend": 4, "reference": 4, "collateral": 4},
    "network": {"network": 3, "treasury": 4, "address": 5},
    "withdrawal": {"network": 2, "amount": 2},
    "mint": {"coin": 2},
    "value-size": {"limit": 3},
    "signatures": {"signed": 2, "required": 3, "witnesses": 4, "data": 3, "hash": 3},
    "timelocks": {"script": 18, "key": 2, "interval": 3},
    "plutus": {"language": 3, "datum": 3, "charge": 3, "plutus": 2, "isValid": 2},
    "collateral": {"charge": 4, "total": 4, "inputs": 3, "units": 5},
    "script-witness": {"language": 3, "variant": 8, "feature": 4},
    "deposits": {"deposit": 3, "cert": 81},
    "width": {"coin": 15},
}


def family(rule, name, axes):
    return dict(rule=rule, family=name, count=math.prod(axes.values()),
                axes=[[key, size] for key, size in axes.items()])


CERT_STATE = {"stake": 3, "pool": 2, "dreps": 2, "committee": 3}
REAP = {"retire": 3, "registered": 2, "pools": 2}
EPOCH = {**REAP, "governance": 3}

FAMILIES = [
    family("DELEG", "dispatch", {"stake": 3, "pool": 2, "dreps": 2, "certificate": 81}),
    family("POOL", "dispatch", {"pool": 2, "certificate": 81}),
    family("GOVCERT", "dispatch", {**CERT_STATE, "certificate": 81}),
    family("CERT", "dispatch", {**CERT_STATE, "certificate": 81}),
    family("PRE-CERT", "withdraw-refresh", {"votes": 3, "withdrawals": 5, **CERT_STATE}),
    family("CERTS", "sequences", {"votes": 3, "withdrawals": 5, "pre": 2, "sequence": 73}),
    family("CERTS", "redelegation", {"sequence": 4}),
    family("PRE-CERT", "script-rewards", {"amount": 3}),
    *(family(rule, name, axes) for rule in ("UTXOS", "UTXO", "UTXOW", "LEDGER")
      for name, axes in TRANSACTIONS.items()),
    family("UTXOW", "plutus-context", {"language": 3, "feature": 6}),
    family("UTXOW", "pool-keys", {"keys": 4}),
    family("LEDGER", "governance",
           {"registration": 2, "certificates": 6, "votes": 3, "proposals": 3, "balance": 3, "signed": 2}),
    family("LEDGERS", "sequences", {"transactions": 40}),
    family("GOV", "proposals", {"action": 42, "parent": 3, "deposit": 3, "policy": 2, "return": 3}),
    family("GOV", "votes", {"kind": 7, "state": 2, "epoch": 3, "role": 3, "vote": 3, "target": 2}),
    family("GOV", "pending-parent", {"parent": 7, "child": 3}),
    family("GOVS", "sequences", {"signals": 133}),
    family("ENACT", "actions", {"action": 42, "withdrawals": 3}),
    family("ENACT", "vacant", {"term": 3}),
    family("RATIFY", "limits", {"action": 4, "expires": 2}),
    family("RATIFY", "votes", {"kind": 7, "cc": 4, "drep": 4, "spo": 4, "yes": 3}),
    family("RATIFY", "delay", {"kind": 7, "delay": 2, "expires": 3, "parent": 2}),
    family("RATIFY", "defaults", {"kind": 7, "stake": 2, "end": 3, "hot": 3, "delegation": 3}),
    family("RATIFIES", "sequences", {"actions": 57}),
    family("SNAP", "shift", {"stake": 2, "snapshots": 2}),
    family("POOLREAP", "refund", REAP),
    family("EPOCH", "boundary", EPOCH),
    family("NEWEPOCH", "rotate", {**EPOCH, "reward": 4, "epoch": 3}),
    family("RUPD", "window", {**EPOCH, "reward": 4, "offset": 3}),
    family("TICK", "slots", {**EPOCH, "reward": 4, "slot": 7}),
    family("CHAINS", "sequences", {"blocks": 21}),
    family("BBODY", "blocks", {"slot": 7, "block": 6}),
    family("CHAIN", "blocks", {"slot": 7, "block": 6}),
    family("BBODY", "sum-units", {"units": 3}),
    family("CHAIN", "sum-units", {"units": 3}),
    family("CHAIN", "sum-refs", {"bytes": 3}),
]


def inventory(root):
    names, rules = set(), {}
    for path in root.rglob("*.lagda.md"):
        if "Properties" in path.parts or path.name == "Properties.lagda.md":
            continue
        source = path.read_text(encoding="utf-8")
        code = "\n".join(re.findall(r"^\x60{3}agda\n(.*?)^\x60{3}", source, re.M | re.S))
        names.update(re.findall(r"_⊢_⇀⦇_,([A-Z-]+)⦈_\s*:", code))
        sts = r"^data\s+_⊢_⇀⦇_,([A-Z-]+)⦈_(?:\s*:[^\n]+)?\s+where *\n(.*?)(?=^\S|\Z)"
        for rule, body in re.findall(sts, code, re.M | re.S):
            labels = re.findall(r"^  ([A-Za-z][A-Za-z-]*) +:", body, re.M)
            require(labels and rule not in rules, f"ambiguous declaration {rule}")
            rules[rule] = set(labels)
    rules.update({r: {r} for r in TRACES})
    require(names == rules.keys(), f"transition declaration drift {names ^ rules.keys()}")
    require(names == RULES.keys() and sum(map(len, rules.values())) == 47, "review new Conway rules")
    return rules


def strict(data):
    def pairs(items):
        obj = dict(items)
        require(len(items) == len(obj), "duplicate JSON key")
        return obj

    def invalid(value):
        raise ValueError(f"non-integer number {value}")

    return json.loads(data.decode("utf-8"), object_pairs_hook=pairs,
                      parse_constant=invalid, parse_float=invalid)


def check_interval(i, slot, bounds, accepted):
    lower, upper = bounds
    choices = (None, 0, 1, 2)
    require((slot, lower, upper) == (i // 16, choices[i // 4 % 4], choices[i % 4]),
            f"unexpected interval order {i}")
    require(accepted == ((lower is None or lower <= slot) and
                         (upper is None or slot < upper)), f"interval oracle disagreement {i}")


def write_proofs(root, counts, masks):
    root.mkdir()
    require(len(masks) == 48, "incomplete interval table")
    (root / "interval.inc").write_text(",".join(masks) + "\n")
    proof = ["{-# OPTIONS --safe #-}", "module Obligations where", "",
             "open import Ledger.Conway.Specification.Transaction using (TransactionStructure)",
             "open import Ledger.Conway.Specification.Abstract using (AbstractFunctions)",
             "open import Rules using (Evidence; module Semantics)", "",
             "module For (P : Set) (tx : P → TransactionStructure)",
             "           (functions : (p : P) → AbstractFunctions (tx p)) where"]
    for rule, counter in counts.items():
        proof += [f"  {rule} : Set₁",
                  f"  {rule} = Evidence {{P}} {counter.total()} (λ p → Semantics.{rule} (tx p) (functions p))", ""]
    (root / "obligations.agda").write_text("\n".join(proof))
    (root / "domains.inc").write_text("".join(
        f"inline constexpr std::size_t {name.replace('-', '_')}_rows = {c.total()};\n"
        for name, c in counts.items()))
    for file in ("Completeness.agda", "Rules.agda", "interval.cpp", "reduction.hpp"):
        (root / file.lower()).write_bytes((ROOT / file).read_bytes())


def pretty(obj):
    return (json.dumps(obj, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode()


SCENARIOS = {
    "withdraw-refresh": "withdrawals-and-vote-refresh", "refs": "reference-script-fees",
    "domains": "input-overlap", "min-output": "minimum-output", "conservation": "balance-and-fees",
    "width": "coin-width", "window": "reward-window", "sum-units": "total-execution-units",
    "sum-refs": "total-reference-script-size", "rotate": "epoch-rotation",
    "shift": "snapshot-shift", "refund": "deposit-refund", "defaults": "default-votes",
}
CERTIFICATES = {
    "Reg": "register-stake", "Dereg": "deregister-stake", "Delegate": "delegate",
    "Regpool": "register-pool", "Retirepool": "retire-pool", "Regdrep": "register-drep",
    "Deregdrep": "deregister-drep", "Ccreghot": "committee-hot-key",
}


UNIT = cbor.encode([])
EXTERNAL = cbor.encode([True, True, 20])
DEFAULTS = {"environment": UNIT, "signal": UNIT, "external": EXTERNAL}


@cache
def file_groups(rule, valid):
    return {group: {f"{role}.{typ}.cbor": (role, typ) for role, typ in fields.items()}
            for group, fields in RULES[rule].items() if group == "input" or valid}


@cache
def files(rule, valid):
    return [(f"{group}/{filename}", typ, role, group == "expected")
            for group, names in file_groups(rule, valid).items()
            for filename, (role, typ) in names.items()]


class Sample(NamedTuple):
    path: str
    case: str
    inputs: dict
    expected: bytes | None

    @property
    def rule(self):
        return self.case.split("/", 1)[0]

    @property
    def state_type(self):
        return RULES[self.rule]["expected"]["state"]

    def request(self):
        return b"".join((cbor.head(4, 5), cbor.encode(self.case),
                         self.inputs.get("environment", UNIT), self.inputs["state"],
                         self.inputs.get("signal", UNIT), self.inputs.get("external", EXTERNAL)))


def unlabel(path):
    rule, _, rest = path.split("/", 2)
    return f"{rule}/{rest}"


def sample_path(case, inputs, valid):
    rule, family, ordinal = case.split("/")
    scenario = SCENARIOS.get(family, family)
    suffix = ""
    if family == "dispatch":
        tag = typed.decode("spec-certificate", inputs["signal"])[0]
        suffix = "-" + CERTIFICATES[tuple(typed.TYPES["spec-certificate"][1])[tag]]
    category = "valid" if valid else "invalid"
    return f"{rule.lower()}/{category}/{scenario}-{int(ordinal):05d}{suffix}"


def validate_payload(name, data, path, *, output=False):
    require(type(data) is bytes, f"expected CBOR bytes at {path}")
    try:
        if output:
            return typed.canonical(name, data)
        typed.decode(name, data)
        return data
    except ValueError as exc:
        raise ValueError(f"{path}: {exc}") from exc


def oracle_samples(rows):
    for spec in FAMILIES:
        rule, name = spec["rule"], spec["family"]
        require(next(rows, None) == [rule, name, spec["axes"]], f"unexpected product at {rule}/{name}")
        for i in range(spec["count"]):
            case = f"{rule}/{name}/{i}"
            row = next(rows, None)
            require(type(row) is list and len(row) == 5, f"missing or malformed {case}")
            env, state, signal, external, outcome = row
            require(type(outcome) is list and len(outcome) in (0, 2), case)
            tag, successor = outcome or ("failure", None)
            require(not outcome or type(successor) is bytes, case)
            inputs = dict(environment=env, state=state, signal=signal, external=external)
            for role, default in DEFAULTS.items():
                if role not in RULES[rule]["input"]:
                    require(inputs.pop(role) == default, f"unexpected {role} at {case}")
            yield Sample(sample_path(case, inputs, bool(outcome)), case, inputs, successor), tag
    for _ in rows:
        raise ValueError("unexpected trailing oracle rows")


def generate(root):
    require(RULES.keys() == {spec["rule"] for spec in FAMILIES}, "missing transition signature")
    root.mkdir()
    rules = inventory(ROOT / "Specification")
    counts = {name: Counter() for name in sorted(rules)}
    masks = []
    rows = cbor.sequence(subprocess.check_output([ROOT / "oracle"]))
    for sample, tag in oracle_samples(rows):
        rule = sample.rule
        valid = sample.expected is not None
        require(tag in rules[rule] if valid else rule not in TOTAL, f"unexpected {tag} at {sample.case}")
        counts[rule][tag] += 1
        folder = root / sample.path
        (folder / "input").mkdir(parents=True)
        if valid:
            (folder / "expected").mkdir()
        for relative, typ, role, output in files(rule, valid):
            data = sample.expected if output else sample.inputs[role]
            data = validate_payload(typ, data, f"{sample.case}/{relative}", output=output)
            (folder / relative).write_bytes(data)
        if sample.case.startswith("UTXO/interval/"):
            slot = typed.decode("utxo-env", sample.inputs["environment"])[0]
            bounds = typed.decode("spec-transaction", sample.inputs["signal"])[0][5]
            check_interval(len(masks), slot, bounds, valid)
            masks.append("1" if valid else "0")

    for rule, counter in counts.items():
        required = rules[rule] | (set() if rule in TOTAL else {"failure"})
        require(required == counter.keys(), f"{rule} missing {required - counter.keys()}")
    write_proofs(root / "proofs", counts, masks)
    return counts


def case_paths(root):
    paths = {}
    for rule in RULES:
        directory = rule.lower()
        for category in os.listdir(root / directory):
            require(category in ("valid", "invalid"), f"unexpected category {directory}/{category}")
            for name in os.listdir(root / directory / category):
                path = f"{directory}/{category}/{name}"
                match = re.fullmatch(r"([a-z0-9-]+?-[0-9]{5})(?:-[a-z-]+)?", name)
                require(match, f"invalid case {path}")
                key = rule, match[1]
                require(key not in paths, f"duplicate case {path}")
                paths[key] = path
    for spec in FAMILIES:
        rule, family = spec["rule"], spec["family"]
        scenario = SCENARIOS.get(family, family)
        for i in range(spec["count"]):
            case = f"{rule}/{family}/{i}"
            path = paths.pop((rule, f"{scenario}-{i:05d}"), None)
            require(path, f"missing case {case}")
            yield rule, case, path
    require(not paths, "extra cases")


def read_corpus(root, *, rules=None):
    require(root.is_dir(), f"expected a corpus directory at {root}")
    require(set(os.listdir(root)) == {*map(str.lower, RULES), "proofs"}, "unexpected corpus entries")
    require(set(os.listdir(root / "proofs")) == set(PROOFS), "unexpected proof files")
    for rule, case, path in case_paths(root):
        if rules and rule not in rules:
            continue
        valid = "/valid/" in path
        folder = root / path
        groups = file_groups(rule, valid)
        require(set(os.listdir(folder)) == groups.keys(), path)
        for group, names in groups.items():
            require(set(os.listdir(folder / group)) == names.keys(), f"wrong files at {path}/{group}")
        inputs, expected = {}, None
        for relative, name, role, output in files(rule, valid):
            data = (folder / relative).read_bytes()
            checked = validate_payload(name, data, f"{path}/{relative}", output=output)
            if output:
                require(data == checked, f"noncanonical expected state at {path}/{relative}")
                expected = data
            else:
                inputs[role] = data
        require(path == sample_path(case, inputs, expected is not None), f"incorrect case {path}")
        yield Sample(path, case, inputs, expected)


def typed_results(root, samples, *, rules=None):
    require(root.is_dir(), "expected a typed results directory")
    directories = set(os.listdir(root))
    require(directories == set(map(str.lower, rules or RULES)), "wrong rule directories")
    remaining = {f"{rule}/{name}" for rule in directories for name in os.listdir(root / rule)}
    for sample in samples:
        path = unlabel(sample.path)
        require(path in remaining, f"missing result for {path}")
        remaining.remove(path)
        folder = root / path
        filename = f"state.{sample.state_type}.cbor"
        names = os.listdir(folder)
        if names == ["rejected"] and (folder / "rejected").read_bytes() == b"":
            data = None
        elif names in (["error"], ["unsupported"]):
            message = (folder / names[0]).read_text(encoding="utf-8").strip()
            require(message, f"empty diagnostic at {folder}")
            data = f"{names[0]}: {message}"
        else:
            require(names == [filename], f"invalid outcome at {folder}")
            data = (folder / filename).read_bytes()
            if data != sample.expected:
                try:
                    data = typed.canonical(sample.state_type, data)
                except ValueError as exc:
                    raise ValueError(f"{folder / filename}: {exc}") from exc
        yield sample, data
    require(not remaining, "extra responses")


def rejected(sample, reason=""):
    if sample.expected is None:
        return True, {}
    return "transition: " + (reason or "rejected a valid input"), {}


def accepted(sample, actual):
    if sample.expected is None:
        return "transition: accepted an invalid input", {"actual": actual}
    expected = typed.decode(sample.state_type, sample.expected, normalize=True)
    if expected != actual:
        return "state: successor mismatch", {"expected": expected, "actual": actual}
    return True, {}


def full_result(sample, data):
    if isinstance(data, str):
        return data, {}
    if data == sample.expected:
        return True, {}
    if data is None:
        return rejected(sample)
    return accepted(sample, typed.decode(sample.state_type, data, normalize=True))


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("generate").add_argument("directory", type=Path)
    commands.add_parser("inspect").add_argument("file", type=Path)
    args = parser.parse_args()
    if args.command == "generate":
        root = args.directory / "conway"
        require(not root.exists(), f"destination already exists {root}")
        root.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=root.parent) as tmp:
            stage = Path(tmp) / root.name
            counts = generate(stage)
            os.rename(stage, root)
        for rule, counter in counts.items():
            outcomes = " ".join(f"{tag}={n}" for tag, n in sorted(counter.items()))
            print(f"{rule} ({counter.total()}) {outcomes}")
        total = sum(counter.total() for counter in counts.values())
        print(f"Generated {total} cases for {len(counts)} relations")
    else:
        parts = args.file.name.split(".")
        require(len(parts) == 3 and parts[2] == "cbor" and parts[1] in typed.TYPES, "expected role.type.cbor")
        name = parts[1]
        value = typed.decode(name, args.file.read_bytes())
        sys.stdout.buffer.write(pretty(typed.describe(name, value)))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))
