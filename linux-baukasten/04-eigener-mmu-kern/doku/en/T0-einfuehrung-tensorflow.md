# T0 – What Is TensorFlow? A Journey from the Neuron to the Mammoth NPU

This volume has a bold goal: we build a neural network, train it with
TensorFlow, shrink it with TensorFlow Lite down to tiny integers – and then let it compute
on **our own hardware**, a self-built INT8 accelerator ("NPU")
alongside the self-built RISC-V Linux processor on the Tang Nano 20K. From the Python model
on the PC all the way to the DSP block in the FPGA – the whole path, step by step.

But before we touch any hardware, one question has to be nailed down: **What exactly is this "TensorFlow"
anyway, and what happens inside a neural network?** This chapter answers that
from the ground up – with small numerical examples you can work through with pencil and paper. Anyone
who already knows the material can skip ahead to [T2](T2-tflite-int8-quantisierung.md) (quantization)
or [T4](T4-npu-hardware.md) (the hardware).

## T0.1 – The one idea: turning numbers into numbers, and learning the "how"

A classic program is written by a human: "if pixel bright, then …". A neural
network turns that around. You give it **examples** (image → "this is a 7") and let it
**find the rule itself**. In the end the network is just a long chain of multiplications and
additions with a few million fixed numbers – the **weights**. These
weights are what was learned.

That is the whole magic, and it is surprisingly down-to-earth: a neural network is
a **function** `y = f(x)` that computes an output `y` (e.g. 10 probabilities "0".."9") from an input `x` (e.g. 784 pixel values).
"Learning" means: tuning the numbers in `f` so
that `f` is right as often as possible on the examples.

## T0.2 – The neuron: weighted sum, bias, activation

The smallest building block is the **artificial neuron**. It takes several inputs
`x₁, x₂, …, xₙ`, has a **weight** `w₁, …, wₙ` for each and a **bias** `b`, and computes:

```
z = w₁·x₁ + w₂·x₂ + … + wₙ·xₙ + b          (gewichtete Summe)
a = φ(z)                                     (Aktivierung)
```

The **weighted sum** `z` is a dot product – exactly the operation our
NPU accelerator later computes in hardware (remember the word **dot product**, it
is the common thread of this volume). `φ` is an **activation function** that brings in
nonlinearity – without it, even the deepest network would be nothing but a single
linear mapping. By far the most common one is **ReLU**:

```
ReLU(z) = max(0, z)      (negatives wird 0, positives bleibt)
```

**Micro-example to work through.** A neuron with two inputs, weights `w = [0.5, -1.0]`,
bias `b = 0.2`, input `x = [3, 1]`:

```
z = 0.5·3 + (-1.0)·1 + 0.2 = 1.5 - 1.0 + 0.2 = 0.7
a = ReLU(0.7) = 0.7
```

That was one neuron. A network is nothing more than **many of them, stacked in layers**.

## T0.3 – Why "tensor"? Layers as matrix mathematics

A **layer** is a row of neurons that all
see the same inputs. If the layer has `m` neurons and `n` inputs, then its weights are an
`m×n` **matrix** `W`, the biases a vector `b`, and the whole layer computes in one
go:

```
z = W·x + b          (Matrix mal Vektor, plus Vektor)
a = φ(z)
```

This is exactly where the name comes from: the data flowing through a network are **tensors** –
the collective term for number (0D), vector (1D), matrix (2D) and higher-dimensional grids. A
stack of 32 grayscale images of 28×28 pixels each is a 4D tensor of shape
`[32, 28, 28, 1]` (batch, height, width, channel). **"TensorFlow" literally means: tensors
flow** through a graph of compute operations. That is the image that gives the whole
framework its name.

**Worked example, a whole layer.** Two inputs, two neurons:

```
W = [ 0.5  -1.0 ]      b = [ 0.2 ]      x = [ 3 ]
    [ 2.0   0.5 ]           [-0.1]          [ 1 ]

z₁ = 0.5·3 + (-1.0)·1 + 0.2 = 0.7
z₂ = 2.0·3 +  0.5·1  - 0.1  = 6.4
a  = ReLU([0.7, 6.4]) = [0.7, 6.4]
```

If you chain several such layers one after another (the output `a` of one is the
input `x` of the next), you get a **deep** neural network. The pass from the
input to the output is called the **forward pass** – and, as you might guess, consists almost entirely of
dot products.

