#!/usr/bin/env python3
# gen_conv.py – EINE Quelle fuer die Conv-Co-Simulation: definiert eine kleine INT8-
# 2D-Faltung (mehrkanalig, 'valid', stride 1) mit TFLite/gemmlowp-Requantisierung PRO
# Ausgabekanal und schreibt:
#   conv_data.h       – C-Arrays (Eingang HWC, vorab geflachte Filter) + Quant-Parameter
#   conv_expected.txt – FNV-1a-32-Pruefsumme ueber alle Ausgabe-INT8 (hex)
# Eine Faltung = viele Punktprodukte ueber im2col-Patches -> genau das, was npu_cell()
# schon kann. So wird gezeigt, dass die NPU die DOMINANTE Operation echter CNNs
# (MNIST, Keyword-Spotting) traegt, ohne HW-Aenderung – nur per Treiber-Orchestrierung.
#
# Ohne Argument: festes Netz. Mit "SEED <n>": zufaelliges (seeded) Netz -> run_conv_fuzz.sh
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

def requant(acc, bias, m0, shift, out_zp):
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + out_zp))

# ---- Topologie: Eingang IH x IW x IC, OC Filter FH x FW, stride 1, 'valid' ----
IH, IW, IC = 5, 5, 2
FH, FW, OC = 2, 2, 2
OH, OW = IH - FH + 1, IW - FW + 1
L = FH * FW * IC                     # Punktprodukt-Laenge (MUSS Vielfaches von 4 sein)
assert L % 4 == 0, "Dot-Laenge muss Vielfaches von 4 sein (NPU packt 4 INT8/Wort)"

if len(sys.argv) >= 3 and sys.argv[1] == "SEED":
    rng = random.Random(int(sys.argv[2]))
    img = [rng.randint(-8, 8) for _ in range(IH * IW * IC)]            # HWC
    # Filter flach in Reihenfolge (fy,fx,ic) je Ausgabekanal
    wf  = [[rng.randint(-4, 4) for _ in range(L)] for _ in range(OC)]
    bias = [rng.randint(-200, 200) for _ in range(OC)]
    M0 = [rng.randint(1 << 30, (1 << 31) - 1) for _ in range(OC)]
    SH = [rng.randint(-4, 2) for _ in range(OC)]
    ZP = [rng.randint(-10, 10) for _ in range(OC)]
else:
    img = [((i * 7 + 3) % 17) - 8 for i in range(IH * IW * IC)]        # deterministisch
    wf  = [[((o * 5 + k) % 9) - 4 for k in range(L)] for o in range(OC)]
    bias = [50, -80]
    M0 = [0x5A827999, 0x6C000000]
    SH = [-1, -2]
    ZP = [3, -4]

def in_at(y, x, c):
    return img[(y * IW + x) * IC + c]

# ---- Referenz-Faltung (INT8) + FNV-1a-32-Pruefsumme ----
def patch(oy, ox):
    p = []
    for fy in range(FH):
        for fx in range(FW):
            for ic in range(IC):
                p.append(in_at(oy + fy, ox + fx, ic))
    return p

cs = 2166136261
for oc in range(OC):                 # Reihenfolge MUSS exakt der im C-Programm gleichen
    for oy in range(OH):
        for ox in range(OW):
            acc = sum(a * b for a, b in zip(patch(oy, ox), wf[oc]))
            q = requant(acc, bias[oc], M0[oc], SH[oc], ZP[oc])
            cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF

def row(vals):
    return "{ " + ", ".join(str(v) for v in vals) + " }"
with open("conv_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_conv.py – NICHT von Hand aendern\n")
    f.write("#ifndef CONV_DATA_H\n#define CONV_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define CONV_IH {IH}\n#define CONV_IW {IW}\n#define CONV_IC {IC}\n")
    f.write(f"#define CONV_FH {FH}\n#define CONV_FW {FW}\n#define CONV_OC {OC}\n")
    f.write(f"#define CONV_OH {OH}\n#define CONV_OW {OW}\n#define CONV_L {L}\n")
    f.write(f"static const int8_t  conv_in[CONV_IH*CONV_IW*CONV_IC] = {row(img)};\n")
    f.write("static const int8_t  conv_w[CONV_OC][CONV_L] = {\n")
    for r in wf: f.write("  " + row(r) + ",\n")
    f.write("};\n")
    f.write(f"static const int32_t conv_bias[CONV_OC] = {row(bias)};\n")
    f.write(f"static const int32_t conv_m0[CONV_OC]   = {row([m & 0xFFFFFFFF for m in M0])};\n")
    f.write(f"static const int32_t conv_shift[CONV_OC] = {row(SH)};\n")
    f.write(f"static const int32_t conv_zp[CONV_OC]    = {row(ZP)};\n")
    f.write("#endif\n")

with open("conv_expected.txt", "w") as f:
    f.write(f"{cs:08x}\n")

print(f"conv {IH}x{IW}x{IC} *{OC}@{FH}x{FW} -> {OH}x{OW}x{OC} ({OH*OW*OC} Ausgaben)  checksum=0x{cs:08x}")
