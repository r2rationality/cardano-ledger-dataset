"""Replay a Conway corpus with the Haskell container or score an independent typed results directory."""
import argparse
from collections import Counter
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from time import time_ns

import cbor
from dataset import RULES, full_result, pretty, read_corpus, require, strict, typed_results
from haskell import classify
from reports import PROTOCOL_VERSION, render, validate

DOCKER = ["docker", "run", "--rm", "--network", "none", "--platform", "linux/amd64"]


def compare(responses, native):
    score = classify if native else full_result
    return {sample.path: score(sample, got) for sample, got in responses}


def report_path(root, work, name, preview):
    if preview:
        return work / "results"
    return root.parent / "reports" / "conway" / (name + "-latest")


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("--replay", default="ledger-verify:local")
    parser.add_argument("--actual", type=Path, help="typed result directory")
    parser.add_argument("--rule", type=str.upper, choices=RULES, action="append", help="score a filtered --actual run locally")
    parser.add_argument("--implementation", help="lowercase name for the report files")
    parser.add_argument("--implementation-commit", default=os.environ.get("LEDGER_IMPLEMENTATION_COMMIT"))
    parser.add_argument("--dataset-commit", default=os.environ.get("LEDGER_DATASET_COMMIT"))
    parser.add_argument("--preview", action="store_true", help="keep outputs local even if a dataset revision is supplied")
    parser.add_argument("--work", type=Path, help="parent directory for previews and replay output")
    return parser.parse_args()


def replay(root, image_id, work):
    refs = []
    with tempfile.TemporaryFile() as inputs:
        for sample in read_corpus(root):
            inputs.write(sample.request())
            refs.append(sample._replace(inputs={}))
        inputs.seek(0)
        actual = subprocess.check_output(DOCKER + ["-i", image_id], stdin=inputs)
    (work / "actual.cborseq").write_bytes(actual)
    responses = zip(refs, cbor.sequence(actual), strict=True)
    return compare(responses, native=True)


def main():
    args = arguments()
    native = args.actual is None
    root = args.corpus.resolve()
    require(not args.rule or not native, "--rule requires --actual")
    preview = args.preview or args.dataset_commit is None or bool(args.rule)
    name = "haskell" if native else args.implementation
    if name is None and preview:
        name = "actual"
    require(name and re.fullmatch("[a-z][a-z0-9-]*", name), "supply --implementation NAME for --actual")
    require(root.name == "conway" and root.is_dir(), "expected a conway directory")
    revision = args.implementation_commit
    image_id = None
    if native:
        image = strict(subprocess.check_output(["docker", "image", "inspect", args.replay]))[0]
        image_id = image["Id"]
        if revision is None:
            revision = (image["Config"].get("Labels") or {}).get("io.cardano.ledger.revision")
    report = dict(version="2", generated_at=0, protocol_version=PROTOCOL_VERSION, results={})
    if args.dataset_commit is not None:
        report["dataset_commit"] = args.dataset_commit
    if revision is not None:
        report["implementation_commit"] = revision
    validate(report)
    work = (args.work or Path(".cache/previews" if preview else ".cache")) / name
    if not native:
        require(args.actual.is_dir(), "expected a typed results directory")
        require(not work.resolve().is_relative_to(args.actual.resolve()), "work files overlap submitted results")
        samples = read_corpus(root, rules=args.rule)
        responses = typed_results(args.actual, samples, rules=args.rule)
        results = compare(responses, native=False)
    else:
        work.mkdir(parents=True, exist_ok=True)
        results = replay(root, image_id, work)
    report.update(generated_at=time_ns() // 1_000_000, results=dict(sorted(results.items())))
    stem = report_path(root, work, name, preview)
    markdown = render(results, report, link_rules=not preview, replay_image=image_id)
    if args.rule:
        markdown = "**Filtered run** — " + ", ".join(sorted(set(args.rule))) + "\n\n" + markdown
    stem.parent.mkdir(parents=True, exist_ok=True)
    stem.with_suffix(".json").write_bytes(pretty(report))
    stem.with_suffix(".md").write_bytes(markdown.encode())
    print(stem.with_suffix(".json"))
    print(stem.with_suffix(".md"))
    failed = sum(result is not True for result in results.values())
    print(Counter(passed=len(results) - failed, failed=failed))
    return int(failed > 0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(2)
