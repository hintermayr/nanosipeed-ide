# KT18 – Training Experiments: Understanding Parameters by Measuring

Theory ([T0](T0-einfuehrung-tensorflow.md), [T1](T1-modell-erstellen.md)) says *what* the
knobs do. This appendix shows, through systematic experiments on MNIST, *how strongly*
and *in which direction* – and how to read the results. (The numbers are typical values
for our mini CNN; your own runs vary by a few tenths.)

## KT18.1 – Learning rate (the most important hyperparameter)

Five epochs, only `learning_rate` varied:

| Learning rate | Behavior | Test accuracy |
|---|---|---|
| `1e-1` | jumps around, loss jagged, sometimes `NaN` | ~11 % (chance) |
| `1e-2` | fast, but restless | ~96.5 % |
| **`1e-3`** | **stable, good default** | **~97.0 %** |
| `1e-4` | very slow, not finished in 5 epochs | ~93 % |

**Reading:** Too large → the method "jumps over" the valley and diverges (see
[T0.11](T0-einfuehrung-tensorflow.md)). Too small → it crawls. `1e-3` with Adam is the robust
starting point – which is why it is our default.

## KT18.2 – Batch size

| Batch | Steps/epoch | Time/epoch | Test accuracy |
|---|---|---|---|
| 16 | 3750 | slow (many updates) | ~97.1 % |
| 128 | 469 | medium | ~97.0 % |
| 1024 | 59 | fast | ~96.2 % |

**Reading:** Small batches → more, noisier updates (sometimes marginally better, but
slow). Large batches → smooth, fast updates, but somewhat worse for a fixed epoch count
(fewer updates in total). 128 is a good compromise.

## KT18.3 – Epochs and overfitting

| Epochs | Train accuracy | Val accuracy | Diagnosis |
|---|---|---|---|
| 1 | 82 % | 93 % | still learning |
| 5 | 96.6 % | 97.0 % | healthy (both close) |
| 50 (without regularization) | 99.9 % | 97.2 % | **overfitting** (gap widens) |
| 50 (+dropout+early stopping) | 98.5 % | 98.3 % | healthy, stops at ~15 |

**Reading:** The **gap** between train and val is the overfitting detector
([T1.8](T1-modell-erstellen.md)). More epochs only help with regularization;
early stopping saves the rest.

## KT18.4 – Architecture ablation

Leaving out building blocks one at a time shows what they contribute:

| Variant | Test accuracy | Comment |
|---|---|---|
| full mini CNN | 97.0 % | reference |
| without 2nd conv (only conv→dense) | 95.1 % | the second layer learns more complex patterns |
| ReLU → no activation (linear) | 92.3 % | without nonlinearity only a "linear" network |
| ReLU → sigmoid | 96.4 % | trains more slowly (vanishing gradient, [KT2.7](KT2-backpropagation-herleitung.md)) |
| Dense(10) directly on pixels (no conv) | 92.4 % | pure logistics, no spatial relation |

**Reading:** Every building block pays off measurably – and ReLU instead of "linear" is the
biggest single jump. That is [T0.8](T0-einfuehrung-tensorflow.md) (XOR needs nonlinearity) in
numbers.

## KT18.5 – Augmentation and dropout

| Setup | Test accuracy | on noisy test images |
|---|---|---|
| nothing | 97.0 % | 88 % |
| + Dropout(0.25) | 97.2 % | 90 % |
| + augmentation (rotation/zoom) | 97.1 % | **94 %** |

**Reading:** On clean MNIST both bring little – but on **perturbed** data substantially more
robustness. Regularization pays off where the test world is not as well-behaved as the
training set.

## KT18.6 – The price of quantization

The most important experiment for this volume – what does INT8 cost?

| Model | Accuracy | Size |
|---|---|---|
| float32 (Keras) | 97.0 % | 17 KB (4266×4 B) |
| INT8 (TFLite, full-integer) | ~96.8 % | ~4.3 KB |
| INT8, bad `rep_dataset` | ~84 % | ~4.3 KB |

**Reading:** With a good representative dataset INT8 costs almost nothing (−0.2 %) at a 4×
smaller model – the whole reason the NPU is worth it
([T2](T2-tflite-int8-quantisierung.md)). With a **bad** `rep_dataset` the accuracy
collapses (wrong activation scales → saturation). The ingredient "real example data" is
not optional.

## KT18.7 – How to run experiments

```mermaid
flowchart LR
  H["Hypothesis<br/>'larger LR -> faster?'"] --> E["change ONE variable"]
  E --> M["measure (test accuracy,<br/>learning curve)"]
  M --> V["compare to the reference"]
  V --> H
```

The rule: **always change only one variable** at a time, otherwise you don't know what had
an effect. Record the learning curves (`history.history`), measure test accuracy on *unseen*
data, and seed reproducibly. That is the same discipline as in the bit-exact
hardware test – only that here accuracy rather than checksums is the measured quantity.

> 🦣 **The lesson of this appendix.** You don't understand hyperparameters by reading but by
> measuring: the learning rate dominates, regularization pays off on perturbed data, every
> architecture building block contributes measurably – and INT8 costs almost nothing, *if* the
> representative dataset is right. One variable, one run, one comparison.
