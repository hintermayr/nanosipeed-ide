# Store-Beschreibung / Store Description — Band 1

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

---

## Deutsch — Band 1: Ich baue einen RISC-V-Prozessor mit einem FPGA
*Ein Workshop*

Vom einzelnen Transistor bis zur eigenen CPU: In diesem Workshop baust du Schritt für Schritt
einen vollwertigen RISC-V-Prozessor – und zwar in echter Hardware auf einem günstigen
Tang Nano 20K FPGA, mit einer komplett quelloffenen Toolchain (yosys, nextpnr, apicula).

Der Weg beginnt bei den Grundlagen – Logikgatter, Zahlensysteme, Flipflops, Takt und
Pipelining, Speicher, Assembler, Compiler und Linker – und führt über die RISC-V-Architektur
bis zum fertigen Kern: ein RV32IMA mit Sv32-MMU, Timer und Interrupt-Controller (CLINT/PLIC)
und 32-Bit-SDRAM-Controller. Jeden Baustein prüfst du erst im Simulator und brennst ihn dann
als Bitstream aufs Board. Ausführliche Vertiefungen zeigen den Datenpfad Takt für Takt,
Code-Durchgänge erklären jede Zeile Verilog.

Kein Vorwissen nötig außer Neugier und etwas Programmiererfahrung. Alles ist offen und
nachrechenbar – vom Gatter bis zum laufenden Prozessor.

**Das steckt drin:**
- Ein kompletter RV32IMA-Kern mit MMU, CLINT/PLIC und 32-Bit-SDRAM-Controller
- Der quelloffene FPGA-Flow von der Simulation bis zum dauerhaften Flash
- Von Grund auf erklärt: digitale Logik, Rechnerarchitektur, Assembler, Compiler & Linker
- Vertiefungen „Takt für Takt" und vollständige Code-Durchgänge
- Übungen mit Lösungen, RISC-V-Befehlsreferenz, Glossar und Stichwortverzeichnis

---

## English — Volume 1: From Transistor to CPU
*Building an FPGA processor from the ground up*

From a single transistor to your own CPU: in this hands-on workshop you build a complete
RISC-V processor step by step — in real hardware, on an inexpensive Tang Nano 20K FPGA, using
a fully open-source toolchain (yosys, nextpnr, apicula).

The journey starts with the fundamentals — logic gates, number systems, flip-flops, clocking
and pipelining, memory, assembler, compiler and linker — and moves through the RISC-V
architecture all the way to a finished core: an RV32IMA with an Sv32 MMU, timer and interrupt
controller (CLINT/PLIC), and a 32-bit SDRAM controller. You verify every building block in the
simulator first, then burn it onto the board as a bitstream. In-depth sections walk the
datapath clock by clock, and code walkthroughs explain every line of Verilog.

No prior knowledge required beyond curiosity and a little programming experience. Everything is
open and verifiable — from the gate to a running processor.

**What's inside:**
- A complete RV32IMA core with MMU, CLINT/PLIC and a 32-bit SDRAM controller
- The open-source FPGA flow from simulation to permanent flash
- From the ground up: digital logic, computer architecture, assembler, compiler & linker
- "Clock by clock" deep dives and full code walkthroughs
- Exercises with solutions, a RISC-V instruction reference, glossary and index
