# T1 – Building and Training the TensorFlow Model (Step by Step)

In [T0](T0-einfuehrung-tensorflow.md) we understood *what* a neural network is:
a stacked chain of dot product and activation whose weights are learned from examples.
Now we build such a network **for real** – from the empty Python file to the
fully trained model that recognizes handwriting. Every line of code is explained, every
intermediate step shown with numbers and pictures. At the end there is a model that in
[T2](T2-tflite-int8-quantisierung.md) is shrunk to INT8 and from [T4](T4-npu-hardware.md) onward
brought onto our own hardware.

> **Note on following along.** All code snippets run in Python with TensorFlow ≥ 2.12.
> Anyone who does not want to install anything presses a button in [T7](T7-npu-studio-ide.md) (NPU Studio)
> and gets exactly this model. Anyone who wants the full picture reads along here.

## T1.1 – The Goal: recognizing a handwritten digit

Our task is the classic of machine learning: **MNIST**. These are 70,000
grey little images of 28×28 pixels, each showing a handwritten digit 0–9, each labeled with
the correct digit. From the 784 pixels the network is to pick the right one of the ten
digits.

This is what a single MNIST image looks like when you paint the pixel brightness in text
characters (`.`=dark, `@`=bright) – here a "7":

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

Each of these `@`/`.` positions is a number 0…255. **That is the input** `x`. The desired
output `y` is the number `7`. 70,000 such pairs – from those the network learns.

The whole path of this chapter in one picture:

```mermaid
flowchart LR
  D["① Load data<br/>MNIST 70k images"]
  P["② Preprocess<br/>normalize, shape, batches"]
  M["③ Build model<br/>Keras layers"]
  C["④ Compile<br/>optimizer+loss+metric"]
  T["⑤ Train<br/>model.fit"]
  E["⑥ Evaluate<br/>evaluate + predict"]
  S["⑦ Save<br/>.keras / SavedModel"]
  D --> P --> M --> C --> T --> E --> S
  E -.bad? back to.-> M
```

## T1.2 – Setting up: importing TensorFlow

```python
import tensorflow as tf           # das ganze Framework
import numpy as np                # Zahlen-Arrays (TF spricht fließend NumPy)
import matplotlib.pyplot as plt   # zum Anschauen der Bilder/Kurven

print("TensorFlow", tf.__version__)       # z.B. 2.15.0
print("GPU:", tf.config.list_physical_devices("GPU"))   # [] = läuft auf CPU, auch ok
```

**Line by line:** `tensorflow` is the machinery (tensors, autograd, Keras).
`numpy` supplies the arrays in which the images live – TF computes with them seamlessly.
`matplotlib` is just for the eye (drawing images and training curves). The last print
reveals whether a GPU is present; for our tiny model the CPU is plenty.

## T1.3 – The data: load, look, preprocess

### Load

```python
mnist = tf.keras.datasets.mnist
(x_train, y_train), (x_test, y_test) = mnist.load_data()

print(x_train.shape)   # (60000, 28, 28)  -> 60k Bilder à 28x28
print(x_train.dtype)   # uint8            -> Pixel 0..255
print(y_train[:10])    # [5 0 4 1 9 2 1 3 1 4] -> die Labels
```

Keras ships MNIST ready to use. `x_train` is a **3D tensor** `[60000, 28, 28]`: 60,000
images, each 28×28. `y_train` is a vector with 60,000 labels (each 0–9). 10,000 further
images (`x_test`) the network **never** gets to see for learning – on them we honestly measure
whether it *generalizes* (see [T0](T0-einfuehrung-tensorflow.md), overfitting).

### Looking (always first!)

```python
plt.figure(figsize=(8, 3))
for i in range(10):
    plt.subplot(2, 5, i + 1)
    plt.imshow(x_train[i], cmap="gray")
    plt.title(str(y_train[i])); plt.axis("off")
plt.tight_layout(); plt.show()
```

