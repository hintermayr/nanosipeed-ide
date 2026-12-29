# KT10 – Outlook: from the Mammoth NPU to Real NPUs and TPUs

Our NPU computes *one* dot product per call – honestly small. This appendix places it into
the world of the big accelerators (Google TPU, NPUs in phones) and shows which steps
would move the Mammoth NPU in that direction. No marketing, but a sober
map.

## KT10.1 – What real accelerators do differently: systolic arrays

The central idea of large matrix accelerators (Google **TPU**, many phone NPUs) is the
**systolic array**: a two-dimensional grid of MAC cells through which data
rhythmically "pulse". Each cell multiplies-accumulates and passes its result on to the
neighbor – so an `N×N` array computes an `N×N` matrix product in ~`N` clock cycles, with
`N²` multipliers at once.

```
  Gewichte strömen von oben ↓            Unsere NPU (zum Vergleich):
   w   w   w                              eine Zeile aus LANES=4 MACs,
 x→[M]→[M]→[M]→   Aktivierungen           sequentiell über NCHUNK Takte.
 x→[M]→[M]→[M]→   strömen von links →     1 Punktprodukt / Zelle,
 x→[M]→[M]→[M]→                           CPU orchestriert die Matrix.
   ↓   ↓   ↓
  Teilsummen akkumulieren nach unten
```

The TPU v1 had a **256×256** array (65,536 MACs) – our NPU has 4. The difference is
not the math (it is the same INT8 MAC + requant), but the **parallelism** and
above all the **data transport**: a systolic array keeps the data in motion, instead of
pushing it word by word over an MMIO bus the way we do.

## KT10.2 – Dataflow: weight-stationary vs. output-stationary

Large accelerators optimize *what* stays in the array, in order to save memory accesses:

- **Weight-stationary:** weights stay in the cells, activations flow through (good
  when one filter meets many patches – exactly our Conv case).
- **Output-stationary:** partial sums stay, weights and activations flow.
- **Row-stationary** (Eyeriss): a mixed form, minimizes movement across all data kinds.

Our NPU is – on a small scale – **weight-stationary**: the `fast path`/batch mode loads the
weights once and sends many A-patches against them ([T5](T5-npu-treiber-cosim.md)). That is
exactly the right pattern for convolution, only one cell wide instead of an array.

## KT10.3 – The next step for the Mammoth NPU

The profiling ([T5](T5-npu-treiber-cosim.md)) was unambiguous: ~84 % of the time is spent in
CPU `im2col`, only ~12 % in the MAC. From this follows a clear ordering of improvements:

```mermaid
flowchart LR
  A["1. HW im2col address generator<br/>reads patches directly from the feature map<br/>→ removes the 84% CPU load"]
  B["2. Wider MAC (LANES↑) / small array<br/>→ only takes effect once 1. is done"]
  C["3. DMA / dedicated SDRAM port<br/>→ for large models that do not fit on-chip"]
  D["4. Quantization-aware training<br/>→ accuracy with even fewer bits"]
  A --> B --> C --> D
```

**Important:** first the `im2col` address generator (point 1), *then* more computational width (point 2).
More MACs without solved data transport would halve the 12 % and change almost nothing in the whole –
the lesson from [KT6](KT6-dsp-bloecke-gw2ar.md). It is exactly this ordering that separates
meaningful hardware work from number games.

## KT10.4 – Quantization-aware training (QAT)

Our path is **post-training quantization** (PTQ): first train in float, then map to INT8
([T2](T2-tflite-int8-quantisierung.md)). For very small networks or even fewer
bits (INT4), this sometimes is not enough. **Quantization-aware training** simulates the
rounding errors already *during* training, so that the network learns to live with them – and
stays on INT8 almost as good as in float. TensorFlow brings this along (`tfmot`); for our
Mammoth NPU it would be the path to even smaller models, without changing the hardware.

## KT10.5 – Other model types

Our NPU can do whatever is a dot product: `Dense`, `Conv2D`, `DepthwiseConv2D`. Modern networks
also use:

- **Transformer / Attention** – at the core many matrix products (fits in principle), but with
  softmax intermediate steps that the CPU does.
- **RNN / LSTM** – recurrent, with sigmoid/tanh – would need activation tables.
- **Batch normalization** – can be "folded" into the weights and disappears at
  inference.

For the microcontroller/FPGA scale, small CNNs (keyword spotting, gesture recognition,
MNIST) are the realistic and sensible use – exactly the field of **TFLite-Micro**, in whose
vicinity the Mammoth NPU plays.

## KT10.6 – Placement: where the Mammoth NPU stands

| | Mammoth NPU | phone NPU | Google TPU v1 |
|---|---|---|---|
| MAC units | 4 | ~thousands | 65,536 |
| data type | INT8 | INT8/FP16 | INT8 |
| data transport | MMIO, word by word | DMA + SRAM hierarchy | 24 MiB on-chip + array |
| purpose | learn & understand | app inference | data center |

The value of the Mammoth NPU lies not in throughput, but in the fact that **every layer –
from TensorFlow down to the DSP block – is open, recomputable and bit-exact**. No black box.
Whoever has understood it also understands what happens in the big accelerators – only
a thousandfold wider.

> 🦣 **The lesson of this appendix – and of the whole volume.** An NPU is a MAC plus
> requantization plus clever data transport. We built and proved the MAC and the requantization
> bit-exactly; the data transport is – honestly measured – the next
> step. From here a straight, understandable path leads to the world's big systolic arrays.
> Not bigger, but completely seen through: that is the point of building it yourself. 🦣
