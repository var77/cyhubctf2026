#!/usr/bin/env python3
"""
Build the two decision models for the CyHub 2026 "decision oracle" challenge.

Everything is integer arithmetic so the C runner reproduces it bit-for-bit.

model 2 (flag prefix oracle, extracted + run locally by players):
    A tiny 2-layer integer MLP that maps a candidate string to a scalar "hash"
    and reports whether that hash equals the stored target for the candidate's
    length -- i.e. whether the candidate is a correct prefix of the flag. The
    flag is NOT stored as text; it only exists as the per-length target hashes,
    so you have to RUN the net and brute-force char by char to recover it.

model 1 (bit oracle, served over netcat, secret):
    Answers "what is bit N" with the N-th bit of model 2's serialized bytes, or
    -1 past the end. A decision model with an embedding over the bit index.

The build verifies, over the whole brute-force path, that the oracle is exactly
correct (no hash collision lets a wrong character through) and that nothing
overflows int64; it retries seeds until clean.
"""
import os
import random
import struct
import sys

FLAG = os.environ.get("FLAG", "CYHUB{d3cision_oracles_leak_the_flag_one_bit_at_a_time}").encode()
CHARSET = (b"ABCDEFGHIJKLMNOPQRSTUVWXYZ"
           b"abcdefghijklmnopqrstuvwxyz"
           b"0123456789_{}")
C = len(CHARSET)
PAD = C
LMAX = 64
D = 8          # char-embedding dim
H = 16         # hidden units
WRANGE = 1000  # weight magnitude bound
INT64_MAX = (1 << 63) - 1

assert len(FLAG) <= LMAX
assert all(ch in CHARSET for ch in FLAG), "flag uses a char outside CHARSET"
CIDX = {ch: i for i, ch in enumerate(CHARSET)}


# ---------------------------------------------------------------------------
# model 2 forward (integer), identical to the C runner
# ---------------------------------------------------------------------------
def m2_hash(p, s):
    """Scalar hash of candidate bytes s under params p."""
    E, P, W1, b1, W2, b2 = p["E"], p["P"], p["W1"], p["b1"], p["W2"], p["b2"]
    x = [0] * D
    for i, ch in enumerate(s):
        c = CIDX[ch]
        pi = P[i]
        row = E[c]
        for d in range(D):
            x[d] += row[d] * pi
    h = b2
    for j in range(H):
        acc = b1[j]
        w1j = W1[j]
        for d in range(D):
            acc += w1j[d] * x[d]
        if acc < 0:
            acc = 0
        h += W2[j] * acc
    return h


def m2_is_prefix(p, s):
    L = len(s)
    if L < 1 or L > p["flaglen"]:
        return False
    return m2_hash(p, s) == p["target"][L - 1]


def m2_decide(p, candidates):
    """Pick the candidate that is a correct prefix, else 'none'."""
    for cand in candidates:
        if cand != b"none" and m2_is_prefix(p, cand):
            return cand
    return b"none"


def build_model2():
    for seed in range(1, 100000):
        rng = random.Random(seed)
        r = lambda: rng.randint(-WRANGE, WRANGE)
        p = {
            "E":  [[r() for _ in range(D)] for _ in range(C)],
            "P":  [rng.randint(1, WRANGE) for _ in range(LMAX)],
            "W1": [[r() for _ in range(D)] for _ in range(H)],
            "b1": [r() for _ in range(H)],
            "W2": [r() for _ in range(H)],
            "b2": r(),
            "flaglen": len(FLAG),
        }
        target = [m2_hash(p, FLAG[:L]) for L in range(1, len(FLAG) + 1)]
        p["target"] = target
        if any(abs(t) > INT64_MAX >> 4 for t in target):
            continue
        # exactness: along the real brute path, only the true next char matches.
        ok = True
        for L in range(1, len(FLAG) + 1):
            tgt = target[L - 1]
            for ci in range(C):
                cand = FLAG[:L - 1] + bytes([CHARSET[ci]])
                hit = (m2_hash(p, cand) == tgt)
                want = (CHARSET[ci] == FLAG[L - 1])
                if hit != want:
                    ok = False
                    break
            if not ok:
                break
        if ok:
            p["seed"] = seed
            return p
    raise RuntimeError("no clean seed found")


