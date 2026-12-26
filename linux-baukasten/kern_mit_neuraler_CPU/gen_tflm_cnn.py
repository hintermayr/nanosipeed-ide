#!/usr/bin/env python3
# gen_tflm_cnn.py – End-zu-Ende-CNN ueber die TFLite-Micro-OFFLOAD-OPERATOREN (P4b-
# Capstone, Software). Ein komplettes winziges INT8-CNN laeuft Schicht fuer Schicht
# NICHT mehr ueber rohe npu_cell()-Aufrufe (wie P4a+++), sondern ueber die TFLM-
# Operatoren npu_conv_per_channel_int8()/npu_fully_connected_int8() aus npu_tflm.h –
# genau so, wie ein TFLite-Micro-Interpreter den Graphen Operator fuer Operator faehrt.
# Mit ASYMMETRISCHER Eingabe (input_offset) und PER-CHANNEL Multiplizierern.
#
#   Eingang 8x8x1
#   -> Conv1 2x2 x4 (valid,s1) + ReLU   -> 7x7x4
#   -> MaxPool 2x2 (s2)                 -> 3x3x4
#   -> Conv2 2x2 x4 (valid,s1) + ReLU   -> 2x2x4
#   -> Flatten (16) -> FC 16->4         -> 4 Logits -> Argmax
# MAC-lastige Conv/FC = NPU-Offload; ReLU(fused)/MaxPool/Flatten/Argmax = CPU.
# Schreibt: tflm_cnn_data.h + tflm_cnn_expected.txt ((klasse<<28)|FNV ueber alle Schichten).
# Ohne Argument: festes Netz. Mit "SEED <n>": zufaellig -> run_tflm_cnn_fuzz.sh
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

# ---------------------------------------------------------------- Geometrie
I_H, I_W, I_C = 8, 8, 1
C1_F, C1_O = 2, 4
P = 2
C2_F, C2_O = 2, 4
N_CLS = 4
C1_H, C1_W = I_H - C1_F + 1, I_W - C1_F + 1       # 7x7
P_H,  P_W  = C1_H // P, C1_W // P                 # 3x3
C2_H, C2_W = P_H - C2_F + 1, P_W - C2_F + 1       # 2x2
FLAT = C2_H * C2_W * C2_O                          # 16
L1 = C1_F * C1_F * I_C                             # 4
L2 = C2_F * C2_F * C2_O                            # 16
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
    IN_OFF = rng.randint(-10, 10)
    ZP1 = rng.randint(-8, 8); ZP2 = rng.randint(-8, 8); ZPF = rng.randint(-8, 8)
    M1 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(C1_O)]; S1 = [rng.randint(-4, 1) for _ in range(C1_O)]
    M2 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(C2_O)]; S2 = [rng.randint(-4, 1) for _ in range(C2_O)]
    MF = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(N_CLS)]; SF = [rng.randint(-4, 1) for _ in range(N_CLS)]
else:
    img = [((i * 11 + 5) % 23) - 11 for i in range(I_H * I_W * I_C)]
    W1  = [[((o * 3 + k) % 7) - 3 for k in range(L1)]   for o in range(C1_O)]
    B1  = [20, -30, 10, -15]
    W2  = [[((o * 5 + k) % 7) - 3 for k in range(L2)]   for o in range(C2_O)]
    B2  = [-40, 25, -10, 35]
    WF  = [[((c * 2 + k) % 5) - 2 for k in range(FLAT)] for c in range(N_CLS)]
    BF  = [10, -20, 30, -5]
    IN_OFF = 4
    ZP1, ZP2, ZPF = 2, -3, 1
    M1 = [0x5A827999, 0x6C000000, 0x40000000, 0x72000000]; S1 = [-2, -1, 0, -2]
    M2 = [0x5A827999, 0x6C000000, 0x44000000, 0x60000000]; S2 = [-3, -2, -1, -2]
    MF = [0x40000000, 0x5A827999, 0x6C000000, 0x50000000]; SF = [-1, -2, -1, -3]

# ReLU-Boeden (fused activation) = out-ZP der jeweiligen Schicht
A1 = (max(-128, ZP1), 127)
A2 = (max(-128, ZP2), 127)
AF = (-128, 127)                                  # FC: keine Aktivierung

# ---------------------------------------------------------------- TFLM-Referenz
def conv_tflm(inp, IH, IW, IC, W, O, F, in_off, M, S, zp, act):
    OH, OW = IH - F + 1, IW - F + 1
    out = [0] * (OH * OW * O)
    amin, amax = act
    for oc in range(O):
        for oy in range(OH):
            for ox in range(OW):
                acc = 0; k = 0
                for fy in range(F):
                    for fx in range(F):
                        for ic in range(IC):
                            acc += (inp[((oy + fy) * IW + (ox + fx)) * IC + ic] + in_off) * W[oc][k]
                            k += 1
                acc = wrap32(acc + B_of(W, oc))
                v = max(amin, min(amax, mbqm(acc, M[oc], S[oc]) + zp))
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

