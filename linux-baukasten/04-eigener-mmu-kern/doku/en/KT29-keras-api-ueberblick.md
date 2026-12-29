# KT29 – The Keras API at a Glance

[T1](T1-modell-erstellen.md) builds a model with Keras. This appendix is the reference work
for it: the layers, models and methods one needs in practice – each with one line on
what they do.

## KT29.1 – The Three Ways to Build a Model

```python
# (1) Sequential – ein linearer Stapel (einfachster Fall)
model = tf.keras.Sequential([layer1, layer2, ...])

# (2) Functional – ein Graph (Verzweigungen möglich)
inp = tf.keras.Input(shape); x = layer1(inp); out = layer2(x)
model = tf.keras.Model(inp, out)

# (3) Subclassing – volle Kontrolle (eigene call()-Methode)
class MeinNetz(tf.keras.Model):
    def call(self, x): return self.d2(self.d1(x))
```

For our NPU net, Sequential suffices ([T1.4](T1-modell-erstellen.md)); the IDE uses Functional
([T7](T7-npu-studio-ide.md)).

## KT29.2 – The Most Important Layers

| Layer | Purpose | NPU? |
|---|---|---|
| `Dense(n)` | fully connected, `n` neurons | ✅ dot product |
| `Conv2D(f, k)` | `f` filters `k×k` | ✅ dot product |
| `DepthwiseConv2D(k)` | convolution per channel separately (economical) | ✅ |
| `MaxPooling2D(p)` | maximum over `p×p` | CPU |
| `Flatten()` | nD → 1D | CPU (only reordering) |
| `Dropout(r)` | regularization (training only) | – |
| `BatchNormalization()` | normalizes activations | foldable into weights |
| `Activation('relu')` | activation separately | CPU (comparison) |

For the NPU what counts: `Dense`/`Conv2D`/`DepthwiseConv2D` are dot products, the rest is CPU work
or disappears at inference.

## KT29.3 – `compile`: Optimizer, Loss, Metric

```python
model.compile(
    optimizer="adam",            # oder tf.keras.optimizers.Adam(1e-3)
    loss="sparse_categorical_crossentropy",   # Klassifikation, int-Labels
    metrics=["accuracy"])
```

Loss selection at a glance:

| Task | Loss |
|---|---|
| classification, int label | `SparseCategoricalCrossentropy` |
| classification, one-hot | `CategoricalCrossentropy` |
| binary (yes/no) | `BinaryCrossentropy` |
| regression | `MeanSquaredError` / `MeanAbsoluteError` |

## KT29.4 – `fit`, `evaluate`, `predict`

```python
history = model.fit(x, y, epochs=5, batch_size=128,
                    validation_data=(xv, yv), callbacks=[...])
loss, acc = model.evaluate(xtest, ytest)      # finale Bewertung
logits = model.predict(x_neu)                 # Vorhersage (roh)
```

`history.history` contains the loss/metric curves per epoch – the data source for the
learning curves from [T1.6](T1-modell-erstellen.md).

## KT29.5 – Saving and Loading

```python
model.save("m.keras")                          # modernes Format (empfohlen)
model = tf.keras.models.load_model("m.keras")
model.save_weights("w.h5"); model.load_weights("w.h5")  # nur Gewichte
model.summary()                                # Schichten + Parameterzahlen
```

`model.summary()` is the most important debug tool: it shows shapes and parameter counts and
exposes shape errors immediately ([KT3.5](KT3-lineare-algebra-tensoren.md)).

## KT29.6 – Useful Callbacks

```python
tf.keras.callbacks.EarlyStopping(monitor="val_loss", patience=3, restore_best_weights=True)
tf.keras.callbacks.ModelCheckpoint("best.keras", save_best_only=True)
tf.keras.callbacks.ReduceLROnPlateau(factor=0.5, patience=2)
tf.keras.callbacks.TensorBoard(log_dir="logs")
tf.keras.callbacks.LearningRateScheduler(lambda e: 1e-3 * 0.9**e)
```

(Details and effect in [T1.14](T1-modell-erstellen.md).)

## KT29.7 – The Path to the NPU: Only a Subset

Keras can do many things that do **not** run on our NPU: recurrent layers (`LSTM`, `GRU`),
attention, exotic activations. For the Volume 4 path one deliberately restricts oneself to the
dot-product layers with ReLU ([T1.11](T1-modell-erstellen.md)). Keras remains the same
powerful tool – one just uses the part that maps cleanly onto INT8 hardware.

> 🦣 **The lesson of this appendix.** Keras is a construction kit of layers (`Dense`, `Conv2D`, …),
> a `compile` (optimizer/loss/metric) and three methods (`fit`/`evaluate`/`predict`). For the
> NPU one chooses from them the dot-product layers with ReLU – and `model.summary()` is always the
> first reach when a shape does not fit.
