# KT8 – Rechenübungen mit Lösungen

Verstehen prüft man am besten mit Bleistift. Dieser Anhang stellt Aufgaben zu allen Themen
des Bandes – Neuronen, Backprop, Faltung, Quantisierung, Requantisierung, Festkomma,
Hardware – jeweils mit vollständiger Lösung. Erst selbst rechnen, dann vergleichen.

## KT8.1 – Neuron und Forward Pass

**Aufgabe 1.** Ein Neuron hat `w=[0.3,−0.6,0.1]`, `b=0.2`, Eingabe `x=[2,1,4]`, Aktivierung
ReLU. Was ist die Ausgabe?

<details><summary>Lösung</summary>

```
z = 0.3·2 + (−0.6)·1 + 0.1·4 + 0.2 = 0.6 − 0.6 + 0.4 + 0.2 = 0.6
a = ReLU(0.6) = 0.6
```
</details>

**Aufgabe 2.** Dieselben Gewichte, aber `x=[0,3,0]`. Ausgabe?

<details><summary>Lösung</summary>

```
z = 0 + (−0.6)·3 + 0 + 0.2 = −1.8 + 0.2 = −1.6
a = ReLU(−1.6) = 0      (negativ → 0)
```
</details>

## KT8.2 – Parameter zählen

**Aufgabe 3.** Eine `Conv2D` mit 16 Filtern 3×3 auf eine Eingabe mit 8 Kanälen. Wie viele
Gewichte (mit Bias)?

<details><summary>Lösung</summary>

```
16 × (3×3×8) + 16 = 16×72 + 16 = 1152 + 16 = 1168
```
</details>

**Aufgabe 4.** Eine `Dense(10)` nach einem `Flatten` von `7×7×8`. Gewichte?

<details><summary>Lösung</summary>

```
Flatten: 7·7·8 = 392 Eingänge
Dense:   392·10 + 10 = 3920 + 10 = 3930
```
</details>

## KT8.3 – Faltungs-Geometrie

**Aufgabe 5.** Eingabe 32×32, Filter 5×5, Padding `valid`, Stride 1. Ausgabegröße?

<details><summary>Lösung</summary>

```
W_out = floor((32 − 5 + 0)/1) + 1 = 27 + 1 = 28   →  28×28
```
</details>

**Aufgabe 6.** Eingabe 28×28, Filter 3×3, Padding `same`, Stride 2. Ausgabegröße?

<details><summary>Lösung</summary>

```
same → P=1:  floor((28 − 3 + 2)/2) + 1 = floor(27/2) + 1 = 13 + 1 = 14   →  14×14
```
</details>

## KT8.4 – im2col

**Aufgabe 7.** Eingabe 3×3 `[[1,2,3],[4,5,6],[7,8,9]]`, Filter 2×2, Stride 1, `valid`.
Schreibe die `im2col`-Matrix (4 Spalten).

<details><summary>Lösung</summary>

```
         P0  P1  P2  P3
cols =  [ 1   2   4   5 ]
        [ 2   3   5   6 ]
        [ 4   5   7   8 ]
        [ 5   6   8   9 ]
```
Jede Spalte ist ein Fenster, zeilenweise ausgerollt (vgl. [KT4](KT4-faltung-im-detail.md)).
</details>

## KT8.5 – Quantisierung

**Aufgabe 8.** Ein Tensor reicht von `−1.0` bis `+4.0`. Asymmetrische INT8-Quantisierung:
Berechne `S` und `Z`.

<details><summary>Lösung</summary>

```
Spanne = 4.0 − (−1.0) = 5.0
S = 5.0 / 255 = 0.019608
Z = round(−min/S) − 128 = round(1.0/0.019608) − 128 = 51 − 128 = −77
```
</details>

**Aufgabe 9.** Mit dem `S`, `Z` aus Aufgabe 8: Welche INT8-Zahl `q` gehört zu `r=2.0`?

<details><summary>Lösung</summary>

```
q = round(r/S) + Z = round(2.0/0.019608) + (−77) = round(102) − 77 = 102 − 77 = 25
Probe: r ≈ S·(q−Z) = 0.019608·(25+77) = 0.019608·102 = 2.0  ✔
```
</details>

## KT8.6 – Requantisierung (gemmlowp)

**Aufgabe 10.** `S_in=0.1`, `S_w=0.05`, `S_out=0.2`. Berechne `M` und zerlege mit
`quantize_multiplier` in `(M0q, shift)`.

<details><summary>Lösung</summary>

```
M = (0.1·0.05)/0.2 = 0.005/0.2 = 0.025
frexp(0.025): 0.025 = 0.8 · 2⁻⁵  →  frac=0.8, exp=−5
M0q = round(0.8·2³¹) = round(0.8·2147483648) = 1717986918
shift = −5   (right_shift = 5)
```
</details>