### Convolution (Conv): the same thing, just with a window

With images you do not want to connect every pixel to every neuron (far too many weights).
A **convolution layer** instead slides a small window (e.g.
3×3 weights, a **filter**) over the image and computes at each position a dot product
of the window contents and the filter weights. A filter thus learns a local pattern (edge, corner,
texture); many filters learn many patterns. This too is – at its core – a dot product per
output position. This trick of computing a convolution window as a dot product is called
**im2col** and plays the lead role in [T4](T4-npu-hardware.md)/[T6](T6-modell-aufs-board.md)
when the core feeds the NPU.

## T0.4 – Learning: loss, gradient descent, backpropagation

So far the weights were numbers from the sky. How are they **learned**?

1. **Loss.** You need a measure of *how wrong* the network currently is. For
   classification one typically uses the **cross-entropy**: it is small when the network gives the
   correct class a high probability, and large when it does not. The loss is
   a single number `L` that depends on the current set of all weights.

2. **Gradient.** For each individual weight you ask: *If I increase this weight by a tiny
   bit – does the loss get larger or smaller, and by how much?* This direction
   and magnitude is the **derivative** `∂L/∂w`. All these derivatives together form the
   **gradient** – a vector pointing in the direction of the steepest increase of `L`.

3. **Step (gradient descent).** You take a small step **against** the gradient
   (downhill toward less loss):

   ```
   w_neu = w_alt − η · ∂L/∂w          (η = Lernrate, z. B. 0.001)
   ```

4. **Backpropagation** is the algorithm that computes all these derivatives *efficiently*:
   you send the error from the output backward through the network and use the
   chain rule of differentiation, layer by layer. That is why a training iteration is a
   **forward pass** (compute) plus a **backward pass** (gradients) plus an
   **update** (adjust weights).

If you repeat this over all training examples many times (each full round = one
**epoch**), the loss drops, and the weights migrate to a setting that hits the
examples well. **That is the whole of "training".** TensorFlow takes the derivatives completely
off our hands (automatic differentiation) – we only describe the network and the loss.

> **Overfitting.** A network can also simply learn the training examples
> *by heart* and fail on new data. That is why one splits data into training and
> test, and always measures quality on *unseen* data. Generalize, not memorize –
> that is the real goal.

## T0.5 – TensorFlow, Keras and the ecosystem

**TensorFlow** (Google, open source) is the machinery that sends tensors through a
compute graph, forms gradients automatically and distributes the whole thing across CPU/GPU/TPU.
In its pure form this is powerful but cumbersome. That is why practically everyone today uses **Keras** – the
friendly high-level API *inside* TensorFlow. A complete, trainable mini-network is a few lines in
Keras:

```python
import tensorflow as tf
model = tf.keras.Sequential([
    tf.keras.layers.Input((28, 28, 1)),
    tf.keras.layers.Conv2D(4, 3, strides=2, activation="relu"),  # 4 Filter 3x3
    tf.keras.layers.Conv2D(8, 3, strides=2, activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(10)])                                   # 10 Logits
model.compile(optimizer="adam",
              loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
              metrics=["accuracy"])
model.fit(x_train, y_train, epochs=5)        # <- hier passiert das Lernen aus T0.4
```

This exact network is what the IDE from [T7](T7-npu-studio-ide.md) trains at the push of a button. After
`fit`, the learned knowledge sits in the weights – a **float32 model** is ready.

### The family: TF → TFLite → TFLite-Micro → Mammoth NPU

A freshly trained model is made for the **data-center world**: 32-bit floating point,
gigabytes of RAM, GPUs. For small devices there are stripped-down siblings:

```mermaid
flowchart LR
  TF["TensorFlow<br/>Training, float32<br/>PC/GPU/Cloud"]
  TFL["TensorFlow Lite<br/>Inference, INT8<br/>Phone / Raspberry Pi"]
  TFM["TFLite-Micro<br/>Inference, INT8<br/>Microcontroller, kB-RAM"]
  MAM["★ Mammoth NPU<br/>INT8 kernel in HW<br/>own FPGA DSP"]
  TF -->|quantize| TFL --> TFM
  TFL -->|kernel math<br/>rebuilt bit-exact| MAM
  TFM -.model for.-> MAM
```

