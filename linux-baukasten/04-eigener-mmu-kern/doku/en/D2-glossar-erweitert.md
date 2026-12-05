# D2 – Glossary, extended

This second glossary extends [Glossary D](D-glossar.md) with terms still missing
there – above all from the newer chapters on networking (W5500, TCP/IP),
peripherals (CAN/CANopen, SPI, I2C, I2S, PWM, SD card), memory technology, the
Sv32 MMU in detail, and the SoC bus fabric. The terms are grouped alphabetically by
first letter. Each explanation is kept short (1–3 sentences); in
parentheses it says where in the book the term is treated in more detail.

Project facts that keep coming up: our core is an **RV32IMA**
(32-bit, integer + Mul/Div + atomics), the MMU speaks **Sv32**, the Ethernet chip
is a **W5500**, the base clock comes from a **27 MHz** crystal, and our
simplified MMU has **neither a TLB nor a cache**.

---

## A

**AMO** (Atomic Memory Operation) – atomic read-modify-write instructions of the
A extension (e.g. `amoadd.w`, `amoswap.w`); the CPU reads, combines, and writes
back in one indivisible step. (Ch. 9, V6)

**ARP** (Address Resolution Protocol) – determines, on the local network, the
MAC address belonging to an IP address by asking via broadcast "who has
IP x.x.x.x?". Only then can an Ethernet frame go to the right recipient. (Ch. E4)

**Address decoding** – the logic in the SoC top that decides, based on the upper address bits,
which device (RAM, UART, CLINT …) answers a bus access.
(Ch. 14, V7)

**Arbiter** – circuit that, with several simultaneous requesters (e.g.
instruction and data access), decides who gets the bus next.
(Ch. 14)

**Assert / Deassert** – setting a signal to its active resp. inactive level;
for active-low signals (often with `_n`), "asserted" = low. (Ch. G4)

## B

**Baud rate** – the number of symbol/bit changes per second of a serial
connection; at the UART it, together with the clock, determines the divider. Our
console runs at 115200 baud (8N1). (Ch. K11, E2)

**BPB** (BIOS Parameter Block) – the header area of the first sector of a
FAT file system; it contains the sector size, cluster size, number of FATs, and where the
root directory lies. (Ch. K8)

**Broadcast** – a frame/packet that goes to all participants of a network segment;
the destination MAC `ff:ff:ff:ff:ff:ff` is the broadcast address (used by ARP).
(Ch. E4)

**Burst** – several consecutive memory accesses after only one
address specification; SDRAM efficiently delivers several data words one after another this way.
(Ch. 13, V3)

**Byte enable / wstrb** – control bits that, on a write access, specify which
individual bytes of a data word are actually written. On the word bus
the signal is often called `wstrb` (write strobe); on the SDRAM, DQM takes on this role.
(Ch. 14, V7)

## C

**Cache** – fast intermediate storage for frequently used data/instructions, which bridges the
gap between CPU speed and RAM latency. Our core deliberately has
**no** cache (simplicity before speed). (Ch. G9)

**CAN bus** (Controller Area Network) – robust, differential two-wire bus
(CAN_H/CAN_L) with arbitration over the message ID; originally from the
automobile, widespread in automation. (Ch. E1, K3)

**CANopen** – an application protocol on top of CAN that makes devices addressable
in a standardized way (object dictionary, services such as SDO/PDO/NMT). (Ch. E1, K3)

**CLB / logic cell** – the smallest building unit of an FPGA, usually from a LUT plus a
flip-flop; many of them together make up the configurable logic. (Ch. 2, H1)

**COB-ID** (Communication Object Identifier) – the 11-bit ID of a CANopen telegram;
it encodes both the function (e.g. SDO, PDO, heartbeat) and the node number. (Ch. E1)

**CRC** (Cyclic Redundancy Check) – a checksum via polynomial division, with which
transmissions (Ethernet frames, CAN, SD card) are checked for bit errors.
(Ch. E1, K8, K9)

**CSR** (Control and Status Register) – special register for system control (status,
traps, MMU, timer); addressed with its own instructions (`csrr`, `csrw` …).
(Ch. 10, V5)

## D

**Device Tree** – a tree description of the hardware (CPUs, memory, devices, their
addresses and interrupts) that the kernel reads instead of having it
compiled in. Binary form = DTB, source form = DTS. (Ch. 18, 20)

**DQM** (Data Mask) – SDRAM byte mask: on a write, it allows individual bytes
to be masked out, and thus serves as the SDRAM's byte enable. (Ch. 13, V3)

