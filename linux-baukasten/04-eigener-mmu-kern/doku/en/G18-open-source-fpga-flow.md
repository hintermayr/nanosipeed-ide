# G18 – The Open-Source FPGA Flow: yosys, nextpnr, apicula

In [Chapter 4](04-toolchain.md) we *named* the tools and showed which commands
operate them. This fundamentals chapter goes one level deeper: it explains **how**
an open FPGA build flow actually works, **why** it exists in this form for Gowin
chips at all, and **what** happens inside when our `.v` files finally become a `.fs`
bitstream file.

Anyone who knows Chapter 4 can skip the commands here – what is new is the
*understanding*: What does "synthesis" mean concretely? What does "place & route"
really do? And why did part of this chain first have to be discovered through
**reverse engineering** before it could exist?

## G18.1 What is an FPGA build flow, anyway?

An FPGA, unlike a finished microcontroller, is at first **empty**: a field of tens of
thousands of tiny logic building blocks (lookup tables, flip-flops, memory blocks)
that are not yet connected to each other. Our Verilog describes *behavior* – "when
`clk` rises and `enable` is set, count `count` up by one". But the FPGA does not
understand Verilog. It only understands: *which LUT computes which function, which
flip-flop stores which value, which wire connects what to whom.*

The job of the build flow is exactly this translation – from the *what* (behavior)
to the *how* (concrete cells and wires). It breaks down into four major stages:

| Stage | Input | Output | Tool (Gowin) |
|-------|-------|--------|--------------|
| **1. Synthesis** | Verilog `.v` | generic gate netlist | yosys |
| **2. Technology mapping** | generic gates | Gowin cells (LUT4, DFF …) | yosys (`synth_gowin`) |
| **3. Place & route** | cell netlist + pins | placed, wired cells | nextpnr-himbaechel |
| **4. Bitstream** | placed design | `.fs` configuration file | gowin_pack (apicula) |

💡 **The analogy to the software compiler.** The FPGA flow corresponds surprisingly
closely to a C compiler: synthesis ≈ parsing and generating an intermediate code,
technology mapping ≈ choosing the concrete machine instructions, place & route ≈
register allocation and memory layout, bitstream ≈ the finished binary program. The
difference: the "processor" on which the result runs is not fixed – we *build it as
we go*.

Here is the pipeline as a flow diagram:

```mermaid
graph TD
  subgraph "Stage 1+2: yosys"
    A["Verilog *.v<br/>(behavior)"] --> B["RTL synthesis<br/>generic logic"]
    B --> C["Technology mapping<br/>onto Gowin cells"]
  end
  subgraph "Stage 3: nextpnr-himbaechel"
    C --> D["Placement<br/>which cell goes where"]
    D --> E["Routing<br/>lay the wires"]
    E --> F["Timing analysis<br/>determine fmax"]
  end
  subgraph "Stage 4: apicula"
    F --> G["gowin_pack<br/>set the bits"]
    G --> H[".fs bitstream"]
  end
  CST[".cst pins +<br/>timing target"] --> D
```

Each stage has a clearly defined task – and it is exactly this separation that makes
the open flow so easy to follow: you can look inside after every stage.

## G18.2 Stage 1+2 – yosys: from RTL to the cell netlist

**Yosys** (Yosys Open SYnthesis Suite) is the heart of synthesis. Its job in two
words: read Verilog, write a cell netlist. In between lie many small steps, which
the umbrella command `synth_gowin` works through one after another.

### RTL synthesis – the "what" becomes logic

First yosys reads in the Verilog and builds an **RTL representation** (register
transfer level) from it. "Register transfer" means: the world consists of registers
(values that are captured on the clock edge) and the *combinational logic* between
them, which computes the next value. An `a + b` becomes an adder network, a `case`
block becomes a multiplexer, an `if (clk) q <= d;` becomes a flip-flop.

