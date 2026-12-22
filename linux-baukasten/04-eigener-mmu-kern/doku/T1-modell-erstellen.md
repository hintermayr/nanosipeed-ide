# T1 – Das TensorFlow-Modell bauen und trainieren (Schritt für Schritt)

In [T0](T0-einfuehrung-tensorflow.md) haben wir verstanden, *was* ein neuronales Netz ist:
eine gestapelte Kette aus Punktprodukt und Aktivierung, deren Gewichte man aus Beispielen
lernt. Jetzt bauen wir so ein Netz **wirklich** – von der leeren Python-Datei bis zum
fertig trainierten Modell, das Handschrift erkennt. Jede Zeile Code wird erklärt, jeder
Zwischenschritt mit Zahlen und Bildern gezeigt. Am Ende steht ein Modell, das in
[T2](T2-tflite-int8-quantisierung.md) auf INT8 geschrumpft und ab [T4](T4-npu-hardware.md)
auf unsere eigene Hardware gebracht wird.

> **Hinweis zum Mitmachen.** Alle Code-Schnipsel laufen in Python mit TensorFlow ≥ 2.12.
> Wer nichts installieren will, drückt in [T7](T7-npu-studio-ide.md) (NPU Studio) auf einen
> Knopf und bekommt genau dieses Modell. Wer den vollen Durchblick will, liest hier mit.

## T1.1 – Das Ziel: eine handgeschriebene Ziffer erkennen

Unsere Aufgabe ist der Klassiker des maschinellen Lernens: **MNIST**. Das sind 70.000
graue Bildchen von 28×28 Pixeln, jedes zeigt eine handgeschriebene Ziffer 0–9, jedes ist mit
der richtigen Ziffer beschriftet. Das Netz soll aus den 784 Pixeln die richtige der zehn
Ziffern tippen.

So sieht ein einzelnes MNIST-Bild aus, wenn man die Pixel-Helligkeit in Textzeichen malt
(`.`=dunkel, `@`=hell) – hier eine „7":

```
. . . . . . . . . . . . . . . . . . . . . . . . . . . .
. . . . . . . . . . . . . . . . . . . . . . . . . . . .
. . . . . . . . . @ @ @ @ @ @ @ @ @ @ @ @ . . . . . . .
. . . . . . . . . @ @ @ @ @ @ @ @ @ @ @ @ . . . . . . .
. . . . . . . . . . . . . . . . . . @ @ @ . . . . . . .
. . . . . . . . . . . . . . . . . @ @ @ . . . . . . . .
. . . . . . . . . . . . . . . . @ @ @ . . . . . . . . .
. . . . . . . . . . . . . . . @ @ @ . . . . . . . . . .
. . . . . . . . . . . . . . @ @ @ . . . . . . . . . . .
. . . . . . . . . . . . . @ @ @ . . . . . . . . . . . .
. . . . . . . . . . . . @ @ @ . . . . . . . . . . . . .
. . . . . . . . . . . @ @ @ . . . . . . . . . . . . . .
. . . . . . . . . . @ @ @ . . . . . . . . . . . . . . .
. . . . . . . . . @ @ @ . . . . . . . . . . . . . . . .
. . . . . . . . @ @ @ . . . . . . . . . . . . . . . . .
```

Jede dieser `@`/`.`-Stellen ist eine Zahl 0…255. **Das ist die Eingabe** `x`. Die gewünschte
Ausgabe `y` ist die Zahl `7`. 70.000-mal solche Paare – daraus lernt das Netz.

Der ganze Weg dieses Kapitels in einem Bild:

```mermaid
flowchart LR
  D["① Daten laden<br/>MNIST 70k Bilder"]
  P["② Vorverarbeiten<br/>normieren, Form, Batches"]
  M["③ Modell bauen<br/>Keras-Schichten"]
  C["④ Kompilieren<br/>Optimizer+Loss+Metrik"]
  T["⑤ Trainieren<br/>model.fit"]
  E["⑥ Bewerten<br/>evaluate + predict"]
  S["⑦ Speichern<br/>.keras / SavedModel"]
  D --> P --> M --> C --> T --> E --> S
  E -.schlecht? zurueck zu.-> M
```

## T1.2 – Aufsetzen: TensorFlow importieren

```python
import tensorflow as tf           # das ganze Framework
import numpy as np                # Zahlen-Arrays (TF spricht fließend NumPy)
import matplotlib.pyplot as plt   # zum Anschauen der Bilder/Kurven

print("TensorFlow", tf.__version__)       # z.B. 2.15.0
print("GPU:", tf.config.list_physical_devices("GPU"))   # [] = läuft auf CPU, auch ok
```

