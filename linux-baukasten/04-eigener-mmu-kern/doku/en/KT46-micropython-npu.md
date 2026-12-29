# KT46 – MicroPython Talks to the NPU

So far we have driven the NPU from C – through the `npu.h` driver and the
TFLite offload kernels. This appendix shows the most convenient way to *play* with the
accelerator: a tiny **MicroPython** runs bare-metal on the same RV32IMA core, and a
built-in C module `npu` makes the hardware reachable in three lines of Python:

```python
>>> import npu
>>> npu.acc([1, 2, 3, 4], [1, 1, 1, 1])
10
```

No compiler, no flashing between two experiments – just type at the REPL and let the DSP MACs
do the math.

## KT46.1 – The Big Picture

MicroPython here is **not a Linux program**, but a standalone firmware that runs in SDRAM
and provides the REPL over the UART. The `npu` module – because everything is bare-metal –
accesses the NPU's MMIO registers directly, exactly like the C driver.

```mermaid
flowchart TB
  subgraph Host["PC"]
    REPL["Terminal / upload_mp.py<br/>(UART 115200)"]
  end
  subgraph FPGA["Tang Nano 20K – RV32IMA SoC"]
    MP["MicroPython firmware (SDRAM)<br/>REPL + module npu"]
    MOD["C module modnpu.c<br/>MMIO poke/peek"]
    NPU["NPU @ 0x0200E000<br/>MAC + gemmlowp requant"]
    DSP["4x DSP (MULT9X9)"]
    MP --> MOD --> NPU --> DSP
  end
  REPL <-->|"UART"| MP
```

Important: it is the **same** SoC building block as in the Linux setup, only with the MicroPython loader
instead of the Linux kernel. The NPU hangs additively at `0x0200E000` – exactly the register map from
[T4](T4-npu-hardware.md) and [KT45](KT45-npu-hardwaretests.md).

There are exactly **two** ways to get a Python program to the NPU. Both end at the same
`npu` module; they differ only in what runs under MicroPython and how the script
arrives there:

```mermaid
flowchart TB
  PY["Your .py program"]
  PY --> A["Way 1: Bare-metal<br/>REPL firmware in SDRAM"]
  PY --> B["Way 2: Linux<br/>MicroPython as a userspace program"]
  A -->|"type it in / upload_mp.py"| MOD
  B -->|"NPU Studio: rx download, then run"| MOD
  MOD["Module npu"] --> NPU["NPU @ 0x0200E000"]
```

Way 1 is the fastest for trying things out (KT46.2), Way 2 fits into a real
Linux system and is operated comfortably from the IDE ([T7.10](T7-npu-studio-ide.md)).

## KT46.2 – The Python API

The `npu` module offers four functions. Inputs and outputs are integers (the SoC has no
FPU – INT8/INT32 is the world of quantized networks anyway):

| Call | Return | Meaning |
|---|---|---|
| `npu.acc(a, w)` | INT32 | raw accumulator Σ a·w (before requantization) |
| `npu.dot(a, w, shift=0, relu=0)` | INT8 | simple shift path: `sat8(ReLU?(acc >> shift))` |
| `npu.cell(a, w, m0, shift, bias=0, zp=0)` | INT8 | full gemmlowp/TFLite requant path |
| `npu.selftest()` | bool | A=[1,2,3,4]·W=[1,1,1,1] → 10 → `True` |

`a` and `w` are lists of integers (−128…127). Internally the length is padded to a multiple
of 4 with zeros, because the NPU packs four INT8 values per word.

> **Large numbers:** the gemmlowp multiplier `M0` lies in the range [2³⁰, 2³¹) – e.g.
> `0x4000_0000`. That is larger than a 31-bit small int, so the port enables
> `MICROPY_LONGINT_IMPL_MPZ` (arbitrarily large integers, without an extra library).
> Without this line `npu.cell(...)` reports an `OverflowError` on the literal `0x40000000`.

### Example 1 – One Neuron by Hand

```python
>>> import npu
>>> a = [10, 20, -30, 40]
>>> w = [1, -1, 1, -1]
>>> npu.acc(a, w)          # 10 - 20 - 30 - 40
-80
>>> npu.dot(a, w, 0, 1)    # with ReLU: negative -> 0
0
```

