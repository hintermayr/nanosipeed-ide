# 01_npu_grundlagen.py – Erste Schritte mit der NPU aus MicroPython.
# Verbinde im IDE-Tab (Verbinden), dann "Ausfuehren (F5)".
# Voraussetzung: MicroPython mit modnpu auf dem Board (build_mp_board.sh + firmware.bin).
import npu

# 1) Selbsttest: A=[1,2,3,4] . W=[1,1,1,1] -> 10
print("selftest:", npu.selftest())

# 2) Roh-Akkumulator (INT32, vor Requantisierung)
print("acc [1,2,3,4].[1,1,1,1] =", npu.acc([1, 2, 3, 4], [1, 1, 1, 1]))

# 3) Vorzeichen: negative Aktivierungen und Gewichte
print("acc [-5,10,-3,2].[2,1,1,1] =", npu.acc([-5, 10, -3, 2], [2, 1, 1, 1]))

# 4) Mehr als 4 Elemente (wird intern in 4er-Chunks gepackt)
print("acc 1..8 . lauter 1 =", npu.acc(list(range(1, 9)), [1] * 8))
