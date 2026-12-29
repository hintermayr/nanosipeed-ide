# T6 – Step by Step: the Model onto the Board

All building blocks are ready: a trained model ([T1](T1-modell-erstellen.md)),
INT8 quantization ([T2](T2-tflite-int8-quantisierung.md)), the processor
([T3](T3-prozessor-architektur.md)), the NPU hardware ([T4](T4-npu-hardware.md)) and the
driver ([T5](T5-npu-treiber-cosim.md)). Now we assemble them into **the** workflow
that turns a Keras model into a glowing digit recognizer on the Tang Nano 20K
– once comfortably with the IDE from [T7](T7-npu-studio-ide.md), once "by hand"
bare-metal, so that it is clear what the IDE actually does.

## T6.1 – The Six Stations at a Glance

```mermaid
flowchart TB
  S1["① Train (PC)<br/>Keras float32 -> mnist_cnn.keras"]
  S2["② Quantize (PC)<br/>TFLite full-integer -> model_int8.tflite"]
  S3["③ Pull parameters (PC)<br/>per layer M0/shift/bias/zp + packed weights -> *_data.h"]
  S4["④ Orchestration (PC)<br/>C with npu.h: im2col + layer loop"]
  S5["⑤ Build (PC)<br/>riscv-none-elf-gcc -> firmware.hex / .fs bitstream"]
  S6["⑥ Onto the board<br/>flash + console + npu monitor"]
  S1 --> S2 --> S3 --> S4 --> S5 --> S6
```

Stations ①–⑤ happen on the PC (once per model), ⑥ on the board. We go through each.

## T6.2 – ① Training

Nothing new – exactly the model from [T1](T1-modell-erstellen.md):

```python
model = build_mnist_cnn()           # Conv(4)→Conv(8)→Flatten→Dense(10)
model.fit(x_train, y_train, epochs=5, validation_data=(x_test, y_test))
model.save("mnist_cnn.keras")
```

In the IDE this is the **"Train model"** button in the *Model* tab.

## T6.3 – ② Quantization

The post-training quantization from [T2](T2-tflite-int8-quantisierung.md):

```python
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep_data            # ~100–200 echte Bilder
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8
conv.inference_output_type = tf.int8
open("mnist_cnn_int8.tflite", "wb").write(conv.convert())
```

**Trap:** The `representative_dataset` must supply *real* images. Feed it noise and
TFLite estimates the activation scales wrong, and the model saturates on the board. In the
IDE the **"→ Quantize to INT8"** button handles this.

## T6.4 – ③ Extracting the Quant Parameters (the Bridge to Hardware)

Now we translate the `.tflite` into what the NPU registers expect. Per conv/FC layer:

| From the `.tflite` | Calculation | NPU register |
|---|---|---|
| `S_in, S_w, S_out` | `M = (S_in·S_w)/S_out` → `quantize_multiplier(M)` | `M0 (0x20)`, `RQSHIFT (0x2C)` |
| `bias_float` | `BIAS = round(bias_float/(S_in·S_w))` | `BIAS (0x24)` |
| `Z_out` | directly | `OUT_ZP (0x28)` |
| weights INT8 | pack 4 lanes little-endian each | `W` scratchpad `(0x200)` |

This is done by `quantize.py` from [T7](T7-npu-studio-ide.md), which writes a C header:

```c
// mnist_data.h  (generiert)
static const int8_t  L0_w[] = { ... };      // Conv0-Gewichte, 4-gepackt
static const int32_t L0_bias[] = { ... };
static const int32_t L0_m0[]   = { ... };   // je Ausgabekanal
static const int8_t  L0_shift[]= { ... };
static const int32_t OUT_ZP = -12;
// ... L1, L2 ...
```

> 🔎 This very extraction is already anticipated by the co-simulation from [T5](T5-npu-treiber-cosim.md)
> – only from synthetic rather than real weights. The code path from ④ on is **identical**;
> only the source of the numbers is swapped. That is why the path is already proven bit-exact
> before a single real `.tflite` has ever been loaded.

## T6.5 – ④ Writing the Orchestration

