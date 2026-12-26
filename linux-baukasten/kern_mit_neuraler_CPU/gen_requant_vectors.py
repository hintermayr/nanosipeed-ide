#!/usr/bin/env python3
# gen_requant_vectors.py – erzeugt Referenzvektoren fuer npu_requant.v, berechnet
# mit einer BIT-GENAUEN numpy/Python-Nachbildung der TFLite/gemmlowp-Integer-Regel
# (MultiplyByQuantizedMultiplier + SaturatingRoundingDoublingHighMul +
# RoundingDivideByPOT). Schreibt requant_vectors.txt: "acc bias m0 shift out_zp expq".
import random

def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x

def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b                       # exakt (|a|,|b|<2^31 -> passt in int64)
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    D = 1 << 31                      # Division ZUR NULL hin
    d = (s // D) if s >= 0 else -((-s) // D)
    return (1 << 31) - 1 if overflow else wrap32(d)

def rdbpot(v, e):
    v = wrap32(v)
    if e == 0:
        return v
    mask = (1 << e) - 1
    rem = v & mask                   # Python-& auf Zweierkomplement == C-int32-&
    thr = (mask >> 1) + (1 if v < 0 else 0)
    return (v >> e) + (1 if rem > thr else 0)   # Python >> floors == arithmetischer Shift

def mbqm(x, m0, shift):
    x = wrap32(x)
    left  = shift if shift > 0 else 0
    right = 0 if shift > 0 else -shift
    a = wrap32(x << left)
    return rdbpot(srdhm(a, m0), right)

def requant(acc, bias, m0, shift, out_zp):
    x = wrap32(acc + bias)
    scaled = mbqm(x, m0, shift)
    o = scaled + out_zp
    return max(-128, min(127, o))

random.seed(1)
vecs = []
# feste Randfaelle
vecs += [
    (0, 0, 0x40000000, 0, 0),         # x=0 -> 0
    (1000, 0, 0x40000000, 0, 0),      # *0.5
    (-1000, 0, 0x40000000, 0, 0),
    (1 << 27, 0, 0x7FFFFFFF, -2, 0),  # grosser Wert -> Saettigung +127
    (-(1 << 27), 0, 0x7FFFFFFF, -2, 0),
    (50, 10, 0x60000000, -1, 5),
    (123456, -456, 0x55555555, -8, -3),
]
# Zufallsfaelle in TFLite-typischen Bereichen
for _ in range(80):
    acc    = random.randint(-(1 << 26), (1 << 26))
    bias   = random.randint(-(1 << 18), (1 << 18))
    m0     = random.randint(1 << 30, (1 << 31) - 1)   # normalisierter Multiplikator
    shift  = random.randint(-12, 3)
    out_zp = random.randint(-128, 127)
    vecs.append((acc, bias, m0, shift, out_zp))

with open("requant_vectors.txt", "w") as f:
    for (acc, bias, m0, shift, out_zp) in vecs:
        q = requant(acc, bias, m0, shift, out_zp)
        f.write(f"{acc} {bias} {m0} {shift} {out_zp} {q}\n")

print(f"{len(vecs)} Vektoren -> requant_vectors.txt")
