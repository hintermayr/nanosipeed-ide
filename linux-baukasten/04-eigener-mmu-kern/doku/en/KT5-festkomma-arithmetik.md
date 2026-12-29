# KT5 – Fixed-Point Arithmetic from the Ground Up

The requantization from [T2](T2-tflite-int8-quantisierung.md) replaces a
floating-point multiplication with "integer times fixed-point constant, then shift". This appendix
builds the understanding of it from the bottom up: binary fractions, the Q format, multiplication,
rounding, overflow – and derives the gemmlowp trick from first principles.

## KT5.1 – Binary fractions

Fractional digits in the binary system are negative powers of two:
```
0.101₂ = 1·2⁻¹ + 0·2⁻² + 1·2⁻³ = 0.5 + 0 + 0.125 = 0.625
```
With `n` fractional bits one can represent multiples of `2⁻ⁿ` exactly – but only those. `0.1`
(decimal) is periodic in binary and therefore **never** exact (the same reason why `0.1+0.2≠0.3`
in float). Fixed-point gets around this by choosing a **fixed** number of fractional bits and treating everything
as an integer.

## KT5.2 – The Q format

A fixed-point value `Qm.n` has `m` integer and `n` fractional bits. One **stores an
integer** `X` and **means** the value `X·2⁻ⁿ`:
```
Q4.4 (8 Bit):  X = 0b0011_0100 = 52  →  Wert = 52 / 2⁴ = 52/16 = 3.25
```
The **scale** `2⁻ⁿ` is exactly what in [T2](T2-tflite-int8-quantisierung.md) was the `Scale S`
– only there arbitrary (a float), here a power of two. Gemmlowp's multiplier `M0q`
is nothing other than a `Q0.31` number: 31 fractional bits, value range `[0.5, 1)`.

## KT5.3 – Computing in the Q format

**Addition** of two `Qm.n` is simply integer addition (same scale):
```
3.25 + 1.5 in Q4.4:  52 + 24 = 76  →  76/16 = 4.75  ✔
```

**Multiplication** doubles the fractional bits – one must **rescale back**:
```
(X·2⁻ⁿ)·(Y·2⁻ⁿ) = (X·Y)·2⁻²ⁿ
3.25 · 1.5 in Q4.4:  52 · 24 = 1248  = Q8.8-Wert 1248/256 = 4.875  ✔
zurück auf Q4.4:  1248 >> 4 = 78  →  78/16 = 4.875  ✔
```
**Exactly this is the core of the requantization:** The INT32 accumulator (an integer in the
scale `S_in·S_w`) is multiplied by `M0q` (a `Q0.31` number) and then shifted back by the fitting
number of bits until it lies in the output scale `S_out`.

## KT5.4 – Two's complement and arithmetic shift

Negative numbers are in **two's complement**: the topmost bit is the sign, `−x`
results from "flip all bits, +1".
```
8-Bit:  −5 = ~00000101 + 1 = 11111010 + 1 = 11111011 = 0xFB
```
An **arithmetic** right shift (`>>>` in Verilog, `>>` with signed C) fills with the
sign bit – it divides by `2ᵏ` rounded **towards minus infinity**:
```
−8 >>> 1 = 11111000 >>> 1 = 11111100 = −4   ✔
−7 >>> 1 = 11111001 >>> 1 = 11111100 = −4   (nicht −3! rundet abwärts)
```
This "rounding down" is the reason why gemmlowp does **not** simply shift, but uses
`RoundingDivideByPOT` with a threshold (KT5.6) – otherwise a systematic
bias would arise.

## KT5.5 – Rounding and overflow

**Rounding modes:**
- *Truncation* (cutting off): fast, but biased (always towards 0 or −∞).
- *Round half up*: `+0.5` then truncate – at `.5` always tips upward.
- *Round half to even* ("banker's"): `.5` to the even number – no bias over many values.
- gemmlowp uses **round half away from zero** with sign correction (symmetric).

**Overflow:** results that do not fit into the target width. Two answers:
- *Wrap* (modulo): `127 + 1 = −128` in INT8 – catastrophic for a network.
- *Saturation* (clamping): `127 + 1 = 127` – the right thing. That is why every NPU cell ends with
  `clamp(−128, 127)` ([T4](T4-npu-hardware.md)).

## KT5.6 – The gemmlowp trick, from first principles

Goal: compute `acc · M`, where `M∈(0,1)` is an arbitrary float, **without** floating point.

**Step 1 – decompose `M` into fixed-point.** Every `M∈(0,1)` is `M = M0 · 2⁻ⁿ` with
`M0∈[0.5,1)`. Store `M0` as a `Q0.31` integer `M0q = round(M0·2³¹) ∈ [2³⁰, 2³¹)`. That is
`quantize_multiplier` (KT5.2, [T2](T2-tflite-int8-quantisierung.md)).

**Step 2 – multiply and take the upper bits.** `acc · M0q` is a 63-bit product
in the scale `2⁻³¹`. The **upper 32 bits** are `acc·M0` – but with rounding and doubling
(because `M0∈[0.5,1)`, the doubling uses the sign bit fully). That is
`SaturatingRoundingDoublingHighMul`:
```
srdhm(acc, M0q) ≈ round( 2·acc·M0q / 2³¹ )  =  round( acc · M0 · 2 )
```

**Step 3 – shift away the rest.** Still missing is `2⁻ⁿ` (the exponent) and the
doubling from step 2. Both are handled by `RoundingDivideByPOT(x, n)` – a division by
`2ⁿ` **with correct rounding** (threshold `thr`, sign correction), not the biasing
bare shift from KT5.4.

**Together** this is exactly `mbqm` from [T2](T2-tflite-int8-quantisierung.md) and
`npu_requant.v` from [T4](T4-npu-hardware.md). Each step is now only
integer multiplication, addition and shift – exactly what a DSP block can do.

## KT5.7 – End-to-end numerical example

```
M = 0.015625 = 2⁻⁶ exakt  →  frexp: frac=0.5, exp=−5
M0q = round(0.5·2³¹) = 2³⁰ = 1073741824 ,  shift = −5   (right_shift=5)
acc = 1000
srdhm(1000, 1073741824) = round(2·1000·2³⁰ / 2³¹) = round(1000·1) = 1000
rdbpot(1000, 5) = round(1000/32) = round(31.25) = 31
Kontrolle: 1000 · 0.015625 = 15.625 … und 1000·M0·2 / 2^(right_shift) = 1000/32 ✔
```
(The factor 2 from the doubling and the `2⁻⁵` instead of `2⁻⁶` cancel out – `0.5·2·2⁻⁵ =
2⁻⁵·… = 0.015625`.) The result `31` is `acc·M` rounded, bit-exact without float.

> 🦣 **The lesson of this appendix.** Fixed-point is "integer with a remembered scale". Multiplying
> doubles the fractional bits, so you shift back – with *correct* rounding, otherwise a bias
> creeps in. The gemmlowp trick is only this idea, cleanly carried out for
> an arbitrary float factor `M`. Whoever has understood KT5 no longer sees `npu_requant.v`
> as magic, but as schoolbook arithmetic in hardware.
