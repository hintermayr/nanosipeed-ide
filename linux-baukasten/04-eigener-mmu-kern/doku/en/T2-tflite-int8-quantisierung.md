# T2 – INT8 Quantization with TensorFlow Lite

Our model from [T1](T1-modell-erstellen.md) computes in `float32` – nice for the PC,
unaffordable for a small FPGA NPU. This chapter turns the floating-point world into 8-bit
integers, **without losing any appreciable accuracy** – and does so with such precision that the
hardware in [T4](T4-npu-hardware.md) computes *bit-for-bit* the same thing as TensorFlow Lite. That
is the mathematical heart of the whole volume. We walk through it with numbers you can
recompute yourself.

## T2.1 – The basic idea: forcing floating point onto a grid

A `float32` number can represent billions of values in fine steps. INT8 knows only **256**
steps (−128…127). Quantization means: you lay a **uniform grid** of 256 steps over the range of
values that actually occur, and remember how wide one step is.

```
float-Bereich:   -2.5  ........  0  ........  +3.0
                  |----|----|----|----|----|----|
INT8-Raster:    -128  ...  Z=  -11  ...        127
                  \__ eine Stufe = "Scale" S ≈ 0.0216 breit __/
```

Two numbers describe the grid completely:

- **Scale `S`** (a `float`): how much "real value" one INT8 step is worth.
- **Zero-Point `Z`** (an `int`): which INT8 number corresponds to the real `0.0`.

## T2.2 – The affine mapping (with an example)

The round trip is computed like this:

```
echter Wert  r = S · (q − Z)          (Dequantisierung: int → float)
int-Wert     q = round(r / S) + Z     (Quantisierung:   float → int, dann clampen)
```

**Example.** An activation tensor ranges from `−2.5` to `+3.0`. We want to map it to INT8
asymmetrically:

```
Spanne = 3.0 − (−2.5) = 5.5
S = Spanne / 255 = 5.5 / 255 = 0.021569
Z = round(−min / S) − 128 = round(2.5 / 0.021569) − 128 = 116 − 128 = −12
```

Check – what does `r = 1.0` become?
```
q = round(1.0 / 0.021569) + (−12) = round(46.37) − 12 = 46 − 12 = 34
```
And back: `r ≈ 0.021569 · (34 − (−12)) = 0.021569 · 46 = 0.9922`. The small error
(`1.0 → 0.9922`) is the **quantization error** – exactly half a step, no more. Over
many values it averages out; that is why the hit rate survives.

## T2.3 – Weights symmetric, activations asymmetric

TensorFlow Lite quantizes two kinds of numbers differently:

| | Zero-Point | Range | Why |
|---|---|---|---|
| **Weights** | `Z = 0` (symmetric) | `−127…127` | 0 stays exactly 0 → the dot product becomes simpler and the hardware cheaper |
| **Activations** | `Z ≠ 0` (asymmetric) | `−128…127` | ReLU outputs are ≥ 0; a shifted Z uses all 256 steps fully |

Often also **per-axis**: each convolution filter gets its *own* scale (one
`S_w[k]` per output channel), because some filters have strong weights and others fine ones. That
squeezes out accuracy, but costs one scale per channel in hardware – a trade-off that
[T4](T4-npu-hardware.md) makes explicitly.

## T2.4 – TFLite: full integer quantization in code

TFLite needs real example data in order to *measure* the value ranges (`min/max`) of each layer.
That is provided by a **representative dataset**:

```python
import tensorflow as tf
model = tf.keras.models.load_model("mnist_cnn.keras")   # aus T1

def representative_data():
    for i in range(200):                 # ein paar hundert echte Bilder reichen
        img = x_train[i:i+1]             # Form (1,28,28,1), float 0..1
        yield [img.astype("float32")]

conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = representative_data
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8     # auch Ein-/Ausgang als INT8
conv.inference_output_type = tf.int8
tflite_model = conv.convert()
open("mnist_cnn_int8.tflite", "wb").write(tflite_model)
```

**What happens here:** `Optimize.DEFAULT` + `representative_dataset` switches on the *full*
integer quantization. The converter sends the example images through the network, observes
the min/max ranges at each layer and computes `S` and `Z` from them for each activation
and each weight. `TFLITE_BUILTINS_INT8` forces pure INT8 kernels. The result is a
`.tflite` file in which **every** weight is one byte – roughly **4× smaller** than before.