def pack_i32(xs):
    return struct.pack("<%di" % len(xs), *xs)


def serialize_manushak(p):
    out = bytearray()
    out += b"MNSK"
    out += struct.pack("<I", 1)                       # version
    out += struct.pack("<I", C) + bytes(CHARSET)
    out += struct.pack("<IIII", LMAX, D, H, p["flaglen"])
    for row in p["E"]:
        out += pack_i32(row)
    out += pack_i32(p["P"])
    for row in p["W1"]:
        out += pack_i32(row)
    out += pack_i32(p["b1"])
    out += pack_i32(p["W2"])
    out += struct.pack("<i", p["b2"])
    out += struct.pack("<%dq" % p["flaglen"], *p["target"])
    return bytes(out)


# ---------------------------------------------------------------------------
# model 1: bit oracle over model 2's serialized bytes
# ---------------------------------------------------------------------------
def m1_bit(data, nbits, N):
    if N < 0 or N >= nbits:
        return b"-1"
    return b"1" if (data[N >> 3] >> (N & 7)) & 1 else b"0"


def m1_decide(data, nbits, question_N, candidates):
    ans = m1_bit(data, nbits, question_N)
    return ans if ans in candidates else b"none"


def serialize_gushak(manushak_blob):
    nbits = len(manushak_blob) * 8
    out = bytearray()
    out += b"GSHK"
    out += struct.pack("<I", 1)
    out += struct.pack("<I", nbits)
    out += manushak_blob
    return bytes(out)


# ---------------------------------------------------------------------------
# validation
# ---------------------------------------------------------------------------
def brute_force_flag(p):
    """Recover the flag using only the model-2 oracle (what a solver does)."""
    recovered = b""
    for _ in range(p["flaglen"]):
        cands = [recovered + bytes([ch]) for ch in CHARSET] + [b"none"]
        chosen = m2_decide(p, cands)
        if chosen == b"none":
            break
        recovered = chosen
    return recovered


def main():
    p = build_model2()
    m2 = serialize_manushak(p)
    m1 = serialize_gushak(m2)
    print(f"[*] model2: seed={p['seed']} size={len(m2)}B  model1: size={len(m1)}B "
          f"nbits={len(m2) * 8}")

    # 1) the oracle brute-force recovers the exact flag
    rec = brute_force_flag(p)
    assert rec == FLAG, f"brute-force mismatch: {rec!r}"
    print(f"[+] model2 oracle brute-forces the flag: {rec.decode()}")

    # 2) model1 streams model2's bytes exactly
    nbits = len(m2) * 8
    bits = bytearray(len(m2))
    for N in range(nbits):
        b = m1_bit(m2, nbits, N)
        if b == b"1":
            bits[N >> 3] |= 1 << (N & 7)
    assert bytes(bits) == m2, "model1 bit stream does not reconstruct model2"
    assert m1_bit(m2, nbits, nbits) == b"-1"
    print("[+] model1 bit stream reconstructs model2.bin exactly, -1 past the end")

    # 3) the flag is not present as plaintext anywhere in model2.bin
    assert FLAG not in m2 and FLAG[:16] not in m2, "flag leaks as plaintext!"
    print("[+] flag does not appear as plaintext in model2.bin")

    out_dir = os.environ.get("OUT", ".")
    with open(os.path.join(out_dir, "manushak"), "wb") as f:
        f.write(m2)
    with open(os.path.join(out_dir, "gushak"), "wb") as f:
        f.write(m1)
    print("[*] wrote gushak (served, secret) and manushak (reference)")


if __name__ == "__main__":
    sys.exit(main())