**Three-Way Handshake** – TCP's connection setup in
three steps: SYN → SYN/ACK → ACK; after that the connection is up. (Ch. E4, E5)

**DRAM** (Dynamic RAM) – memory that holds each bit in a tiny capacitor;
cheap and dense, but it must be refreshed regularly (refresh). (Ch. G6)

**DSP block** – a fixed hardware multiplier (often with an adder) in the FPGA; faster
and more economical than a multiplier built from LUTs. (Ch. 2, H1)

**DTB / DTS** → see Device Tree.

## E

**ecall** (Environment Call) – an instruction that deliberately triggers a trap into the next
privilege level; from S-Mode it lands at the SBI (M-Mode), from U-Mode at the
kernel (syscall). (Ch. 16, V4)

**ELF** (Executable and Linkable Format) – the standard file format for programs
and object files under Linux; contains code/data segments, symbols, and the
entry address. (Ch. G7, G8)

**Ethernet** – the most widespread technology for local networks; data travels in frames
with destination/source MAC and checksum. In our case a W5500 handles the
Ethernet hardware. (Ch. E3, E4)

**Exception** – a synchronous trap triggered by the currently running instruction
(e.g. an invalid access, `ecall`, page fault). Counterpart to the
asynchronous interrupt. (Ch. 10, G11)

## F

**FAT12 / FAT32** – simple file systems (File Allocation Table) with a table
that links clusters into file chains; FAT12 on small, FAT32 on larger
media. Used for SD cards in the project. (Ch. K8)

**Flash** – non-volatile memory that retains data without power; on the board
the bitstream that configures the FPGA at power-on lives there. (Ch. G6, H1)

**fmax** – the maximum clock frequency at which a design still meets
the timing constraints; it's determined by the critical path. (Ch. G5, V9)

**Frame** – the data unit at the Ethernet level: preamble, destination/source MAC,
type/length, payload, and CRC. (Ch. E4)

## G

**Gateway** – the router on the local network to which packets go whose destination lies
outside your own subnet. Without a gateway, communication stays local. (Ch. E4)

**gowin_pack** – the tool of the open-source chain that packs the finished bitstream
(`.fs`) for Gowin FPGAs from the place & route result. (Ch. 4, S4)

## H

**Handshake (req/ready)** – a two-signal protocol with which sender and receiver
coordinate a transfer: one shows with `req`/`valid` "I have something", the
other with `ready` "I take it". This way both sides don't have to be equally fast.
(Ch. G10, V7)

**Hart** (Hardware Thread) – an independent RISC-V execution thread; our SoC
has exactly one (hart ID 0). (Ch. 6)

**Heartbeat** – in CANopen, a regularly sent status message of a node;
if it fails to come, the node is considered failed. (Ch. E1)

**Hold time** – the minimum time a data input must remain stable after the clock edge
for a flip-flop to latch reliably (counterpart to setup time).
(Ch. G5)

**HTTP** (HyperText Transfer Protocol) – the web's text protocol (request with
`GET /…`, response with status line, headers, and body); usually runs over TCP on
port 80. Our mini web server speaks HTTP. (Ch. E4, E5)

## I

**I2C** (Inter-Integrated Circuit) – a two-wire bus (SDA data, SCL clock) with
addressing, to which several slow chips (sensors, EEPROMs) can be attached.
(Ch. E2, K7)

**I2S** (Inter-IC Sound) – a serial interface specifically for digital
audio data (bit clock, word clock/LRCLK, data line). (Ch. E2, K7)

**ICMP** (Internet Control Message Protocol) – IP's "reporting protocol" for
diagnostics and errors; the best-known service is ping (echo request/reply).
(Ch. E4)

**Interrupt** – an asynchronous signal from outside (timer, device) that causes the CPU
to interrupt the current work and jump to a handler routine. (Ch. 12, G11)

**IOBUF** – a bidirectional I/O driver in the FPGA for pins that alternately send
and receive (e.g. SDRAM data); an enable signal switches between driving and
high-impedance. (Ch. 13, V7)

**IP address** – the logical address of a device on the network (IPv4: four bytes like
`192.168.1.50`); it stays the same even when the MAC differs. (Ch. E4)

## K

**Kernel module** – a reloadable code part of the Linux kernel (`.ko`) that can be bound in
at runtime (`insmod`); it must match the kernel (see
vermagic). (Ch. S7)

**Critical path** – the longest signal path between two flip-flops in a design;
it determines how high the clock may be at most (fmax). (Ch. G5, V9)

## L

