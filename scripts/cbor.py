"""Deterministic subset used by the corpus. Maps may have structured keys."""
from io import BytesIO
from itertools import pairwise


class Map(list):
    pass


class Rational(tuple):
    pass


def head(major, value):
    if value < 24:
        return bytes([major << 5 | value])
    for additional, width in enumerate((1, 2, 4, 8), 24):
        if value < 1 << (8 * width):
            return bytes([major << 5 | additional]) + value.to_bytes(width, "big")
    raise ValueError("argument exceeds uint64")


def encode(value):
    if value is None:
        return b"\xf6"
    if isinstance(value, bool):
        return b"\xf5" if value else b"\xf4"
    if isinstance(value, int):
        sign = int(value < 0)
        n = ~value if sign else value
        if n < 1 << 64:
            return head(sign, n)
        size = (n.bit_length() + 7) // 8
        return head(6, 2 + sign) + head(2, size) + n.to_bytes(size, "big")
    if isinstance(value, str):
        data = value.encode("utf-8")
        return head(3, len(data)) + data
    if isinstance(value, Rational):
        return b"\xd8\x1e" + encode(list(value))
    if isinstance(value, Map):
        pairs = sorted((encode(k), encode(v)) for k, v in value)
        if any(a[0] == b[0] for a, b in pairwise(pairs)):
            raise ValueError("duplicate map key")
        return head(5, len(pairs)) + b"".join(k + v for k, v in pairs)
    if type(value) is list:
        return head(4, len(value)) + b"".join(map(encode, value))
    raise ValueError("unsupported CBOR type")


def sequence(data, *, ordered_maps=True):
    stream = BytesIO(data)

    def take(n):
        if n > len(data) - stream.tell():
            raise ValueError("truncated CBOR")
        return stream.read(n)

    def item(depth=0):
        if depth > 128:
            raise ValueError("excessive nesting")
        major, n = divmod(take(1)[0], 32)
        if n >= 28:
            raise ValueError("reserved or indefinite length")
        if n >= 24:
            width, minimum = ((1, 24), (2, 256), (4, 2**16), (8, 2**32))[n - 24]
            n = int.from_bytes(take(width), "big")
            if n < minimum:
                raise ValueError("non-minimal CBOR argument")
        if major == 0:
            return n
        if major == 1:
            return ~n
        if major == 2:
            return take(n)
        if major == 3:
            return take(n).decode("utf-8")
        if major == 4:
            return [item(depth + 1) for _ in range(n)]
        if major == 5:
            pairs = Map()
            previous = b""
            for _ in range(n):
                start = stream.tell()
                key = item(depth + 1)
                raw = data[start:stream.tell()]
                if ordered_maps and raw <= previous:
                    raise ValueError("unordered or duplicate map key")
                previous = raw
                pairs.append([key, item(depth + 1)])
            return pairs
        if major == 6:
            value = item(depth + 1)
            if n in (2, 3) and type(value) is bytes and len(value) > 8 and value[0]:
                magnitude = int.from_bytes(value, "big")
                return magnitude if n == 2 else ~magnitude
            if n == 30 and type(value) is list and len(value) == 2:
                return Rational(value)
            raise ValueError("invalid CBOR tag")
        if n in (20, 21, 22):
            return (False, True, None)[n - 20]
        raise ValueError("unsupported CBOR simple value")

    while stream.tell() < len(data):
        yield item()


def decode(data, *, ordered_maps=True):
    items = sequence(data, ordered_maps=ordered_maps)
    if not data:
        raise ValueError("empty CBOR")
    value = next(items)
    for _ in items:
        raise ValueError("trailing CBOR data")
    return value
