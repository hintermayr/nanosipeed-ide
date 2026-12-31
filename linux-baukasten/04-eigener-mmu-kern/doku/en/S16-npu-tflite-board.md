# S16 – The INT8 NPU Accelerator: Architecture and the Path from the TensorFlow Model to the Board

This chapter answers two questions that often come up after the pipeline core ([S15](S15-pipeline-kern-fmax.md)):
**What does the SoC with the NPU look like now?** and **how do I get a
TensorFlow model running on it?** Both with honest status markers — because part
of the path is proven bit-exact in simulation, while another is still waiting for the board.

> ⚠️ **Honest scope first.** "NPU" here does *not* mean a neural CPU. It is a
> small **INT8 MMIO accelerator** that computes **one dot product** (= one Conv or
> fully-connected output cell) on the FPGA DSP blocks and requantizes the result
> the TFLite-correct way. The *layer* (many cells, `im2col`, pooling, Argmax) is
> orchestrated by the RISC-V core. The accelerator takes the multiply-accumulate
> work off the core, not the control flow.

## S16.1 – Where the NPU sits in the SoC

The NPU is a perfectly ordinary MMIO peripheral module — the same house pattern as the UART, PLIC,
or the 1-Wire master. It hangs off the core's **single** valid/ready bus and occupies address page
**`0x0200_E000`**. For the CPU it is thus just another set of registers.

```mermaid
flowchart TB
  subgraph CPUD["CPU clock domain (rPLL, 43.875 MHz · Board)"]
    CPU["RISC-V core<br/>RV32IMA + Zicsr + Sv32-MMU<br/>(Pipeline + bus adapter)"]
    DEC["Address decoder<br/>one valid/ready port"]
    CPU <-->|mem_addr / rdata / wstrb| DEC
    DEC -->|addr &lt; BRAM| BRAM["Block RAM<br/>SBI + boot firmware"]
    subgraph MMIO["MMIO peripherals @ 0x0200_xxxx / 0x0201 / 0x0C"]
      CLINT["CLINT 0x0201<br/>timer/soft IRQ"]
      PLIC["PLIC 0x0C<br/>external IRQ"]
      UART["UART 0x02000 / UART2 0x02001"]
      SD["SD card 0x02004"]
      HDMI["HDMI console + PS/2 0x02008"]
      COP["Co-processor 0x02009"]
      MISC["WS2812/1-Wire/Quad/IR 0x0200A–D"]
      NPU["★ INT8-NPU 0x0200E"]
    end
    DEC --> MMIO
    DEC -->|"addr[31]=1"| L1["L1 cache<br/>write-through + invalidate"]
  end
  L1 -->|CDC bridge| SDRAMD
  subgraph SDRAMD["SDRAM clock domain (36 MHz)"]
    SDRAM["8 MB SDRAM<br/>Linux RAM @ 0x8000_0000"]
  end
```

So the NPU shares exactly **one** memory bus with everything else — no dedicated
DMA channel, no dedicated SDRAM port. This is deliberate (simple, and the bottleneck lies
elsewhere anyway, see S16.4), but it has a consequence for the area that we have to address
honestly in S16.5.

## S16.2 – What's inside the NPU (data path)

Inside, the NPU consists of four parts: a **register file** (the MMIO view), two
small **scratchpads** for activations `A` and weights `W`, the **MAC unit** on
the DSP blocks, and the **requantization unit** that brings the wide INT32 accumulator
back down to INT8 the TFLite-correct way.

