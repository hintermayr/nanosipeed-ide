# G6 – Memory: SRAM, DRAM, Flash & ROM

In [G4](G4-flipflops-fsm.md) we saw how feedback turns into a memory: the flip-flop
stores one bit, `n` flip-flops form a register. That is a wonderful, fast form of
memory – but also an **expensive** one. Every bit costs several transistors and takes
up chip area. Nobody builds 8 MB of main memory out of flip-flops; that would be a
chip the size of a pizza.

That is why there are **many** memory technologies, each with a different compromise
of *speed*, *density*, *cost* and the question of whether the content survives a
power failure. This chapter is the **physical and technological foundation**: it
explains *what* a bit is made of in each case – six transistors, a capacitor, a
trapped electron – and *why* that determines the properties. How our home-built
**SDRAM controller** then *operates* the DRAM is not covered here but in
[Chapter 13](13-sdram.md) and [K6](K6-sdram.md); G6 supplies the foundation beneath.

> **Mnemonic:** There is no "best" memory. There is only the most fitting compromise
> in each case. A computer therefore stacks several technologies on top of each other
> – each one where its compromise fits best.

## G6.1 Why different memories? The memory hierarchy

A processor would like best a memory that is **huge**, **lightning fast**, **cheap**
and **non-volatile** – i.e. gigabytes in size, reachable in one clock cycle, for a
few cents, and still there after switching off. That memory does not exist. Every
technology can fulfill at most three of these four wishes, never all four.

The solution of computer architecture is called the **memory hierarchy**: you arrange
several memories in layers – at the top little but blazingly fast; at the bottom a
lot but slow. Each layer buffers the one below it.

📐 **Diagram – the memory pyramid:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 360" font-family="DejaVu Sans, Arial" font-size="12">
  <polygon points="230.0,30.0 222.0,46.0 238.0,46.0" fill="#b23b3b"/>
  <text x="230.0" y="22.0" text-anchor="middle" fill="#b23b3b" font-size="12">faster &#183; more expensive &#183; smaller</text>
  <polygon points="230.0,48.0 190.0,104.0 270.0,104.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="190.0,106.0 270.0,106.0 312.0,162.0 148.0,162.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="148.0,164.0 312.0,164.0 354.0,220.0 106.0,220.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="106.0,222.0 354.0,222.0 398.0,282.0 62.0,282.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="230.0" y="92.0" text-anchor="middle" fill="#10233f" font-size="12">Registers (DFFs)</text>
  <text x="230.0" y="140.0" text-anchor="middle" fill="#10233f" font-size="12">SRAM / block RAM</text>
  <text x="230.0" y="196.0" text-anchor="middle" fill="#10233f" font-size="12">DRAM / SDRAM</text>
  <text x="230.0" y="256.0" text-anchor="middle" fill="#10233f" font-size="12">Flash / SSD / SD card</text>
  <polygon points="230.0,300.0 222.0,284.0 238.0,284.0" fill="#2e7d32"/>
  <text x="230.0" y="320.0" text-anchor="middle" fill="#2e7d32" font-size="12">larger &#183; cheaper &#183; slower &#183; persists</text>
  <line x1="252.0" y1="76.0" x2="430.0" y2="76.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="252.0" cy="76.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="72.0" text-anchor="start" fill="#10233f" font-size="12">~32 words, 1 clock, volatile</text>
  <text x="436.0" y="88.0" text-anchor="start" fill="#10233f" font-size="11">x0..x31 (G4), inside the processor</text>
  <line x1="293.0" y1="134.0" x2="430.0" y2="134.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="293.0" cy="134.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="130.0" text-anchor="start" fill="#10233f" font-size="12">KB range, 1 clock, volatile</text>
  <text x="436.0" y="146.0" text-anchor="start" fill="#10233f" font-size="11">boot RAM in the FPGA (ch. 14)</text>
  <line x1="335.0" y1="192.0" x2="430.0" y2="192.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="335.0" cy="192.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="188.0" text-anchor="start" fill="#10233f" font-size="12">MB..GB, many clocks, volatile</text>
  <text x="436.0" y="204.0" text-anchor="start" fill="#10233f" font-size="11">8 MB SDRAM (ch. 13)</text>
  <line x1="378.0" y1="252.0" x2="430.0" y2="252.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="378.0" cy="252.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="248.0" text-anchor="start" fill="#10233f" font-size="12">GB..TB, slow, NON-volatile</text>
  <text x="436.0" y="264.0" text-anchor="start" fill="#2e7d32" font-size="11">bitstream &amp; firmware, SPI flash</text>