### Example 2 – Scaling via the Shift Path

```python
>>> npu.acc([10, 10, 10, 10], [1, 1, 1, 1])   # = 40
40
>>> npu.dot([10, 10, 10, 10], [1, 1, 1, 1], 2) # 40 >> 2
10
```

### Example 3 – Real TFLite Requantization

`npu.cell` uses the bit-exact gemmlowp path (`M0`, shift, bias, zero-point). `M0 =
0x4000_0000` is 2³⁰, i.e. "× 0.5"; the computation is the same as in
[KT45](KT45-npu-hardwaretests.md) and [KT5](KT5-festkomma-arithmetik.md):

```python
>>> npu.cell([1, 2, 3, 4], [1, 1, 1, 1], 0x40000000, 0)       # 10 * 0.5
5
>>> npu.cell([1, 2, 3, 4], [1, 1, 1, 1], 0x40000000, 0, 0, 7) # + zero-point 7
12
```

### Example 4 – A Small Layer in Pure Python

Because the orchestration lives in Python, a whole fully-connected layer can be computed
neuron by neuron on the NPU – ideal for experimenting:

```python
import npu

def fc_layer(x, weights, m0, shift):
    # weights: Liste von Gewichtsvektoren (ein Vektor pro Ausgabe-Neuron)
    out = []
    for w in weights:
        out.append(npu.cell(x, w, m0, shift))   # Dot + TFLite-Requant in HW
    return out

x  = [12, -4, 7, 30]
W  = [[1, 0, 1, 0], [0, 1, 0, 1], [1, 1, 1, 1]]
print(fc_layer(x, W, 0x40000000, -1))
```

## KT46.3 – How the C Module Reaches the Hardware

The module (`ports/nanosipeed/modnpu.c`) is deliberately lean. The core is packing the
Python list into the scratchpads and polling the `done` bit:

```c
// 4 INT8 pro 32-Bit-Wort in die A/W-Scratchpads der NPU schreiben
for (unsigned i = 0; i < nch; i++) {
    uint32_t aw = 0, ww = 0;
    for (unsigned l = 0; l < 4; l++) {
        unsigned idx = i*4 + l;
        int av = (idx < alen) ? mp_obj_get_int(aitems[idx]) : 0;
        int wv = (idx < alen) ? mp_obj_get_int(witems[idx]) : 0;
        aw |= (uint32_t)(av & 0xFF) << (l*8);
        ww |= (uint32_t)(wv & 0xFF) << (l*8);
    }
    NPU_REG(NPU_A + i*4) = aw;
    NPU_REG(NPU_W + i*4) = ww;
}
NPU_REG(NPU_NCHUNK) = nch;
NPU_REG(NPU_CTRL)   = 1u;                       // start
while (!(NPU_REG(NPU_STATUS) & 0x2u)) { }       // auf done warten
```

The module is registered with a single line that MicroPython collects at build time:

```c
MP_REGISTER_MODULE(MP_QSTR_npu, npu_user_cmodule);
```

After that the interpreter knows `import npu` like a built-in module.

## KT46.4 – Build, Flash, Get Going

Three steps, all with tools from the construction kit:

```mermaid
flowchart LR
  A["build-micropython.sh<br/>-> firmware.bin"] --> C
  B["build_mp_board.sh<br/>-> mp_board.fs (SoC + NPU)"] --> C
  C["openFPGALoader (SRAM)<br/>+ run_mp_npu_board.py"] --> D["REPL: import npu"]
```

1. **Build MicroPython** (the `npu` module is fixed into the build via the `Makefile` line `SRC_C += modnpu.c`):
   ```
   cd 04-eigener-mmu-kern/python && ./build-micropython.sh
   ```
2. **Build the SoC bitstream** – the same as `soc_sdram_board`, but with the NPU additively
   attached @0x0200E (three lines in `soc_linux_top32.v`: `is_npu` decoding, `npu_soc` instance,
   read mux):
   ```
   cd 06_eigener_kern_doppelter_takt && ./build_mp_board.sh
   ```
