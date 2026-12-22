# KT4 – Faltung (Convolution) im Detail

Die Faltung ist das Arbeitspferd der Bildverarbeitung in neuronalen Netzen – und der Grund,
warum die NPU `im2col` braucht ([T5](T5-npu-treiber-cosim.md)). Dieser Anhang erklärt sie
gründlich: Fenster, Stride, Padding, Mehrkanal, die Ausgabegrößen-Formel und ein
komplett durchgerechnetes `im2col`-Beispiel.

## KT4.1 – Die Grundidee: ein gleitendes Skalarprodukt

Statt jedes Pixel mit jedem Neuron zu verbinden (Dense – viel zu viele Gewichte), schiebt
eine Faltung ein kleines Fenster (den **Filter** / **Kernel**, z. B. 3×3) über das Bild und
rechnet an jeder Position ein **Skalarprodukt** aus Fensterinhalt und Filtergewichten:

```
Eingabe 4×4          Filter 3×3         ein Ausgabepixel
 1 2 3 0             1 0 1              Fenster oben-links:
 4 5 6 1             0 1 0              1·1+2·0+3·1 +
 7 8 9 2             1 0 1              4·0+5·1+6·0 +
 0 1 2 3                                7·1+8·0+9·1
                                       = 1+3+5+7+9 = 25
```

Der Filter lernt ein **lokales Muster** (Kante, Ecke, Textur). Weil derselbe Filter überall
angewandt wird (**Parameter-Sharing**), erkennt er sein Muster an *jeder* Stelle und braucht
nur `3×3=9` Gewichte statt Tausender. Das ist der zweite große Trick (neben der Lokalität),
der Faltungsnetze so sparsam macht.

## KT4.2 – Stride und Padding

- **Stride `s`:** um wie viele Pixel das Fenster je Schritt springt. `s=1` tastet jede
  Position ab, `s=2` jede zweite (und halbiert die Auflösung – genau was unser MNIST-CNN mit
  `strides=2` tut, [T1](T1-modell-erstellen.md)).
- **Padding:** Was am Rand? **`valid`** = kein Rand, das Fenster bleibt im Bild (Ausgabe
  schrumpft). **`same`** = Bild mit Nullen umranden, sodass die Ausgabe (bei `s=1`) **gleich
  groß** bleibt.

```
valid (3×3 auf 4×4):          same (3×3 auf 4×4, 1 Nullrand):
Ausgabe 2×2                   0 0 0 0 0 0
(Fenster passt nur 2×2-mal)   0 1 2 3 0 0   -> Ausgabe 4×4
                              0 4 5 6 1 0
                              ...
```

## KT4.3 – Die Ausgabegrößen-Formel

Für eine Eingabe der Kantenlänge `W`, Filtergröße `K`, Padding `P`, Stride `S`:

```
W_out = floor( (W − K + 2P) / S ) + 1
```

**Beispiele (unser CNN):**
```
Conv1: W=28, K=3, same (P=1), S=2  →  (28−3+2)/2 + 1 = 27/2→13 +1 = 14   ✔ 14×14
Conv2: W=14, K=3, same (P=1), S=2  →  (14−3+2)/2 + 1 = 13/2→6  +1 = 7    ✔  7×7
```

Diese Formel erklärt jede Form in `model.summary()` – wer sie kennt, debuggt
Form-Fehler in Sekunden.

## KT4.4 – Mehrere Kanäle und mehrere Filter

Echte Bilder haben Kanäle (RGB = 3), und Zwischenschichten haben viele. Ein Filter ist dann
**so tief wie die Eingabe**: Bei `C_in` Eingangskanälen ist ein 3×3-Filter in Wahrheit
`3×3×C_in` Gewichte, und das Skalarprodukt läuft über alle Kanäle zugleich. Mit `C_out`
Filtern entstehen `C_out` Ausgabekanäle:

```
Gewichtszahl einer Conv-Schicht = C_out × (K × K × C_in) + C_out  (Bias)
Conv2 unseres CNN:  8 × (3×3×4) + 8 = 8×37 = 296       ✔ (vgl. T1.4)
```

