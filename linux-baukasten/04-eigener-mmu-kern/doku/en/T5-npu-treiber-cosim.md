# T5 – The Driver and the Co-Simulation

The NPU hardware from [T4](T4-npu-hardware.md) can compute a dot product and
requantize – but someone has to **feed** it: fill the scratchpads, set registers,
start it, poll it, fetch the result. That is the driver. And before we bring anything onto the
board, we prove with **co-simulation** that the chain *C driver → real RISC-V core →
NPU hardware* delivers bit-exactly the same thing as TensorFlow Lite. This chapter shows both.

## T5.1 – The driver `npu.h`

`npu.h` is a portable C driver. The same file works **bare-metal** (base =
`0x0200E000` directly) and **under Linux** (base = a pointer mapped via `mmap(/dev/mem)`).
The register offsets are byte addresses (= word address from [T4](T4-npu-hardware.md) × 4):

```c
#define NPU_BASE      0x0200E000u
#define NPU_CTRL      0x00u   // W: bit0 = start
#define NPU_STATUS    0x04u   // R: bit0 busy, bit1 done
#define NPU_NCHUNK    0x08u   // RW: Vektorlänge = NCHUNK*4
#define NPU_IRQACK    0x18u   // W: löscht done/irq
#define NPU_RESULT_RQ 0x1Cu   // R: INT8 aus TFLite-Requant
#define NPU_M0   0x20u  #define NPU_BIAS 0x24u
#define NPU_OUT_ZP 0x28u  #define NPU_RQSHIFT 0x2Cu
#define NPU_A    0x100u  #define NPU_W 0x200u  #define NPU_R 0x300u
```

### Packing four INT8 into one word

Each scratchpad word holds 4 INT8 (the 4 MAC lanes). The packing – **little-endian**, lane 0
in the lowest 8 bits – must match the hardware exactly:

```c
static inline uint32_t npu_pack4(const int8_t *p) {
    return ((uint32_t)(uint8_t)p[0])       | ((uint32_t)(uint8_t)p[1] << 8)
         | ((uint32_t)(uint8_t)p[2] << 16) | ((uint32_t)(uint8_t)p[3] << 24);
}
```

### A complete cell: `npu_cell`

This is the central function – one dot product plus full TFLite requantization, exactly
the mathematics from [T2](T2-tflite-int8-quantisierung.md):

```c
static inline int8_t npu_cell(uintptr_t base, const int8_t *a, const int8_t *w,
                              int len, int32_t m0, int shift, int32_t bias, int out_zp) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++) {                       // Scratchpads füllen
        *npu_reg(base, NPU_A + c*4) = npu_pack4(a + c*4);
        *npu_reg(base, NPU_W + c*4) = npu_pack4(w + c*4);
    }
    *npu_reg(base, NPU_NCHUNK)  = nch;                    // Vektorlänge
    *npu_reg(base, NPU_M0)      = m0;    *npu_reg(base, NPU_BIAS)    = bias;
    *npu_reg(base, NPU_OUT_ZP)  = out_zp;*npu_reg(base, NPU_RQSHIFT) = shift;
    *npu_reg(base, NPU_CTRL)    = 1u;                     // start
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }      // auf done pollen
    int8_t q = (int8_t)(*npu_reg(base, NPU_RESULT_RQ) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;                      // quittieren
    return q;
}
```

The `m0`/`shift`/`bias`/`out_zp` are exactly the requantization parameters that TFLite computed
in [T2](T2-tflite-int8-quantisierung.md).

### The "fast path": write the constant parts only once

In a convolution layer, the **weights and quantization parameters are constant** per output
channel – only the `im2col` patch `a` changes per output pixel. That is why the driver separates
the loading:

```c
npu_load_w(base, w, len);                  // 1× pro Kanal: Gewichte + NCHUNK
npu_set_quant(base, m0, shift, bias, zp);  // 1× pro Kanal: Requant-Parameter
for (each output pixel)
    out[p] = npu_run_a(base, patch[p], len); // je Pixel nur: A + start + poll + Ergebnis
```

This halves the MMIO transactions per cell – and is **bit-identical** to repeated
`npu_cell`, because the NPU registers keep their value between two `start`s.

## T5.2 – Orchestrating a whole layer

The NPU computes *one cell*. A **layer** is assembled from it by the CPU.

**Fully-connected** (`M` outputs, vector length `N`): one `npu_cell` per output neuron.

