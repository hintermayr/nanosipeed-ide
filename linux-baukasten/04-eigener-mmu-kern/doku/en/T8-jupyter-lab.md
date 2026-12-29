# T8 – Creating the TensorFlow Model in Jupyter Lab

[T1](T1-modell-erstellen.md) shows *what* you do when building a model, [T7](T7-npu-studio-ide.md) the
finished IDE. This chapter shows the **interactive** path in between: developing a TensorFlow model in
**Jupyter Lab** cell by cell – viewing it, training, quantizing – and finally exporting the
C header for the NPU. Jupyter is the tool where ML development really
happens: try things out, see immediately, keep building.

## T8.1 – What Is Jupyter Lab?

Jupyter Lab is a browser-based development environment for **notebooks**: documents made of
**cells** that you run individually. A code cell computes and shows its result right
underneath – numbers, tables, **images**, diagrams. In between are text cells (Markdown) with
explanations. That makes Jupyter ideal for **exploratory** work: you change a cell, run
it, see the result immediately, without restarting the whole program.

```mermaid
flowchart LR
  C1["Zelle 1: Daten laden"] -->|Shift+Enter| O1["Ausgabe: Formen"]
  C2["Zelle 2: Bild zeigen"] -->|Shift+Enter| O2["Ausgabe: das Bild"]
  C3["Zelle 3: trainieren"] -->|Shift+Enter| O3["Ausgabe: Lernkurve"]
  O1 --> C2 --> O2 --> C3 --> O3
```

## T8.2 – Install and Start

```bash
# in einer (am besten frischen) Python-Umgebung:
python3 -m venv tf-env && source tf-env/bin/activate
pip install jupyterlab tensorflow matplotlib numpy

# starten (öffnet den Browser):
jupyter lab
```

Jupyter Lab opens in the browser. On the left the file browser, on the right the workspace. Create
a new notebook with **"Python 3 Notebook"** (`mnist_npu.ipynb`). You run each cell with
**Shift+Enter**.

> 💡 It also works online without a local installation (e.g. Google Colab) – there TensorFlow is already
> installed, often with a free GPU. The code is identical.

## T8.3 – Cell 1: Check the Environment

```python
import tensorflow as tf, numpy as np, matplotlib.pyplot as plt
print("TensorFlow", tf.__version__)
print("GPU:", tf.config.list_physical_devices("GPU"))
```
Output e.g. `TensorFlow 2.15.0` / `GPU: []` (CPU is enough for our mini network). If the cell runs
without errors, the environment is ready.

## T8.4 – Cell 2: Load the Data and LOOK at It

```python
(xtr, ytr), (xte, yte) = tf.keras.datasets.mnist.load_data()
print("Trainingsbilder:", xtr.shape, "Labels:", ytr.shape)

plt.figure(figsize=(8,2))
for i in range(8):
    plt.subplot(1,8,i+1); plt.imshow(xtr[i], cmap="gray"); plt.title(ytr[i]); plt.axis("off")
plt.show()
```
**This is Jupyter's strength:** the images appear *immediately* beneath the cell. You see the
digits before you train anything – rule no. 1 ([T1.3](T1-modell-erstellen.md)), done here in
a single cell.

## T8.5 – Cell 3: Preprocess

```python
xtr = (xtr/255.0).astype("float32")[..., None]   # 0..1, Kanal-Achse
xte = (xte/255.0).astype("float32")[..., None]
print("neue Form:", xtr.shape, "min/max:", xtr.min(), xtr.max())
```
The output `(60000,28,28,1) 0.0 1.0` confirms at a glance: shape and value range are correct.

## T8.6 – Cell 4: Build the Model and Look at It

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
`model.summary()` prints the layer table straight into the notebook (shapes, parameter counts – cf.
[T1.4](T1-modell-erstellen.md)). If something is wrong with the shapes, you see it here immediately.

## T8.7 – Cell 5: Compile and Train (with Live Output)

```python
model.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])
hist = model.fit(xtr, ytr, validation_data=(xte, yte),
                 epochs=5, batch_size=128)
```
In Jupyter the progress bar runs **live** in the cell – you see `loss`/`val_accuracy`
grow epoch by epoch ([T1.6](T1-modell-erstellen.md)). No waiting for a finished log.

## T8.8 – Cell 6: Plot the Learning Curve

