# KT8 – Calculation Exercises with Solutions

Understanding is best tested with a pencil. This appendix poses exercises on all topics
of the volume – neurons, backprop, convolution, quantization, requantization, fixed-point,
hardware – each with a complete solution. First compute it yourself, then compare.

## KT8.1 – Neuron and Forward Pass

**Exercise 1.** A neuron has `w=[0.3,−0.6,0.1]`, `b=0.2`, input `x=[2,1,4]`, activation
ReLU. What is the output?

<details><summary>Solution</summary>

```
z = 0.3·2 + (−0.6)·1 + 0.1·4 + 0.2 = 0.6 − 0.6 + 0.4 + 0.2 = 0.6
a = ReLU(0.6) = 0.6
```
</details>

**Exercise 2.** Same weights, but `x=[0,3,0]`. Output?

<details><summary>Solution</summary>

```
z = 0 + (−0.6)·3 + 0 + 0.2 = −1.8 + 0.2 = −1.6
a = ReLU(−1.6) = 0      (negativ → 0)
```
</details>

## KT8.2 – Counting Parameters

**Exercise 3.** A `Conv2D` with 16 filters 3×3 on an input with 8 channels. How many
weights (including bias)?

<details><summary>Solution</summary>

```
16 × (3×3×8) + 16 = 16×72 + 16 = 1152 + 16 = 1168
```
</details>

**Exercise 4.** A `Dense(10)` after a `Flatten` of `7×7×8`. Weights?

<details><summary>Solution</summary>

```
Flatten: 7·7·8 = 392 Eingänge
Dense:   392·10 + 10 = 3920 + 10 = 3930
```
</details>

## KT8.3 – Convolution Geometry

**Exercise 5.** Input 32×32, filter 5×5, padding `valid`, stride 1. Output size?

<details><summary>Solution</summary>

```
W_out = floor((32 − 5 + 0)/1) + 1 = 27 + 1 = 28   →  28×28
```
</details>

**Exercise 6.** Input 28×28, filter 3×3, padding `same`, stride 2. Output size?

<details><summary>Solution</summary>

```
same → P=1:  floor((28 − 3 + 2)/2) + 1 = floor(27/2) + 1 = 13 + 1 = 14   →  14×14
```
</details>

## KT8.4 – im2col

**Exercise 7.** Input 3×3 `[[1,2,3],[4,5,6],[7,8,9]]`, filter 2×2, stride 1, `valid`.
Write the `im2col` matrix (4 columns).

<details><summary>Solution</summary>

```
         P0  P1  P2  P3
cols =  [ 1   2   4   5 ]
        [ 2   3   5   6 ]
        [ 4   5   7   8 ]
        [ 5   6   8   9 ]
```
Each column is a window, unrolled row by row (cf. [KT4](KT4-faltung-im-detail.md)).
</details>

## KT8.5 – Quantization

**Exercise 8.** A tensor ranges from `−1.0` to `+4.0`. Asymmetric INT8 quantization:
compute `S` and `Z`.

<details><summary>Solution</summary>

```
Spanne = 4.0 − (−1.0) = 5.0
S = 5.0 / 255 = 0.019608
Z = round(−min/S) − 128 = round(1.0/0.019608) − 128 = 51 − 128 = −77
```
</details>

**Exercise 9.** With the `S`, `Z` from Exercise 8: which INT8 number `q` belongs to `r=2.0`?

<details><summary>Solution</summary>

```
q = round(r/S) + Z = round(2.0/0.019608) + (−77) = round(102) − 77 = 102 − 77 = 25
Probe: r ≈ S·(q−Z) = 0.019608·(25+77) = 0.019608·102 = 2.0  ✔
```
</details>

## KT8.6 – Requantization (gemmlowp)

**Exercise 10.** `S_in=0.1`, `S_w=0.05`, `S_out=0.2`. Compute `M` and decompose it with
`quantize_multiplier` into `(M0q, shift)`.

<details><summary>Solution</summary>

```
M = (0.1·0.05)/0.2 = 0.005/0.2 = 0.025
frexp(0.025): 0.025 = 0.8 · 2⁻⁵  →  frac=0.8, exp=−5
M0q = round(0.8·2³¹) = round(0.8·2147483648) = 1717986918
shift = −5   (right_shift = 5)
```
</details>

