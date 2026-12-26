#!/usr/bin/env python3
# gen_tflm_cnn_real.py – wie gen_tflm_cnn.py, aber das CNN stammt aus einem ECHTEN
# TensorFlow/Keras-Training + TFLite-Full-Integer-Quantisierung (.tflite).
# Schliesst die CNN-Haelfte der letzten Luecke: ein echtes TF-CNN-.tflite laeuft
# Operator fuer Operator (Conv/MaxPool/Conv/FC) ueber den NPU-Offload (npu_tflm.h)
# bit-genau durch den echten Pipeline-Kern.
#
# Topologie (identisch zu gen_tflm_cnn.py, damit tflm_cnn_test.c unveraendert passt):
#   8x8x1 -> Conv1 2x2x4 (valid) +ReLU -> 7x7x4 -> MaxPool 2x2 -> 3x3x4
#         -> Conv2 2x2x4 (valid) +ReLU -> 2x2x4 -> Flatten(16) -> FC 16->4 -> Argmax
#
# Braucht TensorFlow (CPU reicht):  ~/tf-venv/bin/python gen_tflm_cnn_real.py
# Mit "SEED <n>": anderes Zufallsmodell (fuer Fuzz).
import sys, math
import numpy as np
import tensorflow as tf

# ---------------- Geometrie (fix, = gen_tflm_cnn.py) ----------------
I_H, I_W, I_C = 8, 8, 1
C1_F, C1_O = 2, 4
P = 2
C2_F, C2_O = 2, 4
N_CLS = 4
C1_H, C1_W = I_H - C1_F + 1, I_W - C1_F + 1
P_H,  P_W  = C1_H // P, C1_W // P
C2_H, C2_W = P_H - C2_F + 1, P_W - C2_F + 1
FLAT = C2_H * C2_W * C2_O
L1 = C1_F * C1_F * I_C
L2 = C2_F * C2_F * C2_O
SEED = int(sys.argv[2]) if len(sys.argv) >= 3 and sys.argv[1] == "SEED" else 0