3. **Flash + upload + test** – volatile into SRAM (no `-f`, your permanent image
   stays intact):
   ```
   python3 run_mp_npu_board.py
   ```
   The script flashes, loads `firmware.bin` into SDRAM via the `boot_mp` loader, and runs in the
   REPL `npu.selftest()`, `npu.acc(...)`, `npu.dot(...)` and `npu.cell(...)` – and checks the
   results against the expected values.

## KT46.5 – The Example Collection: From Layer to Classifier

In the folder `npu_studio/examples/`, NPU Studio brings along a series of standalone `.py` files.
Each one is runnable on its own – either interactively at the REPL (KT46.2) or, much more conveniently,
via **download** from the IDE into the Linux MicroPython on the board (T7.10). The same
`npu` API carries both ways; the only difference is who starts the script.

| File | Topic | Core call |
|-------|-------|-------------|
| `01_npu_grundlagen.py` | What the four functions do | `acc`, `dot`, `cell`, `selftest` |
| `02_shift_relu.py` | Scaling + ReLU via the shift path | `dot(..., shift, relu)` |
| `03_tflite_requant.py` | Bit-exact TFLite requantization | `cell(..., m0, shift, bias, zp)` |
| `04_fc_schicht.py` | A fully-connected layer in Python | loop over `cell` |
| `05_relu_schicht.py` | A ReLU layer as a row loop | `dot(..., relu=1)` |
| `06_zwei_schichten_mlp.py` | Two-layer MLP, layer by layer | two `dot` loops |
| `07_argmax_klassifikation.py` | Classification head with argmax | `cell` + `argmax` |
| `08_matrix_vektor.py` | NPU as a pure MAC engine | `acc` (raw INT32) |

Examples 05–08 build on one another: first a layer, then a whole network, then
the decision head, and finally the NPU as a bare compute block. All four
outputs below have **actually run on the board** (Linux MicroPython, NPU via `/dev/mem`).

### Example 5 – A ReLU Layer

A layer is nothing more than "one dot product per neuron". `npu.dot(x, w, shift, relu)`
handles dot product, right shift and ReLU in a single hardware call; the loop over it
is pure Python:

```python
def layer(x, gewichte, shift=0, relu=0):
    return [npu.dot(x, w, shift, relu) for w in gewichte]

x  = [10, -20, 30, -5]
W  = [[1, 1, 0, 0], [1, 1, 1, 1], [-1, 0, 0, 0]]
print("Eingang:", x)
print("ReLU   :", layer(x, W, 0, 1))
```

```
Eingang: [10, -20, 30, -5]
ReLU   : [15, 65, 0]
```

The third neuron computes `-10`, ReLU clamps it to `0` – exactly what a hidden
layer is supposed to do.

### Example 6 – A Two-Layer MLP

A real network is just the same loop, stacked twice. The hidden layer uses
ReLU and a right shift, the output layer delivers raw logits:

```python
h = layer([8, 8, 8, 8], W1, 2, 1)   # 4 -> 3, ReLU, >>2
y = layer(h, W2, 0, 0)              # 3 -> 2, reine Logits
print("hidden:", h)
print("logits:", y)
```

```
hidden: [8, 4, 0]
logits: [12, 4]
```

The data flow is exactly that of a learned network – except that here every multiply-accumulate
happens in hardware:

```mermaid
flowchart LR
  X["Eingang<br/>4 Werte"] --> H["versteckt<br/>3 Neuronen · ReLU · >>2"]
  H --> Y["Ausgabe<br/>2 Logits"]
  H -.->|npu.dot| HW["NPU"]
  Y -.->|npu.dot| HW
```

### Example 7 – The Classification Head (argmax)

This is how every classification network ends: one `cell` per class (dot product + bit-exact
requantization), then `argmax` picks the most likely class:

```python
logits = [npu.cell(x, w, M_ONE, -1) for w in W]   # ~ acc * 1.0, dann >>1
print("logits:", logits)
print("Klasse:", argmax(logits))
```

```
logits: [20, 40, 10]
Klasse: 1
```

### Example 8 – The NPU as a MAC Engine

