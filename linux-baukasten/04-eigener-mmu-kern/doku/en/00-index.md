# From Transistor to Linux
### or: I build my own processor
#### A completely home-built RISC-V computer on the Tang Nano 20K

**by Mammut**

*A super-detailed textbook & step-by-step do-it-yourself guide*

---

This book describes – from the ground up, and in a way that works for
newcomers and experts alike – how a **complete, self-designed computer** comes
to life on a 20-euro FPGA board: your own RISC-V processor, your own memory
controller, your own firmware, all the way to the attempt to boot **Linux** on
it. Every building block is explained – not just *how*, but *why*.

> **Who is this for?** For everyone who wants to understand how a computer
> *really* works – from the logic cell in the FPGA, through the processor's
> instruction set, up to the operating system. Prior knowledge helps but is not
> required: the fundamentals are built up in Part I.

---

## How to read this book

The book has four parts plus appendices. Each part builds on the previous one,
but the chapters are written so that you can also jump in anywhere. Diagrams
(as ASCII block drawings and Mermaid) illustrate flows and structures.

**Symbols in the text:**
- 💡 **Background** – deeper know-how you don't strictly need.
- ⚠️ **Pitfall** – a concrete stumbling block we actually ran into.
- 🔧 **Hands-on** – a command or step you can try yourself.
- 📐 **Diagram** – a sketch.

---

## Table of contents

### Part I – Fundamentals (background know-how)
1. [Introduction & project overview](01-einleitung.md)
1b. [The Tang Nano 20K in detail (board, schematic, data)](01b-board-detail.md)
- [H1. The hardware in detail: module, schematic and the GW2AR FPGA](H1-hardware-fpga-detail.md)
- [H2. The official schematic sheet by sheet (with original sheets)](H2-schaltplan.md)

**Electronics & logic fundamentals (from the transistor up):**
- [G1. From the transistor to the logic gate](G1-transistor-gatter.md)
- [G2. Number systems and arithmetic in hardware](G2-zahlensysteme.md)
- [G3. Boolean algebra and combinational circuits](G3-boolesche-logik.md)
- [G4. Flip-flops, registers and state machines](G4-flipflops-fsm.md)
- [G5. Clock, timing and pipelining](G5-pipelining-timing.md)
- [G6. Memory: SRAM, DRAM, Flash & ROM](G6-speicher-technologien.md)
- [G7. Machine language, assembler and the ELF format](G7-assembler-elf.md)
- [G8. From C code to a program: compiler, linker, linker script](G8-compiler-linker.md)
- [G9. Memory hierarchy and caches](G9-speicherhierarchie-cache.md)
- [G10. Memory-mapped I/O and bus protocols](G10-mmio-busse.md)
- [G11. Interrupts and exceptions: the concept](G11-interrupts-konzept.md)
- [G12. Virtual memory: the concept](G12-virtueller-speicher-konzept.md)
- [G13. What an operating system does: fundamentals](G13-betriebssystem-grundlagen.md)
- [G14. Serial interfaces and buses compared](G14-serielle-busse.md)
- [G15. Error detection: parity, checksums and CRC](G15-fehlererkennung-crc.md)
- [G16. Computer architecture: von Neumann, Harvard and the instruction cycle](G16-von-neumann-befehlszyklus.md)
- [G17. Digital signals in practice (levels, metastability, debouncing)](G17-digitale-signale.md)
- [G18. The open-source FPGA flow: yosys, nextpnr, apicula](G18-open-source-fpga-flow.md)

2. [How an FPGA works](02-fpga-grundlagen.md)
3. [Digital logic & a Verilog crash course](03-verilog-crashkurs.md)
4. [The open-source FPGA toolchain](04-toolchain.md)
5. [How a processor works](05-prozessor-grundlagen.md)
6. [The RISC-V architecture in detail](06-riscv-isa.md)

### Part II – The processor itself
7. [RV32I – the base core (M1)](07-rv32i-kern.md)
8. [The M extension: multiplying & dividing (M2)](08-m-extension.md)
9. [The A extension: atomics (M3)](09-a-extension.md)
10. [Privileges, CSRs & traps (M4)](10-privilegien-csr-traps.md)
11. [The Sv32 MMU: virtual memory (M5)](11-mmu-sv32.md)
12. [CLINT & PLIC: timer and interrupts (M6)](12-clint-plic.md)
13. [SDRAM: physics and controller (M7/M9b.2)](13-sdram.md)
14. [The SoC top level and the bus fabric (M9a)](14-soc-top.md)
- [KS. Schematic overview of the core and FPGA resources](KS-kern-schema-ressourcen.md)
- [MC. Variant 2: a multicore system (dual-core SMP)](MC-multicore-variante.md)
- [CO. Variant 3: a coprocessor (second core as a helper)](CO-co-prozessor-helfer.md)

### Volume 2 – Introduction
0. [A short introduction to Linux](00-einfuehrung-linux.md)

### Part III – Software & firmware
15. [Bare-metal programming of the core](15-bare-metal.md)
16. [SBI: the firmware interface (M8/M9b.4)](16-sbi.md)
17. [The boot process and the boot chain](17-boot-chain.md)