</svg>

The decisive pattern: **the higher up, the faster and more expensive per bit; the
further down, the larger and cheaper.** The top three layers are **volatile** – their
content disappears on power-off. Only at the very bottom, with flash, does the memory
become **non-volatile**: it keeps its content even without power. That is why the
*program* lives permanently in flash and is copied into faster, volatile layers at
startup.

💡 **Background – why does the pyramid work at all?** Because programs access
**locally**: they work for a while on the same few data (temporal locality) and on
neighboring addresses (spatial locality). As a result the "hot" data land in the
fast upper layers and the cold ones in the slow lower layers – and *on average* the
memory feels almost as fast as its top, although it is almost as large as its base.
Without locality the whole idea would not hold.

## G6.2 The great dividing line: volatile vs. non-volatile

Before we go into the individual technologies, the most important classification of
all – it decides *what* a memory is good for:

| Property           | **volatile**                  | **non-volatile**               |
|--------------------|-------------------------------|--------------------------------|
| Content without power | **gone**                   | **persists**                   |
| How it is stored   | ongoing voltage / charge      | lasting material state         |
| Typical examples   | SRAM, DRAM, registers         | Flash, EEPROM, ROM, hard disk  |
| Typical use        | working memory, caches        | program, data, configuration   |
| Speed              | fast                          | rather slow (esp. writing)     |

The reason for the separation is **physical**. Volatile memory holds its bit in an
*active* state – a feedback loop that needs power (SRAM), or a charge that must be
constantly replenished (DRAM). Pull the power, and the state collapses.
Non-volatile memory, by contrast, changes a *material* permanently – e.g. locks
electrons behind an insulating layer (flash). That stays until you actively change it
again.

⚠️ **Common misconception.** "RAM" (random access memory) means only **randomly
accessible** – you can address any location directly, without having to wind through
as with a tape. It does **not** mean "volatile". A ROM, too, is technically randomly
accessible. That SRAM and DRAM are volatile is due to their *cell*, not to the "RAM"
in the name. Conversely, "ROM" (read-only memory) historically means "read only", but
modern "ROMs" such as flash can well be written – just slowly and with a limited
number of times.

## G6.3 SRAM: the 6-transistor bit

**SRAM** (static RAM) is the direct further development of the latch from
[G4](G4-flipflops-fsm.md). Each bit is a small, self-supporting feedback loop made of
**two cross-coupled inverters** – exactly the principle of the SR latch, only in its
most compact form optimized for memory. In addition come two **access transistors**
that connect the cell to the data lines. That makes **six transistors** per bit in
total (6T cell).

