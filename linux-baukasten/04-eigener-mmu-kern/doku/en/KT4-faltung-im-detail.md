# KT4 – Convolution in Detail

Convolution is the workhorse of image processing in neural networks – and the reason
why the NPU needs `im2col` ([T5](T5-npu-treiber-cosim.md)). This appendix explains it
thoroughly: window, stride, padding, multi-channel, the output-size formula and a
fully worked `im2col` example.

## KT4.1 – The basic idea: a sliding dot product

Instead of connecting every pixel to every neuron (Dense – far too many weights), a
convolution slides a small window (the **filter** / **kernel**, e.g. 3×3) over the image and
computes a **dot product** of the window contents and the filter weights at each position:

```
Eingabe 4×4          Filter 3×3         ein Ausgabepixel
 1 2 3 0             1 0 1              Fenster oben-links:
 4 5 6 1             0 1 0              1·1+2·0+3·1 +
 7 8 9 2             1 0 1              4·0+5·1+6·0 +
 0 1 2 3                                7·1+8·0+9·1
                                       = 1+3+5+7+9 = 25
```

The filter learns a **local pattern** (edge, corner, texture). Because the same filter is applied
everywhere (**parameter sharing**), it recognizes its pattern at *any* location and needs
only `3×3=9` weights instead of thousands. That is the second great trick (alongside locality)
that makes convolutional networks so economical.

## KT4.2 – Stride and padding

- **Stride `s`:** by how many pixels the window jumps per step. `s=1` scans every
  position, `s=2` every second one (and halves the resolution – exactly what our MNIST CNN does with
  `strides=2`, [T1](T1-modell-erstellen.md)).
- **Padding:** what at the edge? **`valid`** = no border, the window stays inside the image (output
  shrinks). **`same`** = surround the image with zeros so that the output (at `s=1`) stays
  **the same size**.

```
valid (3×3 auf 4×4):          same (3×3 auf 4×4, 1 Nullrand):
Ausgabe 2×2                   0 0 0 0 0 0
(Fenster passt nur 2×2-mal)   0 1 2 3 0 0   -> Ausgabe 4×4
                              0 4 5 6 1 0
                              ...
```

## KT4.3 – The output-size formula

For an input of edge length `W`, filter size `K`, padding `P`, stride `S`:

```
W_out = floor( (W − K + 2P) / S ) + 1
```

**Examples (our CNN):**
```
Conv1: W=28, K=3, same (P=1), S=2  →  (28−3+2)/2 + 1 = 27/2→13 +1 = 14   ✔ 14×14
Conv2: W=14, K=3, same (P=1), S=2  →  (14−3+2)/2 + 1 = 13/2→6  +1 = 7    ✔  7×7
```

This formula explains every shape in `model.summary()` – whoever knows it debugs
shape errors in seconds.

## KT4.4 – Multiple channels and multiple filters

Real images have channels (RGB = 3), and intermediate layers have many. A filter is then
**as deep as the input**: with `C_in` input channels, a 3×3 filter is in truth
`3×3×C_in` weights, and the dot product runs over all channels at once. With `C_out`
filters, `C_out` output channels arise:

```
Gewichtszahl einer Conv-Schicht = C_out × (K × K × C_in) + C_out  (Bias)
Conv2 unseres CNN:  8 × (3×3×4) + 8 = 8×37 = 296       ✔ (vgl. T1.4)
```

```mermaid
flowchart LR
  IN["Input<br/>H×W×C_in"] --> F["C_out filters<br/>each K×K×C_in"]
  F --> OUT["Output<br/>H_out×W_out×C_out"]
```

## KT4.5 – `im2col`: convolution as one big matrix multiplication

The trick that brings the convolution onto our NPU: you cut **every** window out as a column
and stack them into a matrix – then the whole convolution is *one* matrix product
`Filter × Patches`. Worked through on a 1-channel example, filter 2×2, stride 1,
input 3×3:

```
Eingabe:        Filter (2×2):     Fensterpositionen (4 Stück, valid):
 1 2 3           w = [a b          P0=[1 2    P1=[2 3
 4 5 6                c d]             4 5]       5 6]
 7 8 9                             P2=[4 5    P3=[5 6
                                      7 8]       8 9]
```

**im2col** turns each window into a column (unrolled row by row):
```
         P0  P1  P2  P3
cols =  [ 1   2   4   5 ]   <- Pixel (0,0) jedes Fensters
        [ 2   3   5   6 ]   <- Pixel (0,1)
        [ 4   5   7   8 ]   <- Pixel (1,0)
        [ 5   6   8   9 ]   <- Pixel (1,1)
Filter als Zeile:  w = [a b c d]
Faltung = w · cols = [a+2b+4c+5d, 2a+3b+5c+6d, 4a+5b+7c+8d, 5a+6b+8c+9d]
```

Each column of `cols` is exactly one `A` patch that the driver writes into the A scratchpad
([T5](T5-npu-treiber-cosim.md)); `w` are the weights in the W scratchpad. **One dot product
per output pixel** – exactly the NPU cell. The CPU does the `im2col` (cutting the windows), the
NPU does the dot product. And because `im2col` costs ~84 % of the time ([T5](T5-npu-treiber-cosim.md)),
a hardware `im2col` address generator would be the next sensible step.

## KT4.6 – Pooling: shrinking without weights

After convolutions, one often compacts with **MaxPooling**: a window (e.g. 2×2) slides over the
image and takes the **maximum** each time. No weights, only selection:
```
 1 3 | 2 4        2×2-MaxPool, Stride 2:
 5 2 | 1 0    ->   [5  4]
 ----+----         [8  7]
 6 8 | 3 7
 1 2 | 7 5
```
This makes the network more robust against small shifts and halves the amount of data. In
our pipeline this is computed by the CPU (no dot product → no NPU job), just like ReLU and
Argmax.

## KT4.7 – Why convolution instead of Dense for images

A Dense layer on a 28×28 image would need `784·m` weights per layer and would learn the
*position* of each pixel by rote. A convolution:

- needs only `K·K·C_in` weights per filter (parameter sharing),
- recognizes patterns **independently of position** (one filter for "edge" applies everywhere),
- and builds hierarchies (edges → corners → shapes → digits), the deeper, the more abstract.

That is why our MNIST network is a **CNN** and not a pure Dense chain – and why the
NPU pays off, since it accelerates exactly these many small dot products.

> 🦣 **The lesson of this appendix.** Convolution is a sliding dot product with shared
> weights. Stride and padding control the output size (a single formula); multi-channel and
> many filters make depth. The `im2col` trick turns the whole thing into matrix products of
> nothing but NPU cells – the bridge from image mathematics to the home-built hardware.