```mermaid
flowchart LR
  IN["Eingabe<br/>H×W×C_in"] --> F["C_out Filter<br/>je K×K×C_in"]
  F --> OUT["Ausgabe<br/>H_out×W_out×C_out"]
```

## KT4.5 – `im2col`: Faltung als eine große Matrixmultiplikation

Der Trick, der die Faltung auf unsere NPU bringt: Man schneidet **jedes** Fenster als Spalte
heraus und stapelt sie zu einer Matrix – dann ist die ganze Faltung *ein* Matrixprodukt
`Filter × Patches`. Durchgerechnet an einem 1-Kanal-Beispiel, Filter 2×2, Stride 1,
Eingabe 3×3:

```
Eingabe:        Filter (2×2):     Fensterpositionen (4 Stück, valid):
 1 2 3           w = [a b          P0=[1 2    P1=[2 3
 4 5 6                c d]             4 5]       5 6]
 7 8 9                             P2=[4 5    P3=[5 6
                                      7 8]       8 9]
```

**im2col** macht aus jedem Fenster eine Spalte (zeilenweise ausgerollt):
```
         P0  P1  P2  P3
cols =  [ 1   2   4   5 ]   <- Pixel (0,0) jedes Fensters
        [ 2   3   5   6 ]   <- Pixel (0,1)
        [ 4   5   7   8 ]   <- Pixel (1,0)
        [ 5   6   8   9 ]   <- Pixel (1,1)
Filter als Zeile:  w = [a b c d]
Faltung = w · cols = [a+2b+4c+5d, 2a+3b+5c+6d, 4a+5b+7c+8d, 5a+6b+8c+9d]
```

Jede Spalte von `cols` ist genau ein `A`-Patch, den der Treiber ins A-Scratchpad schreibt
([T5](T5-npu-treiber-cosim.md)); `w` sind die Gewichte im W-Scratchpad. **Ein Punktprodukt
pro Ausgabepixel** – exakt die NPU-Zelle. Die CPU macht das `im2col` (Fenster schneiden), die
NPU das Skalarprodukt. Und weil `im2col` ~84 % der Zeit kostet ([T5](T5-npu-treiber-cosim.md)),
wäre ein Hardware-`im2col`-Adressgenerator der nächste sinnvolle Schritt.

## KT4.6 – Pooling: verkleinern ohne Gewichte

Nach Faltungen verdichtet man oft mit **MaxPooling**: ein Fenster (z. B. 2×2) gleitet übers
Bild und nimmt jeweils das **Maximum**. Keine Gewichte, nur Auswahl:
```
 1 3 | 2 4        2×2-MaxPool, Stride 2:
 5 2 | 1 0    ->   [5  4]
 ----+----         [8  7]
 6 8 | 3 7
 1 2 | 7 5
```
Das macht das Netz robuster gegen kleine Verschiebungen und halbiert die Datenmenge. In
unserer Pipeline rechnet das die CPU (kein Punktprodukt → kein NPU-Job), genau wie ReLU und
Argmax.

## KT4.7 – Warum Faltung statt Dense bei Bildern

Eine Dense-Schicht auf ein 28×28-Bild bräuchte `784·m` Gewichte je Schicht und würde die
*Position* jedes Pixels fest einlernen. Eine Faltung:

- braucht nur `K·K·C_in` Gewichte pro Filter (Parameter-Sharing),
- erkennt Muster **positionsunabhängig** (ein Filter für „Kante" gilt überall),
- und baut Hierarchien auf (Kanten → Ecken → Formen → Ziffern), je tiefer, desto abstrakter.

Deshalb ist unser MNIST-Netz ein **CNN** und keine reine Dense-Kette – und deshalb lohnt die
NPU, die genau diese vielen kleinen Skalarprodukte beschleunigt.

> 🦣 **Die Lehre dieses Anhangs.** Faltung ist ein gleitendes Skalarprodukt mit geteilten
> Gewichten. Stride und Padding steuern die Ausgabegröße (eine einzige Formel); Mehrkanal und
> viele Filter machen Tiefe. Der `im2col`-Trick verwandelt das Ganze in Matrixprodukte aus
> lauter NPU-Zellen – die Brücke von der Bildmathematik zur selbstgebauten Hardware.