The CPU builds the whole inference out of NPU cells. For MNIST: Conv→ReLU→Conv→ReLU→Flatten→FC→Argmax.
With the `fast-path` functions from [T5](T5-npu-treiber-cosim.md):

```c
#include "npu.h"
#include "mnist_data.h"

// eine Conv-Ausgabespur (ein Filter über alle im2col-Patches):
npu_load_w(base, L0_w + k*LEN, LEN);                 // Filter k einmal laden
npu_set_quant(base, L0_m0[k], L0_shift[k], L0_bias[k], OUT_ZP);
for (int p = 0; p < N_PATCHES; p++) {
    im2col(feature_map, p, patch);                   // Fenster schneiden (CPU)
    out[k][p] = npu_run_a(base, patch, LEN);         // Punktprodukt + Requant (NPU)
}
// danach: ReLU (CFG-Bit oder gegen OUT_ZP klemmen), MaxPool, nächste Conv, FC, Argmax
```

This is exactly the pattern from `cnn_test.c` ([KT1](KT1-code-npu-material.md)). In the IDE
the *Model* tab supplies a ready-made orchestration skeleton; by hand one writes it
once per network topology.

## T6.6 – ⑤ Building

Variable×variable multiplication needs `rv32im` (the `__mulsi3` lesson from Volume 3):

```bash
riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 -I. crt0.S mnist_infer.c -o infer.elf
riscv-none-elf-objcopy -O binary infer.elf infer.bin
python3 bin2hex.py infer.bin firmware.hex
```

> ⚠️ **The most expensive lesson learned:** In the startup (`crt0.S`) **initialize `gp`**, otherwise
> `.sdata` arrays read garbage. Exactly this bug once corrupted half the CNN co-sim.

The bitstream is produced as described in [T3](T3-prozessor-architektur.md); for the
monitor board `build_npu_mon.sh` delivers everything in one go (firmware into the BRAM, then
yosys→nextpnr→gowin_pack → `soc_npu_board.fs`).

## T6.7 – ⑥ Onto the Board: Two Ways

### Way A – bare-metal (the monitor board)

The firmware runs directly, `NPU_BASE = 0x0200E000`. Flash with openFPGALoader:

```bash
openFPGALoader -b tangnano20k soc_npu_board.fs        # flüchtig (SRAM)
openFPGALoader -b tangnano20k -f soc_npu_board.fs     # dauerhaft (SPI-Flash)
```

### Way B – under Linux (`/dev/mem`)

If Linux runs on the SoC, one makes the NPU visible via `mmap`:

