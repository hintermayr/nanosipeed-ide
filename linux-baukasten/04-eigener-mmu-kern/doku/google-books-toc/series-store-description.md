# Store Description — The Series

Source code: https://github.com/hintermayr/nanosipeed-ide

A four-volume journey from a single transistor to artificial intelligence — all self-built, all
open and verifiable, all on an inexpensive Tang Nano 20K FPGA with an open-source toolchain.

The series builds a complete computer step by step: first your own RISC-V processor in hardware,
then real Linux running on it, then the interfaces to the outside world — and finally an AI
accelerator that computes quantized neural networks bit-exactly. Each volume stands on its own;
together they form one continuous path from the logic gate to a working, networked, learning
system.

For everyone who doesn't just want to use, but to understand and build it themselves — with
curiosity, a little programming experience, and a love of following things through.

**The four volumes:**
- **Volume 1 – I Build a RISC-V Processor with an FPGA:** from the transistor to your own CPU
  (RV32IMA, MMU, SDRAM), from simulator to board.
- **Volume 2 – I Build a Linux Operating System for My FPGA Processor:** from bare-metal firmware
  to booting Linux with its own shell, drivers and filesystem.
- **Volume 3 – I Build the Interfaces for My Processor and Linux:** CAN, SPI/I2C/I2S, graphics,
  Ethernet, EtherCAT, crypto (SHA-256/AES) and a pipelined core.
- **Volume 4 – TensorFlow Lite with Mammut:** an INT8 NPU accelerator that runs real
  TensorFlow-Lite models bit-exactly — including its own IDE.
