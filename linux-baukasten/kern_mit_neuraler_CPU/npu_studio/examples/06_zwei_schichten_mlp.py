# 06_zwei_schichten_mlp.py – Ein zweischichtiges MLP, Schicht fuer Schicht auf der NPU.
#
# 4 Eingaenge -> 3 versteckte Neuronen (ReLU) -> 2 Ausgaben (Logits).
# Jede Schicht ist dieselbe Schleife: pro Neuron ein Hardware-Punktprodukt.
# Genau dieses Muster (CPU orchestriert, NPU rechnet) skaliert auf echte Netze.
import npu

def layer(x, gewichte, shift=0, relu=0):
    return [npu.dot(x, w, shift, relu) for w in gewichte]

# --- Schicht 1: 4 -> 3, mit ReLU und Rechts-Shift 2 ---
x = [8, 8, 8, 8]
W1 = [
    [1, 1, 1, 1],   # acc 32 -> >>2 = 8
    [1, 0, 1, 0],   # acc 16 -> >>2 = 4
    [0, 0, 0, 0],   # acc  0 -> 0
]
h = layer(x, W1, 2, 1)
print("hidden:", h)        # erwartet: [8, 4, 0]

# --- Schicht 2: 3 -> 2, ohne ReLU (reine Logits) ---
W2 = [
    [1, 1, 1],      # h0+h1+h2 = 12
    [1, -1, 1],     # h0-h1+h2 = 4
]
y = layer(h, W2, 0, 0)
print("logits:", y)        # erwartet: [12, 4]