The learned quantization parameters are read back out again:

```python
interp = tf.lite.Interpreter(model_content=tflite_model)
interp.allocate_tensors()
for d in interp.get_tensor_details():
    s, z = d["quantization"]
    if s: print(f'{d["name"]:30s} S={s:.6g}  Z={z}')
```

It is exactly these `S`/`Z` values that our `quantize.py` from [T7](T7-npu-studio-ide.md) pulls out
and pours into C headers for the board.

## T2.5 – The dot product in integers – and the requant problem

Now the crux. A layer computes `output = weights · input + bias`. In INT8 the input
`q_in` and weight `q_w` are available as small integers. The dot product is
accumulated in **INT32** (plenty of room, no overflow):

```
acc = Σ ( q_w[i] · q_in[i] )          // INT8·INT8 → INT32-Summe
```

But: `acc` lives in the scale product `S_w · S_in`, whereas the **output** is supposed to live in
`S_out`. So a conversion is missing:

```
echte Ausgabe ≈ (S_w · S_in) · acc            // worin acc gerade steckt
q_out = round( echte Ausgabe / S_out ) + Z_out
      = round( (S_w·S_in / S_out) · acc ) + Z_out
             \________ M ________/
```

The factor **`M = (S_w · S_in) / S_out`** is a small `float` number (typically between
0.0001 and 0.1). We are **not** allowed to compute it as floating point on the NPU. The solution is
a trick from gemmlowp (the math library behind TFLite): `M` as a
**fixed-point multiplier plus bit shift**.

## T2.6 – Decomposing `M`: QuantizeMultiplier

Every number `M ∈ (0,1)` can be written as

```
M = M0 · 2^(−n)      mit M0 ∈ [0.5, 1)  und  n ≥ 0 (ganzzahlig)
```

That is nothing other than the decomposition that `frexp()` delivers. `M0` is then scaled to
a 32-bit fixed-point value `M0q = round(M0 · 2^31) ∈ [2^30, 2^31)`. As code (pure NumPy,
bit-for-bit identical to TFLite):

```python
import math
def quantize_multiplier(M):            # M in (0,1)
    if M == 0: return 0, 0
    frac, exp = math.frexp(M)          # M = frac · 2^exp, frac ∈ [0.5,1)
    q = round(frac * (1 << 31))        # auf 32-Bit-Festkomma
    if q == (1 << 31):                 # Rundung kann überlaufen
        q //= 2; exp += 1
    return q, exp                      # (M0q, exp)  -> right_shift = -exp
```

**Example.** `S_in = 0.05`, `S_w = 0.02`, `S_out = 0.1`:

```
M = (0.05 · 0.02) / 0.1 = 0.001 / 0.1 = 0.01
frexp(0.01)  →  frac = 0.64 , exp = −6     (denn 0.64 · 2^-6 = 0.01)
M0q = round(0.64 · 2^31) = round(0.64 · 2147483648) = 1374389535
exp = −6   →   right_shift = 6
```

We have now expressed `M = 0.01` as **(M0q = 1374389535, shift = 6)** – two
integers that every CPU and every FPGA can process exactly.

## T2.7 – The two gemmlowp building blocks (bit-for-bit)

The actual "times M" is a sequence of two operations. We rebuild both in
[T4](T4-npu-hardware.md) in Verilog – so here they are precisely:

**① SaturatingRoundingDoublingHighMul (SRDHM)** – "doubled, rounded high product":

```python
def srdhm(a, b):                       # a,b : int32
    if a == -2**31 and b == -2**31:    # der einzige Überlauf-Sonderfall
        return 2**31 - 1               # saturieren
    ab = a * b                         # exaktes 64-Bit-Produkt
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    return (2 * ab + nudge) >> 31      # verdoppeln, runden, obere 32 Bit
```

**② RoundingDivideByPOT (RDBPOT)** – "rounded division by 2^exp":

```python
def rdbpot(x, exp):                    # x : int32, exp ≥ 0
    if exp == 0: return x
    mask = (1 << exp) - 1
    rem  = x & mask
    thr  = mask >> 1
    if x < 0: thr += 1                 # Ties-Runden symmetrisch
    return (x >> exp) + (1 if rem > thr else 0)
```

Together these give **MultiplyByQuantizedMultiplier**:

