# KT9 – Glossary and Abbreviations

A reference work for all the terms in this volume – from "activation" to "zero-point". References
in square brackets point to the chapter that introduces the term.

## Machine Learning

**Activation function** – nonlinear function `φ` after the weighted sum of a neuron
(ReLU, Sigmoid, Tanh, Softmax). Without it a network would stay linear. [T0.9]

**Argmax** – index of the largest vector element; picks the most likely class at the
network output. [T1]

**Backpropagation** – algorithm that efficiently computes the gradients of all weights by the chain rule
backwards through the network. [KT2]

**Batch** – a stack of examples that pass through the network together; the first tensor axis. [T0.3]

**Bias** – additive term per neuron (`z = w·x + b`). [T0.2]

**CNN** (Convolutional Neural Network) – network with convolution layers, the standard for images. [T0.3]

**Dense / Fully-Connected** – layer in which every neuron sees all inputs; a
matrix×vector. [T1.4]

**Epoch** – one complete pass through the entire training dataset. [T1.6]

**Convolution (Faltung)** – a sliding dot product of a filter across the image. [KT4]

**Filter / Kernel** – small weight matrix of a convolution, learns a local pattern. [KT4.1]

**Forward pass** – computation from input to output (inference). [T0.3]

**Weight (Gewicht)** – a learned multiplicative parameter. [T0.1]

**Gradient** – vector of the derivatives of the loss with respect to all weights; points uphill. [T0.4]

**Gradient descent** – optimization by small steps against the gradient. [T0.4]

**im2col** – reshaping a convolution into a matrix product, by turning each window into a
column. [KT4.5]

**Inference** – applying a trained network (forward pass only); what the NPU accelerates.

**Keras** – high-level API in TensorFlow for building/training networks. [T0.5]

**Classification** – the task of assigning an input to one of K classes. [T0.14]

**Cross-entropy** – loss function for classification; small when the probability of the
correct class is high. [T0.10]

**Logit** – raw (un-softmaxed) output number of a class. [T1.4]

**Loss** – measure of how wrong the network is; it is minimized. [T0.4]

**MaxPooling** – downsizing by taking the maximum over a window; no weights. [KT4.6]

**MLP** (Multi-Layer Perceptron) – network made of several dense layers. [KT2]

**MNIST** – standard dataset: 70,000 handwritten digits 28×28. [T1.1]

**Neuron** – the smallest building block: weighted sum + bias + activation. [T0.2]

**Normalization** – scaling the inputs (e.g. `/255` to 0…1) for stable training. [T1.3]

**Optimizer** – rule for how the gradient is applied (SGD, Momentum, Adam). [T0.11]

**Overfitting** – the network memorizes the training data, generalizes
poorly. [T0.4]

**Perceptron** – a historical single learning neuron; can only separate linearly. [T0.8]

**ReLU** – `max(0, x)`; the dominant activation, hardware-friendly. [T0.9]

**Representative dataset** – real example inputs with which TFLite measures the
activation scales. [T2.4]

**Softmax** – turns logits into probabilities (summing to 1). [T0.5]

**Tensor** – a grid of numbers with any number of axes (scalar/vector/matrix as special cases). [KT3]

**TensorFlow** – open-source framework for machine learning. [T0.5]

**Training** – learning the weights from examples (forward + backward + update). [T0.4]

**Underfitting** – the network is too weak/trained too briefly; even training accuracy is low. [T1.8]

## Quantization & Arithmetic

**Affine quantization** – `r = S·(q − Z)`: linear mapping float ↔ int. [T2.2]

**Fixed-point (Festkomma)** – an integer with a fixed, remembered scale `2⁻ⁿ`. [KT5]

**gemmlowp** – Google's fixed-point library behind TFLite's INT8 kernels. [T2.6]

**INT8** – 8-bit integer (−128…127); the number format of the NPU. [T0.6]

**MultiplyByQuantizedMultiplier (mbqm)** – `acc·M` as fixed-point: `srdhm` then `rdbpot`. [T2.6]

**Per-axis / Per-tensor** – one scale per output channel, or one scale for the whole tensor.
[T2.3]

**Q-format (Qm.n)** – `m` integer bits, `n` fractional bits of a fixed-point number. [KT5.2]

**Quantization error** – a small rounding error due to the 256-step grid. [T2.2]

**QuantizeMultiplier** – decomposes float `M` into `(M0q, shift)` via `frexp`. [T2.6]

**Requantization** – bringing the INT32 accumulator back to INT8 (×M, +bias, +zp, clamp). [T2.5]

**RoundingDivideByPOT (rdbpot)** – rounded division by `2ᵉ`. [T2.7]

**SaturatingRoundingDoublingHighMul (srdhm)** – doubled, rounded upper 32-bit product.
[T2.7]

**Saturation (Sättigung)** – clamping overflow to the limit value instead of wrapping around. [KT5.5]

**Scale (S)** – how much real value one quantization step corresponds to. [T2.2]

**Zero-point (Z)** – the int number that corresponds to the real 0.0. [T2.2]

**Two's complement** – representation of negative integers; the top bit = sign. [KT5.4]

## Hardware & FPGA

**ALU54D** – the 54-bit adder/accumulator primitive of the Gowin DSP. [KT6.2]

**Bitstream (.fs)** – the configuration file that "wires up" the FPGA. [T3.5]

**BSRAM / BRAM** – block RAM: small, fast on-chip memory. [T3.5]

**CDC (Clock Domain Crossing)** – safe data handover between two clock domains. [T3.4]

**CLINT** – Core-Local Interruptor: machine timer + software IRQ. [T3.4]

**DSP block** – a hard-wired multiplier/accumulator in the FPGA; carries the MAC. [KT6]

**DFF** – D flip-flop: a 1-bit register. [T3.5]

**Fmax** – maximum clock frequency = 1 / longest combinational path. [T3.5]

**GW2AR-18C** – the Gowin FPGA of the Tang Nano 20K. [T3.5]

**LUT4** – look-up table with 4 inputs: arbitrary 4-bit logic. [T3.5]

**MAC (Multiply-Accumulate)** – multiplying and summing up; the heart of the NPU. [T4.2]

**MMIO (Memory-Mapped I/O)** – addressing peripherals through memory addresses. [T3.4]

**MULT9X9 / MULT18X18 / MULT36X36** – DSP multiplier primitives. [KT6.2]

**nextpnr-himbaechel** – place & route tool (places and routes). [T3.5]

**NPU** – here: a small INT8 MMIO accelerator (not a neural CPU). [T4]

**openFPGALoader** – flashes the bitstream onto the board. [T6.7]

**PLIC** – Platform-Level Interrupt Controller: external IRQs. [T3.4]

**RV32IMA** – RISC-V 32-bit with integer/multiply/atomic extensions. [T3.1]

**Scratchpad** – a small local memory of the NPU (A/W/R). [T4.4]

**SoC (System-on-Chip)** – core + memory + peripherals on one chip. [T3.4]

**Sv32** – RISC-V page-table scheme for 32-bit virtual memory. [T3.1]

**Synthesis (yosys)** – translates Verilog into an FPGA netlist. [T3.5]

**Tang Nano 20K** – the FPGA board used (Sipeed). [T3.5]

**TLB** – Translation Lookaside Buffer: caches the address translations of the MMU. [T3.2]

> 🦣 **Note.** This glossary is deliberately brief – the detailed explanation is given in each
> linked chapter. Whoever finds a term here finds the "why" there.
