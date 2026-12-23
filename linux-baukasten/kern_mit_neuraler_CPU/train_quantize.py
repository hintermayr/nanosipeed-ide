#!/usr/bin/env python3
# train_quantize.py – ein ECHT TRAINIERTES Modell fuer den NPU-Offload (P4b), OHNE
# TensorFlow: trainiert einen kleinen Klassifikator (16 -> 8 ReLU -> 4) per numpy-SGD,
# quantisiert ihn post-training (Post-Training-Quantization) bit-genau nach der
# TFLite-Regel (asymmetrische Aktivierungen, per-channel symmetrische Gewichte,
# MultiplyByQuantizedMultiplier via frexp) und schreibt GENAU das Format, das
# tflm_test.c/npu_tflm.h erwarten:
#   tflm_data.h       – quantisiertes Modell + EIN Testbild
#   tflm_expected.txt – Integer-Inferenz des Testbilds ((klasse<<28)|FNV ueber Schichten)
# So laeuft dasselbe gelernte Modell ueber npu_fully_connected_int8() durch den echten
# Pipeline-Kern; der Co-Sim prueft HW == Integer-Referenz bit-genau. Zusaetzlich meldet
# das Skript float- vs. INT8-Testgenauigkeit (die ML-Qualitaet der PTQ).
#
# Datensatz: synthetische, aber ECHT LERNBARE Gauss-Cluster (kein Download noetig).
# Ohne Argument: fester Seed. Mit "SEED <n>": anderer Seed -> run_tflm_trained_fuzz.sh
import sys, math
import numpy as np