```python
def mbqm(acc, M0q, shift):             # shift = exp aus quantize_multiplier
    if shift > 0:                      # M ≥ 1 (bei uns selten): erst links schieben
        acc = acc << shift
        return srdhm(acc, M0q)
    return rdbpot(srdhm(acc, M0q), -shift)   # Normalfall: rechts schieben
```

**Example carried to the end.** Accumulator `acc = 12345`, `M0q = 1374389535`, `shift = −6`:

```
srdhm(12345, 1374389535):
   ab      = 12345 · 1374389535 = 16 966 838 809 575
   2·ab    = 33 933 677 619 150
   +nudge  = + 2^30
   >> 31   = 15802            (≈ 12345 · 0.64, die obere Hälfte)
rdbpot(15802, 6):
   15802 / 64 = 246.90…  →  gerundet 247
Ergebnis: 12345 · 0.01 = 123.45  →  die Kette liefert 247 · (Rest im Scale)…
```

…more precisely: `mbqm` maps `acc·M`. Here `acc·M = 12345·0.01 = 123.45`; the
fixed-point chain delivers the same value rounded, **without ever a single `float` operation** –
only integer multiplication, addition and shift. That is exactly what a DSP block can do.

## T2.8 – The complete INT8 layer in one picture

This is what the path of a value through a quantized layer looks like – and it is at the same time the
blueprint of the NPU data path from [T4](T4-npu-hardware.md):

```mermaid
flowchart LR
  QIN["q_in (INT8)<br/>Z_in subtracted"] --> MAC
  QW["q_w (INT8)<br/>Z_w = 0"] --> MAC
  MAC["Σ q_w·q_in<br/>INT32 accumulator"] --> ADDB["+ bias (INT32)"]
  ADDB --> RQ["Requantize<br/>mbqm(acc, M0q, shift)"]
  RQ --> ADDZ["+ Z_out"]
  ADDZ --> CL["clamp(−128, 127)"]
  CL --> QOUT["q_out (INT8)"]
```

In pseudocode that corresponds exactly to the hardware behavior:

```python
acc = sum(qw[i] * (qin[i] - Z_in) for i in range(N))   # INT32
acc += bias_q                                          # INT32-Bias
y  = mbqm(acc, M0q, shift)                              # Festkomma-mal-M
y += Z_out                                              # Nullpunkt der Ausgabe
q_out = max(-128, min(127, y))                          # sättigen auf INT8
```

Every line has its counterpart in `npu_mac.v` (the sum), `npu_requant.v` (`mbqm`) and the
clamp at the output.

## T2.9 – Checking bit-for-bit (the decisive test)

The entire volume stands or falls on *one* promise: **The hardware computes bit for bit
the same thing as TFLite.** That is why we check three levels against each other:

```mermaid
flowchart LR
  A["TFLite interpreter<br/>(reference)"] --- B["quantize.py<br/>(NumPy reimplementation)"]
  B --- C["npu_requant.v<br/>(hardware in simulation)"]
  A -.must be byte-identical.- C
```

- `quantize.py` (pure NumPy) implements `srdhm`/`rdbpot`/`mbqm` as above – and is
  checked against the real TFLite interpreter (rounding back-check with relative error
  ~1e-10).
- `npu_requant.v` (Verilog) computes the same chain in logic; the co-simulation in
  [T5](T5-npu-treiber-cosim.md) fires the same numbers through both and demands
  **exact** equality.

Only when all three agree is the quantization "correct". This discipline –
fixed point instead of floating point, and bit-for-bit recomputation – is the reason why a
home-built INT8 network on home-built hardware ends up recognizing the same digit as
TensorFlow on the PC.

## T2.10 – A whole neuron end-to-end in INT8 (recompute it)

So that nothing stays abstract, a complete Dense neuron from float to INT8 output.
Given (learned or quantized):

```
float-Gewichte w = [0.5, −0.25, 1.0]     float-Eingabe x = [1.0, 2.0, −1.0]
S_in = 0.03  Z_in = −20      (Aktivierungen)
S_w  = 0.01  Z_w  = 0        (Gewichte symmetrisch)
S_out= 0.05  Z_out= 10       (Ausgabe)
bias_float = 0.1
```

**Step 1 – quantize.**
```
q_in = round(x/S_in)+Z_in = round([33.3, 66.7, −33.3]) + (−20) = [13, 47, −53]
q_w  = round(w/S_w)+0      = round([50, −25, 100])              = [50, −25, 100]
```

