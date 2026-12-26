# T8 – Das TensorFlow-Modell in Jupyter Lab erstellen

[T1](T1-modell-erstellen.md) zeigt *was* man beim Modellbau tut, [T7](T7-npu-studio-ide.md) die
fertige IDE. Dieses Kapitel zeigt den **interaktiven** Weg dazwischen: ein TensorFlow-Modell in
**Jupyter Lab** Zelle für Zelle entwickeln, ansehen, trainieren, quantisieren – und am Ende den
C-Header für die NPU exportieren. Jupyter ist das Werkzeug, in dem ML-Entwicklung wirklich
stattfindet: ausprobieren, sofort sehen, weiterbauen.

## T8.1 – Was ist Jupyter Lab?

Jupyter Lab ist eine browserbasierte Entwicklungsumgebung für **Notebooks**: Dokumente aus
**Zellen**, die man einzeln ausführt. Eine Code-Zelle rechnet und zeigt ihr Ergebnis direkt
darunter – Zahlen, Tabellen, **Bilder**, Diagramme. Dazwischen stehen Text-Zellen (Markdown) mit
Erklärungen. Das macht Jupyter ideal fürs **explorative** Arbeiten: Man ändert eine Zelle, führt
sie aus, sieht sofort das Ergebnis, ohne das ganze Programm neu zu starten.

```mermaid
flowchart LR
  C1["Zelle 1: Daten laden"] -->|Shift+Enter| O1["Ausgabe: Formen"]
  C2["Zelle 2: Bild zeigen"] -->|Shift+Enter| O2["Ausgabe: das Bild"]
  C3["Zelle 3: trainieren"] -->|Shift+Enter| O3["Ausgabe: Lernkurve"]
  O1 --> C2 --> O2 --> C3 --> O3
```

## T8.2 – Installieren und starten

```bash
# in einer (am besten frischen) Python-Umgebung:
python3 -m venv tf-env && source tf-env/bin/activate
pip install jupyterlab tensorflow matplotlib numpy

# starten (öffnet den Browser):
jupyter lab
```

Jupyter Lab öffnet sich im Browser. Links der Dateibrowser, rechts die Arbeitsfläche. Mit
**„Python 3 Notebook"** ein neues Notebook anlegen (`mnist_npu.ipynb`). Jede Zelle führt man mit
**Shift+Enter** aus.

> 💡 Ohne lokale Installation geht es auch online (z. B. Google Colab) – dort ist TensorFlow schon
> installiert, oft mit Gratis-GPU. Der Code ist identisch.

## T8.3 – Zelle 1: Umgebung prüfen

```python
import tensorflow as tf, numpy as np, matplotlib.pyplot as plt
print("TensorFlow", tf.__version__)
print("GPU:", tf.config.list_physical_devices("GPU"))
```
Ausgabe z. B. `TensorFlow 2.15.0` / `GPU: []` (CPU reicht für unser Mini-Netz). Läuft die Zelle
ohne Fehler, ist die Umgebung bereit.

## T8.4 – Zelle 2: Daten laden und ANSEHEN

```python
(xtr, ytr), (xte, yte) = tf.keras.datasets.mnist.load_data()
print("Trainingsbilder:", xtr.shape, "Labels:", ytr.shape)

plt.figure(figsize=(8,2))
for i in range(8):
    plt.subplot(1,8,i+1); plt.imshow(xtr[i], cmap="gray"); plt.title(ytr[i]); plt.axis("off")
plt.show()
```
**Das ist Jupyters Stärke:** Die Bilder erscheinen *sofort* unter der Zelle. Man sieht die
Ziffern, bevor man irgendetwas trainiert – Regel Nr. 1 ([T1.3](T1-modell-erstellen.md)), hier in
einer Zelle erledigt.

## T8.5 – Zelle 3: Vorverarbeiten

