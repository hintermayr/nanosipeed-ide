# 07_argmax_klassifikation.py – Ein Klassifikationskopf: Logits + argmax.
#
# Pro Klasse ein npu.cell() (Dot-Produkt + bit-genaue TFLite-Requantisierung),
# danach waehlt argmax in Python die wahrscheinlichste Klasse. So endet jedes
# Klassifikationsnetz – der letzte Schritt vor der Entscheidung.
import npu

M_ONE = 0x7FFFFFFF        # ~ x 1.0 (quantisierter Multiplier nahe 2^31)

def argmax(v):
    beste = 0
    for i in range(1, len(v)):
        if v[i] > v[beste]:
            beste = i
    return beste

x = [20, 20, 20, 20]
W = [
    [1, 1, 0, 0],   # acc 40  (Klasse 0)
    [1, 1, 1, 1],   # acc 80  (Klasse 1)
    [0, 0, 1, 0],   # acc 20  (Klasse 2)
]

# ~ acc * 1.0, dann Rechts-Shift 1  ->  ungefaehr acc/2
logits = [npu.cell(x, w, M_ONE, -1) for w in W]
print("logits:", logits)            # ~ [20, 40, 10]
print("Klasse:", argmax(logits))    # erwartet: 1