**Zeile für Zeile:** `tensorflow` ist die Maschinerie (Tensoren, Autograd, Keras).
`numpy` liefert die Arrays, in denen die Bilder stecken – TF rechnet nahtlos damit.
`matplotlib` ist nur fürs Auge (Bilder und Trainingskurven zeichnen). Der letzte Print
verrät, ob eine GPU da ist; für unser winziges Modell reicht die CPU locker.

## T1.3 – Die Daten: laden, anschauen, vorverarbeiten

### Laden

```python
mnist = tf.keras.datasets.mnist
(x_train, y_train), (x_test, y_test) = mnist.load_data()

print(x_train.shape)   # (60000, 28, 28)  -> 60k Bilder à 28x28
print(x_train.dtype)   # uint8            -> Pixel 0..255
print(y_train[:10])    # [5 0 4 1 9 2 1 3 1 4] -> die Labels
```

Keras bringt MNIST fertig mit. `x_train` ist ein **3D-Tensor** `[60000, 28, 28]`: 60.000
Bilder, jedes 28×28. `y_train` ist ein Vektor mit 60.000 Labels (je 0–9). 10.000 weitere
Bilder (`x_test`) hält das Netz **nie** zum Lernen zu sehen – an ihnen messen wir ehrlich,
ob es *generalisiert* (siehe [T0](T0-einfuehrung-tensorflow.md), Überanpassung).

### Anschauen (immer zuerst!)

```python
plt.figure(figsize=(8, 3))
for i in range(10):
    plt.subplot(2, 5, i + 1)
    plt.imshow(x_train[i], cmap="gray")
    plt.title(str(y_train[i])); plt.axis("off")
plt.tight_layout(); plt.show()
```

Ein Bild sagt mehr als jede Statistik: Man sieht sofort, dass Ziffern mal dick, mal dünn,
mal schräg sind – genau die Vielfalt, die das Netz wegabstrahieren muss. **Regel Nr. 1 im
ML: Schau dir deine Daten an, bevor du irgendetwas trainierst.**

### Vorverarbeiten

Drei kleine, aber entscheidende Schritte:

```python
# 1) Helligkeit 0..255  ->  0.0..1.0  (Netze lernen mit kleinen Zahlen besser)
x_train = x_train.astype("float32") / 255.0
x_test  = x_test.astype("float32")  / 255.0

# 2) Kanal-Dimension anhängen: (28,28) -> (28,28,1)  (Conv2D will [H,W,C])
x_train = x_train[..., None]   # Form jetzt (60000, 28, 28, 1)
x_test  = x_test[...,  None]

# 3) Labels bleiben als Ganzzahl 0..9 (dazu passt SparseCategoricalCrossentropy)
```

**Warum normieren?** Gewichte starten klein und die Lernschritte sind klein; Eingaben im
Bereich 0…1 passen dazu und das Training wird stabil. **Warum der Kanal?** Eine
Faltungsschicht erwartet Bilder als `[Höhe, Breite, Kanäle]` – bei Graustufen ist ein Kanal
genug, aber die Dimension muss da sein.

> 🔎 **Merke:** Die Vorverarbeitung, die wir hier dem Training gönnen, müssen wir später auf
> dem Board **exakt nachbauen** – sonst sieht die NPU andere Zahlen als das Training. In
> [T6](T6-modell-aufs-board.md) taucht genau dieses `/255` wieder auf.

## T1.4 – Das Modell bauen: Schicht für Schicht

Jetzt das Herzstück. Wir benutzen **Keras**, die High-Level-API in TensorFlow. Zwei Stile
stehen zur Wahl; wir zeigen beide, denn sie erzeugen dasselbe Netz.