A picture says more than any statistic: you immediately see that digits are sometimes thick,
sometimes thin, sometimes slanted – exactly the variety that the network must abstract away. **Rule No. 1 in
ML: look at your data before you train anything.**

### Preprocessing

Three small but decisive steps:

```python
# 1) Helligkeit 0..255  ->  0.0..1.0  (Netze lernen mit kleinen Zahlen besser)
x_train = x_train.astype("float32") / 255.0
x_test  = x_test.astype("float32")  / 255.0

# 2) Kanal-Dimension anhängen: (28,28) -> (28,28,1)  (Conv2D will [H,W,C])
x_train = x_train[..., None]   # Form jetzt (60000, 28, 28, 1)
x_test  = x_test[...,  None]

# 3) Labels bleiben als Ganzzahl 0..9 (dazu passt SparseCategoricalCrossentropy)
```

**Why normalize?** Weights start small and the learning steps are small; inputs in the
range 0…1 fit that and the training becomes stable. **Why the channel?** A
convolution layer expects images as `[height, width, channels]` – for greyscale one channel
is enough, but the dimension must be there.

> 🔎 **Remember:** The preprocessing we grant the training here we must later **reproduce exactly**
> on the board – otherwise the NPU sees numbers different from the training. In
> [T6](T6-modell-aufs-board.md) exactly this `/255` turns up again.

## T1.4 – Building the model: layer by layer

Now the heart of it. We use **Keras**, the high-level API in TensorFlow. Two styles
are available; we show both, since they produce the same network.

### Variant A – the Sequential stack (simplest)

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

**What each layer does:**

| Layer | Input shape | Output shape | What happens |
|---|---|---|---|
| `Input` | – | `(28,28,1)` | only fixes the shape, computes nothing |
| `Conv2D(4,3,strides=2)` | `(28,28,1)` | `(14,14,4)` | 4 filters of 3×3 glide over the image, `strides=2` halves the resolution, ReLU turns negatives into 0 |
| `Conv2D(8,3,strides=2)` | `(14,14,4)` | `(7,7,8)` | 8 filters see the 4 preceding channels, look for more complex patterns |
| `Flatten` | `(7,7,8)` | `(392,)` | unrolls the 3D grid into one long vector |
| `Dense(10)` | `(392,)` | `(10,)` | fully connected: 10 neurons, each a dot product over all 392 values → 10 "logits" |

The 10 output numbers are called **logits** – the larger the logit of a class, the more confident
the network is. (The conversion into real probabilities is done by `softmax`; for
training we leave the logits raw, which is numerically more stable.)

### Inspecting the model

```python
model.summary()
```

prints a table like this one (numbers for exactly this network):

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

**Where do the numbers come from?** It is worth recomputing, it demystifies everything:

- `conv2d`: 4 filters × (3×3×1 weights + 1 bias) = 4 × 10 = **40**.
- `conv2d_1`: 8 filters × (3×3×**4** input channels + 1 bias) = 8 × 37 = **296**.
- `dense`: 392 inputs × 10 neurons + 10 bias = 3920 + 10 = **3930**.
- Sum **4,266** weights. That is tiny – and exactly right for a small NPU.

The `None` in each shape is the **batch dimension**: Keras leaves open how many images
run through at the same time (see [T0](T0-einfuehrung-tensorflow.md), tensors = stacks).

### Variant B – the Functional API (more flexible)

The same network, only wired explicitly as a graph – useful as soon as layers
branch:

```python
inp = tf.keras.Input(shape=(28, 28, 1))
x   = tf.keras.layers.Conv2D(4, 3, strides=2, padding="same", activation="relu")(inp)
x   = tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu")(x)
x   = tf.keras.layers.Flatten()(x)
out = tf.keras.layers.Dense(10)(x)
model = tf.keras.Model(inp, out)
```

You read it from top to bottom: each call `layer(...)(previous)` attaches a layer to
the strand so far. `tf.keras.Model(inp, out)` ties input and output into the finished
model. Exactly this notation is used by the IDE in [T7](T7-npu-studio-ide.md).