def fc_tflm(inp, W, B, O, in_off, M, S, zp, act):
    amin, amax = act
    res = []
    for o in range(O):
        acc = sum((inp[k] + in_off) * W[o][k] for k in range(len(inp)))
        acc = wrap32(acc + B[o])
        res.append(max(amin, min(amax, mbqm(acc, M[o], S[o]) + zp)))
    return res

_BIAS = {}
def B_of(W, oc):
    return _BIAS[id(W)][oc]
_BIAS[id(W1)] = B1; _BIAS[id(W2)] = B2

c1, h1, w1, o1 = conv_tflm(img, I_H, I_W, I_C, W1, C1_O, C1_F, IN_OFF, M1, S1, ZP1, A1)
pl, hp, wp, op = maxpool(c1, h1, w1, o1, P)
c2, h2, w2, o2 = conv_tflm(pl, hp, wp, op, W2, C2_O, C2_F, -ZP1, M2, S2, ZP2, A2)
flat = c2[:]
logits = fc_tflm(flat, WF, BF, N_CLS, -ZP2, MF, SF, ZPF, AF)
cls = max(range(N_CLS), key=lambda i: logits[i])

cs = 2166136261
for stream in (c1, pl, c2, logits):
    for q in stream:
        cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---------------------------------------------------------------- C-Header
def row(v): return "{ " + ", ".join(str(x) for x in v) + " }"
def mat(m): return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v): return "{ " + ", ".join(f"0x{x & 0xFFFFFFFF:08X}" for x in v) + " }"
with open("tflm_cnn_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_tflm_cnn.py – NICHT von Hand aendern\n")
    f.write("#ifndef TFLM_CNN_DATA_H\n#define TFLM_CNN_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TCN_IH {I_H}\n#define TCN_IW {I_W}\n#define TCN_IC {I_C}\n")
    f.write(f"#define TCN_C1F {C1_F}\n#define TCN_C1O {C1_O}\n#define TCN_P {P}\n")
    f.write(f"#define TCN_C2F {C2_F}\n#define TCN_C2O {C2_O}\n#define TCN_NCLS {N_CLS}\n")
    f.write(f"#define TCN_C1H {C1_H}\n#define TCN_C1W {C1_W}\n#define TCN_PH {P_H}\n#define TCN_PW {P_W}\n")
    f.write(f"#define TCN_C2H {C2_H}\n#define TCN_C2W {C2_W}\n#define TCN_FLAT {FLAT}\n")
    f.write(f"#define TCN_L1 {L1}\n#define TCN_L2 {L2}\n")
    f.write(f"#define TCN_IN_OFF {IN_OFF}\n#define TCN_ZP1 {ZP1}\n#define TCN_ZP2 {ZP2}\n#define TCN_ZPF {ZPF}\n")
    f.write(f"#define TCN_A1MIN {A1[0]}\n#define TCN_A2MIN {A2[0]}\n")
    f.write(f"static const int8_t  tcn_in[TCN_IH*TCN_IW*TCN_IC] = {row(img)};\n")
    f.write(f"static const int8_t  tcn_w1[TCN_C1O][TCN_L1] = {mat(W1)};\n")
    f.write(f"static const int32_t tcn_b1[TCN_C1O] = {row(B1)};\n")
    f.write(f"static const int32_t tcn_m1[TCN_C1O] = {hrow(M1)};\n")
    f.write(f"static const int32_t tcn_s1[TCN_C1O] = {row(S1)};\n")
    f.write(f"static const int8_t  tcn_w2[TCN_C2O][TCN_L2] = {mat(W2)};\n")
    f.write(f"static const int32_t tcn_b2[TCN_C2O] = {row(B2)};\n")
    f.write(f"static const int32_t tcn_m2[TCN_C2O] = {hrow(M2)};\n")
    f.write(f"static const int32_t tcn_s2[TCN_C2O] = {row(S2)};\n")
    f.write(f"static const int8_t  tcn_wf[TCN_NCLS][TCN_FLAT] = {mat(WF)};\n")
    f.write(f"static const int32_t tcn_bf[TCN_NCLS] = {row(BF)};\n")
    f.write(f"static const int32_t tcn_mf[TCN_NCLS] = {hrow(MF)};\n")
    f.write(f"static const int32_t tcn_sf[TCN_NCLS] = {row(SF)};\n")
    f.write("#endif\n")

with open("tflm_cnn_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"logits={logits}  argmax=Klasse {cls}  checksum=0x{cs:08x}  packed=0x{packed:08x}  "
      f"(c1 {h1}x{w1}x{o1}, pool {hp}x{wp}, c2 {h2}x{w2}x{o2}, in_off={IN_OFF})")
