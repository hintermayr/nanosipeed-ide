# 04_fc_schicht.py – Eine ganze Fully-Connected-Schicht auf der NPU rechnen.
# Die Orchestrierung steht in Python, jedes Ausgabe-Neuron ist ein npu.cell()
# (Dot-Produkt + bit-genaue TFLite-Requantisierung in Hardware).
import npu

def fc_schicht(x, gewichte, m0, shift, bias=0, zp=0):
    """x: Eingangsvektor (INT8). gewichte: ein Gewichtsvektor je Ausgabe-Neuron."""
    y = []
    for w in gewichte:
        y.append(npu.cell(x, w, m0, shift, bias, zp))
    return y

# 4 Eingaenge -> 3 Neuronen
x = [12, -4, 7, 30]
W = [
    [1, 0, 1, 0],    # Neuron 0: Summe von x0 + x2
    [0, 1, 0, 1],    # Neuron 1: x1 + x3
    [1, 1, 1, 1],    # Neuron 2: alle
]

print("Eingang :", x)
print("Ausgabe :", fc_schicht(x, W, 0x40000000, -1))   # je x 0.5, dann >>1