```python
xtr = (xtr/255.0).astype("float32")[..., None]   # 0..1, Kanal-Achse
xte = (xte/255.0).astype("float32")[..., None]
print("neue Form:", xtr.shape, "min/max:", xtr.min(), xtr.max())
```
Die Ausgabe `(60000,28,28,1) 0.0 1.0` bestätigt auf einen Blick: Form und Wertebereich stimmen.

## T8.6 – Zelle 4: Modell bauen und ansehen

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input((28,28,1)),
    tf.keras.layers.Conv2D(4, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(10),
])
model.summary()
```
`model.summary()` druckt die Schichten-Tabelle direkt ins Notebook (Formen, Parameterzahlen – vgl.
[T1.4](T1-modell-erstellen.md)). Stimmt etwas mit den Formen nicht, sieht man es hier sofort.

## T8.7 – Zelle 5: Kompilieren und trainieren (mit Live-Ausgabe)

```python
model.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])
hist = model.fit(xtr, ytr, validation_data=(xte, yte),
                 epochs=5, batch_size=128)
```
In Jupyter läuft der Fortschrittsbalken **live** in der Zelle – man sieht `loss`/`val_accuracy`
Epoche für Epoche wachsen ([T1.6](T1-modell-erstellen.md)). Kein Warten auf ein fertiges Log.

## T8.8 – Zelle 6: Lernkurve zeichnen

```python
plt.plot(hist.history["accuracy"], label="Training")
plt.plot(hist.history["val_accuracy"], label="Validierung")
plt.xlabel("Epoche"); plt.ylabel("Genauigkeit"); plt.legend(); plt.grid(True); plt.show()
```
Die Kurve erscheint sofort – steigen beide Linien zusammen, ist das Netz gesund
([T1.8](T1-modell-erstellen.md), [KT32](KT32-trainingslog-gelesen.md)). In Jupyter ändert man die
Epochenzahl in Zelle 5, führt neu aus und vergleicht die Kurven direkt.

## T8.9 – Zelle 7: Bewerten und Fehler ansehen

```python
pred = np.argmax(model.predict(xte), axis=1)
print("Testgenauigkeit:", (pred == yte).mean())

falsch = np.where(pred != yte)[0][:6]
plt.figure(figsize=(8,2))
for k,i in enumerate(falsch):
    plt.subplot(1,6,k+1); plt.imshow(xte[i,...,0], cmap="gray")
    plt.title(f"{pred[i]}≠{yte[i]}"); plt.axis("off")
plt.show()
```
Die Fehlerbilder erscheinen direkt – meist krakelige Ziffern, die auch Menschen schwerfallen
([KT33](KT33-konfusionsmatrix-analyse.md)). Genau dieses „hinschauen, wo es irrt" macht Jupyter
mühelos.

## T8.10 – Zelle 8: INT8-Quantisierung

```python
def rep_data():
    for i in range(200):
        yield [xtr[i:i+1]]

conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep_data
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8
conv.inference_output_type = tf.int8
tfl = conv.convert()
open("mnist_int8.tflite","wb").write(tfl)
print("INT8-Modell:", len(tfl), "Bytes")
```
Die Ausgabe zeigt die Dateigröße – rund 4× kleiner als float ([T2](T2-tflite-int8-quantisierung.md)).
Das `representative_dataset` liefert echte Bilder, damit die Aktivierungs-Skalen stimmen.

## T8.11 – Zelle 9: INT8-Genauigkeit prüfen

```python
interp = tf.lite.Interpreter(model_content=tfl); interp.allocate_tensors()
inp, out = interp.get_input_details()[0], interp.get_output_details()[0]
s, z = inp["quantization"]
ok = 0
for i in range(2000):
    q = np.round(xte[i]/s + z).astype(np.int8)[None]
    interp.set_tensor(inp["index"], q); interp.invoke()
    if np.argmax(interp.get_tensor(out["index"])) == yte[i]: ok += 1
