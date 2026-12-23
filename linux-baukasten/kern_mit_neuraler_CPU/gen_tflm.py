#!/usr/bin/env python3
# gen_tflm.py – EINE Quelle fuer die TFLite-Micro-OFFLOAD-Co-Simulation (P4b, Software-
# Teil). Modelliert exakt die Integer-Mathematik von tflite::reference_integer_ops::
# FullyConnected und laesst die MAC-lastigen Schichten ueber den NPU-OFFLOAD-Kernel
# (npu_tflm.h) durch den echten Pipeline-Kern rechnen.
#
# NEU gegenueber P4a+ (gen_mlp.py):
#   * input_offset != 0  -> ASYMMETRISCHE Eingabe-Quantisierung (echte TFLite-Modelle!)
#   * PER-CHANNEL output_multiplier/shift (jedes Ausgangsneuron eigener M0/Shift)
#   * explizite activation-min/max-Clamps (fused ReLU wie in TFLite-Micro)
# Der Offload-Kernel faltet input_offset*sum(weights) in den effektiven Bias, damit der
# NPU (roher Dot + gemmlowp-Requant) bit-identisch zu TFLite-Micro rechnet.
#
# Topologie:  16 -> 8 (ReLU) -> 4 Klassen
# Schreibt:  tflm_data.h   (C-Arrays + Parameter)
#            tflm_expected.txt  ((klasse<<28) | FNV-1a-32 ueber BEIDE Schichtausgaben)
# Ohne Argument: festes nicht-triviales Modell. Mit "SEED <n>": zufaellig -> Fuzz.
import sys
import random

# ---- gemmlowp/TFLite-Integer-Referenz (identisch zu gen_mlp.py/gen_cnn.py) ----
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

# ---- TFLite-Micro reference_integer_ops::FullyConnected (per-channel mult) ----
def fc_tflm(inp, input_offset, W, bias, mult, shift, out_offset, act_min, act_max):
    O, D = len(W), len(inp)
    out = []
    for oc in range(O):
        acc = sum((inp[d] + input_offset) * W[oc][d] for d in range(D))
        acc = wrap32(acc + bias[oc])
        acc = mbqm(acc, mult[oc], shift[oc]) + out_offset
        out.append(max(act_min, min(act_max, acc)))
    return out

# ---------------------------------------------------------------- Topologie
IN_LEN, N1, N2 = 16, 8, 4

# ---------------------------------------------------------------- Parameter
if len(sys.argv) >= 3 and sys.argv[1] == "SEED":
    rng = random.Random(int(sys.argv[2]))
    inp = [rng.randint(-8, 8) for _ in range(IN_LEN)]
    W1  = [[rng.randint(-4, 4) for _ in range(IN_LEN)] for _ in range(N1)]
    W2  = [[rng.randint(-4, 4) for _ in range(N1)]     for _ in range(N2)]
    B1  = [rng.randint(-200, 200) for _ in range(N1)]
    B2  = [rng.randint(-200, 200) for _ in range(N2)]
    IN_OFF1 = rng.randint(-10, 10)                 # -input_zero_point (Schicht 1)
    ZP1     = rng.randint(-10, 10)                 # hidden output zero-point
    ZP2     = rng.randint(-10, 10)                 # logits output zero-point
    M1 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(N1)]
    S1 = [rng.randint(-4, 2) for _ in range(N1)]
    M2 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(N2)]
    S2 = [rng.randint(-4, 2) for _ in range(N2)]