## T1.5 – Compiling: optimizer, loss, metric

The model now knows *how it computes*, but not yet *how it learns*. That is what `compile` says:

```python
model.compile(
    optimizer=tf.keras.optimizers.Adam(learning_rate=1e-3),
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"],
)
```

- **optimizer = Adam.** The optimizer carries out the gradient descent
  ([T0](T0-einfuehrung-tensorflow.md), T0.4). Plain SGD works too, but **Adam** adapts the
  step size per weight automatically and converges almost always faster and more
  stably. `learning_rate=1e-3` is the proven starting value.
- **loss = SparseCategoricalCrossentropy.** The measure of "how wrong". *Sparse*, because our
  labels are simple integers 0–9 (not one-hot vectors). `from_logits=True` says:
  "the last layer delivers raw logits, apply softmax internally."
- **metrics = accuracy.** Only for us humans to look at: the fraction of correctly picked
  digits. The metric does not influence learning – the loss does.

```mermaid
flowchart LR
  F["Forward Pass<br/>compute logits"] --> L["Loss<br/>how wrong?"]
  L --> B["Backprop<br/>gradients"]
  B --> O["Adam<br/>adjust weights"]
  O -->|next batch| F
```

## T1.6 – Training: `model.fit`

Now the network learns. A single call starts the loop from the diagram above:

```python
history = model.fit(
    x_train, y_train,
    validation_data=(x_test, y_test),
    epochs=5,            # 5-mal den ganzen Trainingssatz durchgehen
    batch_size=128,      # je 128 Bilder vor einem Gewichts-Update
)
```

- **epochs=5:** One *epoch* = all 60,000 images seen once. Five passes are plenty
  for MNIST to clear 98 %.
- **batch_size=128:** The correction happens not after every image, but after chunks of 128.
  That smooths the gradients and uses the hardware better. 60000/128 ≈ **469 steps** per
  epoch.
- **validation_data:** After each epoch Keras measures loss and accuracy on the
  *unseen* test images. The difference between train and val accuracy is the
  overfitting alarm.

The output looks like this (example values):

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

**Read this table like a thriller:** `loss` falls (the network gets better),
`accuracy` rises, and – decisively – `val_accuracy` rises **along with it**. As long as training and
validation climb together, the network learns real patterns, not things memorized by rote.

### Drawing the learning curve

```python
plt.plot(history.history["accuracy"],     label="Training")
plt.plot(history.history["val_accuracy"], label="Validierung")
plt.xlabel("Epoche"); plt.ylabel("Genauigkeit"); plt.legend(); plt.show()
```

As an ASCII sketch, so the pattern is visible here in the book too:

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

Both climb together → good. Train keeps rising while val *falls* → **overfitting**
(see T1.8).

## T1.7 – Evaluating and Predicting

```python
test_loss, test_acc = model.evaluate(x_test, y_test, verbose=0)
print(f"Testgenauigkeit: {test_acc:.4f}")        # z.B. 0.9672

# Eine konkrete Vorhersage:
logits = model.predict(x_test[:1])               # Form (1, 10)
probs  = tf.nn.softmax(logits)[0]                # in Wahrscheinlichkeiten
print("getippt:", int(tf.argmax(probs)), " wahr:", int(y_test[0]))
```

`predict` delivers the 10 logits; `softmax` turns them into probabilities that add up to
1; `argmax` takes the largest. For a test image of the digit "7", say:

```
Logits:  [ -2.1  -0.4   1.0   0.2  -1.3   0.1  -3.0   8.7   0.5   2.2 ]
Softmax: [ 0.00  0.00  0.00  0.00  0.00  0.00  0.00  0.98  0.00  0.01 ]
                                                   ^ Index 7 = "7" mit 98 %
```

### Where does the network err? (confusion matrix)