📐 **Diagram – the 6T SRAM cell:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 330" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="90.0" y1="40.0" x2="560.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="320.0" y="28.0" text-anchor="middle" fill="#10233f" font-size="12">Word line (WL) &#8211; enables the access</text>
  <line x1="200.0" y1="58.0" x2="200.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="200.0" cy="40.0" r="3" fill="#3a5a8c"/>
  <line x1="440.0" y1="58.0" x2="440.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="440.0" cy="40.0" r="3" fill="#3a5a8c"/>
  <rect x="172.0" y="58.0" width="56.0" height="34.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="200.0" y="80.0" text-anchor="middle" fill="#10233f" font-size="12">M5</text>
  <rect x="412.0" y="58.0" width="56.0" height="34.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="80.0" text-anchor="middle" fill="#10233f" font-size="12">M6</text>
  <line x1="200.0" y1="92.0" x2="200.0" y2="150.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="440.0" y1="92.0" x2="440.0" y2="150.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="214.0" y="110.0" text-anchor="start" fill="#b23b3b" font-size="12" font-family="DejaVu Sans Mono,monospace">Q</text>
  <text x="454.0" y="110.0" text-anchor="start" fill="#b23b3b" font-size="12" font-family="DejaVu Sans Mono,monospace">Q&#772;</text>
  <rect x="150.0" y="150.0" width="120.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="210.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Inverter A</text>
  <text x="210.0" y="191.0" text-anchor="middle" fill="#10233f" font-size="10">(2 transistors)</text>
  <rect x="370.0" y="150.0" width="120.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="430.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Inverter B</text>
  <text x="430.0" y="191.0" text-anchor="middle" fill="#10233f" font-size="10">(2 transistors)</text>
  <path d="M210,206 L210,248 L440,248 L440,206" fill="none" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210.0" y1="230.0" x2="210.0" y2="207.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="210.0,207.0 213.8,214.0 206.2,214.0" fill="#3a5a8c"/>
  <line x1="440.0" y1="230.0" x2="440.0" y2="207.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="440.0,207.0 443.8,214.0 436.2,214.0" fill="#3a5a8c"/>
  <text x="325.0" y="243.0" text-anchor="middle" fill="#3a5a8c" font-size="10">Feedback</text>
  <text x="320.0" y="272.0" text-anchor="middle" fill="#10233f" font-size="11">The inverters support each other: Q and Q&#772; stay stable (no refresh)</text>
  <line x1="90.0" y1="58.0" x2="90.0" y2="300.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="172.0" y1="75.0" x2="90.0" y2="75.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="90.0" cy="75.0" r="3" fill="#3a5a8c"/>
  <text x="90.0" y="316.0" text-anchor="middle" fill="#10233f" font-size="10">Bit line BL</text>
  <line x1="560.0" y1="58.0" x2="560.0" y2="300.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="468.0" y1="75.0" x2="560.0" y2="75.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="560.0" cy="75.0" r="3" fill="#3a5a8c"/>
  <text x="560.0" y="316.0" text-anchor="middle" fill="#10233f" font-size="10">Bit line Q&#772;L (/BL)</text>
</svg>

As long as power is applied, the two inverters hold each other: if `Q`=1, inverter A
drives `Q̄`=0, and inverter B drives `Q`=1 back. The bit stands stable "by itself" –
hence *static*. No refresh needed (unlike DRAM, G6.4).

This is how you access it: for **reading/writing** you activate the **word line**
(WL); the access transistors M5/M6 connect the cell to the two **bit lines**. When
reading, a sense amplifier "feels" which bit line the cell pulls down slightly; when
writing, you drive the bit lines strongly and flip the feedback loop into the desired
state.

The properties follow directly from the structure:

| Property        | SRAM                                                      |
|-----------------|----------------------------------------------------------|
| Speed           | **very fast** (one clock, no detour through rows)        |
| Density         | **low** (6 transistors per bit → lots of area)           |
| Cost per bit    | **high**                                                 |
| Volatile?       | **yes** – without power the feedback collapses           |
| Refresh?        | **no** (hence "static")                                  |
| Typical use     | caches, register files, on-chip RAM, FPGA block RAM      |

### SRAM in the FPGA: BSRAM and distributed LUT RAM

Our FPGA has no external SRAM – but it has **SRAM built in**, in two forms (cf.
[Chapter 2](02-fpga-grundlagen.md), section 2.5):

