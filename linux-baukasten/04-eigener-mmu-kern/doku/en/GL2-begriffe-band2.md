# Terms in Volume 2

Short explanations of the technical terms used in Volume 2 ("Linux for the FPGA
processor") (1–3 sentences, with a chapter reference in parentheses). For the complete,
cross-volume glossary see Volume 3 (Glossary D / D2).


## 0-9/special characters

**-nostdlib / freestanding** – compilation mode without the standard library and startup
code; necessary with bare-metal, because there is no operating system that calls `main`.
(Ch. 15, G8)


## A

**ABI** (Application Binary Interface) – convention on which register has which role
(e.g. `a0`–`a7` = arguments). A software agreement, not hardware.

**ALU** (Arithmetic Logic Unit) – the compute unit of the CPU (add, AND, shift …).

**Assert / Deassert** – set a signal to its active or inactive level; with active-low
signals (often with `_n`), "asserted" = low. (Ch. G4)


## B

**Bare-Metal** – programming without an operating system and without the standard library.

**Baud rate** – the number of symbol/bit changes per second of a serial connection; with
the UART it determines the divider together with the clock. Our console runs at 115200
baud (8N1). (Ch. K11, E2)

**Bitstream** – the configuration file (`.fs`) that turns the FPGA into the desired
circuit.

**BRAM / BSRAM** – block RAM: ready-made memory blocks in the FPGA (each ~2 KB).

**BSS** – memory region for uninitialized global variables (must be 0).


## C

**Cache** – fast intermediate storage for frequently used data/instructions that bridges
the gap between CPU speed and RAM latency. Our core deliberately has **no** cache
(simplicity over speed). (Ch. G9)

**CANopen** – an application protocol on top of CAN that makes devices addressable in a
standardized way (object dictionary, services such as SDO/PDO/NMT). (Ch. E1, K3)

**CLB / logic cell** – the smallest building unit of an FPGA, usually consisting of a LUT
plus a flip-flop; many of them together form the configurable logic. (Ch. 2, H1)

**CLINT** (Core-Local Interruptor) – provides the machine timer and software interrupt.

**CSR** (Control and Status Register) – special register for system control (status,
traps, MMU …).


## D

**Device Tree** – a tree description of the hardware (CPUs, memory, devices, their
addresses and interrupts) that the kernel reads instead of having it fixed-compiled in.
Binary form = DTB, source form = DTS. (Ch. 18, 20)

**DFF** (D flip-flop) – stores 1 bit; takes over the input on each clock edge.

**DTB / DTS** (Device Tree Blob / Source) – description of the hardware for the kernel
(binary / text form).


## E

**earlycon** – early kernel console, even before the real driver loads; for us
`earlycon=sbi`.

**ecall** (Environment Call) – an instruction that deliberately triggers a trap into the
next privilege level; from S-mode it lands at the SBI (M-mode), from U-mode at the kernel
(syscall). (Ch. 16, V4)

**ELF** (Executable and Linkable Format) – the standard file format for programs and
object files under Linux; contains code/data segments, symbols and the entry address.
(Ch. G7, G8)

**Exception** – a synchronous trap triggered by the currently running instruction
(e.g. invalid access, `ecall`, page fault). Counterpart to the asynchronous interrupt.
(Ch. 10, G11)


## F

**FAT12 / FAT32** – simple file systems (File Allocation Table) with a table that links
clusters into file chains; FAT12 on small media, FAT32 on larger ones. Used for SD cards
in the project. (Ch. K8)

**Flash** – non-volatile memory that retains data without power; on the board the
bitstream that configures the FPGA at power-on resides there. (Ch. G6, H1)

**fmax** – maximum clock frequency at which a design still works reliably.

**FPGA** (Field Programmable Gate Array) – configurable hardware made of LUTs, DFFs and
programmable connections.

**Frame** – the data unit at the Ethernet level: preamble, destination/source MAC,
type/length, payload and CRC. (Ch. E4)

**FSM** (Finite State Machine) – state machine; the basic pattern of almost all building
blocks here.


## G

**gowin_pack** – the tool of the open-source chain that packs the finished bitstream
(`.fs`) for Gowin FPGAs from the place-and-route result. (Ch. 4, S4)


## H

**Hart** (Hardware Thread) – a RISC-V execution thread (for us exactly one, hart ID 0).

**Heartbeat** – in CANopen a regularly sent status message of a node; if it stops, the
node is considered failed. (Ch. E1)

**hvc0** – virtual console that Linux can operate via the SBI.


## I

**initramfs** – a small file system embedded in the kernel that contains the first program
(`/init`).

**Interrupt** – an asynchronous signal from outside (timer, device) that causes the CPU to
interrupt the running work and jump to a handling routine. (Ch. 12, G11)

**ISA** (Instruction Set Architecture) – the instruction set (here RV32IMA).


## K

**Kernel module** – a reloadable code part of the Linux kernel (`.ko`) that can be hooked
in at runtime (`insmod`); must match the kernel (see vermagic). (Ch. S7)


## L

**Linker** – the tool that assembles compiled object files into a finished program,
resolving addresses and symbols in the process. (Ch. G8)

**Linker script** – a file that prescribes to the linker which addresses code, data and
BSS are placed at; indispensable with bare-metal, because no loader takes care of that.
(Ch. G8, 15)

**LUT** (Look-Up-Table) – FPGA basic cell; realizes any logic function of a few inputs as
a table.


## M

**MEIP** (Machine External Interrupt Pending) – the bit/signal that indicates an external
interrupt (via the PLIC) in M-mode. (Ch. 12)

**MMU** (Memory Management Unit) – translates virtual to physical addresses.

**mret / sret** – return from a trap to M-mode or S-mode respectively.

**MTIP** (Machine Timer Interrupt Pending) – indicates that the machine timer of the CLINT
has reached its compare time (`mtimecmp`). (Ch. 12, V5)


## N

**nextpnr** – the place-and-route tool of the open-source chain; it places the synthesized
cells on the FPGA and routes the connections. (Ch. 4)


## O

**openFPGALoader** – the tool that transfers the finished bitstream into the FPGA or into
the board's flash. (Ch. 4, S4)


## P

**Page** – memory unit of the MMU (with Sv32: 4 KB).

**Page Fault** – a trap triggered when an access hits a non-existent or improperly
permitted page; the kernel then decides what to do. (Ch. 11, G12)

**Page Fault** – access to a page that is not/wrongly mapped.

**PC** (Program Counter) – points to the next instruction.

**Pipeline** – overlapping instruction processing (faster, more complex); our core is
*multicycle*, not pipelined.

**Place & Route** – the step after synthesis: the cells are placed at concrete FPGA
positions and wired (for us nextpnr). (Ch. 4)

**PLIC** (Platform-Level Interrupt Controller) – collects external interrupts.

**PLL** (Phase-Locked Loop) – clock multiplier/phase shifter in the FPGA.

**Port** – a 16-bit number that, with TCP/UDP, addresses a service on a host (e.g. 80 for
HTTP); only IP + port name an endpoint uniquely. (Ch. E4, E5)

**PTE** (Page Table Entry) – page table entry (physical page + permission flags).


## R

**RISC-V** – open, modular RISC instruction set architecture.

**rPLL** – the concrete PLL in the Gowin FPGA that generates the working clocks from the
27 MHz crystal; it also delivers the phase-shifted SDRAM clock. (Ch. V9)

**RV32IMA** – our instruction set: 32-bit integer base (I) plus multiplication/division
(M) plus atomics (A). (Ch. 6, 7–9)


## S

**satp** – CSR that controls the MMU (mode + root page table).

**SBI** (Supervisor Binary Interface) – firmware interface (M-mode) for the kernel; the
"BIOS" of RISC-V.

**SDRAM** (Synchronous DRAM) – clock-synchronous dynamic main memory; needs refresh and a
command choreography.

**SoC** (System-on-Chip) – CPU + peripherals + memory connection on one chip.

**SPI** (Serial Peripheral Interface) – a fast, clock-synchronous bus with separate lines
for the outbound (MOSI) and return (MISO) directions, clock (SCLK) and chip select (CS).
Connects, among others, the W5500 and SD card. (Ch. E2, K7, K9)

**SRAM** (Static RAM) – fast memory made of flip-flop cells; holds data without refresh,
but needs a lot of area. Available in the FPGA as BSRAM. (Ch. G6)

**Sv32** – the 32-bit translation scheme of RISC-V (two-level page tables).

**Synthesis** – translation of Verilog into FPGA cells (yosys).

**Syscall** (system call) – the request of a user program to the kernel for a service
(read a file, get the time …), triggered via `ecall` from U-mode. (Ch. 20, G13)


## T

**text_offset** – field in the image header: where in RAM the kernel should reside
(usually 2 MB).

**TLB** (Translation Lookaside Buffer) – cache for MMU translations; our MMU has *none*
(deliberate simplification).

**Trap** – controlled jump into a higher level (by exception or interrupt).


## U

**UART** – serial interface (our console, 115200 8N1).


## V

**VCO** (Voltage-Controlled Oscillator) – the tunable oscillator at the heart of a PLL;
the control loop pulls its frequency to the desired multiple of the reference clock.
(Ch. V9)

**vDSO** – small library that the kernel maps into every process; needs a Linux toolchain
when building.

**Verilog** – hardware description language; describes circuits, not a program.

**vermagic** – a signature in the kernel module that records version and build options; if
it does not match the running kernel, the module is rejected. (Ch. S7)

**virtual / physical address** – the virtual address is used by the program, the physical
one points to real RAM; the MMU converts one into the other. (Ch. 11, G12)

**volatile** – C keyword: "do not optimize this memory location away" (mandatory for
hardware registers).

**VPN** (Virtual Page Number) – the upper bits of a virtual address to be translated.


## W

**W5500** – the project's hardware TCP/IP chip: it handles Ethernet and the TCP/IP stack
itself and is addressed by the CPU via SPI as a set of sockets (offload). (Ch. E4, K9)

**wire / reg** – Verilog signal types: wire (combinational) / assignable signal
(often a register).


## Y

**yosys** – the open-source synthesis tool that translates Verilog into the cells of the
FPGA; the first step before nextpnr and gowin_pack. (Ch. 4)

**yosys / nextpnr / gowin_pack / openFPGALoader** – the open-source tool chain:
synthesis / place-and-route / bitstream / flashing.
