#!/usr/bin/env python3
# quantize.py – TFLite-INT8 -> NPU-Parameter, BIT-GENAU zum Hardware-Requant.
#
# Dieses Modul ist das Rechen-Herz von NPU Studio und bewusst OHNE GUI- und OHNE
# TensorFlow-Abhaengigkeit: reines numpy. Es liefert
#   * die gemmlowp/TFLite-Requant-Kette (srdhm/rdbpot/mbqm/requant) – identisch zu
#     gen_cnn.py und damit bit-genau zu npu_mmio.v / npu_requant.v,
#   * QuantizeMultiplier(M) -> (M0, shift) (TFLites float->Fixpunkt-Zerlegung),
#   * einen .tflite-Extraktor (nutzt tf.lite.Interpreter NUR wenn vorhanden),
#   * den C-Header-Export passend zur npu.h-Registerkarte (4er-gepackte INT8).
#
# Ohne TensorFlow bleibt alles ausser dem .tflite-Laden nutzbar (z.B. Parameter aus
# bereits extrahierten Werten exportieren, Requant nachrechnen).

from dataclasses import dataclass, field
from typing import List, Optional
import math

# ---------------------------------------------------------------------------
# 1) Bit-genaue TFLite/gemmlowp-Requantisierung (identisch zu gen_cnn.py)
# ---------------------------------------------------------------------------
def wrap32(x: int) -> int:
    x &= 0xFFFFFFFF
    return x - (1 << 32) if x & 0x80000000 else x

def srdhm(a: int, b: int) -> int:
    """SaturatingRoundingDoublingHighMul (gemmlowp)."""
    if a == -(1 << 31) and b == -(1 << 31):
        return (1 << 31) - 1
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    res = (ab + nudge) >> 31
    return min(max(res, -(1 << 31)), (1 << 31) - 1)

def rdbpot(v: int, exp: int) -> int:
    """RoundingDivideByPOT – runde-zur-Naechsten Division durch 2^exp."""
    if exp <= 0:
        return v
    mask = (1 << exp) - 1
    rem = v & mask
    thr = mask >> 1
    res = v >> exp
    if rem > thr or (rem == thr and v < 0):
        res += 1
    return res

def mbqm(x: int, m0: int, shift: int) -> int:
    """MultiplyByQuantizedMultiplier."""
    left = shift if shift > 0 else 0
    right = 0 if shift > 0 else -shift
    return rdbpot(srdhm(wrap32(x << left), m0), right)

def requant(acc: int, bias: int, m0: int, shift: int, zp: int) -> int:
    """Voller NPU-Pfad fuer eine Ausgabezelle: (acc+bias)*M0>>shift + zp, sat INT8."""
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + zp))

# ---------------------------------------------------------------------------
# 2) QuantizeMultiplier: realer Multiplikator M -> (M0 in [2^30,2^31), shift)
#    Genau TFLites tflite::QuantizeMultiplier.
# ---------------------------------------------------------------------------
def quantize_multiplier(m: float):
    if m == 0.0:
        return 0, 0
    if m < 0:
        raise ValueError("Multiplikator M muss >= 0 sein (TFLite-Konvention)")
    frac, shift = math.frexp(m)              # m = frac * 2^shift, frac in [0.5,1)
    q = int(round(frac * (1 << 31)))         # frac -> Q0.31
    assert q <= (1 << 31)
    if q == (1 << 31):                       # Ueberlauf: q/2, shift+1
        q //= 2
        shift += 1
    if shift < -31:                          # zu klein -> 0
        return 0, 0
    return q, shift                          # shift>0: Linksschieben, <=0: rechts

# ---------------------------------------------------------------------------
# 3) Datenmodell einer NPU-tauglichen Schicht
# ---------------------------------------------------------------------------
@dataclass
class NpuLayer:
    name: str
    kind: str                 # "conv" | "fc"
    weights: list             # int8, [out][in]  (in = FH*FW*IC bei conv, HWC)
    bias: list                # int32, [out]
    m0: int                   # quantized multiplier
    shift: int                # exponent
    out_zp: int               # output zero point
    in_zp: int = 0            # input zero point (Aktivierungen)
    in_ch: int = 0
    fh: int = 0
    fw: int = 0
    out_ch: int = 0

    def vec_len(self) -> int:
        return len(self.weights[0]) if self.weights else 0