```mermaid
flowchart LR
  subgraph REGS["MMIO registers (base 0x0200E000)"]
    CTRL["CTRL 0x00 start"]
    STAT["STATUS 0x04 busy/done"]
    NCH["NCHUNK 0x08 length/4"]
    NB["NBATCH 0x30 cells/start"]
    QP["M0 0x20 · RQSHIFT 0x2C<br/>BIAS 0x24 · OUT_ZP 0x28"]
  end
  subgraph SP["Scratchpads (4 INT8/word each)"]
    A["A pad 0x100<br/>activation patch"]
    W["W pad 0x200<br/>weights"]
  end
  MAC["MAC unit (DSP)<br/>1×MULT36×36 + 4×MULT9×9<br/>→ INT32 accumulator"]
  RQ["Requant (gemmlowp)<br/>(acc+bias)·M0, round,<br/>&gt;&gt;shift, +out_zp, sat INT8"]
  R["R pad 0x300<br/>INT8 batch results"]
  A --> MAC
  W --> MAC
  NCH --> MAC
  CTRL --> MAC
  MAC --> RQ
  QP --> RQ
  RQ --> R
  RQ --> STAT
  NB -.drives loop.-> MAC
```

**One call** (`npu_dot`/`npu_cell` in `npu.h`): the core writes the four-packed
INT8 values into `A` and `W`, sets `NCHUNK` (vector length/4), the quant parameters, and starts
via `CTRL`. The NPU accumulates `A·W` as INT32, requantizes, and signals `done` in
`STATUS`; the core reads the INT8 result (raw shift path via `RESULT 0x10`, full
TFLite path via `RESULT_RQ 0x1C`) and the raw accumulator (`ACC 0x14`). In **batch mode**
(`NBATCH>1`), a HW loop runs over several A patches against the same `W` and stores the
results in `R` — one start, one poll for an entire filter trace.

The requantization is exactly the TFLite/gemmlowp chain
`MultiplyByQuantizedMultiplier`: `SaturatingRoundingDoublingHighMul(acc+bias, M0)` followed
by `RoundingDivideByPOT(>>shift)`, plus output zero-point and saturation to `[-128,127]`.
It is **bit-exact** against the Python/numpy reference (87/87 vectors, fuzz green) — this
is the reason why a real TFLite model can run through at all without any deviation.

## S16.3 – The path from the TensorFlow model to the board

This is the real question. The path has six stations; stations 1–3 happen on the
PC (once per model), 4–6 on the board.

```mermaid
flowchart TB
  T1["① TensorFlow/Keras<br/>train model (float32)"]
  T2["② TFLite full-integer PTQ<br/>representative_dataset → model.tflite<br/>(INT8 weights + scale/zero_point per tensor)"]
  T3["③ extract quant parameters<br/>per layer: M0,shift from M=(S_in·S_w)/S_out;<br/>BIAS int32; OUT_ZP; weights 4-packed"]
  T4["④ write RISC-V orchestration<br/>im2col + loop over output cells,<br/>npu_cell()/npu_run_batch() from npu.h"]
  T5["⑤ build<br/>riscv-none-elf-gcc -march=rv32im …<br/>→ firmware (BRAM) or Linux binary"]
  T6["⑥ onto the board<br/>bare-metal @0x0200E000 OR<br/>Linux: mmap(/dev/mem)"]
  T1 --> T2 --> T3 --> T4 --> T5 --> T6
  T3 -. "today: gen_cnn.py produces the same<br/>parameters from synthetic weights" .-> T4
```

**① Train.** A perfectly ordinary Keras model, float32. The layers suited to the NPU are the
ones that boil down to an INT8 dot product: `Conv2D`, `DepthwiseConv2D`,
`Dense`. Pooling, ReLU, and Argmax are done by the core.

**② INT8 quantization (TFLite).** Post-training quantization with the full integer path:

```python
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep_data          # ~100 echte Eingaben
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8
conv.inference_output_type = tf.int8
open("model.tflite","wb").write(conv.convert())
```

After this, every tensor carries `(scale S, zero_point Z)`. The `representative_dataset` determines
the activation scales — it must supply real, representative inputs, otherwise the
model saturates on the board.

**③ Extract parameters** — the bridge to the NPU register map. Per Conv/FC layer:

- real multiplier `M = (S_in · S_w) / S_out`, decomposed into `M0` (int32 in `[2^30,2^31)`)
  and `shift` — exactly TFLite's `QuantizeMultiplier`. `M0` → register `M0 (0x20)`,
  `shift` → `RQSHIFT (0x2C)`.