```python
plt.plot(hist.history["accuracy"], label="Training")
plt.plot(hist.history["val_accuracy"], label="Validierung")
plt.xlabel("Epoche"); plt.ylabel("Genauigkeit"); plt.legend(); plt.grid(True); plt.show()
```
The curve appears immediately – if both lines rise together, the network is healthy
([T1.8](T1-modell-erstellen.md), [KT32](KT32-trainingslog-gelesen.md)). In Jupyter you change the
epoch count in cell 5, re-run it and compare the curves directly.

## T8.9 – Cell 7: Evaluate and Inspect the Errors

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
The error images appear right away – mostly scrawly digits that are hard for humans too
([KT33](KT33-konfusionsmatrix-analyse.md)). Exactly this "look at where it goes wrong" is what Jupyter makes
effortless.

## T8.10 – Cell 8: INT8 Quantization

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
The output shows the file size – about 4× smaller than float ([T2](T2-tflite-int8-quantisierung.md)).
The `representative_dataset` delivers real images, so that the activation scales are correct.

## T8.11 – Cell 9: Check the INT8 Accuracy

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
You compare directly with the float accuracy from cell 7 – the loss is typically ~0.2 %
([KT18.6](KT18-trainingsexperimente.md)). This is how you *see* in Jupyter that INT8 costs almost nothing.

## T8.12 – Cell 10: Extract the Quant Parameters (for the NPU)

```python
for d in interp.get_tensor_details():
    sc, zp = d["quantization"]
    if sc: print(f'{d["name"][:30]:30s} S={sc:.6g}  Z={zp}')
```
These `S`/`Z` values are the bridge to the NPU register map ([T2.6](T2-tflite-int8-quantisierung.md),
[T6.4](T6-modell-aufs-board.md)). In practice you call `quantize.py` here
([T7](T7-npu-studio-ide.md)), which computes `M0`/`shift`/`bias`/`zp` and the packed weights from them
and writes a C header:

```python
# im Notebook ein Shell-Kommando ausführen (das '!' startet die Shell):
!python3 quantize.py mnist_int8.tflite npu_model.h
print(open("npu_model.h").read()[:400])    # Anfang des Headers zeigen
```
With that `npu_model.h` is ready – ready for the board code from [T6](T6-modell-aufs-board.md).

## T8.13 – The Whole Notebook Flow

```mermaid
flowchart TB
  Z1["Z1 Umgebung"] --> Z2["Z2 Daten + ansehen"] --> Z3["Z3 vorverarbeiten"]
  Z3 --> Z4["Z4 Modell + summary"] --> Z5["Z5 trainieren (live)"] --> Z6["Z6 Lernkurve"]
  Z6 --> Z7["Z7 bewerten + Fehler"] --> Z8["Z8 INT8 quantisieren"]
  Z8 --> Z9["Z9 INT8-Genauigkeit"] --> Z10["Z10 Parameter → npu_model.h"]
  Z10 --> B["→ Board (T6)"]
```

Ten cells from the empty notebook to the NPU header. **The beauty of Jupyter:** every step is
immediately visible and individually repeatable – you try a different architecture in cell 4,
re-run Z4–Z7 and see within seconds whether it gets better.

## T8.14 – Tips for Clean Work in Jupyter

- **Order matters:** cells build on one another. When confused, "Kernel → Restart & Run
  All" – runs everything fresh from the top.
- **Keep state in mind:** a variable from an earlier cell lives on, even if you have deleted
  the cell. "Restart" creates clarity.
- **`!command`** runs shell commands (e.g. `!python3 quantize.py …`), **`%matplotlib
  inline`** embeds plots (usually the default in Lab).
- **Use Markdown cells** for explanations – that way the notebook becomes a readable record.
- **Export at the end:** "File → Save and Export → Executable Script" turns the notebook into a
  `.py` script (exactly the script from [T1.17](T1-modell-erstellen.md)).

> 🦣 **The lesson of this chapter.** Jupyter Lab is the workbench on which a TensorFlow model
> *comes into being*: cell by cell, with immediately visible images, curves and numbers. Ten cells
> lead from the raw dataset to the quantized `npu_model.h` – and because every step is visible,
> you understand not only *that* it works but *why*. From here [T6](T6-modell-aufs-board.md) takes
> over and brings the header onto the board.
