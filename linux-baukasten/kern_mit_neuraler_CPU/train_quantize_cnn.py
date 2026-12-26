#!/usr/bin/env python3
# train_quantize_cnn.py – ein ECHT TRAINIERTES CNN fuer den NPU-Offload (P4b), OHNE
# TensorFlow. Trainiert per numpy-SGD ein winziges Faltungsnetz auf lernbaren 8x8-
# "Bildern" (4 Klassen), quantisiert es post-training exakt nach TFLite-Regel und
# schreibt das Format, das tflm_cnn_test.c/npu_tflm.h erwarten (tflm_cnn_data.h +
# tflm_cnn_expected.txt). Das GELERNTE Netz laeuft dann Conv->ReLU->Pool->Conv->ReLU->
# FC->Argmax ueber die Offload-Operatoren durch den echten Kern; der Co-Sim prueft HW
# == Integer-Referenz bit-genau. Meldet float- vs. INT8-Testgenauigkeit.
#   8x8x1 -> Conv1 2x2x4 +ReLU -> 7x7x4 -> MaxPool2x2 -> 3x3x4
#         -> Conv2 2x2x4 +ReLU -> 2x2x4 -> Flatten16 -> FC 16->4
# Ohne Argument: fester Seed. Mit "SEED <n>": anderer Seed -> Fuzz.
import sys, math
import numpy as np