- INT32 bias of the layer: `BIAS = round(bias_float / (S_in · S_w))` → `BIAS (0x24)`.
- output zero-point `Z_out` → `OUT_ZP (0x28)`.
- weights as INT8, four packed into one word (lane 0 = bits [7:0]) for the `W` pad.

> Exactly this extraction is what `gen_cnn.py`/`gen_mlp.py`/`gen_conv.py` already do today — only from
> **synthetic** weights instead of a real `.tflite`. The code path from station ④
> onward is identical; only the source of the numbers is swapped. This is the reason
> the co-simulation already anticipates the real model run bit-exact.

**④ Orchestration on the core.** For each output cell, one `A` patch (for Conv cut from the
feature map via `im2col`) against the filter weights `W`:

```c
#include "npu.h"
// eine Conv-Ausgabespur (ein Filter über alle Patches) im Batch:
npu_load_w(base, w_filter, len);                 // W einmal laden
npu_set_quant(base, m0, shift, bias, out_zp);    // Quant-Parameter der Schicht
npu_run_batch(base, patches, n_patches, len, out);  // ein Start, n Ergebnisse
// ReLU: entweder CFG-Bit (0x0C bit8) oder im Treiber gegen OUT_ZP klemmen
```

This is exactly the pattern from `cnn_test.c` (Conv→ReLU→MaxPool→Conv→ReLU→FC→Argmax).

**⑤ Build.** Variable×variable multiplication needs `rv32im` (the `__mulsi3` lesson from
Volume 3): `riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding …`. Don't forget the
`gp` initialization in startup (otherwise `.sdata` arrays read garbage — the expensively
learned lesson of the project).

**⑥ Onto the board.** Two ways:

- **Bare-metal:** `NPU_BASE = 0x0200E000` directly; firmware into BRAM (console deploy or
  SD), like any other boot firmware.
- **Under Linux:** make the peripheral visible via `mmap` and feed `npu.h` the mapped
  pointer:

```c
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

(Cleaner would be a small kernel driver module with `ioremap` — but `/dev/mem` suffices for
bring-up.)

## S16.4 – What is proven here — and what is not

Honesty over gloss:

| Station | Status |
|---|---|
| NPU HW in the SoC (MAC, requant, batch) | verified in simulation, synthesis 0 errors |
| Requant bit-exact against TFLite/numpy | ✅ 87/87 + fuzz |
| End-to-end co-sim MLP/Conv/full-CNN | ✅ bit-exact through the real core |
| `npu.h` driver | correct-by-construction from the register map |
| **Run on real hardware** | ✅ run on real hardware (NPU from MicroPython under Linux, bit-exact like the co-sim; examples 05–08 via NPU Studio, see [T7.10](T7-npu-studio-ide.md) / [KT46.5](KT46-micropython-npu.md)) |
| **real trained `.tflite` (Dense)** | ✅ real TensorFlow `.tflite` bit-exact through the core (5/5, `gen_tflm_real.py`, see S16.5) |
| **real trained `.tflite` (CNN)** | ✅ real TensorFlow CNN `.tflite` (Conv/MaxPool/Conv/FC) bit-exact through the core (5/5, `gen_tflm_cnn_real.py`, see S16.5) |

The whole toolchain **from the `.tflite` to the INT8 result** is thereby seamlessly
demonstrated: bit-exact in simulation, confirmed on the board — **and** with `.tflite` models
exported from real TensorFlow/Keras, both for a **Dense** network and for an entire
**CNN** (S16.5). No external ingredient remains open.

## S16.5 – The last ingredient: a real TensorFlow `.tflite`

Up to this point, quantization ran through a custom NumPy PTQ chain (bit-exact against the
TFLite integer rules). The honest remainder was: *sending a `.tflite` actually exported by
TensorFlow through the same NPU offload path.* That is exactly what this section closes.

**Installing TensorFlow (CPU only, isolated).** TensorFlow has its own Python version limits
and cannot be forced into the system-managed Python. Hence a separate `venv` with a
supported Python version (here 3.13); `tensorflow-cpu` suffices — no GPU/CUDA ballast.
To *produce* a `.tflite` you need the **full** TensorFlow (Keras + `TFLiteConverter`);
`tflite-runtime`/`ai-edge-litert` (the new "LiteRT") can only run models.

```bash
python3.13 -m venv ~/tf-venv
~/tf-venv/bin/python -m pip install --upgrade pip
~/tf-venv/bin/python -m pip install tensorflow-cpu
~/tf-venv/bin/python -c "import tensorflow as tf; print(tf.__version__, hasattr(tf.lite,'TFLiteConverter'))"
```

**The path from the `.tflite` to bit-exact core execution** (`gen_tflm_real.py`):

```mermaid
flowchart LR
  K["Keras net<br/>16 → 8 ReLU → 4"] -->|"train briefly"| T["TFLiteConverter<br/>Full-Integer INT8"]
  T -->|"model_real.tflite"| P["pull parameters<br/>weights · scales · zero-points"]
  P -->|"M = s_in·s_w/s_out → M0,shift"| H["tflm_data.h<br/>(same format)"]
  H -->|"npu_tflm.h → npu.h"| C["real pipeline core<br/>+ NPU in sim SoC"]
  T -.->|"TFLite interpreter"| G["cross-check<br/>bit-exact"]
  C --> G
