# KT44 – The Whole Volume in One Picture

As a closing, a look back that brings all the threads together: how does everything connect – from the neuron
to the DSP block? This appendix is the map of the whole volume.

## KT44.1 – The great chain

```mermaid
flowchart TB
  N["Neuron: dot product + activation (T0)"] --> M["Model: stack layers, train (T1)"]
  M --> Q["Quantize: float32 → INT8 (T2)"]
  Q --> H["Hardware: NPU on the processor (T3, T4)"]
  H --> D["Driver + bit-exact co-sim (T5)"]
  D --> B["Onto the board: flash, npu! (T6)"]
  B --> I["NPU Studio: the workbench (T7)"]
  N -.red thread: the DOT PRODUCT.-> H
```

**The red thread is the dot product.** It is the neuron (T0), the matrix row (KT3), the
convolution window (KT4), the INT8 accumulator (T2), the MAC arithmetic unit (T4), the NPU cell (T5).
Everything in this volume is a variation on this one operation – and it is exactly this that the hardware
casts into DSP blocks.

## KT44.2 – The three number worlds

| World | Format | where | Chapter |
|---|---|---|---|
| Learning | float32 | PC/GPU, TensorFlow | T0, T1, KT2, KT30 |
| Shrinking | float32 → INT8 | TFLite converter | T2, KT5, KT36 |
| Computing | INT8 | Mammut NPU on FPGA | T4, KT6, KT11 |

The architecture stays the same; only the numbers change their clothing. This format change is the
core of the volume – and the reason why a network that was trained in float can compute bit-exact in
INT8 hardware.

## KT44.3 – The division of labor CPU ↔ NPU

```
NPU (Hardware):   Punktprodukte  (Conv, Dense)  ← das Rechenintensive
CPU (RISC-V):     im2col, ReLU, Pooling, Argmax,
                  Orchestrierung, Vorverarbeitung ← ~84% der Zeit
```

The NPU takes the multiply-accumulate work off the CPU, not the flow control. The
profiling ([T5.5](T5-npu-treiber-cosim.md)) showed: for small layers the system is
**orchestration-bound** – the next HW step is an `im2col` generator
([KT43](KT43-npu-erweitern.md)), not more arithmetic unit.

## KT44.4 – What is proven bit-exact

```
✅ MAC, Requantisierung, Treiber:            bit-genau (Unit-Benches)
✅ End-zu-End-CNN gegen numpy/TFLite:        bit-genau (Co-Sim, Fuzz 8/8)
✅ NPU-Monitor-Board:                        synthetisiert, passt (~48% LUT, ~35,7 MHz)
✅ Lauf auf echter Hardware:                 NPU aus MicroPython (bare-metal + Linux/dev-mem), bit-genau
✅ echtes trainiertes .tflite (Dense):       bit-genau durch den Kern (S16.5, gen_tflm_real.py, 5/5)
✅ echtes TF-CNN-.tflite (Conv/Pool/FC):      bit-genau durch den Kern (S16.5, gen_tflm_cnn_real.py, 5/5)
```

Three independent implementations of the same mathematics (TFLite idea, Python, Verilog,
[KT15.6](KT15-tflite-referenz-kernel.md)) must agree – that is the basis of the
"bit-exact".

## KT44.5 – The guiding principles of the project

What this project rests on and holds beyond it ([KT20.7](KT20-projektgeschichte.md)):

1. **Honest scope** – a dot-product accelerator, not a "neural CPU".
2. **Bottom-up with verification** – every stage tested before the next comes.
3. **Bit-exact, multiply independent** – reference, rebuild, hardware.
4. **Measure first, then optimize** – the suspected bottleneck is often not the real one.
5. **Omitting is design** – every component not built is justified.
6. **Document honestly** – what is proven, what is not, and why.

## KT44.6 – Where to read on

- **Deepening ML:** [KT2](KT2-backpropagation-herleitung.md) (backprop),
  [KT37](KT37-wahrscheinlichkeit-statistik.md) (statistics), [KT38](KT38-effiziente-architekturen.md)
  (efficient networks).
- **Deepening hardware:** [KT6](KT6-dsp-bloecke-gw2ar.md) (DSP),
  [KT34](KT34-wie-ein-fpga-funktioniert.md) (FPGA), [KT17](KT17-soc-speicherbus.md) (bus).
- **Doing it yourself:** [KT42](KT42-eigenes-projekt-rezept.md) (recipe),
  [KT43](KT43-npu-erweitern.md) (extending the NPU), [KT10](KT10-ausblick-echte-npus.md) (outlook).

## KT44.7 – The closing word

This volume had a bold goal: to build a neural network with TensorFlow, shrink it to 8 bits
and have it compute on **self-built** hardware – fully understood, bit by
bit. The result is small: four MAC lanes, 48 % of a tiny FPGA, one dot product per
call. But it is **wholly** understood – from the neuron to the DSP block, from TensorFlow to the
bitstream, without a black box at any point.

That is the point of building it yourself: not to have the biggest, but to grasp one's own
entirely. From here a straight, comprehensible path leads to the great accelerators of the world
([KT10](KT10-ausblick-echte-npus.md)) – systolic arrays, a thousand times wider, but the same
core: the dot product.

> 🦣 **The last word.** An NPU is a MAC plus requantization plus clever
> data transport. We built the MAC and the requantization bit-exact and proved it, measured the
> data transport honestly and named the next step. Small, but wholly
> understood – built by the Mammut itself. 🦣