print("INT8-Genauigkeit:", ok/2000)
```
Man vergleicht direkt mit der float-Genauigkeit aus Zelle 7 – der Verlust ist typisch ~0,2 %
([KT18.6](KT18-trainingsexperimente.md)). So *sieht* man in Jupyter, dass INT8 kaum kostet.

## T8.12 – Zelle 10: Quant-Parameter extrahieren (für die NPU)

```python
for d in interp.get_tensor_details():
    sc, zp = d["quantization"]
    if sc: print(f'{d["name"][:30]:30s} S={sc:.6g}  Z={zp}')
```
Diese `S`/`Z`-Werte sind die Brücke zur NPU-Registerkarte ([T2.6](T2-tflite-int8-quantisierung.md),
[T6.4](T6-modell-aufs-board.md)). In der Praxis ruft man hier `quantize.py`
([T7](T7-npu-studio-ide.md)) auf, das daraus `M0`/`shift`/`bias`/`zp` und die gepackten Gewichte
rechnet und einen C-Header schreibt:

```python
# im Notebook ein Shell-Kommando ausführen (das '!' startet die Shell):
!python3 quantize.py mnist_int8.tflite npu_model.h
print(open("npu_model.h").read()[:400])    # Anfang des Headers zeigen
```
Damit liegt `npu_model.h` vor – fertig für den Board-Code aus [T6](T6-modell-aufs-board.md).

## T8.13 – Der ganze Notebook-Ablauf

```mermaid
flowchart TB
  Z1["Z1 Umgebung"] --> Z2["Z2 Daten + ansehen"] --> Z3["Z3 vorverarbeiten"]
  Z3 --> Z4["Z4 Modell + summary"] --> Z5["Z5 trainieren (live)"] --> Z6["Z6 Lernkurve"]
  Z6 --> Z7["Z7 bewerten + Fehler"] --> Z8["Z8 INT8 quantisieren"]
  Z8 --> Z9["Z9 INT8-Genauigkeit"] --> Z10["Z10 Parameter → npu_model.h"]
  Z10 --> B["→ Board (T6)"]
```

Zehn Zellen vom leeren Notebook bis zum NPU-Header. **Der Clou von Jupyter:** Jeder Schritt ist
sofort sichtbar und einzeln wiederholbar – man probiert eine andere Architektur in Zelle 4,
führt Z4–Z7 neu aus und sieht in Sekunden, ob es besser wird.

## T8.14 – Tipps für sauberes Arbeiten in Jupyter

- **Reihenfolge zählt:** Zellen bauen aufeinander auf. Bei Verwirrung „Kernel → Restart & Run
  All" – führt alles frisch von oben aus.
- **Zustand im Hinterkopf:** Eine Variable aus einer früheren Zelle lebt weiter, auch wenn man
  die Zelle gelöscht hat. „Restart" schafft Klarheit.
- **`!befehl`** führt Shell-Kommandos aus (z. B. `!python3 quantize.py …`), **`%matplotlib
  inline`** bettet Plots ein (in Lab meist Standard).
- **Markdown-Zellen** für Erklärungen nutzen – so wird das Notebook zum lesbaren Protokoll.
- **Am Ende exportieren:** „File → Save and Export → Executable Script" macht aus dem Notebook ein
  `.py`-Skript (genau das Skript aus [T1.17](T1-modell-erstellen.md)).

> 🦣 **Die Lehre dieses Kapitels.** Jupyter Lab ist die Werkbank, auf der ein TensorFlow-Modell
> *entsteht*: Zelle für Zelle, mit sofort sichtbaren Bildern, Kurven und Zahlen. Zehn Zellen
> führen vom Rohdatensatz bis zum quantisierten `npu_model.h` – und weil jeder Schritt sichtbar
> ist, versteht man nicht nur *dass* es funktioniert, sondern *warum*. Von hier übernimmt
> [T6](T6-modell-aufs-board.md) und bringt den Header aufs Board.