**lr/sc** (Load-Reserved / Store-Conditional) – an instruction pair of the A extension:
`lr` reserves an address, `sc` writes successfully only if
no one has changed the location in between. A basic building block for lock-free
synchronization. (Ch. 9, V6)

**Linker** – the tool that assembles compiled object files into a finished program
and resolves addresses and symbols in the process. (Ch. G8)

**Linker script** – a file that prescribes to the linker at which addresses code,
data, and BSS are placed; indispensable in bare metal, because no loader
takes care of it. (Ch. G8, 15)

**LUT** (Look-Up Table) – the FPGA base cell; it realizes an arbitrary
logic function of a few inputs as a stored truth table. (Ch. 2)

## M

**MAC address** – the globally unique 6-byte hardware address of a
network interface; it addresses devices at the Ethernet level before IP comes
into play. (Ch. E4)

**Memory-mapped I/O** (MMIO) – a technique in which device registers are read and written
like normal memory addresses; this way no separate
I/O instructions are needed. In C, accesses must be `volatile`. (Ch. G10, 14)

**MEIP** (Machine External Interrupt Pending) – the bit/signal that indicates an external
interrupt (via the PLIC) in M-Mode. (Ch. 12)

**mret / sret** – return instructions from a trap to M- resp. S-Mode; they restore
the saved privilege level and the program counter. (Ch. 10, V5)

**MSIP** (Machine Software Interrupt Pending) – indicates a software interrupt
that the CLINT triggers via a write access (e.g. for inter-core communication). (Ch. 12)

**MTIP** (Machine Timer Interrupt Pending) – indicates that the CLINT's machine timer
has reached its compare time (`mtimecmp`). (Ch. 12, V5)

**MXR** (Make eXecutable Readable) – a bit in `sstatus` that makes readable what is marked as
execute-only; one of the MMU access rules alongside SUM. (Ch. 11)

## N

**nextpnr** – the place & route tool of the open-source chain; it places the
synthesized cells on the FPGA and routes the connections. (Ch. 4)

**NMT** (Network Management) – the CANopen service that switches nodes into operating states
(e.g. pre-operational, operational, stopped). (Ch. E1)

**-nostdlib / freestanding** – a compilation mode without a standard library and
startup code; necessary in bare metal, because there is no operating system that calls `main`.
(Ch. 15, G8)

## O

**Offload** – the delegation of network tasks (TCP/IP stack, checksums) from the
processor to a dedicated chip. The W5500 is such a hardware TCP/IP offload:
the CPU only addresses sockets anymore. (Ch. E4, K9)

**openFPGALoader** – the tool that transfers the finished bitstream into the FPGA resp. into the
board's flash. (Ch. 4, S4)

## P

**Page Fault** – a trap triggered when an access hits
a non-existent or incorrectly permitted page; the kernel then decides
what to do. (Ch. 11, G12)

**PDO** (Process Data Object) – in CANopen the fast, short payload transfer
without acknowledgment, for cyclic process values. Counterpart to the acknowledged SDO. (Ch. E1)

**PLIC** (Platform-Level Interrupt Controller) – collects external device interrupts,
prioritizes them, and reports them to the CPU (MEIP). (Ch. 12, K5)

**Port** – a 16-bit number that, with TCP/UDP, addresses a service on a host
(e.g. 80 for HTTP); only IP + port name an endpoint uniquely.
(Ch. E4, E5)

**Privilege level (M/S/U)** – the three levels of RISC-V: Machine (firmware/SBI),
Supervisor (kernel), and User (programs); higher levels may do more. (Ch. 10)

**PTE** (Page Table Entry) – a page table entry; contains the physical
page number and flags (valid, readable/writable/executable, user, A/D).
(Ch. 11, V2)

**PWM** (Pulse Width Modulation) – a square-wave signal with an adjustable duty cycle;
via the average value, brightness, motor speed, etc. can be controlled. (Ch. E2, K7)

**Place & Route** – the step after synthesis: the cells are placed on concrete
FPGA positions and wired (in our case nextpnr). (Ch. 4)

## R

**Refresh** – the regular refreshing of the DRAM/SDRAM cells, so that the
capacitor charge isn't lost; the controller must interleave it
in time. (Ch. 13, V3)

**Register ABI** – the naming convention of the RISC-V registers (`a0`–`a7` arguments,
`t` registers volatile, `s` registers preserved, `sp`, `ra` …); a pure software agreement.
(Ch. 6, G7)

**rPLL** – the concrete PLL in the Gowin FPGA that generates the working clocks from the
27 MHz crystal; it also delivers the phase-shifted SDRAM clock. (Ch. V9)

