#!/usr/bin/env python3
# gen_mlp.py – EINE Quelle fuer die Mehr-Schicht-Co-Simulation: definiert ein kleines
# zweischichtiges INT8-MLP (8 -> 4 ReLU -> 2), berechnet die Ausgaenge mit der
# bit-genauen gemmlowp/TFLite-Referenz und schreibt:
#   mlp_data.h       – C-Arrays + Quant-Parameter fuers RISC-V-Programm
#   mlp_expected.txt – gepacktes Ergebniswort (o0 | o1<<8), hex
# So koennen RTL-Programm und Testbench nicht auseinanderlaufen.
#
# Ohne Argument: ein festes, NICHT-triviales Netz (realistische Quant-Parameter pro
# Schicht: eigener M0, Shift != 0, Zero-Point != 0, Bias != 0 -> uebt den vollen
# npu_requant-Pfad aus). Mit "SEED <n>": ein zufaelliges (seeded) Netz derselben
# Topologie -> fuer die Fuzz-Schleife run_mlp_fuzz.sh.
import sys
import random

# ---- gemmlowp/TFLite-Integer-Referenz (identisch zu gen_requant_vectors.py) ----
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x

def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    D = 1 << 31
    d = (s // D) if s >= 0 else -((-s) // D)
    return (1 << 31) - 1 if overflow else wrap32(d)

def rdbpot(v, e):
    v = wrap32(v)
    if e == 0:
        return v
    mask = (1 << e) - 1
    rem = v & mask
    thr = (mask >> 1) + (1 if v < 0 else 0)
    return (v >> e) + (1 if rem > thr else 0)

def mbqm(x, m0, shift):
    x = wrap32(x)
    left  = shift if shift > 0 else 0
    right = 0 if shift > 0 else -shift
    return rdbpot(srdhm(wrap32(x << left), m0), right)

def requant(acc, bias, m0, shift, out_zp):
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + out_zp))

def dot(a, w):
    return sum(x * y for x, y in zip(a, w))

# ---- Topologie:  8 -> 4 (ReLU) -> 2 ----
IN_LEN, N1, N2 = 8, 4, 2

# ---- Netz + Quant-Parameter festlegen -----------------------------------------
if len(sys.argv) >= 3 and sys.argv[1] == "SEED":
    rng = random.Random(int(sys.argv[2]))
    inp = [rng.randint(-8, 8) for _ in range(IN_LEN)]
    W1  = [[rng.randint(-4, 4) for _ in range(IN_LEN)] for _ in range(N1)]
    W2  = [[rng.randint(-4, 4) for _ in range(N1)]     for _ in range(N2)]
    B1  = [rng.randint(-200, 200) for _ in range(N1)]
    B2  = [rng.randint(-200, 200) for _ in range(N2)]
    # gueltige gemmlowp-Parameter: M0 in [2^30, 2^31), Shift in [-4,2], ZP in [-10,10]
    M0_1, SHIFT_1, ZP_1 = rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-4, 2), rng.randint(-10, 10)
    M0_2, SHIFT_2, ZP_2 = rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-4, 2), rng.randint(-10, 10)
else:
    # Festes, NICHT-triviales Netz (uebt M0!=0.5, Shift!=0, ZP!=0, Bias!=0 aus)
    inp = [1, 2, 3, 4, 5, 6, 7, 8]
    W1 = [
        [ 1, 1, 1, 1, 1, 1, 1, 1],
        [ 1, 0, 1, 0, 1, 0, 1, 0],
        [-1, 1,-1, 1,-1, 1,-1, 1],
        [ 2, 2, 2, 2, 2, 2, 2, 2],
    ]
    B1 = [100, -50, 40, -120]
    W2 = [
        [ 1, 1, 1, 1],
        [ 1,-1, 1,-1],
    ]
    B2 = [60, -75]
    M0_1, SHIFT_1, ZP_1 = 0x5A827999, -1,  3   # ~0.7071 * 2^-1, ZP +3
    M0_2, SHIFT_2, ZP_2 = 0x6C000000, -2, -4   # ~0.84375 * 2^-2, ZP -4

RELU1 = 1

def relu8(q, zp):   # ReLU bei beliebigem Zero-Point: Untergrenze = zp
    return q if q > zp else zp

# ---- Referenz-Forward-Pass (INT8) ----
hidden = [relu8(requant(dot(inp, W1[n]), B1[n], M0_1, SHIFT_1, ZP_1), ZP_1) for n in range(N1)]
out    = [requant(dot(hidden, W2[m]), B2[m], M0_2, SHIFT_2, ZP_2) for m in range(N2)]
packed = 0
for m in range(N2):
    packed |= (out[m] & 0xFF) << (8 * m)

def row(vals):
    return "{ " + ", ".join(str(v) for v in vals) + " }"
with open("mlp_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_mlp.py – NICHT von Hand aendern\n")
    f.write("#ifndef MLP_DATA_H\n#define MLP_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define MLP_IN_LEN {IN_LEN}\n#define MLP_N1 {N1}\n#define MLP_N2 {N2}\n")
    f.write(f"#define MLP_RELU1 {RELU1}\n")
    f.write(f"#define MLP_M0_1 0x{M0_1 & 0xFFFFFFFF:08X}\n#define MLP_SHIFT_1 {SHIFT_1}\n#define MLP_ZP_1 {ZP_1}\n")
    f.write(f"#define MLP_M0_2 0x{M0_2 & 0xFFFFFFFF:08X}\n#define MLP_SHIFT_2 {SHIFT_2}\n#define MLP_ZP_2 {ZP_2}\n")
    f.write(f"static const int8_t  mlp_in[MLP_IN_LEN] = {row(inp)};\n")
    f.write("static const int8_t  mlp_w1[MLP_N1][MLP_IN_LEN] = {\n")
    for r in W1: f.write("  " + row(r) + ",\n")
    f.write("};\n")
    f.write(f"static const int32_t mlp_b1[MLP_N1] = {row(B1)};\n")
    f.write("static const int8_t  mlp_w2[MLP_N2][MLP_N1] = {\n")
    for r in W2: f.write("  " + row(r) + ",\n")
    f.write("};\n")
    f.write(f"static const int32_t mlp_b2[MLP_N2] = {row(B2)};\n")
    f.write("#endif\n")

with open("mlp_expected.txt", "w") as f:
    f.write(f"{packed & 0xFFFFFFFF:08x}\n")

print(f"hidden(ReLU)={hidden}  out={out}  packed=0x{packed & 0xFFFFFFFF:08x}")