else:
    inp = [((i * 7 + 3) % 17) - 8 for i in range(IN_LEN)]
    W1  = [[((o * 3 + k) % 9) - 4 for k in range(IN_LEN)] for o in range(N1)]
    W2  = [[((o * 5 + k) % 9) - 4 for k in range(N1)]     for o in range(N2)]
    B1  = [120, -80, 40, -150, 60, -30, 90, -110]
    B2  = [50, -70, 20, -40]
    IN_OFF1 = 5                                    # Eingabe-ZP = -5 (asymmetrisch!)
    ZP1     = 3                                    # hidden zero-point
    ZP2     = -2                                   # logits zero-point
    # per-channel Multiplizierer (realistische gemmlowp-Werte)
    M1 = [0x5A827999, 0x6C000000, 0x40000000, 0x7FFFFFFF,
          0x50000000, 0x68000000, 0x4C000000, 0x72000000]
    S1 = [-1, -2, 0, -3, -1, -2, -1, -2]
    M2 = [0x5A827999, 0x6C000000, 0x44000000, 0x60000000]
    S2 = [-2, -1, -3, -2]

IN_OFF2 = -ZP1                                     # Schicht-2-Eingabe = hidden (ZP=ZP1)
ACT_MIN1 = max(-128, ZP1)                          # fused ReLU: Untergrenze = out-ZP
ACT_MAX1 = 127
ACT_MIN2, ACT_MAX2 = -128, 127                     # Logits: keine Aktivierung

# ---------------------------------------------------------------- Referenz-Forward
hidden = fc_tflm(inp,    IN_OFF1, W1, B1, M1, S1, ZP1, ACT_MIN1, ACT_MAX1)
logits = fc_tflm(hidden, IN_OFF2, W2, B2, M2, S2, ZP2, ACT_MIN2, ACT_MAX2)
cls = max(range(N2), key=lambda i: logits[i])

# FNV-1a-32 ueber BEIDE Schichtausgaben -> lueckenlose Pruefung
cs = 2166136261
for stream in (hidden, logits):
    for q in stream:
        cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---------------------------------------------------------------- C-Header schreiben
def row(v):
    return "{ " + ", ".join(str(x) for x in v) + " }"
def mat(m):
    return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v):
    return "{ " + ", ".join(f"0x{x & 0xFFFFFFFF:08X}" for x in v) + " }"
with open("tflm_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_tflm.py – NICHT von Hand aendern\n")
    f.write("#ifndef TFLM_DATA_H\n#define TFLM_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TFLM_IN {IN_LEN}\n#define TFLM_N1 {N1}\n#define TFLM_N2 {N2}\n")
    f.write(f"#define TFLM_IN_OFF1 {IN_OFF1}\n#define TFLM_IN_OFF2 {IN_OFF2}\n")
    f.write(f"#define TFLM_ZP1 {ZP1}\n#define TFLM_ZP2 {ZP2}\n")
    f.write(f"#define TFLM_ACT_MIN1 {ACT_MIN1}\n#define TFLM_ACT_MAX1 {ACT_MAX1}\n")
    f.write(f"#define TFLM_ACT_MIN2 {ACT_MIN2}\n#define TFLM_ACT_MAX2 {ACT_MAX2}\n")
    f.write(f"static const int8_t  tflm_in[TFLM_IN] = {row(inp)};\n")
    f.write(f"static const int8_t  tflm_w1[TFLM_N1][TFLM_IN] = {mat(W1)};\n")
    f.write(f"static const int32_t tflm_b1[TFLM_N1] = {row(B1)};\n")
    f.write(f"static const int32_t tflm_m1[TFLM_N1] = {hrow(M1)};\n")
    f.write(f"static const int32_t tflm_s1[TFLM_N1] = {row(S1)};\n")
    f.write(f"static const int8_t  tflm_w2[TFLM_N2][TFLM_N1] = {mat(W2)};\n")
    f.write(f"static const int32_t tflm_b2[TFLM_N2] = {row(B2)};\n")
    f.write(f"static const int32_t tflm_m2[TFLM_N2] = {hrow(M2)};\n")
    f.write(f"static const int32_t tflm_s2[TFLM_N2] = {row(S2)};\n")
    f.write("#endif\n")

with open("tflm_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"hidden={hidden}  logits={logits}  argmax=Klasse {cls}  "
      f"checksum=0x{cs:08x}  packed=0x{packed:08x}")
