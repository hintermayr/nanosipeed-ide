# 02_shift_relu.py – Der einfache Ausgabepfad der NPU: Shift + ReLU + Saettigung.
# npu.dot(a, w, shift=0, relu=0) rechnet  sat8( ReLU?( acc >> shift ) ).
import npu

# Skalieren ueber den arithmetischen Rechts-Shift: 40 >> 2 = 10
print("dot 40 >>2       :", npu.dot([10, 10, 10, 10], [1, 1, 1, 1], 2))

# ReLU: negativer Akkumulator wird zu 0
print("dot -5 mit ReLU  :", npu.dot([-5, 0, 0, 0], [1, 1, 1, 1], 0, 1))
print("dot -5 ohne ReLU :", npu.dot([-5, 0, 0, 0], [1, 1, 1, 1], 0, 0))

# Saettigung auf INT8: 400 -> 127, -400 -> -128
print("dot  400 (sat)   :", npu.dot([100, 100, 100, 100], [1, 1, 1, 1], 0))
print("dot -400 (sat)   :", npu.dot([-100, -100, -100, -100], [1, 1, 1, 1], 0))
