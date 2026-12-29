# W1 – Workshop: From the Neuron to the NPU (with Exercises and Solutions)

This workshop walks through the **entire** volume in five parts – hands-on, with exercises to do
yourself and collapsible solutions. Unlike the exercise collections
([KT8](KT8-rechenuebungen.md), [KT19](KT19-rechenuebungen-teil2.md)), it is **guided**: each
part builds on the previous one and ends in a small project that brings everything together.
Work it out on paper, type the code into Jupyter ([T8](T8-jupyter-lab.md)), and open the solution
only after your own attempt.

> **What you need:** paper and pencil for parts 1–3; Python with TensorFlow (or NPU Studio,
> [T7](T7-npu-studio-ide.md)) for parts 2 and 5; the NPU co-simulation ([T5](T5-npu-treiber-cosim.md))
> for part 4 (optional).

---

## Part 1 – Fundamentals: the neuron

**Exercise 1.1.** A neuron with `w=[0.4, −0.3, 0.5]`, `b=0.1`, ReLU. Compute the output for
`x=[1, 2, 1]`.

<details><summary>Solution 1.1</summary>

```
z = 0.4·1 + (−0.3)·2 + 0.5·1 + 0.1 = 0.4 − 0.6 + 0.5 + 0.1 = 0.4
a = ReLU(0.4) = 0.4
```
</details>

**Exercise 1.2.** The same neuron, `x=[0, 3, 0]`. What happens?

<details><summary>Solution 1.2</summary>

```
z = 0 + (−0.3)·3 + 0 + 0.1 = −0.9 + 0.1 = −0.8
a = ReLU(−0.8) = 0        (negativ → ReLU klemmt auf 0)
```
This neuron does not "fire" for this input – in practice, about a third of all ReLU neurons are
often inactive (which keeps the computation sparse).
</details>

**Exercise 1.3.** A whole layer: `W=[[0.4,−0.3,0.5],[−1.0,0.2,0.1]]`, `b=[0.1,0.0]`, ReLU,
`x=[1,2,1]`. Compute both outputs.

<details><summary>Solution 1.3</summary>

```
Neuron 0: z0 = 0.4 − 0.6 + 0.5 + 0.1 = 0.4   → ReLU = 0.4
Neuron 1: z1 = −1.0 + 0.4 + 0.1 + 0.0 = −0.5 → ReLU = 0.0
Ausgabe = [0.4, 0.0]
```
One layer = one matrix×vector + bias + ReLU ([KT3.3](KT3-lineare-algebra-tensoren.md)).
</details>

**Exercise 1.4 (backprop by hand).** A linear output neuron `a=w·h`, `h=3`, `w=0.2`, target
`y=1`, loss `(a−y)²`, `η=0.1`. One learning step – what is `w` afterwards, and did the loss drop?

<details><summary>Solution 1.4</summary>

```
a = 0.2·3 = 0.6 ;  L = (0.6−1)² = 0.16
dL/da = 2(a−y) = 2(−0.4) = −0.8
dL/dw = dL/da·h = −0.8·3 = −2.4
w ← 0.2 − 0.1·(−2.4) = 0.2 + 0.24 = 0.44
Kontrolle: a' = 0.44·3 = 1.32, L' = (1.32−1)² = 0.1024 < 0.16  ✔ gesunken
```
This is exactly what `fit` does millions of times ([T0.4](T0-einfuehrung-tensorflow.md),
[KT2](KT2-backpropagation-herleitung.md)).
</details>

---

## Part 2 – A model in Keras (Jupyter)

**Exercise 2.1.** Build an MLP (not a CNN) for MNIST in Jupyter ([T8](T8-jupyter-lab.md)):
`Flatten → Dense(64, relu) → Dense(10)`. How many parameters does it have?

<details><summary>Solution 2.1</summary>

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input((28,28,1)),
    tf.keras.layers.Flatten(),                       # 784
    tf.keras.layers.Dense(64, activation="relu"),    # 784·64+64 = 50240
    tf.keras.layers.Dense(10),                       # 64·10+10 = 650
])
model.summary()     # Total: 50.890 Parameter
```
Calculation: `784·64+64 + 64·10+10 = 50240 + 650 = 50.890`.
</details>

**Exercise 2.2.** Train it for 3 epochs. What test accuracy do you roughly expect, and is this
network NPU-suitable?

<details><summary>Solution 2.2</summary>

```python
model.compile(optimizer="adam",
    loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
    metrics=["accuracy"])