```python
import numpy as np
pred = np.argmax(model.predict(x_test), axis=1)
cm = tf.math.confusion_matrix(y_test, pred).numpy()
print(cm)     # cm[i][j] = wie oft echte i als j getippt
```

The diagonal are the hits, everything beside it the errors. Typically MNIST confuses `4↔9`
and `3↔5` – digits that humans too write sloppily alike. Looking at such error images
is worth gold: it shows *what* the network finds hard.

## T1.8 – When it gets stuck: under- and overfitting

Two ailments, two remedies:

```mermaid
flowchart TB
  U["Underfitting<br/>train acc low<br/>network too weak/trained too briefly"]
  O["Overfitting<br/>train high, val low<br/>network memorizes"]
  U -->|remedy| UM["more layers/filters,<br/>more epochs, higher LR"]
  O -->|remedy| OM["dropout, data augmentation,<br/>fewer parameters, stop earlier"]
```

**Dropout** as an example – during training randomly switches off neurons so the network
does not rely on individual ones:

```python
tf.keras.layers.Dropout(0.25)   # 25 % der Aktivierungen zufällig auf 0, nur beim Training
```

**Data augmentation** artificially creates more variety (slight rotation/shifting of the
digits) so the network becomes more robust. **EarlyStopping** aborts as soon as `val_loss` no longer
falls:

```python
cb = tf.keras.callbacks.EarlyStopping(monitor="val_loss", patience=2,
                                      restore_best_weights=True)
model.fit(..., callbacks=[cb])
```

## T1.9 – What really happens during training (a mini network by hand)

So that `model.fit` does not stay a black box, we compute **one** learning step of a tiny
network completely by hand: one neuron, one input, target value `y=1`.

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

**Backward (chain rule):**
```
dL/da = 2(a - y) = 2(0.5 - 1) = -1.0
da/dz = a(1-a)   = 0.5·0.5      = 0.25
dz/dw = x = 2.0 ,  dz/db = 1
dL/dw = dL/da · da/dz · dz/dw = -1.0 · 0.25 · 2.0 = -0.5
dL/db = dL/da · da/dz · dz/db = -1.0 · 0.25 · 1.0 = -0.25
```

**Update (step against the gradient):**
```
w ← w - η·dL/dw = 0 - 0.1·(-0.5) = +0.05
b ← b - η·dL/db = 0 - 0.1·(-0.25) = +0.025
```

**Check – was the step good?**
```
z' = 0.05·2 + 0.025 = 0.125 ;  a' = sigmoid(0.125) = 0.5312
L' = (0.5312 - 1)^2 = 0.2198   <  0.25  ✔ Loss gefallen!
```

Exactly this is what `model.fit` does – only a million times over, across all weights at once, with Adam
as a clever step controller. **There is no more magic behind it.**

## T1.10 – Saving the model

```python
model.save("mnist_cnn.keras")          # modernes Keras-Format (ein Datei-Container)
# Alternativen:
model.save("mnist_cnn")                 # SavedModel-Ordner (TF-Standard, mit Signaturen)
model.save("mnist_cnn.h5")             # altes HDF5-Format
```

In the saved model there are **three** things: the *architecture* (which layers), the
*weights* (the 4,266 learned numbers) and the *training configuration* (optimizer/loss).
For the path to the board we mainly need architecture + weights – out of them
TensorFlow Lite in [T2](T2-tflite-int8-quantisierung.md) makes the compact INT8 `.tflite`.

## T1.11 – Designed for the NPU: what to watch out for

Not every model fits well onto a small self-built NPU. Our network is deliberately
NPU-friendly – these decisions pay off in [T4](T4-npu-hardware.md):

- **Only `Conv2D` and `Dense`.** Both are at heart a dot product – exactly what our
  DSP-MAC can do in hardware. Exotic layers (attention, LSTM) the CPU would have to handle.
- **Only `ReLU`.** ReLU is `max(0, x)` – in INT8 a simple comparison. Sigmoid/tanh
  would need expensive tables.