### Variante A – der Sequential-Stapel (am einfachsten)

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input(shape=(28, 28, 1)),               # Eingang: ein Bild
    tf.keras.layers.Conv2D(4, 3, strides=2, padding="same",
                           activation="relu"),              # 4 Filter 3x3, halbiert auf 14x14
    tf.keras.layers.Conv2D(8, 3, strides=2, padding="same",
                           activation="relu"),              # 8 Filter 3x3, halbiert auf 7x7
    tf.keras.layers.Flatten(),                              # 7*7*8 = 392 Zahlen in eine Reihe
    tf.keras.layers.Dense(10),                              # 10 Logits (eine je Ziffer)
])
```

**Was jede Schicht tut:**

| Schicht | Eingabe-Form | Ausgabe-Form | Was passiert |
|---|---|---|---|
| `Input` | – | `(28,28,1)` | legt nur die Form fest, rechnet nichts |
| `Conv2D(4,3,strides=2)` | `(28,28,1)` | `(14,14,4)` | 4 Filter à 3×3 gleiten übers Bild, `strides=2` halbiert die Auflösung, ReLU macht Negatives zu 0 |
| `Conv2D(8,3,strides=2)` | `(14,14,4)` | `(7,7,8)` | 8 Filter sehen die 4 Vorkanäle, suchen komplexere Muster |
| `Flatten` | `(7,7,8)` | `(392,)` | rollt das 3D-Gitter zu einem langen Vektor aus |
| `Dense(10)` | `(392,)` | `(10,)` | voll verbunden: 10 Neuronen, jedes ein Punktprodukt über alle 392 Werte → 10 „Logits" |

Die 10 Ausgabezahlen heißen **Logits** – je größer der Logit einer Klasse, desto sicherer
ist sich das Netz. (Die Umrechnung in echte Wahrscheinlichkeiten macht `softmax`; fürs
Training lassen wir die Logits roh, das ist numerisch stabiler.)

### Das Modell inspizieren

```python
model.summary()
```

gibt eine Tabelle wie diese aus (Zahlen für genau dieses Netz):

```
 Layer (type)             Output Shape          Param #
=================================================================
 conv2d (Conv2D)          (None, 14, 14, 4)     40
 conv2d_1 (Conv2D)        (None, 7, 7, 8)       296
 flatten (Flatten)        (None, 392)           0
 dense (Dense)            (None, 10)            3930
=================================================================
Total params: 4,266
```

**Woher kommen die Zahlen?** Nachrechnen lohnt, es entmystifiziert alles:

- `conv2d`: 4 Filter × (3×3×1 Gewichte + 1 Bias) = 4 × 10 = **40**.
- `conv2d_1`: 8 Filter × (3×3×**4** Eingangskanäle + 1 Bias) = 8 × 37 = **296**.
- `dense`: 392 Eingänge × 10 Neuronen + 10 Bias = 3920 + 10 = **3930**.
- Summe **4.266** Gewichte. Das ist winzig – und genau richtig für eine kleine NPU.

Das `None` in jeder Form ist die **Batch-Dimension**: Keras lässt offen, wie viele Bilder
gleichzeitig durchlaufen (siehe [T0](T0-einfuehrung-tensorflow.md), Tensoren = Stapel).

### Variante B – die Functional API (flexibler)

Dasselbe Netz, nur explizit als Graph verdrahtet – nützlich, sobald Schichten sich
verzweigen:

```python
inp = tf.keras.Input(shape=(28, 28, 1))
x   = tf.keras.layers.Conv2D(4, 3, strides=2, padding="same", activation="relu")(inp)
x   = tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu")(x)
x   = tf.keras.layers.Flatten()(x)
out = tf.keras.layers.Dense(10)(x)
model = tf.keras.Model(inp, out)
```

Man liest es von oben nach unten: Jeder Aufruf `Schicht(...)(vorher)` hängt eine Schicht an
den bisherigen Strang. `tf.keras.Model(inp, out)` schnürt Ein- und Ausgang zum fertigen
Modell. Genau diese Schreibweise verwendet die IDE in [T7](T7-npu-studio-ide.md).

## T1.5 – Kompilieren: Optimizer, Verlust, Metrik

Das Modell weiß jetzt *wie es rechnet*, aber noch nicht *wie es lernt*. Das sagt `compile`:

```python
model.compile(
    optimizer=tf.keras.optimizers.Adam(learning_rate=1e-3),
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"],
)
```

- **optimizer = Adam.** Der Optimizer führt den Gradientenabstieg aus
  ([T0](T0-einfuehrung-tensorflow.md), T0.4). Reines SGD geht auch, aber **Adam** passt die
  Schrittweite pro Gewicht automatisch an und konvergiert fast immer schneller und
  stabiler. `learning_rate=1e-3` ist der bewährte Startwert.
- **loss = SparseCategoricalCrossentropy.** Das Maß „wie falsch". *Sparse*, weil unsere
  Labels einfache Ganzzahlen 0–9 sind (nicht One-Hot-Vektoren). `from_logits=True` sagt:
  „Die letzte Schicht liefert rohe Logits, wende softmax intern an."
- **metrics = accuracy.** Nur zum Anschauen für uns Menschen: der Anteil richtig getippter
  Ziffern. Die Metrik beeinflusst das Lernen nicht – der Loss tut das.

```mermaid
flowchart LR
  F["Forward Pass<br/>Logits rechnen"] --> L["Loss<br/>wie falsch?"]
  L --> B["Backprop<br/>Gradienten"]
  B --> O["Adam<br/>Gewichte anpassen"]
  O -->|naechster Batch| F
