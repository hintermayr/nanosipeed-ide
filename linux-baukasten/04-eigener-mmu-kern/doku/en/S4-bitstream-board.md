# S4 – From the Core to the Bitstream on the Board

The simulation is green – now your own RISC-V should run on **real hardware**.
This chapter leads from Verilog to a blinking/talking board.

## S4.1 The first hardware proof: the core without SDRAM

The easiest way to start is with the SoC **without** external SDRAM (CPU + BRAM + UART +
LEDs):
```bash
./build_board.sh
# yosys → nextpnr → gowin_pack → soc_core_board.fs
openFPGALoader -b tangnano20k soc_core_board.fs      # ins SRAM (flüchtig)
picocom -b 115200 /dev/ttyUSB1                        # Konsole öffnen
```
**Expectation:** On reset a banner appears over UART, the LEDs show a
running light, and typed characters are echoed back framed (`[A]`). With this
your self-built processor runs on silicon.

## S4.2 What the build does exactly

```mermaid
graph LR
  F["board_boot.c"] -->|gcc+objcopy+bin2hex| H["firmware.hex (into BRAM)"]
  S["soc_core_board.v + *.v"] -->|yosys| J[Netlist]
  C["soc_core_board.cst"] --> N
  J --> N[nextpnr-himbaechel]
  N --> P[placed]
  P --> G[gowin_pack]
  H --> G
  G --> FS["soc_core_board.fs"]
```
The firmware ends up in the **boot BRAM**, the logic is synthesized, placed and
packed. At the end stands `*.fs` – the bitstream.

## S4.3 Reading utilization and timing

`nextpnr` reports for example:
```
   LUT4: 5758/20736 (27%)   BSRAM: 8/46   fmax: 36 MHz (bei 27 MHz Zieltakt)
```
- **Utilization** < 100 % → it fits.
- **fmax ≥ target clock** (27 MHz) → timing is met.

⚠️ **Pitfall:** A BRAM described incorrectly turns into LUT RAM and blows up the
utilization (149 %). Solution: your own always block with an unconditional read port
([Chapter 14](14-soc-top.md)).

## S4.4 Adding the SDRAM

For the full 8 MB (needed for Linux/MicroPython):
```bash
./build_sdram_board.sh                                # soc_sdram_board.fs
openFPGALoader -b tangnano20k soc_sdram_board.fs
picocom -b 115200 /dev/ttyUSB1
```
**Expectation:** A self-test writes patterns across the SDRAM and reports
"SDRAM OK: all patterns read back correctly".

⚠️ **Pitfalls (real):**
- The rPLL **VCO** must be 500–1250 MHz (`ODIV_SEL` set accordingly, [Chapter 13](13-sdram.md)).
- Do **not** run nextpnr with `--vopt ioreg_in_iob` (otherwise SDRAM reads = 0).
- The SDRAM pins are **not** in the `.cst` (magic).

## S4.5 SRAM vs. SPI flash

| Method | Command | Property |
|---------|--------|-------------|
| **SRAM** | `openFPGALoader -b tangnano20k x.fs` | volatile, fast, for testing |
| **SPI flash** | `openFPGALoader -b tangnano20k -f x.fs` | permanent, survives a restart |

In the IDE these correspond to the buttons **⚡ Flash (SRAM)** and **⬇ To Flash**.

## S4.6 Assigning your own pins (.cst)

If you want to route out your own peripherals (CAN, SPI, I2S …), you add the
constraints:
```
IO_LOC "can_tx_pin" 25;
IO_PORT "can_tx_pin" IO_TYPE=LVCMOS33;
```
You find the pin numbers in the **Board/Pinout** tab of the IDE or in the Sipeed schematic.
End every line **with a semicolon** ([Chapter 4](04-toolchain.md)).

## S4.7 Debugging on the board

On the board you only see the UART. Methods:
- Use the **LEDs** as a status display (set an LED register at distinctive points).
- Sprinkle in **UART output** (`printf`-style).
- Build a **diagnostic firmware** that deliberately prints values (as we did during the
  Linux boot with the SBI probe, [Chapter 21](21-debugging-ausblick.md)).

## S4.8 Summary

- First build/flash the **core without SDRAM** (`build_board.sh`) → banner, LEDs,
  UART echo = the processor runs on silicon.
- Then **with SDRAM** (`build_sdram_board.sh`) → "SDRAM OK".
- Check **utilization < 100 %** and **fmax ≥ clock**.
- **SRAM** (volatile) for testing, **SPI flash** (`-f`) for permanence.
- Assign your own pins via the **`.cst`** (semicolon!).
- Debug via **LEDs + UART + diagnostic firmware**.

---

*Continue with [S5 – Building and booting Linux entirely yourself](S5-linux-selbst-bauen.md).*