- **BSRAM (block RAM):** Ready-made, dedicated SRAM blocks of ~2 KB (18 Kbit) each,
  distributed across the chip. This is where we place larger on-chip memories. **Our
  boot RAM is exactly such a BSRAM** – the small, fast RAM from which the CPU fetches
  its first instructions after reset (details in [Chapter 14](14-soc-top.md),
  section M9b.1).

- **Distributed LUT RAM:** You can also repurpose the LUTs themselves (which are,
  at heart, small 16-bit memories, G2) as tiny RAM cells. This is practical for very
  small memories, but **expensive**: every bit eats logic cells.

⚠️ **The BSRAM inference trap (really encountered).** If you describe a memory
"unfavorably" in Verilog, the toolchain accidentally maps it as *distributed LUT RAM*
instead of BSRAM – and the design explodes in utilization (for us the boot RAM jumped
to 149 % and no longer fit). The trick that gets the tools to use BSRAM, and the whole
story, are in [Chapter 14](14-soc-top.md) (M9b.1) and [K6](K6-sdram.md); here we just
note: *which* SRAM form the FPGA chooses depends sensitively on how you describe the
memory.

## G6.4 DRAM: the 1-transistor-1-capacitor bit

If 6 transistors per bit are too expensive – how does memory become *dense*? The
answer is **DRAM** (dynamic RAM). It stores each bit as **charge in a tiny
capacitor**, controlled via **a single transistor**. This is the **1T1C cell** (one
transistor, one capacitor) – the densest main memory that technology knows.

📐 **Diagram – the 1T1C DRAM cell:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 300" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="70.0" y1="45.0" x2="380.0" y2="45.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="225.0" y="33.0" text-anchor="middle" fill="#10233f" font-size="12">Word line (WL)</text>
  <rect x="200.0" y="65.0" width="70.0" height="46.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="235.0" y="86.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">T</text>
  <text x="235.0" y="101.0" text-anchor="middle" fill="#10233f" font-size="10">(access)</text>
  <line x1="235.0" y1="65.0" x2="235.0" y2="45.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="235.0" cy="45.0" r="3" fill="#3a5a8c"/>
  <line x1="90.0" y1="65.0" x2="90.0" y2="230.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="200.0" y1="88.0" x2="90.0" y2="88.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="90.0" cy="88.0" r="3" fill="#3a5a8c"/>
  <text x="90.0" y="246.0" text-anchor="middle" fill="#10233f" font-size="10">Bit line BL</text>
  <line x1="235.0" y1="111.0" x2="235.0" y2="140.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210.0" y1="140.0" x2="260.0" y2="140.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="210.0" y1="152.0" x2="260.0" y2="152.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="235.0" y1="152.0" x2="235.0" y2="186.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="221.0" y1="186.0" x2="249.0" y2="186.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="226.0" y1="192.0" x2="244.0" y2="192.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="230.0" y1="198.0" x2="240.0" y2="198.0" stroke="#1a3a6b" stroke-width="2"/>
  <text x="290.0" y="142.0" text-anchor="start" fill="#10233f" font-size="12">Capacitor C</text>
  <text x="290.0" y="158.0" text-anchor="start" fill="#10233f" font-size="10">stores the charge = the bit</text>
  <text x="235.0" y="262.0" text-anchor="middle" fill="#10233f" font-size="12">charged = 1 &#183; empty = 0</text>
  <text x="235.0" y="282.0" text-anchor="middle" fill="#b23b3b" font-size="12">Charge slowly leaks away &#8594; refresh needed!</text>
</svg>

For **reading** you activate the word line, the transistor opens, and the tiny charge
of the capacitor slightly shifts the potential of the bit line; a sensitive sense
amplifier decides 0 or 1 from that. For **writing** you drive the bit line and charge
(or discharge) the capacitor through the open transistor.

Two consequences follow inevitably from this frugal structure:

