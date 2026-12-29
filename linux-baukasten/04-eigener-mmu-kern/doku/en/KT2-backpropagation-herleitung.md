# KT2 – Backpropagation Derived in Full

In [T0](T0-einfuehrung-tensorflow.md) and [T1](T1-modell-erstellen.md) we *used*
backpropagation and showed it on small examples. This appendix derives it
**completely** – with notation, the four fundamental equations, the vectorized form and
a fully worked example. Anyone who wants to understand what `model.fit` does under the hood
will find the whole mechanism here. (For the NPU we do not need backprop in hardware – but
without it there would be no learned weights for us to quantize.)

## KT2.1 – Notation

We consider a network with `L` layers. For layer `ℓ`:

```
a^{ℓ-1}  Eingabe (= Aktivierung der Vorschicht; a^0 = x, der Netz-Eingang)
W^ℓ      Gewichtsmatrix  (Zeilen = Neuronen dieser Schicht, Spalten = Eingänge)
b^ℓ      Bias-Vektor
z^ℓ = W^ℓ·a^{ℓ-1} + b^ℓ        gewichtete Summe ("preactivation")
a^ℓ = φ(z^ℓ)                    Aktivierung
```

At the end there is a **loss function** `L(a^L, y)` that compares the network output `a^L` with
the target `y`. The goal of training: set all `W^ℓ, b^ℓ` so that `L` becomes minimal.

The central auxiliary quantity is the **error** of a layer:

```
δ^ℓ := ∂L / ∂z^ℓ        (wie stark wirkt eine kleine Änderung von z^ℓ auf den Verlust)
```

Once you have `δ^ℓ`, the desired gradients with respect to weights and bias follow almost for
free.

## KT2.2 – The four fundamental equations

The whole of backpropagation is contained in four equations. `⊙` is the elementwise product,
`φ'` the derivative of the activation.

**(BP1) Error of the output layer:**
```
δ^L = ∇_a L ⊙ φ'(z^L)
```
`∇_a L` is how sensitive the loss is to the output. For MSE
`L=½Σ(a^L−y)²`, `∇_a L = (a^L − y)`. For softmax + cross-entropy the whole expression
even simplifies to `δ^L = a^L − y` (one reason this combination is so popular).

**(BP2) Pushing the error back:**
```
δ^ℓ = ((W^{ℓ+1})ᵀ · δ^{ℓ+1}) ⊙ φ'(z^ℓ)
```
The error of the *next* layer is propagated "backward" through the network with the transposed
weight matrix – hence the name. The `⊙ φ'(z^ℓ)` turns the incoming error through
the local slope of the activation.

**(BP3) Gradient with respect to the bias:**
```
∂L / ∂b^ℓ = δ^ℓ
```

**(BP4) Gradient with respect to the weights:**
```
∂L / ∂W^ℓ = δ^ℓ · (a^{ℓ-1})ᵀ      (äußeres Produkt)
```

That was all. All the rest is bookkeeping.

## KT2.3 – Where (BP2) comes from (the chain rule at its core)

Why `δ^ℓ = ((W^{ℓ+1})ᵀ δ^{ℓ+1}) ⊙ φ'(z^ℓ)`? A small change of `z^ℓ_j` affects
the loss only via the `z^{ℓ+1}_k` of the next layer:

```
δ^ℓ_j = ∂L/∂z^ℓ_j = Σ_k ∂L/∂z^{ℓ+1}_k · ∂z^{ℓ+1}_k/∂z^ℓ_j
                  = Σ_k δ^{ℓ+1}_k · ∂z^{ℓ+1}_k/∂z^ℓ_j
```
Because `z^{ℓ+1}_k = Σ_j W^{ℓ+1}_{kj} φ(z^ℓ_j) + b^{ℓ+1}_k`,
`∂z^{ℓ+1}_k/∂z^ℓ_j = W^{ℓ+1}_{kj} φ'(z^ℓ_j)`. Substituting and writing it as a matrix gives exactly
(BP2). That is *all* the mathematics – one carefully applied chain rule.

## KT2.4 – The algorithm (one training step)