- **Keep it small.** 4,266 weights fit comfortably into the on-chip memory; a network with
  millions of weights would constantly have to reload from the slow SDRAM.
- **`strides=2` instead of long pooling chains.** Reduces the data volume early and keeps the
  intermediate tensors small.

## T1.12 – Loading your own data (it is not always MNIST)

MNIST comes ready – your own data does not. Three typical cases:

**Images from folders** (one subfolder per class):

```python
train = tf.keras.utils.image_dataset_from_directory(
    "daten/train", image_size=(28, 28), color_mode="grayscale",
    batch_size=128, label_mode="int")
# ergibt ein tf.data.Dataset von (bild, label)-Batches, Labels aus den Ordnernamen
```

**Tables (CSV)** – e.g. sensor values:

```python
import pandas as pd
df = pd.read_csv("messungen.csv")
x = df[["temp", "druck", "feuchte"]].to_numpy("float32")
y = df["klasse"].to_numpy("int32")
```

**A `tf.data` pipeline** (fast, memory-friendly, for large data volumes):

```python
ds = (tf.data.Dataset.from_tensor_slices((x_train, y_train))
        .shuffle(10000)          # durchmischen (gegen Reihenfolge-Lernen)
        .batch(128)              # Häppchen bilden
        .prefetch(tf.data.AUTOTUNE))  # nächsten Batch laden, während GPU rechnet
model.fit(ds, epochs=5)
```

`shuffle` prevents the network from learning the order; `prefetch` overlaps loading and
computing. For MNIST that is luxury, for large datasets a must.

## T1.13 – Data augmentation: out of 1 image make 100

More variety without more data: small, label-preserving changes. As layers that are active
only during training:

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

Each variant is still a "4", but the network sees it slightly differently – and thus learns
to generalize more robustly. **Important:** augmentation only on *training*, never on test/validation
(there you want to measure the real data).

## T1.14 – Callbacks: watching the training and intervening

`model.fit` accepts **callbacks** – hooks that fire after each epoch:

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

- **EarlyStopping** saves time and prevents overfitting (see T1.8).
- **ModelCheckpoint** preserves the best state – in case later epochs get worse.
- **ReduceLROnPlateau** shrinks the step size when progress stalls – often the
  last percentage point of accuracy.
- **TensorBoard** draws loss/accuracy in the browser (`tensorboard --logdir logs`).

## T1.15 – Transfer learning: on the shoulders of giants

For small datasets one rarely trains from zero. Instead one takes a network **pretrained**
on millions of images (e.g. MobileNet) and swaps out only the head:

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

The pretrained network delivers ready-made features (edges, shapes, textures); one learns only
the mapping to one's own classes – with a few hundred images instead of millions. **For the
Mammut NPU** such giants are too big; but the principle "reuse features" holds also
on a small scale.

## T1.16 – Comparing architectures (same MNIST, different networks)

Which network is "right"? One tries and measures. Typical results on MNIST:

| Architecture | Parameters | Test accuracy | NPU-capable? |
|---|---|---|---|
| Dense(10) alone (just logistic) | 7,850 | ~92 % | yes, but weak |
| Dense(128)→Dense(10) (MLP) | ~101,000 | ~98 % | yes |
| **Conv(4)→Conv(8)→Dense(10)** (our CNN) | **4,266** | **~97 %** | **ideal (small, Conv)** |
| Conv(32)→Conv(64)→Dense(128)→Dense(10) | ~1.2 M | ~99.3 % | too big for on-chip |

The lesson: more parameters bring more accuracy – but with diminishing returns and
rising hardware price. Our mini CNN deliberately hits the point "small enough for the
on-chip memory, good enough for the demo". That is **model design as a compromise**, not
as a hunt for the last decimal place.

## T1.17 – The complete, runnable training script

Everything from this chapter in one file – the script that the IDE from
[T7](T7-npu-studio-ide.md) runs internally:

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

