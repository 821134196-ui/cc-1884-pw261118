#!/usr/bin/env python3
"""Generate and exhaustively verify the SECDED(39,32) constants used by RTL.

Run:  python3 -I tools/gen_ecc.py
Prints the check-bit masks for the RTL and verifies all single- and
double-bit patterns.
"""
DATA_W = 32
P = 6
CW = 39

# Data columns: all non-zero, non-power-of-two 6-bit values, in order.
COLS = [v for v in range(1, 64) if v & (v - 1)][:DATA_W]
assert len(COLS) == DATA_W and len(set(COLS)) == DATA_W


def masks():
    out = []
    for j in range(P):
        m = 0
        for i, v in enumerate(COLS):
            if (v >> j) & 1:
                m |= 1 << i
        out.append(m)
    return out


MASKS = masks()


def encode(d):
    cb = [0] * P
    for j in range(P):
        cb[j] = bin(d & MASKS[j]).count("1") & 1
    cv = sum(cb[j] << j for j in range(P))
    par = (bin(d).count("1") ^ bin(cv).count("1")) & 1
    return d | (cv << 32) | (par << 38)


def decode(word):
    d = word & ((1 << DATA_W) - 1)
    cv = (word >> 32) & 0x3F
    p = (word >> 38) & 1
    s = 0
    for j in range(P):
        b = (bin(d & MASKS[j]).count("1") & 1) ^ ((cv >> j) & 1)
        s |= b << j
    overall = (bin(d).count("1") ^ bin(cv).count("1") ^ p) & 1
    if s == 0:
        if overall == 0:
            return ("ok", d)
        return ("sb_parity", d)
    if overall == 1:
        if s in COLS:
            return ("sb_data", d ^ (1 << COLS.index(s)))
        assert s in [1 << j for j in range(P)]
        return ("sb_check", d)
    return ("db", d)


def self_test():
    d0 = 0x12345678
    cw = encode(d0)
    assert decode(cw) == ("ok", d0)
    for pos in range(CW):
        r = decode(cw ^ (1 << pos))
        if pos < 32:
            assert r[0] == "sb_data" and r[1] == d0, (pos, r)
        elif pos < 38:
            assert r[0] == "sb_check" and r[1] == d0, (pos, r)
        else:
            assert r[0] == "sb_parity" and r[1] == d0, (pos, r)
    for a in range(CW):
        for b in range(a + 1, CW):
            assert decode(cw ^ (1 << a) ^ (1 << b))[0] == "db", (a, b)
    print("encode(0x%08x) = 0x%010x" % (d0, cw))
    print("verified: 39/39 single-bit corrected, 741/741 double-bit detected")


if __name__ == "__main__":
    self_test()
    for j, m in enumerate(MASKS):
        print("localparam [31:0] M%d = 32'h%08x;" % (j, m))
