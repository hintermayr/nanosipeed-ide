#!/usr/bin/env python3
# gen_cnn.py – EINE Quelle fuer die End-zu-Ende-CNN-Co-Simulation: ein komplettes
# winziges INT8-CNN (die Struktur echter MNIST-/Keyword-Modelle) wird Schicht fuer
# Schicht durch die NPU gerechnet:
#     Eingang 8x8x1
#  -> Conv1 2x2 x4  (stride1, valid)  -> ReLU   -> 7x7x4
#  -> MaxPool 2x2   (stride2)                   -> 3x3x4
#  -> Conv2 2x2 x4  (stride1, valid)  -> ReLU   -> 2x2x4
#  -> Flatten (16) -> FC 16->4                  -> 4 Logits
#  -> Argmax                                    -> Klasse 0..3
# Die MAC-lastigen Conv-/FC-Schichten laufen auf der NPU (je Ausgabe ein npu_cell:
# im2col-Patch -> Dot + TFLite/gemmlowp-Requant); ReLU/MaxPool/Flatten/Argmax
# orchestriert der Treiber auf dem RISC-V-Kern. Quant pro Schicht (per-tensor, wie
# TFLite). gen_cnn.py berechnet die bit-genaue numpy-Referenz und schreibt:
#   cnn_data.h      – Eingang, Gewichte, Bias, Quant-Parameter (HWC-Layout durchgaengig)
#   cnn_expected.txt – EIN gepacktes Ergebniswort (hex): (klasse<<28) | (checksum &
#                      0x0FFFFFFF). Obere Nibble = Argmax-Klasse, untere 28 Bit =
#                      FNV-1a-32 ueber alle INT8-Ausgaben JEDER Schicht (lueckenlos).
#
# Ohne Argument: festes Netz. Mit "SEED <n>": zufaelliges (seeded) -> run_cnn_fuzz.sh
import sys
import random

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

def requant(acc, bias, m0, shift, zp):
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + zp))

# ---------------------------------------------------------------- Netz-Geometrie
I_H, I_W, I_C = 8, 8, 1
C1_F, C1_O = 2, 4            # Conv1: 2x2, 4 Ausgabekanaele
P = 2                       # MaxPool 2x2 stride2
C2_F, C2_O = 2, 4           # Conv2: 2x2, 4 Ausgabekanaele
N_CLS = 4                   # FC-Klassen

C1_H, C1_W = I_H - C1_F + 1, I_W - C1_F + 1          # 7x7
P_H,  P_W  = C1_H // P, C1_W // P                    # 3x3
C2_H, C2_W = P_H - C2_F + 1, P_W - C2_F + 1          # 2x2
FLAT = C2_H * C2_W * C2_O                            # 16
L1 = C1_F * C1_F * I_C                               # 4   (Vielfaches von 4!)
L2 = C2_F * C2_F * C2_O                              # 16
assert L1 % 4 == 0 and L2 % 4 == 0 and FLAT % 4 == 0

# ---------------------------------------------------------------- Parameter
if len(sys.argv) >= 3 and sys.argv[1] == "SEED":
    rng = random.Random(int(sys.argv[2]))
    img = [rng.randint(-8, 8) for _ in range(I_H * I_W * I_C)]
    W1  = [[rng.randint(-4, 4) for _ in range(L1)]   for _ in range(C1_O)]
    B1  = [rng.randint(-100, 100) for _ in range(C1_O)]
    W2  = [[rng.randint(-4, 4) for _ in range(L2)]   for _ in range(C2_O)]
    B2  = [rng.randint(-100, 100) for _ in range(C2_O)]
    WF  = [[rng.randint(-4, 4) for _ in range(FLAT)] for _ in range(N_CLS)]
    BF  = [rng.randint(-100, 100) for _ in range(N_CLS)]
    Q1 = (rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-5, 1), rng.randint(-8, 8))
    Q2 = (rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-5, 1), rng.randint(-8, 8))
    QF = (rng.randint(1 << 30, (1 << 31) - 1), rng.randint(-5, 1), rng.randint(-8, 8))
else:
    img = [((i * 11 + 5) % 23) - 11 for i in range(I_H * I_W * I_C)]
    W1  = [[((o * 3 + k) % 7) - 3 for k in range(L1)]   for o in range(C1_O)]
    B1  = [20, -30, 10, -15]
    W2  = [[((o * 5 + k) % 7) - 3 for k in range(L2)]   for o in range(C2_O)]
    B2  = [-40, 25, -10, 35]
    WF  = [[((c * 2 + k) % 5) - 2 for k in range(FLAT)] for c in range(N_CLS)]
    BF  = [10, -20, 30, -5]
    Q1 = (0x5A827999, -2,  2)
    Q2 = (0x6C000000, -3, -3)
    QF = (0x40000000, -1,  1)