- **TensorFlow Lite (TFLite)** takes a trained model and converts it into a compact
  `.tflite` format – optionally **quantized** to 8-bit integers (volume topic [T2](T2-tflite-int8-quantisierung.md)).
- **TFLite-Micro** is the even smaller variant for microcontrollers without an operating system.
- **Our Mammoth NPU** goes one level deeper: it computes the INT8 kernels (dot product +
  requantization) not in software, but in **self-built FPGA hardware** – and does so
  **bit-exactly** the way TFLite would. It is exactly this bit-exact agreement that
  the co-simulation in [T5](T5-npu-treiber-cosim.md) proves.

## T0.6 – Why integers at all? (The reason for the whole volume)

Floating point is convenient, but on small hardware it is expensive: 32-bit multipliers eat up
logic, floating-point units even more, and 32-bit weights eat up memory. **INT8**
(8-bit integer, −128…127) is the sweet spot:

- **4× less memory** than float32 (one byte instead of four per weight).
- **Integer multipliers are tiny** – an FPGA DSP block computes several INT8 products
  at the same time.
- And: neural networks are astonishingly **robust** against the small imprecision that
  rounding to 8 bits introduces – with the right quantization, accuracy stays
  almost the same.

The price: you have to map the floating-point world cleanly onto integers (scales,
zero points, a tricky back-scaling). This is not a hack, but precise
mathematics – and it is exactly this that [T2](T2-tflite-int8-quantisierung.md) opens up, before we pour it
into logic gates in [T4](T4-npu-hardware.md).

## T0.7 – A short history: from McCulloch to TensorFlow

To make it clear *why* things are named the way they are, a quick walk through 80 years:

| Year | Milestone | Why it matters |
|---|---|---|
| 1943 | **McCulloch & Pitts** – the mathematical neuron | the idea of "threshold over a weighted sum" |
| 1958 | **Rosenblatt – perceptron** | first *learning* neuron, could separate linearly |
| 1969 | **Minsky & Papert** show: a perceptron cannot do XOR | triggers the first "AI winter" |
| 1986 | **Backpropagation** popularized (Rumelhart et al.) | multilayer networks become trainable |
| 1998 | **LeNet-5** (LeCun) – convolutional network reads ZIP codes | the ancestor of our MNIST CNN |
| 2012 | **AlexNet** wins ImageNet | the breakthrough of "deep learning" with GPUs |
| 2015 | **TensorFlow** released by Google as open source | an industrial-strength toolkit for everyone |
| 2017 ff. | **TFLite / TFLite-Micro** | the same networks on phones and microcontrollers |

The common thread: the *neuron* is ancient, the *idea of learning* (perceptron) too – what was missing
was **backpropagation** (to train deep networks) and **computing power** (GPUs). Once
both were there, the field exploded. Our Mammoth NPU sits at the outermost, smallest end
of this line: the same mathematics, just in self-built 8-bit hardware.

## T0.8 – The perceptron and why one layer is not enough

Rosenblatt's perceptron is a single neuron with a threshold. It draws a **straight
dividing line** through the input space: everything on one side → class 1, on the other →
class 0. For "linearly separable" problems (e.g. AND, OR) this suffices:

```
  logisches UND              logisches XOR (NICHT trennbar!)
  x2                         x2
  1 | 0   1                  1 | 1   0
  0 | 0   0                  0 | 0   1
    +--------- x1              +--------- x1
      0   1                      0   1
  eine Gerade trennt die     keine einzige Gerade trennt
  Einsen von den Nullen      die Einsen von den Nullen
```

**XOR** is the famous stumbling block: no line separates the patterns `(0,1),(1,0)` (→1) from
`(0,0),(1,1)` (→0). Minsky & Papert showed this in 1969 – and the field fell into a
deep sleep. The rescue: **a hidden layer**. With two neurons in the middle
(drawing two auxiliary lines) and one output neuron (combining their results),
XOR becomes solvable. This is the whole reason networks are *deep*: each layer folds the space
so that the next can split it with a line. Nonlinearity (ReLU & co., T0.9)
is mandatory here – without it the chaining would stay linear and thus be just a line again.

## T0.9 – The activation zoo

The activation function `φ` brings in the nonlinearity. The most important ones:

