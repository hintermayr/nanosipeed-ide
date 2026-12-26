# T0 – Was ist TensorFlow? Eine Reise vom Neuron bis zur Mammut-NPU

Dieser Band hat ein kühnes Ziel: Wir bauen ein neuronales Netz, trainieren es mit
TensorFlow, schrumpfen es mit TensorFlow Lite auf winzige Ganzzahlen – und lassen es dann
auf **unserer eigenen Hardware** rechnen, einem selbstgebauten INT8-Beschleuniger („NPU")
neben dem selbstgebauten RISC-V-Linux-Prozessor auf dem Tang Nano 20K. Vom Python-Modell
auf dem PC bis zum DSP-Block im FPGA – der ganze Weg, Schritt für Schritt.

Bevor wir Hardware anfassen, muss aber eine Frage sitzen: **Was ist dieses „TensorFlow"
eigentlich, und was passiert in einem neuronalen Netz?** Dieses Kapitel beantwortet das
von Grund auf – mit kleinen Zahlenbeispielen, die man mit Bleistift nachrechnen kann. Wer
den Stoff schon kennt, blättert zu [T2](T2-tflite-int8-quantisierung.md) (Quantisierung)
oder [T4](T4-npu-hardware.md) (die Hardware).

## T0.1 – Die eine Idee: aus Zahlen Zahlen machen, und das „Wie" lernen

Ein klassisches Programm schreibt der Mensch: „wenn Pixel hell, dann …". Ein neuronales
Netz dreht das um. Man gibt ihm **Beispiele** (Bild → „das ist eine 7") und lässt es die
Regel **selbst finden**. Am Ende ist das Netz nur eine lange Kette von Multiplikationen und
Additionen mit ein paar Millionen fest eingestellten Zahlen – den **Gewichten**. Diese
Gewichte sind das, was gelernt wurde.

Das ist die ganze Magie, und sie ist überraschend bodenständig: Ein neuronales Netz ist
eine **Funktion** `y = f(x)`, die aus einer Eingabe `x` (z. B. 784 Pixelwerte) eine Ausgabe
`y` (z. B. 10 Wahrscheinlichkeiten „0".."9") rechnet. „Lernen" heißt: die Zahlen in `f` so
einstellen, dass `f` auf den Beispielen möglichst oft recht hat.

## T0.2 – Das Neuron: gewichtete Summe, Bias, Aktivierung

Der kleinste Baustein ist das **künstliche Neuron**. Es bekommt mehrere Eingaben
`x₁, x₂, …, xₙ`, hat für jede ein **Gewicht** `w₁, …, wₙ` und einen **Bias** `b`, und rechnet:

```
z = w₁·x₁ + w₂·x₂ + … + wₙ·xₙ + b          (gewichtete Summe)
a = φ(z)                                     (Aktivierung)
```

Die **gewichtete Summe** `z` ist ein Punktprodukt – genau die Operation, die unser
NPU-Beschleuniger später in Hardware rechnet (merken Sie sich das Wort **Punktprodukt**, es
ist der rote Faden dieses Bandes). `φ` ist eine **Aktivierungsfunktion**, die
Nichtlinearität hereinbringt – ohne sie wäre jedes noch so tiefe Netz nur eine einzige
lineare Abbildung. Die mit Abstand häufigste ist **ReLU**:

```
ReLU(z) = max(0, z)      (negatives wird 0, positives bleibt)
```

**Mikro-Beispiel zum Mitrechnen.** Ein Neuron mit zwei Eingaben, Gewichten `w = [0.5, -1.0]`,
Bias `b = 0.2`, Eingabe `x = [3, 1]`:

```
z = 0.5·3 + (-1.0)·1 + 0.2 = 1.5 - 1.0 + 0.2 = 0.7
a = ReLU(0.7) = 0.7
```

Das war ein Neuron. Ein Netz ist nichts weiter als **viele davon, in Schichten gestapelt**.

## T0.3 – Warum „Tensor"? Schichten als Matrix-Mathematik

Eine **Schicht** (engl. *layer*) ist eine Reihe von Neuronen, die alle dieselben Eingaben
sehen. Hat die Schicht `m` Neuronen und `n` Eingaben, dann sind ihre Gewichte eine
`m×n`-**Matrix** `W`, die Biase ein Vektor `b`, und die ganze Schicht rechnet in einem
Rutsch:

```
z = W·x + b          (Matrix mal Vektor, plus Vektor)
a = φ(z)
```

Genau hier kommt der Name her: Die Daten, die durch ein Netz fließen, sind **Tensoren** –
der Sammelbegriff für Zahl (0D), Vektor (1D), Matrix (2D) und höherdimensionale Gitter. Ein
Stapel von 32 Graustuffenbildern à 28×28 Pixel ist ein 4D-Tensor der Form
`[32, 28, 28, 1]` (Batch, Höhe, Breite, Kanal). **„TensorFlow" heißt wörtlich: Tensoren
fließen** durch einen Graphen von Rechenoperationen. Das ist das Bild, das dem ganzen
Framework den Namen gibt.

**Worked Example, eine ganze Schicht.** Zwei Eingaben, zwei Neuronen:

```
W = [ 0.5  -1.0 ]      b = [ 0.2 ]      x = [ 3 ]
    [ 2.0   0.5 ]           [-0.1]          [ 1 ]

z₁ = 0.5·3 + (-1.0)·1 + 0.2 = 0.7
z₂ = 2.0·3 +  0.5·1  - 0.1  = 6.4
a  = ReLU([0.7, 6.4]) = [0.7, 6.4]
```

Hängt man mehrere solcher Schichten hintereinander (die Ausgabe `a` der einen ist die
Eingabe `x` der nächsten), entsteht ein **tiefes** neuronales Netz. Der Durchlauf von der
Eingabe zur Ausgabe heißt **Forward Pass** – und besteht, man ahnt es, fast nur aus
Punktprodukten.

### Faltung (Conv): dasselbe, nur mit Fenster

Bei Bildern will man nicht jedes Pixel mit jedem Neuron verbinden (viel zu viele Gewichte).
Eine **Faltungsschicht** (*Convolution*) schiebt stattdessen ein kleines Fenster (z. B.
3×3 Gewichte, ein **Filter**) über das Bild und rechnet an jeder Position ein Punktprodukt
aus Fensterinhalt und Filtergewichten. Ein Filter lernt so ein lokales Muster (Kante, Ecke,
Textur); viele Filter lernen viele Muster. Auch das ist – im Kern – ein Punktprodukt pro
Ausgabeposition. Dieser Trick, ein Faltungsfenster als Punktprodukt zu rechnen, heißt
**im2col** und spielt in [T4](T4-npu-hardware.md)/[T6](T6-modell-aufs-board.md) die
Hauptrolle, wenn der Kern die NPU füttert.

## T0.4 – Lernen: Verlust, Gradientenabstieg, Backpropagation

Bis jetzt waren die Gewichte Zahlen vom Himmel. Wie werden sie **gelernt**?

1. **Verlust (Loss).** Man braucht ein Maß, *wie falsch* das Netz gerade liegt. Bei
   Klassifikation nimmt man typisch die **Kreuzentropie**: Sie ist klein, wenn das Netz der
   richtigen Klasse hohe Wahrscheinlichkeit gibt, und groß, wenn nicht. Der Verlust ist
   eine einzige Zahl `L`, die vom aktuellen Satz aller Gewichte abhängt.

2. **Gradient.** Für jedes einzelne Gewicht fragt man: *Wenn ich dieses Gewicht ein winziges
   bisschen erhöhe – wird der Verlust größer oder kleiner, und wie stark?* Diese Richtung
   und Stärke ist die **Ableitung** `∂L/∂w`. Alle diese Ableitungen zusammen bilden den
   **Gradienten** – einen Vektor, der in die Richtung des steilsten Anstiegs von `L` zeigt.

3. **Schritt (Gradientenabstieg).** Man geht ein kleines Stück **entgegen** dem Gradienten
   (bergab Richtung weniger Verlust):

   ```
   w_neu = w_alt − η · ∂L/∂w          (η = Lernrate, z. B. 0.001)
   ```

4. **Backpropagation** ist der Algorithmus, der all diese Ableitungen *effizient* berechnet:
   Man schickt den Fehler von der Ausgabe rückwärts durch das Netz und nutzt die
   Kettenregel der Ableitung, Schicht für Schicht. Deshalb ist eine Trainings-Iteration ein
   **Vorwärtsdurchlauf** (rechnen) plus ein **Rückwärtsdurchlauf** (Gradienten) plus ein
   **Update** (Gewichte anpassen).

Wiederholt man das über alle Trainingsbeispiele viele Male (jede volle Runde = eine
**Epoche**), sinkt der Verlust, und die Gewichte wandern zu einer Einstellung, die die
Beispiele gut trifft. **Das ist das ganze „Training".** TensorFlow nimmt uns die Ableitungen
komplett ab (automatische Differentiation) – wir beschreiben nur das Netz und den Verlust.

> **Überanpassung (Overfitting).** Ein Netz kann die Trainingsbeispiele auch einfach
> *auswendig* lernen und bei neuen Daten versagen. Darum teilt man Daten in Training und
> Test, und misst die Güte immer auf *ungesehenen* Daten. Generalisieren, nicht auswendig
> lernen – das ist das eigentliche Ziel.

## T0.5 – TensorFlow, Keras und das Ökosystem

**TensorFlow** (Google, Open Source) ist die Maschinerie, die Tensoren durch einen
Rechengraphen schickt, Gradienten automatisch bildet und das Ganze auf CPU/GPU/TPU verteilt.
Pur ist das mächtig, aber umständlich. Darum benutzt heute praktisch jeder **Keras** – die
freundliche High-Level-API *in* TensorFlow. Ein komplettes, trainierbares Mini-Netz ist in
Keras ein paar Zeilen:

```python
import tensorflow as tf
model = tf.keras.Sequential([
    tf.keras.layers.Input((28, 28, 1)),
    tf.keras.layers.Conv2D(4, 3, strides=2, activation="relu"),  # 4 Filter 3x3
    tf.keras.layers.Conv2D(8, 3, strides=2, activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(10)])                                   # 10 Logits
model.compile(optimizer="adam",
              loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
              metrics=["accuracy"])
model.fit(x_train, y_train, epochs=5)        # <- hier passiert das Lernen aus T0.4
```

Dieses exakte Netz trainiert die IDE aus [T7](T7-npu-studio-ide.md) auf Knopfdruck. Nach
`fit` steckt das gelernte Wissen in den Gewichten – fertig ist ein **float32-Modell**.

### Die Familie: TF → TFLite → TFLite-Micro → Mammut-NPU

Ein frisch trainiertes Modell ist für die **Rechenzentrums-Welt** gemacht: 32-Bit-Fließkomma,
Gigabyte RAM, GPUs. Für kleine Geräte gibt es abgespeckte Geschwister:

```mermaid
flowchart LR
  TF["TensorFlow<br/>Training, float32<br/>PC/GPU/Cloud"]
  TFL["TensorFlow Lite<br/>Inferenz, INT8<br/>Handy / Raspberry Pi"]
  TFM["TFLite-Micro<br/>Inferenz, INT8<br/>Mikrocontroller, kB-RAM"]
  MAM["★ Mammut-NPU<br/>INT8-Kernel in HW<br/>eigener FPGA-DSP"]
  TF -->|quantisieren| TFL --> TFM
  TFL -->|Kernel-Mathematik<br/>bit-genau nachgebaut| MAM
  TFM -.Vorbild fuer.-> MAM
```

- **TensorFlow Lite (TFLite)** nimmt ein trainiertes Modell und wandelt es in ein kompaktes
  `.tflite`-Format – optional **quantisiert** auf 8-Bit-Ganzzahlen (Band-Thema [T2](T2-tflite-int8-quantisierung.md)).
- **TFLite-Micro** ist die noch kleinere Variante für Mikrocontroller ohne Betriebssystem.
- **Unsere Mammut-NPU** geht eine Stufe tiefer: Sie rechnet die INT8-Kernel (Punktprodukt +
  Requantisierung) nicht in Software, sondern in **selbstgebauter FPGA-Hardware** – und zwar
  **bit-genau** so, wie TFLite es täte. Genau diese bit-genaue Übereinstimmung ist das, was
  die Ko-Simulation in [T5](T5-npu-treiber-cosim.md) beweist.

## T0.6 – Warum überhaupt Ganzzahlen? (Der Grund für den ganzen Band)

Fließkomma ist bequem, aber auf kleiner Hardware teuer: 32-Bit-Multiplizierer fressen
Logik, Fließkomma-Einheiten noch mehr, und 32-Bit-Gewichte fressen Speicher. **INT8**
(8-Bit-Ganzzahl, −128…127) ist das süße Mittel:

- **4× weniger Speicher** als float32 (ein Byte statt vier pro Gewicht).
- **Ganzzahl-Multiplizierer sind winzig** – ein FPGA-DSP-Block rechnet mehrere INT8-Produkte
  gleichzeitig.
- Und: Neuronale Netze sind erstaunlich **robust** gegen die kleine Ungenauigkeit, die das
  Runden auf 8 Bit einbringt – mit der richtigen Quantisierung bleibt die Treffergenauigkeit
  fast gleich.

Der Preis: Man muss die Fließkomma-Welt sauber auf Ganzzahlen abbilden (Skalen,
Nullpunkte, eine knifflige Rückskalierung). Das ist kein Hack, sondern eine präzise
Mathematik – und genau sie macht [T2](T2-tflite-int8-quantisierung.md) auf, bevor wir sie
in [T4](T4-npu-hardware.md) in Logikgatter gießen.

## T0.7 – Eine kleine Geschichte: von McCulloch bis TensorFlow

Damit klar wird, *warum* die Dinge heißen wie sie heißen, ein schneller Gang durch 80 Jahre:

| Jahr | Meilenstein | Warum wichtig |
|---|---|---|
| 1943 | **McCulloch & Pitts** – das mathematische Neuron | die Idee „Schwellwert über gewichteter Summe" |
| 1958 | **Rosenblatt – Perzeptron** | erstes *lernendes* Neuron, konnte linear trennen |
| 1969 | **Minsky & Papert** zeigen: ein Perzeptron kann kein XOR | löst den ersten „KI-Winter" aus |
| 1986 | **Backpropagation** popularisiert (Rumelhart u. a.) | mehrschichtige Netze werden trainierbar |
| 1998 | **LeNet-5** (LeCun) – Faltungsnetz liest Postleitzahlen | der Urahn unseres MNIST-CNN |
| 2012 | **AlexNet** gewinnt ImageNet | der Durchbruch des „Deep Learning" mit GPUs |
| 2015 | **TensorFlow** von Google als Open Source | industrietauglicher Baukasten für alle |
| 2017 ff. | **TFLite / TFLite-Micro** | dieselben Netze auf Handy und Mikrocontroller |

Der rote Faden: Das *Neuron* ist uralt, die *Idee des Lernens* (Perzeptron) auch – was fehlte,
war **Backpropagation** (um tiefe Netze zu trainieren) und **Rechenleistung** (GPUs). Als
beides da war, explodierte das Feld. Unsere Mammut-NPU steht am äußersten, kleinsten Ende
dieser Linie: dieselbe Mathematik, nur in selbstgebauter 8-Bit-Hardware.

## T0.8 – Das Perzeptron und warum eine Schicht nicht reicht

Rosenblatts Perzeptron ist ein einzelnes Neuron mit Schwellwert. Es zieht eine **gerade
Trennlinie** durch den Eingaberaum: Alles auf der einen Seite → Klasse 1, auf der anderen →
Klasse 0. Für „linear trennbare" Probleme (z. B. UND, ODER) genügt das:

```
  logisches UND              logisches XOR (NICHT trennbar!)
  x2                         x2
  1 | 0   1                  1 | 1   0
  0 | 0   0                  0 | 0   1
    +--------- x1              +--------- x1
      0   1                      0   1
  eine Gerade trennt die     keine einzige Gerade trennt
  Einsen von den Nullen      die Einsen von den Nullen
```

**XOR** ist der berühmte Stolperstein: Keine Gerade trennt die Muster `(0,1),(1,0)` (→1) von
`(0,0),(1,1)` (→0). Minsky & Papert zeigten das 1969 – und das Feld fiel in einen
Dornröschenschlaf. Die Rettung: **eine verdeckte Schicht**. Mit zwei Neuronen in der Mitte
(die zwei Hilfsgeraden ziehen) und einem Ausgabeneuron (das ihre Ergebnisse kombiniert) wird
XOR lösbar. Das ist der ganze Grund, warum Netze *tief* sind: Jede Schicht faltet den Raum
so, dass die nächste ihn mit einer Geraden zerlegen kann. Nichtlinearität (ReLU & Co., T0.9)
ist dabei Pflicht – ohne sie bliebe die Verkettung linear und damit wieder nur eine Gerade.

## T0.9 – Der Aktivierungs-Zoo

Die Aktivierungsfunktion `φ` bringt die Nichtlinearität. Die wichtigsten:

| Name | Formel | Bild (Verlauf) | Einsatz |
|---|---|---|---|
| **ReLU** | `max(0, z)` | Knick bei 0, dann linear | Standard in verdeckten Schichten; INT8-freundlich |
| **Leaky ReLU** | `z>0 ? z : 0.01z` | wie ReLU, aber kleiner Negativ-Hang | gegen „tote" Neuronen |
| **Sigmoid** | `1/(1+e^−z)` | S-Kurve 0…1 | alte Netze, binäre Ausgabe |
| **Tanh** | `(e^z−e^−z)/(e^z+e^−z)` | S-Kurve −1…1 | RNNs, zentriert um 0 |
| **Softmax** | `e^{zᵢ}/Σe^{zⱼ}` | Vektor → Wahrscheinlichkeiten | letzte Schicht bei Klassifikation |

```
ReLU                 Sigmoid               Tanh
   |      /              |   _____            |    ____
   |     /             1 |  /               1 |   /
 __|____/____         ___|_/______         ___|__/_______
   |   /                 |                 -1 |_/
   0                     0                     0
```

**Warum fast immer ReLU?** Drei Gründe: (1) Die Ableitung ist trivial (`0` oder `1`) – kein
„Gradient verschwindet"-Problem wie bei Sigmoid. (2) `max(0,z)` ist in Hardware ein einziger
Vergleich – in INT8 geschenkt. (3) Sie macht viele Aktivierungen exakt 0, was die Rechnung
dünn (und schnell) hält. Genau darum ist unsere NPU ([T4](T4-npu-hardware.md)) auf ReLU
ausgelegt und nicht auf Sigmoid.

## T0.10 – Verlustfunktionen: woran das Netz „falsch" misst

Der Loss übersetzt „wie daneben" in eine Zahl. Zwei Familien:

- **Regression** (eine Zahl vorhersagen, z. B. Temperatur): **Mean Squared Error**
  `L = (1/n)·Σ(ŷ−y)²`. Große Fehler werden quadratisch bestraft.
- **Klassifikation** (eine von K Klassen): **Kreuzentropie**
  `L = −Σ yᵢ·log(ŷᵢ)`. Für die *eine* richtige Klasse (`yᵢ=1`) ist das `−log(ŷ_richtig)` –
  also riesig, wenn das Netz der Wahrheit nur 1 % gibt, und fast 0, wenn es 99 % gibt.

**Worked Example Kreuzentropie.** Drei Klassen, wahre Klasse = 2, Netz-Wahrscheinlichkeiten
`ŷ = [0.1, 0.7, 0.2]`:
```
L = −log(ŷ_2) = −log(0.7) = 0.357      (ganz passabel)
Wäre ŷ = [0.1, 0.1, 0.8] (falsch sicher): L = −log(0.1) = 2.303   (hart bestraft)
```
Darum passt Kreuzentropie so gut zu softmax: Sie zwingt das Netz, der richtigen Klasse
**hohe** Wahrscheinlichkeit zu geben, nicht nur knapp vorne zu liegen.

## T0.11 – Optimizer: wie groß der Schritt ist

Der Optimizer wendet den Gradienten an (T0.4, Schritt 3). Die Entwicklung in drei Stufen:

- **SGD** (Stochastic Gradient Descent): `w ← w − η·g`. Einfach, aber `η` ist heikel – zu
  groß springt über das Ziel, zu klein kriecht ewig.
- **SGD + Momentum:** merkt sich die bisherige Richtung (`v ← βv + g; w ← w − ηv`), rollt wie
  eine Kugel über kleine Dellen hinweg.
- **Adam:** schätzt pro Gewicht *und* skaliert die Schrittweite automatisch (Mittel der
  Gradienten und ihrer Quadrate). Fast überall der bequeme Standard – darum nutzen wir ihn in
  [T1](T1-modell-erstellen.md).

```
Verlust-Landschaft (Querschnitt), der Abstieg sucht das Tal:
   L
   |*            η zu groß: *--->    *--->  * (springt hin und her)
   | \          η zu klein: *->*->*       (kriecht)
   |  \___      Adam:       *-->-->__     (schnell + stabil ins Tal)
   |      \__*___
   +----------------- w
```

## T0.12 – Ein ganzes Mini-Netz von Hand (2→2→1, ein Lernschritt)

In [T1](T1-modell-erstellen.md) rechnen wir ein *einzelnes* Neuron durch. Hier das volle
Spiel mit einer verdeckten Schicht – damit Backpropagation einmal komplett sichtbar wird.
Netz: 2 Eingänge → 2 ReLU-Neuronen → 1 Ausgang, Loss = `(a−y)²`.

```
Gewichte:  W1 = [[0.1, 0.2],      b1 = [0, 0]
                 [0.3, 0.4]]
           W2 = [0.5, 0.6],        b2 = 0
Eingabe x = [1, 2] ,  Ziel y = 1 ,  Lernrate η = 0.1
```

**Forward:**
```
h_in = W1·x + b1 = [0.1·1+0.2·2 , 0.3·1+0.4·2] = [0.5, 1.1]
h    = ReLU([0.5, 1.1]) = [0.5, 1.1]
a    = W2·h + b2 = 0.5·0.5 + 0.6·1.1 = 0.25 + 0.66 = 0.91
L    = (0.91 − 1)² = 0.0081
```

**Backward (Kettenregel, von hinten):**
```
dL/da  = 2(a−y) = 2(0.91−1) = −0.18
dL/dW2 = dL/da · h      = −0.18 · [0.5, 1.1] = [−0.09, −0.198]
dL/db2 = dL/da          = −0.18
dL/dh  = dL/da · W2     = −0.18 · [0.5, 0.6] = [−0.09, −0.108]
ReLU'  = [1, 1]  (beide h_in > 0)   →  dL/dh_in = [−0.09, −0.108]
dL/dW1 = dL/dh_in ⊗ x  = [[−0.09·1, −0.09·2], [−0.108·1, −0.108·2]]
                        = [[−0.09, −0.18], [−0.108, −0.216]]
dL/db1 = dL/dh_in       = [−0.09, −0.108]
```

**Update (`w ← w − η·dL/dw`):**
```
W2 ← [0.5+0.009, 0.6+0.0198] = [0.509, 0.6198]
W1 ← [[0.109, 0.218], [0.3108, 0.4216]]
```

**Kontrolle:** Neuer Forward ergibt `a' ≈ 0.938`, `L' ≈ 0.0038 < 0.0081` ✔ – der Verlust ist
gefallen. Genau diese Rechnung läuft in `model.fit` millionenfach parallel. Der Trick von
Backpropagation ist nur, dass man `dL/dh` *einmal* rechnet und für alle Gewichte davor
wiederverwendet – statt für jedes Gewicht neu.

## T0.13 – Tensoren rechnen: das kleine Einmaleins

Weil „Tensor" im Namen steckt, hier die vier Operationen, die 95 % eines Netzes ausmachen:

- **Skalarprodukt** zweier Vektoren → eine Zahl (das Herz jedes Neurons).
- **Matrix × Vektor** → Vektor (eine ganze Dense-Schicht auf einmal).
- **Matrix × Matrix** → Matrix (ein ganzer *Batch* durch eine Schicht).
- **Broadcasting:** einen Bias-Vektor auf jede Zeile eines Batches addieren, ohne ihn zu
  kopieren – NumPy/TF „dehnen" die kleinere Form automatisch.

```
Matrix × Vektor (Dense-Schicht, 2 Neuronen, 3 Eingänge):
 [ w11 w12 w13 ] [x1]   [ w11x1+w12x2+w13x3 ]
 [ w21 w22 w23 ]·[x2] = [ w21x1+w22x2+w23x3 ]
                 [x3]
```

Die **Form** (shape) ist die wichtigste Fehlerquelle für Einsteiger: `(Batch, Höhe, Breite,
Kanal)` bei Bildern, `(Batch, Merkmale)` bei Tabellen. Fast jeder Keras-Fehler lautet
sinngemäß „erwartete Form X, bekam Y" – `model.summary()` (siehe [T1](T1-modell-erstellen.md))
ist das Mittel dagegen.

## T0.14 – Der ML-Zoo: welche Aufgabe ist es überhaupt?

Nicht jedes Problem ist MNIST. Die Landschaft in einem Bild:

```mermaid
flowchart TB
  ML["Maschinelles Lernen"]
  ML --> SUP["Überwacht<br/>(Beispiele mit Label)"]
  ML --> UNS["Unüberwacht<br/>(nur Daten, keine Label)"]
  ML --> RL["Verstärkend<br/>(Belohnung aus Umgebung)"]
  SUP --> CLS["Klassifikation<br/>z.B. Ziffer 0–9 → unser Fall"]
  SUP --> REG["Regression<br/>z.B. Preis, Temperatur"]
  UNS --> CLU["Clustern<br/>Gruppen finden"]
  UNS --> DIM["Dimensions­reduktion<br/>Daten verdichten"]
```

Unsere Aufgabe (MNIST) ist **überwachte Klassifikation** – der häufigste und am besten
verstandene Fall, und genau der, für den eine kleine INT8-NPU gemacht ist.

## T0.15 – Zehn typische Stolperfallen (und wie man sie vermeidet)

1. **Daten nicht angeschaut** → Müll rein, Müll raus. Immer erst visualisieren.
2. **Nicht normiert** → Training divergiert. `/255` nicht vergessen.
3. **Train/Test vermischt** → scheinbar super, real nutzlos. Strikt trennen.
4. **Lernrate zu hoch** → Loss explodiert (`NaN`). Mit `1e-3` starten.
5. **Zu wenig Epochen** → Underfitting. Lernkurve beobachten.
6. **Zu viele Epochen ohne Regularisierung** → Overfitting. EarlyStopping.
7. **Falsche Loss/Metrik** → `from_logits` vergessen, Sparse vs. One-Hot verwechselt.
8. **Form-Fehler** → `model.summary()` lesen, Batch-Dimension beachten.
9. **Repräsentativer Datensatz bei Quantisierung schlecht** → Modell sättigt (siehe
   [T2](T2-tflite-int8-quantisierung.md)).
10. **Vorverarbeitung auf dem Board ≠ im Training** → andere Zahlen, falsches Ergebnis
    (siehe [T6](T6-modell-aufs-board.md)).

## T0.16 – Ein Neuron lernt über mehrere Schritte (Konvergenz sehen)

In T0.4 und [T1.9](T1-modell-erstellen.md) rechnen wir *einen* Lernschritt. Hier sehen wir die
**Konvergenz** über mehrere Schritte – damit „Training" als Prozess sichtbar wird. Ein Neuron,
`a = sigmoid(w·x)`, `x=1`, Ziel `y=1`, `η=1.0`, Start `w=0`:

```
Schritt | w      | a=sigmoid(w) | L=(a−1)²  | dL/dw          | w_neu
   0    | 0.000  | 0.500        | 0.2500    | 2(a−1)a(1−a)=−0.250 | 0.250
   1    | 0.250  | 0.562        | 0.1918    | −0.215         | 0.465
   2    | 0.465  | 0.614        | 0.1491    | −0.183         | 0.648
   3    | 0.648  | 0.657        | 0.1178    | −0.155         | 0.803
   ...  | ...    | ...          | ...       | ...            | ...
  20    | 2.1    | 0.891        | 0.0119    | ...            | steigt weiter
```

Der Verlust fällt in jedem Schritt (0.25 → 0.19 → 0.15 → …), `a` kriecht gegen 1, `w` wächst.
Zwei Beobachtungen: Es konvergiert **monoton** (jeder Schritt verbessert), aber **immer
langsamer**, je näher `a` an 1 kommt (die Sigmoid-Ableitung schrumpft) – genau das
„verschwindende Gradient"-Phänomen aus [KT2.7](KT2-backpropagation-herleitung.md) im Kleinen.
Mit ReLU statt Sigmoid bliebe das Tempo konstant. **Das ist Training: dieselbe Rechnung, immer
wieder, bis es gut genug ist.**

## T0.17 – Ein Hauch Wahrscheinlichkeit

Softmax-Ausgaben sind Wahrscheinlichkeiten – ein paar Begriffe helfen beim Verständnis:

- **Wahrscheinlichkeit** `p ∈ [0,1]`: 0 = unmöglich, 1 = sicher. Alle Klassen zusammen: 1.
- **Verteilung:** die Liste der `p` über alle Klassen, z. B. `[0.02, 0.95, 0.03]`.
- **Erwartungswert:** gewichteter Mittelwert; bei „fairer Würfel" `(1+…+6)/6 = 3.5`.
- **Entropie** `H = −Σ p·log p`: misst Unsicherheit. `[0.5, 0.5]` hat hohe Entropie (unsicher),
  `[0.99, 0.01]` niedrige (sicher). Die **Kreuzentropie** ([T0.10](T0-einfuehrung-tensorflow.md))
  vergleicht die Netz-Verteilung mit der Wahrheit.
- **Argmax vs. Sampling:** Für die Entscheidung nimmt man die wahrscheinlichste Klasse (argmax);
  manche Anwendungen *würfeln* stattdessen gemäß der Verteilung (z. B. Textgeneratoren).

Für unsere Ziffernerkennung genügt: Das Netz gibt eine Verteilung über 0–9 aus, und wir nehmen
das Maximum. Mehr Statistik braucht es für den Band nicht.

## T0.18 – Was TensorFlow intern wirklich tut

Ein kurzer Blick „unter die Haube", damit die Begriffe sitzen:

- **Rechengraph:** TF baut aus dem Modell einen Graphen von Operationen (Matmul, Add, ReLU, …).
  Tensoren fließen hindurch – daher der Name.
- **Automatische Differentiation (Autograd):** TF kennt die Ableitung jeder Operation und setzt
  sie per Kettenregel ([KT2](KT2-backpropagation-herleitung.md)) automatisch zum Gradienten
  zusammen. Man schreibt nie selbst eine Ableitung.
- **Eager vs. Graph:** Standardmäßig rechnet TF „eager" (sofort, wie normales Python); mit
  `@tf.function` kompiliert es den Graphen für Tempo.
- **Geräte:** Derselbe Graph läuft auf CPU, GPU oder TPU – TF verteilt die Operationen.

Für uns zählt: TF nimmt uns Gradienten und Geräteverteilung ab; wir beschreiben nur Netz und
Verlust. Und ganz am Ende, auf dem Board, bleibt von all dem nur die **Vorwärtsrechnung** übrig –
die paar Matrixprodukte, die unsere NPU beschleunigt.

## T0.19 – Dasselbe Netz, drei Datentypen (ein Ausblick auf den Band)

Ein Gedanke, der den ganzen Band zusammenhält: *dasselbe* Netz existiert in drei Zahlenformaten:

| Format | wo | Zweck |
|---|---|---|
| `float32` | Training (PC/GPU) | Lernen – braucht feine Gradienten |
| `float32` → `int8` | Quantisierung (TFLite) | Schrumpfen für kleine Hardware |
| `int8` | Inferenz (Mammut-NPU) | Rechnen – schnell, winzig, bit-genau |

Die Architektur (welche Schichten) bleibt gleich; nur die Zahlen ändern ihr Kleid. Diesen
Formatwechsel – `float32` lernen, `int8` rechnen – zu verstehen, ist der Schlüssel zum ganzen
Band. [T2](T2-tflite-int8-quantisierung.md) macht ihn präzise.

> 🦣 **Die Lehre dieses Kapitels.** Ein neuronales Netz ist kein Zauber, sondern eine
> gestapelte Kette aus **Punktprodukt + Aktivierung**, deren Zahlen aus Beispielen gelernt
> wurden. TensorFlow trainiert sie, TensorFlow Lite schrumpft sie auf 8 Bit – und unsere
> Mammut-NPU rechnet den heißen Kern davon in eigener Hardware. Ab jetzt folgen wir einem
> einzigen Faden konsequent bis ins Silizium: **dem Punktprodukt.**
