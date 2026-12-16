"""Replay a Conway corpus with the Haskell container or score an independent typed results directory."""
import argparse
from collections import Counter, defaultdict
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from time import time_ns

import cbor
from dataset import RULES, full_result, pretty, read_corpus, require, strict, typed_results
from haskell import classify, SCOPE
from reports import PROTOCOL_VERSION, failures, outcome, render, validate

DOCKER = ["docker", "run", "--rm", "--network", "none", "--platform", "linux/amd64"]


def compare(responses, native):
    totals = Counter(passed=0, failed=0)
    by_rule, by_family = defaultdict(Counter), defaultdict(Counter)
    results, issues = {}, []
    score = classify if native else full_result
    for sample, got in responses:
        case, path = sample.case, sample.path
        result, detail = score(sample, got)
        results[path] = result
        status = outcome(result)
        totals[status] += 1
        by_rule[sample.rule][status] += 1
        by_family[case.rsplit("/", 1)[0]][status] += 1
        if result is not True:
            reason, _, message = result.partition(": ")
            scope = SCOPE[sample.rule] if native else "state"
            issues.append(dict(id=case, path=path, scope=scope, reason=reason, message=message, **detail))
    summary = dict(cases=len(results), totals=totals, failures=failures(results), byRule=by_rule, byFamily=by_family)
    return results, summary, issues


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
    parser.add_argument("--work", type=Path, help="parent directory for diagnostics and preview files")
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
    results, summary, issues = compare(responses, native=True)
    summary.update(replayImage=image_id, scope=SCOPE)
    return results, summary, issues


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
    if native:
        image = strict(subprocess.check_output(["docker", "image", "inspect", args.replay]))[0]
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
    work.mkdir(parents=True, exist_ok=True)
    if native:
        results, summary, issues = replay(root, image["Id"], work)
    else:
        samples = read_corpus(root, rules=args.rule)
        responses = typed_results(args.actual, samples, rules=args.rule)
        results, summary, issues = compare(responses, native=False)
    (work / "issues.json").write_bytes(pretty(issues))
    report.update(generated_at=time_ns() // 1_000_000, results=dict(sorted(results.items())))
    stem = report_path(root, work, name, preview)
    markdown = render(results, report, link_rules=not preview)
    if args.rule:
        markdown = "**Filtered run** — " + ", ".join(sorted(set(args.rule))) + "\n\n" + markdown
    stem.parent.mkdir(parents=True, exist_ok=True)
    stem.with_suffix(".json").write_bytes(pretty(report))
    stem.with_suffix(".md").write_bytes(markdown.encode())
    if revision is not None:
        summary["implementationCommit"] = revision
    (work / "summary.json").write_bytes(pretty(summary))
    print(stem.with_suffix(".json"))
    print(stem.with_suffix(".md"))
    print(summary["totals"])
    return int(summary["totals"]["failed"] > 0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(2)