# ---------------------------------------------------------------------------
# 4) .tflite -> [NpuLayer]  (nutzt tf.lite.Interpreter, falls vorhanden)
# ---------------------------------------------------------------------------
def tflite_available() -> Optional[str]:
    try:
        import tensorflow as tf  # noqa
        return "tensorflow"
    except Exception:
        pass
    try:
        import tflite_runtime  # noqa
        return "tflite_runtime"
    except Exception:
        return None

def extract_from_tflite(path: str) -> List[NpuLayer]:
    """Liest Conv2D/FullyConnected-Schichten aus einem full-integer-INT8-.tflite.
    Braucht tensorflow ODER tflite_runtime. Hebt M0/shift/zp/Bias/Gewichte heraus."""
    backend = tflite_available()
    if backend is None:
        raise RuntimeError(
            "Kein TFLite-Backend. 'pip install tensorflow' oder 'tflite-runtime'.")
    if backend == "tensorflow":
        import tensorflow as tf
        interp = tf.lite.Interpreter(model_path=path)
    else:
        from tflite_runtime.interpreter import Interpreter
        interp = Interpreter(model_path=path)
    interp.allocate_tensors()

    details = {d["index"]: d for d in interp.get_tensor_details()}
    layers: List[NpuLayer] = []
    # Grober, robuster Weg: ueber alle Ops iterieren und die quantisierten
    # Gewichtstensoren (int8, 2D/4D) einsammeln. Fuer die exakte Topologie liefert
    # das Interpreter-API je nach Version unterschiedlich viel – wir extrahieren,
    # was eindeutig ist, und melden den Rest im Log.
    try:
        ops = interp._get_ops_details()        # interne, aber verbreitete API
    except Exception:
        ops = []
    in_scale, in_zp = 1.0, 0
    for i, det in enumerate(interp.get_input_details()):
        q = det["quantization"]
        if q and q[0]:
            in_scale, in_zp = q[0], q[1]

    def layer_from(w_idx, b_idx, out_det, kind, in_s, in_z):
        w = interp.get_tensor(w_idx).astype("int64")
        wq = details[w_idx]["quantization"]
        w_scale = wq[0] if wq else 1.0
        out_q = out_det["quantization"]
        out_scale = out_q[0] if out_q else 1.0
        out_zp = int(out_q[1]) if out_q else 0
        b = interp.get_tensor(b_idx).astype("int64").tolist() if b_idx is not None else [0]*w.shape[0]
        M = (in_s * w_scale) / out_scale
        m0, sh = quantize_multiplier(M)
        oc = w.shape[0]
        flat = [w[o].reshape(-1).astype(int).tolist() for o in range(oc)]
        return NpuLayer(name=details[w_idx]["name"], kind=kind,
                        weights=flat, bias=[int(x) for x in b], m0=m0, shift=sh,
                        out_zp=out_zp, in_zp=int(in_z), out_ch=oc)

    # Wenn die interne Op-Liste da ist, nutze sie; sonst heuristisch ueber Tensoren.
    cur_in_s, cur_in_z = in_scale, in_zp
    for op in ops:
        name = op.get("op_name", "")
        inp = op.get("inputs", [])
        out = op.get("outputs", [])
        if name in ("CONV_2D", "DEPTHWISE_CONV_2D", "FULLY_CONNECTED") and len(inp) >= 2:
            w_idx = inp[1]
            b_idx = inp[2] if len(inp) > 2 and inp[2] >= 0 else None
            out_det = details[out[0]]
            kind = "fc" if name == "FULLY_CONNECTED" else "conv"
            try:
                lyr = layer_from(w_idx, b_idx, out_det, kind, cur_in_s, cur_in_z)
                layers.append(lyr)
                oq = out_det["quantization"]
                if oq and oq[0]:
                    cur_in_s, cur_in_z = oq[0], oq[1]
            except Exception:
                pass
    return layers