1. **Refresh.** A real capacitor is not perfect – its charge **leaks away** through
   leakage currents within milliseconds. That is why every cell must be **refreshed**
   thousands of times per second: read out and immediately rewritten fresh. Exactly
   this constant need for refreshing makes DRAM *dynamic* (as opposed to *static*
   SRAM, which holds itself).
2. **Destructive read.** Reading partly discharges the capacitor; the cell has to be
   rewritten after every read anyway. The sense amplifier does that at the same time.

### Rows, columns, banks, RAS/CAS

To build affordable addressing out of billions of such cells, they are arranged in a
**grid of rows and columns**, several grids side by side as **banks**. Access is
**two-stage**, and this is exactly where the classic signal names come from:

- **RAS** (row address strobe): First you select a whole row with the **row address**
  and load it into an intermediate buffer (the row amplifier) – you "open" the row.
- **CAS** (column address strobe): Then you select the desired cell within the open
  row with the **column address** for reading/writing.

📐 **Diagram – row/column organization:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 260" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="290.0" y="22.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Column address (CAS) &#8594;</text>
  <text x="175.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">0</text>
  <text x="215.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">1</text>
  <text x="255.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">2</text>
  <text x="295.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">3</text>
  <text x="335.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">4</text>
  <text x="375.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">5</text>
  <rect x="150.0" y="60.0" width="260.0" height="128.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="146.0" y="82.0" text-anchor="end" fill="#10233f" font-size="10">Row 0</text>
  <circle cx="175.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="112.0" text-anchor="end" fill="#10233f" font-size="10">Row 1</text>
  <circle cx="175.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="142.0" text-anchor="end" fill="#10233f" font-size="10">Row 2</text>
  <circle cx="175.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <rect x="242.0" y="127.0" width="26.0" height="22.0" fill="#b23b3b" stroke="#7a1f1f" stroke-width="1"/>
  <circle cx="255.0" cy="138.0" r="3.5" fill="#ffffff"/>
  <circle cx="295.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="172.0" text-anchor="end" fill="#10233f" font-size="10">Row 3</text>
  <circle cx="175.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <text x="70.0" y="84.0" text-anchor="start" fill="#3a5a8c" font-size="10">RAS</text>
  <line x1="92.0" y1="96.0" x2="140.0" y2="138.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="140.0,138.0 132.2,136.3 137.2,130.5" fill="#3a5a8c"/>
  <text x="470.0" y="78.0" text-anchor="start" fill="#10233f" font-size="10">= 1T1C cell</text>
  <circle cx="455.0" cy="74.0" r="3" fill="#3a5a8c"/>
  <rect x="442.0" y="130.0" width="26.0" height="16.0" fill="#b23b3b" stroke="#7a1f1f" stroke-width="1"/>
  <text x="474.0" y="142.0" text-anchor="start" fill="#10233f" font-size="10">= addressed bit</text>
  <text x="280.0" y="214.0" text-anchor="middle" fill="#10233f" font-size="11">Sequence: 1. open row (RAS) &#8594; 2. read/write column (CAS) &#8594; 3. precharge</text>
  <text x="280.0" y="236.0" text-anchor="middle" fill="#10233f" font-size="11">Several such grids side by side = banks (bank 0..3)</text>
</svg>

This two-stage scheme is the reason why DRAM accesses take **several clock cycles**
and why the controller has to perform so much choreography. It is the price for the
enormous density.

### SDR-SDRAM: synchronously clocked

Modern DRAM is **SDRAM** (synchronous DRAM): all commands (open row, read column,
refresh, close) run **clock-synchronously** – in lockstep with a clock signal,
exactly in the sense of the synchronous design from [G4](G4-flipflops-fsm.md),
section G4.7. "SDR" (single data rate) means: one data word per clock (as opposed to
DDR, which transfers on the rising *and* falling edge).

