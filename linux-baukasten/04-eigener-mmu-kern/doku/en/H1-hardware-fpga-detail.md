# H1 – The hardware in detail: Tang Nano 20K, schematic and the GW2AR FPGA

This chapter goes one step deeper than the board chapter
[1b](01b-board-detail.md) and the FPGA fundamentals from [Chapter 2](02-fpga-grundlagen.md).
There we looked at the board *from the outside* (what sits on it, which pins we
use) and explained *in general* what an FPGA is (LUT, DFF, BSRAM, DSP).
Here we look **into the silicon**: how is the GW2AR's logic cell concretely
built? How many registers hang off how many LUT4s? What is inside the 46
BSRAM blocks and the DSPs? And what does a *complete* teaching schematic of the
module look like – with debugger chip, clock path, the two embedded dies and
the power supply?

> 💡 **Reading note.** Where a number comes from our own builds or from [1b](01b-board-detail.md),
> it appears without qualification. Where a value comes from the manufacturer's
> datasheet of the GW2A family and we have not measured it ourselves, it is explicitly
> marked **"typical value"** or **"per datasheet"**. Nothing in this chapter is freely
> invented – in case of doubt the value is marked as a typical value.

---

## H1.1 The module at a glance

The **Sipeed Tang Nano 20K** is a development board about 5 × 2 cm in size. At its
center is the FPGA **Gowin GW2AR-LV18QN88C8/I7** (family **GW2A-18C**, package
QN88 with 88 pins). What is special about this device is already in the name: the "R"
in **GW2A*R*** means that, in the same package, besides the FPGA die there is a
second die – a **64-Mbit SDR SDRAM** (8 MByte). So you get FPGA *and* working
memory in a single component.

Around the FPGA the board groups everything a small computer needs:

| Component | Function | In the project |
|----------|----------|------------|
| GW2AR-18C | FPGA + embedded SDRAM | the whole SoC (CPU, bus, peripherals) |
| embedded SDRAM | 8 MB, 2M × 32, 4 banks | main RAM (via "magic" pins) |
| SPI flash (external) | nonvolatile bitstream storage | permanent flashing (`-f`) |
| BL616 debug MCU | USB ⇄ JTAG + USB ⇄ UART bridge | flashing (ttyUSB0), console (ttyUSB1) |
| 27 MHz oscillator | reference clock | `clk27`, source of all derived clocks |
| USB-C socket | power + data (one cable is enough) | supply + programming + console |
| 6 LEDs / 2 buttons / RGB LED | status display, input, WS2812 | running light, optional reset/user button |
| 2 × 20-pin header | ~40 GPIO (3.3 V) | UART, PS/2, SPI, I²C, I²S, CAN … |
| HDMI socket | 4 TMDS pairs from the FPGA | graphics/text output |
| microSD slot | card over SPI/SD | optional mass storage |

📐 **Block diagram – the whole module as a Mermaid graph:**

```mermaid
graph TB
  USB["USB-C<br/>5 V + Daten"] --> PWR["Spannungsregler<br/>3,3 V · 1,2 V"]
  USB --> BL["BL616<br/>Debug-MCU"]
  PWR -->|Versorgung| FPGA
  BL -->|JTAG| FPGA
  BL -->|UART| FPGA
  OSC["27-MHz-<br/>Oszillator"] -->|clk27| FPGA

  subgraph GEH["GW2AR-18C (ein Gehäuse, zwei Dies)"]
    FPGA["FPGA-Logik<br/>LUT4 · DFF · BSRAM · DSP · rPLL"]
    SDR["SDRAM-Die<br/>64 Mbit · 2M×32"]
    FPGA <-->|magische Pins| SDR
  end

  FPGA <-->|SPI| FLASH["SPI-Flash<br/>(Bitstream)"]
  FPGA --> HDMI["HDMI<br/>4× TMDS"]
  FPGA --> LED["6 LEDs · RGB-LED"]
  BTN["2 Taster"] --> FPGA
  FPGA <--> HDR["2× 20-Pin-Header<br/>GPIO 3,3 V"]
  FPGA <-->|SPI/SD| SD["microSD"]
```