**Step 2 – INT32 accumulation** (with `Z_in` subtracted, since `Z_w=0`):
```
acc = Σ q_w·(q_in − Z_in)
    = 50·(13+20) + (−25)·(47+20) + 100·(−53+20)
    = 50·33 + (−25)·67 + 100·(−33)
    = 1650 − 1675 − 3300 = −3325
```

**Step 3 – quantize and add the bias.** The bias lives in the accumulator scale
`S_in·S_w`:
```
BIAS = round(bias_float/(S_in·S_w)) = round(0.1/(0.03·0.01)) = round(0.1/0.0003) = 333
acc + BIAS = −3325 + 333 = −2992
```

**Step 4 – requantize.** `M = (S_in·S_w)/S_out = 0.0003/0.05 = 0.006`.
```
quantize_multiplier(0.006): frexp(0.006) → frac=0.768, exp=−7
  M0q = round(0.768·2³¹) = 1649267442 ,  shift = −7
mbqm(−2992, 1649267442, −7) ≈ round(−2992·0.006) = round(−17.95) = −18
```

**Step 5 – +Z_out, clamp.**
```
q_out = −18 + 10 = −8   →  clamp(−128,127) = −8
Zurück zu float: r ≈ S_out·(q_out − Z_out) = 0.05·(−8−10) = 0.05·(−18) = −0.9
Kontrolle float: w·x + b = 0.5 − 0.5 − 1.0 + 0.1 = −0.9  ✔ bit-nah!
```

The INT8 chain delivers exactly what the float computation would have produced – that is the whole
art of quantization in one example.

## T2.11 – Why the bias lives in the accumulator scale

A common beginner's mistake: quantizing the bias in `S_out`. Wrong. The bias is added **before**
the requantization to the accumulator (step 3 above), so it must live in the same scale
as the accumulator – and that is `S_in·S_w`, not `S_out`:

```
BIAS_int32 = round(bias_float / (S_in · S_w))
```

TFLite does it exactly this way; `npu_requant.v` ([T4](T4-npu-hardware.md)) adds the bias
accordingly directly onto `acc`. Get this wrong and the result is off by orders of
magnitude – and the co-simulation ([T5](T5-npu-treiber-cosim.md)) sounds the alarm at once.

## T2.12 – Per-axis quantization with an example

With `per-tensor`, the whole weight matrix has *one* scale `S_w`. With `per-axis`, each
output channel (each row/each filter) gets its own `S_w[k]` – and thus its own
`M[k] = (S_in·S_w[k])/S_out`:

```
Filter 0: kräftige Gewichte, max |w|=2.0   → S_w[0] = 2.0/127 = 0.01575
Filter 1: feine Gewichte,    max |w|=0.3   → S_w[1] = 0.3/127 = 0.00236
→ M[0] und M[1] unterscheiden sich 7×; jeder Kanal hat eigenes (M0q, shift).
```

**Benefit:** The fine filter 1 does not have to align itself with the coarse filter 0 – it uses its
127 steps fully, and accuracy rises. **Price:** one `(M0q, shift)` pair per channel
instead of one. In our hardware that means: the driver reloads `npu_set_quant` per channel
(exactly the `fast path` from [T5](T5-npu-treiber-cosim.md)). That is why per-axis is standard for weights,
but too expensive for activations (there it stays per-tensor).

## T2.13 – Two kinds of quantization

| | Dynamic-Range | Full-Integer (our way) |
|---|---|---|
| Weights | INT8 | INT8 |
| Activations | float→int at runtime | **in advance** INT8 (from `representative_dataset`) |
| needs example data | no | **yes** |
| Hardware | still needs a float unit | **pure integer** → FPGA-capable |

Only **full-integer** fits our NPU: there is no floating-point unit in the data path.
That is why the `representative_dataset` (T2.4) is not optional but mandatory – it fixes the
activation scales, without which the integer path would not close.

## T2.14 – Pitfalls of quantization

1. **Bad `representative_dataset`** → wrong activation scales → saturation. Use real,
   diverse inputs.
2. **Bias in the wrong scale** (T2.11) → result completely off.
3. **`frexp` convention confused** → `M0q`/`shift` wrong (cf. [KT8](KT8-rechenuebungen.md),
   exercise 11). Always check against `quantize.py`.
