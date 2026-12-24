# 08_matrix_vektor.py – Die NPU als MAC-Werk: Matrix x Vektor (roh, INT32).
#
# npu.acc(zeile, x) liefert den vollen INT32-Akkumulator OHNE Requantisierung –
# ideal, um die NPU als reinen Rechenbaustein zu zeigen. Eine Matrix-Vektor-
# Multiplikation ist genau eine Zeile-mal-Vektor-Schleife.
import npu

def matvec(A, x):
    """A: Liste von Zeilen (INT8). x: Vektor (INT8). Rueckgabe: INT32-Vektor."""
    return [npu.acc(zeile, x) for zeile in A]

A = [
    [1, 2, 3, 4],
    [0, 1, 0, 1],
    [2, 0, 2, 0],
]
x = [1, 1, 1, 1]

print("A . x =", matvec(A, x))     # erwartet: [10, 2, 4]

# Auch mit negativen Werten exakt (INT32, keine Saettigung):
print("neg   =", npu.acc([-5, 10, -3, 2], [2, 1, 1, 1]))   # -10+10-3+2 = -1
