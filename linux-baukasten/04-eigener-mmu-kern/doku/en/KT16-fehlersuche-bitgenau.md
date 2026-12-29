# KT16 – Debugging: How to Find a Single-Bit Deviation

"The co-sim is red – the checksum does not match." What now? This appendix is the
toolbox for exactly this moment: how to systematically corner a bit-exact deviation,
and which classes of error most often lie behind it.

## KT16.1 – The basic principle: bisect

The FNV checksum ([KT12](KT12-referenzgenerator.md)) says "something is wrong somewhere", but
not *where*. The solution is **binary search over the layers**: you compare not just the
final result, but have the reference and the hardware emit a checksum **per layer**.

```mermaid
flowchart TB
  A["Overall checksum wrong"] --> B{"Conv1 output == ref?"}
  B -->|yes| C{"Pool output == ref?"}
  B -->|no| X1["Error in Conv1<br/>(MAC/Requant/im2col)"]
  C -->|yes| D{"Conv2 output == ref?"}
  C -->|no| X2["Error in pooling (CPU)"]
  D -->|no| X3["Error in Conv2"]
  D -->|yes| X4["Error in FC/Argmax"]
```

Once the first deviating layer has been found, you look at **the first deviating value**
in it – usually *how* it deviates already reveals the cause (KT16.3).

## KT16.2 – Hold three levels against each other

Because the same mathematics exists threefold (TFLite idea, Python `gen`, Verilog HW), one can
**localize** errors by pairing levels:

| Comparison | if unequal → error in … |
|---|---|
| `quantize.py` vs. TFLite interpreter | the parameter extraction (M0/shift/bias) |
| `gen_cnn.py` numpy vs. `quantize.py` | one of the Python reimplementations |
| Verilog unit bench vs. numpy | the hardware (`npu_mac`/`npu_requant`) |
| Co-sim vs. numpy | the driver/the orchestration (im2col, packing, offsets) |

That narrows the search space drastically: if the requant unit bench is right but the co-sim is not,
it is **not** the requantization, but the software around it.

## KT16.3 – The usual suspects

Bit deviations usually have one of a few causes:

1. **`gp` not set** → `const` arrays read garbage ([KT14](KT14-crt0-linker-baremetal.md)).
   Symptom: *complete* nonsense, already in layer 1.
2. **Byte order when packing** → `npu_pack4` must put lane 0 into bits [7:0]; if you swap
   the lanes, every dot product is wrong, but "plausibly large".
3. **Sign extension** → INT8 read as `unsigned` (`0xFB` = 251 instead of −5). Symptom:
   negative values explode.
4. **Off-by-one in `im2col`** → one patch shifted by a row/column. Symptom: result
   almost right, wrong at the edges.
5. **Wrong requant convention** → `shift` sign or `frexp` interpretation swapped
   ([T2](T2-tflite-int8-quantisierung.md), [KT8](KT8-rechenuebungen.md) ex. 11).
6. **Rounding instead of saturation at the output** → values "wrap around" (`127+1=−128`) instead of clamping.
7. **Race on the `done` bit** → result read before `STATUS.done` is set. Symptom:
   sporadic, not reproducible.

## KT16.4 – Tools

- **`$display` in Verilog** at the suspect spot (e.g. `acc`, `rq_q` per cell) – the
  cheapest and often fastest method.
- **Intermediate checksums** in `cnn_test.c` emitted per layer and compared with `gen_cnn.py`.
- **A single, small network** (fixed `gen_cnn.py` without SEED) – random networks only once the
  fixed one is green.
- **The same inputs** chased through `quantize.py` and the Verilog bench and compared byte by
  byte.
- **The `npu!` monitor** ([T6](T6-modell-aufs-board.md)) for the very first hardware step:
  does the MMIO path even compute (`acc=10`)?

## KT16.5 – A real debugging story

The `gp` bug from [KT14](KT14-crt0-linker-baremetal.md) manifested like this: the requant unit bench
was green, the numpy reference was right, but the **co-sim** delivered nonsense from layer 1 on. After
KT16.2 it was clear: the error lies **between** correct hardware and correct mathematics –
so in the software/binding. A `$display` of the first weights read showed nothing but
`0x00000013` (NOP opcode) instead of the weights → the accesses landed in the code → `gp` was 0. One
line in `crt0.S` fixed everything. **Method beats guessing:** without the layer-by-layer cornering
one would have searched for days in `npu_mac.v`, where there was no error at all.

> 🦣 **The lesson of this appendix.** Bit-exact debugging is bisecting plus pairing: where does
> it first deviate (which layer), and between which two correct levels does the error sit?
> Because the same computation exists threefold, almost every error is cornered in a few steps –
> and the usual suspects (gp, byte order, sign, off-by-one) are then quickly in view.