# ---------------- gemmlowp/TFLite-Integer-Referenz (= gen_tflm_cnn.py) ----------------
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x
def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge; D = 1 << 31
    d = (s // D) if s >= 0 else -((-s) // D)
    return (1 << 31) - 1 if overflow else wrap32(d)
def rdbpot(v, e):
    v = wrap32(v)
    if e == 0: return v
    mask = (1 << e) - 1; rem = v & mask
    thr = (mask >> 1) + (1 if v < 0 else 0)
    return (v >> e) + (1 if rem > thr else 0)
def mbqm(x, m0, shift):
    x = wrap32(x)
    left = shift if shift > 0 else 0
    right = 0 if shift > 0 else -shift
    return rdbpot(srdhm(wrap32(x << left), m0), right)
def quantize_multiplier(m):
    if m == 0.0: return 0, 0
    frac, shift = math.frexp(m)
    q = int(round(frac * (1 << 31)))
    if q == (1 << 31): q //= 2; shift += 1
    if shift < -31: return 0, 0
    return q, shift

def conv_tflm(inp, IH, IW, IC, W, B, O, F, in_off, M, S, zp, act):
    OH, OW = IH - F + 1, IW - F + 1
    out = [0] * (OH * OW * O); amin, amax = act
    for oc in range(O):
        for oy in range(OH):
            for ox in range(OW):
                acc = 0; k = 0
                for fy in range(F):
                    for fx in range(F):
                        for ic in range(IC):
                            acc += (inp[((oy + fy) * IW + (ox + fx)) * IC + ic] + in_off) * W[oc][k]; k += 1
                acc = wrap32(acc + B[oc])
                out[(oy * OW + ox) * O + oc] = max(amin, min(amax, mbqm(acc, M[oc], S[oc]) + zp))
    return out, OH, OW, O
def maxpool(inp, IH, IW, C, p):
    OH, OW = IH // p, IW // p; out = [0] * (OH * OW * C)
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
    amin, amax = act; res = []
    for o in range(O):
        acc = sum((inp[k] + in_off) * W[o][k] for k in range(len(inp)))
        acc = wrap32(acc + B[o])
        res.append(max(amin, min(amax, mbqm(acc, M[o], S[o]) + zp)))
    return res

# ---------------- 1) echtes Keras-CNN bauen + trainieren ----------------
rng = np.random.default_rng(SEED); tf.random.set_seed(SEED)
Xtr = rng.uniform(-1.0, 1.0, (640, I_H, I_W, I_C)).astype(np.float32)
# lernbares Label: argmax einer festen Zufalls-2x2-Faltung + Summe
kt = rng.normal(0, 1, (2, 2, 1, N_CLS)).astype(np.float32)
feat = np.stack([ (Xtr[:, :7, :7, 0] * 0 + Xtr[:, i:i+7, j:j+7, 0]).sum(axis=(1,2))
                  for i in range(1) for j in range(1)], axis=1)  # dummy, ersetzt unten
# einfaches, aber nichttriviales Label aus einer Referenz-Faltung
ref = tf.nn.conv2d(Xtr, kt, strides=1, padding="VALID").numpy()  # (640,7,7,N_CLS)
ytr = ref.sum(axis=(1, 2)).argmax(axis=1).astype(np.int32)

model = tf.keras.Sequential([
    tf.keras.layers.Input((I_H, I_W, I_C)),
    tf.keras.layers.Conv2D(C1_O, (C1_F, C1_F), padding="valid", activation="relu"),
    tf.keras.layers.MaxPooling2D((P, P)),
    tf.keras.layers.Conv2D(C2_O, (C2_F, C2_F), padding="valid", activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(N_CLS),
])
model.compile(optimizer="adam",
              loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
              metrics=["accuracy"])
model.fit(Xtr, ytr, epochs=25, batch_size=64, verbose=0)

# ---------------- 2) Full-Integer-INT8-Quantisierung ----------------
def rep():
    for i in range(160):
        yield [Xtr[i:i + 1]]
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type = tf.int8
conv.inference_output_type = tf.int8
tflite_model = conv.convert()
open("model_cnn_real.tflite", "wb").write(tflite_model)

# ---------------- 3) Parameter aus dem .tflite ziehen ----------------
interp = tf.lite.Interpreter(model_content=tflite_model)
interp.allocate_tensors()
tdet = {t["index"]: t for t in interp.get_tensor_details()}
ops = interp._get_ops_details()
convs = [o for o in ops if o["op_name"] == "CONV_2D"]
fcs = [o for o in ops if o["op_name"] == "FULLY_CONNECTED"]
assert len(convs) == 2 and len(fcs) == 1, f"Topologie unerwartet: {[o['op_name'] for o in ops]}"

def q(idx):
    qp = tdet[idx]["quantization_parameters"]
    return qp["scales"], qp["zero_points"]

def conv_params(op):
    a_in, w_t, b_t = op["inputs"][0], op["inputs"][1], op["inputs"][2]
    a_out = op["outputs"][0]
    W = interp.get_tensor(w_t)            # [O,H,W,IC] int8
    O = W.shape[0]
    Wk = [W[oc].reshape(-1).astype(int).tolist() for oc in range(O)]   # k=(fy,fx,ic)
    B = interp.get_tensor(b_t).astype(int).tolist()
    s_in, zp_in = q(a_in); s_w, _ = q(w_t); s_out, zp_out = q(a_out)
    M, S = [], []
    for c in range(O):
        m0, sh = quantize_multiplier(float(s_in[0]) * float(s_w[c]) / float(s_out[0]))
        M.append(m0); S.append(sh)
    return Wk, B, M, S, int(zp_in[0]), int(zp_out[0]), float(s_out[0])

def fc_params(op):
    a_in, w_t, b_t = op["inputs"][0], op["inputs"][1], op["inputs"][2]
    a_out = op["outputs"][0]
    W = interp.get_tensor(w_t)            # [O, FLAT]
    Wk = [W[o].astype(int).tolist() for o in range(W.shape[0])]
    B = interp.get_tensor(b_t).astype(int).tolist()
    s_in, _ = q(a_in); s_w, _ = q(w_t); s_out, zp_out = q(a_out)
    M, S = [], []
    for o in range(W.shape[0]):
        m0, sh = quantize_multiplier(float(s_in[0]) * float(s_w[o]) / float(s_out[0]))
        M.append(m0); S.append(sh)
    return Wk, B, M, S, int(zp_out[0])

W1, B1, M1, S1, in_zp, ZP1, _  = conv_params(convs[0])
W2, B2, M2, S2, _,     ZP2, _  = conv_params(convs[1])
WF, BF, MF, SF, ZPF            = fc_params(fcs[0])
IN_OFF = -in_zp
A1 = (max(-128, ZP1), 127)
A2 = (max(-128, ZP2), 127)
AF = (-128, 127)

# ---------------- Eingabebild quantisieren ----------------
s_in0, zp_in0 = q(interp.get_input_details()[0]["index"])
x_f = Xtr[0]
img = [int(np.clip(round(v / float(s_in0[0])) + int(zp_in0[0]), -128, 127)) for v in x_f.reshape(-1)]

# ---------------- 4) eigene Integer-Referenz (= tflm_cnn_test.c-Mathe) ----------------
c1, h1, w1_, o1 = conv_tflm(img, I_H, I_W, I_C, W1, B1, C1_O, C1_F, IN_OFF, M1, S1, ZP1, A1)
pl, hp, wp, op_ = maxpool(c1, h1, w1_, o1, P)
c2, h2, w2_, o2 = conv_tflm(pl, hp, wp, op_, W2, B2, C2_O, C2_F, -ZP1, M2, S2, ZP2, A2)
flat = c2[:]
logits = fc_tflm(flat, WF, BF, N_CLS, -ZP2, MF, SF, ZPF, AF)
cls = max(range(N_CLS), key=lambda i: logits[i])

# ---------------- 6) Gegenprobe gegen den TFLite-Interpreter ----------------
interp.set_tensor(interp.get_input_details()[0]["index"],
                  np.array(img, dtype=np.int8).reshape(1, I_H, I_W, I_C))
interp.invoke()
tfl_logits = interp.get_tensor(interp.get_output_details()[0]["index"])[0].astype(int).tolist()
if tfl_logits != logits:
    print("FEHLER: eigene Referenz != TFLite-Interpreter", file=sys.stderr)
    print("  eigen :", logits, file=sys.stderr)
    print("  tflite:", tfl_logits, file=sys.stderr)
    sys.exit(2)

# ---------------- FNV-1a-32 ueber alle Schichten (= gen_tflm_cnn.py) ----------------
cs = 2166136261
for stream in (c1, pl, c2, logits):
    for v in stream:
        cs = ((cs ^ (v & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---------------- 5) C-Header im EXAKT gleichen Format wie gen_tflm_cnn.py ----------------
def row(v): return "{ " + ", ".join(str(x) for x in v) + " }"
def mat(m): return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v): return "{ " + ", ".join(f"0x{x & 0xFFFFFFFF:08X}" for x in v) + " }"
with open("tflm_cnn_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_tflm_cnn_real.py – ECHTES TensorFlow-CNN-.tflite\n")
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

print(f"[echtes CNN-.tflite] logits={logits}  argmax=Klasse {cls}")
print(f"[Gegenprobe] TFLite-Interpreter == eigene Referenz: OK")
print(f"checksum=0x{cs:08x}  packed=0x{packed:08x}  (model_cnn_real.tflite, {len(tflite_model)} B)")