In this step, design errors become visible that simulation doesn't show:
unintentionally created latches, undriven signals, width mismatches. Yosys reports
them as warnings – it is best to read them before moving on.

### Technology mapping – the "how" for exactly this chip

The RTL logic is still *generic*: an abstract adder, an abstract register. Now comes
**technology mapping**: yosys replaces each generic function with the concrete
building blocks the Gowin GW2AR really has. We got to know which ones those are in
[H1](H1-fpga-hardware.md) and [Chapter 2](02-fpga-grundlagen.md):

| Gowin cell | What it does | Arises from … |
|------------|--------------|---------------|
| **LUT4** | any logic function with up to 4 inputs | combinational logic (`&`, `|`, `case`, `+` …) |
| **DFF** | 1-bit register (D flip-flop) | clocked assignments (`q <= d`) |
| **BSRAM** | block RAM, 18 kbit per block | larger `reg` arrays, `$readmemh` |
| **DSP / MULT** | hard-wired multiplier | `*` operations (e.g. `MULT36X36`) |

💡 **Why "LUT4"?** A lookup table with 4 inputs is simply a tiny 16-bit memory: for
each of the 16 input combinations, the result bit is stored there. *Any* logic
function of four variables can be represented this way – the LUT is the universal
building block from which everything else is assembled. More complex functions (5,
6, … inputs) are spread across *several* LUT4s, chained via multiplexers.

The invocation, as shown in Chapter 4:

```bash
yosys -p "read_verilog -sv *.v; synth_gowin -top soc_sdram_board -json out.json"
```

At the end yosys prints a **cell statistic** – the first place where you see the
"size" of your design in chip units. For our full SoC, for example, the multiplier
shows up there as `MULT36X36`, along with the 32 tristate drivers `IOBUF` for the
SDRAM data bus.

⚠️ **Important to understand:** The cell statistic from yosys is an *estimate before
optimization by nextpnr*. The final numbers (see G18.3) may differ, because nextpnr
still merges or redistributes cells. The yosys number says "this much logic is
there", the nextpnr number says "this much chip it actually occupies".

## G18.3 Stage 3 – nextpnr-himbaechel: placing and wiring

Now we have a netlist of Gowin cells – but it still "floats" in space. **nextpnr**
answers two questions:

1. **Placement:** *Where* on the chip does each individual cell sit? (Which of the
   20,736 physical LUT sites gets which logical LUT?)
2. **Routing:** *How* are the cells wired up? The FPGA has a fixed network of wires
   and switches; nextpnr searches a path through this network for every signal.

The Gowin variant is called **nextpnr-himbaechel** – "Himbächel" is the name of the
generic backend in nextpnr that serves Gowin, among others. The invocation needs
three pieces of information:

```bash
nextpnr-himbaechel --json out.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=board.cst
```

| Option | Meaning |
|--------|---------|
| `--device GW2AR-LV18QN88C8/I7` | the **exact** chip model on the Tang Nano 20K (type, QN88 package, speed grade) |
| `--vopt family=GW2A-18C` | the **chip family** – determines which cells/routing resources exist |
| `--vopt cst=board.cst` | the **constraints** – which port goes to which physical pin (see G18.6) |

### Place & route is a search and optimization problem

💡 **Why this is not trivial.** Placing each cell *somewhere* would be easy. But
nextpnr is supposed to place them so that (a) everything remains routable and (b)
signals arrive *fast enough*. Two cells that work closely together belong near each
other – otherwise the wire gets long and the signal slow. This is a huge
optimization problem; nextpnr solves it with a placement algorithm (simulated
annealing) and a routing algorithm that improve iteratively.

### Timing-driven: the fmax report

nextpnr works **timing-driven**: it knows the delays of the chip's resources and
computes how fast the design may be clocked at most. The result is **fmax** – the
maximum clock frequency. The fundamentals (critical path, setup time) are in
[G5](G5-timing-taktung.md).