```mermaid
flowchart TB
  F["Forward: store z^ℓ, a^ℓ for ℓ=1..L"]
  O["δ^L = ∇_a L ⊙ φ'(z^L)      (BP1)"]
  B["for ℓ=L-1..1:  δ^ℓ = (W^{ℓ+1}ᵀ δ^{ℓ+1}) ⊙ φ'(z^ℓ)   (BP2)"]
  G["Gradients: ∂L/∂W^ℓ=δ^ℓ a^{ℓ-1}ᵀ (BP4),  ∂L/∂b^ℓ=δ^ℓ (BP3)"]
  U["Update: W^ℓ ← W^ℓ − η ∂L/∂W^ℓ ;  b^ℓ ← b^ℓ − η ∂L/∂b^ℓ"]
  F --> O --> B --> G --> U
```

Important: the **forward pass must keep the intermediate values `z^ℓ, a^ℓ`** – the backward pass
needs them. This is why training requires far more memory than pure inference
(and why the NPU, which does *only* inference, is allowed to be so much smaller).

## KT2.5 – Complete numerical example (2→2→1)

We take exactly the network from [T0](T0-einfuehrung-tensorflow.md), T0.12, and write it in
the `δ` notation so the fundamental equations become visible.

```
W1=[[0.1,0.2],[0.3,0.4]]  b1=[0,0]   W2=[0.5,0.6] b2=0
x=[1,2]  y=1  η=0.1  φ=ReLU  L=(a−y)²
```

**Forward (with stored intermediate values):**
```
z^1 = W1·x = [0.5, 1.1]          a^1 = ReLU(z^1) = [0.5, 1.1]
z^2 = W2·a^1 = 0.91              a^2 = z^2 = 0.91   (Ausgabeschicht linear)
L   = (0.91−1)² = 0.0081
```

**(BP1)** Output layer (linear → `φ'=1`):
```
∇_a L = 2(a^2−y) = −0.18
δ^2   = −0.18
```

**(BP4)/(BP3)** Gradients of the output layer:
```
∂L/∂W2 = δ^2 · (a^1)ᵀ = −0.18·[0.5,1.1] = [−0.09, −0.198]
∂L/∂b2 = δ^2 = −0.18
```

**(BP2)** Error of the hidden layer (ReLU, `z^1>0` → `φ'=1`):
```
W2ᵀ·δ^2 = [0.5,0.6]·(−0.18) = [−0.09, −0.108]
δ^1 = [−0.09, −0.108] ⊙ [1,1] = [−0.09, −0.108]
```

**(BP4)/(BP3)** Gradients of the hidden layer:
```
∂L/∂W1 = δ^1·xᵀ = [[−0.09,−0.18],[−0.108,−0.216]]
∂L/∂b1 = δ^1 = [−0.09, −0.108]
```

**Update** (`−η·gradient`): identical to T0.12 – `W2←[0.509,0.6198]`,
`W1←[[0.109,0.218],[0.3108,0.4216]]`, and the new loss `L'≈0.0038` is smaller. The
`δ` notation only makes visible that `δ^1` arises *from* `δ^2` – precisely that "backward".

## KT2.6 – Gradient checking (the acid test)

How do you know the analytical gradients are correct? You compare them with a
**numerical** approximation (central difference quotient):

```python
def grad_check(f, w, eps=1e-5):
    g = np.zeros_like(w)
    for i in range(w.size):
        w0 = w.flat[i]
        w.flat[i] = w0 + eps; lp = f(w)
        w.flat[i] = w0 - eps; lm = f(w)
        w.flat[i] = w0
        g.flat[i] = (lp - lm) / (2*eps)      # ≈ ∂L/∂w_i
    return g
```

If the analytical and numerical gradients agree to ~1e-7, the backprop implementation is
correct. Exactly this discipline – two independent paths that must deliver the same thing – is
the same one with which we check the hardware against numpy in [T5](T5-npu-treiber-cosim.md).

## KT2.7 – Why deep networks used to be hard to train

(BP2) multiplies the error, layer by layer, by `φ'(z)`. For **sigmoid**, `φ'≤0.25` –
over many layers the error shrinks exponentially: the **vanishing gradient**.
Deep networks therefore barely learned in the past. Two remedies helped: **ReLU** (`φ'=1` in the
positive range, no shrinking) and good **initialization** of the weights. That is why ReLU is not
only hardware-friendly (T0.9), but also the reason deep networks became trainable at all.

> 🦣 **The lesson of this appendix.** Backpropagation is the chain rule, applied systematically and
> backward: one error `δ` per layer, four short equations, and a forward
> pass that keeps its intermediate values. The training is expensive (memory, compute) – the
> *inference* afterwards, which our NPU accelerates, is by contrast lean. That is why you train on
> the PC and send only the finished, quantized network onto the board.
