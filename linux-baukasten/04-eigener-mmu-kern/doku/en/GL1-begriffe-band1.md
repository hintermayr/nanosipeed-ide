# Terms in Volume 1

Short explanations of the technical terms used in Volume 1 ("From Transistor to CPU") (1–3 sentences, with a chapter reference in parentheses). For the complete, cross-volume Glossary see Volume 3 (Glossary D / D2).


## 0-9/Special characters

**-nostdlib / freestanding** – Compilation mode without a standard library and
startup code; needed in bare-metal because there is no operating system that calls
`main`. (Ch. 15, G8)


## A

**ABI** (Application Binary Interface) – Convention for which registers have which
role (e.g. `a0`–`a7` = arguments). A software agreement, not hardware.

**Address decoding** – the logic in the SoC top that, based on the upper address
bits, decides which device (RAM, UART, CLINT …) responds to a bus access.
(Ch. 14, V7)

**ALU** (Arithmetic Logic Unit) – the CPU's arithmetic unit (add, AND, shift …).

**AMO** (Atomic Memory Operation) – atomic read-modify-write instructions of the
A-Extension.

**Arbiter** – circuit that, when several requesters are active at once (e.g.
instruction and data access), decides who gets the bus next.
(Ch. 14)


## B

**Bare-Metal** – programming without an operating system and without a standard library.

**Baud rate** – number of symbol/bit transitions per second of a serial
connection; for the UART it, together with the clock, determines the divisor. Our
console runs at 115200 baud (8N1). (Ch. K11, E2)

**Bitstream** – the configuration file (`.fs`) that turns the FPGA into the desired
circuit.

**BRAM / BSRAM** – block RAM: ready-made memory blocks in the FPGA (~2 KB each).

**BSS** – memory area for uninitialized global variables (must be 0).

**Burst** – several consecutive memory accesses after only one
address specification; SDRAM thus delivers several data words in a row efficiently.
(Ch. 13, V3)

**Byte-Enable / wstrb** – control bits that, on a write access, indicate which
individual bytes of a data word are actually written. On the word bus
the signal is often called `wstrb` (write strobe); on SDRAM, DQM takes on this role.
(Ch. 14, V7)


## C

**Cache** – fast intermediate memory for frequently used data/instructions that bridges the
gap between CPU speed and RAM latency. Our core deliberately has
**no** cache (simplicity before speed). (Ch. G9)

**CANopen** – an application protocol on top of CAN that makes devices addressable
in a standardized way (object dictionary, services such as SDO/PDO/NMT). (Ch. E1, K3)

**CLB / logic cell** – the smallest building block of an FPGA, usually a LUT plus a
flip-flop; many of them together make up the configurable logic. (Ch. 2, H1)

**CLINT** (Core-Local Interruptor) – provides the machine timer and software interrupt.

**CRC** (Cyclic Redundancy Check) – a checksum via polynomial division, with which
transmissions (Ethernet frames, CAN, SD card) are checked for bit errors.
(Ch. E1, K8, K9)

**CSR** (Control and Status Register) – special register for system control
(status, traps, MMU …).


## D

**DFF** (D-flip-flop) – stores 1 bit; latches the input on every clock edge.

**DQM** (Data Mask) – SDRAM byte mask: allows byte-precise writing.

**DRAM** (Dynamic RAM) – memory that holds each bit in a tiny capacitor;
cheap and dense, but must be refreshed regularly (refresh). (Ch. G6)

**DSP block** – ready-made hardware multiplier in the FPGA.

**DTB / DTS** (Device Tree Blob / Source) – description of the hardware for the
kernel (binary / text form).


## E

**ecall** (Environment Call) – an instruction that deliberately triggers a trap into the next
privilege level; from S-mode it lands at the SBI (M-mode), from U-mode at the
kernel (syscall). (Ch. 16, V4)

**ELF** (Executable and Linkable Format) – the standard file format for programs
and object files under Linux; contains code/data segments, symbols and the
entry address. (Ch. G7, G8)

**Ethernet** – the most widespread technology for local networks; data travels in frames
with destination/source MAC and a checksum. In our case a W5500 handles the
Ethernet hardware. (Ch. E3, E4)

**Exception** – a synchronous trap triggered by the currently running instruction
(e.g. invalid access, `ecall`, page fault). The counterpart to the
asynchronous interrupt. (Ch. 10, G11)


## F

**FAT12 / FAT32** – simple file systems (File Allocation Table) with a table
that links clusters into file chains; FAT12 on small, FAT32 on larger
media. Used for SD cards in the project. (Ch. K8)

**Flash** – non-volatile memory that retains data without power; on the board
it holds the bitstream that configures the FPGA at power-on. (Ch. G6, H1)

**fmax** – maximum clock frequency at which a design still works reliably.

**FPGA** (Field Programmable Gate Array) – configurable hardware made of LUTs, DFFs
and programmable interconnect.

**Frame** – the data unit at the Ethernet level: preamble, destination/source MAC,
type/length, payload and CRC. (Ch. E4)