```

## T1.6 – Trainieren: `model.fit`

Jetzt lernt das Netz. Ein einziger Aufruf startet die Schleife aus dem Diagramm oben:

```python
history = model.fit(
    x_train, y_train,
    validation_data=(x_test, y_test),
    epochs=5,            # 5-mal den ganzen Trainingssatz durchgehen
    batch_size=128,      # je 128 Bilder vor einem Gewichts-Update
)
```

- **epochs=5:** Eine *Epoche* = alle 60.000 Bilder einmal gesehen. Fünf Durchläufe reichen
  für MNIST locker über 98 %.
- **batch_size=128:** Nicht nach jedem Bild wird korrigiert, sondern nach Häppchen von 128.
  Das glättet die Gradienten und nutzt die Hardware besser. 60000/128 ≈ **469 Schritte** je
  Epoche.
- **validation_data:** Nach jeder Epoche misst Keras Loss und accuracy auf den
  *ungesehenen* Test-Bildern. Die Differenz zwischen Train- und Val-accuracy ist der
  Überanpassungs-Melder.

Die Ausgabe sieht so aus (Beispielwerte):

```
Epoch 1/5
469/469 - 3s - loss: 0.6132 - accuracy: 0.8217 - val_loss: 0.2451 - val_accuracy: 0.9290
Epoch 2/5
469/469 - 2s - loss: 0.2206 - accuracy: 0.9352 - val_loss: 0.1724 - val_accuracy: 0.9490
Epoch 3/5
469/469 - 2s - loss: 0.1619 - accuracy: 0.9523 - val_loss: 0.1383 - val_accuracy: 0.9588
Epoch 4/5
469/469 - 2s - loss: 0.1322 - accuracy: 0.9607 - val_loss: 0.1198 - val_accuracy: 0.9641
Epoch 5/5
469/469 - 2s - loss: 0.1135 - accuracy: 0.9663 - val_loss: 0.1083 - val_accuracy: 0.9672
```

**Lesen Sie diese Tabelle wie einen Krimi:** `loss` fällt (das Netz wird besser),
`accuracy` steigt, und – entscheidend – `val_accuracy` steigt **mit**. Solange Training und
Validierung zusammen klettern, lernt das Netz echte Muster, nicht Auswendiggelerntes.

### Die Lernkurve zeichnen

```python
plt.plot(history.history["accuracy"],     label="Training")
plt.plot(history.history["val_accuracy"], label="Validierung")
plt.xlabel("Epoche"); plt.ylabel("Genauigkeit"); plt.legend(); plt.show()
```

Als ASCII-Skizze, damit das Muster auch hier im Buch sichtbar ist:

```
Genauigkeit
1.00 |                                   
0.97 |                 .--Val--*======*   <- beide steigen zusammen = gesund
0.95 |          .--*---                    
0.93 |     *---                            
0.90 |   *   Train                         
     +----+----+----+----+----+--- Epoche
       1    2    3    4    5
```

Steigen beide zusammen → gut. Steigt Train weiter, während Val *fällt* → **Überanpassung**
(dazu T1.8).

## T1.7 – Bewerten und Vorhersagen

```python
test_loss, test_acc = model.evaluate(x_test, y_test, verbose=0)
print(f"Testgenauigkeit: {test_acc:.4f}")        # z.B. 0.9672

# Eine konkrete Vorhersage:
logits = model.predict(x_test[:1])               # Form (1, 10)
probs  = tf.nn.softmax(logits)[0]                # in Wahrscheinlichkeiten
print("getippt:", int(tf.argmax(probs)), " wahr:", int(y_test[0]))
```

`predict` liefert die 10 Logits; `softmax` macht daraus Wahrscheinlichkeiten, die sich zu
1 addieren; `argmax` nimmt die größte. Für ein Testbild der Ziffer „7" etwa:

```
Logits:  [ -2.1  -0.4   1.0   0.2  -1.3   0.1  -3.0   8.7   0.5   2.2 ]
Softmax: [ 0.00  0.00  0.00  0.00  0.00  0.00  0.00  0.98  0.00  0.01 ]
                                                   ^ Index 7 = "7" mit 98 %