| Name | Formula | Picture (shape) | Use |
|---|---|---|---|
| **ReLU** | `max(0, z)` | kink at 0, then linear | standard in hidden layers; INT8-friendly |
| **Leaky ReLU** | `z>0 ? z : 0.01z` | like ReLU, but a small negative slope | against "dead" neurons |
| **Sigmoid** | `1/(1+e^−z)` | S-curve 0…1 | old networks, binary output |
| **Tanh** | `(e^z−e^−z)/(e^z+e^−z)` | S-curve −1…1 | RNNs, centered on 0 |
| **Softmax** | `e^{zᵢ}/Σe^{zⱼ}` | vector → probabilities | last layer in classification |

```
ReLU                 Sigmoid               Tanh
   |      /              |   _____            |    ____
   |     /             1 |  /               1 |   /
 __|____/____         ___|_/______         ___|__/_______
   |   /                 |                 -1 |_/
   0                     0                     0
```

**Why almost always ReLU?** Three reasons: (1) The derivative is trivial (`0` or `1`) – no
"vanishing gradient" problem like with sigmoid. (2) `max(0,z)` is a single
comparison in hardware – free in INT8. (3) It makes many activations exactly 0, which keeps the computation
sparse (and fast). This is exactly why our NPU ([T4](T4-npu-hardware.md)) is
built for ReLU and not for sigmoid.

## T0.10 – Loss functions: how the network measures being "wrong"

The loss translates "how off" into a number. Two families:

- **Regression** (predict a number, e.g. temperature): **mean squared error**
  `L = (1/n)·Σ(ŷ−y)²`. Large errors are penalized quadratically.
- **Classification** (one of K classes): **cross-entropy**
  `L = −Σ yᵢ·log(ŷᵢ)`. For the *one* correct class (`yᵢ=1`) this is `−log(ŷ_richtig)` –
  so huge if the network gives the truth only 1 %, and almost 0 if it gives it 99 %.

**Worked example, cross-entropy.** Three classes, true class = 2, network probabilities
`ŷ = [0.1, 0.7, 0.2]`:
```
L = −log(ŷ_2) = −log(0.7) = 0.357      (ganz passabel)
Wäre ŷ = [0.1, 0.1, 0.8] (falsch sicher): L = −log(0.1) = 2.303   (hart bestraft)
```
That is why cross-entropy fits softmax so well: it forces the network to give the correct class
a **high** probability, not just to be barely ahead.

## T0.11 – Optimizers: how big the step is

The optimizer applies the gradient (T0.4, step 3). The development in three stages:

- **SGD** (stochastic gradient descent): `w ← w − η·g`. Simple, but `η` is delicate – too
  large overshoots the target, too small crawls forever.
- **SGD + momentum:** remembers the previous direction (`v ← βv + g; w ← w − ηv`), rolls like
  a ball over small dents.
- **Adam:** estimates per weight *and* scales the step size automatically (mean of the
  gradients and of their squares). The convenient standard almost everywhere – which is why we use it in
  [T1](T1-modell-erstellen.md).

```
Verlust-Landschaft (Querschnitt), der Abstieg sucht das Tal:
   L
   |*            η zu groß: *--->    *--->  * (springt hin und her)
   | \          η zu klein: *->*->*       (kriecht)
   |  \___      Adam:       *-->-->__     (schnell + stabil ins Tal)
   |      \__*___
   +----------------- w
```

## T0.12 – A whole mini-network by hand (2→2→1, one learning step)

In [T1](T1-modell-erstellen.md) we work through a *single* neuron. Here the full
game with a hidden layer – so that backpropagation becomes fully visible once.
Network: 2 inputs → 2 ReLU neurons → 1 output, loss = `(a−y)²`.

```
Gewichte:  W1 = [[0.1, 0.2],      b1 = [0, 0]
                 [0.3, 0.4]]
           W2 = [0.5, 0.6],        b2 = 0
Eingabe x = [1, 2] ,  Ziel y = 1 ,  Lernrate η = 0.1
```

**Forward:**
```
h_in = W1·x + b1 = [0.1·1+0.2·2 , 0.3·1+0.4·2] = [0.5, 1.1]
h    = ReLU([0.5, 1.1]) = [0.5, 1.1]
a    = W2·h + b2 = 0.5·0.5 + 0.6·1.1 = 0.25 + 0.66 = 0.91
L    = (0.91 − 1)² = 0.0081
```