**FSM** (Finite State Machine) – state machine; the basic pattern of almost all
building blocks here.


## G

**Gateway** – the router in the local network to which packets go whose destination lies
outside your own subnet. Without a gateway, communication stays local. (Ch. E4)

**gowin_pack** – the tool of the open-source chain that packs the finished bitstream
(`.fs`) for Gowin FPGAs from the place-and-route result. (Ch. 4, S4)


## H

**Hart** (Hardware Thread) – a RISC-V execution thread (in our case exactly one,
hart ID 0).

**Heartbeat** – in CANopen a regularly sent status message of a node;
if it stops, the node is considered failed. (Ch. E1)

**Hold time** – the minimum time a data input must remain stable after the clock edge
so that a flip-flop latches reliably (the counterpart to the setup time).
(Ch. G5)

**HTTP** (HyperText Transfer Protocol) – the text protocol of the web (request with
`GET /…`, response with a status line, headers and body); usually runs over TCP on
port 80. Our mini web server speaks HTTP. (Ch. E4, E5)


## I

**I2C** (Inter-Integrated Circuit) – a two-wire bus (SDA data, SCL clock) with
addressing, on which several slow chips (sensors, EEPROMs) can hang.
(Ch. E2, K7)

**I2S** (Inter-IC Sound) – a serial interface specifically for digital
audio data (bit clock, word clock/LRCLK, data line). (Ch. E2, K7)

**Immediate** – a constant embedded in the instruction.

**initramfs** – a small file system embedded in the kernel that contains the
first program (`/init`).

**Interrupt** – an asynchronous signal from outside (timer, device) that causes the CPU
to interrupt its current work and jump to a handler
routine. (Ch. 12, G11)

**IOBUF** – bidirectional I/O driver (for pins that transmit *and* receive, e.g.
SDRAM data).

**IP address** – the logical address of a device on the network (IPv4: four bytes like
`192.168.1.50`); it stays the same even when the MAC differs. (Ch. E4)

**ISA** (Instruction Set Architecture) – the instruction set (here RV32IMA).


## K

**Kernel module** – a loadable code part of the Linux kernel (`.ko`) that can be loaded at
runtime (`insmod`); must match the kernel (see
vermagic). (Ch. S7)

**Critical path** – the longest signal path between two flip-flops in a design;
it determines how high the clock may be at most (fmax). (Ch. G5, V9)


## L

**Linker** – the tool that joins compiled object files into a finished program
and in the process resolves addresses and symbols. (Ch. G8)

**Linker script** – a file that tells the linker at which addresses code,
data and BSS are placed; indispensable in bare-metal because no loader
does this. (Ch. G8, 15)

**lr/sc** (Load-Reserved / Store-Conditional) – an instruction pair of the A-Extension:
`lr` reserves an address, `sc` only writes successfully if
nobody changed the location in between. Basic building block for lock-free
synchronization. (Ch. 9, V6)

**LUT** (Look-Up-Table) – FPGA basic cell; realizes any logic function of a few
inputs as a table.


## M

**MEIP** (Machine External Interrupt Pending) – the bit/signal that indicates an external
interrupt (via the PLIC) in M-mode. (Ch. 12)

**Memory-mapped I/O** (MMIO) – technique in which device registers are read and written
like normal memory addresses; this way no dedicated
I/O instructions are needed. Accesses must be `volatile` in C. (Ch. G10, 14)

**MMU** (Memory Management Unit) – translates virtual into physical addresses.

**mret / sret** – return from a trap to M- or S-mode respectively.

**MSIP** (Machine Software Interrupt Pending) – indicates a software interrupt
triggered by the CLINT via a write access (e.g. for core-to-core communication). (Ch. 12)

**MTIP** (Machine Timer Interrupt Pending) – indicates that the CLINT's machine timer
has reached its compare time (`mtimecmp`). (Ch. 12, V5)

**MXR** (Make eXecutable Readable) – a bit in `sstatus` that makes readable what is
marked execute-only; one of the MMU access rules alongside SUM. (Ch. 11)


## N

**nextpnr** – the place-and-route tool of the open-source chain; it places the
synthesized cells on the FPGA and routes the connections. (Ch. 4)


## O

**openFPGALoader** – the tool that transfers the finished bitstream into the FPGA or into the
board's flash. (Ch. 4, S4)


## P

**Page** – memory unit of the MMU (with Sv32: 4 KB).

**Page Fault** – a trap triggered when an access hits
a nonexistent or wrongly permissioned page; the kernel then decides
what to do. (Ch. 11, G12)

**Page Fault** – access to a page that is not/incorrectly mapped.

**PC** (Program Counter) – points to the next instruction.

**Pipeline** – overlapping instruction processing (faster, more complex); our core
is *multi-cycle*, not pipelined.

**Place & Route** – the step after synthesis: the cells are placed at concrete
FPGA positions and wired (nextpnr in our case). (Ch. 4)

**PLIC** (Platform-Level Interrupt Controller) – collects external interrupts.

**PLL** (Phase-Locked Loop) – clock multiplier/phase shifter in the FPGA.