At the end nextpnr reports utilization and timing, for example:

```
Info: Device utilisation:
Info:           VCC:     1/    1   100%
Info:          LUT4:  5986/20736    28%
Info:           DFF:  3xxx/20736    ..%
Info:         BSRAM:     8/   46    17%
Info:          rPLL:     1/    2    50%
...
Info: Max frequency for clock 'clk27$...': 38.xx MHz (PASS at 27.00 MHz)
```

This is how to read it:

- **Utilization < 100 %** → the design *physically fits* on the chip.
- **fmax ≥ target clock** → timing is *met*, the clock runs stably.

If `(PASS at 27.00 MHz)` follows the fmax, all is well: the chip can do more than the
required 27 MHz clock. If it said `FAIL`, you would have to defuse the design (insert
a pipeline stage, lower the clock, shorten a path).

## G18.4 Stage 4 – apicula: how the bitstream format was uncovered

This is where the really exciting part of the story lies. The first three stages
(yosys, nextpnr) are *computing* – in principle they could work the same way for any
chip. The fourth stage, however, has to know the **very specific, secret bit
pattern** that exactly this Gowin chip expects as configuration. And it is exactly
this pattern that the manufacturer has **never published**.

### The problem: a proprietary, undocumented format

A `.fs` file is, in the end, nothing but a long sequence of bits that is shifted into
the FPGA and sets every switch, every LUT table, every routing connection there.
*Which* bit controls *which* switch is manufacturer knowledge. The official Gowin IDE
knows it – but it is proprietary and does not reveal it. Without this knowledge **no**
open tool could ever write a valid bitstream, no matter how good synthesis and place
& route are. The chain breaks at the last link.

### The solution: Project Apicula and reverse engineering

**Project Apicula** (by Pepijn de Vos and contributors) reconstructed this format by
**reverse engineering**. The method is simple and patient at heart:

```mermaid
graph TD
  A["Tiny test design<br/>(e.g. 1 LUT, 1 wire)"] --> B["Build to .fs<br/>with the Gowin IDE"]
  B --> C["Observe/note the<br/>bits of the .fs"]
  C --> D["Change design minimally<br/>(other pin, other function)"]
  D --> B
  C --> E["Which bits flipped?<br/>→ assign meaning"]
  E --> F["Chip database:<br/>bit ↔ resource"]
  F --> G["gowin_pack can now<br/>pack by itself"]
```

So you systematically build **thousands** of tiny variants, have the *official* Gowin
IDE translate them to `.fs`, and observe which bits change each time. From that a
**database** emerges piece by piece: "This bit switches that routing connection,
those 16 bits are the truth table of this LUT." Once the database is complete
enough, a tool of your own can reverse the path and set the bits itself from the
placed design – without the manufacturer's IDE.

This tool is **`gowin_pack`**:

```bash
gowin_pack -d GW2A-18C -o design.fs pnr.json
```

It reads the placed and routed design (`pnr.json` from nextpnr), looks up every
resource in the apicula chip database and writes the matching `.fs`.

💡 **Why this is legal and sensible.** Reverse engineering a file format for
*interoperability* – so that your own hardware becomes usable with free software – is
an established, recognized practice (the same idea is behind projects such as Project
IceStorm for Lattice FPGAs, the role model). **Nothing** is copied from the Gowin
IDE; it is only observed how it behaves, and an independent tool of one's own is
built from that.

⚠️ **Pitfall (real).** `gowin_pack` also checks the PLL parameters: the internal VCO
of the rPLL must lie between **500 and 1250 MHz**. With a wrong divider it aborts –
a real stumbling block for the SDRAM clock ([Chapter 13/14](13-sdram.md)).

## G18.5 The data flow at a glance – .v → .json → .fs

Each stage hands a file on to the next. Anyone who operates or debugs the flow by
hand should know these intermediate files – they are the checkpoints:

