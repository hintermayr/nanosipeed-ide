# KT28 – Frequently Asked Questions (FAQ)

To close, the questions that keep coming up while reading – answered briefly and honestly,
with a reference to the chapter that goes into depth.

## Fundamentals

**Is this a "neural CPU"?**
No. It is a small **INT8 MMIO accelerator** that computes *one dot product*. The
layer orchestration is done by the ordinary RISC-V CPU. The honest scope runs through the
whole volume ([T4](T4-npu-hardware.md), [KT20](KT20-projektgeschichte.md)).

**Does TensorFlow really run on it?**
TensorFlow trains on the PC. What goes onto the board is the **INT8-quantized** network, whose
dot products are computed bit-exactly like TensorFlow Lite ([T2](T2-tflite-int8-quantisierung.md),
[T5](T5-npu-treiber-cosim.md)). TensorFlow itself does not run on the FPGA.

**Has this already run on real hardware?**
Yes. The NPU logic is proven **bit-exact in simulation** **and confirmed on the Tang Nano**:
MicroPython talks to the NPU both bare-metal and under our own Linux kernel (via
`/dev/mem`), and the results match the co-sim ([T7.10](T7-npu-studio-ide.md)).
A `.tflite` trained with TensorFlow and fully INT8-quantized now runs bit-exactly
through the real core ([S16.5](S16-npu-tflite-board.md) – dense network, 5/5) – and likewise a
real TF **CNN** `.tflite` (Conv/MaxPool/Conv/FC) over the same offload path
(`gen_tflm_cnn_real.py`, 5/5). Both come from real TensorFlow; a synthetic
placeholder is no longer needed anywhere.

## Technology

**Why INT8 and not float?**
4× smaller, DSP multiplier tiny, networks robust against the rounding – and an FPGA has no
cheap floating-point unit ([T0.6](T0-einfuehrung-tensorflow.md), [KT6](KT6-dsp-bloecke-gw2ar.md)).

**Why only ReLU, no sigmoid?**
ReLU is `max(0,x)` – a comparison, free in INT8. Sigmoid/tanh would need lookup tables
([T0.9](T0-einfuehrung-tensorflow.md)).

**Why does the CPU do the `im2col` and not the NPU?**
The NPU computes dot products; `im2col` is address arithmetic/copying. That is precisely the
measured bottleneck (~84 %) – the next sensible HW step would be an
`im2col` address generator ([T5.5](T5-npu-treiber-cosim.md), [KT10](KT10-ausblick-echte-npus.md)).

**Does a DMA controller help?**
No, measured hardly at all – the bottleneck is not the bus, but the CPU orchestration
([T5.5](T5-npu-treiber-cosim.md), [KT17](KT17-soc-speicherbus.md)).

**Why doesn't the NPU fit together with the forwarding core?**
Both together blow the FPGA capacity (LUT4 93 %). For a board design with the NPU, take the
interlock core or slim down the SoC ([T4.6](T4-npu-hardware.md)).

**What is the most common bug?**
An unset global pointer (`gp`) – `const` arrays then read garbage. Symptom:
complete nonsense, even though the logic is correct ([KT14](KT14-crt0-linker-baremetal.md),
[KT16](KT16-fehlersuche-bitgenau.md)).

## Practice

**Which `-march` option do I need?**
At least `rv32im` (the `m` for multiply!), for the board with CSR `rv32ima_zicsr`. Without `m`,
`__mulsi3` is missing ([KT14.5](KT14-crt0-linker-baremetal.md)).

**What baud rate does the console have?**
On the monitor board (27 MHz) **115200**; on the large SoC `sysclk/27`
([KT26](KT26-serielle-konsole-deploy.md)).

**How do I check on the board whether the NPU is alive?**
`npu!` in the monitor – expects `acc=10, RESULT=10` for `A=[1,2,3,4]·W=[1,1,1,1]`
([T6.8](T6-modell-aufs-board.md)).

**Can I load my own models?**
Yes – as long as they are small, Conv/Dense-based and ReLU-only. Keyword spotting is a
realistic second example ([KT25](KT25-zweites-modell-keyword.md)).

**How large may a model be?**
The weights should fit on-chip; one cell must fit into `DEPTH=64` scratchpad words
(256 INT8), otherwise split it into several calls ([KT19.5](KT19-rechenuebungen-teil2.md)).

**How fast is one inference?**
For the mini CNN ~4 ms at ~35.7 MHz (~230/s) – plenty for edge demos
([KT19.7](KT19-rechenuebungen-teil2.md)).

## Learning more

**Where do I start if I'm new to ML?**
[T0](T0-einfuehrung-tensorflow.md) (neuron, network, training) → [T1](T1-modell-erstellen.md)
(build it yourself) → [KT2](KT2-backpropagation-herleitung.md) (the mathematics behind it).

**Where do I start if I'm new to hardware?**
[T3](T3-prozessor-architektur.md) (processor + FPGA basics) →
[KT27](KT27-zahlensysteme-bits.md)/[KT5](KT5-festkomma-arithmetik.md) (bits/fixed-point) →
[T4](T4-npu-hardware.md) (the NPU).

**Where does it go after this volume?**
[KT10](KT10-ausblick-echte-npus.md): systolic arrays, HW `im2col`, QAT – the path to
larger accelerators, without losing transparency.

> 🦣 **The lesson of this appendix.** Most questions come down to the same thing: honest
> scope (a dot-product accelerator), deliberate decisions (INT8, ReLU, one bus) and
> measured rather than guessed priorities (im2col before more MACs). Whoever internalizes this has
> understood the volume – and can carry it forward into their own projects. 🦣