```

### Wo irrt das Netz? (Konfusionsmatrix)

```python
import numpy as np
pred = np.argmax(model.predict(x_test), axis=1)
cm = tf.math.confusion_matrix(y_test, pred).numpy()
print(cm)     # cm[i][j] = wie oft echte i als j getippt
```

Die Diagonale sind die Treffer, alles daneben die Fehler. Typisch verwechselt MNIST `4↔9`
und `3↔5` – Ziffern, die auch Menschen schludrig gleich schreiben. Solche Fehlerbilder
anzusehen ist Gold wert: Es zeigt, *was* das Netz schwer findet.

## T1.8 – Wenn es klemmt: Unter- und Überanpassung

Zwei Krankheiten, zwei Gegenmittel:

```mermaid
flowchart TB
  U["Underfitting<br/>Train-acc niedrig<br/>Netz zu schwach/zu kurz trainiert"]
  O["Overfitting<br/>Train hoch, Val niedrig<br/>Netz lernt auswendig"]
  U -->|Gegenmittel| UM["mehr Schichten/Filter,<br/>mehr Epochen, höhere LR"]
  O -->|Gegenmittel| OM["Dropout, Daten-Augmentation,<br/>weniger Parameter, früher stoppen"]
```

**Dropout** als Beispiel – schaltet im Training zufällig Neuronen ab, damit sich das Netz
nicht auf einzelne verlässt:

```python
tf.keras.layers.Dropout(0.25)   # 25 % der Aktivierungen zufällig auf 0, nur beim Training
```

**Daten-Augmentation** erzeugt künstlich mehr Vielfalt (leichtes Drehen/Verschieben der
Ziffern), damit das Netz robuster wird. **EarlyStopping** bricht ab, sobald `val_loss` nicht
mehr fällt:

```python
cb = tf.keras.callbacks.EarlyStopping(monitor="val_loss", patience=2,
                                      restore_best_weights=True)
model.fit(..., callbacks=[cb])
```

## T1.9 – Was im Training wirklich passiert (ein Mini-Netz von Hand)

Damit `model.fit` keine Black Box bleibt, rechnen wir **einen** Lernschritt eines winzigen
Netzes komplett von Hand: ein Neuron, eine Eingabe, Zielwert `y=1`.

```
Start:  w = 0.0, b = 0.0, Eingabe x = 2.0, Ziel y = 1.0, Lernrate η = 0.1
Aktivierung: sigmoid(z) = 1/(1+e^-z);  Loss L = (a - y)^2
```

**Forward:**
```
z = w·x + b = 0·2 + 0 = 0
a = sigmoid(0) = 0.5
L = (0.5 - 1.0)^2 = 0.25
```

**Backward (Kettenregel):**
```
dL/da = 2(a - y) = 2(0.5 - 1) = -1.0
da/dz = a(1-a)   = 0.5·0.5      = 0.25
dz/dw = x = 2.0 ,  dz/db = 1
dL/dw = dL/da · da/dz · dz/dw = -1.0 · 0.25 · 2.0 = -0.5
dL/db = dL/da · da/dz · dz/db = -1.0 · 0.25 · 1.0 = -0.25
```

**Update (Schritt entgegen dem Gradienten):**
```
w ← w - η·dL/dw = 0 - 0.1·(-0.5) = +0.05
b ← b - η·dL/db = 0 - 0.1·(-0.25) = +0.025
```

**Kontrolle – war der Schritt gut?**
```
z' = 0.05·2 + 0.025 = 0.125 ;  a' = sigmoid(0.125) = 0.5312
L' = (0.5312 - 1)^2 = 0.2198   <  0.25  ✔ Loss gefallen!
```

Genau das macht `model.fit` – nur millionenfach, über alle Gewichte gleichzeitig, mit Adam
als cleverem Schrittregler. **Mehr Magie steckt nicht dahinter.**

## T1.10 – Das Modell speichern

```python
model.save("mnist_cnn.keras")          # modernes Keras-Format (ein Datei-Container)
# Alternativen:
model.save("mnist_cnn")                 # SavedModel-Ordner (TF-Standard, mit Signaturen)
model.save("mnist_cnn.h5")             # altes HDF5-Format
```

Im gespeicherten Modell stecken **drei** Dinge: die *Architektur* (welche Schichten), die
*Gewichte* (die 4.266 gelernten Zahlen) und die *Trainingskonfiguration* (Optimizer/Loss).
Für den Weg aufs Board brauchen wir vor allem Architektur + Gewichte – aus ihnen macht
TensorFlow Lite in [T2](T2-tflite-int8-quantisierung.md) das kompakte INT8-`.tflite`.

## T1.11 – Für die NPU entworfen: worauf man achtet

Nicht jedes Modell passt gut auf eine kleine selbstgebaute NPU. Unser Netz ist bewusst
NPU-freundlich – diese Entscheidungen zahlen sich in [T4](T4-npu-hardware.md) aus:

- **Nur `Conv2D` und `Dense`.** Beides ist im Kern ein Punktprodukt – genau das, was unser
  DSP-MAC in Hardware kann. Exotische Schichten (Attention, LSTM) müsste die CPU erledigen.
- **Nur `ReLU`.** ReLU ist `max(0, x)` – in INT8 ein simpler Vergleich. Sigmoid/Tanh
  bräuchten teure Tabellen.
- **Klein halten.** 4.266 Gewichte passen bequem in den On-Chip-Speicher; ein Netz mit
  Millionen Gewichten müsste ständig aus dem langsamen SDRAM nachladen.
- **`strides=2` statt großer Pooling-Ketten.** Reduziert die Datenmenge früh und hält die
  Zwischentensoren klein.

## T1.12 – Eigene Daten laden (nicht immer ist es MNIST)

MNIST kommt fertig – eigene Daten nicht. Drei typische Fälle:

**Bilder aus Ordnern** (ein Unterordner je Klasse):

```python
train = tf.keras.utils.image_dataset_from_directory(
    "daten/train", image_size=(28, 28), color_mode="grayscale",
    batch_size=128, label_mode="int")
