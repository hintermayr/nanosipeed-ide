#!/usr/bin/env python3
# gen_tflm_real.py – wie gen_tflm.py, aber das INT8-Modell stammt aus einem ECHTEN
# TensorFlow/Keras-Training mit TFLite-Full-Integer-Quantisierung (.tflite).
#
# Damit schliesst sich die letzte offene Luecke (S16.4 / T7.3): nicht nur die
# numpy-PTQ-Kette, sondern ein von TensorFlow exportiertes .tflite laeuft durch
# denselben NPU-Offload-Pfad (npu_tflm.h -> npu.h) durch den ECHTEN Pipeline-Kern.
#
# Vorgehen:
#   1) winziges Keras-Netz 16 -> 8 (ReLU) -> 4 kurz trainieren (synthetische Daten)
#   2) Full-Integer-INT8-Quantisierung -> model_real.tflite
#   3) Gewichte/Bias/Skalen/Zero-Points aus dem .tflite ziehen
#   4) pro Kanal effektiven Multiplikator M = s_in*s_w/s_out -> (M0, shift)
#      via quantize_multiplier (frexp, gemmlowp-Konvention)
#   5) EXAKT dasselbe tflm_data.h / tflm_expected.txt schreiben wie gen_tflm.py
#   6) Gegenprobe: eigene Integer-Referenz == TFLite-Interpreter (bit-genau),
#      sonst Abbruch.
#
# Braucht TensorFlow (nur CPU reicht):  ~/tf-venv/bin/python gen_tflm_real.py
# Mit "SEED <n>": anderes Zufallsmodell (fuer Fuzz).
import sys, math
import numpy as np
import tensorflow as tf

IN_LEN, N1, N2 = 16, 8, 4
SEED = int(sys.argv[2]) if len(sys.argv) >= 3 and sys.argv[1] == "SEED" else 0

# ---- gemmlowp/TFLite-Integer-Referenz (identisch zu gen_tflm.py) --------------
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
    left = shift if shift > 0 else 0
    right = 0 if shift > 0 else -shift
    return rdbpot(srdhm(wrap32(x << left), m0), right)

def fc_tflm(inp, input_offset, W, bias, mult, shift, out_offset, act_min, act_max):
    O, D = len(W), len(inp)
    out = []
    for oc in range(O):
        acc = sum((inp[d] + input_offset) * W[oc][d] for d in range(D))
        acc = wrap32(acc + bias[oc])
        acc = mbqm(acc, mult[oc], shift[oc]) + out_offset
        out.append(max(act_min, min(act_max, acc)))
    return out

# ---- quantize_multiplier (frexp, TFLite-Konvention; wie quantize.py) ----------
def quantize_multiplier(m):
    if m == 0.0:
        return 0, 0
    frac, shift = math.frexp(m)            # m = frac*2^shift, frac in [0.5,1)
    q = int(round(frac * (1 << 31)))
    if q == (1 << 31):
        q //= 2; shift += 1
    if shift < -31:
        return 0, 0
    return q, shift

# ---- 1) Modell bauen + kurz trainieren ----------------------------------------
rng = np.random.default_rng(SEED)
tf.random.set_seed(SEED)
Xtr = rng.uniform(-1.0, 1.0, (512, IN_LEN)).astype(np.float32)
Wtrue = rng.normal(0, 1, (IN_LEN, N2)).astype(np.float32)
ytr = np.argmax(Xtr @ Wtrue, axis=1).astype(np.int32)

model = tf.keras.Sequential([
    tf.keras.layers.Input((IN_LEN,)),
    tf.keras.layers.Dense(N1, activation="relu"),
    tf.keras.layers.Dense(N2),
])
model.compile(optimizer="adam",
              loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
              metrics=["accuracy"])
model.fit(Xtr, ytr, epochs=25, batch_size=32, verbose=0)

# ---- 2) Full-Integer-INT8-Quantisierung ---------------------------------------
def rep():
    for i in range(128):
        yield [Xtr[i:i + 1]]
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type = tf.int8
conv.inference_output_type = tf.int8
tflite_model = conv.convert()
with open("model_real.tflite", "wb") as f:
    f.write(tflite_model)

# ---- 3) Parameter aus dem .tflite ziehen --------------------------------------
interp = tf.lite.Interpreter(model_content=tflite_model)
interp.allocate_tensors()
tdet = {t["index"]: t for t in interp.get_tensor_details()}

# FULLY_CONNECTED-Ops in Reihenfolge finden
fc_ops = [op for op in interp._get_ops_details() if op["op_name"] == "FULLY_CONNECTED"]
assert len(fc_ops) == 2, f"erwarte 2 FC-Ops, habe {len(fc_ops)}"

def layer_params(op):
    in_t, w_t, b_t = op["inputs"][0], op["inputs"][1], op["inputs"][2]
    out_t = op["outputs"][0]
    W = interp.get_tensor(w_t).astype(np.int64)          # [O, D] int8
    B = interp.get_tensor(b_t).astype(np.int64)          # [O] int32
    qi, qw, qo = tdet[in_t]["quantization_parameters"], \
                 tdet[w_t]["quantization_parameters"], \
                 tdet[out_t]["quantization_parameters"]
    s_in = float(qi["scales"][0]); zp_in = int(qi["zero_points"][0])
    s_w = qw["scales"].astype(np.float64)                # per-channel
    s_out = float(qo["scales"][0]); zp_out = int(qo["zero_points"][0])
    O = W.shape[0]
    M0, SH = [], []
    for c in range(O):
        m0, sh = quantize_multiplier(s_in * s_w[c] / s_out)
        M0.append(m0); SH.append(sh)
    return {"W": W.tolist(), "B": B.tolist(), "s_in": s_in, "zp_in": zp_in,
            "s_out": s_out, "zp_out": zp_out, "M0": M0, "SH": SH}

