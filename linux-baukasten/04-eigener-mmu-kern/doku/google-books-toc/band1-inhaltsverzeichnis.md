# Inhaltsverzeichnis / Table of Contents — Band 1

> Fuer die Google-Play-Books-Verkaufsseite. Deutsch zuerst, danach Englisch.

---

## Deutsch — Band 1: Ich baue einen RISC-V-Prozessor mit einem FPGA
*Ein Workshop*

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

**Inhaltsverzeichnis**

- Kapitel 1 – Einleitung & Projektüberblick
- Kapitel 1b – Das Tang Nano 20K im Detail
- H1 – Die Hardware im Detail: Tang Nano 20K, Schaltplan und der GW2AR-FPGA
- H2 – Der offizielle Schaltplan Blatt für Blatt
- G1 – Vom Transistor zum Logikgatter
- G2 – Zahlensysteme und Rechnen in Hardware
- G3 – Boolesche Algebra und Schaltnetze
- G4 – Flipflops, Register und Zustandsautomaten
- G5 – Takt, Timing und Pipelining
- G6 – Speicher: SRAM, DRAM, Flash & ROM
- G7 – Maschinensprache, Assembler und das ELF-Format
- G8 – Vom C-Code zum Programm: Compiler, Linker und Linker-Skript
- G9 – Speicherhierarchie und Caches
- G10 – Memory-mapped I/O und Busprotokolle
- G11 – Interrupts und Ausnahmen: das Konzept
- G12 – Virtueller Speicher: das Konzept
- G13 – Was ein Betriebssystem tut: Grundlagen
- G14 – Serielle Schnittstellen und Busse im Vergleich
- G15 – Fehlererkennung: Parität, Prüfsummen und CRC
- G16 – Rechnerarchitektur: Von-Neumann, Harvard und der Befehlszyklus
- G17 – Digitale Signale in der Praxis: Pegel, Flanken, Metastabilität, Entprellen
- G18 – Der Open-Source-FPGA-Flow: yosys, nextpnr, apicula
- Kapitel 2 – Wie ein FPGA funktioniert
- Kapitel 3 – Digitale Logik & Verilog-Crashkurs
- Kapitel 4 – Die Open-Source-FPGA-Toolchain
- Kapitel 5 – Wie ein Prozessor funktioniert
- Kapitel 6 – Die RISC-V-Architektur im Detail
- Kapitel 7 – RV32I: der Basiskern (Meilenstein M1)
- Kapitel 8 – Die M-Extension: Multiplizieren & Dividieren (M2)
- Kapitel 9 – Die A-Extension: Atomics (M3)
- Kapitel 10 – Privilegien, CSRs & Traps (M4)
- Kapitel 11 – Die Sv32-MMU: virtueller Speicher (M5)
- Kapitel 12 – CLINT & PLIC: Timer und Interrupts (M6)
- Kapitel 13 – SDRAM: Physik und Controller (M7 / M9b.2)
- Kapitel 14 – Der SoC-Top und die Bus-Fabric (M9a)
- KS – Schematische Übersicht des Kerns und FPGA-Ressourcen
- MC – Variante 2: Ein Multicore-System (Dual-Core-SMP)
- CO – Variante 3: Ein Co-Prozessor (zweiter Kern als Helfer)
- Vertiefung V1 – Der Datenpfad Takt für Takt
- Vertiefung V2 – Sv32-Übersetzung Schritt für Schritt
- Vertiefung V3 – SDRAM-Timing im Detail
- V5 – Der Trap- und Interrupt-Pfad Takt für Takt
- V6 – Atomare Befehle (lr/sc, AMO) Takt für Takt
- V7 – Der SoC-Bus und die Adressdekodierung Takt für Takt
- V9 – Takterzeugung mit der rPLL (und die SDRAM-Phase)
- V10 – Multiplizieren und Dividieren in Hardware (M-Extension) Takt für Takt
- V13 – Ein Timer-Interrupt von Ende zu Ende (CLINT → Handler) Takt für Takt
- S1 – Werkzeuge installieren & die NanoSipeed IDE
- S2 – Die NanoSipeed IDE bedienen
- SIM – Die CPU im Simulator erstellen, prüfen und verifizieren
- S3 – Den eigenen Kern simulieren (M1–M9 nachstellen)
- S4 – Vom Kern zum Bitstream aufs Board
- S9 – Simulieren, Testen und Fehler finden (Methodik)
- S11 – Den Bitstream dauerhaft brennen und von Flash booten
- Anhang A – RISC-V-Befehlsreferenz (das Nötigste)
- BR – Vollständige Befehlsliste mit Encoding und genauer Wirkung
- Anhang B – Speicherkarte & Register
- K1 – Code-Durchgang: der RV32I-Basiskern (`rv32i_core.v`)
- K4 – Die Sv32-MMU im Code
- K5 – CLINT & PLIC im Code
- K6 – Der 32-Bit-SDRAM-Controller im Code
- K11 – Die UART-Schnittstelle im Code (Sender, Empfänger, RX-FIFO)
- UE1 – Übungen, Aufgaben und Lösungen (Band 1)
- Begriffe in Band 1
- Stichwortverzeichnis – Band 1