**Our board** has exactly such a single-data-rate SDRAM: **8 MB, 32 bits wide, 4
banks** – and the peculiarity that the SDRAM die sits **in the same package** as the
FPGA (the GW2AR-18C combines the FPGA and SDRAM dies in one package, cf.
[Chapter 2](02-fpga-grundlagen.md), section 2.7). How our home-built **32-bit
controller** generates the RAS/CAS/refresh commands described above, runs the init
sequence and meets the timing is the entire content of [Chapter 13](13-sdram.md) and
[K6](K6-sdram.md) – G6 only explains *why* DRAM demands this treatment in the first
place.

| Property        | DRAM / SDRAM                                               |
|-----------------|-----------------------------------------------------------|
| Speed           | medium (multi-cycle: open row, then column)               |
| Density         | **very high** (1 transistor + 1 capacitor per bit)        |
| Cost per bit    | **low**                                                   |
| Volatile?       | **yes**                                                   |
| Refresh?        | **yes** – mandatory, otherwise data loss                  |
| Typical use     | **main memory** (our 8 MB)                                |

💡 **Background – SRAM vs. DRAM in one sentence.** SRAM holds its bit in a *running
feedback loop* (fast, large, expensive, no refresh); DRAM holds it in a *leaking
charge* (dense, cheap, but slower and in need of refresh). It is exactly this contrast
that is the reason why a computer uses **both**: a little fast SRAM on top, lots of
cheap DRAM as main memory.

## G6.5 Flash & EEPROM: the trapped electron

All memories so far are **volatile**: pull the power, and everything is gone. So where
does the *program* that runs after power-on come from? From **non-volatile** memory –
today almost always **flash**.

The trick of flash (and of its older relative EEPROM) is the **floating gate**. A
flash transistor has, in addition to the normal control gate, a second gate
**completely enclosed by insulator**. If you bring electrons in there, they sit in
the trap: the insulator doesn't let them out again – **even without power**. The
trapped charge measurably shifts the switching threshold of the transistor, and *that*
is the stored bit.

📐 **Diagram – the floating-gate cell:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 620 260" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="280.0" y1="32.0" x2="280.0" y2="50.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="290.0" y="42.0" text-anchor="start" fill="#b23b3b" font-size="10">Control voltage</text>
  <rect x="160.0" y="50.0" width="240.0" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280.0" y="67.0" text-anchor="middle" fill="#10233f" font-size="12">Control gate</text>
  <rect x="160.0" y="80.0" width="240.0" height="16.0" fill="#e6e6ee" stroke="#9aa3b5" stroke-width="1"/>
  <text x="280.0" y="92.0" text-anchor="middle" fill="#555" font-size="10">Insulator</text>
  <rect x="180.0" y="100.0" width="200.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280.0" y="114.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">FLOATING GATE</text>
  <circle cx="250.0" cy="126.0" r="4" fill="#2e7d32"/>
  <circle cx="280.0" cy="126.0" r="4" fill="#2e7d32"/>
  <circle cx="310.0" cy="126.0" r="4" fill="#2e7d32"/>
  <rect x="160.0" y="140.0" width="240.0" height="16.0" fill="#e6e6ee" stroke="#9aa3b5" stroke-width="1"/>
  <text x="280.0" y="152.0" text-anchor="middle" fill="#555" font-size="10">Insulator</text>
  <rect x="160.0" y="160.0" width="240.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="200.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Source</text>
  <text x="280.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Channel</text>
  <text x="360.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Drain</text>
  <line x1="380.0" y1="118.0" x2="432.0" y2="118.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="432.0" cy="118.0" r="3" fill="#3a5a8c"/>
  <text x="438.0" y="114.0" text-anchor="start" fill="#2e7d32" font-size="12">trapped electrons</text>
  <text x="438.0" y="130.0" text-anchor="start" fill="#10233f" font-size="10">= stored bit,</text>
  <text x="438.0" y="144.0" text-anchor="start" fill="#2e7d32" font-size="10">persists WITHOUT power!</text>
  <text x="280.0" y="225.0" text-anchor="middle" fill="#10233f" font-size="11">Charge inside &#8594; programmed (0) &#183; empty &#8594; erased (1)</text>