# ---------------------------------------------------------------- Referenz-Forward
def conv(inp, IH, IW, IC, W, O, F, q):
    """valid, stride1; Ausgabe im HWC-Flachlayout, ReLU (Untergrenze = zp)."""
    m0, sh, zp = q
    OH, OW = IH - F + 1, IW - F + 1
    out = [0] * (OH * OW * O)
    for oc in range(O):
        for oy in range(OH):
            for ox in range(OW):
                acc = 0; k = 0
                for fy in range(F):
                    for fx in range(F):
                        for ic in range(IC):
                            acc += inp[((oy + fy) * IW + (ox + fx)) * IC + ic] * W[oc][k]
                            k += 1
                v = requant(acc, B_of(W, oc), m0, sh, zp)  # bias via Closure unten
                v = v if v > zp else zp                    # ReLU
                out[(oy * OW + ox) * O + oc] = v
    return out, OH, OW, O

def maxpool(inp, IH, IW, C, p):
    OH, OW = IH // p, IW // p
    out = [0] * (OH * OW * C)
    for c in range(C):
        for oy in range(OH):
            for ox in range(OW):
                m = -128
                for dy in range(p):
                    for dx in range(p):
                        v = inp[((oy * p + dy) * IW + (ox * p + dx)) * C + c]
                        if v > m: m = v
                out[(oy * OW + ox) * C + c] = m
    return out, OH, OW, C

def fc(inp, W, B, O, q):
    m0, sh, zp = q
    return [requant(sum(inp[k] * W[o][k] for k in range(len(inp))), B[o], m0, sh, zp)
            for o in range(O)]

# kleine Closure-Hilfe, damit conv() den zur Gewichtsmatrix passenden Bias nimmt
_BIAS = {}
def B_of(W, oc):
    return _BIAS[id(W)][oc]
_BIAS[id(W1)] = B1; _BIAS[id(W2)] = B2

c1, h1, w1, o1 = conv(img, I_H, I_W, I_C, W1, C1_O, C1_F, Q1)
pl, hp, wp, op = maxpool(c1, h1, w1, o1, P)
c2, h2, w2, o2 = conv(pl, hp, wp, op, W2, C2_O, C2_F, Q2)
flat = c2[:]                                   # HWC-Flatten
logits = fc(flat, WF, BF, N_CLS, QF)
cls = max(range(N_CLS), key=lambda i: logits[i])

# FNV-1a-32 ueber ALLE Schichtausgaben (c1, pool, c2, logits) -> lueckenlose Pruefung
cs = 2166136261
for stream in (c1, pl, c2, logits):
    for q in stream:
        cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF

# ---------------------------------------------------------------- C-Header schreiben
def row(v):
    return "{ " + ", ".join(str(x) for x in v) + " }"
def mat(m):
    return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
with open("cnn_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_cnn.py – NICHT von Hand aendern\n")
    f.write("#ifndef CNN_DATA_H\n#define CNN_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define CNN_IH {I_H}\n#define CNN_IW {I_W}\n#define CNN_IC {I_C}\n")
    f.write(f"#define CNN_C1F {C1_F}\n#define CNN_C1O {C1_O}\n#define CNN_P {P}\n")
    f.write(f"#define CNN_C2F {C2_F}\n#define CNN_C2O {C2_O}\n")
    f.write(f"#define CNN_NCLS {N_CLS}\n")
    f.write(f"#define CNN_C1H {C1_H}\n#define CNN_C1W {C1_W}\n")
    f.write(f"#define CNN_PH {P_H}\n#define CNN_PW {P_W}\n")
    f.write(f"#define CNN_C2H {C2_H}\n#define CNN_C2W {C2_W}\n#define CNN_FLAT {FLAT}\n")
    f.write(f"#define CNN_L1 {L1}\n#define CNN_L2 {L2}\n")
    for nm, q in (("C1", Q1), ("C2", Q2), ("FC", QF)):
        f.write(f"#define CNN_{nm}_M0 0x{q[0] & 0xFFFFFFFF:08X}\n")
        f.write(f"#define CNN_{nm}_SH {q[1]}\n#define CNN_{nm}_ZP {q[2]}\n")
    f.write(f"static const int8_t  cnn_in[CNN_IH*CNN_IW*CNN_IC] = {row(img)};\n")
    f.write(f"static const int8_t  cnn_w1[CNN_C1O][CNN_L1] = {mat(W1)};\n")
    f.write(f"static const int32_t cnn_b1[CNN_C1O] = {row(B1)};\n")
    f.write(f"static const int8_t  cnn_w2[CNN_C2O][CNN_L2] = {mat(W2)};\n")
    f.write(f"static const int32_t cnn_b2[CNN_C2O] = {row(B2)};\n")
    f.write(f"static const int8_t  cnn_wf[CNN_NCLS][CNN_FLAT] = {mat(WF)};\n")
    f.write(f"static const int32_t cnn_bf[CNN_NCLS] = {row(BF)};\n")
    f.write("#endif\n")

packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)
with open("cnn_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"logits={logits}  argmax=Klasse {cls}  checksum=0x{cs:08x}  packed=0x{packed:08x}  "
      f"(c1 {h1}x{w1}x{o1}, pool {hp}x{wp}, c2 {h2}x{w2}x{o2}, fc {N_CLS})")