The three things worth highlighting that make this module so convenient: **one
cable** (USB-C) for everything, **one chip** (GW2AR) for FPGA *and* RAM, and **one
clock** (27 MHz) from which the PLLs generate everything else.

---

## H1.2 The complete schematic (teaching representation)

The block diagram from [1b.2](01b-board-detail.md) shows the coarse blocks. Here we
draw the **connections and voltages** more completely – as a comprehensible
*teaching schematic*. It is functionally correct in what we actually use and measure
in the project; individual detail values (exact LDO types, precise flash size) are
**plausible typical values** and marked as such.

```
 ┌─────────────────────────────── Tang Nano 20K ──────────────────────────────────┐
 │                                                                                 │
 │   ╔═══════╗   5 V                                                               │
 │   ║ USB-C ║────┬───────────────► [LDO 3V3] ──┬──► VCCIO 3,3 V (I/O-Bänke)       │
 │   ╚═══╦═══╝    │                              └──► 3,3 V für BL616, Flash, SD   │
 │       ║ D+/D-  │                                                                │
 │       ║        └───────────────► [LDO 1V2] ─────► VCCINT 1,2 V (FPGA-Core)*     │
 │       ▼                                                     *Richtwert          │
 │   ┌────────────┐                                                                │
 │   │  BL616     │   JTAG (TCK/TMS/TDI/TDO)   ┌──────────────────────────────┐    │
 │   │  Debug-MCU │═══════════════════════════►│  FPGA  Konfigurations-Port   │    │
 │   │ (USB-Brücke)│  UART (TX/RX)             │                              │    │
 │   │            │───────────────────────────►│  Pin 69 (uart_tx)            │    │
 │   │  ttyUSB0 = JTAG                         │  Pin 70 (uart_rx)            │    │
 │   │  ttyUSB1 = UART (115200 8N1)            │                              │    │
 │   └────────────┘                            │        GW2AR-18C             │    │
 │                                             │  ┌───────────┐  ┌──────────┐ │    │
 │   ┌──────────────┐    clk27                 │  │  FPGA-    │  │  SDRAM   │ │    │
 │   │ 27-MHz-Oszi. │──────────────────────────►│ │  Logik    │◄►│  64 Mbit │ │    │
 │   └──────────────┘   Pin 4                   │  │ (Fabric)  │  │ 2M×32    │ │    │
 │                                             │  └─────┬─────┘  └──────────┘ │    │
 │                                             │        │  O_sdram_* (intern) │    │
 │                                             └────────┼─────────────────────┘    │
 │                                                      │ GPIO / dedizierte I/O    │
 │   ┌──────────┐  SPI (CS/CLK/MOSI/MISO)               │                          │
 │   │ SPI-Flash│◄──────────────────────────────────────┤                          │
 │   │ (Bitstr.)│                                        │                          │
 │   └──────────┘                                        │                          │
 │        ┌──────────┬──────────┬──────────┬──────────┬──┴───────┬──────────┐      │
 │        ▼          ▼          ▼          ▼          ▼          ▼          ▼      │
 │   ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ │
 │   │ HDMI   │ │ 6 LEDs │ │ RGB-LED│ │ 2 Tast.│ │ microSD│ │ Header │ │ Header │ │
 │   │ 4×TMDS │ │ 15–20  │ │ WS2812 │ │Reset/U │ │ SPI/SD │ │ links  │ │ rechts │ │
 │   └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ │
 │                                                                                 │
 └─────────────────────────────────────────────────────────────────────────────────┘

 Legende:  ═══ Mehrdrahtbus (JTAG/UART/SPI)     ──► einzelnes Signal / Richtung
           [LDO] Linearregler                   * Richtwert, nicht aus Projekt belegt
```

