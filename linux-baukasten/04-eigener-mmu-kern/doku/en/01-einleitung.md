# Chapter 1 – Introduction & Project Overview

## 1.1 What is this about?

Imagine holding a piece of hardware in your hand on which **nothing** is
predefined – no processor, no memory controller, no BIOS. Just a field of logic
cells that you can wire up however you like. Your task: to shape a **complete
computer** out of this empty field, one that in the end boots a real Linux.

That is exactly what this project is. The "empty field" is an **FPGA** (Field
Programmable Gate Array) on the **Sipeed Tang Nano 20K** – a board for about
20 euros. On it, layer by layer, the following takes shape:

1. a **custom RISC-V processor** (the CPU that executes instructions),
2. the **peripherals** around it (timer, interrupt controller, serial console),
3. a **memory controller** for the board's 8 MB of SDRAM,
4. the **firmware** (a lean "SBI", the counterpart to the BIOS/UEFI),
5. and finally the attempt to start **Linux** as the operating system on it.

What makes this special: **every single building block is self-designed.** No
off-the-shelf processor core is purchased, no ready-made IP library is included.
The processor, the memory controller, the firmware – everything is built by hand,
line by line, and tested individually.

## 1.2 Why would anyone do this?

There are ready-made, proven solutions (e.g. the VexRiscv core or off-the-shelf
microcontrollers). So why build everything yourself? Three reasons:

- **Understanding.** Whoever builds a processor themselves afterwards understands
  what *really* happens when a CPU executes an instruction, how virtual memory
  works, how an operating system boots. You do not acquire this knowledge by
  plugging ready-made blocks together.
- **Control.** Every behavior is traceable and changeable. There is no
  "black box".
- **It's possible.** The open RISC-V architecture and open FPGA tools make it
  possible today to pull something like this off as a single person. Ten years
  ago it would have been unthinkable.

💡 **Background – the scope.** Building a computer that boots Linux from the logic
cell up yourself touches practically every level of computer science: digital
circuits, computer architecture, operating systems, compilers, firmware. It is a
"microcosm" of all of computer technology.

## 1.3 The Hardware: Tang Nano 20K

The board carries an FPGA chip from **Gowin**, type **GW2AR-LV18QN88C8/I7** (GW2AR-18C
for short). For us, these properties matter:

| Resource | Amount | What we use it for |
|-----------|-------|----------------------|
| Logic cells (LUT4) | ~20,736 | all the logic (CPU, controllers …) |
| Flip-flops (DFF) | ~15,552 | all registers/states |
| Block RAM (BSRAM) | 46 blocks | the boot RAM, internal buffers |
| DSP blocks | 48 | the hardware multiplier |
| PLL | 2 | clock generation |
| **Embedded SDRAM** | **8 MB** (64 Mbit) | main memory for Linux |

Plus pins for a **27 MHz clock**, a **serial interface** (UART, appearing on the
PC via USB as `/dev/ttyUSB1`), **LEDs**, HDMI, SD card, and much more.

📐 **Diagram – the physical view:**

```
        USB ───► FTDI ───► JTAG  (ttyUSB0, zum Flashen)
                       └──► UART  (ttyUSB1, serielle Konsole)

        ┌─────────────────────────────┐
        │  Gehäuse des GW2AR-18C       │
        │   ┌─────────┐  ┌──────────┐  │
        │   │  FPGA   │◄─┤ 8 MB     │  │  ← beide im selben Chip-Gehäuse!
        │   │  (Logik)│─►│ SDRAM-Die│  │
        │   └─────────┘  └──────────┘  │
        └─────────────────────────────┘
           27 MHz Takt ──►
           LEDs ◄──
```

⚠️ **Important from the start:** 8 MB of SDRAM is **very** little for modern Linux
(≥ 16 MB is typical). This limit runs through the entire project and is the
toughest adversary during the Linux boot. More on this in [Chapter 18](18-linux-anforderungen.md).

## 1.4 The Guiding Thread: Milestones M1 to M9