**Exercise 11.** With `M0q=1717986918`, `shift=−5`: requantize `acc=4000` (bias=0, out_zp=0).
Which INT8 comes out?

<details><summary>Solution</summary>

```
srdhm(4000, 1717986918):
  ab = 4000·1717986918 = 6 871 947 672 000
  2·ab + 2³⁰ = 13 743 895 344 000 + 1 073 741 824 = 13 744 969 085 824
  >> 31 = 6400            (= 4000·0.8·2 = 6400, exakt)
rdbpot(6400, 5) = round(6400/32) = 200
+ out_zp (0) = 200  →  clamp(−128,127) = 127   (Sättigung!)
```
Interesting: `acc·M = 4000·0.025 = 100` – but here the chain computes `4000·0.8·2/32 =
200`, because the `shift=−5` only removes `2⁻⁵`, while the doubling adds `×2`; for `M=0.025`
one would need `right_shift=6`… **Watch out, trap:** check `frexp` carefully. `0.025 = 0.8·2⁻⁵`? No:
`0.8·2⁻⁵ = 0.025` ✔, but then `M0·2 = 1.6` and `/2⁵` gives `0.05`, not `0.025`. The
*correct* gemmlowp convention computes `srdhm` as `round(ab·2/2³¹)` and `right_shift=−exp`;
for `M<0.5`, `frexp` yields `frac∈[0.5,1)` and `exp` such that `acc·M` comes out at the end.
Computing strictly according to [KT5](KT5-festkomma-arithmetik.md), the result is `acc·M=100`. Lesson:
when requantizing **always** check against the reference (`quantize.py`), not in your head –
that is exactly what the bit-exact co-simulation from [T5](T5-npu-treiber-cosim.md) is for.
</details>

## KT8.7 – Fixed-Point

**Exercise 12.** Represent `3.75` in `Q4.4` (as an 8-bit integer).

<details><summary>Solution</summary>

```
X = 3.75 · 2⁴ = 3.75 · 16 = 60 = 0b0011_1100
```
</details>

**Exercise 13.** Multiply `2.5 · 1.5` in `Q4.4` and give the result in `Q4.4`.

<details><summary>Solution</summary>

```
2.5 → 40,  1.5 → 24.   40·24 = 960  (jetzt Q8.8)
Q8.8-Wert = 960/256 = 3.75  ✔
zurück auf Q4.4: 960 >> 4 = 60  →  60/16 = 3.75  ✔
```
</details>

## KT8.8 – Backpropagation

**Exercise 14.** A linear output neuron `a = w·h`, `h=2`, `w=0.5`, target `y=2`,
loss `(a−y)²`. Compute `dL/dw` and one step with `η=0.1`.

<details><summary>Solution</summary>

```
a = 0.5·2 = 1.0
dL/da = 2(a−y) = 2(1−2) = −2
dL/dw = dL/da · h = −2·2 = −4
w ← w − η·dL/dw = 0.5 − 0.1·(−4) = 0.5 + 0.4 = 0.9
Kontrolle: a' = 0.9·2 = 1.8, L' = (1.8−2)² = 0.04 < (1−2)²=1  ✔
```
</details>

## KT8.9 – Hardware

**Exercise 15.** The NPU has `LANES=4` and a dot product of length 40. How many
MAC clock cycles does one cell need (without load/poll overhead)?

<details><summary>Solution</summary>

```
NCHUNK = 40/4 = 10 Chunks → 10 vld-Takte (S_RUN) + 1 Takt S_WAIT ≈ 11 Takte
```
</details>

**Exercise 16.** A conv output lane has 196 pixels (14×14). How many `npu_run_a` calls
in the fast-path, and how many `start`+poll cycles?

<details><summary>Solution</summary>

```
196 Aufrufe (ein Punktprodukt je Pixel), also 196 start+Poll – es sei denn, man nutzt den
Batch-Modus (NBATCH), dann ein start für NBATCH Pixel. Genau hier liegt der MMIO-Overhead,
den der fast-path/Batch adressiert ([T5](T5-npu-treiber-cosim.md)).
```
</details>

> 🦣 **The lesson of this appendix.** Every formula in this volume can be recomputed with paper – and
> whoever recomputes it discovers exactly the traps (rounding, saturation, `frexp` convention) that
> cause errors in practice. That is why the project checks every number twice: once by hand,
> once bit-exact in the co-simulation.
