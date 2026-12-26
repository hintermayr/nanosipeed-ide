# S2 – Operating the NanoSipeed IDE

Now we work concretely with the IDE. Goal: select a finished system, simulate it,
build it and flash it onto the board – all with a mouse click, and understand what
happens along the way.

## S2.1 The interface

The IDE is divided into **tabs** (at the top) and a toolbar with the four
important buttons:

```
   [ ▶ Simulieren ]  [ Build ]  [ ⚡ Flash (SRAM) ]  [ ⬇ In Flash ]

   Tabs:  Editor | Blöcke | SoC | Board/Pinout | Simulator/Debugger | ...
```

- **▶ Simulate** – starts the logic simulation (iverilog) and shows waveforms.
- **Build** – synthesizes the bitstream (yosys → nextpnr → gowin_pack).
- **⚡ Flash (SRAM)** – loads the bitstream into the FPGA in a volatile way (fast, for testing).
- **⬇ To Flash** – writes it permanently into the SPI flash.

## S2.2 Selecting a system (SoC construction kit)

In the **SoC** tab you pick a finished variant. Included are, among others:

| Variant | What it does |
|----------|-------------|
| **Mini kernel** | your own RISC-V with cooperative multitasking (3 tasks) |
| **HDMI terminal** | UART input appears as text on the screen |
| **ZX80 / C64 / CPC / Apple II** | retro computer emulators with HDMI graphics + keyboard |
| **PS/2 mouse/keyboard → HDMI** | graphics with a mouse pointer |

On top of that comes the **own RISC-V SoC** (RV32IMA + peripherals) that this book builds.
You pick a variant, plus the **firmware** (the program that the CPU executes).

## S2.3 Writing firmware

In the **Editor** tab you write the firmware in C (or assembly). The IDE knows
the memory map (UART, LEDs, timer …) and offers templates. For beginners there is
the **block editor**: assemble program logic with graphical blocks, and the IDE
generates the code from them (`codegen.js`). Example firmware (C):
```c
#define LED (*(volatile unsigned*)0x02000000)
void main(void){ for(;;){ LED = LED + 1; for(volatile int d=0;d<1000000;d++); } }
```

## S2.4 Simulating (before it becomes hardware)

A click on **▶ Simulate** builds firmware + SoC and runs both in the
simulation. In the **Simulator/Debugger** tab you see:
- the **UART output** (what your program "says"),
- **waveforms** of the signals (clock, bus, registers) – like a logic analyzer.

💡 **Why simulate first?** A bug in the simulation is found in seconds
(you see every signal); on the board the same thing takes hours. This is
the most important working rule ([Chapter 1](01-einleitung.md)).

## S2.5 Building (bitstream)

**Build** runs the complete FPGA flow ([Chapter 4](04-toolchain.md)):
```
   Firmware → firmware.hex  (ins Boot-RAM)
   Verilog  → yosys (Synthese) → nextpnr (Place&Route) → gowin_pack → .fs
```
The IDE shows the **utilization** (LUT4, BSRAM …) and the **maximum
clock frequency (fmax)** – important to see whether the design fits and is fast
enough.

## S2.6 Flashing and testing

- **⚡ Flash (SRAM):** loads the bitstream into the FPGA immediately. Gone after power-off
  – ideal for experimenting.
- **⬇ To Flash:** writes it into the SPI flash. The chip then "is" this design,
  even after a restart.

Afterwards open the **serial console** (ttyUSB1, 115200) to talk to your program
– the IDE has a built-in terminal for this, alternatively `picocom -b 115200
/dev/ttyUSB1`.

## S2.7 The Board/Pinout tab

Here you see which Verilog port sits on which physical pin (the `.cst`,
[Chapter 4](04-toolchain.md)). For your own peripherals (CAN, SPI …) you assign
free header pins here.

## S2.8 The typical work cycle

```mermaid
graph LR
  A[Select firmware/SoC] --> B[▶ Simulate]
  B -->|ok| C[Build]
  B -->|error| A
  C --> D[⚡ Flash SRAM]
  D --> E[Test console]
  E -->|fits| F[⬇ To Flash permanently]
  E -->|not| A
```

This cycle – **select → simulate → build → flash → test** – is the heart of
every FPGA job and runs through all the following chapters.

## S2.9 Summary

- Four buttons: **▶ Simulate**, **Build**, **⚡ Flash (SRAM)**, **⬇ To Flash**.
- In the **SoC** tab pick a variant (including the own RISC-V); in the **Editor** write
  the firmware (also via **Blocks**).
- **Always simulate first** (UART output + waveforms), then build, then
  flash.
- The **Board/Pinout** tab shows/changes the pin assignment.
- Work cycle: **select → simulate → build → flash → test**.

---

*Continue with [S3 – Simulating your own core](S3-kern-simulieren.md).*