```mermaid
graph LR
  V["*.v<br/>Verilog source"] -->|yosys<br/>synth_gowin| J["out.json<br/>cell netlist"]
  CST["board.cst<br/>pins+timing"] -.-> N
  J -->|nextpnr-<br/>himbaechel| N["pnr.json<br/>placed+routed"]
  N -->|gowin_pack| FS["design.fs<br/>bitstream"]
  FS -->|openFPGALoader| HW["FPGA<br/>running"]
```

| File | From | Contains | Readable? |
|------|------|----------|-----------|
| `*.v` | us | behavior (Verilog) | yes, text |
| `out.json` | yosys | Gowin cells + connections | yes, JSON (large) |
| `pnr.json` | nextpnr | the same cells, now *placed* | yes, JSON |
| `design.fs` | gowin_pack | pure configuration bit pattern | no, binary/hex |

💡 **Debugging via the intermediate files.** Because `out.json` and `pnr.json` are
open JSON, you can look at any point to see *what* the tool understood. "Is a cell I
expected missing?" → look in `out.json` (then the error lies in synthesis). "Is a pin
placed wrongly?" → look in `pnr.json`. This transparency is the great practical
advantage of the open flow (see G18.7).

## G18.6 Constraints: what nextpnr still needs

Place & route has to know to which *physical pin* a Verilog port goes – otherwise
nextpnr wouldn't know where the LED or the UART wire leaves the chip. This is in the
**constraints file** (`.cst`), which Chapter 4 and [S4](S4-bitstream-board.md) cover
in detail. A short note on where it fits in the flow:

```
IO_LOC "clk27" 4;                        // clock input on pin 4
IO_PORT "clk27" IO_TYPE=LVCMOS33;
IO_LOC "uart_tx_pin" 69;                 // UART transmit pin
IO_LOC "led[0]" 15;                      // first LED
```

⚠️ **Two real pitfalls** (both already mentioned, here in the context of the flow):

- **Semicolon required:** Every `.cst` line *needs* a semicolon, otherwise it is
  silently ignored – and the pin ends up somewhere.
- **Magic SDRAM pins:** The embedded SDRAM of the GW2AR is **not** in the `.cst`. Its
  pins are hard-wired ("magic") and are handled automatically by the flow
  ([Chapter 2](02-fpga-grundlagen.md), [13](13-sdram.md)).

## G18.7 Flashing: openFPGALoader completes the flow

The bitstream `.fs` is a file – it still has to get into the FPGA. That is done by
**openFPGALoader** (details in [S4](S4-bitstream-board.md) and [S11](S11-flashen-board.md)):

```bash
openFPGALoader -b tangnano20k design.fs       # into SRAM (volatile, fast)
openFPGALoader -b tangnano20k -f design.fs    # into SPI flash (permanent)
```

| Target | Flag | Property |
|--------|------|----------|
| **SRAM** | (none) | gone after power-off – ideal for trying things out |
| **SPI flash** | `-f` | persists – the chip then "is" this processor |

With that the chain is closed: from behavior (`.v`), via a cell netlist (`.json`) and
a bitstream (`.fs`), a running processor on silicon has emerged.

## G18.8 Open flow vs. vendor IDE (Gowin EDA)

For Gowin chips there are two paths: the official **Gowin EDA** (proprietary) and the
open flow (yosys/nextpnr/apicula). Both produce valid `.fs` files. When do you choose
which?

| Property | Open flow | Gowin EDA (vendor) |
|----------|-----------|--------------------|
| **Transparency** | full – every intermediate stage readable (JSON) | black box |
| **Scriptability** | ideal – pure command line, makefiles, CI | GUI-centered |
| **Cost / license** | free, open | license/registration required |
| **Platform** | Linux/Mac/Windows, no lock-in | tied to vendor packages |
| **Traceability** | you understand every step | "it just comes out" |
| **Very latest chip features** | possibly later/incomplete (depends on apicula) | immediate, complete |
| **Special IP (hard IP, vendor blocks)** | partly not covered | fully supported |

