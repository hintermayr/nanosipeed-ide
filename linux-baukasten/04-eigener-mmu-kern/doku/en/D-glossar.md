# Appendix D – Glossary

The most important terms in the book, briefly explained.

**ABI** (Application Binary Interface) – convention for which register plays which
role (e.g. `a0`–`a7` = arguments). A software agreement, not hardware.

**ALU** (Arithmetic Logic Unit) – the CPU's compute unit (add, AND, shift …).

**AMO** (Atomic Memory Operation) – atomic read-modify-write instructions of the
A extension.

**Bare metal** – programming without an operating system and without a standard library.

**Bitstream** – the configuration file (`.fs`) that turns the FPGA into the desired
circuit.

**BRAM / BSRAM** – block RAM: ready-made memory blocks inside the FPGA (~2 KB each).

**BSS** – memory region for uninitialized global variables (must be 0).

**CLINT** (Core-Local Interruptor) – provides the machine timer and software interrupt.

**CSR** (Control and Status Register) – special register for system control
(status, traps, MMU …).

**DFF** (D flip-flop) – stores 1 bit; latches the input on each clock edge.

**DQM** (Data Mask) – SDRAM byte mask: allows byte-accurate writes.

**DSP block** – ready-made hardware multiplier inside the FPGA.

**DTB / DTS** (Device Tree Blob / Source) – description of the hardware for the
kernel (binary / text form).

**earlycon** – early kernel console, even before the real driver loads; in our case
`earlycon=sbi`.

**FPGA** (Field Programmable Gate Array) – configurable hardware made of LUTs, DFFs
and programmable interconnects.

**FSM** (Finite State Machine) – state machine; the basic pattern of almost all
building blocks here.

**fmax** – maximum clock frequency at which a design still works reliably.

**Hart** (Hardware Thread) – a RISC-V execution thread (exactly one here,
hart ID 0).

**hvc0** – virtual console that Linux can run over the SBI.

**Immediate** – a constant embedded in the instruction.

**initramfs** – a small file system embedded in the kernel that contains the
first program (`/init`).

**IOBUF** – bidirectional I/O driver (for pins that send *and* receive, e.g.
SDRAM data).

**ISA** (Instruction Set Architecture) – the instruction set (here RV32IMA).

**LUT** (Look-Up Table) – the FPGA's basic cell; realizes any logic function of a
few inputs as a table.

**M/S/U mode** – privilege levels: Machine (firmware), Supervisor (kernel), User
(programs).

**MMU** (Memory Management Unit) – translates virtual into physical addresses.

**mret / sret** – return from a trap to M mode or S mode respectively.

**Page** – the MMU's memory unit (for Sv32: 4 KB).

**Page Fault** – access to a page that is not / incorrectly mapped.

**PC** (Program Counter) – points to the next instruction.

**PLIC** (Platform-Level Interrupt Controller) – collects external interrupts.

**PLL** (Phase-Locked Loop) – clock multiplier / phase shifter inside the FPGA.

**PTE** (Page Table Entry) – page table entry (physical page + permission flags).

**Pipeline** – overlapping instruction processing (faster, more complex); our core
is *multi-cycle*, not pipelined.

**RISC-V** – open, modular RISC instruction set architecture.

**satp** – CSR that controls the MMU (mode + root page table).

**SBI** (Supervisor Binary Interface) – firmware interface (M mode) for the
kernel; the "BIOS" of RISC-V.

**SDRAM** (Synchronous DRAM) – clock-synchronous dynamic main memory; needs
refresh and a command choreography.

**SoC** (System-on-Chip) – CPU + peripherals + memory interface on a single chip.

**Sv32** – RISC-V's 32-bit translation scheme (two-level page tables).

**Synthesis** – translation of Verilog into FPGA cells (yosys).

**text_offset** – field in the image header: where in RAM the kernel should sit (usually
2 MB).

**TLB** (Translation Lookaside Buffer) – cache for MMU translations; our MMU has
*none* (a deliberate simplification).

**Trap** – controlled jump into a higher level (caused by an exception or
interrupt).

**UART** – serial interface (our console, 115200 8N1).

**vDSO** – small library that the kernel maps into every process; needs a Linux
toolchain when built.

**Verilog** – hardware description language; describes circuits, not a program.

**volatile** – C keyword: "do not optimize this memory location away" (mandatory
for hardware registers).

**VPN** (Virtual Page Number) – the upper bits of a virtual address that are to be
translated.

**wire / reg** – Verilog signal types: wire (combinational) / assignable signal
(often a register).

**yosys / nextpnr / gowin_pack / openFPGALoader** – the open-source toolchain:
synthesis / place & route / bitstream / flashing.

---

*Back to the [table of contents](00-index.md).*
