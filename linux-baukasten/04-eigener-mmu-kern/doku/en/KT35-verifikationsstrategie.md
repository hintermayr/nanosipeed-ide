# KT35 – Verification Strategy and Test Coverage

The whole volume rests on one claim: "bit-exact like TensorFlow Lite". This appendix makes
explicit *how* one credibly backs up such a thing – the test strategy as a method, not just as a
result.

## KT35.1 – Why "It Runs" Is Not Enough

A net that recognizes the right digit can still compute wrongly – right by chance, or
only on this one image. For hardware that cannot be patched after the fact, one needs
certainty at the level of **individual bits**, over **many** cases. Verification is the discipline
that turns "looks good" into a robust "is correct".

## KT35.2 – The Project's Test Pyramid

```mermaid
flowchart TB
  U["Unit tests (many, fast)<br/>one bench per module"]
  I["Integration test (medium)<br/>end-to-end co-sim, one net"]
  S["System/stress test (few, slow)<br/>fuzzing, hundreds of random nets"]
  U --> I --> S
```

- **Unit** (`tb_npu_mac/requant/mmio/soc`): tests *one* module in isolation, in seconds. Finds
  logic errors early and precisely.
- **Integration** (co-sim, [KT13](KT13-cosim-testbench-innen.md)): real core + real driver +
  real NPU, one concrete net. Finds seam errors.
- **System** (fuzzing): hundreds of random nets against numpy. Finds rare edge cases.

The higher in the pyramid, the more realistic, but slower and harder to localize. That is why
many fast ones at the bottom, few broad ones at the top.

## KT35.3 – The Oracle: How Does One Know the "Right" Answer?

A test needs an **independent truth** (an "oracle"). Here it is the **numpy/TFLite
reference** from `gen_cnn.py` ([KT12](KT12-referenzgenerator.md)): it computes the same net with
the same mathematics, but in a *different* implementation (Python rather than Verilog). If
both agree bit-exact, a common error is unlikely. Three independent
implementations (TFLite idea, Python, Verilog, [KT15.6](KT15-tflite-referenz-kernel.md)) make
that even more robust.

## KT35.4 – What Fuzzing Covers

A fixed net tests one point; fuzzing tests the space. Each seed rolls new:

- weights (positive, negative, extreme values near ±127),
- inputs (full INT8 range),
- quant parameters (`M0`, `shift` – including large shifts, edge cases).

That way edge cases get into the test that one would never think of by hand: overflow in `srdhm`, saturation
at the output, `shift=0`, negative accumulators. "8/8 green" on random CNNs
([T5.4](T5-npu-treiber-cosim.md)) means: not only the demo net, but the *machinery*
is correct.

## KT35.5 – Checksum Over All Layers

The FNV checksum ([KT12.5](KT12-referenzgenerator.md)) over **every** intermediate output is the
trick that makes coverage cheap: a 1-bit error in *any* layer flips the hash. One
need not compare each of the thousands of intermediate numbers individually – one word suffices, and it is
sharp nonetheless.

## KT35.6 – Limits of Verification (Honest)

What the tests do **not** cover:

- **Real `.tflite`:** by now covered for **both** net types. `gen_tflm_real.py`
  (Dense) and `gen_tflm_cnn_real.py` (whole CNN: Conv/MaxPool/Conv/FC) train and
  quantize a real `.tflite` each with TensorFlow, pull its INT8 parameters and run
  it bit-exact through the real core (5/5 each, [S16.5](S16-npu-tflite-board.md)); a
  cross-check ensures equality with the TFLite interpreter over all layers for both.
  The formerly synthetic `gen_*.py` references remain as fast, TF-free default tests
  – the code path from station ④ on is identical in both cases.
- **Physical hardware:** simulation is not silicon. Timing, clock, real UART – all that is
  only tested by the board run (`npu!`, [T6.8](T6-modell-aufs-board.md)).
- **Analog/metastability effects:** CDC bridges, real clock jitter – idealized in simulation.

These limits stand open in the status tables ([T6.9](T6-modell-aufs-board.md)). "Bit-exact
proven in simulation" is a precise, not a glossed statement.

## KT35.7 – The Rule When Changing

Every code change (hardware *or* driver) runs through: unit benches → co-sim → fuzzing. Only
when all are green does it count as safe. That costs minutes but saves hours of troubleshooting –
and prevents a "small" change from unnoticed breaking bit-exactness. Verification
is not a one-time act but a net that catches every change.

> 🦣 **The lesson of this appendix.** Credibility arises through method: a test pyramid
> (unit → integration → fuzzing), an independent oracle (numpy/TFLite), a sharp checksum
> over all layers – and the honest naming of what is *not* yet tested. "Bit-exact"
> is then not a hope but a test result.
