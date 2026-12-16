"""Check that the adapter submits representable inputs and returns one reply per case."""
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import cbor
from conway import RULES
from dataset import Sample, sample_path


def fixture(rule, family, index=0):
    case = f"{rule}/{family}/{index}"
    path = sample_path(case, {}, True)
    root = Path("dataset/conway") / path / "input"
    inputs = {role: (root / f"{role}.{typ}.cbor").read_bytes()
              for role, typ in RULES[rule]["input"].items()}
    return Sample(path, case, inputs, None).request()


def output(index, script_id, reference):
    address = [0, [0, [1, script_id], None]]
    return [[1, index], [address, [500, [None, reference]]]]


requests = [fixture("UTXO", "timelocks"), fixture("UTXO", "refs", 1), fixture("NEWEPOCH", "rotate")]
empty_sequence = fixture("LEDGERS", "sequences")
for name, ref in [("missing", None), ("mixed", [0, [[2, []], 24, 5]]), ("ambiguous", [0, [[0, 1], 23, 5]])]:
    _, env, state, txs, external = cbor.decode(empty_sequence)
    entries = state[0][0]
    entries.append(output(1, 23, [0, [[1, []], 23, 5]]))
    entries.append(output(2, 24, ref))
    requests.append(cbor.encode([f"LEDGERS/{name}/0", env, state, txs, external]))

data = subprocess.check_output(
    ["docker", "run", "--rm", "-i", "--network", "none", "--platform", "linux/amd64", "ledger-verify:local"],
    input=b"".join(requests))
replies = list(cbor.sequence(data))
for reply in replies:
    print(reply)
for request, reply in zip(requests, replies, strict=True):
    case = cbor.decode(request)[0]
    assert reply[0] == case, reply
    if case == "LEDGERS/ambiguous/0":
        assert reply[1] == "skip", reply
    else:
        assert reply[1] in ("accepted", "rejected"), reply
        if case.startswith("LEDGERS/") and reply[1] == "accepted":
            outputs = reply[3][0][3]
            assert [out[2] for out in outputs] == [[0, 1], [1, 23], [1, 24]], reply