From here [T2](T2-tflite-int8-quantisierung.md) takes over: the same `mnist_cnn.keras` becomes
`mnist_cnn_int8.tflite`.

## T1.18 – A prediction gallery (right and wrong)

Numbers are good, images better. This is how you see *what* the trained network picks – and where it errs:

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

Typical output of the error cases:

```
Bild 247:  getippt 9 (61%), wahr 4     ← offene vs. geschlossene Schlaufe
Bild 320:  getippt 3 (55%), wahr 5     ← runder Bauch verwechselt
Bild 591:  getippt 7 (49%), wahr 2     ← schräger Strich
Bild 1226: getippt 2 (72%), wahr 7     ← Querstrich als Bogen gelesen
```

**How to read it:** in the errors the probability is often **low** (49–72 %) – the network is
unsure, just like a human with a scrawled digit. Looking at the error images
is gold: often they are indeed illegible scribbles, not model mistakes
(cf. [KT33](KT33-konfusionsmatrix-analyse.md)).

## T1.19 – What the layers "see" (feature maps)

One can look at the intermediate outputs (feature maps) – what Conv0 and Conv1 make of the image:

```python
zwischen = tf.keras.Model(model.input,
             [l.output for l in model.layers if "conv" in l.name])
maps = zwischen.predict(x_test[:1])     # Ausgaben beider Conv-Schichten
# maps[0]: (1,14,14,4)  – Conv0: 4 Kanäle
# maps[1]: (1, 7, 7,8)  – Conv1: 8 Kanäle
```

As an ASCII sketch for a "7" (Conv0, one edge channel – bright = active):

```
Eingabe "7"        Conv0-Kanal 0 (Querkanten)   Conv0-Kanal 2 (Schrägkanten)
  @@@@@@@@           @ @ @ @ @ @ .                . . . @ @ . .
       @@            . . . . . . .                . . @ @ . . .
      @@             . . . . . . .                . @ @ . . . .
     @@              . . . . . . .                @ @ . . . . .
```

Channel 0 lights up where there are **horizontal** edges (the top stroke of the 7), channel 2 at the
**slanted** ones (the downstroke). That is no magic, but what the learned filters from
[KT4](KT4-faltung-im-detail.md) do: find local patterns. Conv1 then combines these edges into
more complex shape parts.

## T1.20 – The same mathematics, one image followed all the way

Anyone who wants to follow *one* digit through the whole finished network – pixel by pixel, layer by
layer, up to the decision – finds it computed completely in
[KT11](KT11-mnist-bild-end-to-end.md). There, out of the `@`/`.` pixels of this gallery, at the end
comes the INT8 logit that the NPU delivers. T1 builds and trains the network; KT11 shows how it *computes*.

## T1.21 – Checklist "model finished?"

Before the model goes into quantization ([T2](T2-tflite-int8-quantisierung.md)):

```
□ Test-Genauigkeit auf UNGESEHENEN Daten gemessen (nicht Training!)
□ Lernkurve gesund (Train/Val steigen zusammen, keine große Lücke)
□ Konfusionsmatrix angesehen (sind die Fehler plausibel?)
□ nur NPU-taugliche Schichten (Conv2D/Dense) + ReLU
□ klein genug (Parameterzahl × 1 Byte ≤ On-Chip-Speicher)
□ gespeichert (.keras)
```

Only when all the boxes are ticked is the next step worthwhile. A bad float model is not made better
by INT8 – "garbage in, garbage out" holds here too.

> 🦣 **The lesson of this chapter.** Building a model is a tangible craft in seven
> steps: load data, look, preprocess; stack layers; compile;
> `fit`; evaluate; save. Keras takes the derivatives off our hands, but every step is
> traceable – down to the single weight update that we computed by hand.
> And because we designed the network from the start to be **small, ReLU- and dot-product-heavy**,
> it is ready for the journey onto our own hardware. The next step:
> out of `float32` come 8-bit integers.