4. **Rounding not gemmlowp-conformant** (bare shift instead of `rdbpot`) → systematic bias.
5. **Preprocessing board ≠ training** → different `q_in` (see [T6](T6-modell-aufs-board.md)).

Each of these traps is caught by the bit-for-bit co-simulation ([T5](T5-npu-treiber-cosim.md)) –
that is its real value.

## T2.15 – A convolution output pixel fully quantized

T2.10 computes a Dense neuron; here a **Conv** output pixel (per-axis), so that the
convolution case stands with numbers too. Filter 3×3, 1 channel, this output channel has `S_w=0.006`:

```
q_in-Fenster (3×3):      q_w (Filter):       S_in=0.02 Z_in=−30
[ 10  20  10 ]           [  5  10   5 ]       S_out=0.05 Z_out=−8
[  0   0   0 ]           [  0   0   0 ]       bias_float = 0.3
[−30 −30 −30 ]           [ −5 −10  −5 ]
```

**Accumulate** (`acc = Σ q_w·(q_in − Z_in)`, Z_in=−30):
```
obere Reihe: 5·(10+30) + 10·(20+30) + 5·(10+30) = 5·40 + 10·50 + 5·40 = 200+500+200 = 900
mittlere:    0
untere Reihe: −5·(−30+30) + −10·0 + −5·0 = 0
acc = 900
```

**Bias** (scale `S_in·S_w = 0.02·0.006 = 0.00012`):
```
BIAS = round(0.3/0.00012) = 2500
acc + BIAS = 900 + 2500 = 3400
```

**Requant** (`M = (S_in·S_w)/S_out = 0.00012/0.05 = 0.0024`):
```
quantize_multiplier(0.0024): frexp → frac≈0.6144, exp=−8 → M0q≈1319413953, shift=−8
mbqm(3400, M0q, −8) ≈ round(3400·0.0024) = round(8.16) = 8
```

**+Z_out, ReLU (this channel has ReLU), clamp:**
```
8 + (−8) = 0  → ReLU: 0 bleibt 0  → clamp = 0
```

The output pixel is `0` (INT8). Had the window hit a stronger edge (larger
`acc`), a positive value would have come out. It is exactly this computation that runs in the NPU cell
([T4](T4-npu-hardware.md)) and in [KT11](KT11-mnist-bild-end-to-end.md) on a real image.

## T2.16 – The data flow of the scales (why it works out)

A common knot of understanding: *which number lives in which scale?* The overview:

```
q_in        in Skala S_in           (INT8)
q_w         in Skala S_w            (INT8, Z_w=0)
acc = Σ q_w·(q_in−Z_in)   in Skala S_in·S_w   (INT32)  ← Produkt der Skalen!
bias                      in Skala S_in·S_w   (INT32)  ← deshalb hier addiert
M = (S_in·S_w)/S_out                                   ← bringt acc nach S_out
q_out       in Skala S_out          (INT8)
```

The chain "works out" because every multiplication multiplies the scales along with it, and `M` at the end
delivers exactly the factor that converts from `S_in·S_w` to `S_out`. Whoever has this scale bookkeeping
in their head understands every line of `npu_requant.v` ([KT15](KT15-tflite-referenz-kernel.md)).

## T2.17 – Dynamic vs. static quantization of the input

One final practical point: where do `S_in`/`Z_in` of the *very first* layer come from? Two ways:

- **Static** (full-integer, our way): the `representative_dataset` measures the input range
  once; `S_in`/`Z_in` are fixed in the `.tflite`. The board quantizes every input with these
  fixed values.
- **Dynamic:** measure `min/max` anew per input – more accurate, but needs float at runtime.
  Unsuitable for pure INT8 hardware.

That is why the board code uses fixed `S_in`/`Z_in` and applies the **same** preprocessing as the
training ([KT31.7](KT31-datenvorverarbeitung.md)) – otherwise the input and the measured
range do not match.

> 🦣 **The lesson of this chapter.** Quantization is not a crude rounding-off, but a
> clean affine mapping (`r = S·(q−Z)`) plus an elegant fixed-point trick for the
> rescaling (`M → M0q·2^−shift`, then SRDHM + RDBPOT). Because every step lives in pure
> integer arithmetic, it can be poured **bit-for-bit** into hardware – which the next
> chapters do.
