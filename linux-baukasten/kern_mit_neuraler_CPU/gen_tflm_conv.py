#!/usr/bin/env python3
# gen_tflm_conv.py – TFLite-Micro-OFFLOAD-Co-Sim fuer INT8-CONV_2D (P4b, Software).
# Modelliert tflite::reference_integer_ops::ConvPerChannel: mehrkanalige 2D-Faltung
# ('valid', stride 1) mit ASYMMETRISCHER Eingabe (input_offset != 0), per-channel
# output_multiplier/shift und fused-ReLU-Clamp. Der NPU-Offload (npu_conv_per_channel_
# int8 in npu_tflm.h) faltet input_offset*sum(filter) je Kanal in den effektiven Bias.
# Schreibt:  tflm_conv_data.h  +  tflm_conv_expected.txt (FNV-1a-32 ueber alle Ausgaben).
# Ohne Argument: festes Netz. Mit "SEED <n>": zufaellig -> run_tflm_conv_fuzz.sh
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

# ---- Topologie: Eingang IH x IW x IC, OC Filter FH x FW, stride 1, 'valid' ----
IH, IW, IC = 6, 6, 4
FH, FW, OC = 2, 2, 4
STRIDE = 1
OH, OW = (IH - FH) // STRIDE + 1, (IW - FW) // STRIDE + 1
L = FH * FW * IC                     # Dot-Laenge (MUSS Vielfaches von 4 sein): 2*2*4=16
assert L % 4 == 0, "Dot-Laenge muss Vielfaches von 4 sein"

if len(sys.argv) >= 3 and sys.argv[1] == "SEED":
    rng = random.Random(int(sys.argv[2]))
    img = [rng.randint(-8, 8) for _ in range(IH * IW * IC)]
    wf  = [[rng.randint(-4, 4) for _ in range(L)] for _ in range(OC)]
    bias = [rng.randint(-200, 200) for _ in range(OC)]
    IN_OFF = rng.randint(-10, 10)
    OUT_ZP = rng.randint(-10, 10)
    M0 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(OC)]
    SH = [rng.randint(-4, 2) for _ in range(OC)]
else:
    img = [((i * 7 + 3) % 17) - 8 for i in range(IH * IW * IC)]
    wf  = [[((o * 5 + k) % 9) - 4 for k in range(L)] for o in range(OC)]
    bias = [60, -90, 30, -120]
    IN_OFF = 4                        # asymmetrische Eingabe (ZP = -4)
    OUT_ZP = 2
    M0 = [0x5A827999, 0x6C000000, 0x40000000, 0x72000000]
    SH = [-1, -2, 0, -2]

ACT_MIN = max(-128, OUT_ZP)           # fused ReLU: Untergrenze = out-ZP
ACT_MAX = 127

def in_at(y, x, c):
    return img[(y * IW + x) * IC + c]

def patch(oy, ox):
    p = []
    for fy in range(FH):
        for fx in range(FW):
            for ic in range(IC):
                p.append(in_at(oy*STRIDE + fy, ox*STRIDE + fx, ic))
    return p

# ---- TFLite-Micro ConvPerChannel-Referenz (INT8) + FNV-1a-32 ----
cs = 2166136261
for oc in range(OC):                 # Reihenfolge wie im C-Programm (oc, oy, ox)
    for oy in range(OH):
        for ox in range(OW):
            acc = sum((a + IN_OFF) * b for a, b in zip(patch(oy, ox), wf[oc]))
            acc = wrap32(acc + bias[oc])
            q = max(ACT_MIN, min(ACT_MAX, mbqm(acc, M0[oc], SH[oc]) + OUT_ZP))
            cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF

def row(vals):
    return "{ " + ", ".join(str(v) for v in vals) + " }"
def hrow(vals):
    return "{ " + ", ".join(f"0x{v & 0xFFFFFFFF:08X}" for v in vals) + " }"
with open("tflm_conv_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_tflm_conv.py – NICHT von Hand aendern\n")
    f.write("#ifndef TFLM_CONV_DATA_H\n#define TFLM_CONV_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TCV_IH {IH}\n#define TCV_IW {IW}\n#define TCV_IC {IC}\n")
    f.write(f"#define TCV_FH {FH}\n#define TCV_FW {FW}\n#define TCV_OC {OC}\n")
    f.write(f"#define TCV_STRIDE {STRIDE}\n#define TCV_OH {OH}\n#define TCV_OW {OW}\n#define TCV_L {L}\n")
    f.write(f"#define TCV_IN_OFF {IN_OFF}\n#define TCV_OUT_ZP {OUT_ZP}\n")
    f.write(f"#define TCV_ACT_MIN {ACT_MIN}\n#define TCV_ACT_MAX {ACT_MAX}\n")
    f.write(f"static const int8_t  tcv_in[TCV_IH*TCV_IW*TCV_IC] = {row(img)};\n")
    f.write("static const int8_t  tcv_w[TCV_OC][TCV_L] = {\n")
    for r in wf: f.write("  " + row(r) + ",\n")
    f.write("};\n")
    f.write(f"static const int32_t tcv_bias[TCV_OC]  = {row(bias)};\n")
    f.write(f"static const int32_t tcv_m0[TCV_OC]    = {hrow(M0)};\n")
    f.write(f"static const int32_t tcv_shift[TCV_OC] = {row(SH)};\n")
    f.write("#endif\n")

with open("tflm_conv_expected.txt", "w") as f:
    f.write(f"{cs:08x}\n")

print(f"conv {IH}x{IW}x{IC} *{OC}@{FH}x{FW} s{STRIDE} -> {OH}x{OW}x{OC} "
      f"({OH*OW*OC} Ausgaben, in_off={IN_OFF})  checksum=0x{cs:08x}")
