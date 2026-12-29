# KT37 – Probability and Statistics for ML

Machine learning is applied statistics. This appendix gives the minimum you need
to really understand loss functions, softmax and model evaluation – with examples, without
formalism overkill.

## KT37.1 – Probability as a Number Between 0 and 1

A probability `p` says how certain an event is: `0` impossible, `1` certain. Over
all mutually exclusive outcomes they sum to 1. The softmax output of a network is
exactly such a **distribution** over the classes:

```
p = [0.02, 0.95, 0.03]   → Klasse 1 mit 95 % sehr wahrscheinlich; Summe = 1.00
```

## KT37.2 – Mean and Variance

For a dataset `x₁…xₙ`:

```
Mittelwert  μ = (1/n) Σ xᵢ                "wo liegt das Zentrum?"
Varianz     σ² = (1/n) Σ (xᵢ − μ)²        "wie breit streut es?"
Std.abw.    σ = √σ²
```

**Example.** `x=[2,4,4,4,5,5,7,9]`: `μ=5`, `σ²=((9+1+1+1+0+0+4+16)/8)=4`, `σ=2`. These two
numbers are in the **standardization** ([KT31.2](KT31-datenvorverarbeitung.md),
`x'=(x−μ)/σ`) and in batch normalization.

## KT37.3 – Conditional Probability and Classification

A classifier estimates `P(class | input)` – "how likely is digit *k*, *given*
this image?". The softmax output is exactly this conditional distribution. Argmax picks the
most likely `k` ([KT21](KT21-softmax-wahrscheinlichkeiten.md)).

## KT37.4 – Entropy: Measuring Uncertainty

```
H(p) = − Σ pᵢ · log pᵢ
```

Entropy is maximal for a uniform distribution (everything equally uncertain), minimal (0) for certainty:

```
H([0.5, 0.5]) = −2·(0.5·log 0.5) = 0.693   (maximal unsicher, 2 Klassen)
H([0.99,0.01]) = −(0.99·log0.99 + 0.01·log0.01) = 0.056   (fast sicher)
H([1, 0])     = 0                          (völlig sicher)
```

A confident network has low output entropy; a hesitant one high.

## KT37.5 – Cross-Entropy: Comparing Two Distributions

The **cross-entropy** measures how far the network distribution `q` is from the truth `p`:

```
H(p, q) = − Σ pᵢ · log qᵢ
```

In classification `p` is a one-hot (the true class has 1, the rest 0), so only
`−log q_correct` remains – the loss from [T0.10](T0-einfuehrung-tensorflow.md). If the network gives the
correct class 99 %, the loss is `−log 0.99 ≈ 0.01`; if it gives only 1 %, `−log 0.01 ≈ 4.6`. This is how
cross-entropy punishes **confident mistakes** the hardest – exactly what you want.

## KT37.6 – Why MSE for Regression, Cross-Entropy for Classification

- **Regression** predicts a *number* (temperature). The error is "how far off" →
  the squared distance (**MSE**) fits: large errors count disproportionately.
- **Classification** predicts a *distribution*. The error is "wrong probability" →
  **cross-entropy** fits, and its gradient with softmax is particularly simple
  (`prediction − truth`, [KT21.4](KT21-softmax-wahrscheinlichkeiten.md)).

Choosing the loss to match the task is not a formality – an MSE on classification learns
much more poorly.

## KT37.7 – The Law of Large Numbers (Why Quantization Survives)

Individual quantization errors are randomly distributed (sometimes too high, sometimes too low, ~half a step,
[T2.2](T2-tflite-int8-quantisierung.md)). In a dot product over `N` summands, uncorrelated errors
partly average out – the relative total error drops roughly with `1/√N`. That is why
a network loses only ~0.2 % accuracy through INT8 ([KT18.6](KT18-trainingsexperimente.md)):
statistics rescues the precision where the individual number is imprecise.

> 🦣 **The lesson of this appendix.** A bit of statistics explains the whole "why": softmax is
> a conditional distribution, cross-entropy measures its distance to the truth (and punishes
> confident mistakes), and the law of large numbers is the reason why INT8 rounding does
> almost no harm on average. ML is applied probability – and fortunately that is
> manageable.
