# 05_relu_schicht.py – Eine versteckte Schicht mit ReLU auf der NPU.
#
# Der einfache Ausgabepfad npu.dot(a, w, shift, relu) eignet sich gut fuer eine
# ReLU-Schicht: relu=1 schneidet negative Akkumulatoren auf 0, der shift skaliert.
# Jedes Neuron ist ein Hardware-Punktprodukt; die Schichtschleife steht in Python.
import npu

def relu_layer(x, gewichte, shift=0):
    """Ein Neuron je Gewichtsvektor: sat8( ReLU( (x . w) >> shift ) )."""
    return [npu.dot(x, w, shift, 1) for w in gewichte]

x = [10, -20, 30, -5]
W = [
    [ 1,  1,  1,  1],   # acc = 10-20+30-5 = 15
    [ 1, -1,  1, -1],   # acc = 10+20+30+5 = 65
    [-1, -1, -1, -1],   # acc = -15  -> ReLU -> 0
]

print("Eingang:", x)
print("ReLU   :", relu_layer(x, W))      # erwartet: [15, 65, 0]
