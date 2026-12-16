"""Version 2 results, one corpus-relative path per sample."""
from collections import Counter, defaultdict
from datetime import datetime, timezone
import re

from dataset import RULES, SCENARIOS, require
from haskell import SCOPE

PROTOCOL_VERSION = "10.0"
REQUIRED = {"version", "generated_at", "results"}
OPTIONAL = {"protocol_version", "dataset_commit", "implementation_commit"}
FAMILY_BY_SCENARIO = {scenario: family for family, scenario in SCENARIOS.items()}


def validate(report):
    require(isinstance(report, dict) and REQUIRED <= report.keys() <= REQUIRED | OPTIONAL
            and report["version"] == "2",
            "expected a version 2 report")
    for field in {"implementation_commit", "dataset_commit"} & report.keys():
        value = report[field]
        if field == "dataset_commit" and value is None:
            continue
        require(isinstance(value, str) and re.fullmatch("(?:[0-9a-f]{40}|[0-9a-f]{64})", value), f"invalid {field}")
    require(type(report["generated_at"]) is int and report["generated_at"] >= 0, "invalid timestamp")
    require(report.get("protocol_version", PROTOCOL_VERSION) == PROTOCOL_VERSION, "wrong protocol version for this corpus")
    require(isinstance(report["results"], dict), "expected a results object")
    for path, outcome in report["results"].items():
        require(re.fullmatch(r"[a-z-]+/(valid|invalid)/[a-z0-9-]+-[0-9]{5}(-[a-z-]+)?", path)
                and path.split("/")[0].upper() in RULES, f"invalid case path {path}")
        require(outcome is True or isinstance(outcome, str) and
                re.match(r"^(transition|state|incomplete|unsupported|error): .+", outcome),
                f"invalid outcome for {path}")


def cell(counts):
    total = counts.total()
    if not total:
        return "—"
    passed = counts["passed"]
    return f"{100 * passed / total:.2f}% ({passed:,}/{total:,})"


def render(paths, report, *, link_rules=True, replay_image=None):
    validate(report)
    results = report["results"]
    rules = defaultdict(lambda: defaultdict(Counter))
    families = defaultdict(Counter)
    totals = defaultdict(Counter)
    overall = Counter()
    reasons = Counter()
    seen = set()
    for path in paths:
        require(path not in seen, f"duplicate sample {path}")
        seen.add(path)
        rule, category, name = path.split("/")
        scenario = re.split(r"-[0-9]{5}", name, maxsplit=1)[0]
        family = FAMILY_BY_SCENARIO.get(scenario, scenario)
        result = results.get(path)
        status = "passed" if result is True else "failed"
        if result is not True:
            reasons["missing" if result is None else result.partition(": ")[0]] += 1
        rules[rule][category][status] += 1
        families[rule, family][status] += 1
        totals[category][status] += 1
        overall[status] += 1
    require(seen, "no samples")
    extra = results.keys() - seen
    require(not extra, f"unknown result path {min(extra, default='')}")
    stamp = datetime.fromtimestamp(report["generated_at"] / 1000, tz=timezone.utc)
    title = "# Cardano ledger conformance report"
    preview = not report.get("dataset_commit")
    lines = [title + " (preview)" if preview else title, "",
             f"Conway, protocol {PROTOCOL_VERSION} · {stamp:%Y-%m-%d %H:%M:%S UTC}", ""]
    for field, label in (("dataset_commit", "Dataset"), ("implementation_commit", "Implementation")):
        if commit := report.get(field):
            lines.append(f"- {label} commit `{commit}`")
    if replay_image:
        lines.append(f"- Haskell replay image `{replay_image}`")
    if lines[-1]:
        lines.append("")
    rule_heading = "Rule (comparison scope)" if replay_image else "Rule"
    lines += [
        f"**{cell(overall)} passed. {overall['failed']:,} failed.**", "",
        "Valid inputs require acceptance and a complete matching successor. Invalid inputs require rejection.", "",
        f"| {rule_heading} | Valid | Invalid | Passed | Failed |",
        "| --- | ---: | ---: | ---: | ---: |",
    ]

    def row(label, group, bold=False):
        valid, invalid = group["valid"], group["invalid"]
        cells = [label, cell(valid), cell(invalid), f"{valid['passed'] + invalid['passed']:,}",
                 f"{valid['failed'] + invalid['failed']:,}"]
        if bold:
            cells = [f"**{value}**" for value in cells]
        return "| " + " | ".join(cells) + " |"

    for rule in sorted(rules):
        label = f"[{rule.upper()}](../../conway/{rule})" if link_rules and not preview else rule.upper()
        if replay_image:
            label += f" (`{SCOPE[rule.upper()]}`)"
        lines.append(row(label, rules[rule]))
    lines.append(row("Total", totals, bold=True))
    if reasons:
        lines += ["", "| Failure reason | Cases |", "| --- | ---: |"]
        lines.extend(f"| {reason} | {count:,} |" for reason, count in sorted(reasons.items()))
    lines += ["", "| Test family | Passed | Failed |", "| --- | ---: | ---: |"]
    for (rule, family), counts in sorted(families.items()):
        lines.append(f"| {rule.upper()}/{family} | {counts['passed']:,} | {counts['failed']:,} |")
    return "\n".join(lines) + "\n"
