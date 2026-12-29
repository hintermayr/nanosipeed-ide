# KT15 – The TFLite Reference Kernels

Our hardware claims to compute "bit-exactly like TensorFlow Lite". For that to be verifiable,
you have to know **what** TFLite does exactly. This appendix shows the relevant
reference functions (from `tensorflow/lite/kernels/internal/` and the gemmlowp `fixedpoint`
library) and places them next to our rebuild.

## KT15.1 – Where the truth lives

The authoritative files in the TFLite source tree:

- `kernels/internal/common.h` – `MultiplyByQuantizedMultiplier`, the entry point.
- `kernels/internal/reference/integer_ops/conv.h` / `fully_connected.h` – the INT8 layers.
- `gemmlowp/fixedpoint/fixedpoint.h` – `SaturatingRoundingDoublingHighMul`,
  `RoundingDivideByPOT`.

All are public (Apache-2.0). We do not strip them down, but **re-implement their
behavior** – in Verilog ([T4](T4-npu-hardware.md)), in a Python generator
([KT12](KT12-referenzgenerator.md)) and in `quantize.py` ([T7](T7-npu-studio-ide.md)).

## KT15.2 – `MultiplyByQuantizedMultiplier` (common.h)

The TFLite reference, in essence (C++):

```cpp
inline int32_t MultiplyByQuantizedMultiplier(int32_t x,
        int32_t quantized_multiplier, int shift) {
    int left_shift  = shift > 0 ? shift : 0;
    int right_shift = shift > 0 ? 0 : -shift;
    return RoundingDivideByPOT(
        SaturatingRoundingDoublingHighMul(x * (1 << left_shift), quantized_multiplier),
        right_shift);
}
```

This is character-for-character our `mbqm` – in `npu_requant.v` as logic, in `quantize.py`/`gen_cnn.py`
as Python. The `shift` is signed: positive → shift left first, negative/0 →
shift right afterward.

## KT15.3 – `SaturatingRoundingDoublingHighMul` (gemmlowp)

```cpp
inline int32_t SaturatingRoundingDoublingHighMul(int32_t a, int32_t b) {
    bool overflow = (a == b) && (a == INT32_MIN);
    int64_t ab = (int64_t)a * (int64_t)b;
    int32_t nudge = ab >= 0 ? (1 << 30) : (1 - (1 << 30));
    int32_t result = (int32_t)((ab + nudge) / (1ll << 31));
    return overflow ? INT32_MAX : result;
}
```

Every subtlety has a reason and stands exactly the same in our `npu_requant.v`:

- **`int64_t ab`** – the product can grow 62 bits wide; in 32 bits there would be overflow.
- **`nudge = ±2^30`** – the rounding *before* dividing by `2^31` (round to nearest).
- **Division by `2^31`** rounds **toward zero** in C/C++ – we enforce the same behavior
  in Verilog (`sum / 64'sd2147483648`) and Python (`s // D` with a sign case).
- **`overflow` special case** – only `INT32_MIN · INT32_MIN` overflows; then `INT32_MAX`
  (saturate).

## KT15.4 – `RoundingDivideByPOT` (gemmlowp)

```cpp
inline int32_t RoundingDivideByPOT(int32_t x, int exponent) {
    int32_t mask = (1 << exponent) - 1;
    int32_t remainder = x & mask;
    int32_t threshold = (mask >> 1) + (x < 0 ? 1 : 0);
    return (x >> exponent) + (remainder > threshold ? 1 : 0);
}
```

A *rounded* division by `2^exponent`. The `+1` for `x<0` in the threshold makes the
rounding **symmetric** (half away from zero) – without it you would get a
systematic bias downward over many values ([KT5](KT5-festkomma-arithmetik.md)). Our Verilog line
`thr = (mask>>>1) + (srdhm[31]?1:0)` is the same rule.

## KT15.5 – The INT8 convolution (conv.h), abridged

```cpp
for (jeden Ausgabekanal c)
 for (jede Ausgabeposition y,x) {
   int32_t acc = 0;
   for (jeden Filterpunkt dy,dx, jeden Eingangskanal k)
     acc += weight[c][dy][dx][k] * (input[y+dy][x+dx][k] - input_zero_point);
   acc += bias[c];
   acc = MultiplyByQuantizedMultiplier(acc, mult[c], shift[c]);
   acc += output_zero_point;
   output[c][y][x] = (int8_t)std::max(-128, std::min(127, acc));
 }
```

You recognize **exactly** our pipeline again ([T2](T2-tflite-int8-quantisierung.md), T2.8):
`Σ w·(in − Z_in)`, `+bias`, `MultiplyByQuantizedMultiplier`, `+Z_out`, `clamp`. The only
difference: in our case the **NPU** computes the inner `Σ w·(in−Z_in)` and the
`MultiplyByQuantizedMultiplier`, the **CPU** the loops around it (`im2col`). The result
is byte for byte the same.

## KT15.6 – Three implementations, one behavior

| Operation | TFLite (C++) | Hardware (Verilog) | Reference (Python) |
|---|---|---|---|
| `MultiplyByQuantizedMultiplier` | common.h | `npu_requant.v` | `mbqm` |
| `SaturatingRoundingDoublingHighMul` | gemmlowp | `npu_requant.v` (64-bit) | `srdhm` |
| `RoundingDivideByPOT` | gemmlowp | `npu_requant.v` (mask/thr) | `rdbpot` |
| Conv/FC accumulation | conv.h/fully_connected.h | `npu_mac.v` | numpy loop |

That four columns have to do the same thing is the whole test philosophy: TFLite is the
specification, Python the readable rebuild, Verilog the hardware – and the co-simulation
([T5](T5-npu-treiber-cosim.md)) enforces their equality.

> 🦣 **The lesson of this appendix.** "Bit-exact like TFLite" is not a claim, but a
> verifiable statement: the authoritative functions stand open in the TFLite/gemmlowp source code,
> and every subtlety (64-bit product, nudge, rounding threshold, special case) has its exact
> counterpart in our hardware. Whoever lays the four columns side by side sees: it is
> the same computation, built three times independently.
