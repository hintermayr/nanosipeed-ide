# PINS – Pin Overview: all connections of the custom SoC

This chapter is the **reference table**: which wire goes to which pin of the
Tang Nano 20K when the home-built RISC-V SoC runs with SD card, HDMI console and
PS/2 keyboard? All details come from the actually flashed constraints file
[`soc_sdram_sd_board.cst`](../soc_sdram_sd_board.cst) – that is the source of
truth, not a datasheet excerpt. Anyone rebuilding it wires exactly according to this
table.

The board carries the **GW2AR-18C** (package QN88P, 88 pins). The pin numbers below
are the **physical pad numbers**, as also printed in the official Tang Nano 20K pinout.
A constraint in the `.cst` always has two parts: `IO_LOC`
(which pin) and `IO_PORT` (electrical type, pull-up, etc.).

```
IO_LOC  "ps2_clk" 73;                 // Signal ps2_clk -> physischer Pin 73
IO_PORT "ps2_clk" IO_TYPE=LVCMOS33 PULL_MODE=UP;   // 3,3-V-CMOS, interner Pull-Up
```

## PINS.1 Overall overview

| Function              | Signal(s)            | Pin(s)        | I/O type  | Note                    |
|-----------------------|----------------------|---------------|-----------|-------------------------|
| **Clock**             | `clk27`              | 4             | LVCMOS33  | 27 MHz crystal from the board |
| **UART TX**           | `uart_tx_pin`        | 69            | LVCMOS33  | → FT2232 → ttyUSB1      |
| **UART RX**           | `uart_rx_pin`        | 70            | LVCMOS33  | pull-up                 |
| **LEDs**              | `led[0]`…`led[5]`    | 15,16,17,18,19,20 | LVCMOS33 | active-low (diagnostics)  |
| **microSD CLK**       | `sdc_sck`            | 83            | LVCMOS33  | SPI clock               |
| **microSD MOSI**      | `sdc_mosi`           | 82            | LVCMOS33  | CMD                     |
| **microSD MISO**      | `sdc_miso`           | 84            | LVCMOS33  | D0, pull-up             |
| **microSD CS**        | `sdc_cs`             | 81            | LVCMOS33  | D3/chip select          |
| **HDMI clock**        | `tmds_clk_p/n`       | 33 / 34       | TLVDS     | true-LVDS pair          |
| **HDMI D0 (blue)**    | `tmds_d0_p/n`        | 35 / 36       | TLVDS     | true-LVDS pair          |
| **HDMI D1 (green)**   | `tmds_d1_p/n`        | 37 / 38       | TLVDS     | true-LVDS pair          |
| **HDMI D2 (red)**     | `tmds_d2_p/n`        | 39 / 40       | TLVDS     | true-LVDS pair          |
| **PS/2 clock**        | `ps2_clk`            | 73            | LVCMOS33  | open-drain, pull-up     |
| **PS/2 data**         | `ps2_data`           | 74            | LVCMOS33  | open-drain, pull-up     |
| **SDRAM**             | `O_sdram_*`, `IO_sdram_dq` | — (internal) | —    | magic names, no `.cst`  |

The **SDRAM** is embedded in the GW2AR-18C (8 MB) and connects to the chip via
hard-wired internal pins. Its port names (`O_sdram_clk`, `IO_sdram_dq` …) are
*magic* to the Gowin toolchain – they must **not** get an `IO_LOC` line, otherwise
the bitstream fails. That is why the SDRAM appears in the table without a pin.

## PINS.2 The HDMI/DVI output (TMDS, pins 33–40)

HDMI transmits video not as individual voltage levels, but as four
**differential pairs**: one clock and three data channels (each one wire `p` and one
`n`, running in opposite directions). On the FPGA this is produced by a `TLVDS_OBUF` (true-LVDS output buffer)
from a serial bit stream. The eight pins lie side by side in pairs:

```
Pin 33 (+) ─┐  Takt-Paar       Pin 37 (+) ─┐  Grün (D1)
Pin 34 (−) ─┘                  Pin 38 (−) ─┘
Pin 35 (+) ─┐  Blau (D0)       Pin 39 (+) ─┐  Rot  (D2)
Pin 36 (−) ─┘                  Pin 40 (−) ─┘
```

Important: in the `.cst` only the `p` pin is listed per pair, followed by the
`n` pin, on one line – the toolchain recognizes the pair by the adjacent pad number:

```
IO_LOC "tmds_clk_p" 33,34;        // p=33, n=34
IO_LOC "tmds_d0_p"  35,36;
IO_LOC "tmds_d1_p"  37,38;
IO_LOC "tmds_d2_p"  39,40;
```

