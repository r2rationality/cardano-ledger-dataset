"""Generate a typed results directory from the Haskell ledger's Conway replies."""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

import cbor
from dataset import RULES, read_corpus, require, strict, unlabel
import typed

SCOPES = {
    "state": "CERT CERTS DELEG POOL GOVCERT PRE-CERT",
    "gov": "GOV GOVS", "enact": "ENACT", "ratify": "RATIFY RATIFIES",
    "utxo": "UTXO UTXOW", "ledger": "LEDGER LEDGERS", "decision": "UTXOS",
    "snap": "SNAP", "reap": "POOLREAP", "epoch": "EPOCH", "newEpoch": "NEWEPOCH TICK",
    "reward": "RUPD", "block": "BBODY", "chain": "CHAIN CHAINS",
}
SCOPE = {rule: scope for scope, rules in SCOPES.items() for rule in rules.split()}


def outcome(sample, reply):
    case = sample.case
    require(type(reply) is list and len(reply) in (3, 4) and reply[0] == case, f"invalid reply for {case}")
    status = reply[1]
    if status in ("skip", "error"):
        require(len(reply) == 3 and isinstance(reply[2], str) and reply[2].strip(), case)
        return ("unsupported" if status == "skip" else "error"), reply[2].encode()

    scope = SCOPE[sample.rule]
    require(len(reply) == 4 and reply[2] == scope, f"invalid scope for {case}")
    value = reply[3]
    if status == "rejected":
        require(isinstance(value, str), case)
        return "rejected", b""
    require(status == "accepted", f"invalid status for {case}")
    if scope != "state":
        return "unsupported", f"accepted without a complete successor ({scope})".encode()
    try:
        state = typed.normalized(sample.state_type, value)
        return f"state.{sample.state_type}.cbor", cbor.encode(state)
    except ValueError as exc:
        return "error", f"invalid successor: {exc}".encode()


def generate(samples, image_id, output):
    refs = []
    with tempfile.TemporaryFile() as inputs:
        for sample in samples:
            inputs.write(sample.request())
            refs.append(sample._replace(inputs={}))
        inputs.seek(0)
        replies = subprocess.check_output(
            ["docker", "run", "--rm", "-i", "--network", "none", "--platform", "linux/amd64", image_id],
            stdin=inputs)

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage = Path(tmp) / "results"
        for sample, reply in zip(refs, cbor.sequence(replies), strict=True):
            name, data = outcome(sample, reply)
            folder = stage / unlabel(sample.path)
            folder.mkdir(parents=True)
            (folder / name).write_bytes(data)
        stage.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("--output", required=True, type=Path, help="new typed results directory")
    parser.add_argument("--image", default="ledger-verify:local")
    parser.add_argument("--rule", type=str.upper, choices=RULES, action="append")
    args = parser.parse_args()
    root = args.corpus.resolve()
    require(root.name == "conway" and root.is_dir(), "expected a conway directory")
    require(not args.output.exists(), f"destination already exists {args.output}")
    require(not args.output.resolve().is_relative_to(root), "output overlaps the corpus")
    image = strict(subprocess.check_output(["docker", "image", "inspect", args.image]))[0]
    image_id = image["Id"]
    revision = (image["Config"].get("Labels") or {}).get("io.cardano.ledger.revision")

    generate(read_corpus(root, rules=args.rule, inputs_only=True), image_id, args.output)
    print(f"Haskell image {image_id}")
    if revision:
        print(f"Ledger revision {revision}")
    print(args.output)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(2)