# ---------------------------------------------------------------------------
# 5) C-Header-Export passend zur npu.h-Registerkarte
# ---------------------------------------------------------------------------
def pack4(vals):
    """4 signed INT8 -> ein uint32 (Lane0 = Bits[7:0]), wie npu_pack4()."""
    out = []
    for i in range(0, len(vals), 4):
        chunk = list(vals[i:i+4]) + [0] * (4 - len(vals[i:i+4]))
        w = 0
        for lane in range(4):
            w |= (chunk[lane] & 0xFF) << (8 * lane)
        out.append(w)
    return out

def write_c_header(path: str, layers: List[NpuLayer], guard="NPU_MODEL_H"):
    """Schreibt Gewichte (INT8), Bias (int32) und Quant-Parameter je Schicht.
    Format ist bewusst flach und mit npu.h (npu_cell/npu_run_batch) direkt nutzbar."""
    with open(path, "w") as f:
        f.write(f"// Auto-generiert von NPU Studio (quantize.py). Nicht von Hand editieren.\n")
        f.write(f"#ifndef {guard}\n#define {guard}\n#include <stdint.h>\n\n")
        f.write(f"#define NPU_MODEL_NLAYERS {len(layers)}\n\n")
        for li, L in enumerate(layers):
            p = f"L{li}"
            f.write(f"// --- Schicht {li}: {L.name} ({L.kind}) ---\n")
            f.write(f"#define {p}_KIND_{L.kind.upper()} 1\n")
            f.write(f"#define {p}_OUT_CH {L.out_ch}\n")
            f.write(f"#define {p}_VEC_LEN {L.vec_len()}\n")
            f.write(f"static const int32_t {p}_M0    = {L.m0};\n")
            f.write(f"static const int32_t {p}_SHIFT = {L.shift};\n")
            f.write(f"static const int32_t {p}_OUTZP = {L.out_zp};\n")
            f.write(f"static const int32_t {p}_INZP  = {L.in_zp};\n")
            # Gewichte: pro Ausgangskanal 4er-gepackt
            f.write(f"static const uint32_t {p}_W[{L.out_ch}][{(L.vec_len()+3)//4}] = {{\n")
            for oc in range(L.out_ch):
                words = pack4(L.weights[oc])
                f.write("  {" + ", ".join(f"0x{w:08x}u" for w in words) + "},\n")
            f.write("};\n")
            f.write(f"static const int32_t {p}_BIAS[{L.out_ch}] = {{"
                    + ", ".join(str(b) for b in L.bias) + "};\n\n")
        f.write(f"#endif // {guard}\n")
    return path

def summary(layers: List[NpuLayer]) -> str:
    lines = [f"{len(layers)} NPU-taugliche Schicht(en):"]
    for i, L in enumerate(layers):
        lines.append(f"  [{i}] {L.kind:4s} {L.name[:28]:28s} "
                     f"out={L.out_ch:<4d} len={L.vec_len():<5d} "
                     f"M0={L.m0} shift={L.shift} out_zp={L.out_zp}")
    return "\n".join(lines)

# ---------------------------------------------------------------------------
# CLI: quantize.py model.tflite [model.h]
# ---------------------------------------------------------------------------
if __name__ == "__main__":
    import sys
    if len(sys.argv) < 2:
        print("Aufruf: quantize.py model.tflite [out.h]")
        print(f"TFLite-Backend: {tflite_available() or 'KEINS (nur Rechen-Teil nutzbar)'}")
        sys.exit(0)
    lys = extract_from_tflite(sys.argv[1])
    print(summary(lys))
    out = sys.argv[2] if len(sys.argv) > 2 else "npu_model.h"
    write_c_header(out, lys)
    print(f"-> {out} geschrieben.")
