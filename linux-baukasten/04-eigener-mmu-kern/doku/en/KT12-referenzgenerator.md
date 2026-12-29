# KT12 – The Reference Generator `gen_cnn.py`

The co-simulation ([T5](T5-npu-treiber-cosim.md)) compares the hardware against a
**numpy reference**. This reference – and the test data for the board C program – is produced by a
single script: `gen_cnn.py`. It is the "source of truth" of the whole CNN co-simulation.
This appendix explains how it is built.

## KT12.1 – What it produces

`gen_cnn.py` computes a complete tiny INT8 CNN – the structure of real MNIST/keyword
models, only small enough for a fast simulation:

```
Eingang 8×8×1
 → Conv1 2×2 ×4 (stride 1, valid) → ReLU → 7×7×4
 → MaxPool 2×2 (stride 2)                 → 3×3×4
 → Conv2 2×2 ×4 (stride 1, valid) → ReLU → 2×2×4
 → Flatten (16) → FC 16→4                 → 4 Logits
 → Argmax                                 → Klasse 0..3
```

From this it writes two files:

- **`cnn_data.h`** – input, weights, bias and quant parameters of all layers (consistently
  in HWC layout: height, width, channel). This is the "model" for the C program.
- **`cnn_expected.txt`** – **one** packed result word (hex): upper 4 bits = argmax class,
  lower 28 bits = FNV-1a-32 checksum over **all** INT8 outputs of **every** layer.

The checksum over *all* intermediate outputs is the clever trick: if it matches, not only is the
final result correct, but **every single number** in every layer – a far stricter
test than merely comparing the class.

## KT12.2 – The requant math is the same as in hardware

`gen_cnn.py` contains `srdhm`/`rdbpot`/`mbqm`/`requant` **bit-exactly** like `npu_requant.v`
([T4](T4-npu-hardware.md)) and `quantize.py` ([T7](T7-npu-studio-ide.md)) – with explicit
32-bit wrap arithmetic, so that Python shows the same overflow behavior as the hardware:

```python
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x

def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    D = 1 << 31
    d = (s // D) if s >= 0 else -((-s) // D)   # Division ZUR NULL hin
    return (1 << 31) - 1 if overflow else wrap32(d)

def requant(acc, bias, m0, shift, zp):
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + zp))
```

The point: **three independent implementations** of the same math – Verilog, Python-in-the-
generator, Python-in-the-IDE – must be bit-identical. If they diverge, there is a bug.
That is redundancy as quality assurance.

## KT12.3 – Fixed network or fuzzing

Without an argument, `gen_cnn.py` produces a **fixed** network (reproducible, for the
standard co-sim run). With `SEED <n>` it produces a **random**, but deterministically
seeded network:

```bash
python3 -I gen_cnn.py              # festes Netz → cnn_data.h, cnn_expected.txt
python3 -I gen_cnn.py SEED 42      # Zufallsnetz Nr. 42 (run_cnn_fuzz.sh ruft das in Schleife)
```

`run_cnn_fuzz.sh` calls it with ever new seeds and drives every generated network through the
hardware simulation – hence the "8/8 green" from [T5](T5-npu-treiber-cosim.md). Each seed is
a different network with different weights, inputs and quant parameters; if all pass, the
agreement is no coincidence.

## KT12.4 – Why a generator of our own (and not TFLite right away)?

TensorFlow is not installed in the development environment. `gen_cnn.py` therefore produces the
quant parameters from **synthetic** weights – but with **exactly** the same math
(`quantize_multiplier`, per-tensor quant) that TFLite uses. The code path from the
C program onward ([T6](T6-modell-aufs-board.md), station ④) is identical; only the *source*
of the numbers is swapped (synthetic instead of `.tflite`). This is why the co-simulation already
anticipates the real model run bit-exactly – the only missing step is to pull the numbers from
a real `.tflite` instead of from the random generator.

## KT12.5 – The FNV-1a checksum

Why FNV-1a and not simply compare all the numbers? Because the C program on the (sim) board
should return only **one word** over the console – compact and easy to parse. FNV-1a is
a fast, well-scattering hash:

```c
uint32_t h = 2166136261u;                 // FNV-Offset
for (jede INT8-Ausgabe v jeder Schicht)
    h = (h ^ (uint8_t)v) * 16777619u;     // XOR, dann FNV-Prime
ergebnis = (argmax << 28) | (h & 0x0FFFFFFF);
```

If **any** intermediate number deviates, the hash flips completely – a 1-bit error in layer 1
is just as noticeable as a wrong final result. That makes the check sharp and cheap
at the same time.

> 🦣 **The lesson of this appendix.** A good reference is incorruptible: `gen_cnn.py` computes
> the same network with the same bit-exact math as the hardware, checks **every**
> intermediate number via hash and can be repeated arbitrarily often with new random networks. This is how
> "works on my machine" becomes a dependable "bit-exact, a hundred times over".