# ergibt ein tf.data.Dataset von (bild, label)-Batches, Labels aus den Ordnernamen
```

**Tabellen (CSV)** – z. B. Sensorwerte:

```python
import pandas as pd
df = pd.read_csv("messungen.csv")
x = df[["temp", "druck", "feuchte"]].to_numpy("float32")
y = df["klasse"].to_numpy("int32")
```

**Ein `tf.data`-Fließband** (schnell, speicherschonend, für große Datenmengen):

```python
ds = (tf.data.Dataset.from_tensor_slices((x_train, y_train))
        .shuffle(10000)          # durchmischen (gegen Reihenfolge-Lernen)
        .batch(128)              # Häppchen bilden
        .prefetch(tf.data.AUTOTUNE))  # nächsten Batch laden, während GPU rechnet
model.fit(ds, epochs=5)
```

`shuffle` verhindert, dass das Netz die Reihenfolge lernt; `prefetch` überlappt Laden und
Rechnen. Für MNIST ist das Luxus, für große Datensätze Pflicht.

## T1.13 – Daten-Augmentation: aus 1 Bild mach 100

Mehr Vielfalt ohne mehr Daten: kleine, label-erhaltende Veränderungen. Als Schichten, die nur
im Training aktiv sind:

```python
augment = tf.keras.Sequential([
    tf.keras.layers.RandomRotation(0.08),       # ±~8° drehen
    tf.keras.layers.RandomZoom(0.1),            # ±10% zoomen
    tf.keras.layers.RandomTranslation(0.1, 0.1) # ±10% verschieben
])
# vorne ins Modell stecken:
model = tf.keras.Sequential([tf.keras.layers.Input((28,28,1)), augment, *conv_schichten])
```

```
Original "4"      gedreht        verschoben     gezoomt
  @@  @            @@ @            . @@ @         @@@  @
 @ @  @     →     @ @  @     →    . @ @  @   →   @ @@  @
 @@@@@@          @@@@@ @         . @@@@@@       @@@@@@@
    @ @             @@              @ @           @@ @
```

Jede Variante ist immer noch eine „4", aber das Netz sieht sie leicht anders – und lernt so,
robuster zu generalisieren. **Wichtig:** Augmentation nur aufs *Training*, nie auf Test/Validierung
(dort will man die echten Daten messen).

## T1.14 – Callbacks: dem Training zuschauen und eingreifen

`model.fit` akzeptiert **Callbacks** – Haken, die nach jeder Epoche feuern:

```python
callbacks = [
    tf.keras.callbacks.EarlyStopping(monitor="val_loss", patience=3,
                                     restore_best_weights=True),   # stoppt bei Stillstand
    tf.keras.callbacks.ModelCheckpoint("best.keras", save_best_only=True),  # sichert Bestes
    tf.keras.callbacks.ReduceLROnPlateau(monitor="val_loss", factor=0.5,
                                         patience=2),              # Lernrate senken
    tf.keras.callbacks.TensorBoard(log_dir="logs"),                # Kurven live ansehen
]
model.fit(x_train, y_train, validation_data=(x_test, y_test),
          epochs=50, callbacks=callbacks)
