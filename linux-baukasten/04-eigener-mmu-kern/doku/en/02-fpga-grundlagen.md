# Chapter 2 – How an FPGA Works

Before we build a processor *inside* an FPGA, we must understand what an
FPGA actually is and how it "becomes" logic. This chapter is pure
background know-how – anyone who knows FPGAs may skip ahead.

## 2.1 The difference: processor vs. FPGA

A normal **processor** (CPU) is fixed hardware: its circuit is fixed,
and it executes *software* – a sequence of instructions that live in memory. You
change the behavior by loading different software.

An **FPGA** is different: it is *configurable hardware*. You do not change the
software, but the **circuit itself**. An FPGA is a sea of tiny,
programmable logic blocks and programmable connections between them.
When you load a configuration (the **bitstream**), the FPGA wires itself up the way
your design dictates – it *becomes* the circuit you described.

```
   Prozessor:                      FPGA:
   ┌────────────┐                  ┌────────────────────────┐
   │ feste      │  ◄── Software    │ konfigurierbare Zellen │ ◄── Bitstream
   │ Schaltung  │      (Befehle)   │ + Verbindungen         │     (die Schaltung
   └────────────┘                  └────────────────────────┘      selbst)
   Verhalten = welche              Verhalten = wie die Zellen
   Befehle man lädt                verschaltet sind
```

💡 **Background – the best of both worlds.** We use the FPGA to *build* a
CPU, on which software then runs again. The FPGA is thus the
"factory" that produces our processor; the processor then executes programs.
The FPGA itself conceptually disappears – what remains is "our chip".

## 2.2 The basic cell: Look-Up Table (LUT)

The heart of every FPGA is the **LUT** (Look-Up Table). It can
realize **any arbitrary logic function** of a small number of inputs.
On the GW2AR these are **LUT4**: four inputs, one output.

A LUT4 is basically a tiny memory with 2⁴ = **16 bits**. The four
inputs form a 4-bit address; the addressed bit value is the output.

### What a LUT looks like inside

A LUT is **not** a compute unit that "calculates" the function. It is a
**multiplexer** that selects one of a table of stored bits. Two parts
are inside it:

1. **16 configuration cells** (small SRAM cells). They hold the 16 bits of the
   truth table. They are filled **once, when the bitstream is loaded** – after that
   they are fixed, until the FPGA is reconfigured.
2. A **16-to-1 multiplexer**. The four inputs `A B C D` together form a 4-bit
   **select address**; the multiplexer passes exactly the *one* addressed cell to the
   output `Y`.

📐 **Drawing – LUT4 as a multiplexer:**

```mermaid
flowchart LR
    CFG["16 SRAM config cells · hold the truth table · filled when the bitstream loads"]
    MUX["16-to-1 multiplexer · passes exactly ONE cell through"]
    Y["output Y"]
    CFG -->|16 stored bits| MUX
    A["input A"] -->|select bit 0| MUX
    B["input B"] -->|select bit 1| MUX
    C["input C"] -->|select bit 2| MUX
    D["input D"] -->|select bit 3| MUX
    MUX --> Y
```

The "16-to-1 multiplexer" is in reality a **tree of small 2-to-1 multiplexers**.
Each 2-to-1 mux selects between two inputs by one bit. For 4 inputs you need
4 levels (8+4+2+1 = 15 such mini-muxes). Using the example of a **LUT2** (2 inputs, 4
cells, 3 muxes) you can see the principle:

```mermaid
flowchart LR
    c0["cell 00"] --> m0["2:1"]
    c1["cell 01"] --> m0
    c2["cell 10"] --> m1["2:1"]
    c3["cell 11"] --> m1
    A2["input A"] -->|selects at level 1| m0
    A2 -->|selects at level 1| m1
    m0 --> m2["2:1"]
    m1 --> m2
    B2["input B"] -->|selects at level 2| m2
    m2 --> Y2["output Y"]
```

### How you "program" them