</svg>

- **Writing (programming):** With increased voltage, you "shoot" electrons through
  the insulator onto the floating gate (tunneling effect / hot-electron injection).
- **Erasing:** With reversed voltage you pull them out again. Flash always erases
  **block-wise** (whole sectors at once) – hence the name "flash" (the "lightning-fast"
  erasing of a whole block).
- **Reading:** You only measure the switching threshold – fast and gentle.

⚠️ **Limited erase/write cycles.** Every tunneling through the insulator damages it a
tiny bit. After typically **10,000 to 100,000** erase/write cycles, a cell "wears out"
and no longer holds its bit reliably. That is why SSDs and SD cards use **wear
leveling** (they distribute write accesses evenly across all cells). **Reading**, by
contrast, practically doesn't wear anything out. For program code that is rarely
written but often read, this is ideal.

### NOR vs. NAND flash

Flash comes in two forms, depending on *how* the cells are wired:

| Property          | **NOR flash**                   | **NAND flash**                  |
|-------------------|---------------------------------|---------------------------------|
| Access            | random, readable byte by byte   | only page/block-wise            |
| Read speed        | fast, directly executable       | slower, load into buffer first  |
| Density / cost    | lower / more expensive          | **very high / very cheap**      |
| "eXecute in place"| **yes** (code directly executable) | no (copy to RAM first)       |
| Typical use       | firmware, boot ROM, bitstreams  | SSDs, SD cards, USB sticks      |

Roughly: **NOR** is the fast, randomly readable, more expensive code memory; **NAND**
is the dense, cheap mass storage that is read and written only in larger chunks
(pages).

### Flash in our project: the board's SPI flash

This is where the circle closes back to the project. Our FPGA configuration – the
**bitstream** (`.fs`), i.e. "the circuit itself" from [Chapter 2](02-fpga-grundlagen.md)
– is volatile: if you load it only into the FPGA, it is gone after switching off. So
that the board starts by itself **without a PC**, you write the bitstream
**permanently into the board's SPI flash**:

🔧 **Hands-on – volatile vs. permanent flashing:**

```bash
openFPGALoader        design.fs     # only into FPGA SRAM  → gone after reset
openFPGALoader -f     design.fs     # into SPI flash       → persists, autostart
```

At power-on the FPGA loads its bitstream **on its own from this SPI flash** (a small
NOR flash chip, connected via a serial SPI line – hence the serial interface from
[G4](G4-flipflops-fsm.md), section G4.8). The **firmware** for the CPU also lies
there for us. The SPI flash is thus the non-volatile base of the pyramid from G6.1: it
survives the power failure and delivers, after power-on, everything that the volatile
layers (BSRAM, SDRAM) then take up.

## G6.6 ROM and mask ROM – for completeness

Historically at the beginning stood the **ROM** (read-only memory): memory whose
content is **fixed** and is only read. The purest form is the **mask ROM**: the bits
are "wired in" permanently already during chip manufacturing by the exposure
**mask** – present/absent connections encode 0 and 1. This is extremely cheap in
volume and non-volatile, but **unchangeable after manufacturing**. It is used for
things that never change (hard-wired boot code in large series, character sets).

In between there was historically a whole staircase: **PROM** (one-time programmable
by the user), **EPROM** (erasable by UV light – the chips with the little window) and
**EEPROM** (electrically erasable, byte by byte). Flash is basically the grandchild of
the EEPROM: electrically erasable, but only block-wise – but much denser and cheaper.

💡 **Background – "ROM" today is mostly flash.** When modern systems speak of "boot
ROM" or "firmware ROM", physically there is almost always a **flash** behind it – it
merely *behaves* ROM-like (is only read in normal operation). True mask ROM is found
only in very high volumes. The term "ROM" today therefore describes more the *role*
(read-only, non-volatile program memory) than the *technology*.

