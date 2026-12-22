# W1 – Workshop: Vom Neuron zur NPU (mit Aufgaben und Lösungen)

Dieser Workshop führt in fünf Teilen durch den **ganzen** Band – praktisch, mit Aufgaben zum
Selbermachen und ausklappbaren Lösungen. Anders als die Übungssammlungen
([KT8](KT8-rechenuebungen.md), [KT19](KT19-rechenuebungen-teil2.md)) ist er **geführt**: Jeder
Teil baut auf dem vorigen auf und endet in einem kleinen Projekt, das alles zusammenbringt.
Rechne mit Papier, tippe den Code in Jupyter ([T8](T8-jupyter-lab.md)), und klappe die Lösung
erst nach eigenem Versuch auf.

> **Was du brauchst:** Papier und Stift für Teil 1–3; Python mit TensorFlow (oder NPU Studio,
> [T7](T7-npu-studio-ide.md)) für Teil 2 und 5; die NPU-Co-Sim ([T5](T5-npu-treiber-cosim.md))
> für Teil 4 (optional).

---

## Teil 1 – Grundlagen: das Neuron

**Aufgabe 1.1.** Ein Neuron mit `w=[0.4, −0.3, 0.5]`, `b=0.1`, ReLU. Berechne die Ausgabe für
`x=[1, 2, 1]`.

<details><summary>Lösung 1.1</summary>

```
z = 0.4·1 + (−0.3)·2 + 0.5·1 + 0.1 = 0.4 − 0.6 + 0.5 + 0.1 = 0.4
a = ReLU(0.4) = 0.4
```
</details>

**Aufgabe 1.2.** Dasselbe Neuron, `x=[0, 3, 0]`. Was passiert?

<details><summary>Lösung 1.2</summary>

```
z = 0 + (−0.3)·3 + 0 + 0.1 = −0.9 + 0.1 = −0.8
a = ReLU(−0.8) = 0        (negativ → ReLU klemmt auf 0)
```
Dieses Neuron „feuert" bei dieser Eingabe nicht – ein Drittel aller ReLU-Neuronen ist in der
Praxis oft inaktiv (das hält die Rechnung dünn).
</details>

**Aufgabe 1.3.** Eine ganze Schicht: `W=[[0.4,−0.3,0.5],[−1.0,0.2,0.1]]`, `b=[0.1,0.0]`, ReLU,
`x=[1,2,1]`. Berechne beide Ausgänge.

<details><summary>Lösung 1.3</summary>

```
Neuron 0: z0 = 0.4 − 0.6 + 0.5 + 0.1 = 0.4   → ReLU = 0.4
Neuron 1: z1 = −1.0 + 0.4 + 0.1 + 0.0 = −0.5 → ReLU = 0.0
Ausgabe = [0.4, 0.0]
```
Eine Schicht = ein Matrix×Vektor + Bias + ReLU ([KT3.3](KT3-lineare-algebra-tensoren.md)).
</details>

**Aufgabe 1.4 (Backprop von Hand).** Ein lineares Ausgabeneuron `a=w·h`, `h=3`, `w=0.2`, Ziel
`y=1`, Loss `(a−y)²`, `η=0.1`. Ein Lernschritt – wie groß ist `w` danach, und sank der Loss?

<details><summary>Lösung 1.4</summary>

```
a = 0.2·3 = 0.6 ;  L = (0.6−1)² = 0.16
dL/da = 2(a−y) = 2(−0.4) = −0.8
dL/dw = dL/da·h = −0.8·3 = −2.4
w ← 0.2 − 0.1·(−2.4) = 0.2 + 0.24 = 0.44
Kontrolle: a' = 0.44·3 = 1.32, L' = (1.32−1)² = 0.1024 < 0.16  ✔ gesunken
```
Genau das macht `fit` millionenfach ([T0.4](T0-einfuehrung-tensorflow.md),
[KT2](KT2-backpropagation-herleitung.md)).
</details>

---

## Teil 2 – Ein Modell in Keras (Jupyter)

**Aufgabe 2.1.** Baue in Jupyter ([T8](T8-jupyter-lab.md)) ein MLP (kein CNN) für MNIST:
`Flatten → Dense(64, relu) → Dense(10)`. Wie viele Parameter hat es?

