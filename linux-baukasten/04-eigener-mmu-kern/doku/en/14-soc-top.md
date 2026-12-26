# Chapter 14 – The SoC Top and the Bus Fabric (M9a)

All the building blocks are ready: CPU, CLINT, PLIC, SDRAM controller, UART. Now they are
wired into a **System-on-Chip (SoC)** – a complete computer on
a single chip. Files: `soc_linux_top.v` / `soc_linux_top32.v` / `soc_core_board.v`
/ `soc_sdram_board.v`.

## 14.1 What is a "SoC"?

A **System-on-Chip** combines CPU **and** peripherals **and** memory interface
on a single chip. Our SoC top is the module that instantiates all submodules and
connects them via a shared **bus**.

📐 **Diagram – the SoC top (ASCII overview):**

```
        ┌────────────────────── SoC-Top ──────────────────────┐
        │                                                      │
        │    ┌────────┐                                        │
        │    │  CPU   │  mem_addr / mem_wdata / mem_wstrb →     │
        │    │(rv32ima│  ← mem_rdata / mem_ready               │
        │    │ +MMU)  │        │                               │
        │    └────────┘        │  Bus-Fabric (Adress-Dekoder)  │
        │                      ▼                               │
        │   ┌──────────┬──────────┬────────┬───────┬─────────┐ │
        │   │ Boot-RAM │  SDRAM   │  UART  │ CLINT │  PLIC   │ │
        │   │ (BRAM)   │(sdram32) │        │       │         │ │
        │   └──────────┴──────────┴────────┴───────┴─────────┘ │
        └──────────────────────────────────────────────────────┘
```

## 14.2 The bus fabric: who answers which address?

The CPU puts out an address – but *who* answers? This is decided by the
**address decoding**: depending on the address range, the access is routed to the right
building block. This is the **memory map** from [Chapter 1](01-einleitung.md),
cast into Verilog:
```verilog
wire is_ram   = (mem_addr < BRAM_BYTES);         // Boot-RAM
wire is_sdram = (mem_addr[31] == 1'b1);          // 0x8000_0000.. → SDRAM
wire is_clint = (mem_addr[31:16] == 16'h0201);   // CLINT
wire is_plic  = (mem_addr[31:24] == 8'h0C);      // PLIC
wire is_utx   = (mem_addr == 32'h0200_0008);     // UART senden
// ... usw.
```
Each building block delivers its read data and a `ready`; the fabric selects the
matching one and passes it back to the CPU:
```verilog
assign mem_ready = sc_ready | sdram_ready;
assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata;
```

💡 **Why individual bit comparisons instead of big `if` chains?** Each building block occupies
an address range that can be recognized by an **upper bit pattern** – bit 31
for the SDRAM, the upper 16 bits `0x0201` for the CLINT, the upper 8 bits `0x0C` for
the PLIC. A comparison of a few upper bits is cheap in hardware (a few
gates) and fast, whereas a full 32-bit comparison would be more expensive. The ranges
are deliberately chosen so that they do **not overlap** – otherwise two
building blocks would report `ready` simultaneously and the `rdata` selection would be ambiguous.

The full block diagram of the fabric, including the return path via the
`ready`/`rdata` selection:

```mermaid
flowchart TB
  CPU["CPU · rv32ima plus MMU"] --> DEC["bus fabric · address decoder"]
  DEC -->|address less than BRAM_BYTES| BRAM["boot RAM · BSRAM · from 0x00000000"]
  DEC -->|0x02000008| UART["UART · send and receive"]
  DEC -->|upper 16 bits 0x0201| CLINT["CLINT · timer and software IRQ"]
  DEC -->|upper 8 bits 0x0C| PLIC["PLIC · external IRQs"]
  DEC -->|bit 31 equals 1 · from 0x80000000| ADP["SDRAM adapter · small FSM"]
  ADP --> SDR["SDRAM controller · sdram32 · 8 MB"]
  BRAM --> MUX["select · ready and rdata"]
  UART --> MUX
  CLINT --> MUX
  PLIC --> MUX
  SDR --> MUX
  MUX --> CPU
```

## 14.3 The address map

The fabric implements a fixed **address map**. Each range, its recognizing
bit pattern and the responsible building block:

| Address range | Recognition | Building block | Response time |
|---------------|-------------|----------------|---------------|
| `0x0000_0000 ..` | `mem_addr < BRAM_BYTES` | boot RAM (BRAM) | 1 clock |
| `0x0200_0008` | exact address | UART send | 1 clock |
| `0x0200_000x` | UART range | UART status/receive | 1 clock |
| `0x0201_xxxx` | upper 16 bits `0x0201` | CLINT | 1 clock |
| `0x0C00_0000 ..` | upper 8 bits `0x0C` | PLIC | 1 clock |
| `0x8000_0000 ..` | bit 31 = 1 | SDRAM (via adapter) | many clocks |

This map is the same one that the firmware and later the Linux device tree
must also know – hardware and software must literally agree here bit for bit.
If the device tree has a different SDRAM base than `0x8000_0000`,
Linux does not find its main memory.

## 14.4 Single-clock vs. multi-clock building blocks

The building blocks answer at different speeds:
- **Boot RAM, UART, CLINT, PLIC**: in **one clock** (simple registered
  access).
- **SDRAM**: in **many clocks** (the command choreography from [Chapter 13](13-sdram.md)).