### Part IV – Linux
18. [What Linux demands of the system](18-linux-anforderungen.md)
19. [Building the Linux kernel](19-kernel-bauen.md)
20. [The Linux boot process from the inside](20-linux-boot-intern.md)
21. [Debugging, limits and outlook](21-debugging-ausblick.md)
22. [The last mile: Linux boots all the way to /init](22-linux-boot-geschafft.md)
22b. [The complete blocker catalog: eight bugs between kernel and console](22b-kernel-blocker-katalog.md)
23. [A shell of our own: talking to the home-built core](23-interaktive-shell.md)
24. [Faster and sharper: TLB, tool shell and 36 MHz](24-tempo-tlb-takt.md)
25. [A real file system from the SD card: the first custom Linux driver](25-sd-dateisystem.md)
26. [Building out the userland: a shell you can actually use](26-userland-ausbau.md)

### Part V – Deep dives (super detailed)
- [V1. The datapath clock cycle by clock cycle](V1-datenpfad-detail.md)
- [V2. Sv32 translation step by step](V2-mmu-walk-beispiel.md)
- [V3. SDRAM timing in detail](V3-sdram-timing.md)
- [V4. An SBI call clock cycle by clock cycle](V4-sbi-aufruf-detail.md)
- [V5. The trap and interrupt path clock cycle by clock cycle](V5-trap-irq-detail.md)
- [V6. Atomic instructions (lr/sc, AMO) clock cycle by clock cycle](V6-atomics-detail.md)
- [V7. The SoC bus and address decoding clock cycle by clock cycle](V7-soc-bus-detail.md)
- [V8. The boot process clock cycle by clock cycle: from reset to S-mode](V8-boot-vorgang-detail.md)
- [V9. Clock generation with the rPLL (and the SDRAM phase)](V9-pll-takt-detail.md)
- [V10. Multiplying and dividing in hardware (M extension) clock cycle by clock cycle](V10-m-extension-detail.md)
- [V11. An SD block read (CMD17) clock cycle by clock cycle](V11-sd-blockread-detail.md)
- [V12. The CANopen message flow on the bus](V12-canopen-fluss-detail.md)
- [V13. A timer interrupt end to end (CLINT → handler) clock cycle by clock cycle](V13-timer-irq-detail.md)

### Part VI – Do it yourself: step by step
- [S1. Installing the tools & the NanoSipeed IDE](S1-werkzeuge-ide.md)
- [S2. Using the NanoSipeed IDE](S2-ide-bedienen.md)
- [SIM. Creating, checking and verifying the CPU in the simulator](SIM-cpu-im-simulator.md)
- [S3. Simulating your own core (recreating M1–M9)](S3-kern-simulieren.md)
- [S4. From the core to a bitstream on the board](S4-bitstream-board.md)
- [S5. Building and booting Linux entirely yourself](S5-linux-selbst-bauen.md)
- [S8. The Linux build in extreme detail: from source to image](S8-linux-build-make-detail.md)
- [L1. Building the kernel/Linux step by step (pinpoint instructions)](L1-kernel-schritt-fuer-schritt.md)
- [S6. Building and flashing MicroPython](S6-micropython.md)
- [S7. Compiling a kernel module (step by step)](S7-kernel-modul.md)
- [KP1. Kernel programming: fundamentals and mindset](KP1-kernel-programmierung-grundlagen.md)
- [KP2. Programming kernel modules (with examples)](KP2-kernel-module-programmieren.md)
- [KP3. Programming character-device drivers (/dev, read/write)](KP3-kernel-zeichengeraete.md)
- [KP4. Hardware-level kernel drivers (MMIO, interrupts, device tree)](KP4-kernel-treiber-hardware.md)
- [S9. Simulating, testing and finding bugs (methodology)](S9-simulation-debugging.md)
- [S10. Adding your own peripheral (end to end)](S10-eigene-peripherie.md)
- [S11. Burning the bitstream permanently and booting from flash](S11-flash-brennen.md)
- [S12. Writing, building and testing your own bare-metal firmware](S12-bare-metal-workflow.md)
- [CP1. Hardware-level C: data types, pointers, bits and registers](CP1-c-hardwarenah-grundlagen.md)
- [CP2. Compiling: the toolchain from C to binary](CP2-c-compilieren-toolchain.md)
- [CP3. Hardware-level debugging: finding the cause without a debugger](CP3-c-debuggen.md)
- [CP4. Transfer to the target system: from firmware to silicon](CP4-c-uebertragung-zielsystem.md)
- [S13. Using MicroPython: REPL, your own scripts, limits](S13-micropython-nutzen.md)

