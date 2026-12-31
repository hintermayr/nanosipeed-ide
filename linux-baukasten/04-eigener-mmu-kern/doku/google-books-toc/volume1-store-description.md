# Store Description — Volume 1: From Transistor to CPU
*Building an FPGA processor from the ground up*

Source code: https://github.com/hintermayr/nanosipeed-ide

From a single transistor to your own CPU: in this hands-on workshop you build a complete
RISC-V processor step by step — in real hardware, on an inexpensive Tang Nano 20K FPGA, using
a fully open-source toolchain (yosys, nextpnr, apicula).

The journey starts with the fundamentals — logic gates, number systems, flip-flops, clocking
and pipelining, memory, assembler, compiler and linker — and moves through the RISC-V
architecture all the way to a finished core: an RV32IMA with an Sv32 MMU, timer and interrupt
controller (CLINT/PLIC), and a 32-bit SDRAM controller. You verify every building block in the
simulator first, then burn it onto the board as a bitstream. In-depth sections walk the
datapath clock by clock, and code walkthroughs explain every line of Verilog.

No prior knowledge required beyond curiosity and a little programming experience. Everything is
open and verifiable — from the gate to a running processor.

**What's inside:**
- A complete RV32IMA core with MMU, CLINT/PLIC and a 32-bit SDRAM controller
- The open-source FPGA flow from simulation to permanent flash
- From the ground up: digital logic, computer architecture, assembler, compiler & linker
- "Clock by clock" deep dives and full code walkthroughs
- Exercises with solutions, a RISC-V instruction reference, glossary and index