> ⚠️ **Teaching schematic, not a production schematic.** The topology (USB-C →
> BL616 → JTAG+UART → FPGA; 27 MHz → Pin 4; FPGA ⇄ embedded SDRAM; FPGA ⇄
> SPI flash; FPGA I/O → peripherals; 5 V → LDOs → 3.3 V/1.2 V) is substantiated or
> functionally necessary. Exact component types of the regulators and the precise
> flash size are **typical values** – irrelevant for understanding the data flow, for a
> rebuild you look them up in the official Sipeed schematic.

Two things about this diagram are didactically important:

1. **The BL616 is a double agent.** A single chip creates *two* serial devices on the
   PC out of the one USB data stream: `ttyUSB0` speaks JTAG (flashing),
   `ttyUSB1` is the UART console (115200 8N1). That is why these two device names run
   through the entire project.
2. **The SDRAM has no wire to the outside.** The connection FPGA ⇄ SDRAM runs
   *inside the package* and does not appear as a trace in the board schematic at all.
   That is the core of the "AR" trick (see [H1.7](#h17-das-besondere-das-eingebettete-sdram-der-ar-teil)).

---

## H1.3 Into the silicon: the GW2AR's logic cell

[Chapter 2](02-fpga-grundlagen.md) explained LUT4 and DFF individually. Now we
assemble them into the structure in which Gowin actually arranges them. The
hierarchy of the GW2A family is called (from small to large):

```
   LUT4 + DFF   →   CLS (Combinational Logic Slice)   →   CLU/Logikblock
   (1 Zelle)        (Richtwert: 2 LUT4 + 2 DFF)            (mehrere CLS)
```

📐 **Block diagram – one logic cell (LUT4 + DFF):**

```
        A ─┐
        B ─┤   ┌──────────┐            ┌─────────────┐
        C ─┼──►│  LUT4    │─── comb ──►│  Mux        │──► Ausgang (kombinatorisch)
        D ─┘   │ (16-Bit- │            │ reg/komb?   │
               │  Tabelle)│       ┌───►│             │
               └──────────┘       │    └──────┬──────┘
                                  │           │
                                  │      ┌────▼────┐
   clk ───────────────────────────┼─────►│  DFF    │──► Ausgang (registriert, Q)
   (globales Taktnetz)            │      │  D → Q  │
                                  │      └─────────┘
                        optionale Rückkopplung /
                        Carry-Kette zum Nachbarn
```

So each cell provides **either** a *combinational* output (directly from the LUT)
**or** a *registered* output (clocked through the DFF) – or both. That is exactly why
we could say in [Chapter 2](02-fpga-grundlagen.md): a processor is "a heap of DFFs
plus LUT logic that determines what migrates into each register on the next edge".
Here you see it in the device.

**The carry chain** (hinted at the bottom of the figure) is the reason adders are
efficient on FPGAs: neighboring cells pass the carry bit along over a dedicated,
fast line instead of sending it through normal routing. Our 32-bit ALU adder uses
these chains – that is one reason the core even reaches ~38 MHz.

**The numbers for the GW2AR-18C** (project fact for the LUT4 total, the rest
derived or a typical value):

| Quantity | Value | Source |
|-------|------|----------|
| LUT4 total | **20,736** | project fact (hence "20K") |
| DFF / registers | **15,552** | typical value, carried over from 1b.3 |
| Ratio DFF : LUT4 | ~0.75 (3 DFF per 4 LUT4) | follows from the numbers above |

> 💡 **Why not one DFF per LUT4?** Not every logic function has to be registered –
> many LUTs deliver purely combinational intermediate results. That there are *fewer*
> DFFs than LUTs is normal for FPGAs and is entirely sufficient for our multi-cycle
> core: we end up at around 28 % LUT4 utilization and stay well in the green with the
> registers too.

---

## H1.4 Block RAM (BSRAM): the 46 memory blocks

Pure LUT+DFF logic is far too expensive for *large* memories (see the
"149 % pitfall" in [Chapter 2.5](02-fpga-grundlagen.md)). For that the GW2AR has
**ready-made memory blocks**: the **BSRAM** (block static RAM).

| Property | Value | Source |
|-------------|------|----------|
| Number of BSRAM blocks | **46** | project fact |
| Size per block | **18 kbit** (typical value) | datasheet GW2A family |
| Total BSRAM | ~828 kbit ≈ 103 KByte (typical value) | 46 × 18 kbit |
| Used in our SoC | **8 of 46** | project fact (boot RAM, buffers) |

A single BSRAM block can be "shaped" differently depending on the design (e.g. as
deeper-narrower or flatter-wider memory) – the total capacity per block stays the
typical value of 18 kbit. For us what matters above all is: **boot RAM belongs in the
BSRAM, not in LUTs.**

📐 **Block diagram – a BSRAM as dual-port memory:**

```
          Schreib-Port                         Lese-Port
   wr_addr ─►┌──────────────────────────────┐◄─ rd_addr
   wr_data ─►│   BSRAM-Block (≈18 kbit)     │─► rd_data
   wr_en   ─►│   getaktet, synchron         │◄─ rd_clk
   wr_clk  ─►└──────────────────────────────┘
```

> ⚠️ **The lesson from Chapter 14 – here again at the silicon.** Our 16-KB boot RAM
> was at first "rebuilt" from LUTs (distributed RAM) → 149 % utilization, did not fit.
> Only when the read port read *unconditionally on every clock* in its own always
> block did the tools map it to **8 real BSRAM blocks** and the LUT utilization dropped
> to 27–28 %. The same hardware, two completely different results – depending on
> whether you hit the special blocks. Details in [Chapter 14](14-soc-top.md).

So we still have **38 of 46** BSRAM blocks free – plenty of reserve for
video RAM, character ROMs or FIFO buffers of the peripherals.

---

## H1.5 DSP blocks: the hardware multipliers

Building multiplication from LUTs is likewise expensive. For that the GW2AR has
**DSP blocks** with ready-made multipliers. For us the most important is the
**MULT36X36** – a 36×36-bit multiplier that can also be split into smaller widths
(e.g. 2×18×18).

| Property | Value | Source |
|-------------|------|----------|
| DSP blocks total | **48** | from 1b.3 (typical value of the family) |
| Multiplier type | MULT36X36 among others | project fact (so inferred) |
| Used in our SoC | for the **M-Extension** (`mul`) | project fact |

Our RISC-V **M-Extension** (multiplication/division) maps the hardware
multiplication onto exactly such a DSP block, instead of building it from hundreds
of LUTs. That saves logic *and* brings clock speed. The path there – how to write
Verilog so that the tools employ a `MULT36X36` – is in
[Deep-dive V10](V10-m-extension-dsp.md) and [Chapter 8](08-m-extension.md).

```
   rs1 (32 Bit) ─►┌────────────────────┐
                  │   DSP: MULT36X36   │─► Produkt (64 Bit) ─► Register
   rs2 (32 Bit) ─►└────────────────────┘
                  (ein Block statt ~hunderte LUTs)
```

---

## H1.6 Clock and PLLs: 27 MHz becomes everything

The GW2AR has several **rPLLs** (reconfigurable PLL) for clock conditioning. A PLL
takes an input frequency (`FCLKIN`) and from it generates higher or different
frequencies by multiplying/dividing – without a separate second oscillator.

| Property | Value | Source |
|-------------|------|----------|
| rPLL blocks | **2** | from 1b.3 |
| Input `FCLKIN` | **27 MHz** (Pin 4, `clk27`) | project fact |
| Used in our SoC | **1 rPLL** | project fact |

📐 **Block diagram – clock tree from 27 MHz to the consumers:**

```
                         ┌────────── rPLL (1 von 2) ──────────┐
   27 MHz  ──► FCLKIN ──►│  ×M / ÷N   (konfigurierbar)        │
   (Pin 4)               └──────┬─────────────┬───────────────┘
                                │             │
                         ┌──────▼─────┐  ┌────▼───────┐    (27 MHz direkt)
                         │ Systemtakt │  │ SDRAM-Takt │    └─► clk27 → Logik,
                         │ (CPU/Bus)  │  │            │        die bei 27 MHz
                         └────────────┘  └────────────┘        laufen darf
```

27 MHz is deliberately chosen: from it, common pixel clocks for video can be
generated by PLL (e.g. 25.2 MHz or 74.25 MHz as typical values for HDMI modes). The
exact configuration of the rPLL – multiplier, divider, phases – is covered by
[Deep-dive V9](V9-pll-takt.md). For the SoC itself a clock well below the
fmax of ~38 MHz is enough; we run the core at the board's **27 MHz**, i.e. with a
safety margin (cf. the 60 MHz pitfall in [Chapter 2.4](02-fpga-grundlagen.md)).

---

## H1.7 The special thing: the embedded SDRAM (the "AR" part)

Here lies the real clou of this chip. Normally RAM is a separate component next to
the FPGA, with many traces between them (address, data, control bus). The
**GW2A*R*** brings the SDRAM die **in the same package**, already internally wired to
the FPGA die.

| Property | Value | Source |
|-------------|------|----------|
| Capacity | **64 Mbit = 8 MByte** | project fact |
| Organization | **2M × 32 bit** | project fact |
| Banks | **4** | project fact |
| Type | SDR SDRAM (single data rate) | project fact |
| Connection | "magic" pins `O_sdram_*` / `IO_sdram_dq[31:0]` | project fact |

📐 **Block diagram – two dies, one package:**

```
   ┌──────────────────── GW2AR-18C (Gehäuse QN88) ────────────────────┐
   │                                                                   │
   │   ┌───────────────────────┐        ┌───────────────────────────┐ │
   │   │     FPGA-Die          │        │       SDRAM-Die           │ │
   │   │  LUT4 · DFF · BSRAM   │        │   64 Mbit (8 MB)          │ │
   │   │  DSP · rPLL · IOB     │        │   2M × 32, 4 Bänke        │ │
   │   │                       │        │                           │ │
   │   │  SDRAM-Controller ────┼───┐    │  ┌─────────────────────┐  │ │
   │   │   (unser Verilog)     │   │    │  │ O_sdram_clk / _cke  │  │ │
   │   └───────────────────────┘   │    │  │ O_sdram_cs/_ras/... │  │ │
   │                               └───►│  │ O_sdram_addr[...]   │  │ │
   │     intern verdrahtet              │  │ IO_sdram_dq[31:0]   │  │ │
   │     (KEINE Leiterbahn              │  └─────────────────────┘  │ │
   │      auf der Platine,              └───────────────────────────┘ │
   │      KEINE .cst-Zuordnung)                                        │
   └───────────────────────────────────────────────────────────────────┘
```

Two consequences you have to know:

- **No constraints for the SDRAM pins.** The signals `O_sdram_*` and
  `IO_sdram_dq` do **not** appear in our `.cst` files. The
  himbaechel toolchain knows, given `--device GW2AR-LV18QN88C8/I7`, where the die sits,
  and wires them automatically. Anyone who accidentally does write them into the `.cst`
  gets trouble.
- **The 32 data lines are bidirectional.** `IO_sdram_dq[31:0]` can send
  *and* receive. For this our SDRAM controller generates **32 tristate drivers
  (IOBUFs)** – an output that can switch itself off, so the SDRAM may drive itself on
  reads (cf. [Chapter 2.6](02-fpga-grundlagen.md)).

> 💡 **Why this is practical.** For our computer the SDRAM is the main working
> memory (boot, data, later the Linux image). Without the "AR" we would have to
> connect an external RAM module and cleanly route 50+ signals. This way we get 8 MB
> "for free" – the price is the 8-MB limit, the toughest adversary in the Linux boot
> ([Chapter 18](18-linux-anforderungen.md)). How the controller handles the timing
> (refresh, bank change, CAS latency) is in [Chapter 13](13-sdram.md) and
> [code walkthrough K6](K6-sdram-controller.md).

---

## H1.8 I/O banks, levels and the pins we use

At the edge of the FPGA die sit the **I/O blocks (IOB)**, grouped into **I/O banks**.
Each bank has its own supply voltage `VCCIO`, which sets the I/O **level**. On the
Tang Nano 20K the usable headers are designed for **3.3 V (LVCMOS33)**; the HDMI pins
run as differential **TMDS**.

| Signal(s) | Pin(s) | Direction | Level |
|-----------|--------|----------|-------|
| `clk27` | 4 | input | LVCMOS33 |
| `uart_tx_pin` | 69 | output | LVCMOS33 |
| `uart_rx_pin` | 70 | input | LVCMOS33 (pull-up) |
| `led[0..5]` | 15–20 | output (active-low) | LVCMOS33 |
| `ps2_clk` / `ps2_data` | 71 / 72 | bidirectional | LVCMOS33 (pull-up) |
| HDMI TMDS clk/d0/d1/d2 | 33/34, 35/36, 37/38, 39/40 | output (diff.) | TMDS |
| `O_sdram_*` / `IO_sdram_dq` | — | — | **"magic", no .cst** |

> ⚠️ **Two pin worlds.** Everything that should go *out* of the package (clock, UART,
> LEDs, HDMI, headers) gets a fixed pin number and a level in the `.cst`. Everything
> that goes to the *embedded* SDRAM is wired by the toolchain and does **not** appear
> in the `.cst`. Keeping this separation clearly in mind saves hours of debugging.

---

## H1.9 How our project exploits the chip

Now the overall picture: how much of all these resources does our SoC actually
consume? The numbers come from our own builds (yosys `synth_gowin` +
`nextpnr-himbaechel`) or from [1b](01b-board-detail.md).

| Resource | Available | Used | Utilization | Source |
|-----------|-----------|---------|------------|----------|
| LUT4 | 20,736 | ~5,800 | **~28 %** | project fact |
| DFF/registers | 15,552 (typical value) | moderate | in the green | derived |
| BSRAM (18 kbit) | 46 | **8** | ~17 % | project fact |
| DSP (MULT36X36) | 48 | for `mul` (M-Ext.) | low | project fact |
| rPLL | 2 | **1** | 50 % | project fact |
| embedded SDRAM | 8 MB | 8 MB (all) | main RAM | project fact |
| fmax (core) | — | **~38 MHz** | operated at 27 MHz | project fact |

📐 **Utilization picture – what is used, what stays free:**

```
   LUT4    [██████████░░░░░░░░░░░░░░░░░░░░░░░░░░]  ~28 %  (5,8k / 20.736)
   BSRAM   [██████░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]  ~17 %  (8 / 46)
   rPLL    [██████████████████░░░░░░░░░░░░░░░░░░]   50 %  (1 / 2)
   DSP     [██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]  gering (M-Extension)
   SDRAM   [██████████████████████████████████]   100 % (8 MB als Haupt-RAM)
```

The message: **logic is plentiful** (almost three quarters of the LUT4 and 38 of
46 BSRAM free), but **the working memory is the bottleneck**. All later
expansion stages – more peripherals, video RAM, larger programs – cost us logic,
which we have; the 8-MB SDRAM, by contrast, is the hard ceiling.

📐 **Data-flow picture of our SoC in the chip (Mermaid):**

```mermaid
graph LR
  subgraph FPGA["FPGA-Die (GW2AR-18C)"]
    CPU["RISC-V-Kern<br/>LUT4 + DFF + DSP"]
    BOOT["Boot-RAM<br/>8× BSRAM"]
    BUS["System-Bus"]
    SDC["SDRAM-Controller<br/>32× IOBUF"]
    PLL["rPLL<br/>27 MHz → sys"]
    UART["UART<br/>Pin 69/70"]
    CPU <--> BUS
    BOOT <--> BUS
    BUS <--> SDC
    BUS <--> UART
    PLL -.Takt.-> CPU
    PLL -.Takt.-> BUS
  end
  SDC <==>|magische Pins| RAM["SDRAM-Die<br/>8 MB"]
  UART <-->|ttyUSB1| PC["PC-Konsole"]
```

---

## H1.10 Flashing: SRAM configuration vs. SPI flash

Finally, the way our bitstream gets into the chip – because the FPGA is
**volatile**: its configuration (the LUT contents, the routing) lies in internal
configuration SRAM and is gone after power-off. There are two targets:

| Target | Tool/command | Behavior |
|------|-----------------|-----------|
| **configuration SRAM** | `openFPGALoader -b tangnano20k` | active immediately, but **volatile** (gone after power-off) |
| **SPI flash** | `openFPGALoader -b tangnano20k -f` | **permanent**: the FPGA loads itself from the flash on power-up |

```
   Build (.fs)
       │
       ├─►  -b tangnano20k      ──► Konfig-SRAM ──► FPGA läuft (bis Strom weg)
       │    (JTAG via BL616,         (flüchtig)
       │     ttyUSB0)
       │
       └─►  -b tangnano20k -f   ──► SPI-Flash ──► beim Einschalten lädt
            (JTAG via BL616)         (dauerhaft)    das FPGA sich selbst
```

> 💡 **Working style in the project.** During development we flash into the **SRAM**
> (fast, no wear of the flash). Once a state is "done", it goes with `-f`
> into the **SPI flash**, so that the board also brings the SoC up by itself after
> power-on without a PC. Both paths run over the **JTAG path of the BL616**
> (`ttyUSB0`); the console lies separately on `ttyUSB1`.

---

## H1.11 Summary

- The **Tang Nano 20K** is a complete small FPGA computer around the
  **GW2AR-LV18QN88C8/I7** (family **GW2A-18C**), with everything over **one USB-C cable**.
- The **teaching schematic** shows the whole data flow: USB-C → **BL616** →
  JTAG + UART → FPGA; **27 MHz** → Pin 4; FPGA ⇄ **embedded SDRAM**; FPGA ⇄
  **SPI flash**; FPGA I/O → LEDs/buttons/headers/HDMI; **5 V → LDOs → 3.3 V/1.2 V**
  (voltage values as typical values).
- In the **silicon** the chip consists of LUT4+DFF cells (**20,736 LUT4**, ~15,552
  DFF as a typical value), **46 BSRAM** (18 kbit each, typical value), **48 DSP**
  (`MULT36X36`) and **2 rPLL** (`FCLKIN` 27 MHz).
- The **"AR" special**: a **64-Mbit SDRAM** (8 MB, 2M×32, 4 banks) in the same
  package, connected via **"magic" pins** `O_sdram_*`/`IO_sdram_dq` without `.cst` –
  free working memory, but at the same time the hard 8-MB ceiling.
- Our SoC uses of it **~28 % LUT4, 8/46 BSRAM, 1 rPLL, DSP for `mul`**, runs
  at **27 MHz** (fmax ~38 MHz) and occupies the **whole SDRAM** as main RAM.
- Flashing happens over the **BL616 JTAG path**: `-b tangnano20k` into the volatile
  SRAM, `-f` permanently into the SPI flash.

With this precise picture of the device in mind, in the following chapters we
understand every utilization number and every timing decision as what it is:
dealing with *this concrete silicon*.

---

*Cross-references: board overview [1b](01b-board-detail.md) · FPGA fundamentals
[Chapter 2](02-fpga-grundlagen.md) · SDRAM [Chapter 13](13-sdram.md)/[K6](K6-sdram-controller.md) ·
M-Extension/DSP [Chapter 8](08-m-extension.md)/[V10](V10-m-extension-dsp.md) ·
PLL/clock [V9](V9-pll-takt.md) · SoC top & fmax [Chapter 14](14-soc-top.md).*
