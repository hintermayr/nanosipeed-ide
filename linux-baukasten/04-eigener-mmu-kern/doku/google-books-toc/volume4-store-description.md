# Store Description — Volume 4: TensorFlow Lite with Mammut
*Now I build an NPU for my Linux processor*

Source code: https://github.com/hintermayr/nanosipeed-ide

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
