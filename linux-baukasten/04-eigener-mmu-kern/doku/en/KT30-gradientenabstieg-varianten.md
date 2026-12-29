# KT30 – Gradient-Descent Variants in Detail

[T0.11](T0-einfuehrung-tensorflow.md) names SGD, momentum and Adam. This appendix works them
out – with formulas and a small numerical example, so that it becomes clear *why* Adam almost
always wins.

## KT30.1 – SGD: the bare step

```
w ← w − η · g          (g = Gradient, η = Lernrate)
```

Simple, but with two weaknesses: in narrow, curved "valleys" it zigzags; and one fixed
learning rate `η` rarely fits all weights at the same time.

**Example.** `w=1.0`, `g=0.5`, `η=0.1`: `w ← 1.0 − 0.05 = 0.95`.

## KT30.2 – Momentum: carrying speed along

```
v ← β·v + g            (β≈0.9, gleitender Mittelwert der Gradienten)
w ← w − η·v
```

The "velocity" `v` accumulates the previous direction. In a valley with a consistent slope
this accelerates; over small dents it rolls on. That damps the zigzag of pure SGD.

**Example** (three steps, `g` constant 0.5, β=0.9, η=0.1):
```
v1 = 0.9·0 + 0.5 = 0.5   → Schritt 0.05
v2 = 0.9·0.5 + 0.5 = 0.95 → Schritt 0.095  (schneller!)
v3 = 0.9·0.95 + 0.5 = 1.355 → Schritt 0.136
```
With an unchanging gradient the step gets ever larger – the "momentum".

## KT30.3 – RMSprop: scaling per weight

```
s ← ρ·s + (1−ρ)·g²     (gleitender Mittelwert der Gradient-Quadrate)
w ← w − η · g / (√s + ε)
```

`s` measures how *strongly* a weight typically fluctuates. By dividing by `√s`,
restless weights get small steps and calm weights get large ones – each direction its own,
fitting learning rate.

## KT30.4 – Adam: momentum + RMSprop

Adam combines both – a moving average of the gradient (`m`, like momentum) **and** of its
squares (`v`, like RMSprop), plus a bias correction for the first steps:

```
m ← β1·m + (1−β1)·g            (β1≈0.9)
v ← β2·v + (1−β2)·g²           (β2≈0.999)
m̂ = m / (1−β1ᵗ) ,  v̂ = v / (1−β2ᵗ)     (Korrektur, t = Schrittnummer)
w ← w − η · m̂ / (√v̂ + ε)
```

The result: direction *and* step size are regulated per weight automatically. That is why
Adam works with the standard `η=1e-3` almost always "just like that" – the reason we take it in
[T1.5](T1-modell-erstellen.md).

## KT30.5 – Comparison on the learning curve

```
Verlust ↓
  |  *            SGD:      langsam, zickzack
  |   \ *         Momentum: schneller, glatter
  |    \ \*       Adam:     am schnellsten + stabil ins Tal
  |     \_\_*___
  +------------------ Epoche
```

In [KT18.1](KT18-trainingsexperimente.md) this appears in numbers: with Adam and `1e-3`
our mini CNN reaches ~97 % in 5 epochs, where pure SGD would need more epochs and fine-tuning.

## KT30.6 – Learning-rate scheduling

Often `η` is lowered over the course of training – start large (make quick progress), end small
(snap in finely):

```python
tf.keras.callbacks.LearningRateScheduler(lambda e: 1e-3 * 0.9**e)   # je Epoche ×0.9
tf.keras.callbacks.ReduceLROnPlateau(factor=0.5, patience=2)        # halbieren bei Stillstand
```

That often grabs the last percentage point of accuracy – without the risk of jumping out of
the valley at the end with too large an `η`.

## KT30.7 – Why this is irrelevant for the NPU (but still important)

All this optimization happens **during training on the PC**. On the board only the *finished*
inference runs – no gradient, no optimizer, no `η`. Even so, the understanding is worth it:
without a good optimizer there would be no good weights to quantize and bring onto the NPU. The
quality of the board result begins with Adam.

> 🦣 **The lesson of this appendix.** From the bare SGD step to Adam is a short road: momentum
> gives speed, RMSprop scales per weight, Adam unites both with bias correction. That is why
> Adam is the convenient default – and that is why our network learns, in a few epochs, the
> weights that later compute bit-exact on the NPU.