A processor is too complex to build "in one go". That is why it is broken down into
**milestones**. Each milestone is functional on its own and **tested individually**
before the next one begins. This is the project's most important working rule:
*Never keep building on an untested foundation.*

```mermaid
graph LR
  M1[M1 RV32I<br/>Basiskern] --> M2[M2 +M<br/>Mul/Div]
  M2 --> M3[M3 +A<br/>Atomics]
  M3 --> M4[M4 +Zicsr<br/>Traps/Privileg]
  M4 --> M5[M5 +Sv32<br/>MMU]
  M5 --> M6[M6<br/>CLINT/PLIC]
  M6 --> M7[M7<br/>SDRAM-Ctrl]
  M7 --> M8[M8<br/>Mini-SBI]
  M8 --> M9[M9<br/>SoC+Linux]
```

| M | Content | Result |
|---|--------|----------|
| **M1** | RV32I base core | runs a mini-kernel, identical to the reference processor |
| **M2** | + multiplication/division | 8 instructions × 8 operands correct |
| **M3** | + atomics | 10/10 atomic tests |
| **M4** | + CSRs, traps, privilege levels | 13/13 |
| **M5** | + Sv32 MMU (virtual memory) | 5/5 |
| **M6** | + CLINT/PLIC (timer, interrupts) | 3/3 |
| **M7** | SDRAM controller | 26/26 |
| **M8** | Mini-SBI (firmware) | M→S transition + timer |
| **M9** | assemble SoC, onto the board, Linux | see below |

Each number such as "10/10" means: a **self-checking test program** ran in the
simulation and confirmed all expected results. How these tests work is shown in
[Chapter 4](04-toolchain.md) and the respective building-block chapters.

## 1.5 What actually ran in the end

Honesty is part of the documentation. The status (see [Chapter 21](21-debugging-ausblick.md)):

- ✅ **The custom processor runs on real hardware** – as a bitstream on the board,
  console over UART, LED running light.
- ✅ **The 8 MB of SDRAM work** – the self-built controller was verified on the
  board: "SDRAM OK, all patterns read back correctly".
- ✅ **The firmware (SBI) is Linux-capable** – fully verified in simulation:
  console, timer, the jump from M to S mode, virtual memory.
- ✅ **The Linux kernel was built** – a real Linux 6.6, configured to fit our core
  (rv32ima without Compressed), 5.1 MB in size.
- ✅ **The boot chain works** – the firmware loads the 5 MB kernel over the serial
  line into SDRAM and jumps into the kernel.
- 🔧 **Open:** After the handover the kernel runs (still) silently – it faults very
  early. Debugging this "last mile" is the topic of [Chapter 21](21-debugging-ausblick.md).

In other words: the complete **self-built hardware and firmware stack works up to
the kernel handover.** That is – for a single-person project on 8 MB of RAM – a
remarkable result.

## 1.6 The Structure of This Book

- **Part I (Chapters 2–6)** lays the foundation: How does an FPGA work? How do you
  describe logic in Verilog? How does the toolchain work? How does a processor
  actually work, and what is RISC-V? Whoever already knows this can skip ahead.
- **Part II (Chapters 7–14)** builds the processor and its peripherals – milestone
  by milestone, with every state machine and every design decision.
- **Part III (Chapters 15–17)** switches to software: How do you program the bare
  core? What is the SBI? How does the system boot?
- **Part IV (Chapters 18–21)** is devoted to Linux: requirements, building the
  kernel, boot internals, debugging.
- **Appendices** provide references to look things up.

## 1.7 A Remark on the Working Method

This project was created in a **test-driven** manner. The guiding principle: better
to build a small building block and *prove* that it is correct than to build a large
one and *hope*. Each milestone was verified in a **simulator** (software that
recomputes the Verilog hardware clock by clock) against a self-written test program
before it reached real hardware. This approach saved countless hours of debugging –
because finding a bug in the simulation takes minutes, on the board it takes hours.

This discipline is perhaps the most important lesson of the whole project, and it
runs through every chapter.

---

*Continue with [Chapter 2 – How an FPGA works](02-fpga-grundlagen.md).*
