# KT21 – Softmax, Probabilities and Decisions

At the end of a classification network stand `K` raw numbers (logits). This appendix explains how
they become probabilities (softmax), why you need them for *training* but often not for
*deciding* – and what that means for our NPU.

## KT21.1 – Logits are not yet probabilities

The last dense layer delivers logits like `[−2.1, 0.4, 8.7, …]` – arbitrary real numbers,
"the larger, the more certain". But they do not sum to 1 and can be negative. To
interpret them as a probability you need the **softmax**:

```
softmax(z)_i = e^{z_i} / Σ_j e^{z_j}
```

This does three things: `e^{…}` is always positive, dividing by the sum normalizes to 1, and
large logits are emphasized exponentially.

## KT21.2 – Worked example

```
Logits z = [1.0, 2.0, 4.0]
e^z      = [2.718, 7.389, 54.598]
Summe    = 64.705
softmax  = [0.042, 0.114, 0.844]   (summiert zu 1.0 ✔)
```

The class with logit 4.0 gets 84 % – although its logit is only twice as large as the
next. The exponential "spreads": small logit differences become clear
probability differences.

## KT21.3 – The numerical trick (avoiding overflow)

`e^{z}` overflows for large `z`. That is why one subtracts the maximum beforehand (does not change the result):

```
softmax(z)_i = e^{z_i − max(z)} / Σ_j e^{z_j − max(z)}
```

With `max(z)=4` from the example: `e^{1−4}, e^{2−4}, e^{4−4} = e^{−3}, e^{−2}, e^0` – all ≤ 1,
no overflow. TensorFlow does this internally; that is why one trains with `from_logits=True` and
leaves softmax to the loss function ([T1.5](T1-modell-erstellen.md)).

## KT21.4 – Why softmax + cross-entropy are a dream pair

The cross-entropy ([T0.10](T0-einfuehrung-tensorflow.md)) on softmax outputs has a
beautiful derivative:

```
∂L/∂z_i = softmax(z)_i − y_i     (Vorhersage minus Wahrheit)
```

That is exactly the error `δ^L` from [KT2](KT2-backpropagation-herleitung.md) – without any
complication. That is why this combination is the standard for classification: the gradient
is simply "how far off", directly usable.

## KT21.5 – For deciding, argmax is enough

If you only want to know the **class** (not the probability), you don't need softmax at
all: `argmax(Logits) = argmax(softmax(Logits))`, because softmax is **monotonic** (the largest logit
→ the largest probability). That is why our inference on the board computes only `argmax` over the
INT8 logits ([KT11](KT11-mnist-bild-end-to-end.md)) – no `e^{…}`, no division, no
floating point. You only need softmax when you want to display the **confidence** or set a
threshold ("only if certain enough").

## KT21.6 – What this means for the NPU

| Operation | where | why |
|---|---|---|
| Logits (dot products) | **NPU** | the compute-intensive part |
| Argmax | CPU | only comparisons, no dot product |
| Softmax (optional) | CPU, in float | `e^{…}` is not an INT8 operation |

Building softmax on the NPU would be expensive (exponential tables) and unnecessary – for the
*decision* the largest logit suffices. This is the same division of labor as with ReLU and
pooling: the NPU does dot products, the CPU the rest.

> 🦣 **The lesson of this appendix.** Softmax turns logits into probabilities and, together
> with the cross-entropy, makes training especially clean (`error = prediction − truth`).
> For mere *deciding*, however, `argmax` suffices – which is why our hardware spares itself the expensive
> exponential function.