Want an **AND gate** `Y = A AND B`? You fill the 16 cells so that only the
address with A=1 **and** B=1 contains a 1, all others 0. Want an **XOR**
`Y = A XOR B`? Then you set the cells for "exactly one of the two is 1" to 1:

| D C B A (address) | cell | for `A XOR B` |
|---|---|---|
| 0000 | 0 | 0 |
| 0001 | 1 | **1** (A=1, B=0) |
| 0010 | 2 | **1** (A=0, B=1) |
| 0011 | 3 | 0 (A=1, B=1) |
| … | … | rest depends only on A,B (C,D irrelevant) |

`Y = (A AND B) OR (NOT C)`? That too is just a different 16-bit fill. **Every**
function of up to 4 inputs fits into exactly one LUT4 – you never change the
wiring, only the table contents.

### Three important conclusions

- **Constant delay.** Because the LUT always runs through the same mux tree, its
  latency is **independent of the function**: an XOR is just as fast as a simple
  AND. Only the *number of LUTs in series* determines the timing depth (→
  section 2.4, fmax).
- **LUT as a mini-memory.** The same 16 cells can also be used as writable –
  then the LUT is a tiny 16×1-bit RAM ("distributed RAM"). In the resource
  reports this shows up as `RAM16SDP4`; our register files (32 entries per core)
  are built exactly this way.
- **More than 4 inputs.** Functions with 5–8 inputs arise by combining several LUT4
  via additional select muxes – that is why the reports show, next to
  `LUT4`, also `MUX2_LUT5/6/7/8`.

Large functions (e.g. a 32-bit adder) accordingly need **many** LUTs
that are chained in series. That is exactly why we keep talking about "how
many LUT4 does the design need" – it is the measure of the amount of logic. Our entire
processor needs ~6,667 LUT4 out of 20,736 (the dual-core from Chapter MC accordingly
~13,465), see the resource reports in chapters KS and MC.

## 2.3 The memory: flip-flop (DFF)

A LUT alone is *combinational*: the output immediately follows the inputs, without
memory. But a computer needs **state** – something that *remembers* values
(registers, program counter …). For that, next to every LUT there is a **flip-flop (DFF,
D flip-flop)**.

A DFF stores **one bit**. It has a data input `D`, an output `Q`
and a **clock input** `clk`. The rule is simple and central:

> On each **rising clock edge** the DFF latches the value of `D` into `Q`.
> Between the edges `Q` stays unchanged.

📐 **Diagram – a DFF over time:**

```
   clk   ▁▁▔▔▁▁▔▔▁▁▔▔▁▁▔▔   (steigende Flanken: ▁▔)
              ▲     ▲     ▲
   D     ──1──�╳──0──╳──1──    (D ändert sich irgendwann)
   Q     ──?──┗─1───┗─0───┗─1  (Q übernimmt D nur bei ▲, hält sonst)
```

The clock is the "heartbeat" of the chip. For us it beats **27 million times
per second** (27 MHz). Each heartbeat = one step of the entire logic. All
DFFs in the chip latch *simultaneously* on the same edge – this makes the
circuit synchronous and predictable.

💡 **Background – why this is so important.** Computer architecture is at its
core about *what ends up in which register on which clock*. A processor is
nothing but a big pile of registers (DFFs) plus logic (LUTs) that
determines which new value moves into each register on the next edge.
This viewpoint runs through the whole book.

## 2.4 Clock and timing: the "fmax"

Between two clock edges a signal must have time to "flow" through the LUTs
and settle at the DFF input. The more LUTs in series (longer
"critical path"), the longer this takes – and the lower the clock must
be so that it works out.

The tools compute the **maximum clock frequency (fmax)** at which the design
still works reliably. Our multi-cycle core manages ~38 MHz; we run
it at 27 MHz, so with a safety margin.