The Tang Nano 20K HDMI connector carries **TMDS**, which is electrically identical to **DVI-D**.
A simple HDMI→DVI adapter is enough (video, no audio). The order
clock/blue/green/red matches the proven `hdmi.cst` of the HDMI test pattern from Volume 3,
Chapter [K14](K14-code-hdmi-tmds.md).

## PINS.3 The PS/2 keyboard (pins 73/74)

PS/2 gets by with **two lines**: clock (`ps2_clk`, pin 73) and data
(`ps2_data`, pin 74). Both are **open-drain** – the device (the keyboard) actively pulls the
line to 0 and otherwise lets a pull-up hold it high. That is why the internal pull-ups
are in the `.cst`:

```
IO_LOC "ps2_clk"  73;
IO_PORT "ps2_clk"  IO_TYPE=LVCMOS33 PULL_MODE=UP;
IO_LOC "ps2_data" 74;
IO_PORT "ps2_data" IO_TYPE=LVCMOS33 PULL_MODE=UP;
```

> ⚠️ **Level note (honest):** Pins 73/74 are on a **3.3 V bank**.
> PS/2 keyboards nominally work at **5 V**. Many modern keyboards get along with
> the 3.3 V levels and the internal pull-up, because they only pull the lines
> against ground anyway. If a keyboard stays silent, the first suspect is a too
> weak high level: then put an external pull-up (e.g. 2.2 kΩ) to **5 V** on CLK
> and DATA – or use a small level shifter. The 5 V and
> GND supply of the keyboard comes directly from the 5V/GND pins of the board.

Keyboard wiring (PS/2 connector → board):

| PS/2 signal | Board connection |
|-------------|------------------|
| CLK         | pin 73           |
| DATA        | pin 74           |
| +5 V        | 5V pin           |
| GND         | GND pin          |

## PINS.4 The console on the monitor: `console_hdmi`

The actual innovation is the core
[`console_hdmi.v`](../console_hdmi.v): a **memory-mapped text console** that mirrors the
complete Linux `hvc0` console onto the HDMI monitor and accepts the PS/2 keyboard as
input – **without a single line of Linux driver**. The trick: the console
runs over **SBI**, and SBI *is* the boot firmware ([boot_sd.c](../boot_sd.c)). Every
character the kernel outputs via SBI, the firmware additionally writes into the
text RAM of the core; every PS/2 keypress it returns as an SBI `getchar`.

The core sits in the MMIO space at base **0x0200_8000** and has four registers:

| Offset | R/W | Name | Meaning                                                 |
|--------|-----|------|---------------------------------------------------------|
| 0x00   | RW  | ADDR | write/cursor cell (`row*80 + column`, 0…4799)           |
| 0x04   | W   | CHAR | character code → `charram[ADDR]`, color → `colram`, then ADDR++ |
| 0x08   | RW  | ATTR | color attribute (bit[3:0] foreground, bit[7:4] background) |
| 0x0C   | R   | KEY  | `{valid, 23'b0, scancode}`; reading clears `valid` (pop) |

Text mode **80×60** characters (8×8 font) at **640×480@60**, green on black
(attribute 0x03). A dedicated video PLL turns 27 MHz into the **126 MHz** serial clock,
`CLKDIV ÷5` from it the **25.2 MHz** pixel clock. The TMDS chain (three
`tmds_encoder` + four `oser10x` + four `TLVDS_OBUF`) is the same as in Chapter
[K14](K14-code-hdmi-tmds.md).

Because the text RAM is **write-only**, the firmware keeps a
**shadow buffer** (`con_scr[4800]`) for scrolling: on line overflow it shifts
the buffer up by one line and redraws the screen. The PS/2 side translates
**Set-2 scancodes** into ASCII (tables `sc2`/`sc2s`) and handles the prefixes
`0xF0` (break/key released), `0xE0` (extended) and the Shift keys
`0x12`/`0x59`.

## PINS.5 Why these pins were free

The SoC uses only what it needs. The choice was made deliberately as follows:

- **HDMI 33–40:** fixed true-LVDS-capable pads – only there can `TLVDS_OBUF` sit.
  The HDMI test pattern uses the same pads, so they are proven.
- **PS/2 73/74:** free GPIO pads after the HDMI block, close together, with a
  pull-up-capable bank.
- **SD 81–84, UART 69/70, LEDs 15–20, clock 4:** unchanged from the earlier states,
  so that the existing setup and the SD card keep working without re-plugging.

With this, the custom processor is wired to all four classic computer interfaces:
**computing** (CPU+SDRAM), **seeing** (HDMI), **typing** (PS/2) and
**storing** (microSD) – plus UART as a service console.
