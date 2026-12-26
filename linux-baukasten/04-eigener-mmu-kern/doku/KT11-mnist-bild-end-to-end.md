# KT11 – Ein MNIST-Bild von Anfang bis Ende

Dieser Anhang nimmt **ein** konkretes Bild – eine handgeschriebene „7" – und verfolgt es durch
das ganze quantisierte Netz: von den rohen Pixeln bis zur erkannten Ziffer. Jede Zwischenstufe
mit Zahlen. Wer dieses eine Beispiel versteht, versteht die gesamte Inferenz-Kette von
[T1](T1-modell-erstellen.md) bis [T6](T6-modell-aufs-board.md).

## KT11.1 – Das Eingabebild

Unsere „7" als 28×28-Graustufen (Ausschnitt, `.`=0, Ziffern = Helligkeit/28):

```
Zeile 2:  . . . 9 9 9 9 9 9 9 9 9 . . .      (der obere Querstrich)
Zeile 3:  . . . 9 9 9 9 9 9 9 9 9 . . .
Zeile 4:  . . . . . . . . . 8 9 9 . . .
Zeile 6:  . . . . . . . . 9 9 7 . . . .      (der Abstrich nach links-unten)
Zeile 8:  . . . . . . 9 9 8 . . . . . .
Zeile 10: . . . . . 9 9 7 . . . . . . .
Zeile 12: . . . 9 9 8 . . . . . . . . .
```

Jede Zahl ist ein `uint8` 0…255 (hier /28 skaliert zum Anschauen). **Das ist der Eingabetensor**
der Form `[28, 28, 1]`.

## KT11.2 – Vorverarbeitung (float, dann INT8)

**Normieren** (`/255`): aus `0…255` wird `0.0…1.0`. Der Querstrich-Pixel `230` wird `0.902`.