```c
for (int o = 0; o < M; o++)
    y[o] = npu_cell(base, x, W + o*N, N, m0[o], shift[o], bias[o], out_zp);
```

**Convolution** via `im2col`: each output pixel arises from a dot product between the
filter and a window cut out of the image. The CPU cuts the window (`im2col`),
the NPU computes the dot product:

```mermaid
flowchart LR
  IMG["Input feature map"] -->|"im2col: cut window"| PATCH["Patch vector a"]
  W["Filter weights w"] --> CELL
  PATCH --> CELL["npu_cell / npu_run_a"]
  CELL --> OUT["one output pixel (INT8)"]
  OUT -.repeat per pixel.-> IMG
```

Exactly this orchestration – FC, Conv, ReLU, MaxPool, Argmax – is assembled into a whole network
by the co-sim programs `mlp_test.c`, `conv_test.c` and `cnn_test.c` (see
[KT1](KT1-code-npu-material.md)).

## T5.3 – Co-simulation: proving the whole stack

A driver that is correct "in theory" is not enough. **Co-simulation** shoots the same
numbers through two worlds and demands exact equality:

```mermaid
flowchart TB
  GEN["① gen_*.py<br/>fixed INT8 net + quant params<br/>→ numpy reference output + *_data.h"]
  CC["② riscv-none-elf-gcc<br/>crt0.S + *_test.c (uses npu.h)<br/>→ firmware.hex"]
  SIM["③ iverilog<br/>real pipeline core + L1 + CLINT/PLIC + NPU<br/>(soc_pipe_top + npu_*.v)"]
  RUN["④ vvp: firmware runs in the sim SoC<br/>CPU orchestrates, NPU computes"]
  CMP{"Output == numpy reference?"}
  GEN --> CC --> SIM --> RUN --> CMP
  CMP -->|yes| OK["✅ bit-exact"]
  CMP -->|no| FAIL["❌ localize the error"]
```

This is not a hardware stub: it runs the **real** RISC-V core from
[T3](T3-prozessor-architektur.md), which executes the **real** `npu.h` and drives the **real**
NPU logic from [T4](T4-npu-hardware.md). The Verilog build shows it (abridged):

```bash
# C fürs Board-ISA bauen
riscv-none-elf-gcc -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 crt0.S mlp_test.c -o mlp_test.elf
objcopy -O binary mlp_test.elf mlp_test.bin && bin2hex.py mlp_test.bin mlp_test.hex

# Sim-SoC aus echten Quellen + NPU
iverilog -g2012 -o cosim.vvp \
    soc_pipe_top.v rv32ima_mmu_pipe.v soc_pipe_busadapter.v sdram_stub.v \
    clint.v plic.v l1cache.v \
    npu_mac.v npu_requant.v npu_mmio.v npu_soc.v tb_soc_mlp.v
vvp cosim.vvp     # druckt PASS, wenn Ausgabe == numpy
```

## T5.4 – Fuzzing: not one network, but hundreds

A single passing network might be luck. The `run_*_fuzz.sh` scripts keep rolling fresh
random networks (random weights, inputs, quantization parameters), generate the
numpy reference for each, and chase everything through the co-simulation. Verified results:

| Network | Co-sim program | Fuzz runs |
|---|---|---|
| 2-layer MLP (8→4 ReLU→2) | `mlp_test.c` | **60/60** green |
| Multichannel 2D conv (im2col) | `conv_test.c` | **20/20** green |
| Whole CNN (Conv→ReLU→Pool→Conv→ReLU→FC→Argmax) | `cnn_test.c` | **8/8** green |

Every single run demands **bit-exact** equality with the numpy/TFLite reference – across
the whole chain, not just in the requantization block. That is the real promise of this volume,
redeemed in simulation.

## T5.5 – What profiling teaches (and what it does not)

With a working co-simulation it becomes possible to **measure** where the time goes. The result
was the most important architectural insight of the project:

```mermaid
pie showData
  title Time share in the small CNN
  "CPU: im2col + orchestration" : 84
  "NPU-MMIO (644 transactions)" : 12
  "Polling" : 4
```

- **Only ~12 %** of the time is spent in the NPU MMIO; the polling is negligible.
- **~84 %** goes into CPU-side `im2col` and orchestration.
- The **fast path** from T5.1 (hoisting the constant registers) brought **−19 %** – a real,
  free win.
