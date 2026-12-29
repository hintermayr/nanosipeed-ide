# KT31 – Data Preprocessing in Detail

"Data in, model out" – but *how* the data comes in often decides between success or
failure. This appendix collects the preprocessing techniques a network needs, with
examples and the connection to quantization.

## KT31.1 – Why preprocess at all?

Networks learn with small weights and small steps. Inputs in the range 0…255 (pixels) or
with widely differing orders of magnitude (temperature in °C, pressure in Pa) make training
diverge or crawl. Preprocessing brings all inputs onto a **common,
manageable range**.

## KT31.2 – Normalization vs. standardization

**Normalization** (min-max) → range [0,1]:
```
x' = (x − min) / (max − min)
Pixel: x' = x / 255           (min=0, max=255)
```

**Standardization** (z-score) → mean 0, spread 1:
```
x' = (x − μ) / σ              (μ = Mittelwert, σ = Standardabweichung)
```

For images `/255` is usually enough; for tables with different units
standardization is better. **Important:** always estimate `μ`/`σ` only from the **training set**
and apply the *same* values to validation/test – otherwise test knowledge leaks.

## KT31.3 – Preparing labels

| Form | when | Keras loss |
|---|---|---|
| integer `3` | compact, standard | `SparseCategoricalCrossentropy` |
| one-hot `[0,0,0,1,0,…]` | when the loss requires it | `CategoricalCrossentropy` |

One-hot: `tf.keras.utils.to_categorical(y, num_classes=10)`. For MNIST we take the compact
int labels (sparse) – one byte instead of ten.

## KT31.4 – Getting the shape right

Conv layers want `[H, W, C]`, dense wants `[Features]`. MNIST comes as `[28,28]` – the
channel axis is missing:
```python
x = x[..., None]        # (N,28,28) → (N,28,28,1)
```
Almost every Keras error "expected ndim=4, got 3" is exactly this missing channel
([KT3.5](KT3-lineare-algebra-tensoren.md)).

## KT31.5 – Splitting: train / val / test

```python
# aus einem Trainingssatz 10% Validierung abzweigen:
n = len(x); k = int(0.9*n)
xtr, xval = x[:k], x[k:]
ytr, yval = y[:k], y[k:]
# ODER direkt in fit:
model.fit(x, y, validation_split=0.1)
```
**Shuffle** first (`shuffle`), so that the validation set does not by chance contain only one
digit. The test set stays separate and untouched ([KT22.5](KT22-modelle-bewerten.md)).

## KT31.6 – `tf.data` pipelines

For large amounts of data an assembly line instead of everything in RAM:
```python
ds = (tf.data.Dataset.from_tensor_slices((x, y))
        .shuffle(10000).batch(128).prefetch(tf.data.AUTOTUNE))
```
`shuffle` against order learning, `batch` for bite-sized pieces, `prefetch` overlaps loading and
computing. Preprocessing can be hooked in as `.map(fn)` – it then runs in parallel to
training.

## KT31.7 – The critical point: board = training

**The preprocessing on the board must be exactly that of the training.** If the model trained
with `/255`, the C program on the board must apply the *same* scaling before it
quantizes:
```c
float xf = pixel / 255.0f;                 // wie im Training!
int8_t q = (int8_t)(roundf(xf / S_in) + Z_in);   // dann quantisieren
```
If the board preprocessing deviates (e.g. no `/255`), the NPU sees completely different numbers –
the result is wrong, even though the model and hardware are correct. One of the most common
"almost right" errors ([T6.11](T6-modell-aufs-board.md), [KT16](KT16-fehlersuche-bitgenau.md)).

## KT31.8 – Checklist

1. Shape correct? (`[H,W,C]` / `[Features]`, batch axis).
2. Value range normalized/standardized? (`μ`/`σ` only from training).
3. Labels in the matching format (sparse/one-hot)?
4. Shuffled and cleanly split into train/val/test?
5. **Board preprocessing identical to the training?**

> 🦣 **The lesson of this appendix.** Preprocessing is not a preliminary but part of the
> model: normalizing, shape, labels, a clean split. And the often-overlooked point for this
> project – the preprocessing on the board must match that of the training **bit for bit**,
> otherwise the best NPU computes the wrong thing.