model.fit(xtr, ytr, validation_data=(xte,yte), epochs=3, batch_size=128)
# ~97–98 % Test-Genauigkeit
```
NPU-suitable? **Yes** – only `Dense`+ReLU (dot products). But with 50,890 weights it is already
12× larger than our CNN (4,266). Needlessly large for MNIST ([KT41](KT41-schwerere-aufgaben.md)).
</details>

**Exercise 2.3.** Change the hidden layer from `Dense(64)` to `Dense(16)`. What happens to the
parameter count and (presumably) the accuracy?

<details><summary>Solution 2.3</summary>

```
Parameter: 784·16+16 + 16·10+10 = 12554 + 170 = 12.724  (viel kleiner)
Genauigkeit: ~95–96 % (etwas niedriger – weniger Kapazität)
```
The "small vs. accurate" trade-off in action ([T1.16](T1-modell-erstellen.md)). Smaller is often
better for the NPU, as long as the accuracy is good enough.
</details>

**Exercise 2.4.** Why is the `from_logits=True` option set on `loss`, even though the last layer
has no softmax?

<details><summary>Solution 2.4</summary>

Precisely *because* there is no softmax: the last layer delivers raw logits. `from_logits=True`
tells the loss function to apply the softmax **internally** (in a numerically stable way)
([T1.5](T1-modell-erstellen.md), [KT21.3](KT21-softmax-wahrscheinlichkeiten.md)). For the
decision you then do not need the softmax at all – an `argmax` over the logits is enough.
</details>

---

## Part 3 – Quantization

**Exercise 3.1.** An activation tensor ranges from `−0.5` to `+2.0`. Compute `S` and `Z` for
asymmetric INT8 quantization.

<details><summary>Solution 3.1</summary>

```
Spanne = 2.0 − (−0.5) = 2.5
S = 2.5/255 = 0.009804
Z = round(−min/S) − 128 = round(0.5/0.009804) − 128 = 51 − 128 = −77
```
</details>

**Exercise 3.2.** Using this `S`, `Z`, quantize the value `r=1.0` to INT8 and back. How large is
the error?

<details><summary>Solution 3.2</summary>

```
q = round(1.0/0.009804) + (−77) = round(102) − 77 = 25
zurück: r' = S·(q−Z) = 0.009804·(25+77) = 0.009804·102 = 1.000  ✔ (hier fast exakt)
```
The error is at most half a step (`S/2 ≈ 0.005`) – negligible
([T2.2](T2-tflite-int8-quantisierung.md)).
</details>

**Exercise 3.3.** For a layer, `S_in=0.02`, `S_w=0.01`, `S_out=0.04`. Compute the real multiplier
`M` and decompose it with `quantize_multiplier`.

<details><summary>Solution 3.3</summary>

```
M = (0.02·0.01)/0.04 = 0.0002/0.04 = 0.005
frexp(0.005): 0.005 = 0.64·2⁻⁷  →  frac=0.64, exp=−7
M0q = round(0.64·2³¹) = 1374389535 ,  shift = −7
```
Exactly as in [T2.6](T2-tflite-int8-quantisierung.md). Always cross-check against `quantize.py`.
</details>

**Exercise 3.4.** A bias is `bias_float = 0.5`. In which scale is it stored as INT32, and how
large is the value? (Use `S_in`, `S_w` from 3.3.)

<details><summary>Solution 3.4</summary>

```
Der Bias lebt in der Akkumulator-Skala S_in·S_w = 0.0002.
BIAS = round(0.5/0.0002) = 2500
```
**Not** in `S_out`! The bias is added to the accumulator before requantization
([T2.11](T2-tflite-int8-quantisierung.md)) – the most common quantization mistake.
</details>

---

## Part 4 – Hardware and the NPU

**Exercise 4.1.** Pack the INT8 values `[3, −2, 5, −1]` with `npu_pack4` into a 32-bit word (hex).

<details><summary>Solution 4.1</summary>

```
Lane 0 = 3  = 0x03  → Bits [7:0]
Lane 1 = −2 = 0xFE  → Bits [15:8]
Lane 2 = 5  = 0x05  → Bits [23:16]
Lane 3 = −1 = 0xFF  → Bits [31:24]
Wort = 0xFF05FE03
```
Mind the sign: `−2` is `0xFE`, `−1` is `0xFF` (two's complement,
[KT27.4](KT27-zahlensysteme-bits.md)).
</details>

**Exercise 4.2.** The NPU computes a dot product `A·W` with `A=[1,2,3,4]`, `W=[1,1,1,1]`, shift 0,
no ReLU, no bias. What do `ACC` and `RESULT` deliver? (This is the `npu!` self-test.)

<details><summary>Solution 4.2</summary>

```
ACC = 1·1 + 2·1 + 3·1 + 4·1 = 10
RESULT = sat8(10 >> 0) = 10
```
Exactly the self-test from [T6.8](T6-modell-aufs-board.md)/[KT7.3](KT7-vollstaendige-listings.md).
If `acc=10, RESULT=10` come back over the console, the MMIO path to the DSP is alive.
</details>

**Exercise 4.3.** A dot product of length 24 is to be computed. How many 4-element chunks
(`NCHUNK`), and how many MAC clock cycles (without load/poll overhead)?

<details><summary>Solution 4.3</summary>

```
NCHUNK = 24/4 = 6 Chunks → 6 vld-Takte (S_RUN) + 1 Takt S_WAIT ≈ 7 Takte
```
([T4.7](T4-npu-hardware.md), [KT19.3](KT19-rechenuebungen-teil2.md))
</details>

**Exercise 4.4.** A 3×3 convolution (1 channel) is to run over a 5×5 image (valid, stride 1). How
many output pixels, i.e. how many `npu_cell` calls, and what length does each dot product have?

<details><summary>Solution 4.4</summary>

```
Ausgabegröße: (5−3)+1 = 3 → 3×3 = 9 Pixel → 9 npu_cell-Aufrufe
Länge je Punktprodukt: 3·3·1 = 9 (NCHUNK = 9/4 → aufgerundet, mit Nullauffüllung, oder len Vielfaches von 4)
```
([KT4.3](KT4-faltung-im-detail.md)/[KT4.5](KT4-faltung-im-detail.md)). The 9 calls are the CPU
orchestration; the dot product is computed by the NPU.
</details>

---

## Part 5 – Mini project: a two-class recognizer

Now everything together. Goal: a network that distinguishes "even" from "odd" digits (2
classes) – small enough to play through end-to-end.

**Exercise 5.1 – relabel the data.** Turn the MNIST labels 0–9 into two classes (even=0,
odd=1).

<details><summary>Solution 5.1</summary>

```python
ytr2 = (ytr % 2).astype("int32")      # 0 gerade, 1 ungerade
yte2 = (yte % 2).astype("int32")
```
</details>

**Exercise 5.2 – model.** Build a tiny CNN with **2** outputs and train for 3 epochs.

<details><summary>Solution 5.2</summary>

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

**Exercise 5.3 – quantize.** Quantize it to INT8 and check whether the accuracy holds.

<details><summary>Solution 5.3</summary>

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

**Exercise 5.4 – sketch the hardware path.** Describe in words how this model runs on the NPU –
which layer does the NPU do, which the CPU?

<details><summary>Solution 5.4</summary>

```
Conv (4 Filter): je Ausgabepixel+Kanal ein Punktprodukt  → NPU (npu_cell/npu_run_a)
  - im2col (Fenster schneiden)                            → CPU
  - ReLU                                                  → CPU (oder CFG-Bit)