<details><summary>Lösung 2.1</summary>

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input((28,28,1)),
    tf.keras.layers.Flatten(),                       # 784
    tf.keras.layers.Dense(64, activation="relu"),    # 784·64+64 = 50240
    tf.keras.layers.Dense(10),                       # 64·10+10 = 650
])
model.summary()     # Total: 50.890 Parameter
```
Rechnung: `784·64+64 + 64·10+10 = 50240 + 650 = 50.890`.
</details>

**Aufgabe 2.2.** Trainiere es 3 Epochen. Welche Test-Genauigkeit erwartest du ungefähr, und ist
dieses Netz NPU-tauglich?

<details><summary>Lösung 2.2</summary>

```python
model.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])
model.fit(xtr, ytr, validation_data=(xte,yte), epochs=3, batch_size=128)
# ~97–98 % Test-Genauigkeit
```
NPU-tauglich? **Ja** – nur `Dense`+ReLU (Punktprodukte). Aber mit 50.890 Gewichten schon 12×
größer als unser CNN (4.266). Für MNIST überflüssig groß ([KT41](KT41-schwerere-aufgaben.md)).
</details>

**Aufgabe 2.3.** Ändere die verdeckte Schicht von `Dense(64)` auf `Dense(16)`. Was passiert mit
Parameterzahl und (vermutlich) Genauigkeit?

<details><summary>Lösung 2.3</summary>

```
Parameter: 784·16+16 + 16·10+10 = 12554 + 170 = 12.724  (viel kleiner)
Genauigkeit: ~95–96 % (etwas niedriger – weniger Kapazität)
```
Der Kompromiss „klein vs. genau" in Aktion ([T1.16](T1-modell-erstellen.md)). Kleiner ist für die
NPU oft besser, solange die Genauigkeit reicht.
</details>

**Aufgabe 2.4.** Warum ist bei `loss` die Option `from_logits=True` gesetzt, obwohl die letzte
Schicht keine Softmax hat?

<details><summary>Lösung 2.4</summary>

Genau *weil* keine Softmax da ist: Die letzte Schicht liefert rohe Logits. `from_logits=True` sagt
der Loss-Funktion, dass sie die Softmax **intern** (numerisch stabil) anwenden soll
([T1.5](T1-modell-erstellen.md), [KT21.3](KT21-softmax-wahrscheinlichkeiten.md)). Zum Entscheiden
braucht man die Softmax dann gar nicht – `argmax` über die Logits genügt.
</details>

---

## Teil 3 – Quantisierung

**Aufgabe 3.1.** Ein Aktivierungstensor reicht von `−0.5` bis `+2.0`. Berechne `S` und `Z` für
asymmetrische INT8-Quantisierung.

<details><summary>Lösung 3.1</summary>

```
Spanne = 2.0 − (−0.5) = 2.5
S = 2.5/255 = 0.009804
Z = round(−min/S) − 128 = round(0.5/0.009804) − 128 = 51 − 128 = −77
```
</details>

**Aufgabe 3.2.** Quantisiere mit diesem `S`, `Z` den Wert `r=1.0` nach INT8 und zurück. Wie groß
ist der Fehler?

<details><summary>Lösung 3.2</summary>

```
q = round(1.0/0.009804) + (−77) = round(102) − 77 = 25
zurück: r' = S·(q−Z) = 0.009804·(25+77) = 0.009804·102 = 1.000  ✔ (hier fast exakt)
```
Der Fehler ist höchstens eine halbe Stufe (`S/2 ≈ 0.005`) – vernachlässigbar
([T2.2](T2-tflite-int8-quantisierung.md)).
</details>

**Aufgabe 3.3.** Für eine Schicht gilt `S_in=0.02`, `S_w=0.01`, `S_out=0.04`. Berechne den realen
Multiplikator `M` und zerlege ihn mit `quantize_multiplier`.

<details><summary>Lösung 3.3</summary>

```
M = (0.02·0.01)/0.04 = 0.0002/0.04 = 0.005
frexp(0.005): 0.005 = 0.64·2⁻⁷  →  frac=0.64, exp=−7
M0q = round(0.64·2³¹) = 1374389535 ,  shift = −7
```
Genau wie in [T2.6](T2-tflite-int8-quantisierung.md). Immer gegen `quantize.py` gegenprüfen.
</details>

**Aufgabe 3.4.** Ein Bias ist `bias_float = 0.5`. In welcher Skala wird er als INT32 abgelegt, und
wie groß ist der Wert? (Nutze `S_in`, `S_w` aus 3.3.)

<details><summary>Lösung 3.4</summary>

```
Der Bias lebt in der Akkumulator-Skala S_in·S_w = 0.0002.
BIAS = round(0.5/0.0002) = 2500
```
**Nicht** in `S_out`! Der Bias wird vor der Requantisierung zum Akkumulator addiert
([T2.11](T2-tflite-int8-quantisierung.md)) – der häufigste Quant-Fehler.
</details>

---

## Teil 4 – Hardware und NPU

**Aufgabe 4.1.** Packe die INT8-Werte `[3, −2, 5, −1]` mit `npu_pack4` in ein 32-Bit-Wort (hex).

<details><summary>Lösung 4.1</summary>

```
Lane 0 = 3  = 0x03  → Bits [7:0]
Lane 1 = −2 = 0xFE  → Bits [15:8]
Lane 2 = 5  = 0x05  → Bits [23:16]
Lane 3 = −1 = 0xFF  → Bits [31:24]
Wort = 0xFF05FE03
```
Vorzeichen beachten: `−2` ist `0xFE`, `−1` ist `0xFF` (Zweierkomplement,
[KT27.4](KT27-zahlensysteme-bits.md)).
</details>

**Aufgabe 4.2.** Die NPU rechnet ein Punktprodukt `A·W` mit `A=[1,2,3,4]`, `W=[1,1,1,1]`, Shift 0,
kein ReLU, kein Bias. Was liefert `ACC` und `RESULT`? (Das ist der `npu!`-Selbsttest.)

<details><summary>Lösung 4.2</summary>

```
ACC = 1·1 + 2·1 + 3·1 + 4·1 = 10
RESULT = sat8(10 >> 0) = 10
```
Genau der Selbsttest aus [T6.8](T6-modell-aufs-board.md)/[KT7.3](KT7-vollstaendige-listings.md).
Kommen `acc=10, RESULT=10` über die Konsole zurück, lebt der MMIO-Pfad zum DSP.
</details>

**Aufgabe 4.3.** Ein Punktprodukt der Länge 24 soll gerechnet werden. Wie viele 4er-Chunks
(`NCHUNK`), und wie viele MAC-Takte (ohne Lade-/Poll-Overhead)?

<details><summary>Lösung 4.3</summary>

```
NCHUNK = 24/4 = 6 Chunks → 6 vld-Takte (S_RUN) + 1 Takt S_WAIT ≈ 7 Takte
```
([T4.7](T4-npu-hardware.md), [KT19.3](KT19-rechenuebungen-teil2.md))
</details>

**Aufgabe 4.4.** Eine 3×3-Faltung (1 Kanal) soll über ein 5×5-Bild laufen (valid, Stride 1). Wie
viele Ausgabepixel, also wie viele `npu_cell`-Aufrufe, und welche Länge hat jedes Punktprodukt?

<details><summary>Lösung 4.4</summary>

```
Ausgabegröße: (5−3)+1 = 3 → 3×3 = 9 Pixel → 9 npu_cell-Aufrufe
Länge je Punktprodukt: 3·3·1 = 9 (NCHUNK = 9/4 → aufgerundet, mit Nullauffüllung, oder len Vielfaches von 4)
```
([KT4.3](KT4-faltung-im-detail.md)/[KT4.5](KT4-faltung-im-detail.md)). Die 9 Aufrufe sind die CPU-
Orchestrierung; das Punktprodukt rechnet die NPU.
</details>

---

## Teil 5 – Mini-Projekt: ein Zwei-Klassen-Erkenner

Jetzt alles zusammen. Ziel: Ein Netz, das „gerade" von „ungerade" Ziffern unterscheidet (2
Klassen) – klein genug, um es end-to-end durchzuspielen.

**Aufgabe 5.1 – Daten umlabeln.** Mache aus den MNIST-Labels 0–9 zwei Klassen (gerade=0,
ungerade=1).

<details><summary>Lösung 5.1</summary>

```python
ytr2 = (ytr % 2).astype("int32")      # 0 gerade, 1 ungerade
yte2 = (yte % 2).astype("int32")
```
</details>

**Aufgabe 5.2 – Modell.** Baue ein winziges CNN mit **2** Ausgängen und trainiere 3 Epochen.

<details><summary>Lösung 5.2</summary>

```python
m = tf.keras.Sequential([
    tf.keras.layers.Input((28,28,1)),
    tf.keras.layers.Conv2D(4,3,strides=2,padding="same",activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(2),
])
m.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])
m.fit(xtr, ytr2, validation_data=(xte,yte2), epochs=3, batch_size=128)
# ~96–97 % – gerade/ungerade ist leichter als 10 Klassen
```
</details>

**Aufgabe 5.3 – Quantisieren.** Quantisiere es auf INT8 und prüfe, ob die Genauigkeit hält.

<details><summary>Lösung 5.3</summary>

```python
conv = tf.lite.TFLiteConverter.from_keras_model(m)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = lambda: ([xtr[i:i+1]] for i in range(200))
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type = conv.inference_output_type = tf.int8
tfl = conv.convert()
# INT8-Genauigkeit wie in T8.11 prüfen → ~gleich (−0,x %)
```
</details>

**Aufgabe 5.4 – Hardware-Weg skizzieren.** Beschreibe in Worten, wie dieses Modell auf der NPU
läuft – welche Schicht macht die NPU, welche die CPU?

<details><summary>Lösung 5.4</summary>

```
Conv (4 Filter): je Ausgabepixel+Kanal ein Punktprodukt  → NPU (npu_cell/npu_run_a)
  - im2col (Fenster schneiden)                            → CPU
  - ReLU                                                  → CPU (oder CFG-Bit)
