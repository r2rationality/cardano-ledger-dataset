"""Check all corpus files against the Conway CDDL, replay requests and typed results."""
import os
from pathlib import Path
import re
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
from dataset import FAMILIES, RULES, TOTAL, read_corpus, typed_results
import typed

for signature in RULES.values():
    assert signature["expected"]["state"] == signature["input"]["state"]
    assert set(signature["input"].values()) <= typed.TYPES.keys()

root = Path(sys.argv[1])
for folder, directories, filenames in os.walk(root):
    for name in directories + filenames:
        assert re.fullmatch(r"[a-z0-9.-]+", name) and not name.endswith("."), (folder, name)
        assert not re.fullmatch(r"con|prn|aux|nul|com[1-9]|lpt[1-9]", name.partition(".")[0]), (folder, name)

assert sum(f["count"] for f in FAMILIES) == 23753
assert len(FAMILIES) == 99
for source in ("app/Oracle/Completeness.agda", "app/Oracle/Rules.agda", "test/cpp/interval.cpp", "test/cpp/reduction.hpp"):
    assert (root / "proofs" / Path(source).name.lower()).read_bytes() == Path(source).read_bytes(), source

with tempfile.TemporaryDirectory() as tmp:
    results = Path(tmp)
    intervals = []
    rejected = set()
    for sample in read_corpus(root):
        directory, category, name = sample.path.split("/")
        rule = sample.rule
        assert directory == rule.lower()
        assert (category == "valid") == (sample.expected is not None)
        assert sample.inputs.keys() == RULES[rule]["input"].keys()
        if sample.case.startswith("UTXO/interval/"):
            intervals.append("1" if sample.expected is not None else "0")
        case, env, state, signal, external = cbor.decode(sample.request())
        assert case == sample.case
        for role, value in zip(("environment", "state", "signal", "external"), (env, state, signal, external)):
            if role in sample.inputs:
                assert cbor.encode(value) == sample.inputs[role]
            else:
                assert value == ([True, True, 20] if role == "external" else [])
        folder = results / directory / name
        folder.mkdir(parents=True)
        if sample.expected is None:
            rejected.add(rule)
            (folder / "rejected").touch()
        else:
            (folder / f"state.{sample.state_type}.cbor").write_bytes(sample.expected)

    assert rejected == RULES.keys() - TOTAL
    assert len(intervals) == 48
    assert (root / "proofs/interval.inc").read_text() == ",".join(intervals) + "\n"
    for sample, data in typed_results(results, read_corpus(root)):
        assert data == sample.expected, sample.path
