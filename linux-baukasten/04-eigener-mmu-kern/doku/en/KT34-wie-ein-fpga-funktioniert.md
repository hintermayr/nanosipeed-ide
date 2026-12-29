# KT34 – How an FPGA Works

[T3.5](T3-prozessor-architektur.md) names LUT4, DFF, BSRAM and DSP. This appendix explains
more thoroughly *what* an FPGA is and *how* real, configurable logic arises from Verilog – the
foundation on which all the hardware in this volume stands.

## KT34.1 – The basic idea: programmable wiring

A normal chip (ASIC) has fixed gates, wired once during manufacturing. An **FPGA**
(field-programmable gate array) instead has a sea of **configurable** building blocks and
**programmable connections**. A bitstream sets both – with that, the FPGA "becomes" any
arbitrary digital circuit, over and over again.

## KT34.2 – The LUT: a universal gate

The heart is the **look-up table (LUT)**. A LUT4 has 4 inputs and stores a
16-entry truth table – it can thus be **any** logic function of 4 bits:

```
Eingänge a b c d  →  Adresse in eine 16-Bit-Tabelle  →  1 Ausgang
Beispiel "a UND b": Tabelle = 1 nur dort, wo a=b=1, sonst 0
Beispiel "a XOR b XOR c": andere 16-Bit-Tabelle
```

More complex functions (a 32-bit adder, a multiplexer) arise by the synthesis chaining many
LUTs. "LUT4 utilization 48 %" ([T4.6](T4-npu-hardware.md)) means: just under half of the
~20,700 LUTs of the GW2AR are occupied.

## KT34.3 – Flip-flops: the clock makes state

A LUT alone is stateless (combinational). For registers, counters, state machines
you need **flip-flops (DFF)** – 1-bit memories that latch their input on every clock edge.
A Verilog `reg [31:0] acc;` inside an `always @(posedge clk)` becomes 32 DFFs.
LUT + DFF together in one "logic cell" are the universal building block: arbitrary logic, stored
on the clock when needed.

## KT34.4 – Special blocks: BSRAM and DSP

Some things would be too expensive out of LUTs, so there are hard-wired blocks:

- **BSRAM** – small fast memories (our BRAM, caches, the NPU scratchpads). A
  Verilog array like `reg [31:0] amem[0:63]` becomes BSRAM, not hundreds of DFFs.
- **DSP** – fast multipliers/adders (they carry the NPU MAC,
  [KT6](KT6-dsp-bloecke-gw2ar.md)). `a*b` becomes a DSP, not a mountain of LUTs.

The synthesis picks the fitting resource automatically – this is called **inference** (not to be
confused with ML inference!).

## KT34.5 – The routing: programmable wires

Between all the blocks lies a mesh of lines with **programmable switch points**. The
place-and-route tool ([T3.5](T3-prozessor-architektur.md)) decides *which* blocks are used
(place) and *how* they are wired (route). Routing is often the real bottleneck:
when the chip is full (LUT4 93 % with NPU+forwarding, [T4.6](T4-npu-hardware.md)), the
routing finds no path anymore – the placement fails.

## KT34.6 – How the clock determines the speed

Between two clock edges a signal must travel from one DFF through all LUTs to the next DFF.
The **longest such path** (critical path) determines the maximum clock:

```
Fmax = 1 / (Verzögerung des kritischen Pfads)
Beispiel: kritischer Pfad 28 ns → Fmax ≈ 35,7 MHz  (unser Monitor-Board)
```

More LUTs in series = longer path = lower Fmax. That is why **pipelining** (inserting DFFs,
cutting the path) lowers the critical path – at the cost of one additional
clock of latency. Exactly the trade from volume 3 (forwarding: fewer clock cycles, but lower Fmax).

## KT34.7 – From Verilog to the configured chip

```mermaid
flowchart LR
  V["Verilog"] -->|"yosys: synthesis"| N["netlist<br/>LUT/DFF/BSRAM/DSP"]
  N -->|"nextpnr: place & route"| P["placed, routed cells<br/>+ timing (Fmax)"]
  P -->|gowin_pack| B["bitstream .fs"]
  B -->|openFPGALoader| F["FPGA configured → runs"]
```

The bitstream is, in the end, nothing but a huge collection of configuration bits: *what* is in
each LUT table, *which* DFFs are active, *which* switch points in the routing are closed. Load
it, and the FPGA "becomes" our circuit. With the next bitstream it becomes something else.

## KT34.8 – Why an FPGA for this project?

Fabricating a RISC-V core with NPU as an ASIC costs hundreds of thousands and months. On an
FPGA (a ~€30 board) you load a new version in seconds. For learning, experimenting and
small batches this is ideal – you hold real, self-built hardware in your hand, without a
chip factory. That is exactly what makes this book project possible at all.

> 🦣 **The lesson of this appendix.** An FPGA is a sea of LUTs (universal gates), DFFs
> (clocked state), BSRAM and DSP, connected by programmable routing. The toolchain
> maps Verilog onto it, the bitstream sets everything up, and the critical path determines the
> clock. That is why you can build a whole Linux processor including an NPU on a tiny board yourself –
> and reinvent it as often as you like.