Flatten                                                   → CPU (nur Umordnen)
Dense (2 Logits): 2 Punktprodukte                         → NPU
Argmax (gerade/ungerade)                                  → CPU
```
Dieselbe Arbeitsteilung wie beim großen CNN ([KT11](KT11-mnist-bild-end-to-end.md),
[T5.2](T5-npu-treiber-cosim.md)) – nur kleiner. Das zeigt: Der Weg ist allgemein.
</details>

**Aufgabe 5.5 – Transfer.** Welche drei Entwurfsregeln aus [T1.11](T1-modell-erstellen.md) hast du
in 5.2 befolgt, damit das Modell NPU-tauglich ist?

<details><summary>Lösung 5.5</summary>

```
1. Nur Conv2D/Dense (Punktprodukte).
2. Nur ReLU (ein Vergleich, INT8-freundlich).
3. Klein gehalten (wenige Filter, kleine Dense → passt on-chip).
```
Mit diesen Regeln ist fast jedes kleine Klassifikationsnetz NPU-tauglich – vom Ziffern-Erkenner
über gerade/ungerade bis Keyword-Spotting ([KT25](KT25-zweites-modell-keyword.md)).
</details>

---

## Abschluss: der Lernpfad des Workshops

```mermaid
flowchart LR
  T1["Teil 1<br/>Neuron, Schicht, Backprop"] --> T2["Teil 2<br/>Keras-Modell"]
  T2 --> T3["Teil 3<br/>Quantisierung"] --> T4["Teil 4<br/>NPU-Hardware"]
  T4 --> T5["Teil 5<br/>Mini-Projekt end-to-end"]
```

Wer alle fünf Teile geschafft hat, hat den ganzen Band praktisch durchlaufen: ein Neuron von
Hand, ein Modell in Keras, die INT8-Mathematik, den Hardware-Pfad und ein eigenes kleines
Projekt. Für mehr Übung: [KT8](KT8-rechenuebungen.md) und [KT19](KT19-rechenuebungen-teil2.md)
(reine Aufgabensammlungen) sowie das Projekt-Rezept [KT42](KT42-eigenes-projekt-rezept.md).

> 🦣 **Die Lehre dieses Workshops.** Verstehen kommt vom Tun: ein Neuron rechnen, ein Netz bauen,
> quantisieren, die Hardware füttern, ein eigenes Projekt durchziehen. Jede Aufgabe ist klein,
> jede Lösung nachrechenbar – und am Ende hast du den Weg vom Neuron zur NPU nicht nur gelesen,
> sondern selbst gegangen. 🦣
