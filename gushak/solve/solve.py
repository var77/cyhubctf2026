#!/usr/bin/env python3
"""
Reference solver for the decision-oracle challenge.

1. Query the served model (gushak, the bit oracle) for every bit in order,
   finding the end by binary-searching for the first index that answers -1.
2. Reassemble those bits into manushak's serialized bytes.
3. Run manushak locally with ognir and brute-force the flag prefix by prefix
   (the candidate charset is read straight out of model 2's header).
"""
import os
import socket
import subprocess
import sys

HOST = os.environ.get("HOST", "127.0.0.1")
PORT = int(os.environ.get("PORT", "1337"))
OGNIR = os.environ.get("OGNIR", os.path.join(os.path.dirname(__file__), "..", "out", "ognir"))


class Oracle:
    def __init__(self):
        self.s = socket.create_connection((HOST, PORT))
        self.f = self.s.makefile("rwb")

    def ask_many(self, questions):
        for q in questions:
            self.f.write(q + b"\n")
        self.f.flush()
        return [self.f.readline().strip() for _ in questions]

    def bit(self, n):
        return self.ask_many([b"what is bit %d? 0|1|-1" % n])[0]


def find_nbits(o):
    hi = 1
    while o.bit(hi) != b"-1":
        hi *= 2
    lo = hi // 2                       # lo answers a real bit, hi answers -1
    while hi - lo > 1:
        mid = (lo + hi) // 2
        if o.bit(mid) == b"-1":
            hi = mid
        else:
            lo = mid
    return hi                          # first index that is out of range


def extract_model2(o, nbits):
    ans = o.ask_many([b"what is bit %d? 0|1|-1" % n for n in range(nbits)])
    data = bytearray(nbits // 8)
    for n, a in enumerate(ans):
        if a == b"1":
            data[n >> 3] |= 1 << (n & 7)
        elif a != b"0":
            raise RuntimeError(f"bit {n} -> {a!r}")
    return bytes(data)


def charset_of(model2):
    import struct
    c = struct.unpack_from("<I", model2, 8)[0]
    return model2[12:12 + c]


def brute_force(model2_path, charset):
    p = subprocess.Popen([OGNIR, model2_path], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    flag = b""
    try:
        for _ in range(256):
            cands = [flag + bytes([c]) for c in charset] + [b"none"]
            p.stdin.write(b"what is the flag? " + b"|".join(cands) + b"\n")
            p.stdin.flush()
            r = p.stdout.readline().strip()
            if r == b"none":
                break
            flag = r
    finally:
        p.stdin.close()
    return flag


def main():
    o = Oracle()
    nbits = find_nbits(o)
    print(f"[*] manushak is {nbits} bits ({nbits // 8} bytes)")
    model2 = extract_model2(o, nbits)
    path = os.path.join(os.path.dirname(__file__), "recovered_manushak")
    with open(path, "wb") as fh:
        fh.write(model2)
    print(f"[*] reconstructed manushak -> {path}")

    cs = charset_of(model2)
    print(f"[*] charset ({len(cs)}): {cs.decode(errors='replace')}")
    flag = brute_force(path, cs)
    if flag and b"{" in flag:
        print(f"\n[+] FLAG: {flag.decode()}")
        return
    print(f"\n[-] no flag (got {flag!r})", file=sys.stderr)
    sys.exit(1)


if __name__ == "__main__":
    main()