```

- **EarlyStopping** spart Zeit und verhindert Overfitting (siehe T1.8).
- **ModelCheckpoint** bewahrt den besten Stand – falls spätere Epochen schlechter werden.
- **ReduceLROnPlateau** verkleinert die Schrittweite, wenn es nicht mehr vorangeht – oft der
  letzte Genauigkeits-Prozentpunkt.
- **TensorBoard** zeichnet Loss/Accuracy im Browser (`tensorboard --logdir logs`).

## T1.15 – Transfer Learning: auf Schultern von Riesen

Für kleine Datensätze trainiert man selten von Null. Stattdessen nimmt man ein auf Millionen
Bildern **vortrainiertes** Netz (z. B. MobileNet) und tauscht nur den Kopf aus:

```python
basis = tf.keras.applications.MobileNetV2(
    input_shape=(96,96,3), include_top=False, weights="imagenet")
basis.trainable = False                       # vortrainierte Gewichte einfrieren
model = tf.keras.Sequential([
    basis,
    tf.keras.layers.GlobalAveragePooling2D(),
    tf.keras.layers.Dense(5)                  # eigene 5 Klassen
])
```

Das vortrainierte Netz liefert fertige Merkmale (Kanten, Formen, Texturen); man lernt nur noch
die Zuordnung zu den eigenen Klassen – mit wenigen hundert Bildern statt Millionen. **Für die
Mammut-NPU** sind solche Riesen zu groß; aber das Prinzip „Merkmale wiederverwenden" gilt auch
im Kleinen.

## T1.16 – Architekturen vergleichen (dasselbe MNIST, andere Netze)

Welches Netz ist „richtig"? Man probiert und misst. Typische Ergebnisse auf MNIST:

| Architektur | Parameter | Test-Genauigkeit | NPU-tauglich? |
|---|---|---|---|
| Dense(10) allein (nur Logistik) | 7.850 | ~92 % | ja, aber schwach |
| Dense(128)→Dense(10) (MLP) | ~101.000 | ~98 % | ja |
| **Conv(4)→Conv(8)→Dense(10)** (unser CNN) | **4.266** | **~97 %** | **ideal (klein, Conv)** |
| Conv(32)→Conv(64)→Dense(128)→Dense(10) | ~1,2 Mio | ~99,3 % | zu groß für on-chip |

Die Lehre: Mehr Parameter bringen mehr Genauigkeit – aber mit abnehmendem Ertrag und
steigendem Hardware-Preis. Unser Mini-CNM trifft bewusst den Punkt „klein genug für den
On-Chip-Speicher, gut genug für die Demo". Das ist **Modell-Entwurf als Kompromiss**, nicht
als Jagd nach der letzten Nachkommastelle.

## T1.17 – Das vollständige, lauffähige Trainingsskript

Alles aus diesem Kapitel in einer Datei – das Skript, das die IDE aus
[T7](T7-npu-studio-ide.md) intern ausführt:

```python
import tensorflow as tf

# 1) Daten
(xtr, ytr), (xte, yte) = tf.keras.datasets.mnist.load_data()
xtr = (xtr/255.0).astype("float32")[..., None]
xte = (xte/255.0).astype("float32")[..., None]

# 2) Modell (klein, ReLU, Conv+Dense → NPU-freundlich)
model = tf.keras.Sequential([
    tf.keras.layers.Input((28,28,1)),
    tf.keras.layers.Conv2D(4, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(10),
])

# 3) Kompilieren
model.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])

# 4) Trainieren
model.fit(xtr, ytr, validation_data=(xte, yte),
          epochs=5, batch_size=128,
          callbacks=[tf.keras.callbacks.EarlyStopping(
              monitor="val_loss", patience=3, restore_best_weights=True)])

# 5) Bewerten + speichern
print("Test:", model.evaluate(xte, yte, verbose=0))
model.save("mnist_cnn.keras")
print("gespeichert → mnist_cnn.keras  (bereit für T2-Quantisierung)")
```

Von hier übernimmt [T2](T2-tflite-int8-quantisierung.md): dasselbe `mnist_cnn.keras` wird zu
`mnist_cnn_int8.tflite`.

## T1.18 – Eine Vorhersage-Galerie (richtig und falsch)

Zahlen sind gut, Bilder besser. So sieht man, *was* das trainierte Netz tippt – und wo es irrt:

```python
import numpy as np
pred = np.argmax(model.predict(x_test), axis=1)
prob = np.max(tf.nn.softmax(model.predict(x_test)), axis=1)
# 10 richtige:
richtig = np.where(pred == y_test)[0][:10]
# 10 falsche (die lehrreichen!):
falsch  = np.where(pred != y_test)[0][:10]
for i in falsch:
    print(f"Bild {i}: getippt {pred[i]} ({prob[i]:.0%}), wahr {y_test[i]}")
