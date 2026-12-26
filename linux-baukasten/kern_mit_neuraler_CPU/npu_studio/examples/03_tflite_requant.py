# 03_tflite_requant.py – Der bit-genaue gemmlowp-/TFLite-Requant-Pfad.
# npu.cell(a, w, m0, shift, bias=0, zp=0)  rechnet
#   clamp_int8( MultiplyByQuantizedMultiplier(acc+bias, m0, shift) + zp ).
# m0 = 0x40000000 ist 2^30 ("x 0.5"), 0x7FFFFFFF ~ 2^31 ("x 1.0").
import npu

M_HALF = 0x40000000   # x 0.5
M_ONE  = 0x7FFFFFFF   # ~ x 1.0

# 10 * 0.5 = 5
print("cell 10*0.5        :", npu.cell([1, 2, 3, 4], [1, 1, 1, 1], M_HALF, 0))
# + Zero-Point 7
print("cell 10*0.5 + zp7  :", npu.cell([1, 2, 3, 4], [1, 1, 1, 1], M_HALF, 0, 0, 7))
# Bias + Rechts-Shift + negativer Zero-Point: (100+28)/2/2 - 5 = 27
print("cell 100 b28 r1 zp5:", npu.cell([25, 25, 25, 25], [1, 1, 1, 1], M_HALF, -1, 28, -5))
# ~1.0 mit Rechts-Shift 3: 1000 >> 3 = 125
print("cell 1000 >>3      :", npu.cell([125] * 8, [1] * 8, M_ONE, -3))
