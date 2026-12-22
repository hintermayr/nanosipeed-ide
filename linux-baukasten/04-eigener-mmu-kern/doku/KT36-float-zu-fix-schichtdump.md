# KT36 – Von float zu fix: ein kompletter Schicht-Dump nebeneinander

Zum Abschluss der Quant-Anhänge ein direkter Vergleich: dieselbe kleine Dense-Schicht einmal in
`float32` (wie beim Training), einmal in INT8 (wie auf der NPU) – jede Zahl nebeneinander. So
sieht man mit eigenen Augen, dass INT8 kein „anderes" Ergebnis liefert, sondern dasselbe,
gerundet.

## KT36.1 – Die Schicht

Eine Dense-Schicht, 3 Eingänge → 2 Ausgänge, ReLU:

```
float-Gewichte W = [[ 0.50, −0.25,  1.00],     float-Bias b = [ 0.10, −0.20]
                    [−1.00,  0.75,  0.25]]
float-Eingabe x = [1.0, 2.0, −1.0]
```

## KT36.2 – Der float-Weg (Referenz)

```
Neuron 0: z0 = 0.50·1 + (−0.25)·2 + 1.00·(−1) + 0.10 = 0.50 − 0.50 − 1.00 + 0.10 = −0.90
          a0 = ReLU(−0.90) = 0.00
Neuron 1: z1 = −1.00·1 + 0.75·2 + 0.25·(−1) + (−0.20) = −1.00 + 1.50 − 0.25 − 0.20 = 0.05
          a1 = ReLU(0.05) = 0.05
float-Ausgabe a = [0.00, 0.05]
```

## KT36.3 – Der INT8-Weg (NPU)

Quant-Parameter (per-tensor, vereinfacht): `S_in=0.0157 Z_in=−64`, `S_w=0.0079 Z_w=0`,
`S_out=0.0079 Z_out=0`.

**Eingabe quantisieren:**
```
q_in = round(x/S_in) + Z_in = round([63.7, 127.4, −63.7]) + (−64) = [0, 63, −128]
```

**Gewichte quantisieren (`Z_w=0`):**
```
q_w = round(W/S_w) = [[63, −32, 127], [−127, 95, 32]]
```

**Akkumulieren (`acc = Σ q_w·(q_in − Z_in)`):**
```
Neuron 0: 63·(0+64) + (−32)·(63+64) + 127·(−128+64)
        = 63·64 + (−32)·127 + 127·(−64)
        = 4032 − 4064 − 8128 = −8160
Neuron 1: −127·64 + 95·127 + 32·(−64)
        = −8128 + 12065 − 2048 = 1889
```

**Bias (in Skala `S_in·S_w = 0.000124`):**
```
BIAS0 = round(0.10/0.000124) = 806 ;  BIAS1 = round(−0.20/0.000124) = −1613
acc0 + BIAS0 = −8160 + 806 = −7354
acc1 + BIAS1 =  1889 − 1613 =   276
```

**Requant (`M = (S_in·S_w)/S_out = 0.000124/0.0079 = 0.0157`):**
```
quantize_multiplier(0.0157): frac≈0.8028, exp=−6 → M0q≈1724134840, shift=−6
Neuron 0: mbqm(−7354, M0q, −6) ≈ round(−7354·0.0157) = round(−115.5) = −115
Neuron 1: mbqm(  276, M0q, −6) ≈ round(  276·0.0157) = round(  4.33) =    4
```

**+Z_out, ReLU, clamp:**
```
Neuron 0: −115 + 0 = −115  → ReLU: < 0 → 0
Neuron 1:    4 + 0 =    4  → ReLU: bleibt 4
INT8-Ausgabe q_out = [0, 4]
```

## KT36.4 – Nebeneinander

```
          float  →  zurück aus INT8 (S_out·q_out)
Neuron 0:  0.00       0.0079·0 = 0.000      ✔ identisch
Neuron 1:  0.05       0.0079·4 = 0.0316     ✔ bit-nah (Rundung)
```

Neuron 0 trifft exakt (ReLU macht beide 0). Neuron 1 landet bei `0.0316` statt `0.05` – eine
knappe Stufe daneben, der Quantisierungsfehler ([T2.2](T2-tflite-int8-quantisierung.md)). Über
ein ganzes Netz mitteln sich solche Abweichungen weg; die erkannte Klasse bleibt dieselbe
([KT33](KT33-konfusionsmatrix-analyse.md)).

## KT36.5 – Was man sieht

| Stufe | float | INT8 |
|---|---|---|
| Eingabe | `[1.0, 2.0, −1.0]` | `[0, 63, −128]` |
| Akkumulator | `z0=−0.90, z1=0.05` | `acc0=−8160, acc1=1889` (andere Skala!) |
| +Bias | in float | `+806 / −1613` (Skala `S_in·S_w`) |
| Requant | — (float rechnet direkt) | `×M, >>shift` → `−115 / 4` |
| ReLU+Ausgabe | `[0.00, 0.05]` | `[0, 4]` → entspr. `[0.0, 0.0316]` |

Der INT8-Weg hat mehr Schritte (Quantisieren, Requantisieren), aber **kein** Schritt ist
Fließkomma – alles ist Ganzzahl-Multiplikation, -Addition, Shift. Genau das kann die NPU, und
genau das ist der Grund, warum sie so klein sein darf.

> 🦣 **Die Lehre dieses Anhangs.** Nebeneinandergelegt verliert die Quantisierung ihren
> Schrecken: Der INT8-Weg liefert dieselbe Antwort wie float, nur über Ganzzahlen und mit einer
> halben Stufe Rundung. Mehr Schritte, kein Fließkomma – der ideale Tausch für eine kleine
> Hardware.