### Part VII – Extensions (peripherals & stacks)
- [E1. CAN bus & CANopen stack](E1-can-canopen.md)
- [CANH. Complete CAN communication: hardware controller and CANopen](CANH-can-hardware-canopen.md)
- [E2. PWM, SPI, I2C, I2S (hardware + drivers)](E2-pwm-spi-i2c-i2s.md)
- [E3. Graphics (HDMI/DVI), keyboard, SD card, Ethernet – status & paths forward](E3-grafik-tastatur-sd.md)
- [E4. Ethernet & TCP/IP: a detailed introduction (W5500 + web server)](E4-ethernet-tcpip.md)
- [E5. Socket programming and communication](E5-socket-programmierung.md)
- [WIZL. Networking under Linux: controlling the W5500 from the shell (netup, httpd)](WIZL-w5500-unter-linux.md)
- [E6. SSH and security: what it takes and the road there](E6-ssh-sicherheit.md)
- [SSHK. The first SSH foundation: SHA-256 and HMAC in software (host-verified)](SSHK-ssh-krypto-grundlage.md)
- [CR. The crypto unit: SHA-256 in hardware (for SSH)](CR-kryptoeinheit-sha256.md)
- [CRP. The crypto unit in detail: algorithm, hardware and programming](CRP-krypto-programmierung.md)

### Part VIII – Annotated source code (code walkthroughs)
- [K1. The RV32I base core line by line](K1-code-rv32i.md)
- [K2. The SBI firmware in code](K2-code-sbi.md)
- [K3. The CANopen slave in code](K3-code-canopen.md)
- [K4. The Sv32 MMU in code](K4-code-mmu.md)
- [K5. CLINT & PLIC in code](K5-code-clint-plic.md)
- [K6. The 32-bit SDRAM controller in code](K6-code-sdram32.md)
- [K7. PWM, SPI, I2C & I2S in code](K7-code-periph.md)
- [K8. SD card & FAT mount in code](K8-code-sd-fat.md)
- [K9. Ethernet & web server in code (W5500)](K9-code-ethernet.md)
- [K10. MicroPython on our own RISC-V (code walkthrough)](K10-code-micropython.md)
- [K11. The UART interface in code (transmitter, receiver, RX FIFO)](K11-code-uart.md)
- [K12. The cooperative mini-kernel in code (multitasking)](K12-code-minikernel.md)
- [K13. The SHA-256d Bitcoin miner in code](K13-code-bitcoin-miner.md)

### Appendices
- [A. RISC-V instruction reference (the essentials)](A-befehlsreferenz.md)
- [BR. Complete instruction list with encoding and exact effect](BR-befehlsliste-vollstaendig.md)
- [B. Memory map & registers](B-speicherkarte.md)
- [C. Error catalog (all the pitfalls)](C-fehlerkatalog.md)
- [C2. Error catalog, extended: the pitfalls from practice](C2-fehlerkatalog-erweitert.md)
- [D. Glossary](D-glossar.md)
- [D2. Glossary, extended](D2-glossar-erweitert.md)

#### Terms per volume (at the end of each volume)
- [GL1. Terms in Volume 1](GL1-begriffe-band1.md)
- [GL2. Terms in Volume 2](GL2-begriffe-band2.md)
- (Volume 3: see Glossary D / D2 above)

### Part IX – Exercises
- [U1. Exercises with worked solutions](U1-aufgaben-loesungen.md)

### Index
- [Complete index (terms → chapters)](INDEX-stichwortverzeichnis.md)
- [IX1. Index, Volume 1](IX1-stichwortverzeichnis-band1.md)
- [IX2. Index, Volume 2](IX2-stichwortverzeichnis-band2.md)

---

## The result in one picture

```
     ┌──────────────────────────────────────────────────────────────┐
     │  Tang Nano 20K  (FPGA Gowin GW2AR-18C)                        │
     │                                                               │
     │   ┌───────────────── unser SoC (alles Eigenbau) ──────────┐  │
     │   │                                                        │  │
     │   │   ┌──────────┐   ┌────────┐   ┌───────┐   ┌────────┐   │  │
     │   │   │ RV32IMA  │   │ CLINT  │   │ PLIC  │   │ UART   │◄──┼──┼─► PC
     │   │   │  +Sv32   │   │ Timer  │   │ IRQ   │   │ Konsole│   │  │  (115200)
     │   │   │  CPU     │   └────────┘   └───────┘   └────────┘   │  │
     │   │   └────┬─────┘                                         │  │
     │   │        │  Bus-Fabric                                   │  │
     │   │   ┌────┴─────┐          ┌──────────────┐               │  │
     │   │   │ Boot-RAM │          │  SDRAM-Ctrl  │◄──────────────┼──┼─► 8 MB
     │   │   │ (BRAM)   │          │  (sdram32)   │               │  │  SDRAM-Die
     │   │   └──────────┘          └──────────────┘               │  │
     │   └────────────────────────────────────────────────────────┘ │
     └──────────────────────────────────────────────────────────────┘

        Software-Schichten darauf:
          U-Mode:  /init, Programme          ← Userspace
          S-Mode:  Linux-Kernel              ← Betriebssystem
          M-Mode:  eigene SBI-Firmware       ← „BIOS"
```

Everything between the little boxes – every logic cell, every line of Verilog,
every line of firmware – is **designed by ourselves** in this project. This
book explains it all in full.

---

*Status: core, SDRAM and firmware verified on real hardware; Linux kernel
built and loaded into SDRAM; the boot handover to the kernel works. See
[Chapter 21](21-debugging-ausblick.md) for the current state of the Linux boot.*