L1 = layer_params(fc_ops[0])
L2 = layer_params(fc_ops[1])

IN_OFF1 = -L1["zp_in"]
ZP1 = L1["zp_out"]
IN_OFF2 = -ZP1
ZP2 = L2["zp_out"]
# gefuseter ReLU in Schicht 1: act_min = out-zero-point; Schicht 2: keine Aktivierung
ACT_MIN1, ACT_MAX1 = max(-128, ZP1), 127
ACT_MIN2, ACT_MAX2 = -128, 127

# ---- Eingabevektor (int8) waehlen und quantisieren ----------------------------
x_f = Xtr[0]
inp = [int(np.clip(round(v / L1["s_in"]) + L1["zp_in"], -128, 127)) for v in x_f]

# ---- 4) eigene Integer-Referenz ----------------------------------------------
hidden = fc_tflm(inp, IN_OFF1, L1["W"], L1["B"], L1["M0"], L1["SH"], ZP1, ACT_MIN1, ACT_MAX1)
logits = fc_tflm(hidden, IN_OFF2, L2["W"], L2["B"], L2["M0"], L2["SH"], ZP2, ACT_MIN2, ACT_MAX2)
cls = max(range(N2), key=lambda i: logits[i])

# ---- 6) Gegenprobe gegen den echten TFLite-Interpreter ------------------------
inp_idx = interp.get_input_details()[0]["index"]
out_idx = interp.get_output_details()[0]["index"]
interp.set_tensor(inp_idx, np.array([inp], dtype=np.int8))
interp.invoke()
tfl_logits = interp.get_tensor(out_idx)[0].astype(int).tolist()
if tfl_logits != logits:
    print("FEHLER: eigene Referenz != TFLite-Interpreter", file=sys.stderr)
    print("  eigen:", logits, file=sys.stderr)
    print("  tflite:", tfl_logits, file=sys.stderr)
    sys.exit(2)

# ---- FNV-1a-32 ueber BEIDE Schichtausgaben (wie gen_tflm.py) ------------------
cs = 2166136261
for stream in (hidden, logits):
    for q in stream:
        cs = ((cs ^ (q & 0xFF)) * 16777619) & 0xFFFFFFFF
packed = ((cls & 0xF) << 28) | (cs & 0x0FFFFFFF)

# ---- 5) C-Header im EXAKT gleichen Format wie gen_tflm.py schreiben -----------
def row(v):
    return "{ " + ", ".join(str(x) for x in v) + " }"
def mat(m):
    return "{\n" + "".join("  " + row(r) + ",\n" for r in m) + "}"
def hrow(v):
    return "{ " + ", ".join(f"0x{x & 0xFFFFFFFF:08X}" for x in v) + " }"

with open("tflm_data.h", "w") as f:
    f.write("// automatisch erzeugt von gen_tflm_real.py – ECHTES TensorFlow-.tflite\n")
    f.write("#ifndef TFLM_DATA_H\n#define TFLM_DATA_H\n#include <stdint.h>\n")
    f.write(f"#define TFLM_IN {IN_LEN}\n#define TFLM_N1 {N1}\n#define TFLM_N2 {N2}\n")
    f.write(f"#define TFLM_IN_OFF1 {IN_OFF1}\n#define TFLM_IN_OFF2 {IN_OFF2}\n")
    f.write(f"#define TFLM_ZP1 {ZP1}\n#define TFLM_ZP2 {ZP2}\n")
    f.write(f"#define TFLM_ACT_MIN1 {ACT_MIN1}\n#define TFLM_ACT_MAX1 {ACT_MAX1}\n")
    f.write(f"#define TFLM_ACT_MIN2 {ACT_MIN2}\n#define TFLM_ACT_MAX2 {ACT_MAX2}\n")
    f.write(f"static const int8_t  tflm_in[TFLM_IN] = {row(inp)};\n")
    f.write(f"static const int8_t  tflm_w1[TFLM_N1][TFLM_IN] = {mat(L1['W'])};\n")
    f.write(f"static const int32_t tflm_b1[TFLM_N1] = {row(L1['B'])};\n")
    f.write(f"static const int32_t tflm_m1[TFLM_N1] = {hrow(L1['M0'])};\n")
    f.write(f"static const int32_t tflm_s1[TFLM_N1] = {row(L1['SH'])};\n")
    f.write(f"static const int8_t  tflm_w2[TFLM_N2][TFLM_N1] = {mat(L2['W'])};\n")
    f.write(f"static const int32_t tflm_b2[TFLM_N2] = {row(L2['B'])};\n")
    f.write(f"static const int32_t tflm_m2[TFLM_N2] = {hrow(L2['M0'])};\n")
    f.write(f"static const int32_t tflm_s2[TFLM_N2] = {row(L2['SH'])};\n")
    f.write("#endif\n")

with open("tflm_expected.txt", "w") as f:
    f.write(f"{packed:08x}\n")

print(f"[echtes .tflite] hidden={hidden}  logits={logits}  argmax=Klasse {cls}")
print(f"[Gegenprobe] TFLite-Interpreter == eigene Referenz: OK")
print(f"checksum=0x{cs:08x}  packed=0x{packed:08x}  (model_real.tflite, {len(tflite_model)} B)")