Flatten                                                   → CPU (nur Umordnen)
Dense (2 Logits): 2 Punktprodukte                         → NPU
Argmax (gerade/ungerade)                                  → CPU
```
The same division of labor as in the large CNN ([KT11](KT11-mnist-bild-end-to-end.md),
[T5.2](T5-npu-treiber-cosim.md)) – just smaller. This shows: the path is general.
</details>

**Exercise 5.5 – transfer.** Which three design rules from [T1.11](T1-modell-erstellen.md) did you
follow in 5.2 to make the model NPU-suitable?

<details><summary>Solution 5.5</summary>

```
1. Nur Conv2D/Dense (Punktprodukte).
2. Nur ReLU (ein Vergleich, INT8-freundlich).
3. Klein gehalten (wenige Filter, kleine Dense → passt on-chip).
```
With these rules, almost every small classification network is NPU-suitable – from a digit
recognizer, through even/odd, to keyword spotting ([KT25](KT25-zweites-modell-keyword.md)).
</details>

---

## Conclusion: the learning path of the workshop

```mermaid
flowchart LR
  T1["Part 1<br/>Neuron, layer, backprop"] --> T2["Part 2<br/>Keras model"]
  T2 --> T3["Part 3<br/>Quantization"] --> T4["Part 4<br/>NPU hardware"]
  T4 --> T5["Part 5<br/>Mini project end-to-end"]
```

Anyone who has completed all five parts has worked through the entire volume hands-on: a neuron
by hand, a model in Keras, the INT8 mathematics, the hardware path, and their own small project.
For more practice: [KT8](KT8-rechenuebungen.md) and [KT19](KT19-rechenuebungen-teil2.md)
(pure exercise collections) as well as the project recipe [KT42](KT42-eigenes-projekt-rezept.md).

> 🦣 **The lesson of this workshop.** Understanding comes from doing: computing a neuron, building
> a network, quantizing, feeding the hardware, carrying your own project through. Each exercise is
> small, each solution can be checked by hand – and in the end you have not only read the path
> from the neuron to the NPU, but walked it yourself. 🦣