**Backward (chain rule, from the back):**
```
dL/da  = 2(a−y) = 2(0.91−1) = −0.18
dL/dW2 = dL/da · h      = −0.18 · [0.5, 1.1] = [−0.09, −0.198]
dL/db2 = dL/da          = −0.18
dL/dh  = dL/da · W2     = −0.18 · [0.5, 0.6] = [−0.09, −0.108]
ReLU'  = [1, 1]  (beide h_in > 0)   →  dL/dh_in = [−0.09, −0.108]
dL/dW1 = dL/dh_in ⊗ x  = [[−0.09·1, −0.09·2], [−0.108·1, −0.108·2]]
                        = [[−0.09, −0.18], [−0.108, −0.216]]
dL/db1 = dL/dh_in       = [−0.09, −0.108]
```

**Update (`w ← w − η·dL/dw`):**
```
W2 ← [0.5+0.009, 0.6+0.0198] = [0.509, 0.6198]
W1 ← [[0.109, 0.218], [0.3108, 0.4216]]
```

**Check:** A new forward pass gives `a' ≈ 0.938`, `L' ≈ 0.0038 < 0.0081` ✔ – the loss has
dropped. This exact computation runs millions of times in parallel in `model.fit`. The trick of
backpropagation is only that you compute `dL/dh` *once* and reuse it for all weights before it –
instead of recomputing it for each weight.

## T0.13 – Computing with tensors: the basics

Because "tensor" is in the name, here are the four operations that make up 95 % of a network:

- **Dot product** of two vectors → one number (the heart of every neuron).
- **Matrix × vector** → vector (a whole dense layer at once).
- **Matrix × matrix** → matrix (a whole *batch* through a layer).
- **Broadcasting:** adding a bias vector to each row of a batch without
  copying it – NumPy/TF "stretch" the smaller shape automatically.

```
Matrix × Vektor (Dense-Schicht, 2 Neuronen, 3 Eingänge):
 [ w11 w12 w13 ] [x1]   [ w11x1+w12x2+w13x3 ]
 [ w21 w22 w23 ]·[x2] = [ w21x1+w22x2+w23x3 ]
                 [x3]
```

The **shape** is the most important source of errors for beginners: `(batch, height, width,
channel)` for images, `(batch, features)` for tables. Almost every Keras error means
in essence "expected shape X, got Y" – `model.summary()` (see [T1](T1-modell-erstellen.md))
is the remedy.

## T0.14 – The ML zoo: what task is it, anyway?

Not every problem is MNIST. The landscape in one picture:

```mermaid
flowchart TB
  ML["Machine Learning"]
  ML --> SUP["Supervised<br/>(examples with label)"]
  ML --> UNS["Unsupervised<br/>(data only, no labels)"]
  ML --> RL["Reinforcement<br/>(reward from environment)"]
  SUP --> CLS["Classification<br/>e.g. digit 0–9 → our case"]
  SUP --> REG["Regression<br/>e.g. price, temperature"]
  UNS --> CLU["Clustering<br/>find groups"]
  UNS --> DIM["Dimensionality reduction<br/>condense data"]
```

Our task (MNIST) is **supervised classification** – the most common and best
understood case, and exactly the one a small INT8 NPU is made for.

## T0.15 – Ten typical pitfalls (and how to avoid them)

1. **Didn't look at the data** → garbage in, garbage out. Always visualize first.
2. **Not normalized** → training diverges. Don't forget `/255`.
3. **Train/test mixed** → looks great, useless in reality. Separate strictly.
4. **Learning rate too high** → loss explodes (`NaN`). Start with `1e-3`.
5. **Too few epochs** → underfitting. Watch the learning curve.
6. **Too many epochs without regularization** → overfitting. EarlyStopping.
7. **Wrong loss/metric** → forgot `from_logits`, confused sparse vs. one-hot.
8. **Shape error** → read `model.summary()`, mind the batch dimension.
9. **Representative dataset poor during quantization** → model saturates (see
   [T2](T2-tflite-int8-quantisierung.md)).
10. **Preprocessing on the board ≠ in training** → different numbers, wrong result
    (see [T6](T6-modell-aufs-board.md)).

## T0.16 – A neuron learns over several steps (seeing convergence)