```c
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

(A cleaner way would be a kernel module with `ioremap`; `/dev/mem` suffices for bring-up.) For large
models one loads `IMAGE`/`BOARD.DTB` via the serial SD writer directly onto the card in the
board (see Volume 3) – no card swap needed.

## T6.8 – Looking at the Silicon: the NPU Monitor

So that one can **touch** the NPU on real hardware, there is the monitor firmware
`npu_mon.c` – a serial command interpreter (115200 baud) on the minimal board top
`soc_npu_board`:

```
npu?            # liest alle NPU-Register, gibt sie als [NPU] …-Zeilen aus
npu!            # Selbsttest: A=[1,2,3,4]·W=[1,1,1,1], erwartet acc=10, RESULT=10
help            # Kommandoliste
```

`npu!` is the **one-line proof** that the MMIO path to the DSP-MAC actually computes on the
silicon:

```
> npu!
[NPU] start A=[1,2,3,4] W=[1,1,1,1] NCHUNK=1
[NPU] STATUS=0x2 (done)
[NPU] ACC=10  RESULT=10   -> PASS
```

The IDE **NPU Studio** ([T7](T7-npu-studio-ide.md)) sends exactly these commands from its
*NPU Info* tab and mirrors the `[NPU]` responses live – "the NPU is in the bitstream" becomes
a visible "the NPU computes".

## T6.9 – What Is Proven – and What Is Still Outstanding

Honesty rather than gloss:

| Station | Status |
|---|---|
| NPU HW in the SoC (MAC, requant, batch) | verified in simulation, synthesis 0 errors |
| requant bit-exact against TFLite/numpy | ✅ 87/87 + fuzz |
| end-to-end co-sim MLP/Conv/full-CNN | ✅ bit-exact through the real core |
| `npu.h` driver | correct-by-construction from the register map |
| monitor board `soc_npu_board` | ✅ synthesized, fits (~48 % LUT), ~35.7 MHz |
| **real trained `.tflite`** | ✅ Dense net ([S16.5](S16-npu-tflite-board.md), `gen_tflm_real.py`, 5/5) **and** whole CNN (Conv/MaxPool/Conv/FC, `gen_tflm_cnn_real.py`, 5/5) bit-exact through the core |
| **run on real hardware** | ✅ run on the Tang Nano – NPU from MicroPython, bit-exact like the co-sim |

The whole tool chain **from the `.tflite` to the INT8 result** is thus proven bit-exact
in simulation – **and confirmed on real hardware**: MicroPython talks to the NPU
both bare-metal and under its own Linux kernel (via `/dev/mem`), and the results
agree with the simulation (see [T7.10](T7-npu-studio-ide.md)). Since
[S16.5](S16-npu-tflite-board.md) the last external ingredient is also redeemed: both a
TensorFlow-trained, fully INT8-quantized Dense `.tflite` (`gen_tflm_real.py`, 5/5) and
a whole TF **CNN** `.tflite` (Conv/MaxPool/Conv/FC, `gen_tflm_cnn_real.py`, 5/5) run
bit-exact through the core. The `npu!` monitor
was the smallest first step in that, turning simulation into silicon.

## T6.10 – Loading Firmware/Kernel via Serial → SD

A large model or a Linux kernel does not fit into the BRAM – it goes onto the SD card. Instead
of constantly taking the card out of the board, a serial writer pushes the files onto the card
**with the board running**:

```bash
# Board-seitig läuft sdwrite.fs (ein kleiner SD-Schreib-Dienst über UART)
python3 sdput.py IMAGE   /pfad/zum/kernel     # Kernel-Image schreiben
python3 sdput.py BOARD.DTB /pfad/zum/board.dtb  # Device-Tree schreiben
```

Important (a lesson learned the hard way): The console baud rate is `sysclk/27`, and for high
rates (e.g. 1.25 MBaud) it needs `pyserial` rather than simple terminal tricks. The
`timebase` in the device tree must **exactly** match the CPU clock frequency, otherwise the
kernel's timekeeping goes wrong.

## T6.11 – Troubleshooting on the Board

What to do when nothing/nonsense happens on the board? A checklist, from "nothing at all" to
"almost right":

| Symptom | probable cause | check |
|---|---|---|
| console silent | wrong baud rate | 115200 on the monitor board (27 MHz) |
| `npu!` → ERROR | NPU not in the bitstream | flashed the right `.fs`? (`soc_npu_board`) |
| result completely wrong | `gp` not set | [KT14](KT14-crt0-linker-baremetal.md) |
| result almost right | preprocessing ≠ training | check `/255`, zero-point, shape |
| sporadically wrong | `done` bit read too early | check the poll loop |
| model saturates | bad `rep_dataset` | [T2.14](T2-tflite-int8-quantisierung.md) |

The first step on unknown hardware is **always** `npu!` (T6.8): does the MMIO path
to the DSP compute at all? Only once `acc=10` comes back is it worth troubleshooting the model.

## T6.12 – SRAM vs. Flash Deploy

`openFPGALoader` knows two targets:

- **SRAM** (`openFPGALoader -b tangnano20k x.fs`): loads the bitstream transiently – at the next
  power-off it is gone. Ideal for development (fast, no flash wear).
- **Flash** (`-f`): writes into the SPI flash – the board starts with this design even after
  power-cycling. For the "finished" installation.

For the NPU demo one develops in SRAM (fast rounds with `npu_mon`) and only burns the
final design into flash.

> 🦣 **The lesson of this chapter.** "Getting a model onto the board" is a chain of six
> sober stations – train, quantize, pull parameters, orchestrate, build,
> flash. None of them is magic, each is traceable, and the trickiest part is not
> the NPU but the clean translation of the quant parameters and the honest bookkeeping
> of what is proven and what is still waiting for the board.