```

`gen_tflm_real.py` trains a tiny Keras net, quantizes it fully to INT8 via
`TFLiteConverter`, pulls the weights, bias, scales, and zero-points from the `.tflite`,
computes per channel the effective multiplier `M = s_in·s_w/s_out` into
`(M0, shift)` (the same `frexp` convention as gemmlowp) and writes **exactly** the
`tflm_data.h` format from S16.3. A **cross-check** ensures that the custom
integer reference matches the real TFLite interpreter bit for bit — only then does
it proceed.

Then `run_tflm_real_cosim.sh` runs the same `.tflite` through the **real pipeline core**
in the sim SoC via `npu_fully_connected_int8()` (`npu_tflm.h`) and checks the packed output
bit-exact:

```
== 4/4  Simulation ==
---- TFLite-Micro-Offload-Co-Sim: INT8-FC 16 -> 8 ReLU -> 4 auf Kern+NPU ----
  ok    con_last = 0x05351db7  (input_offset-Faltung + per-channel Requant bit-genau)
==> ALLE TESTS BESTANDEN
```

And `run_tflm_real_fuzz.sh` repeats this with several freshly trained models:

```
== Echte-.tflite-Fuzz: 5 TensorFlow-Modelle durch Kern+NPU ==
  seed  1  OK
  seed  2  OK
  seed  3  OK
  seed  4  OK
  seed  5  OK
==> ALLE 5 ECHTEN .tflite-MODELLE BESTANDEN
```

**And not just a Dense net: an entire CNN.** `gen_tflm_cnn_real.py` trains with
TensorFlow the same tiny convolutional net as the capstone from
[T5](T5-npu-treiber-cosim.md) – `8×8×1 → Conv 2×2×4 +ReLU → MaxPool 2×2 → Conv 2×2×4 +ReLU → FC 16→4` –,
quantizes it fully to INT8 via `TFLiteConverter` and pulls the
**per-channel** parameters of both convolutions and the FC layer from the `.tflite`.
Then the net runs operator by operator over the NPU offload (`npu_conv_per_channel_int8()` + `npu_fully_connected_int8()`,
MaxPool/ReLU/Flatten/Argmax on the CPU) through the **real core** — again with a
cross-check against the TFLite interpreter across *all* layers:

```
== 4/4  Simulation ==
---- P4b-Capstone: INT8-CNN ueber TFLM-Offload-Operatoren auf Kern+NPU ----
  ok    con_last = 0x155d5cf1  (Conv/ReLU/Pool/Conv/ReLU/FC/Argmax bit-genau)