# ---- gemmlowp/TFLite-Integer-Referenz (Python-int, exakt wie HW) ----
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x
def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    ov = (a == b == -(1 << 31)); ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30)); s = ab + nudge
    d = (s // (1 << 31)) if s >= 0 else -((-s) // (1 << 31))
    return (1 << 31) - 1 if ov else wrap32(d)
def rdbpot(v, e):
    v = wrap32(v)
    if e == 0: return v
    mask = (1 << e) - 1; rem = v & mask
    thr = (mask >> 1) + (1 if v < 0 else 0)
    return (v >> e) + (1 if rem > thr else 0)
def mbqm(x, m0, s):
    x = wrap32(x); L = s if s > 0 else 0; R = 0 if s > 0 else -s
    return rdbpot(srdhm(wrap32(x << L), m0), R)

def quantize_multiplier(real):
    if real <= 0: return 0, 0
    m, e = math.frexp(real); q = int(round(m * (1 << 31)))
    if q == (1 << 31): q >>= 1; e += 1
    return q, e
def act_qparams(mn, mx):
    mn = min(mn, 0.0); mx = max(mx, 0.0)
    scale = (mx - mn) / 255.0 or 1e-9
    zp = int(np.clip(round(-128.0 - mn / scale), -128, 127))
    return scale, zp
def wq_pc(W):                                    # (OC, L) -> per-channel symmetric int8
    s = np.abs(W).max(1) / 127.0; s[s == 0] = 1e-9
    q = np.clip(np.round(W / s[:, None]), -127, 127).astype(int)
    return q, s

# ---------------------------------------------------------------- Geometrie
IH, IW, IC = 8, 8, 1
C1F, C1O = 2, 4
C2F, C2O = 2, 4
NCLS = 4
C1H, C1W = IH - C1F + 1, IW - C1F + 1             # 7
PH, PW = C1H // 2, C1W // 2                       # 3
C2H, C2W = PH - C2F + 1, PW - C2F + 1             # 2
FLAT = C2H * C2W * C2O                            # 16
L1 = C1F * C1F * IC                               # 4
L2 = C2F * C2F * C2O                              # 16

# ---------------------------------------------------------------- lernbarer Datensatz
seed = int(sys.argv[2]) if len(sys.argv) >= 3 and sys.argv[1] == "SEED" else 0
rng = np.random.default_rng(seed)
templates = rng.normal(0, 1.0, (NCLS, IH, IW))    # je Klasse ein 8x8-Muster
def make(n):
    y = rng.integers(0, NCLS, n)
    X = templates[y] + rng.normal(0, 0.5, (n, IH, IW))
    return X, y
Xtr, ytr = make(1600); Xte, yte = make(500); Xcal, _ = make(300)

# ---------------------------------------------------------------- float-Modell (numpy)
def xavier(shape, fan_in):
    return rng.normal(0, math.sqrt(1.0 / fan_in), shape)
W1 = xavier((C1O, L1), L1); b1 = np.zeros(C1O)
W2 = xavier((C2O, L2), L2); b2 = np.zeros(C2O)
WF = xavier((NCLS, FLAT), FLAT); bF = np.zeros(NCLS)

def im2col(x, F, stride=1):                        # x:(H,W,C) -> (OH*OW, F*F*C) (fy,fx,ic)
    H, W, C = x.shape; OH, OW = (H - F)//stride + 1, (W - F)//stride + 1
    cols = np.empty((OH * OW, F * F * C))
    r = 0
    for oy in range(OH):
        for ox in range(OW):
            cols[r] = x[oy*stride:oy*stride+F, ox*stride:ox*stride+F, :].reshape(-1); r += 1
    return cols, OH, OW

def conv_fwd(x, W, b, OC, F):                      # x:(H,W,C) -> (OH,OW,OC), + cache
    cols, OH, OW = im2col(x, F)                    # (OH*OW, L)
    out = cols @ W.T + b                           # (OH*OW, OC)
    return out.reshape(OH, OW, OC), (cols, OH, OW)

def maxpool_fwd(x, p=2):                            # x:(H,W,C) -> (H/p,W/p,C) + argmax
    H, W, C = x.shape; OH, OW = H//p, W//p
    out = np.empty((OH, OW, C)); idx = np.empty((OH, OW, C, 2), dtype=int)
    for c in range(C):
        for oy in range(OH):
            for ox in range(OW):
                win = x[oy*p:oy*p+p, ox*p:ox*p+p, c]
                a = np.unravel_index(np.argmax(win), win.shape)
                out[oy, ox, c] = win[a]; idx[oy, ox, c] = (oy*p + a[0], ox*p + a[1])
    return out, idx

def forward(x):                                    # x:(IH,IW,IC)
    z1, c1cache = conv_fwd(x, W1, b1, C1O, C1F); a1 = np.maximum(0, z1)
    p1, pidx = maxpool_fwd(a1, 2)
    z2, c2cache = conv_fwd(p1, W2, b2, C2O, C2F); a2 = np.maximum(0, z2)
    flat = a2.reshape(-1)
    logit = WF @ flat + bF
    return logit, (x, z1, a1, c1cache, p1, pidx, z2, a2, c2cache, flat)

def predict_batch(X):
    return np.array([forward(X[i].reshape(IH, IW, IC))[0] for i in range(len(X))])

# ---- Training: SGD mit Backprop (kleine Batches) ----
lr = 0.05
for ep in range(40):
    order = rng.permutation(len(Xtr))
    for bi in range(0, len(Xtr), 32):
        idxb = order[bi:bi+32]
        gW1 = np.zeros_like(W1); gb1 = np.zeros_like(b1)
        gW2 = np.zeros_like(W2); gb2 = np.zeros_like(b2)
        gWF = np.zeros_like(WF); gbF = np.zeros_like(bF)
        for i in idxb:
            x = Xtr[i].reshape(IH, IW, IC); y = ytr[i]
            logit, cache = forward(x)
            (x0, z1, a1, (cols1, OH1, OW1), p1, pidx, z2, a2, (cols2, OH2, OW2), flat) = cache
            e = np.exp(logit - logit.max()); p = e / e.sum()
            dlogit = p; dlogit[y] -= 1
            gWF += np.outer(dlogit, flat); gbF += dlogit
            dflat = WF.T @ dlogit
            da2 = dflat.reshape(C2H, C2W, C2O)
            dz2 = da2 * (z2 > 0)
            # conv2 backward
            dcols2 = dz2.reshape(OH2 * OW2, C2O) @ W2          # (OH2*OW2, L2)
            gW2 += dz2.reshape(OH2 * OW2, C2O).T @ cols2
            gb2 += dz2.reshape(OH2 * OW2, C2O).sum(0)
            # col2 -> dp1 (scatter)
            dp1 = np.zeros((PH, PW, C1O))
            r = 0
            for oy in range(OH2):
                for ox in range(OW2):
                    dp1[oy:oy+C2F, ox:ox+C2F, :] += dcols2[r].reshape(C2F, C2F, C1O); r += 1
            # maxpool backward
            da1 = np.zeros((C1H, C1W, C1O))
            for c in range(C1O):
                for oy in range(PH):
                    for ox in range(PW):
                        yy, xx = pidx[oy, ox, c]; da1[yy, xx, c] += dp1[oy, ox, c]
            dz1 = da1 * (z1 > 0)
            gW1 += dz1.reshape(OH1 * OW1, C1O).T @ cols1
            gb1 += dz1.reshape(OH1 * OW1, C1O).sum(0)
        n = len(idxb)
        WF -= lr * gWF / n; bF -= lr * gbF / n
        W2 -= lr * gW2 / n; b2 -= lr * gb2 / n
        W1 -= lr * gW1 / n; b1 -= lr * gb1 / n
facc = float((predict_batch(Xte).argmax(1) == yte).mean())

# ---------------------------------------------------------------- Post-Training-Quant
sin, zin = act_qparams(Xcal.min(), Xcal.max())
# Kalibrierung der Zwischen-Aktivierungen
a1s = []; a2s = []; lts = []
for i in range(len(Xcal)):
    lo, ca = forward(Xcal[i].reshape(IH, IW, IC))
    a1s.append(ca[2]); a2s.append(ca[7]); lts.append(lo)
sc1, zp1 = act_qparams(min(a.min() for a in a1s), max(a.max() for a in a1s))
sc2, zp2 = act_qparams(min(a.min() for a in a2s), max(a.max() for a in a2s))
sco, zpf = act_qparams(min(l.min() for l in lts), max(l.max() for l in lts))
qW1, sW1 = wq_pc(W1); qW2, sW2 = wq_pc(W2); qWF, sWF = wq_pc(WF)
def layer_q(sin_, sw, bias, sout):
    M = []; S = []; qb = []
    for oc in range(len(sw)):
        m0, s = quantize_multiplier(sin_ * sw[oc] / sout); M.append(m0); S.append(s)
        qb.append(int(round(bias[oc] / (sin_ * sw[oc]))))
    return M, S, qb
M1, S1, qb1 = layer_q(sin, sW1, b1, sc1)
M2, S2, qb2 = layer_q(sc1, sW2, b2, sc2)
MF, SF, qbF = layer_q(sc2, sWF, bF, sco)
A1MIN = max(-128, zp1); A2MIN = max(-128, zp2)

# ---- INT8-Inferenz (Integer-Referenz = exakt wie tflm_cnn_test.c) ----
def q_img(x):
    return [int(np.clip(round(v / sin) + zin, -128, 127)) for v in x.reshape(-1)]
def pool_int(inp, IHh, IWw, C, p=2):
    OH, OW = IHh//p, IWw//p; out = [0]*(OH*OW*C)
    for c in range(C):
        for oy in range(OH):
            for ox in range(OW):
                m = -128
                for dy in range(p):
                    for dx in range(p):
                        v = inp[((oy*p+dy)*IWw + (ox*p+dx))*C + c]
                        if v > m: m = v
                out[(oy*OW+ox)*C+c] = m
    return out, OH, OW
def fc_int(inp, W, O, in_off, M, S, zp, amin, amax, qb):
    out = []
    for o in range(O):
        acc = sum((inp[k] + in_off)*W[o][k] for k in range(len(inp)))
        acc = wrap32(acc + qb[o]); out.append(max(amin, min(amax, mbqm(acc, M[o], S[o]) + zp)))
    return out
def conv_int(inp, IHh, IWw, ICc, W, OC, F, in_off, M, S, zp, amin, amax, qb):
    OH, OW = IHh - F + 1, IWw - F + 1; out = [0]*(OH*OW*OC)
    for oc in range(OC):
        for oy in range(OH):
            for ox in range(OW):
                acc = 0; k = 0
                for fy in range(F):
                    for fx in range(F):
                        for ic in range(ICc):
                            acc += (inp[((oy+fy)*IWw + (ox+fx))*ICc + ic] + in_off) * W[oc][k]; k += 1
                acc = wrap32(acc + qb[oc])
                out[(oy*OW+ox)*OC+oc] = max(amin, min(amax, mbqm(acc, M[oc], S[oc]) + zp))
    return out, OH, OW
def infer(x):
    qin = q_img(x)
    c1, h1, w1 = conv_int(qin, IH, IW, IC, qW1.tolist(), C1O, C1F, -zin, M1, S1, zp1, A1MIN, 127, qb1)
    pl, hp, wp = pool_int(c1, h1, w1, C1O, 2)
    c2, h2, w2 = conv_int(pl, hp, wp, C1O, qW2.tolist(), C2O, C2F, -zp1, M2, S2, zp2, A2MIN, 127, qb2)
    lg = fc_int(c2, qWF.tolist(), NCLS, -zp2, MF, SF, zpf, -128, 127, qbF)
    return qin, c1, pl, c2, lg, max(range(NCLS), key=lambda i: lg[i])

iacc = float(np.mean([infer(Xte[i])[5] == yte[i] for i in range(len(yte))]))

sample = Xte[0]
qin, c1, pl, c2, lg, cls = infer(sample)
cs = 2166136261
for stream in (c1, pl, c2, lg):
    for q in stream: cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---------------------------------------------------------------- tflm_cnn_data.h
def row(v): return "{ " + ", ".join(str(int(x)) for x in v) + " }"
def mat(m): return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v): return "{ " + ", ".join(f"0x{int(x) & 0xFFFFFFFF:08X}" for x in v) + " }"
with open("tflm_cnn_data.h", "w") as f:
    f.write("// automatisch erzeugt von train_quantize_cnn.py (ECHT TRAINIERT + PTQ) – NICHT aendern\n")
    f.write("#ifndef TFLM_CNN_DATA_H\n#define TFLM_CNN_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TCN_IH {IH}\n#define TCN_IW {IW}\n#define TCN_IC {IC}\n")
    f.write(f"#define TCN_C1F {C1F}\n#define TCN_C1O {C1O}\n#define TCN_P 2\n")
    f.write(f"#define TCN_C2F {C2F}\n#define TCN_C2O {C2O}\n#define TCN_NCLS {NCLS}\n")
    f.write(f"#define TCN_C1H {C1H}\n#define TCN_C1W {C1W}\n#define TCN_PH {PH}\n#define TCN_PW {PW}\n")
    f.write(f"#define TCN_C2H {C2H}\n#define TCN_C2W {C2W}\n#define TCN_FLAT {FLAT}\n")
    f.write(f"#define TCN_L1 {L1}\n#define TCN_L2 {L2}\n")
    f.write(f"#define TCN_IN_OFF {-zin}\n#define TCN_ZP1 {zp1}\n#define TCN_ZP2 {zp2}\n#define TCN_ZPF {zpf}\n")
    f.write(f"#define TCN_A1MIN {A1MIN}\n#define TCN_A2MIN {A2MIN}\n")
    f.write(f"static const int8_t  tcn_in[TCN_IH*TCN_IW*TCN_IC] = {row(qin)};\n")
    f.write(f"static const int8_t  tcn_w1[TCN_C1O][TCN_L1] = {mat(qW1.tolist())};\n")
    f.write(f"static const int32_t tcn_b1[TCN_C1O] = {row(qb1)};\n")
    f.write(f"static const int32_t tcn_m1[TCN_C1O] = {hrow(M1)};\n")
    f.write(f"static const int32_t tcn_s1[TCN_C1O] = {row(S1)};\n")
    f.write(f"static const int8_t  tcn_w2[TCN_C2O][TCN_L2] = {mat(qW2.tolist())};\n")
    f.write(f"static const int32_t tcn_b2[TCN_C2O] = {row(qb2)};\n")
    f.write(f"static const int32_t tcn_m2[TCN_C2O] = {hrow(M2)};\n")
    f.write(f"static const int32_t tcn_s2[TCN_C2O] = {row(S2)};\n")
    f.write(f"static const int8_t  tcn_wf[TCN_NCLS][TCN_FLAT] = {mat(qWF.tolist())};\n")
    f.write(f"static const int32_t tcn_bf[TCN_NCLS] = {row(qbF)};\n")
    f.write(f"static const int32_t tcn_mf[TCN_NCLS] = {hrow(MF)};\n")
    f.write(f"static const int32_t tcn_sf[TCN_NCLS] = {row(SF)};\n")
    f.write("#endif\n")
with open("tflm_cnn_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"CNN trainiert: float-Acc={facc:.3f}  INT8-Acc={iacc:.3f}  (Verlust {100*(facc-iacc):+.1f} pp)  "
      f"Testbild -> Klasse {cls}  packed=0x{packed:08x}")
