# Store-Beschreibung / Store Description — Band 4

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

---

## Deutsch — Band 4: TensorFlow Lite mit Mammut
*Jetzt baue ich eine NPU zu meinem Linux-Prozessor*

Künstliche Intelligenz auf dem selbstgebauten Prozessor: In Band 4 baust du einen
INT8-NPU-Beschleuniger für deinen RISC-V-Linux-SoC und lässt darauf quantisierte
TensorFlow-Lite-Modelle laufen – bit-genau wie die Referenz.

Der Bogen spannt sich von den Grundlagen – was TensorFlow ist, ein Modell bauen und trainieren,
INT8-Quantisierung mit TensorFlow Lite – über die NPU-Hardware (MAC, Requantisierung, MMIO),
den Treiber und die Co-Simulation bis zum Modell auf dem echten Board. Dazu gehören eine eigene
IDE (NPU Studio), MicroPython, das die NPU anspricht, und ein echtes, von TensorFlow
exportiertes `.tflite`, das Operator für Operator bit-genau durch den Kern läuft. Umfangreiche
Anhänge erklären, was dahintersteckt: Backpropagation komplett hergeleitet, lineare Algebra und
Tensoren, Faltung im Detail, Festkomma-Arithmetik, die DSP-Blöcke des FPGA – mit Rechenübungen
und Lösungen.

**Das steckt drin:**
- Ein INT8-NPU-Beschleuniger (MAC, Requantisierung, MMIO) im eigenen Linux-SoC
- Der ganze Weg: Modell trainieren → INT8-quantisieren → auf dem Board ausführen, bit-genau
- NPU Studio als eigene IDE und MicroPython, das mit der NPU spricht
- Echtes TensorFlow-`.tflite` (Dense und CNN) bit-genau durch den Kern bewiesen
- Tiefe Anhänge: Backpropagation, Tensoren, Faltung, Festkomma, DSP-Blöcke
- Rechenübungen mit Lösungen und ein kompletter Workshop „Vom Neuron zur NPU"

---

## English — Volume 4: TensorFlow Lite with Mammut
*Now I Build an NPU for My Linux Processor*

Artificial intelligence on your self-built processor: in Volume 4 you build an INT8 NPU
accelerator for your RISC-V Linux SoC and run quantized TensorFlow-Lite models on it —
bit-exactly matching the reference.

The arc runs from the fundamentals — what TensorFlow is, building and training a model, INT8
quantization with TensorFlow Lite — through the NPU hardware (MAC, requantization, MMIO), the
driver and the co-simulation, all the way to the model running on the real board. Along the way
you get your own IDE (NPU Studio), MicroPython that talks to the NPU, and a real `.tflite`
exported from TensorFlow that runs operator by operator, bit-exactly, through the core.
Extensive appendices explain what's underneath: backpropagation derived in full, linear algebra
and tensors, convolution in detail, fixed-point arithmetic, the FPGA's DSP blocks — with
calculation exercises and solutions.

**What's inside:**
- An INT8 NPU accelerator (MAC, requantization, MMIO) inside your own Linux SoC
- The whole path: train a model → quantize to INT8 → run it on the board, bit-exact
- NPU Studio as your own IDE, and MicroPython talking to the NPU
- A real TensorFlow `.tflite` (dense and CNN) proven bit-exact through the core
- Deep appendices: backpropagation, tensors, convolution, fixed-point, DSP blocks
- Calculation exercises with solutions and a full workshop "From the Neuron to the NPU"
