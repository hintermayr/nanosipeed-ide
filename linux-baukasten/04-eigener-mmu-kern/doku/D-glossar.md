# Anhang D – Glossar

Die wichtigsten Begriffe des Buches, kurz erklärt.

**ABI** (Application Binary Interface) – Konvention, welche Register welche Rolle
haben (z. B. `a0`–`a7` = Argumente). Software-Vereinbarung, keine Hardware.

**ALU** (Arithmetic Logic Unit) – das Rechenwerk der CPU (addieren, UND, schieben …).

**AMO** (Atomic Memory Operation) – atomare Lese-Ändere-Schreibe-Befehle der
A-Extension.

**Bare-Metal** – Programmieren ohne Betriebssystem und ohne Standardbibliothek.

**Bitstream** – die Konfigurationsdatei (`.fs`), die das FPGA zur gewünschten
Schaltung macht.

**BRAM / BSRAM** – Block-RAM: fertige Speicherblöcke im FPGA (je ~2 KB).

**BSS** – Speicherbereich für uninitialisierte globale Variablen (muss 0 sein).

**CLINT** (Core-Local Interruptor) – liefert Maschinen-Timer und Software-Interrupt.

**CSR** (Control and Status Register) – Sonderregister für Systemsteuerung
(Status, Traps, MMU …).

**DFF** (D-Flipflop) – speichert 1 Bit; übernimmt den Eingang bei jeder Taktflanke.

**DQM** (Data Mask) – SDRAM-Byte-Maske: erlaubt byte-genaues Schreiben.

**DSP-Block** – fertiger Hardware-Multiplizierer im FPGA.

**DTB / DTS** (Device Tree Blob / Source) – Beschreibung der Hardware für den
Kernel (binär / Textform).

**earlycon** – frühe Kernel-Konsole, noch bevor der richtige Treiber lädt; bei uns
`earlycon=sbi`.

**FPGA** (Field Programmable Gate Array) – konfigurierbare Hardware aus LUTs, DFFs
und programmierbaren Verbindungen.

**FSM** (Finite State Machine) – Zustandsautomat; das Grundmuster fast aller
Bausteine hier.

**fmax** – maximale Taktfrequenz, bei der ein Design noch zuverlässig arbeitet.

**Hart** (Hardware Thread) – ein RISC-V-Ausführungsfaden (bei uns genau einer,
Hart-ID 0).

**hvc0** – virtuelle Konsole, die Linux über die SBI betreiben kann.

**Immediate** – eine im Befehl eingebettete Konstante.

**initramfs** – ein kleines Dateisystem, das in den Kernel eingebettet ist und das
erste Programm (`/init`) enthält.

**IOBUF** – bidirektionaler I/O-Treiber (für Pins, die senden *und* empfangen, z. B.
SDRAM-Daten).

**ISA** (Instruction Set Architecture) – der Befehlssatz (hier RV32IMA).

**LUT** (Look-Up-Table) – FPGA-Grundzelle; realisiert jede Logikfunktion weniger
Eingänge als Tabelle.

**M/S/U-Mode** – Privileg-Ebenen: Machine (Firmware), Supervisor (Kernel), User
(Programme).

**MMU** (Memory Management Unit) – übersetzt virtuelle in physische Adressen.

**mret / sret** – Rückkehr aus einem Trap nach M- bzw. S-Mode.

**Page / Seite** – Speichereinheit der MMU (bei Sv32: 4 KB).

**Page Fault / Seitenfehler** – Zugriff auf eine nicht/falsch abgebildete Seite.

**PC** (Program Counter) – zeigt auf den nächsten Befehl.

**PLIC** (Platform-Level Interrupt Controller) – sammelt externe Interrupts.

**PLL** (Phase-Locked Loop) – Taktvervielfacher/-phasenschieber im FPGA.

**PTE** (Page Table Entry) – Seitentabelleneintrag (physische Seite + Rechte-Flags).

**Pipeline** – überlappende Befehlsverarbeitung (schneller, komplexer); unser Kern
ist *mehrzyklig*, nicht gepipelined.

**RISC-V** – offene, modulare RISC-Befehlssatzarchitektur.

**satp** – CSR, das die MMU steuert (Modus + Wurzel-Seitentabelle).

**SBI** (Supervisor Binary Interface) – Firmware-Schnittstelle (M-Mode) für den
Kernel; das „BIOS" von RISC-V.

**SDRAM** (Synchronous DRAM) – taktsynchroner dynamischer Hauptspeicher; braucht
Refresh und eine Kommando-Choreografie.

**SoC** (System-on-Chip) – CPU + Peripherie + Speicheranbindung auf einem Chip.

**Sv32** – das 32-Bit-Übersetzungsschema von RISC-V (zweistufige Seitentabellen).

**Synthese** – Übersetzung von Verilog in FPGA-Zellen (yosys).

**text_offset** – Feld im Image-Header: wo im RAM der Kernel liegen soll (meist
2 MB).

**TLB** (Translation Lookaside Buffer) – Cache für MMU-Übersetzungen; unsere MMU hat
*keinen* (bewusste Vereinfachung).

**Trap** – kontrollierter Sprung in eine höhere Ebene (durch Ausnahme oder
Interrupt).

**UART** – serielle Schnittstelle (unsere Konsole, 115200 8N1).

**vDSO** – kleine Bibliothek, die der Kernel in jeden Prozess einblendet; braucht
beim Bauen eine Linux-Toolchain.

**Verilog** – Hardware-Beschreibungssprache; beschreibt Schaltungen, kein Programm.

**volatile** – C-Schlüsselwort: „diese Speicherstelle nicht wegoptimieren" (Pflicht
bei Hardware-Registern).

**VPN** (Virtual Page Number) – die zu übersetzenden oberen Bits einer virtuellen
Adresse.

**wire / reg** – Verilog-Signaltypen: Leitung (kombinatorisch) / zuweisbares Signal
(oft Register).

**yosys / nextpnr / gowin_pack / openFPGALoader** – die Open-Source-Werkzeugkette:
Synthese / Place&Route / Bitstream / Flashen.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
