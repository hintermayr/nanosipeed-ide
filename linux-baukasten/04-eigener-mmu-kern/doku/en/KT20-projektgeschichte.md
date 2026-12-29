# KT20 – Project History and Design Decisions

This closing appendix tells *how* the NPU came to be – which decisions were made,
which wrong turns proved instructive, and why the result looks the way it
looks. Technology history in miniature, as a guide for your own projects.

## KT20.1 – The starting point

At the beginning there was a working, self-built Linux processor (volumes 1–3): an
RV32IMA core with MMU, SoC, peripherals, L1 cache, SDRAM across two clock domains. The question:
*Can this tiny computer also do "AI"?* Not as a buzzword, but concretely: run a
quantized TensorFlow Lite network, with hardware acceleration.

**First decision – an honest scope.** No "neural CPU", no marketing. The goal
was deliberately set small: an **INT8 DSP accelerator** that computes *one dot product* –
the hot core of every conv/FC layer. The layer orchestration stays with the CPU. This
sober scope runs through the entire volume.

## KT20.2 – The order of the building blocks

The project grew in clear stages, each verified before the next began:

```mermaid
flowchart TB
  P0["P0: MAC (dot product → INT32)"] --> P1["P1: MMIO shell + scratchpads"]
  P1 --> P2["P2: SoC integration @0x0200E"]
  P2 --> P3["P3: driver npu.h + CPU/NPU co-sim"]
  P3 --> P4a["P4a: TFLite/gemmlowp requant (bit-exact 87/87)"]
  P4a --> P4b["P4a+: multi-layer MLP co-sim (fuzz 60/60)"]
  P4b --> P4c["P4a++: conv via im2col (fuzz 20/20)"]
  P4c --> P4d["P4a+++: whole CNN (fuzz 8/8)"]
  P4d --> OPT["Opt: fast-path (−19%), batch mode, profiling"]
```

**Decision – bottom-up with verification.** First the MAC in isolation (its own bench), then the
MMIO shell, then the integration. Each stage had its test before the next was placed on top.
This prevented errors from hiding across several layers – exactly the discipline from
[KT16](KT16-fehlersuche-bitgenau.md).

## KT20.3 – The formative wrong turns

More instructive than the successes were the dead ends:

- **The `gp` bug** ([KT14](KT14-crt0-linker-baremetal.md)): days of "impossible" nonsense, until it
  became clear that an uninitialized global pointer let `const` arrays read into the void. Lesson:
  with bare metal, suspect the runtime environment first.
- **The batch mode** ([T4.8](T4-npu-hardware.md)): cleanly built, an HW loop over patches –
  and measured **~0 %** gain. Because the bottleneck was elsewhere. Lesson: **measure first, then
  optimize**. The batch mode is in the volume anyway, because the wrong turn itself is the lesson.
- **NPU + forwarding core** ([T4.6](T4-npu-hardware.md)): the two together will not place
  (LUT4 93 %). A capacity question, not a logic one. Lesson: area is a real resource that
  you have to decide about just as consciously as about clock.

## KT20.4 – The most important measurement

The profiling ([T5.5](T5-npu-treiber-cosim.md), [KT13](KT13-cosim-testbench-innen.md)) found:
~12 % NPU MMIO, ~84 % CPU `im2col`/orchestration. **This turned the whole project direction
around:** no longer more MACs, not DMA – the next sensible building block is a
hardware `im2col` address generator. This one number was worth more than any throughput estimate
made beforehand. Decision: **the architecture follows the measurement**, not the intuition.

## KT20.5 – What was deliberately *not* built

| Left out | Why |
|---|---|
| DMA controller | the bottleneck is not the bus, but `im2col` (measurement) |
| floating-point path | does not fit into INT8 hardware; TFLite full-integer suffices |
| larger MAC array | only helps once the data transport is solved |
| dedicated SDRAM port for the NPU | models fit on-chip; one master suffices |
| sigmoid/tanh in HW | ReLU is enough and comes for free |

**Leaving things out is also design.** Each of these decisions is justified – mostly by a
measurement or a clear reach-of-scope consideration. A small, fully understood system
is worth more than a large, half-grasped one.

## KT20.6 – The honest status

At the end of this volume it holds that:

- **Proven bit-exact (simulation):** MAC, requantization, driver, end-to-end CNN against
  numpy/TFLite reference, a hundredfold via fuzzing.
- **Synthesis:** NPU monitor board builds through (0 errors), fits (~48 % LUT), ~35.7 MHz.
- **Run on real hardware:** MicroPython talks to the NPU on the Tang Nano – bare-metal
  and under our own Linux core (via `/dev/mem`), bit-exact like the co-sim ([T7.10](T7-npu-studio-ide.md)).
- **Real TensorFlow `.tflite`:** done – a dense network trained with TensorFlow and fully
  INT8-quantized runs bit-exactly through the real core
  ([S16.5](S16-npu-tflite-board.md), `gen_tflm_real.py`, 5/5) – and likewise a real
  TF **CNN** `.tflite` (Conv/MaxPool/Conv/FC) over the same offload path
  (`gen_tflm_cnn_real.py`, 5/5). With that, no synthetic placeholder remains at the end: both
  model types come from real TensorFlow.

None of these statements is sugar-coated – the status tables in
[T6](T6-modell-aufs-board.md)/[T7](T7-npu-studio-ide.md) say the same thing. Honesty about what
is proven and what is not is part of engineering work, not its opposite.

## KT20.7 – What to take away

Distilled for your own projects:

1. **Choose the scope honestly** – better a small thing whole than a large thing half.
2. **Build bottom-up, test every stage** – don't let errors hide across layers.
3. **Check bit-exactly, several times independently** – reference, rebuild, hardware.
4. **Measure first, then optimize** – the suspected bottleneck is often not the real one.
5. **Leaving things out is design** – every component not built is a conscious decision.
6. **Document honestly** – what is proven, what is not, and why.

> 🦣 **The lesson of this appendix – and the closing words of the volume.** Building an NPU has little
> to do with wizardry and much to do with craft, measuring and honest bookkeeping. From the neuron
> ([T0](T0-einfuehrung-tensorflow.md)) through quantization ([T2](T2-tflite-int8-quantisierung.md))
> down to the DSP block ([KT6](KT6-dsp-bloecke-gw2ar.md)), every step is open and reproducible.
> The result is small – but fully understood. And that is exactly where the value of
> building it yourself lies. 🦣
