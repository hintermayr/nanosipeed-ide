# S1 – Installing the Tools & the NanoSipeed IDE

Part VI is the **practical step-by-step do-it-yourself guide**. We
start at the very beginning: What must be installed, and how do you get the NanoSipeed
IDE running? By the end of this chapter you have a ready-to-use environment.

## S1.1 What You Need

| What | For what | From where |
|-----|-------|-------|
| **Tang Nano 20K** | the hardware | Sipeed / retailer |
| **USB-C cable** | power + programming | – |
| **oss-cad-suite** | yosys, nextpnr, gowin_pack, openFPGALoader, iverilog | YosysHQ (GitHub releases) |
| **riscv-none-elf-gcc** | firmware (bare-metal) | xPack / GitHub |
| **riscv64-linux-gnu-gcc** | Linux kernel | `apt install gcc-riscv64-linux-gnu` |
| **Node.js + Electron** | the NanoSipeed IDE | nodejs.org / `npm` |
| **Python 3 + pyserial** | upload scripts | `pip install pyserial` |

## S1.2 The FPGA Toolchain: oss-cad-suite

Everything that turns Verilog into a bitstream sits in a single package:
```bash
# herunterladen (passende Version von github.com/YosysHQ/oss-cad-suite-build)
tar xf oss-cad-suite-linux-x64-*.tgz -C $HOME
# in jeder Shell verfügbar machen:
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```
🔧 **Test:**
```bash
yosys --version && nextpnr-himbaechel --version && openFPGALoader --version
```

## S1.3 The RISC-V Compilers

**Bare-metal** (firmware, SBI, MicroPython – without an operating system):
```bash
# xPack-Toolchain entpacken (github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack)
tar xf xpack-riscv-none-elf-gcc-*.tar.gz -C $HOME
# liegt dann z. B. unter ~/oss-cad-suite/bin/riscv-none-elf-gcc (oder eigener Pfad)
riscv-none-elf-gcc --version
```
**Linux-targeted** (only needed for building the kernel, see [S5](S5-linux-selbst-bauen.md)):
```bash
sudo apt install gcc-riscv64-linux-gnu
```

## S1.4 Connecting and Detecting the Board

Plug in USB-C. Two serial devices should appear:
```bash
ls /dev/ttyUSB*         # ttyUSB0 = JTAG (Flashen), ttyUSB1 = UART (Konsole)
openFPGALoader --detect # sollte "Gowin GW2A(R)-18(C)" melden
```
If nothing appears: check permissions (group `plugdev`/`dialout`) or install Sipeed's
udev rules.

## S1.5 Installing the NanoSipeed IDE

The IDE is an **Electron app** (cross-platform). In the project directory:
```bash
npm install          # Abhängigkeiten holen
npm start            # IDE starten (electron .)
```
The IDE finds the oss-cad-suite and the RISC-V compilers automatically via the
`PATH` (or asks for the path). A click on "Detect toolchain" checks whether
everything is found.

## S1.6 What the IDE Can Do (Overview)

```mermaid
graph LR
  A["Projekt wählen:<br/>SoC-Variante /<br/>Firmware / Blöcke"] --> B["▶ Simulieren<br/>(iverilog + Waves)"]
  A --> C["Build<br/>(yosys→nextpnr→pack)"]
  C --> D["⚡ Flash (SRAM)<br/>flüchtig"]
  C --> E["⬇ In Flash<br/>dauerhaft"]
```

The IDE combines:
- an **editor** for firmware (C/assembly) and a **block editor** (graphical),
- a **SoC construction kit**: ready-made system variants (minikernel, HDMI terminal, retro
  emulators …) and the **custom RISC-V**,
- a **simulator/debugger** with waveform display,
- **build** (bitstream) and **flash** (SRAM/SPI flash) at the push of a button,
- a **board/pinout** tab that shows the pin assignment,
- targets beyond RISC-V as well (PIC8/PIC16 microcontrollers).

Details on operation in [S2](S2-ide-bedienen.md).

## S1.7 Everything "by Hand" Too (without the IDE)

The IDE is convenient, but nothing requires it: every step can also be done purely
on the command line – which is exactly what the project's scripts show
(`build_board.sh`, `sim_m5.sh`, `build-kernel.sh` …). This book describes both
paths, so you understand *what* the IDE does under the hood.

## S1.8 Summary

- You need: **oss-cad-suite** (FPGA flow), **riscv-none-elf-gcc** (firmware),
  optionally **riscv64-linux-gnu-gcc** (kernel), **Node/Electron** (IDE), **pyserial**.
- Set `PATH` to the oss-cad-suite, connect the board via USB-C → **ttyUSB0
  (JTAG)** / **ttyUSB1 (console)**.
- Start the IDE with `npm install && npm start`; it bundles editor, SoC construction kit,
  simulator, build, and flash.
- Everything also works **by hand** on the command line (the project scripts show it).

---

*Continue with [S2 – Operating the NanoSipeed IDE](S2-ide-bedienen.md).*
