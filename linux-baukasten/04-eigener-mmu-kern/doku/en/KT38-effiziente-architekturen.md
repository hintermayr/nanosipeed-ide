# KT38 – Efficient Architectures: Less Computation, Same Performance

For small hardware, every multiplication counts. This appendix shows the tricks with which modern
networks (MobileNet & co.) compute **far less** at the same accuracy – and which of them fit onto
our NPU.

## KT38.1 – The expensive standard convolution

A normal `Conv2D` with `C_out` filters `K×K` over `C_in` channels costs per output pixel:

```
Multiplikationen = K · K · C_in · C_out
Beispiel: 3×3, 64→128 Kanäle = 9·64·128 = 73728 pro Pixel
```

Over many pixels this adds up enormously. This is where the efficiency tricks come in.

## KT38.2 – Depthwise separable convolution

The idea: decompose the convolution into **two cheap steps**:

1. **Depthwise:** each input channel is convolved *individually* with a `K×K` filter (no
   mixing of channels). Cost: `K·K·C_in`.
2. **Pointwise (1×1):** a `1×1` convolution mixes the channels. Cost: `C_in·C_out`.

```
Standard:   K·K·C_in·C_out
Separable:  K·K·C_in  +  C_in·C_out
Beispiel (3×3, 64→128):  73728   vs.   9·64 + 64·128 = 576 + 8192 = 8768   → ~8× weniger!
```

Almost the same accuracy, a fraction of the computation. That is the core of **MobileNet** – and
the reason why ML runs on phones.

## KT38.3 – Does this fit onto the Mammoth NPU?

Yes – and without an HW change:

- **Depthwise** (`DepthwiseConv2D`) is per channel a small dot product (`K·K` values) → one
  `npu_cell` per output pixel and channel.
- **Pointwise (1×1)** is exactly one Dense layer per pixel ([KT19.4](KT19-rechenuebungen-teil2.md))
  → `npu_cell` over `C_in` values.

Both are dot products, hence NPU jobs. A MobileNet-like mini-network would run on our NPU –
with considerably fewer NPU calls than a standard convolution of the same performance. For a
board with a tight clock, this is exactly the right architecture.

## KT38.4 – Further saving tricks

| Trick | Idea | NPU-capable? |
|---|---|---|
| **1×1 bottleneck** | first project channels down, then up | ✅ (Dense-like) |
| **Global pooling instead of a large Dense** | `GlobalAveragePooling` at the end saves a huge FC matrix | ✅ (pooling = CPU) |
| **Grouped convolution** | channels in groups, fewer connections | ✅ |
| **Pruning** | set small weights to 0, compute sparsely | partly (sparse MACs) |
| **INT4/binary** | even fewer bits | HW change needed |

The first four fit into the NPU scheme (dot products + CPU glue). Only even smaller bit widths
(INT4) would need different hardware.

## KT38.5 – The calculation for the design

When designing an NPU model, a simple cost estimate helps:

```
NPU-Aufrufe ≈ Σ_Schichten (Anzahl Ausgabe-Elemente)
Takte ≈ Σ (Ausgabe-Elemente · (NCHUNK + Overhead))
```

Because the overhead per call (im2col, start, poll) dominates ([T5.5](T5-npu-treiber-cosim.md)),
what matters most is the **number of calls** – and these are lowered precisely by the efficiency
architectures. Fewer, larger dot products beat many tiny ones.

## KT38.6 – The lesson for small hardware

Efficient architectures win not through more computing power, but through **less
computation at the same performance**. Depthwise separable convolution is the star: ~8× fewer
multiplications, hardly any accuracy loss, fully NPU-capable. For a board with 4 MAC lanes and
a tight clock, the *architecture* is often the greater lever than the hardware – you compute the
right thing less often, instead of the same thing faster.

> 🦣 **The lesson of this appendix.** The cheapest multiplication is the one you don't
> compute at all. Depthwise separable convolution and 1×1 bottlenecks deliver MobileNet efficiency – and because
> both are dot products, they fit directly onto our NPU. Good model design beats more
> MAC lanes.