**INT8-quantisieren** mit den Eingabe-Parametern des Modells (`S_in=0.0039`, `Z_in=−128`, das
übliche „0…1 auf −128…127"):
```
q_in = round(0.902 / 0.0039) + (−128) = round(231) − 128 = 103
leerer Pixel (0.0): round(0) − 128 = −128
```
Jetzt ist das Bild ein INT8-Tensor – genau, was ins A-Scratchpad der NPU geht.

## KT11.3 – Conv0: ein Ausgabepixel vollständig

Conv0 hat 4 Filter 3×3 (1 Eingangskanal), `stride=2`, `same`. Wir rechnen **einen**
Ausgabepixel von Filter 0 an Position (1,1), wo das Fenster den oberen Querstrich trifft.

Filtergewichte (INT8, symmetrisch, `S_w=0.0079`) und das 3×3-Fenster `q_in`:
```
Filter0 q_w:        Fenster q_in (um den Querstrich):
[ 20  40  20 ]      [ 103  103  103 ]
[  0   0   0 ]      [ 103  103  103 ]
[−20 −40 −20 ]      [−128 −128 −128 ]
```
Akkumulieren (`Z_w=0`, also `acc = Σ q_w·(q_in−Z_in)`, `Z_in=−128`):
```
obere Reihe:  20·(103+128) + 40·(103+128) + 20·(103+128) = (20+40+20)·231 = 80·231 = 18480
mittlere:     0
untere Reihe: −20·0 + −40·0 + −20·0 = 0    (q_in=−128 → q_in−Z_in=0)
acc = 18480 + 0 + 0 = 18480
```
Dieser Filter ist ein **Kanten-Detektor** (oben positiv, unten negativ): Am waagerechten
Strich schlägt er kräftig an (`acc=18480`), an einer leeren Stelle wäre `acc≈0`. Genau das
sollen Faltungsfilter tun – lokale Muster finden.

## KT11.4 – Requantisieren + ReLU

Conv0 hat (per-axis) für Filter 0 etwa `M=0.0012` → `quantize_multiplier`:
```
frexp(0.0012): frac≈0.6144, exp=−9  →  M0q≈1319413953, shift=−9
mbqm(18480 + bias, M0q, −9) ≈ round(18480·0.0012) = round(22.18) = 22
q_out = 22 + Z_out(0) = 22  →  ReLU: 22 > 0, bleibt 22  →  clamp = 22
```
Der Ausgabepixel ist `22` (INT8). Negative Akkumulatoren (z. B. an einer „verkehrten" Kante)
würden durch ReLU zu `0`. So entsteht die erste Feature-Map: `14×14×4`, lauter solcher
Zahlen.

## KT11.5 – Conv1, Flatten, Dense

**Conv1** (8 Filter 3×3×4, stride 2) wiederholt das Spiel auf der `14×14×4`-Feature-Map →
`7×7×8`. Jeder Ausgabepixel ist jetzt ein Punktprodukt über `3·3·4=36` Werte – die NPU rechnet
es in `NCHUNK=9` Takten. Die Filter dieser Schicht kombinieren die Kanten aus Conv0 zu
komplexeren Mustern (Ecken, Kurvenstücke).

**Flatten:** `7·7·8 = 392` Zahlen in eine Reihe.

**Dense(10):** 10 Neuronen, jedes ein Punktprodukt über 392 Werte. Für die Klasse „7" (Neuron
7) sind die Gewichte so gelernt, dass sie auf genau die Merkmale einer 7 ansprechen:
```
acc_7 = Σ_{i=0..391} q_w7[i]·(q_in[i] − Z_in) + BIAS_7   (INT32)
      ≈ ... = großer positiver Wert
nach Requant + Z_out:  Logit q_out[7] = 94   (INT8, der höchste)
```
Die anderen neun Logits bleiben klein oder negativ.

## KT11.6 – Argmax: die Entscheidung

```
Logits (INT8): [−40, −12, 3, −8, −25, −3, −44, 94, 7, 31]
                 0    1   2   3    4   5    6   7  8   9
argmax = 7   →  das Netz erkennt eine "7"  ✔
```
`argmax` rechnet die CPU (kein Punktprodukt). Optional macht `softmax` aus den Logits
Wahrscheinlichkeiten – aber für die *Entscheidung* genügt der größte Logit.

## KT11.7 – Die ganze Reise in einer Tabelle

| Stufe | Tensor-Form | Beispielwert | Wer rechnet |
|---|---|---|---|
| Rohbild | 28×28×1 (uint8) | Pixel 230 | – |
| Normiert | 28×28×1 (float) | 0.902 | CPU |
| Quantisiert | 28×28×1 (INT8) | 103 | CPU |
| Conv0+ReLU | 14×14×4 (INT8) | 22 | **NPU** (MAC+Requant), CPU (im2col/ReLU) |
| Conv1+ReLU | 7×7×8 (INT8) | … | **NPU** + CPU |
| Flatten | 392 (INT8) | … | CPU |
| Dense | 10 Logits (INT8) | 94 bei „7" | **NPU** + CPU |
| Argmax | 1 Zahl | 7 | CPU |

Man sieht die Arbeitsteilung des ganzen Bandes an einem Bild: Die **NPU** macht die
Punktprodukte (das Rechenintensive), die **CPU** orchestriert (im2col, ReLU, Pooling, Argmax).
Und jede Zahl ist bit-genau dieselbe wie in TensorFlow Lite – das ist in
[T5](T5-npu-treiber-cosim.md) bewiesen.

> 🦣 **Die Lehre dieses Anhangs.** Eine Inferenz ist kein undurchsichtiger Sprung von Pixeln zu
> einer Ziffer, sondern eine Kette nachrechenbarer Schritte: normieren, quantisieren, falten,
> requantisieren, ReLU, wieder falten, verdichten, 10 Punktprodukte, Maximum. An einem Bild
> durchgerechnet verliert „neuronales Netz" jeden Rest von Magie.