# ---- gemmlowp/TFLite-Integer-Referenz (Python-int, exakt wie HW/gen_tflm.py) ----
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x
def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    d = (s // (1 << 31)) if s >= 0 else -((-s) // (1 << 31))
    return (1 << 31) - 1 if overflow else wrap32(d)
def rdbpot(v, e):
    v = wrap32(v)
    if e == 0: return v
    mask = (1 << e) - 1; rem = v & mask
    thr = (mask >> 1) + (1 if v < 0 else 0)
    return (v >> e) + (1 if rem > thr else 0)
def mbqm(x, m0, shift):
    x = wrap32(x); left = shift if shift > 0 else 0; right = 0 if shift > 0 else -shift
    return rdbpot(srdhm(wrap32(x << left), m0), right)
def fc_int(inp, in_off, W, qb, M, S, out_zp, amin, amax):
    out = []
    for oc in range(len(W)):
        acc = sum((inp[d] + in_off) * W[oc][d] for d in range(len(inp)))
        acc = wrap32(acc + qb[oc])
        out.append(max(amin, min(amax, mbqm(acc, M[oc], S[oc]) + out_zp)))
    return out

# ---- TFLite-Quantisierungs-Helfer ----
def quantize_multiplier(real):
    # real in (0, ~2) -> (M0 in [2^30,2^31), signed shift); mbqm: shift>0 = links
    if real <= 0: return 0, 0
    m, e = math.frexp(real)                 # real = m * 2^e, m in [0.5, 1)
    q = int(round(m * (1 << 31)))
    if q == (1 << 31): q >>= 1; e += 1
    return q, e
def act_qparams(mn, mx):                    # asymmetrische INT8-Quant eines Tensors
    mn = min(mn, 0.0); mx = max(mx, 0.0)
    scale = (mx - mn) / 255.0 or 1e-9
    zp = int(np.clip(round(-128.0 - mn / scale), -128, 127))
    return scale, zp
def wq_per_channel(W):                      # symmetrische per-channel INT8-Gewichte
    s = np.abs(W).max(1) / 127.0; s[s == 0] = 1e-9
    q = np.clip(np.round(W / s[:, None]), -127, 127).astype(int)
    return q, s

# ---------------------------------------------------------------- Setup
seed = int(sys.argv[2]) if len(sys.argv) >= 3 and sys.argv[1] == "SEED" else 0
rng = np.random.default_rng(seed)
D, H, K = 16, 8, 4
means = rng.normal(0, 1.6, (K, D))
def make(n):
    y = rng.integers(0, K, n)
    X = means[y] + rng.normal(0, 0.6, (n, D))
    return X, y
Xtr, ytr = make(3000); Xte, yte = make(800); Xcal, _ = make(400)

# ---------------------------------------------------------------- Training (float, SGD)
W1 = rng.normal(0, 0.3, (H, D)); b1 = np.zeros(H)
W2 = rng.normal(0, 0.3, (K, H)); b2 = np.zeros(K)
def fwd(X):
    h = np.maximum(0.0, X @ W1.T + b1)
    return h, h @ W2.T + b2
lr = 0.1
for _ in range(600):
    h, logit = fwd(Xtr)
    z = logit - logit.max(1, keepdims=True); e = np.exp(z); p = e / e.sum(1, keepdims=True)
    g = p; g[np.arange(len(ytr)), ytr] -= 1; g /= len(ytr)
    dW2 = g.T @ h; db2 = g.sum(0)
    dh = g @ W2; dh[h <= 0] = 0
    dW1 = dh.T @ Xtr; db1 = dh.sum(0)
    W2 -= lr * dW2; b2 -= lr * db2; W1 -= lr * dW1; b1 -= lr * db1
_, lt = fwd(Xte); facc = float((lt.argmax(1) == yte).mean())

# ---------------------------------------------------------------- Post-Training-Quant
sin, zin = act_qparams(Xcal.min(), Xcal.max())
hcal, lcal = fwd(Xcal)
sh, zh = act_qparams(hcal.min(), hcal.max())
so, zo = act_qparams(lcal.min(), lcal.max())
qW1, sW1 = wq_per_channel(W1); qW2, sW2 = wq_per_channel(W2)
M1, S1, qb1 = [], [], []
for oc in range(H):
    m0, s = quantize_multiplier(sin * sW1[oc] / sh); M1.append(m0); S1.append(s)
    qb1.append(int(round(b1[oc] / (sin * sW1[oc]))))
M2, S2, qb2 = [], [], []
for oc in range(K):
    m0, s = quantize_multiplier(sh * sW2[oc] / so); M2.append(m0); S2.append(s)
    qb2.append(int(round(b2[oc] / (sh * sW2[oc]))))
IN_OFF1, IN_OFF2 = -zin, -zh
A1MIN, A1MAX = max(-128, zh), 127            # fused ReLU
A2MIN, A2MAX = -128, 127

def quantize_input(x):
    return [int(np.clip(round(v / sin) + zin, -128, 127)) for v in x]

# ---- INT8-Inferenz (reine Integer-Referenz = exakt das, was die HW rechnet) ----
def infer_int(x):
    qin = quantize_input(x)
    hq = fc_int(qin, IN_OFF1, qW1.tolist(), qb1, M1, S1, zh, A1MIN, A1MAX)
    lq = fc_int(hq, IN_OFF2, qW2.tolist(), qb2, M2, S2, zo, A2MIN, A2MAX)
    return qin, hq, lq, max(range(K), key=lambda i: lq[i])

iacc = float(np.mean([infer_int(Xte[i])[3] == yte[i] for i in range(len(yte))]))

# ---- Ein Testbild exportieren (dasselbe, das tflm_test.c klassifiziert) ----
sample = Xte[0]
qin, hq, lq, cls = infer_int(sample)
cs = 2166136261
for stream in (hq, lq):
    for q in stream:
        cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---------------------------------------------------------------- tflm_data.h schreiben
def row(v): return "{ " + ", ".join(str(int(x)) for x in v) + " }"
def mat(m): return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v): return "{ " + ", ".join(f"0x{int(x) & 0xFFFFFFFF:08X}" for x in v) + " }"
with open("tflm_data.h", "w") as f:
    f.write("// automatisch erzeugt von train_quantize.py (ECHT TRAINIERT + PTQ) – NICHT aendern\n")
    f.write("#ifndef TFLM_DATA_H\n#define TFLM_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TFLM_IN {D}\n#define TFLM_N1 {H}\n#define TFLM_N2 {K}\n")
    f.write(f"#define TFLM_IN_OFF1 {IN_OFF1}\n#define TFLM_IN_OFF2 {IN_OFF2}\n")
    f.write(f"#define TFLM_ZP1 {zh}\n#define TFLM_ZP2 {zo}\n")
    f.write(f"#define TFLM_ACT_MIN1 {A1MIN}\n#define TFLM_ACT_MAX1 {A1MAX}\n")
    f.write(f"#define TFLM_ACT_MIN2 {A2MIN}\n#define TFLM_ACT_MAX2 {A2MAX}\n")
    f.write(f"static const int8_t  tflm_in[TFLM_IN] = {row(qin)};\n")
    f.write(f"static const int8_t  tflm_w1[TFLM_N1][TFLM_IN] = {mat(qW1.tolist())};\n")
    f.write(f"static const int32_t tflm_b1[TFLM_N1] = {row(qb1)};\n")
    f.write(f"static const int32_t tflm_m1[TFLM_N1] = {hrow(M1)};\n")
    f.write(f"static const int32_t tflm_s1[TFLM_N1] = {row(S1)};\n")
    f.write(f"static const int8_t  tflm_w2[TFLM_N2][TFLM_N1] = {mat(qW2.tolist())};\n")
    f.write(f"static const int32_t tflm_b2[TFLM_N2] = {row(qb2)};\n")
    f.write(f"static const int32_t tflm_m2[TFLM_N2] = {hrow(M2)};\n")
    f.write(f"static const int32_t tflm_s2[TFLM_N2] = {row(S2)};\n")
    f.write("#endif\n")
with open("tflm_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"trainiert: float-Acc={facc:.3f}  INT8-Acc={iacc:.3f}  (Verlust {100*(facc-iacc):+.1f} pp)  "
      f"Testbild -> Klasse {cls}  packed=0x{packed:08x}")