**Port** – a 16-bit number that, in TCP/UDP, addresses a service on a host
(e.g. 80 for HTTP); only IP + port name an endpoint uniquely.
(Ch. E4, E5)

**PTE** (Page Table Entry) – page table entry (physical page + permission flags).

**PWM** (Pulse Width Modulation) – a square-wave signal with an adjustable duty cycle;
via the average value, brightness, motor speed and the like can be controlled. (Ch. E2, K7)


## R

**Refresh** – the regular refreshing of the DRAM/SDRAM cells so that the
capacitor charge is not lost; the controller must insert it in time.
(Ch. 13, V3)

**Register ABI** – the naming convention of the RISC-V registers (`a0`–`a7` arguments,
`t` registers volatile, `s` registers preserved, `sp`, `ra` …); a pure software agreement.
(Ch. 6, G7)

**RISC-V** – open, modular RISC instruction set architecture.

**rPLL** – the concrete PLL in the Gowin FPGA that generates the working clocks from the
27-MHz crystal; it also supplies the phase-shifted SDRAM clock. (Ch. V9)

**RV32IMA** – our instruction set: 32-bit integer base (I) plus multiplication/division
(M) plus atomics (A). (Ch. 6, 7–9)


## S

**satp** – CSR that controls the MMU (mode + root page table).

**SBI** (Supervisor Binary Interface) – firmware interface (M-mode) for the
kernel; the "BIOS" of RISC-V.

**SDRAM** (Synchronous DRAM) – clock-synchronous dynamic main memory; needs
refresh and a command choreography.

**Setup time** – the minimum time a data input must be stable before the clock edge,
so that a flip-flop latches reliably. (Ch. G5)

**SHA-256 / SHA-256d** – a cryptographic hash function with 256-bit output;
"d" (double) means applied twice, as in Bitcoin mining. (see the
Bitcoin miner part)

**SoC** (System-on-Chip) – CPU + peripherals + memory interface on one chip.

**Socket** – the programming interface for network connections: an endpoint consisting of
IP address and port, through which data is sent and received. (Ch. E5)

**SPI** (Serial Peripheral Interface) – a fast, clock-synchronous bus with
separate lines for the outbound (MOSI) and return (MISO) direction, clock (SCLK) and
chip select (CS). Connects the W5500 and SD card, among others. (Ch. E2, K7, K9)

**SRAM** (Static RAM) – fast memory made of flip-flop cells; holds data without
refresh, but needs a lot of area. Available in the FPGA as BSRAM. (Ch. G6)

**SUM** (permit Supervisor User Memory access) – a bit in `sstatus` that allows the kernel
to access user pages; otherwise this is blocked for protection. (Ch. 11)

**Sv32** – the 32-bit translation scheme of RISC-V (two-level page tables).

**Synthesis** – translation of Verilog into FPGA cells (yosys).

**Syscall** – a user program's request to the kernel for a
service (read a file, get the time …), triggered via `ecall` from U-mode. (Ch. 20,
G13)


## T

**TCP** (Transmission Control Protocol) – a connection-oriented,
reliable transport protocol: it numbers data, acknowledges, and resends
what was lost. The basis for HTTP. (Ch. E4, E5)

**text_offset** – field in the image header: where in RAM the kernel should reside (usually
2 MB).

**TLB** (Translation Lookaside Buffer) – cache for MMU translations; our MMU has
*none* (a deliberate simplification).

**Trap** – controlled jump to a higher level (by exception or
interrupt).


## U

**UART** – serial interface (our console, 115200 8N1).

**UDP** (User Datagram Protocol) – a connectionless, unsecured
transport protocol: fast and simple, but without acknowledgment or
ordering guarantee. (Ch. E4)


## V

**VCO** (Voltage-Controlled Oscillator) – the tunable oscillator at the heart of
a PLL; the control loop pulls its frequency to the desired multiple of the
reference clock. (Ch. V9)

**vDSO** – small library that the kernel maps into every process; needs
a Linux toolchain when building.

**Verilog** – hardware description language; describes circuits, not a program.

**virtual / physical address** – the program uses the virtual address, the
physical one points to real RAM; the MMU converts one into the other. (Ch. 11,
G12)

**volatile** – C keyword: "do not optimize away this memory location" (mandatory
for hardware registers).

**VPN** (Virtual Page Number) – the upper bits of a virtual
address to be translated.


## W

**W5500** – the project's hardware TCP/IP chip: it handles Ethernet and the
TCP/IP stack itself and is addressed by the CPU over SPI as a set of sockets
(offload). (Ch. E4, K9)

**wire / reg** – Verilog signal types: wire (combinational) / assignable signal
(often a register).

**wstrb** → see Byte-Enable.


## Y

**yosys** – the open-source synthesis tool that translates Verilog into the cells of the FPGA;
the first step before nextpnr and gowin_pack. (Ch. 4)

**yosys / nextpnr / gowin_pack / openFPGALoader** – the open-source toolchain:
synthesis / place-and-route / bitstream / flashing.