## G6.7 The big comparison table

All technologies of this chapter side by side – this is the map to which the rest of
the book refers:

| Technology  | Cell (bit)               | volatile? | Speed   | Density | Cost/bit   | Typical use                          |
|-------------|--------------------------|-----------|---------|--------|------------|--------------------------------------|
| **Register**| flip-flop (many trans.)  | yes       | highest | very low | very high | CPU registers `x0..x31` (G4)        |
| **SRAM**    | 6 transistors (6T)       | yes       | very high | low  | high       | cache, **BSRAM boot RAM** (ch. 14)   |
| **DRAM/SDRAM**| 1 trans. + 1 capacitor | yes       | medium  | very high | low     | **main memory** 8 MB (ch. 13)        |
| **NOR flash** | floating-gate trans.   | **no**    | medium (read) | medium | medium | **bitstream & firmware** (SPI flash) |
| **NAND flash**| floating-gate trans.   | **no**    | slow    | very high | very low | SSD, **SD card**, USB stick         |
| **EEPROM**  | floating gate (byte-wise)| **no**    | slow    | low    | high       | small configurations, calibration    |
| **Mask ROM**| fixed wiring             | **no**    | fast    | high   | very low*  | unchangeable code (large series)     |

\* Mask ROM is cheap only in very high volumes; the fixed manufacturing mask pays off
only from large quantities.

Read the table from top to bottom as a journey through the pyramid from G6.1: at the
top expensive/fast/volatile, at the bottom cheap/slow/non-volatile. Each row has its
fixed place in the system – and almost all of them actually appear in our project.

## G6.8 Summary

- There is **no** ideal memory (huge + fast + cheap + non-volatile at once). That is
  why technologies are layered in a **memory hierarchy**: at the top fast/expensive/
  small (registers, SRAM), at the bottom large/cheap/slow (DRAM, flash). It holds
  because programs access **locally**.
- The great dividing line is **volatile** (SRAM, DRAM – content gone without power)
  vs. **non-volatile** (flash, ROM – content persists). "RAM" means *randomly
  accessible*, not *volatile*.
- **SRAM** = **6-transistor cell** (two cross-coupled inverters): very fast, but large
  and expensive; **no refresh**. In the FPGA as **BSRAM** (our **boot RAM**, ch. 14)
  and as distributed LUT RAM – beware the **BSRAM inference trap**
  ([Chapter 14](14-soc-top.md) / [K6](K6-sdram.md)).
- **DRAM** = **1-transistor-1-capacitor cell**: extremely dense and cheap, but in need
  of **refresh** (charge leaks away) and multi-cycle (**rows/columns/banks**,
  **RAS/CAS**). **SDRAM** makes this clock-synchronous. Our **32-bit SDRAM** (8 MB,
  embedded GW2AR die) is covered in [Chapter 13](13-sdram.md) / [K6](K6-sdram.md) – G6
  supplies only the physics beneath.
- **Flash/EEPROM** are **non-volatile** thanks to the **floating gate** (trapped
  electrons). **NOR** (fast, random, code) vs. **NAND** (dense, cheap, mass storage).
  Limited **erase/write cycles**. Our **bitstream & firmware** live in the board's
  **SPI flash** (`openFPGALoader -f`).
- **ROM/mask ROM** are the historical, hard-wired read-only memory; what is called
  "ROM" today is mostly a **flash** used in a ROM-like way.

With that we know *what* memory is made of. How you combine many such cells into an
addressable **memory word** and address it via a **bus** was shown in
[G5](G5-speicher-busse.md); how our controller operates the concrete SDRAM follows in
[Chapter 13](13-sdram.md).

---

*Continue with [K1 – Overview of the code walkthrough](K1-ueberblick.md).*