⚠️ **Trap (actually hit).** An early attempt wanted to clock the SoC at 60 MHz.
But fmax was only 38 MHz – the chip would have produced **errors** at 60 MHz
(signals that don't make the edge). Solution: back to 27 MHz. Lesson:
*always check fmax against the target clock.* See [Chapter 14](14-soc-top.md).

## 2.5 Special blocks: BRAM and DSP

Pure LUT+DFF are universal, but inefficient for two common tasks:
**large memories** and **multiplication**. That is why FPGAs have ready-made
special blocks for these.

- **BSRAM (block RAM):** ready-made memory blocks of ~2 KB each (18 Kbit). Anyone building
  larger memories should map them onto BSRAM – otherwise they are "rebuilt" from
  LUTs (distributed RAM) and eat up enormously many cells.

  ⚠️ **Trap (real).** Our 16 KB boot RAM was first mapped as **distributed
  LUT RAM** → the design jumped to 149 % utilization (did not fit!).
  The trick that moves the tools toward BSRAM usage: the read port must be in
  its *own* always block and read **unconditionally every clock**. Then
  it dropped to 27 % and 8 BSRAM blocks. Details in [Chapter 14](14-soc-top.md).

- **DSP blocks:** ready-made hardware multipliers. Our processor multiplier
  (M extension) lands on such a DSP block (`MULT36X36`), instead of being built from
  hundreds of LUTs. See [Chapter 8](08-m-extension.md).

## 2.6 Connections and I/O pins

Between all the cells lies a network of **programmable connections**
(routing). The tools decide which cell is connected to which –
that is the "place & route" step.

At the edge sit the **I/O blocks (IOB)**, which are connected to the physical
pins: clock input, UART, LEDs, and – especially – the data lines to the SDRAM.
Some pins are *bidirectional* (can send and receive), e.g. the
SDRAM data lines `IO_sdram_dq[31:0]`. The FPGA realizes this with
**tristate drivers** (an output that can also "switch off" so that the
other side may drive). In our design the SDRAM controller creates exactly
32 such IOBUFs for the data bus.

## 2.7 The embedded SDRAM of the GW2AR – a special feature

Normally SDRAM sits as a separate chip on the board. The GW2AR-18C has
the **SDRAM die in the same package** as the FPGA (64 Mbit = 8 MB, organized as
2 M × 32 bit, 4 banks). Its connections have fixed, "magic" names
(`O_sdram_clk`, `O_sdram_cke`, `IO_sdram_dq[31:0]` …). In the open tool flow
the toolchain connects them **automatically** to the die – you do *not* have to specify them in
the pin assignment (constraints). That is convenient, but you have to know it.
More in [Chapter 13](13-sdram.md).

## 2.8 From design to bitstream: the rough flow

How does "I want a processor" become an FPGA configuration? In four steps
(details in [Chapter 4](04-toolchain.md)):

```mermaid
graph LR
  A["Verilog<br/>(description)"] -->|synthesis| B["netlist<br/>(LUTs/DFFs)"]
  B -->|place & route| C["placed,<br/>routed logic"]
  C -->|pack| D["bitstream<br/>(.fs)"]
  D -->|flash| E[FPGA runs]
```

1. **Synthesis:** The Verilog description is translated into LUTs, DFFs, BRAM, DSP.
2. **Place & Route:** Each cell gets a physical place, the connections
   are laid out. Here the utilization and fmax numbers are produced.
3. **Pack:** The result is packed into the bitstream file (`.fs`).
4. **Flash:** The bitstream is loaded into the FPGA (into the volatile SRAM or
   permanently into the SPI flash).

## 2.9 Summary

- An FPGA is configurable hardware: a sea of **LUTs** (logic), **DFFs**
  (memory) and programmable **connections**.
- A **LUT4** realizes any function of 4 inputs (16-bit table).
- A **DFF** stores 1 bit and latches it on each clock edge – the clock is
  the heartbeat of the circuit.
- **fmax** tells how fast the clock may be at most; we stay below it.
- **BSRAM** and **DSP** are special blocks for memory and multiplication – using
  them correctly decides fit / no-fit.
- The 8 MB **SDRAM** sits with "magic" pins in the same package.

With this picture in mind, we can learn in the next chapter *how* to describe
logic: in **Verilog**.

---

*Continue with [Chapter 3 – Digital Logic & Verilog Crash Course](03-verilog-crashkurs.md).*
