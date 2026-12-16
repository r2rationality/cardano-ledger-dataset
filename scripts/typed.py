"""Validate and describe positional CBOR values using the Conway CDDL layouts."""
from functools import lru_cache
import math

import cbor
from conway import TYPES


def require(ok, message):
    if not ok:
        raise ValueError(message)


def resolve(t):
    while isinstance(t, str) and t in TYPES:
        t = TYPES[t]
    return t


def normalized(t, value):
    t = resolve(t)
    if isinstance(t, str):
        if t == "text":
            require(type(value) is str, t)
        elif t == "bool":
            require(type(value) is bool, t)
        else:
            require(type(value) is int and (t == "integer" or
                  t == "unsigned" and value >= 0 or t == "uint" and 0 <= value < 2**64), t)
        return value
    if isinstance(t, (list, dict)):
        require(type(value) is list and len(t) == len(value), "record or tuple arity")
        fields = t.values() if isinstance(t, dict) else t
        return [normalized(field, x) for field, x in zip(fields, value)]

    kind = t[0]
    if kind == "limit":
        require(type(value) is int and 0 <= value <= t[1], "integer range")
        return value
    if kind == "optional":
        return None if value is None else normalized(t[1], value)
    if kind == "rational":
        require(type(value) is cbor.Rational, "missing tag 30")
        n, d = value
        require(type(n) is int and type(d) is int and n >= 0 and d > 0 and math.gcd(n, d) == 1, "fraction")
        return value
    if kind == "enum":
        require(type(value) is int and 0 <= value < len(t[1]), "unknown enum")
        return value
    if kind == "variant":
        variants = t[1]
        require(type(value) is list and value and type(value[0]) is int and
              0 <= value[0] < len(variants), "unknown constructor")
        tag = tuple(variants)[value[0]]
        args = normalized(variants[tag], value[1:])
        return [value[0], *args]

    require(kind in ("set", "entries", "sequence", "map"), "unknown layout")
    require(type(value) is (cbor.Map if kind == "map" else list), kind)
    field = t[1] if kind in ("set", "sequence") else [t[1], t[2]]
    items = [normalized(field, x) for x in value]
    if kind in ("set", "entries"):
        by_key = {cbor.encode(x if kind == "set" else x[0]): x for x in items}
        require(len(by_key) == len(items), "duplicate collection key")
        return [by_key[key] for key in sorted(by_key)]
    return cbor.Map(items) if kind == "map" else items


@lru_cache(maxsize=2048)
def decode(name, data, *, normalize=False):
    raw = cbor.decode(data)
    canonical = normalized(TYPES[name], raw)
    return canonical if normalize else raw


@lru_cache(maxsize=2048)
def canonical(name, data):
    raw = cbor.decode(data, ordered_maps=False)
    return cbor.encode(normalized(TYPES[name], raw))


def describe(t, value):
    """Add labels to a validated value, preserving its original order."""
    t = resolve(t)
    if isinstance(t, str) or value is None:
        return value
    if isinstance(t, dict):
        return {k: describe(field, x) for (k, field), x in zip(t.items(), value)}
    if isinstance(t, list):
        return [describe(field, x) for field, x in zip(t, value)]
    kind = t[0]
    if kind == "limit":
        return value
    if kind == "optional":
        return describe(t[1], value)
    if kind == "rational":
        return f"{value[0]}/{value[1]}"
    if kind == "enum":
        return t[1][value]
    if kind == "variant":
        tag = tuple(t[1])[value[0]]
        return [tag, *describe(t[1][tag], value[1:])]
    field = t[1] if kind in ("set", "sequence") else [t[1], t[2]]
    return [describe(field, x) for x in value]
