# KT43 – Extending the NPU

The Mammut NPU is deliberately minimal. This appendix collects concrete extension ideas – with
an honest assessment of effort and benefit, ordered by what the measurement
([T5.5](T5-npu-treiber-cosim.md)) recommends.

## KT43.1 – The Ranking (by Measured Benefit)

```mermaid
flowchart TB
  A["1. im2col address generator (HW)<br/>Benefit: LARGE (attacks the 84%)<br/>Effort: medium-high"]
  B["2. Wider MAC (LANES 4->8/16)<br/>Benefit: felt only AFTER 1.<br/>Effort: low"]
  C["3. Per-channel bias/quant buffer<br/>Benefit: saves register writes<br/>Effort: low"]
  D["4. Activation LUT (Sigmoid/Tanh)<br/>Benefit: new model types<br/>Effort: medium"]
  E["5. DMA / own SDRAM port<br/>Benefit: only for large models<br/>Effort: high"]
  A --> B --> C --> D --> E
```

**The golden rule from profiling:** the `im2col` address generator first (point 1) – everything
else only takes effect once the data transport is no longer the bottleneck
([KT10](KT10-ausblick-echte-npus.md), [KT6.5](KT6-dsp-bloecke-gw2ar.md)).

## KT43.2 – (1) The im2col Address Generator

Today the CPU copies every convolution patch word by word into the A scratchpad – that is the ~84 %.
A hardware module that computes the patch addresses itself from the feature map (height, width,
channel, stride) and fills the scratchpad directly would almost completely relieve the CPU:

```
CPU heute:   for jeden Patch: 9 Wörter einzeln schreiben  (teuer)
HW-Generator: NPU liest Patch selbst aus dem Speicher      (CPU gibt nur Parameter)
```

Effort: a new address-computation module + a read port into memory. Benefit: by far the
largest – it attacks the measured bottleneck directly.

## KT43.3 – (2) Wider MAC

Raising `LANES` from 4 to 8 or 16 is almost free (the DSP budget is sufficient,
[KT19.2](KT19-rechenuebungen-teil2.md)): more INT8 products per clock cycle, shorter dot products.
**But:** it only halves the 12 % MAC time and changes almost nothing about the whole – *as long as* the
`im2col` bottleneck (point 1) is not solved. After that it becomes worthwhile. Mind the order.

## KT43.4 – (3) Per-Channel Quant Parameter Buffer

With per-axis quantization ([T2.12](T2-tflite-int8-quantisierung.md)) the driver writes
`M0`/`shift`/`bias`/`zp` anew per channel. A small on-chip buffer (one set per channel, loaded
once) saves these writes in batch mode. Small effort, small but real
benefit – it further reduces the MMIO rounds.

## KT43.5 – (4) Activation LUT

Today the NPU can only do ReLU (one comparison). A small look-up table (256 INT8 entries)
would allow arbitrary activations (Sigmoid, Tanh, Swish) – for model types that
need them. Effort: a BSRAM + addressing at the output. Benefit: extends the model class,
but is unnecessary for the typical ReLU CNNs ([KT38](KT38-effiziente-architekturen.md)).

## KT43.6 – (5) DMA / Own Memory Port

A DMA master that fetches data itself sounds tempting – but the measurement says clearly: **not
worth it** for small layers, because the bus is not the bottleneck
([T5.5](T5-npu-treiber-cosim.md), [KT17.4](KT17-soc-speicherbus.md)). Only for *large* models
that do not fit on-chip and have to stream from SDRAM would an own port help.
High effort, narrow benefit – deliberately deferred.

## KT43.7 – What You Must NOT Forget When Extending

Every HW change must go through the same verification ([KT35](KT35-verifikationsstrategie.md)):
unit bench → co-sim → fuzzing, bit-exact against numpy. An extension that breaks the bit-exactness
is not an improvement. And: check the area – NPU + forwarding already do not fit
together today ([T4.6](T4-npu-hardware.md)); every extension eats further LUTs/routing.

## KT43.8 – The Basic Attitude

Extending does not mean "build in everything" but "attack the measured bottleneck". The
profiling dictated the order: `im2col` generator first, the rest afterward. This
discipline – measurement before expansion – is worth more than any single idea.

> 🦣 **The lesson of this appendix.** The NPU can be extended in many ways – but the
> measurement orders them: hardware `im2col` first (attacks the 84 %), then wider MAC, quant buffer,
> activation LUT, DMA last. Extend with a sense of proportion, verified bit-exact and with an eye on the
> area budget – not "bigger for the sake of being bigger".