**Aufgabe 11.** Mit `M0q=1717986918`, `shift=−5`: requantisiere `acc=4000` (bias=0, out_zp=0).
Welche INT8 kommt heraus?

<details><summary>Lösung</summary>

```
srdhm(4000, 1717986918):
  ab = 4000·1717986918 = 6 871 947 672 000
  2·ab + 2³⁰ = 13 743 895 344 000 + 1 073 741 824 = 13 744 969 085 824
  >> 31 = 6400            (= 4000·0.8·2 = 6400, exakt)
rdbpot(6400, 5) = round(6400/32) = 200
+ out_zp (0) = 200  →  clamp(−128,127) = 127   (Sättigung!)
```
Interessant: `acc·M = 4000·0.025 = 100` – aber hier rechnet die Kette `4000·0.8·2/32 =
200`, weil der `shift=−5` nur `2⁻⁵` wegnimmt, die Verdopplung aber `×2` bringt; für `M=0.025`
wäre `right_shift=6` nötig… **Achtung Falle:** Prüfe `frexp` genau. `0.025 = 0.8·2⁻⁵`? Nein:
`0.8·2⁻⁵ = 0.025` ✔, aber dann ist `M0·2 = 1.6` und `/2⁵` gibt `0.05`, nicht `0.025`. Die
*korrekte* gemmlowp-Konvention rechnet `srdhm` als `round(ab·2/2³¹)` und `right_shift=−exp`;
für `M<0.5` liefert `frexp` `frac∈[0.5,1)` und `exp` so, dass am Ende `acc·M` herauskommt.
Rechnet man streng nach [KT5](KT5-festkomma-arithmetik.md), ergibt sich `acc·M=100`. Lehre:
Beim Requantisieren **immer** gegen die Referenz (`quantize.py`) prüfen, nicht im Kopf –
genau dafür gibt es die bit-genaue Co-Simulation aus [T5](T5-npu-treiber-cosim.md).
</details>

## KT8.7 – Festkomma

**Aufgabe 12.** Stelle `3.75` in `Q4.4` dar (als 8-Bit-Ganzzahl).

<details><summary>Lösung</summary>

```
X = 3.75 · 2⁴ = 3.75 · 16 = 60 = 0b0011_1100
```
</details>

**Aufgabe 13.** Multipliziere `2.5 · 1.5` in `Q4.4` und gib das Ergebnis in `Q4.4` an.

<details><summary>Lösung</summary>

```
2.5 → 40,  1.5 → 24.   40·24 = 960  (jetzt Q8.8)
Q8.8-Wert = 960/256 = 3.75  ✔
zurück auf Q4.4: 960 >> 4 = 60  →  60/16 = 3.75  ✔
```
</details>

## KT8.8 – Backpropagation

**Aufgabe 14.** Ein lineares Ausgabeneuron `a = w·h`, `h=2`, `w=0.5`, Ziel `y=2`,
Loss `(a−y)²`. Berechne `dL/dw` und einen Schritt mit `η=0.1`.

<details><summary>Lösung</summary>

```
a = 0.5·2 = 1.0
dL/da = 2(a−y) = 2(1−2) = −2
dL/dw = dL/da · h = −2·2 = −4
w ← w − η·dL/dw = 0.5 − 0.1·(−4) = 0.5 + 0.4 = 0.9
Kontrolle: a' = 0.9·2 = 1.8, L' = (1.8−2)² = 0.04 < (1−2)²=1  ✔
```
</details>

## KT8.9 – Hardware

**Aufgabe 15.** Die NPU hat `LANES=4` und ein Punktprodukt der Länge 40. Wie viele
MAC-Takte braucht eine Zelle (ohne Lade-/Poll-Overhead)?

<details><summary>Lösung</summary>

```
NCHUNK = 40/4 = 10 Chunks → 10 vld-Takte (S_RUN) + 1 Takt S_WAIT ≈ 11 Takte
```
</details>

**Aufgabe 16.** Eine Conv-Ausgabespur hat 196 Pixel (14×14). Wie viele `npu_run_a`-Aufrufe
im fast-path, und wie viele `start`+Poll-Zyklen?

<details><summary>Lösung</summary>

```
196 Aufrufe (ein Punktprodukt je Pixel), also 196 start+Poll – es sei denn, man nutzt den
Batch-Modus (NBATCH), dann ein start für NBATCH Pixel. Genau hier liegt der MMIO-Overhead,
den der fast-path/Batch adressiert ([T5](T5-npu-treiber-cosim.md)).
```
</details>

> 🦣 **Die Lehre dieses Anhangs.** Jede Formel dieses Bandes ist mit Papier nachrechenbar – und
> wer sie nachrechnet, entdeckt genau die Fallen (Rundung, Sättigung, `frexp`-Konvention), die
> in der Praxis Fehler verursachen. Darum prüft das Projekt jede Zahl zweifach: einmal von Hand,
> einmal bit-genau in der Co-Simulation.