```

Typische Ausgabe der Fehlerfälle:

```
Bild 247:  getippt 9 (61%), wahr 4     ← offene vs. geschlossene Schlaufe
Bild 320:  getippt 3 (55%), wahr 5     ← runder Bauch verwechselt
Bild 591:  getippt 7 (49%), wahr 2     ← schräger Strich
Bild 1226: getippt 2 (72%), wahr 7     ← Querstrich als Bogen gelesen
```

**Lesart:** Bei den Fehlern ist die Wahrscheinlichkeit oft **niedrig** (49–72 %) – das Netz ist
sich unsicher, genau wie ein Mensch bei einer krakeligen Ziffer. Sich die Fehlerbilder
anzusehen ist Gold: Oft sind es tatsächlich unleserliche Kritzeleien, nicht Modellfehler
(vgl. [KT33](KT33-konfusionsmatrix-analyse.md)).

## T1.19 – Was die Schichten „sehen" (Feature-Maps)

Man kann die Zwischenausgaben (Feature-Maps) ansehen – was Conv0 und Conv1 aus dem Bild machen:

```python
zwischen = tf.keras.Model(model.input,
             [l.output for l in model.layers if "conv" in l.name])
maps = zwischen.predict(x_test[:1])     # Ausgaben beider Conv-Schichten
# maps[0]: (1,14,14,4)  – Conv0: 4 Kanäle
# maps[1]: (1, 7, 7,8)  – Conv1: 8 Kanäle
```

Als ASCII-Skizze für eine „7" (Conv0, ein Kanten-Kanal – hell = aktiv):

```
Eingabe "7"        Conv0-Kanal 0 (Querkanten)   Conv0-Kanal 2 (Schrägkanten)
  @@@@@@@@           @ @ @ @ @ @ .                . . . @ @ . .
       @@            . . . . . . .                . . @ @ . . .
      @@             . . . . . . .                . @ @ . . . .
     @@              . . . . . . .                @ @ . . . . .
```

Kanal 0 leuchtet dort, wo **waagerechte** Kanten sind (der obere Strich der 7), Kanal 2 bei den
**schrägen** (der Abstrich). Das ist keine Magie, sondern was die gelernten Filter aus
[KT4](KT4-faltung-im-detail.md) tun: lokale Muster finden. Conv1 kombiniert diese Kanten dann zu
komplexeren Formteilen.

## T1.20 – Dieselbe Mathematik, ein Bild weit verfolgt

Wer *eine* Ziffer durch das ganze fertige Netz verfolgen will – Pixel für Pixel, Schicht für
Schicht, bis zur Entscheidung – findet das komplett durchgerechnet in
[KT11](KT11-mnist-bild-end-to-end.md). Dort wird aus den `@`/`.`-Pixeln dieser Galerie am Ende
der INT8-Logit, den die NPU liefert. T1 baut und trainiert das Netz; KT11 zeigt, wie es *rechnet*.

## T1.21 – Checkliste „Modell fertig?"

Bevor das Modell in die Quantisierung ([T2](T2-tflite-int8-quantisierung.md)) geht:

```
□ Test-Genauigkeit auf UNGESEHENEN Daten gemessen (nicht Training!)
□ Lernkurve gesund (Train/Val steigen zusammen, keine große Lücke)
□ Konfusionsmatrix angesehen (sind die Fehler plausibel?)
□ nur NPU-taugliche Schichten (Conv2D/Dense) + ReLU
□ klein genug (Parameterzahl × 1 Byte ≤ On-Chip-Speicher)
□ gespeichert (.keras)
```

Erst wenn alle Haken sitzen, lohnt der nächste Schritt. Ein schlechtes float-Modell wird durch
INT8 nicht besser – „garbage in, garbage out" gilt auch hier.

> 🦣 **Die Lehre dieses Kapitels.** Ein Modell zu bauen ist ein handfestes Handwerk in sieben
> Schritten: Daten laden, anschauen, vorverarbeiten; Schichten stapeln; kompilieren;
> `fit`; bewerten; speichern. Keras nimmt uns die Ableitungen ab, aber jeder Schritt ist
> nachvollziehbar – bis hin zum einzelnen Gewichts-Update, das wir von Hand gerechnet haben.
> Und weil wir das Netz von Anfang an **klein, ReLU- und Punktprodukt-lastig** entworfen
> haben, ist es bereit für die Reise auf unsere eigene Hardware. Der nächste Schritt:
> aus `float32` werden 8-Bit-Ganzzahlen.
