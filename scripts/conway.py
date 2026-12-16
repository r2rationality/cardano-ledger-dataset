"""Conway transition signatures and layouts read from cddl/conway."""
from collections import deque
from pathlib import Path
import re

RULES = {}


def rules(names, environment, state, signal, external=False):
    inputs = dict(environment=environment, state=state, signal=signal,
                  external="external-answers" if external else None)
    for name in names.split():
        RULES[name] = dict(input={k: v for k, v in inputs.items() if v}, expected=dict(state=state))


rules("DELEG", "deleg-env", "deleg-state", "spec-certificate")
rules("POOL", "protocol-parameters", "pool-state", "spec-certificate")
rules("GOVCERT CERT", "cert-env", "cert-state", "spec-certificate")
rules("PRE-CERT", "cert-env", "cert-state", None)
rules("CERTS", "cert-env", "cert-state", "spec-certificates")
rules("UTXOS UTXO UTXOW", "utxo-env", "utxo-state", "spec-transaction", True)
rules("LEDGER", "ledger-env", "ledger-state", "spec-transaction", True)
rules("LEDGERS", "ledger-env", "ledger-state", "spec-transactions", True)
rules("GOV", "gov-step-env", "gov-state", "gov-signal")
rules("GOVS", "gov-env", "gov-state", "gov-signals")
rules("ENACT", "enact-env", "enact-state", "gov-action")
rules("RATIFY", "ratify-env", "ratify-state", "gov-action-entry")
rules("RATIFIES", "ratify-env", "ratify-state", "gov-action-entries")
rules("SNAP", "ledger-state", "snapshots", None)
rules("POOLREAP", None, "pool-reap-state", "epoch")
rules("EPOCH", None, "epoch-state", "epoch")
rules("NEWEPOCH", None, "new-epoch-state", "epoch")
rules("RUPD", "reward-update-env", "optional-reward-update", "slot")
rules("TICK", None, "new-epoch-state", "slot")
rules("BBODY", "block-body-env", "block-body-state", "spec-block", True)
rules("CHAIN", None, "chain-state", "spec-block", True)
rules("CHAINS", None, "chain-state", "spec-blocks", True)


def optional(t):
    return ("optional", t)


def sequence(t):
    return ("sequence", t)


def members(t):
    return ("set", t)


def mapping(key, value):
    return ("map", key, value)


def parse_cddl(source):
    """Read the Conway subset. Choice comments name the Haskell constructors."""
    tokens = deque(re.findall(r";[^\r\n]*|#6\.30|=>|\.\.|[A-Za-z][A-Za-z0-9-]*|[0-9]+|\S", source))
    tokens.extend(["", "", ""])
    types = {}
    defined = {"uint", "unsigned", "integer", "text", "bool"}
    references = set()
    name = "CDDL"

    def take(token):
        if tokens[0] != token:
            return False
        tokens.popleft()
        return True

    def expect(*values):
        for value in values:
            if not take(value):
                raise ValueError(f"{name}: expected {value!r}, got {tokens[0]!r}")

    def identifier():
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*", tokens[0]):
            raise ValueError(f"{name}: expected identifier, got {tokens[0]!r}")
        return tokens.popleft()

    def layout():
        if take("["):
            if take("*"):
                result = sequence(layout())
            elif tokens[1] == ":":
                result = {}
                while True:
                    field = identifier()
                    if field in result:
                        raise ValueError(f"{name}: duplicate field {field}")
                    expect(":")
                    result[field] = layout()
                    if not take(","):
                        break
            else:
                result = []
                if tokens[0] != "]":
                    result.append(layout())
                    while take(","):
                        result.append(layout())
            expect("]")
            return result
        if take("{"):
            expect("*")
            key = layout()
            expect("=>")
            value = layout()
            expect("}")
            return mapping(key, value)
        if take("("):
            value = layout()
            expect("/", "null", ")")
            return optional(value)
        if take("0"):
            expect("..")
            if not re.fullmatch(r"0|[1-9][0-9]*", tokens[0]):
                raise ValueError(f"{name}: invalid upper bound {tokens[0]!r}")
            return ("limit", int(tokens.popleft()))
        if take("#6.30"):
            expect("(", "[", "numerator", ":", "unsigned", ",", "denominator", ":", "unsigned", "]", ")")
            return ("rational",)
        ref = identifier()
        references.add(ref)
        if ref == "spec-set":
            expect("<")
            item = layout()
            expect(">")
            return members(item)
        return ref

    def choices():
        variant = tokens[0] == "["
        labels = {}
        while True:
            if variant:
                expect("[")
            expect(str(len(labels)))
            fields = []
            if variant:
                while take(","):
                    fields.append(layout())
                expect("]")
            label = re.fullmatch(r";\s*([A-Z][A-Za-z0-9]*)\s*", tokens[0])
            if not label or label[1] in labels:
                raise ValueError(f"{name}: missing or duplicate constructor label {tokens[0]!r}")
            tokens.popleft()
            labels[label[1]] = fields
            if not take("/"):
                break
        return ("variant", labels) if variant else ("enum", tuple(labels))

    while tokens[0]:
        name = identifier()
        if name in defined:
            raise ValueError(f"duplicate CDDL definition {name}")
        defined.add(name)
        if name == "spec-set":
            expect("<", "a", ">", "=", "[", "*", "a", "]")
            continue
        expect("=")
        if name == "deposits":
            expect("[", "*", "[")
            key = layout()
            expect(",")
            types[name] = ("entries", key, layout())
            expect("]", "]")
            continue
        tag = 1 if tokens[0] == "[" else 0
        if tokens[tag] == "0" and tokens[tag + 1] != "..":
            types[name] = choices()
        else:
            types[name] = layout()

    if not types:
        raise ValueError("no Conway CDDL types")
    if missing := references - defined:
        raise ValueError(f"undefined CDDL types {sorted(missing)}")
    for name in types:
        seen = set()
        ref = name
        while isinstance(ref, str) and ref in types:
            if ref in seen:
                raise ValueError(f"cyclic CDDL alias {ref}")
            seen.add(ref)
            ref = types[ref]
            while isinstance(ref, tuple) and ref[0] == "optional":
                ref = ref[1]
    return types


SCHEMA = Path(__file__).resolve().parents[1] / "cddl/conway"
TYPES = parse_cddl("\n".join(path.read_text(encoding="utf-8") for path in sorted(SCHEMA.glob("*.cddl"))))
