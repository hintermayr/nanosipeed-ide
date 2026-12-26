# KT15 – Die TFLite-Referenz-Kernel

Unsere Hardware behauptet, „bit-genau wie TensorFlow Lite" zu rechnen. Damit das überprüfbar
ist, muss man wissen, **was** TFLite genau tut. Dieser Anhang zeigt die relevanten
Referenz-Funktionen (aus `tensorflow/lite/kernels/internal/` und der gemmlowp-`fixedpoint`-
Bibliothek) und stellt sie neben unseren Nachbau.

## KT15.1 – Wo die Wahrheit steht

Die maßgeblichen Dateien im TFLite-Quellbaum:

- `kernels/internal/common.h` – `MultiplyByQuantizedMultiplier`, der Einstiegspunkt.
- `kernels/internal/reference/integer_ops/conv.h` / `fully_connected.h` – die INT8-Schichten.
- `gemmlowp/fixedpoint/fixedpoint.h` – `SaturatingRoundingDoublingHighMul`,
  `RoundingDivideByPOT`.

Alle sind öffentlich (Apache-2.0). Wir bauen sie nicht ab, sondern **re-implementieren ihr
Verhalten** – in Verilog ([T4](T4-npu-hardware.md)), in Python-Generator
([KT12](KT12-referenzgenerator.md)) und in `quantize.py` ([T7](T7-npu-studio-ide.md)).

## KT15.2 – `MultiplyByQuantizedMultiplier` (common.h)

Die TFLite-Referenz, sinngemäß (C++):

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

Das ist zeichengleich unser `mbqm` – in `npu_requant.v` als Logik, in `quantize.py`/`gen_cnn.py`
als Python. Der `shift` ist vorzeichenbehaftet: positiv → erst links schieben, negativ/0 →
hinterher rechts schieben.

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

Jede Feinheit hat einen Grund und steht genauso in unserem `npu_requant.v`:

- **`int64_t ab`** – das Produkt kann 62 Bit breit werden; in 32 Bit gäbe es Überlauf.
- **`nudge = ±2^30`** – die Rundung *vor* dem Teilen durch `2^31` (Rundung zur nächsten Zahl).
- **Division durch `2^31`** rundet in C/C++ **zur Null hin** – dasselbe Verhalten erzwingen wir
  in Verilog (`sum / 64'sd2147483648`) und Python (`s // D` mit Vorzeichenfall).
- **`overflow`-Sonderfall** – nur `INT32_MIN · INT32_MIN` überläuft; dann `INT32_MAX`
  (saturieren).

## KT15.4 – `RoundingDivideByPOT` (gemmlowp)

```cpp
inline int32_t RoundingDivideByPOT(int32_t x, int exponent) {
    int32_t mask = (1 << exponent) - 1;
    int32_t remainder = x & mask;
    int32_t threshold = (mask >> 1) + (x < 0 ? 1 : 0);
    return (x >> exponent) + (remainder > threshold ? 1 : 0);
}
```

Eine *gerundete* Division durch `2^exponent`. Der `+1` bei `x<0` in der Schwelle macht das
Runden **symmetrisch** (half away from zero) – ohne ihn bekäme man über viele Werte einen
systematischen Bias nach unten ([KT5](KT5-festkomma-arithmetik.md)). Unsere Verilog-Zeile
`thr = (mask>>>1) + (srdhm[31]?1:0)` ist dieselbe Vorschrift.

## KT15.5 – Die INT8-Faltung (conv.h), gekürzt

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

Man erkennt **exakt** unsere Pipeline wieder ([T2](T2-tflite-int8-quantisierung.md), T2.8):
`Σ w·(in − Z_in)`, `+bias`, `MultiplyByQuantizedMultiplier`, `+Z_out`, `clamp`. Der einzige
Unterschied: Bei uns rechnet die **NPU** das innere `Σ w·(in−Z_in)` und das
`MultiplyByQuantizedMultiplier`, die **CPU** die Schleifen drumherum (`im2col`). Das Ergebnis
ist Byte für Byte dasselbe.

## KT15.6 – Drei Implementierungen, ein Verhalten

| Operation | TFLite (C++) | Hardware (Verilog) | Referenz (Python) |
|---|---|---|---|
| `MultiplyByQuantizedMultiplier` | common.h | `npu_requant.v` | `mbqm` |
| `SaturatingRoundingDoublingHighMul` | gemmlowp | `npu_requant.v` (64-Bit) | `srdhm` |
| `RoundingDivideByPOT` | gemmlowp | `npu_requant.v` (mask/thr) | `rdbpot` |
| Conv/FC-Akkumulation | conv.h/fully_connected.h | `npu_mac.v` | numpy-Schleife |

Dass vier Spalten dasselbe tun müssen, ist die ganze Testphilosophie: TFLite ist die
Spezifikation, Python der lesbare Nachbau, Verilog die Hardware – und die Co-Simulation
([T5](T5-npu-treiber-cosim.md)) erzwingt ihre Gleichheit.

> 🦣 **Die Lehre dieses Anhangs.** „Bit-genau wie TFLite" ist keine Behauptung, sondern eine
> überprüfbare Aussage: Die maßgeblichen Funktionen stehen offen im TFLite-/gemmlowp-Quellcode,
> und jede Feinheit (64-Bit-Produkt, Nudge, Rundungsschwelle, Sonderfall) hat ihr exaktes
> Gegenstück in unserer Hardware. Wer die vier Spalten nebeneinanderlegt, sieht: Es ist
> dieselbe Rechnung, dreimal unabhängig gebaut.