**RV32IMA** – our instruction set: 32-bit integer base (I) plus multiply/divide
(M) plus atomics (A). (Ch. 6, 7–9)

## S

**satp** (Supervisor Address Translation and Protection) – the CSR that controls the MMU:
mode (bare or Sv32) and the physical address of the root page table.
(Ch. 11, V2)

**SBI** (Supervisor Binary Interface) – the firmware interface in M-Mode that the
kernel calls via `ecall` (console, timer, reboot); the "BIOS" of RISC-V. (Ch. 16)

**SDO** (Service Data Object) – in CANopen the acknowledged access to entries of the
object dictionary, e.g. for configuring a node. (Ch. E1)

**SDRAM** (Synchronous DRAM) – clock-synchronous dynamic main memory; needs
refresh and a fixed command choreography (ACTIVATE, READ/WRITE, PRECHARGE).
In our case 8 MB on our own controller. (Ch. 13, V3)

**Setup time** – the minimum time a data input must be stable before the clock edge
for a flip-flop to latch safely. (Ch. G5)

**SHA-256 / SHA-256d** – a cryptographic hash function with 256-bit output;
"d" (double) means twofold application, as with Bitcoin mining. (see
the Bitcoin miner part)

**Socket** – the programming interface for network connections: an endpoint of
IP address and port over which data is sent and received. (Ch. E5)

**SPI** (Serial Peripheral Interface) – a fast, clock-synchronous bus with
separate lines for the outbound (MOSI) and return (MISO) direction, clock (SCLK), and
chip select (CS). Connects, among others, the W5500 and the SD card. (Ch. E2, K7, K9)

**SRAM** (Static RAM) – fast memory of flip-flop cells; holds data without
refresh but needs a lot of area. Available in the FPGA as BSRAM. (Ch. G6)

**Subnet mask** – separates an IP address into network and host portions and thus decides
whether a destination lies in your own subnet (then directly) or goes via the gateway.
(Ch. E4)

**SUM** (permit Supervisor User Memory access) – a bit in `sstatus` that allows the kernel
to access user pages; otherwise this is locked for protection. (Ch. 11)

**Syscall** – a user program's request to the kernel for a
service (read a file, get the time …), triggered via `ecall` from U-Mode. (Ch. 20,
G13)

**Synthesis** – the first toolchain step: Verilog is translated into FPGA cells (LUTs, DFFs,
DSPs) (in our case yosys). (Ch. 4)

## T

**TCP** (Transmission Control Protocol) – a connection-oriented,
reliable transport protocol: it numbers data, acknowledges, and resends
what's lost. The basis for HTTP. (Ch. E4, E5)

**TLB** (Translation Lookaside Buffer) – a cache for already computed
MMU translations; our Sv32 MMU deliberately has **none** and walks the
page table fresh on every access. (Ch. 11, G12)

**Trap** – the umbrella term for the controlled jump into a higher level, whether
triggered by an exception (synchronous) or an interrupt (asynchronous). (Ch. 10, V5)

## U

**UART** (Universal Asynchronous Receiver/Transmitter) – the serial interface
without a clock line; sender and receiver must know the same baud rate. Our
console: 115200 8N1. (Ch. K11, E2)

**UDP** (User Datagram Protocol) – a connectionless, unsecured
transport protocol: fast and simple, but without acknowledgment or
ordering guarantee. (Ch. E4)

## V

**VCO** (Voltage-Controlled Oscillator) – the tunable oscillator at the heart
of a PLL; the control loop pulls its frequency to the desired multiple of the
reference clock. (Ch. V9)

**vermagic** – a signature in the kernel module that records the version and build options;
if it doesn't match the running kernel, the module is rejected. (Ch. S7)

**virtual / physical address** – the virtual address is what the program uses, the
physical one points to real RAM; the MMU converts one into the other. (Ch. 11,
G12)

**volatile** – a C keyword that forbids the compiler from optimizing away or reordering accesses to a
memory location; mandatory for MMIO registers.
(Ch. G10)

## W

**W5500** – the project's hardware TCP/IP chip: it handles Ethernet and the
TCP/IP stack itself and is addressed by the CPU over SPI as a set of sockets
(offload). (Ch. E4, K9)

**wstrb** → see Byte enable.

## Y

**yosys** – the open-source synthesis tool that translates Verilog into the FPGA's
cells; the first step before nextpnr and gowin_pack. (Ch. 4)

---

*See also the fundamental [Glossary D](D-glossar.md), and back to the
[table of contents](00-index.md).*
