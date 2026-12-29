# KT41 – From MNIST to Harder Tasks

MNIST is deliberately easy. This appendix shows what changes when one takes on harder
standard tasks – Fashion-MNIST, CIFAR-10 – and whether and how they still fit onto a small NPU.

## KT41.1 – Fashion-MNIST: same format, more confusion

Fashion-MNIST has the same format (28×28 grey, 10 classes), but instead of digits ten
garments (T-shirt, trousers, pullover, dress, …). Technically **nothing** changes – the same
architecture, the same code. Only:

- The accuracy drops (our mini CNN: ~88–90 % instead of 97 %), because pullover/coat/shirt
  are harder to tell apart than clear digits.
- The confusion matrix ([KT33](KT33-konfusionsmatrix-analyse.md)) shows different pairs
  (pullover↔coat instead of 4↔9).

**Lesson:** the same NPU, the same model – only the data are harder. A good test case to
exercise the pipeline without rebuilding anything.

## KT41.2 – CIFAR-10: color and more structure

CIFAR-10 is the next jump: 32×32 **color images** (3 channels), 10 classes (airplane, car,
bird, …). Now something really changes:

- **3 input channels** instead of 1 → the first conv layer has 3× more weights per filter.
- More structure → one needs more filters and deeper networks (~95 % is reached only with
  significantly larger networks).
- A usable CIFAR network quickly has **hundreds of thousands** of parameters – too much for the
  on-chip memory.

```
MNIST-Mini-CNN:    4.266 Parameter   → passt bequem
CIFAR-brauchbar:   ~200.000+         → passt NICHT mehr komplett on-chip
```

**Lesson:** from CIFAR on, one must weigh model *and* hardware honestly – smaller architectures
(depthwise-separable, [KT38](KT38-effiziente-architekturen.md)), reloading weights, or tailoring
the task.

## KT41.3 – What grows with the difficulty

| Task | Input | Channels | typ. parameters | NPU-capable? |
|---|---|---|---|---|
| MNIST | 28×28 | 1 | ~5k | ✅ comfortably |
| Fashion-MNIST | 28×28 | 1 | ~5k | ✅ comfortably |
| CIFAR-10 | 32×32 | 3 | ~200k+ | ⚠️ only small/separable |
| ImageNet | 224×224 | 3 | millions | ❌ cloud/large chip |

The larger the input, channels and number of classes, the more parameters and computation. The Mammut NPU
stays sovereign in the MNIST/Fashion range, manages small CIFAR networks with effort, and ImageNet is
clearly out of range – that is the honest frame.

## KT41.4 – Multi-channel input: the one code difference

From grey (1 channel) to color (3 channels) exactly one thing changes in the NPU path: the
dot product of the first conv layer runs over `K·K·3` instead of `K·K·1` values. The `im2col`
cuts correspondingly deeper patches:

```c
int len = K*K*Cin;          // Cin=3 statt 1 → längeres Punktprodukt
// alles andere (npu_cell, Requant, ReLU) bleibt identisch
```

The NPU itself notices nothing of this – it computes a longer dot product (more `NCHUNK`), done.
That shows how general the mechanism is ([KT4.4](KT4-faltung-im-detail.md)).

## KT41.5 – The strategy for harder tasks

1. **First measure whether it fits:** number of parameters × 1 byte ≤ on-chip memory?
2. **Slim down the architecture:** depthwise-separable, fewer/smaller layers
   ([KT38](KT38-effiziente-architekturen.md)).
3. **Tailor the task:** instead of "recognize everything" rather "recognize these 4 things well".
4. **Accept reloading:** if it does not fit on-chip at all, stream weights from the SDRAM –
   slower, but possible.

For the typical edge tasks ([KT39](KT39-ki-am-rand.md)) stages 1–3 almost always suffice.

> 🦣 **The lesson of this appendix.** MNIST → Fashion-MNIST changes only the data (same hardware,
> same accuracy mechanics). CIFAR brings color and size – from here on the
> model/hardware budget counts. The NPU stays strong in the small, sharply tailored range; the
> art is to bring the task there.
