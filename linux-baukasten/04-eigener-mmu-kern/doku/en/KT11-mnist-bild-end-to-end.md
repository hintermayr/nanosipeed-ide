# KT11 – An MNIST Image from Start to Finish

This appendix takes **one** concrete image – a handwritten "7" – and follows it through
the whole quantized network: from the raw pixels to the recognized digit. Every intermediate
stage with numbers. Whoever understands this one example understands the entire inference chain
from [T1](T1-modell-erstellen.md) to [T6](T6-modell-aufs-board.md).

## KT11.1 – The input image

Our "7" as a 28×28 grayscale (excerpt, `.`=0, digits = brightness/28):

```
Zeile 2:  . . . 9 9 9 9 9 9 9 9 9 . . .      (der obere Querstrich)
Zeile 3:  . . . 9 9 9 9 9 9 9 9 9 . . .
Zeile 4:  . . . . . . . . . 8 9 9 . . .
Zeile 6:  . . . . . . . . 9 9 7 . . . .      (der Abstrich nach links-unten)
Zeile 8:  . . . . . . 9 9 8 . . . . . .
Zeile 10: . . . . . 9 9 7 . . . . . . .
Zeile 12: . . . 9 9 8 . . . . . . . . .
```

Each number is a `uint8` 0…255 (here scaled /28 for viewing). **This is the input tensor**
of shape `[28, 28, 1]`.

## KT11.2 – Preprocessing (float, then INT8)

**Normalize** (`/255`): `0…255` becomes `0.0…1.0`. The crossbar pixel `230` becomes `0.902`.

**INT8-quantize** with the model's input parameters (`S_in=0.0039`, `Z_in=−128`, the
usual "0…1 onto −128…127"):
```
q_in = round(0.902 / 0.0039) + (−128) = round(231) − 128 = 103
leerer Pixel (0.0): round(0) − 128 = −128
```
Now the image is an INT8 tensor – exactly what goes into the A scratchpad of the NPU.

## KT11.3 – Conv0: one output pixel in full

Conv0 has 4 filters 3×3 (1 input channel), `stride=2`, `same`. We compute **one**
output pixel of filter 0 at position (1,1), where the window meets the upper crossbar.

Filter weights (INT8, symmetric, `S_w=0.0079`) and the 3×3 window `q_in`:
```
Filter0 q_w:        Fenster q_in (um den Querstrich):
[ 20  40  20 ]      [ 103  103  103 ]
[  0   0   0 ]      [ 103  103  103 ]
[−20 −40 −20 ]      [−128 −128 −128 ]
```
Accumulate (`Z_w=0`, i.e. `acc = Σ q_w·(q_in−Z_in)`, `Z_in=−128`):
```
obere Reihe:  20·(103+128) + 40·(103+128) + 20·(103+128) = (20+40+20)·231 = 80·231 = 18480
mittlere:     0
untere Reihe: −20·0 + −40·0 + −20·0 = 0    (q_in=−128 → q_in−Z_in=0)
acc = 18480 + 0 + 0 = 18480
```
This filter is an **edge detector** (positive on top, negative on the bottom): at the horizontal
stroke it responds strongly (`acc=18480`), whereas at an empty spot `acc≈0`. That is exactly what
convolution filters are supposed to do – find local patterns.

## KT11.4 – Requantize + ReLU

Conv0 has (per-axis) for filter 0 roughly `M=0.0012` → `quantize_multiplier`:
```
frexp(0.0012): frac≈0.6144, exp=−9  →  M0q≈1319413953, shift=−9
mbqm(18480 + bias, M0q, −9) ≈ round(18480·0.0012) = round(22.18) = 22
q_out = 22 + Z_out(0) = 22  →  ReLU: 22 > 0, bleibt 22  →  clamp = 22
```
The output pixel is `22` (INT8). Negative accumulators (e.g. at a "reversed" edge)
would become `0` through ReLU. This is how the first feature map arises: `14×14×4`, full of such
numbers.

## KT11.5 – Conv1, Flatten, Dense

**Conv1** (8 filters 3×3×4, stride 2) repeats the game on the `14×14×4` feature map →
`7×7×8`. Each output pixel is now a dot product over `3·3·4=36` values – the NPU computes
it in `NCHUNK=9` clock cycles. The filters of this layer combine the edges from Conv0 into
more complex patterns (corners, curve segments).

**Flatten:** `7·7·8 = 392` numbers in a row.

**Dense(10):** 10 neurons, each a dot product over 392 values. For the class "7" (neuron
7) the weights are learned so that they respond to exactly the features of a 7:
```
acc_7 = Σ_{i=0..391} q_w7[i]·(q_in[i] − Z_in) + BIAS_7   (INT32)
      ≈ ... = großer positiver Wert
nach Requant + Z_out:  Logit q_out[7] = 94   (INT8, der höchste)
```
The other nine logits stay small or negative.

## KT11.6 – Argmax: the decision

```
Logits (INT8): [−40, −12, 3, −8, −25, −3, −44, 94, 7, 31]
                 0    1   2   3    4   5    6   7  8   9
argmax = 7   →  das Netz erkennt eine "7"  ✔
```
`argmax` is computed by the CPU (no dot product). Optionally, `softmax` turns the logits into
probabilities – but for the *decision* the largest logit is enough.

## KT11.7 – The whole journey in one table

| Stage | Tensor shape | Example value | Who computes |
|---|---|---|---|
| Raw image | 28×28×1 (uint8) | pixel 230 | – |
| Normalized | 28×28×1 (float) | 0.902 | CPU |
| Quantized | 28×28×1 (INT8) | 103 | CPU |
| Conv0+ReLU | 14×14×4 (INT8) | 22 | **NPU** (MAC+requant), CPU (im2col/ReLU) |
| Conv1+ReLU | 7×7×8 (INT8) | … | **NPU** + CPU |
| Flatten | 392 (INT8) | … | CPU |
| Dense | 10 logits (INT8) | 94 for "7" | **NPU** + CPU |
| Argmax | 1 number | 7 | CPU |

You can see the division of labor of the whole volume in a single image: the **NPU** does the
dot products (the compute-intensive part), the **CPU** orchestrates (im2col, ReLU, pooling, argmax).
And every number is bit-exactly the same as in TensorFlow Lite – which is proven in
[T5](T5-npu-treiber-cosim.md).

> 🦣 **The lesson of this appendix.** An inference is not an opaque leap from pixels to
> a digit, but a chain of steps you can check by hand: normalize, quantize, convolve,
> requantize, ReLU, convolve again, condense, 10 dot products, maximum. Worked through on a single
> image, "neural network" loses every last trace of magic.