---

## English — Volume 1: From Transistor to CPU
*Building an FPGA processor from the ground up*

Source code: https://github.com/hintermayr/nanosipeed-ide

**Contents**

- Chapter 1 – Introduction & Project Overview
- Chapter 1b – The Tang Nano 20K in Detail
- H1 – The hardware in detail: Tang Nano 20K, schematic and the GW2AR FPGA
- H2 – The Official Schematic Sheet by Sheet
- G1 – From the Transistor to the Logic Gate
- G2 – Number Systems and Arithmetic in Hardware
- G3 – Boolean Algebra and Combinational Circuits
- G4 – Flip-Flops, Registers and Finite State Machines
- G5 – Clock, Timing and Pipelining
- G6 – Memory: SRAM, DRAM, Flash & ROM
- G7 – Machine Language, Assembler and the ELF Format
- G8 – From C Code to Program: Compiler, Linker and Linker Script
- G9 – Memory Hierarchy and Caches
- G10 – Memory-Mapped I/O and Bus Protocols
- G11 – Interrupts and Exceptions: the Concept
- G12 – Virtual Memory: the Concept
- G13 – What an Operating System Does: Fundamentals
- G14 – Serial Interfaces and Buses Compared
- G15 – Error Detection: Parity, Checksums and CRC
- G16 – Computer Architecture: Von Neumann, Harvard and the Instruction Cycle
- G17 – Digital Signals in Practice: Levels, Edges, Metastability, Debouncing
- G18 – The Open-Source FPGA Flow: yosys, nextpnr, apicula
- Chapter 2 – How an FPGA Works
- Chapter 3 – Digital Logic & Verilog Crash Course
- Chapter 4 – The open-source FPGA toolchain
- Chapter 5 – How a Processor Works
- Chapter 6 – The RISC-V architecture in detail
- Chapter 7 – RV32I: the base core (milestone M1)
- Chapter 8 – The M Extension: Multiply & Divide (M2)
- Chapter 9 – The A-Extension: Atomics (M3)
- Chapter 10 – Privileges, CSRs & Traps (M4)
- Chapter 11 – The Sv32 MMU: Virtual Memory (M5)
- Chapter 12 – CLINT & PLIC: Timer and Interrupts (M6)
- Chapter 13 – SDRAM: Physics and Controller (M7 / M9b.2)
- Chapter 14 – The SoC Top and the Bus Fabric (M9a)
- KS – Schematic overview of the core and FPGA resources
- MC – Variant 2: A multicore system (dual-core SMP)
- CO – Variant 3: A co-processor (a second core as helper)
- Deep Dive V1 – The datapath clock by clock
- Deep Dive V2 – Sv32 translation step by step
- Deep Dive V3 – SDRAM Timing in Detail
- V5 – The Trap and Interrupt Path Clock by Clock
- V6 – Atomic Instructions (lr/sc, AMO) Clock by Clock
- V7 – The SoC Bus and Address Decoding, Clock by Clock
- V9 – Clock Generation with the rPLL (and the SDRAM Phase)
- V10 – Multiplying and Dividing in Hardware (M-Extension) Clock by Clock
- V13 – A Timer Interrupt End to End (CLINT → Handler), Clock by Clock
- S1 – Installing the Tools & the NanoSipeed IDE
- S2 – Operating the NanoSipeed IDE
- SIM – Building, checking, and verifying the CPU in the simulator
- S3 – Simulating Your Own Core (Recreating M1–M9)
- S4 – From the Core to the Bitstream on the Board
- S9 – Simulating, Testing and Finding Bugs (Methodology)
- S11 – Burning the Bitstream Permanently and Booting from Flash
- Appendix A – RISC-V Instruction Reference (the essentials)
- BR – Complete Instruction List with Encoding and Exact Semantics
- Appendix B – Memory Card & Registers
- K1 – Code Walkthrough: the RV32I Base Core (`rv32i_core.v`)
- K4 – The Sv32 MMU in Code
- K5 – CLINT & PLIC in code
- K6 – The 32-bit SDRAM Controller in Code
- K11 – The UART interface in code (transmitter, receiver, RX FIFO)
- UE1 – Exercises, Problems and Solutions (Volume 1)
- Terms in Volume 1
- Index – Volume 1
