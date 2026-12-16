"""Project typed successors to the observations returned by the native Haskell rules."""
from collections import Counter

import cbor
from conway import TYPES, mapping, members, optional, sequence
from dataset import accepted, rejected, require
import typed


def enact(state):
    (cc, committee_id), ((constitution, _), constitution_id), (version, version_id), (params, params_id), payments = state
    withdrawals = Counter()
    for (_, credential), amount in payments:
        withdrawals[tuple(credential)] += amount
    fields = dict(zip(TYPES["protocol-parameters"], params, strict=True))
    return [[params_id, version_id, committee_id, constitution_id], cc[0] if cc else None,
            cbor.Map([[list(k), v] for k, v in sorted(withdrawals.items())]), constitution, version,
            [fields[k] for k in ("ppA", "ppMaxTxSize", "ppNopt", "ppGovActionDeposit", "ppDrepActivity")]]


def utxo(state):
    entries, fees, deposits, donations = state
    outputs = []
    for (_, index), ((kind, address), (amount, _)) in entries:
        require(kind == 0, "unexpected bootstrap output")
        outputs.append([index, *address, amount])
    return [fees, donations, sum(v for _, v in deposits), sorted(outputs, key=cbor.encode)]


def ledger(state):
    u, proposals, certs = state
    return [utxo(u), certs, len(proposals)]


def snap(state):
    mark, current, old, fee = state
    return [fee, [mark[0], current[0], old[0]]]


def epoch(state):
    (treasury, _), snapshots, ls, _, _ = state
    return [treasury, ledger(ls), snap(snapshots)]


def new_epoch(state):
    epoch_no, previous, current, es, update, _ = state
    return [epoch_no, previous, current, update, epoch(es)]


def gov(state):
    return [[gid, expiry, *votes] for gid, (votes, _, expiry, _, _) in state]


def reap(state):
    u, (treasury, _), (_, _, rewards), pools = state
    return [treasury, utxo(u), pools, rewards]


SCOPES = {
    "state": "CERT CERTS DELEG POOL GOVCERT PRE-CERT",
    "gov": "GOV GOVS", "enact": "ENACT", "ratify": "RATIFY RATIFIES",
    "utxo": "UTXO UTXOW", "ledger": "LEDGER LEDGERS", "decision": "UTXOS",
    "snap": "SNAP", "reap": "POOLREAP", "epoch": "EPOCH", "newEpoch": "NEWEPOCH TICK",
    "reward": "RUPD", "block": "BBODY", "chain": "CHAIN CHAINS",
}
SCOPE = {r: mode for mode, rules in SCOPES.items() for r in rules.split()}

COIN = "spec-coin"
CRED = "spec-credential"
BALANCES = mapping(CRED, COIN)
UTXO = [COIN, COIN, COIN, sequence(["unsigned", "unsigned", CRED, optional(CRED), COIN])]
LEDGER = [UTXO, "cert-state", "unsigned"]
SNAP = [COIN, [BALANCES] * 3]
EPOCH = [COIN, LEDGER, SNAP]
NEW_EPOCH = ["epoch", "blocks-made", "blocks-made", "optional-reward-update", EPOCH]
ENACT = [["gov-action-id"] * 4, optional("committee"), BALANCES, "unsigned", "protocol-version", ["unsigned"] * 5]

PROJECTIONS = {
    "reward": (lambda update: update, "optional-reward-update"),
    "gov": (gov, sequence(["gov-action-id", "epoch", *TYPES["gov-votes"].values()])),
    "enact": (enact, ENACT),
    "ratify": (lambda s: [enact(s[0]), s[2], [k for k, _ in s[1]]],
               [ENACT, "bool", members("gov-action-id")]),
    "utxo": (utxo, UTXO),
    "ledger": (ledger, LEDGER),
    "snap": (snap, SNAP),
    "reap": (reap, [COIN, UTXO, "pool-state", BALANCES]),
    "epoch": (epoch, EPOCH),
    "newEpoch": (new_epoch, NEW_EPOCH),
    "block": (lambda s: [ledger(s[0]), s[1]], [LEDGER, "blocks-made"]),
    "chain": (lambda s: new_epoch(s[0]), NEW_EPOCH),
}


def classify(sample, got):
    case = sample.case
    scope = SCOPE[sample.rule]
    require(type(got) is list and len(got) in (3, 4) and got[0] == case, f"invalid response at {case}")
    status = got[1]
    if status in ("skip", "error"):
        require(len(got) == 3 and isinstance(got[2], str) and got[2], case)
        reason = "unsupported" if status == "skip" else "error"
        return f"{reason}: {got[2]}", {}
    require(len(got) == 4 and got[2] == scope, case)
    value = got[3]
    if status == "rejected":
        require(isinstance(value, str), case)
        return rejected(sample, value)
    require(status == "accepted", case)
    if scope == "decision":
        if value is not None:
            return "error: unexpected successor for decision-only rule", {}
        if sample.expected is None:
            return "transition: accepted an invalid input", {}
        return "incomplete: no successor returned", {}

    project, layout = (None, sample.state_type) if scope == "state" else PROJECTIONS[scope]
    try:
        actual = typed.normalized(layout, value)
    except ValueError as exc:
        return f"error: invalid {scope} successor: {exc}", {}
    if project is None or sample.expected is None:
        return accepted(sample, actual)

    expected = typed.normalized(layout, project(typed.decode(sample.state_type, sample.expected)))
    if expected != actual:
        return "state: successor mismatch", {"expected": expected, "actual": actual}
    return f"incomplete: only the {scope} projection was compared", {}
