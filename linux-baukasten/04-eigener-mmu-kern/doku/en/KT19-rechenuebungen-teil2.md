# KT19 – Calculation Exercises, Part 2 (Advanced)

More exercises with solutions – this time across the hardware, quant and
architecture topics, somewhat more demanding than [KT8](KT8-rechenuebungen.md). First compute
it yourself.

## KT19.1 – Accumulator Width

**Exercise 1.** A dot product sums 256 products of `127·127` each. Does the sum fit into
INT32? (Do we really need the 32 bits?)

<details><summary>Solution</summary>

```
max |Produkt| = 127·128 = 16256  (INT8·INT8, −128 als Extrem)
256 · 16256 = 4 161 536 ≈ 4,16·10⁶
INT32-Maximum = 2 147 483 647 ≈ 2,1·10⁹   →  passt mit ~500× Reserve ✔
```
Even with LANES vectors up to 256, the INT32 accumulator stays far from overflow.
</details>

## KT19.2 – DSP Budget

**Exercise 2.** How many `MULT9X9` would a MAC with `LANES=16` need? How many does the GW2AR
(~48 DSP) have free for it?

<details><summary>Solution</summary>

```
16 MAC-Spuren → 16 MULT9X9. Plus Requant-Multiplizierer (~2 MULT36X36).
Von ~48 DSP also problemlos machbar – das Budget ist nicht der Engpass (vgl. [KT6](KT6-dsp-bloecke-gw2ar.md)).
```
</details>

## KT19.3 – Requant Clock Cycles

**Exercise 3.** `npu_requant` is purely combinational. How many clock cycles does the
requantization of one cell cost?

<details><summary>Solution</summary>

```
0 zusätzliche Takte im Datenfluss – sie passiert kombinatorisch im S_WAIT-Takt, in dem ohnehin
auf mac_qvld gewartet wird. Der 64-Bit-Multiplizierer kann aber den kritischen Pfad (Fmax)
begrenzen; dort hülfe DSP-Pipelining ([KT6.6](KT6-dsp-bloecke-gw2ar.md)).
```
</details>

## KT19.4 – Conv as FC

**Exercise 4.** Show that a 1×1 convolution with `C_in` input and `C_out`
output channels is the same as a dense layer per pixel.

<details><summary>Solution</summary>

```
Ein 1×1-Filter hat C_in Gewichte und bildet pro Pixel acc = Σ_{k} w[k]·in[k] – genau ein
Dense-Neuron über die C_in Kanäle. C_out Filter = C_out Neuronen. Also: 1×1-Conv = Dense,
unabhängig pro Pixel angewandt. (Darum kann die NPU beide mit demselben npu_cell rechnen.)
```
</details>

## KT19.5 – Memory Requirements

**Exercise 5.** Our MNIST CNN has 4266 INT8 weights. How many scratchpad words does the
largest filter of Conv2 (3×3×4 = 36 weights) occupy? Does one cell fit into `DEPTH=64`?

<details><summary>Solution</summary>

```
36 Gewichte / 4 pro Wort = 9 Wörter → NCHUNK=9. 9 ≤ 64 ✔
Auch die Dense-Schicht (392 Eingänge → 98 Wörter) wäre zu groß für DEPTH=64 in einer Zelle –
sie würde in mehrere NPU-Aufrufe zerlegt oder DEPTH erhöht. Gut zu wissen beim Modell-Entwurf.
```
</details>

## KT19.6 – Zero-Point Arithmetic

**Exercise 6.** Why does the NPU subtract `Z_in` from `q_in`, but **not** `Z_w` from `q_w`?

<details><summary>Solution</summary>

```
Gewichte sind symmetrisch quantisiert → Z_w = 0, also q_w − Z_w = q_w. Nur die Aktivierungen
sind asymmetrisch (Z_in ≠ 0), darum nur dort die Korrektur. Das vereinfacht die Hardware: ein
Abzug statt zwei (vgl. [T2.3](T2-tflite-int8-quantisierung.md)).
```
</details>

## KT19.7 – Fmax and Throughput

**Exercise 7.** The monitor board runs at ~35.7 MHz. One CNN inference needs ~154,560 clock
cycles in the co-sim. How long does one inference take on the board (roughly)?

<details><summary>Solution</summary>

```
154560 Takte / 35,7·10⁶ Hz ≈ 4,3 ms pro Inferenz → ~230 Inferenzen/s.
(Mit dem schnelleren Forwarding-Kern weniger Takte, aber niedrigerer Fmax – netto ähnlich;
siehe Band 3. Für MNIST-Demos völlig ausreichend.)
```
</details>

## KT19.8 – Estimating the Quantization Error

**Exercise 8.** An activation has `S=0.02`. How large is the maximum quantization error
of a single value?

<details><summary>Solution</summary>

```
max Fehler = halbe Stufe = S/2 = 0.01. Über ein Punktprodukt mit N Summanden mitteln sich die
Fehler teilweise weg (√N-Gesetz bei unkorrelierten Fehlern), darum überlebt die Genauigkeit
([T2.2](T2-tflite-int8-quantisierung.md)).
```
</details>

## KT19.9 – The Benefit of Batching

**Exercise 9.** A conv lane has 49 output pixels. How many `start`/poll rounds does the
batch mode (NBATCH=49) save compared to single cells – and why does it, as measured, bring almost nothing?

<details><summary>Solution</summary>

```
49 Einzel-Runden → 1 Batch-Runde: 48 Runden gespart. Aber: Der Flaschenhals ist das
CPU-im2col (~84 %), nicht die MMIO-Runden (~12 %). 48 gesparte Runden wirken nur auf einen
kleinen Teil der 12 % → gemessen ~0 % ([T5.5](T5-npu-treiber-cosim.md)). Lehre: den richtigen
Engpass angreifen.
```
</details>

## KT19.10 – Model Design

**Exercise 10.** You want a keyword-spotting net (microphone → "yes"/"no"/rest). Which three
design rules from [T1.11](T1-modell-erstellen.md) do you observe for the NPU?

<details><summary>Solution</summary>

```
1. Nur Conv2D/Dense (Punktprodukte) – kein LSTM/Attention.
2. Nur ReLU – kein Sigmoid/Tanh (teure Tabellen).
3. Klein halten (Gewichte on-chip), strides statt tiefer Pooling-Ketten.
Ein kleines CNN auf MFCC-Merkmalen (2D-Bild aus dem Audio) passt genau ins NPU-Schema.
```
</details>

> 🦣 **The lesson of this appendix.** The interesting questions are rarely "how does one compute X",
> but "does it fit, is it worth it, where is the bottleneck". Whoever carries accumulator width, DSP budget,
> scratchpad size and the true bottleneck in their head designs hardware *and* model with
> good judgment – exactly the attitude that carries this volume.
