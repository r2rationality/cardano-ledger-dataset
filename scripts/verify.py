"""Verify externally generated ledger results against the Conway corpus."""
import argparse
from collections import Counter
import os
from pathlib import Path
import re
import sys
from time import time_ns

from dataset import RULES, full_result, pretty, read_corpus, require, typed_results
from reports import PROTOCOL_VERSION, render, validate


def report_path(root, work, name, preview):
    if preview:
        return (work or Path(".cache/previews")) / name / "results"
    return root.parent / "reports" / "conway" / (name + "-latest")


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("--actual", type=Path, required=True, help="typed results directory")
    parser.add_argument("--rule", type=str.upper, choices=RULES, action="append", help="score a filtered run locally")
    parser.add_argument("--implementation", help="lowercase name for the report files")
    parser.add_argument("--implementation-commit", default=os.environ.get("LEDGER_IMPLEMENTATION_COMMIT"))
    parser.add_argument("--dataset-commit", default=os.environ.get("LEDGER_DATASET_COMMIT"))
    parser.add_argument("--preview", action="store_true", help="keep outputs local even if a dataset revision is supplied")
    parser.add_argument("--work", type=Path, help="parent directory for previews")
    return parser.parse_args()


def main():
    args = arguments()
    root = args.corpus.resolve()
    require(root.name == "conway" and root.is_dir(), "expected a conway directory")
    actual = args.actual.resolve()
    require(actual.is_dir(), "expected a typed results directory")
    preview = args.preview or args.dataset_commit is None or bool(args.rule)
    name = args.implementation
    if name is None and preview:
        name = "actual"
    require(name and re.fullmatch("[a-z][a-z0-9-]*", name), "supply --implementation NAME for --actual")
    stem = report_path(root, args.work, name, preview)
    json_path, markdown_path = stem.with_suffix(".json"), stem.with_suffix(".md")
    require(not any(path.resolve().is_relative_to(actual) for path in (json_path, markdown_path)),
            "report files overlap submitted results")

    report = dict(version="2", generated_at=0, protocol_version=PROTOCOL_VERSION, results={})
    if args.dataset_commit is not None:
        report["dataset_commit"] = args.dataset_commit
    if args.implementation_commit is not None:
        report["implementation_commit"] = args.implementation_commit
    validate(report)

    samples = read_corpus(root, rules=args.rule)
    responses = typed_results(actual, samples, rules=args.rule)
    results = {sample.path: full_result(sample, data) for sample, data in responses}
    report.update(generated_at=time_ns() // 1_000_000, results=dict(sorted(results.items())))
    markdown = render(results, report, link_rules=not preview)
    if args.rule:
        markdown = "**Filtered run** — " + ", ".join(sorted(set(args.rule))) + "\n\n" + markdown
    stem.parent.mkdir(parents=True, exist_ok=True)
    json_path.write_bytes(pretty(report))
    markdown_path.write_bytes(markdown.encode())
    print(json_path)
    print(markdown_path)
    failed = sum(result is not True for result in results.values())
    print(Counter(passed=len(results) - failed, failed=failed))
    return int(failed > 0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, OSError) as exc:
        print(exc, file=sys.stderr)
        sys.exit(2)