💡 **Conclusion for this project.** The open flow wins clearly – for *didactic*
reasons (you can really look inside and thus write a book like this one) and for
*practical* ones (a `build_board.sh` instead of click paths, reproducible,
version-controllable). The only real disadvantage – missing the very latest special
features – does not affect us: our SoC uses LUT4, DFF, BSRAM, a multiplier and an
rPLL. Those are bread-and-butter resources that apicula fully masters.

## G18.9 Real project experience: the whole SoC builds through

The decisive point: for us this open flow is not a theoretical ideal case but
**everyday practice**. The *complete* home-built RISC-V SoC – processor with MMU,
CLINT, UART, LEDs, SDRAM controller, multiplier – goes through yosys →
nextpnr-himbaechel → gowin_pack without errors and then runs on the board.

The real numbers from the nextpnr report for the full SoC:

| Resource | Usage | Meaning |
|----------|-------|---------|
| **LUT4** | ~28 % of 20,736 | plenty of headroom for extensions |
| **BSRAM** | 8 of 46 | boot BRAM + caches, lots of reserve |
| **rPLL** | 1 (of 2) | generates the SDRAM clock from 27 MHz |
| **fmax** | ~38 MHz | > 27 MHz target clock → timing met |

Plus the three peculiarities you need to know in the flow (all really encountered):

- 🔧 The **SDRAM pins** are **not** in the `.cst` – they are magic and are wired
  automatically.
- ⚠️ nextpnr must **not** be run with `--vopt ioreg_in_iob`, otherwise all SDRAM
  reads return 0 (known bug, [Chapter 4](04-toolchain.md)).
- ⚠️ `gowin_pack` enforces the **rPLL VCO** between 500 and 1250 MHz – a wrong divider
  aborts the bitstream build ([Chapter 13](13-sdram.md)).

💡 **What these numbers prove.** 28 % LUT utilization and 38 MHz fmax against a 27 MHz
target mean: the open flow gets enough out of the Gowin chip to run a full-fledged
RISC-V processor with a memory interface stably – while leaving so much of the chip
free that further peripherals (CAN, SPI, additional cores) would have room. The proof
that yosys/nextpnr/apicula are suited for serious designs is not in a datasheet but
blinks on our board.

## G18.10 Summary

- An **FPGA build flow** translates *behavior* (Verilog) into *concrete cells and
  wires* – in four stages: **synthesis → technology mapping → place & route →
  bitstream**.
- **yosys** (`synth_gowin`) does stages 1+2: RTL synthesis and mapping onto the real
  Gowin cells **LUT4, DFF, BSRAM, DSP** ([H1](H1-fpga-hardware.md),
  [Chapter 2](02-fpga-grundlagen.md)).
- **nextpnr-himbaechel** places and routes, **timing-driven**: delivers utilization
  and **fmax** ([G5](G5-timing-taktung.md)). It needs `--device`, `family` and the
  `.cst`.
- **apicula** (gowin_pack) is the link that exists only because volunteers uncovered
  the **proprietary Gowin bitstream format by reverse engineering** – without this
  database no open tool could write a valid `.fs`.
- **openFPGALoader** flashes into SRAM (volatile) or SPI flash (permanent)
  ([S4](S4-bitstream-board.md), [S11](S11-flashen-board.md)).
- **Open flow vs. Gowin EDA:** transparency and scriptability versus possibly missing
  special features – for this project the open flow wins clearly.
- **Proven in practice:** the whole SoC builds through without errors (~28 % LUT4,
  BSRAM 8/46, 1 rPLL, fmax ~38 MHz), with the known pitfalls (magic SDRAM pins, no
  `ioreg_in_iob`, VCO limits).

---

*Continue with [G19 – … ](G19-platzhalter.md).*