`npu.acc` delivers the **full INT32 accumulator** without requantization – ideal to show the NPU
as a pure compute block. A matrix-vector multiplication is then a
row-times-vector loop, correct even with negative values:

```python
def matvec(A, x):
    return [npu.acc(zeile, x) for zeile in A]

print("A . x =", matvec(A, x))
print("neg   =", npu.acc([-5, 10, -3, 2], [2, 1, 1, 1]))
```

```
A . x = [10, 2, 4]
neg   = -1
```

**Screenshot: the four examples in the NPU Studio console.** Exactly this output appears
when you send the files one after another to the board in Linux NPU mode with **▶ Run**
(each time: upload to `/prog.py`, then `run /micropython /prog.py`). The numbers are **real
from the board**, bit-exact like the co-simulation:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 860 470" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="860" height="470" fill="#ececec" stroke="#b7b7b7"/>
  <!-- Fenstertitel -->
  <rect x="0" y="0" width="860" height="24" fill="#dcdcdc"/>
  <text x="12" y="16" font-size="12" fill="#333" font-weight="bold">NPU Studio – Konsole</text>
  <text x="200" y="16" font-size="11" fill="#666">Linux-NPU · /dev/ttyUSB1 @ 1 777 778 Baud</text>
  <!-- Terminal -->
  <g font-size="12" font-family="DejaVu Sans Mono, monospace">
    <rect x="8" y="30" width="844" height="432" fill="#111" stroke="#555"/>
    <text x="18" y="50"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 05_relu_schicht</tspan></text>
    <text x="18" y="68" fill="#7f848e">MicroPython UNTER LINUX auf dem eigenen RV32IMA</text>
    <text x="18" y="86"><tspan fill="#bbb">Eingang: </tspan><tspan fill="#e6e6e6">[10, -20, 30, -5]</tspan></text>
    <text x="18" y="104"><tspan fill="#bbb">ReLU   : </tspan><tspan fill="#98c379">[15, 65, 0]</tspan></text>

    <text x="18" y="132"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 06_zwei_schichten_mlp</tspan></text>
    <text x="18" y="150"><tspan fill="#bbb">hidden: </tspan><tspan fill="#98c379">[8, 4, 0]</tspan></text>
    <text x="18" y="168"><tspan fill="#bbb">logits: </tspan><tspan fill="#98c379">[12, 4]</tspan></text>

    <text x="18" y="196"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 07_argmax_klassifikation</tspan></text>
    <text x="18" y="214"><tspan fill="#bbb">logits: </tspan><tspan fill="#98c379">[20, 40, 10]</tspan></text>
    <text x="18" y="232"><tspan fill="#bbb">Klasse: </tspan><tspan fill="#d19a66">1</tspan></text>

    <text x="18" y="260"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 08_matrix_vektor</tspan></text>
    <text x="18" y="278"><tspan fill="#bbb">A . x = </tspan><tspan fill="#98c379">[10, 2, 4]</tspan></text>
    <text x="18" y="296"><tspan fill="#bbb">neg   = </tspan><tspan fill="#d19a66">-1</tspan></text>

    <text x="18" y="330" fill="#9bd">nanosipeed:/# </text>
    <rect x="128" y="320" width="8" height="14" fill="#98c379"/>

    <text x="18" y="400" fill="#5a6b4a">— alle Werte bit-genau wie die NumPy/TFLite-Referenz —</text>
    <text x="18" y="440" fill="#555">NPU @ 0x0200E000 · INT8-MAC + gemmlowp-Requant · Kern 48 MHz</text>
  </g>
</svg>

> **Download instead of typing.** In NPU Studio you load one of these files, switch to
> **Linux NPU**, click **Connect** and then **Run** – the IDE pushes the file to the board via
> `rx` and starts it under MicroPython (T7.10). The outputs above then appear live
> in the serial console.

> 🦣 **The lesson of this appendix.** An accelerator is only as useful as its access.
> With a 60-line C module the NPU becomes a Python object – you type `npu.cell(...)`
> and get the same bit-exact TFLite number as from the C kernel, only interactively. Exactly
> this short path from experiment to hardware makes the difference in learning: first
> you grasp a layer at the REPL, then you cast it in C.
