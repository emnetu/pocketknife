#!/usr/bin/env python3
"""Copies the GPU programs the upscaler needs out of MLX's compiled Metal library.

MLX publishes one 153 MB library holding 17,915 programs. mlx-swift compiles most of them on the
Mac as they're needed, so only the ones below have to ship. Each program is copied byte for byte,
with the checksum Apple's compiler gave it. The same input always gives the same output.

slim-metallib.py IN OUT
"""
import hashlib, re, struct, sys

# The programs mlx-swift lists under Source/Cmlx/mlx-generated/metal, less the training ones.
WANTED = re.compile(r"(naive_unfold_nd_|depthwise_conv_|winograd_conv_2d_|sdpa_(?!vjp)|rms|layer_norm|rope_|rbits|arg(min|max)_|dot_|gather_mm_offsets|searchsorted_)")


def tags(data, at):
    """The tagged fields starting at `at`, and where they end."""
    fields = []
    while True:
        tag, at = data[at:at + 4], at + 4
        if tag == b"ENDT":
            return fields, at
        size, at = struct.unpack_from("<H", data, at)[0], at + 2
        fields.append((tag, data[at:at + size]))
        at += size


def packed(fields):
    return b"".join(t + struct.pack("<H", len(v)) + v for t, v in fields) + b"ENDT"


def slim(data):
    if data[:4] != b"MTLB" or struct.unpack_from("<Q", data, 16)[0] != len(data):
        raise SystemExit("That isn't a whole Metal library.")
    names, names_size, public, _, private, _, code, _ = struct.unpack_from("<8Q", data, 24)
    count, at = struct.unpack_from("<I", data, names)[0], names + 4
    extra, _ = tags(data, names + 4 + names_size)
    reflections = struct.unpack("<QQ", dict(extra)[b"RLST"])[0]
    chunk = lambda start: data[start:start + 4 + struct.unpack_from("<I", data, start)[0]]
    listed, publics, privates, codes, notes = [], b"", b"", [], b""
    where = 0
    for _ in range(count):
        size = struct.unpack_from("<I", data, at)[0]
        fields, _ = tags(data, at + 4)
        at += size
        got = dict(fields)
        name = got[b"NAME"].rstrip(b"\0").decode()
        if not WANTED.match(name):
            continue
        a, b, c = struct.unpack("<QQQ", got[b"OFFT"])
        length = struct.unpack("<Q", got[b"MDSZ"])[0]
        body = data[code + c:code + c + length]
        if hashlib.sha256(body).digest() != got[b"HASH"]:
            raise SystemExit(f"{name} doesn't match its own checksum.")
        got[b"OFFT"] = struct.pack("<QQQ", len(publics), len(privates), where)
        publics += chunk(public + a)
        privates += chunk(private + b)
        note = reflections + struct.unpack("<Q", got[b"RFLT"])[0]
        got[b"RFLT"] = struct.pack("<Q", 4 + len(notes))
        notes += data[note:note + struct.unpack_from("<I", data, note)[0]]
        codes.append(body)
        where += length
        fields = packed([(t, got[t]) for t, _ in fields])
        listed.append((name, struct.pack("<I", 4 + len(fields)) + fields))
    table = b"".join(entry for _, entry in listed)
    body, notes = b"".join(codes), struct.pack("<I", len(listed)) + notes
    start = names + 4 + len(table) + (4 + 2 + 16) * 2 + 4
    ends = [start, start + len(publics), start + len(publics) + len(privates)]
    ends.append(ends[2] + len(body))
    more = packed([(b"RLST", struct.pack("<QQ", ends[3], len(notes))), (b"UUID", hashlib.sha256(table + body).digest()[:16])])
    head = data[:16] + struct.pack("<Q", ends[3] + len(notes)) + struct.pack(
        "<8Q", names, len(table), ends[0], len(publics), ends[1], len(privates), ends[2], len(body))
    return head + struct.pack("<I", len(listed)) + table + more + publics + privates + body + notes, [n for n, _ in listed]


if __name__ == "__main__":
    out, kept = slim(open(sys.argv[1], "rb").read())
    open(sys.argv[2], "wb").write(out)
    print(f"{len(kept)} programs, {len(out):,} bytes, sha256 {hashlib.sha256(out).hexdigest()}")