==> ALLE TESTS BESTANDEN
```

```
== Echte-CNN-.tflite-Fuzz: 5 TensorFlow-CNNs durch Kern+NPU ==
  seed  1  OK
  seed  2  OK
  seed  3  OK
  seed  4  OK
  seed  5  OK
==> ALLE 5 ECHTEN CNN-.tflite-MODELLE BESTANDEN
```

(The exact `con_last` value depends on the — randomly initialized — training; what matters
is that the core output and the TFLite interpreter match bit for bit, `run_tflm_cnn_real_cosim.sh`
and `run_tflm_cnn_real_fuzz.sh` respectively.)

The chain is thereby **seamless**: TensorFlow → `.tflite` → INT8 parameters → NPU offload →
real RISC-V core, bit-exact against the TFLite interpreter. The NPU is a bit-exact
replacement for the MAC-heavy part of a real TFLite-Micro kernel — not only in its
own computation, but against the original framework.

### Looking at it on the board: the monitor firmware

So that you can get your hands on the NPU on real hardware, there is a tiny monitor firmware
`npu_mon.c` (a serial command interpreter) on a minimal board top
`soc_npu_board` (core + UART + CLINT/PLIC + NPU, bitstream via `build_npu_mon.sh`). Over
the console (115200 baud) it understands two commands:

- `npu?` – reads out the NPU registers and prints them as parsable `[NPU] …` lines
  (STATUS, NCHUNK, CFG, ACC, RESULT, M0, BIAS, OUT_ZP, RQSHIFT, NBATCH);
- `npu!` – computes a known dot product `A=[1,2,3,4]·W=[1,1,1,1]` and expects
  `acc=10, RESULT=10` – a one-line proof that the MMIO path to the DSP MAC on the
  silicon really works.

The **NPU Studio** IDE (`kern_mit_neuraler_CPU/npu_studio/`) sends exactly these commands
from its "NPU info" tab and mirrors the `[NPU]` responses live — turning "the NPU
is in the bitstream" into a visible "the NPU is computing".

## S16.6 – Two honest catches

**(a) Speed: the NPU is not the bottleneck.** A profiling counter on the
full CNN shows: the NPU MMIO transactions are only ~12–20 % of the cycles, the polling
negligible — **~84 % of the time is spent in CPU orchestration** (`im2col`, copying patches,
pooling, Argmax). For small layers the inference is **orchestration-bound**,
not compute-bound. A DMA channel would barely help; the real next HW lever would be an
**`im2col` address generator** that reads the patches directly from the feature map, instead of
the core reshuffling them word by word. (This is exactly why [S15](S15-pipeline-kern-fmax.md)'s
forwarding — faster scalar glue logic — is relevant to the NPU at all.)

**(b) Area: the NPU and the forwarding core don't fit together.** The full Linux SoC *with*
an integrated NPU **and** the forwarding pipeline core from S15 **does not place** — the
GW2AR-18 then sits at **LUT4 93 %, RAM16SDP4 83 %**, and the dTLB distributed memory finds
no legal place. For a board build you have to choose:

- **NPU + interlock core** (without forwarding): more free area, higher peak clock — the
  obvious route if the NPU is to go onto the board.
- **Forwarding core without NPU:** maximum scalar throughput, but no accelerator.
- Or slim down the SoC (drop HDMI/Ethernet/Coproc) until both fit.

> 🏁 **Lesson.** The NPU shows that a tiny DSP MAC block can carry a quantized TFLite
> inference — the quantization math is bit-exact, the driver is in place.
> But "getting a model onto the board" is 80 % **orchestration** and, to a
> tangible extent, **area budget**, not MAC throughput. The honest conclusion: a good
> *building block* whose next step is not a bigger multiplier, but
> address generation in hardware — and a deliberate decision about what else gets to
> share the chip with it.
