# KT29 – Die Keras-API im Überblick

[T1](T1-modell-erstellen.md) baut ein Modell mit Keras. Dieser Anhang ist das Nachschlagewerk
dazu: die Schichten, Modelle und Methoden, die man in der Praxis braucht – mit je einer Zeile,
was sie tun.

## KT29.1 – Die drei Wege, ein Modell zu bauen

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

Für unser NPU-Netz genügt Sequential ([T1.4](T1-modell-erstellen.md)); Functional nutzt die IDE
([T7](T7-npu-studio-ide.md)).

## KT29.2 – Die wichtigsten Schichten

| Schicht | Zweck | NPU? |
|---|---|---|
| `Dense(n)` | voll verbunden, `n` Neuronen | ✅ Punktprodukt |
| `Conv2D(f, k)` | `f` Filter `k×k` | ✅ Punktprodukt |
| `DepthwiseConv2D(k)` | Faltung je Kanal getrennt (sparsam) | ✅ |
| `MaxPooling2D(p)` | Maximum über `p×p` | CPU |
| `Flatten()` | nD → 1D | CPU (nur Umordnen) |
| `Dropout(r)` | Regularisierung (nur Training) | – |
| `BatchNormalization()` | normiert Aktivierungen | in Gewichte faltbar |
| `Activation('relu')` | Aktivierung separat | CPU (Vergleich) |

Für die NPU zählt: `Dense`/`Conv2D`/`DepthwiseConv2D` sind Punktprodukte, der Rest ist CPU-Arbeit
oder verschwindet zur Inferenz.

## KT29.3 – `compile`: Optimizer, Loss, Metrik

```python
model.compile(
    optimizer="adam",            # oder tf.keras.optimizers.Adam(1e-3)
    loss="sparse_categorical_crossentropy",   # Klassifikation, int-Labels
    metrics=["accuracy"])
```

Loss-Auswahl auf einen Blick:

| Aufgabe | Loss |
|---|---|
| Klassifikation, int-Label | `SparseCategoricalCrossentropy` |
| Klassifikation, One-Hot | `CategoricalCrossentropy` |
| binär (ja/nein) | `BinaryCrossentropy` |
| Regression | `MeanSquaredError` / `MeanAbsoluteError` |

## KT29.4 – `fit`, `evaluate`, `predict`

```python
history = model.fit(x, y, epochs=5, batch_size=128,
                    validation_data=(xv, yv), callbacks=[...])
loss, acc = model.evaluate(xtest, ytest)      # finale Bewertung
logits = model.predict(x_neu)                 # Vorhersage (roh)
```

`history.history` enthält die Loss-/Metrik-Kurven je Epoche – die Datenquelle für die
Lernkurven aus [T1.6](T1-modell-erstellen.md).

## KT29.5 – Speichern und Laden

```python
model.save("m.keras")                          # modernes Format (empfohlen)
model = tf.keras.models.load_model("m.keras")
model.save_weights("w.h5"); model.load_weights("w.h5")  # nur Gewichte
model.summary()                                # Schichten + Parameterzahlen
```

`model.summary()` ist das wichtigste Debug-Werkzeug: Es zeigt Formen und Parameterzahlen und
deckt Form-Fehler sofort auf ([KT3.5](KT3-lineare-algebra-tensoren.md)).

## KT29.6 – Nützliche Callbacks

```python
tf.keras.callbacks.EarlyStopping(monitor="val_loss", patience=3, restore_best_weights=True)
tf.keras.callbacks.ModelCheckpoint("best.keras", save_best_only=True)
tf.keras.callbacks.ReduceLROnPlateau(factor=0.5, patience=2)
tf.keras.callbacks.TensorBoard(log_dir="logs")
tf.keras.callbacks.LearningRateScheduler(lambda e: 1e-3 * 0.9**e)
```

(Details und Wirkung in [T1.14](T1-modell-erstellen.md).)

## KT29.7 – Der Weg zur NPU: nur eine Teilmenge

Keras kann vieles, was auf unserer NPU **nicht** läuft: rekurrente Schichten (`LSTM`, `GRU`),
Attention, exotische Aktivierungen. Für den Band-4-Weg beschränkt man sich bewusst auf die
Punktprodukt-Schichten mit ReLU ([T1.11](T1-modell-erstellen.md)). Keras bleibt dasselbe
mächtige Werkzeug – man nutzt nur den Teil, der sich sauber auf INT8-Hardware abbilden lässt.

> 🦣 **Die Lehre dieses Anhangs.** Keras ist ein Baukasten aus Schichten (`Dense`, `Conv2D`, …),
> einem `compile` (Optimizer/Loss/Metrik) und drei Methoden (`fit`/`evaluate`/`predict`). Für die
> NPU wählt man daraus die Punktprodukt-Schichten mit ReLU – und `model.summary()` ist immer der
> erste Griff, wenn eine Form nicht passt.
