"""Generate a typed results directory from the Haskell ledger's Conway replies."""
import argparse
import contextlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import cbor
from dataset import RULES, pretty, read_corpus, require, strict, unlabel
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


def retract(path, owner):
    """Remove path only while it is still the file this run published."""
    with contextlib.suppress(FileNotFoundError):
        info = os.lstat(path)
        if (info.st_dev, info.st_ino) == (owner.st_dev, owner.st_ino):
            os.unlink(path)


def publish(data, path):
    """Create path holding data and return its stat, or leave nothing: never a partial or replaced file."""
    fd, staged = tempfile.mkstemp(dir=path.parent, prefix=".reasons-")
    owner = None
    try:
        with os.fdopen(fd, "wb") as file:
            file.write(data)
        owner = os.stat(staged)
        os.link(staged, path)
        os.unlink(staged)
        return owner
    except BaseException:
        if owner is not None:
            retract(path, owner)
        with contextlib.suppress(OSError):
            os.unlink(staged)
        raise


def generate(samples, image_id, output, reasons=None, revision=None):
    refs = []
    with tempfile.TemporaryFile() as inputs:
        for sample in samples:
            inputs.write(sample.request())
            refs.append(sample._replace(inputs={}))
        inputs.seek(0)
        replies = subprocess.check_output(
            ["docker", "run", "--rm", "-i", "--network", "none", "--platform", "linux/amd64", image_id],
            stdin=inputs)

    rejections = {}
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage = Path(tmp) / "results"
        for sample, reply in zip(refs, cbor.sequence(replies), strict=True):
            name, data = outcome(sample, reply)
            if reasons is not None and name == "rejected":
                rejections[sample.path] = reply[3]
            folder = stage / unlabel(sample.path)
            folder.mkdir(parents=True)
            (folder / name).write_bytes(data)
        owner = None if reasons is None else publish(
            pretty(dict(image=image_id, ledger_revision=revision, rejections=dict(sorted(rejections.items())))),
            reasons)
        try:
            stage.rename(output)
        except BaseException:
            if owner is not None:
                retract(reasons, owner)
            raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("--output", required=True, type=Path, help="new typed results directory")
    parser.add_argument("--image", default="ledger-verify:local")
    parser.add_argument("--rule", type=str.upper, choices=RULES, action="append")
    parser.add_argument("--reasons", type=Path, help="new JSON file for Haskell's rejection text per case")
    args = parser.parse_args()
    root = args.corpus.resolve()
    require(root.name == "conway" and root.is_dir(), "expected a conway directory")
    require(not args.output.exists(), f"destination already exists {args.output}")
    require(not args.output.resolve().is_relative_to(root), "output overlaps the corpus")
    if args.reasons is not None:
        require(not os.path.lexists(args.reasons), f"destination already exists {args.reasons}")
        reasons, output = args.reasons.resolve(), args.output.resolve()
        require(not any(a.is_relative_to(b) for a, b in ((reasons, root), (reasons, output), (output, reasons))),
                "reasons overlap the corpus or the results")
        require(args.reasons.parent.is_dir(), f"no directory for {args.reasons}")
    image = strict(subprocess.check_output(["docker", "image", "inspect", args.image]))[0]
    image_id = image["Id"]
    revision = (image["Config"].get("Labels") or {}).get("io.cardano.ledger.revision")

    generate(read_corpus(root, rules=args.rule, inputs_only=True), image_id, args.output, args.reasons, revision)
    print(f"Haskell image {image_id}")
    if revision:
        print(f"Ledger revision {revision}")
    print(args.output)
    if args.reasons is not None:
        print(args.reasons)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(2)