- The HW **batch mode** brought a measured **~0 %** – because the MMIO is not the bottleneck.

**Conclusion, honestly:** for small layers the architecture is
*orchestration-bound*, not compute-bound. A DMA controller is **not** worth it; the
real lever would be hardware address generation for `im2col`. This insight is worth more
than another DSP – it tells you *where* the next building block belongs.

## T5.6 – A whole layer in C (complete)

So that the orchestration does not stay abstract – a complete fully-connected layer,
exactly as it appears in `mlp_test.c`:

```c
#include "npu.h"

// FC-Schicht: M Ausgänge, je ein Punktprodukt über N Eingänge.
// W[o*N .. o*N+N-1] = Gewichte von Ausgang o;  m0[]/shift[]/bias[] je Ausgang.
void fc_layer(uintptr_t base, const int8_t *x, int N,
              const int8_t *W, const int32_t *m0, const int8_t *shift,
              const int32_t *bias, int out_zp, int M, int8_t *y) {
    for (int o = 0; o < M; o++)
        y[o] = npu_cell(base, x, W + o*N, N,
                        m0[o], shift[o], bias[o], out_zp);
}

// Argmax über die Logits (die CPU-Arbeit nach der letzten Schicht):
int argmax(const int8_t *y, int M) {
    int best = 0;
    for (int i = 1; i < M; i++) if (y[i] > y[best]) best = i;
    return best;
}
```

And a convolution layer with `im2col` (abridged, the heart of `conv_test.c`):

```c
void conv_layer(uintptr_t base, const int8_t *in, int H, int W, int Cin,
                const int8_t *filt, int K, int Cout, /* quant-params... */ int8_t *out) {
    int Ho = (H-K)+1, Wo = (W-K)+1;          // valid, stride 1
    int len = K*K*Cin;
    int8_t patch[256];
    for (int c = 0; c < Cout; c++) {
        npu_load_w(base, filt + c*len, len);          // Filter c einmal laden
        npu_set_quant(base, m0[c], shift[c], bias[c], out_zp);
        for (int oy = 0; oy < Ho; oy++)
          for (int ox = 0; ox < Wo; ox++) {
            im2col(in, H, W, Cin, oy, ox, K, patch);  // Fenster → patch (CPU)
            out[(c*Ho+oy)*Wo+ox] = npu_run_a(base, patch, len); // NPU
          }
    }
}
```

Here you see the division of labor in its purest form: `im2col` (CPU) cuts, `npu_run_a` (NPU)
computes. The `for` loops are the ~84 % from T5.5 – and at the same time the place where a
hardware `im2col` generator ([KT10](KT10-ausblick-echte-npus.md)) would hook in.

## T5.7 – The three verification levels at a glance

The project checks at three levels, from fast+narrow to slow+broad:

```mermaid
flowchart TB
  U["① Unit benches (iverilog)<br/>per module, seconds<br/>tb_npu_mac/requant/mmio/soc"]
  C["② End-to-end co-sim<br/>real core + NPU, one net<br/>against numpy, seconds"]
  F["③ Fuzzing<br/>hundreds of random nets<br/>minutes"]
  U --> C --> F
```

Each level catches different bugs: the unit benches catch logic errors within a module, the
co-sim catches the seam errors (driver, offsets, byte order), the fuzzing catches the rare edge
cases (overflow, extreme quantization parameters). Only when all three are green is a change
considered safe. This layering is standard in real chip projects – here in miniature.

## T5.8 – Bare-metal and Linux from a single driver file

A detail that makes `npu.h` elegant: the **same** file serves both worlds. The only
difference is where the base address comes from:

```c
// bare-metal: feste MMIO-Adresse
uintptr_t base = 0x0200E000u;

// Linux: Peripherie per mmap sichtbar machen
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
// danach identisch:
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

Because the driver works only with `base`-relative accesses (`npu_reg(base, off)`), it is
independent of the addressing path. The co-simulation tests the bare-metal path; the Linux path
(`/dev/mem`) is the same code with a different `base`.

> 🦣 **The lesson of this chapter.** An accelerator is only as good as its driver and only as
> credible as its test. `npu.h` feeds the NPU minimally and bit-identically; the
> co-simulation proves, with a real core, a real driver and real hardware logic, the
> equality with TensorFlow Lite – a hundred times over via fuzzing. And the profiling tells
> us mercilessly that the next advance comes not from the arithmetic unit, but from the
> data transport.