That is why the SDRAM has a small **adapter** that translates the multi-clock
req/ready bus of the controller onto the CPU bus: issue the request, wait for
`ready`, take the data, report `mem_ready` to the CPU. A small FSM with
the states `A_IDLE → A_REQ → A_RESP → A_LOW`.

```mermaid
flowchart LR
  AIDLE["A_IDLE · waits for CPU access to the SDRAM"] -->|is_sdram and access| AREQ["A_REQ · req to controller · waits for ready"]
  AREQ -->|controller ready| ARESP["A_RESP · take rdata · mem_ready to CPU"]
  ARESP --> ALOW["A_LOW · req to 0 · prepare armed"]
  ALOW --> AIDLE
```

This adapter is the reason the CPU notices nothing of the SDRAM complexity:
to it, an SDRAM access looks like any other bus access, except that `mem_ready`
comes a few clocks later. The `A_LOW` state deliberately pulls `req` briefly to 0
– that is the counterpart of the `armed` flag from Chapter 13, so that the controller recognizes the
next access as a new request.

## 14.5 The BSRAM trap – building the boot RAM correctly

The boot RAM holds the firmware. It must be mapped onto **block RAM (BSRAM)**,
not onto distributed LUT RAM – otherwise the design does not fit ([Chapter 2](02-fpga-grundlagen.md)).

⚠️ **Trap (real, central).** What is decisive is *how* you write the RAM in Verilog.
If the read access is *conditional* and mixed with other logic in the big
bus block, the synthesis does not recognize a clean RAM and builds it from LUTs → the design
jumped to **149 %** utilization (did not fit). The solution: put the RAM in its
**own** always block, with an **unconditional, registered
read port** – every clock reads, no matter what:
```verilog
reg [31:0] bram_do;
always @(posedge clk) begin
    if (ram_we) begin /* byte-genaues Schreiben */ end
    bram_do <= bram[widx];      // bedingungslos, jeden Takt → BSRAM-Inferenz
end
```
After that it dropped to **27 %** utilization and **8 BSRAM blocks**. A small
change in style, huge effect in the hardware – one of the most instructive
episodes of the project.

The reason behind it: an FPGA BSRAM block has a **clocked** read port whose
address is latched every clock. The synthesis maps a Verilog RAM onto
BSRAM only if the read code follows exactly this pattern – an unconditional
`bram_do <= bram[widx];` in its own block. Any `if` before it or any
mixing with other logic destroys the pattern, and the synthesis falls back to
LUT RAM, which costs many gates per bit.

## 14.6 Two board variants

There are two "ready" SoC tops for the board:
- **`soc_core_board.v`** – the core **without** external SDRAM (boot RAM, UART, CLINT,
  PLIC, LEDs). The first hardware proof: the custom processor runs, talks over
  UART, blinks LEDs.
- **`soc_sdram_board.v`** – the complete SoC **with** SDRAM and PLL. Here the
  32-bit SDRAM controller hangs off the embedded die.

Both have a **power-on reset** built in: a small counter holds the CPU
briefly in reset after power-up (or until the PLL has locked), then it starts
cleanly.

## 14.7 Verification: end-to-end in simulation

The SoC top is tested as a whole (`sim_m9.sh`, `sim_m9b2.sh`): one boot
firmware checks, in a single run, the **UART console**, **SDRAM accesses** (full word
and byte-accurate) and **timer interrupt** – all over the real bus fabric. The
UART output is decoded via a simulated **serial pin** (real
end-to-end path CPU → UART → wire → receiver). Result: **11/11**.

🔧 **Practice:**
```bash
./sim_m9.sh      # SoC-Top (16-Bit-SDRAM-Weg)   → PASS 11/11
./sim_m9b2.sh    # SoC-Top (32-Bit-SDRAM nativ) → PASS 11/11
```

## 14.8 From SoC to bitstream

The SoC top is the `-top` module for the synthesis ([Chapter 4](04-toolchain.md)).
The build scripts (`build_board.sh`, `build_sdram_board.sh`) run the complete
flow: build firmware → `firmware.hex` → yosys → nextpnr → gowin_pack → `.fs`. The
utilization numbers (e.g. LUT4 28 %, BSRAM 8/46, fmax 38 MHz) confirm: it fits
and meets the timing at 27 MHz.

That `fmax` (38 MHz) is above the target clock (27 MHz) is the decisive statement:
the design holds its timing with reserve, the critical path is short enough. If
`fmax` were below 27 MHz, the board would still be programmed, but would run unreliably or not
at all – so the numbers are not decoration, but the quality seal of the build.

## 14.9 Summary

- The **SoC top** wires CPU + peripherals + memory via a **bus fabric**.
- The **address decoding** routes each access by upper bit pattern to the
  right building block (the **address map** in Verilog, non-overlapping).
- Single-clock building blocks answer immediately; the **SDRAM** gets an **adapter**
  (small FSM `A_IDLE → A_REQ → A_RESP → A_LOW`) for the multi-clock access.
- The **BSRAM trap**: build the boot RAM with an **unconditional registered read port**
  – 149 % → 27 %.
- Two board variants (**without**/**with** SDRAM), both with power-on reset.
- End-to-end verified (**11/11**), then as a bitstream onto the board; `fmax` 38 MHz
  above the 27 MHz target.

With this, the **hardware** is complete. In Part III we switch to the **software**: how
do you program this bare core?

---

*Continue with [Chapter 15 – Bare-Metal Programming of the Core](15-bare-metal.md).*