In T0.4 and [T1.9](T1-modell-erstellen.md) we compute *one* learning step. Here we see the
**convergence** over several steps – so that "training" becomes visible as a process. One neuron,
`a = sigmoid(w·x)`, `x=1`, target `y=1`, `η=1.0`, start `w=0`:

```
Schritt | w      | a=sigmoid(w) | L=(a−1)²  | dL/dw          | w_neu
   0    | 0.000  | 0.500        | 0.2500    | 2(a−1)a(1−a)=−0.250 | 0.250
   1    | 0.250  | 0.562        | 0.1918    | −0.215         | 0.465
   2    | 0.465  | 0.614        | 0.1491    | −0.183         | 0.648
   3    | 0.648  | 0.657        | 0.1178    | −0.155         | 0.803
   ...  | ...    | ...          | ...       | ...            | ...
  20    | 2.1    | 0.891        | 0.0119    | ...            | steigt weiter
```

The loss drops at every step (0.25 → 0.19 → 0.15 → …), `a` crawls toward 1, `w` grows.
Two observations: it converges **monotonically** (every step improves), but **ever
more slowly** the closer `a` gets to 1 (the sigmoid derivative shrinks) – exactly that
"vanishing gradient" phenomenon from [KT2.7](KT2-backpropagation-herleitung.md) in miniature.
With ReLU instead of sigmoid the pace would stay constant. **That is training: the same computation, over and
over, until it is good enough.**

## T0.17 – A touch of probability

Softmax outputs are probabilities – a few terms help with understanding:

- **Probability** `p ∈ [0,1]`: 0 = impossible, 1 = certain. All classes together: 1.
- **Distribution:** the list of `p` over all classes, e.g. `[0.02, 0.95, 0.03]`.
- **Expected value:** weighted mean; for a "fair die" `(1+…+6)/6 = 3.5`.
- **Entropy** `H = −Σ p·log p`: measures uncertainty. `[0.5, 0.5]` has high entropy (uncertain),
  `[0.99, 0.01]` low (certain). The **cross-entropy** ([T0.10](T0-einfuehrung-tensorflow.md))
  compares the network distribution with the truth.
- **Argmax vs. sampling:** For the decision you take the most probable class (argmax);
  some applications *roll the dice* according to the distribution instead (e.g. text generators).

For our digit recognition it is enough: the network outputs a distribution over 0–9, and we take
the maximum. The volume needs no more statistics than that.

## T0.18 – What TensorFlow really does internally

A quick look "under the hood", so the terms stick:

- **Compute graph:** from the model, TF builds a graph of operations (matmul, add, ReLU, …).
  Tensors flow through it – hence the name.
- **Automatic differentiation (autograd):** TF knows the derivative of every operation and assembles
  it via the chain rule ([KT2](KT2-backpropagation-herleitung.md)) automatically into the gradient.
  You never write a derivative yourself.
- **Eager vs. graph:** by default TF computes "eager" (immediately, like normal Python); with
  `@tf.function` it compiles the graph for speed.
- **Devices:** the same graph runs on CPU, GPU or TPU – TF distributes the operations.

For us what counts is: TF takes gradients and device distribution off our hands; we only describe network and
loss. And at the very end, on the board, all that is left of it is the **forward computation** –
the handful of matrix products that our NPU accelerates.

## T0.19 – The same network, three data types (a preview of the volume)

One thought that holds the whole volume together: *the same* network exists in three number formats:

| Format | where | purpose |
|---|---|---|
| `float32` | training (PC/GPU) | learning – needs fine gradients |
| `float32` → `int8` | quantization (TFLite) | shrinking for small hardware |
| `int8` | inference (Mammoth NPU) | computing – fast, tiny, bit-exact |

The architecture (which layers) stays the same; only the numbers change their clothing. Understanding this
format change – learn in `float32`, compute in `int8` – is the key to the whole
volume. [T2](T2-tflite-int8-quantisierung.md) makes it precise.

> 🦣 **The lesson of this chapter.** A neural network is no magic, but a
> stacked chain of **dot product + activation**, whose numbers were learned from examples.
> TensorFlow trains them, TensorFlow Lite shrinks them to 8 bits – and our
> Mammoth NPU computes the hot core of it in its own hardware. From here on we follow a
> single thread consistently down into the silicon: **the dot product.**
