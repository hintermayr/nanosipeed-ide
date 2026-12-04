# Begriffe in Band 2

Kurzerklärungen der in Band 2 („Linux fuer den FPGA-Prozessor“) verwendeten Fachbegriffe (1–3 Sätze, mit Kapitelverweis in Klammern). Für das vollständige, bandübergreifende Glossar siehe Band 3 (Glossar D / D2).


## 0-9/Sonderzeichen

**-nostdlib / freistehend** – Übersetzungsmodus ohne Standardbibliothek und
Startcode; nötig bei Bare-Metal, weil es kein Betriebssystem gibt, das `main`
aufruft. (Kap. 15, G8)


## A

**ABI** (Application Binary Interface) – Konvention, welche Register welche Rolle
haben (z. B. `a0`–`a7` = Argumente). Software-Vereinbarung, keine Hardware.

**ALU** (Arithmetic Logic Unit) – das Rechenwerk der CPU (addieren, UND, schieben …).

**Assert / Deassert** – ein Signal auf seinen aktiven bzw. inaktiven Pegel setzen;
bei aktiv-low-Signalen (oft mit `_n`) ist „asserted" = low. (Kap. G4)


## B

**Bare-Metal** – Programmieren ohne Betriebssystem und ohne Standardbibliothek.

**Baudrate** – Anzahl der Symbol-/Bitwechsel pro Sekunde einer seriellen
Verbindung; bei der UART bestimmt sie zusammen mit dem Takt den Teiler. Unsere
Konsole läuft mit 115200 Baud (8N1). (Kap. K11, E2)

**Bitstream** – die Konfigurationsdatei (`.fs`), die das FPGA zur gewünschten
Schaltung macht.

**BRAM / BSRAM** – Block-RAM: fertige Speicherblöcke im FPGA (je ~2 KB).

**BSS** – Speicherbereich für uninitialisierte globale Variablen (muss 0 sein).


## C

**Cache** – schneller Zwischenspeicher für häufig genutzte Daten/Befehle, der die
Lücke zwischen CPU-Tempo und RAM-Latenz überbrückt. Unser Kern hat bewusst
**keinen** Cache (Einfachheit vor Geschwindigkeit). (Kap. G9)

**CANopen** – ein Anwendungsprotokoll auf CAN, das Geräte standardisiert ansprechbar
macht (Objektverzeichnis, Dienste wie SDO/PDO/NMT). (Kap. E1, K3)

**CLB / Logikzelle** – die kleinste Baueinheit eines FPGAs, meist aus LUT plus
Flipflop; viele davon ergeben zusammen die konfigurierbare Logik. (Kap. 2, H1)

**CLINT** (Core-Local Interruptor) – liefert Maschinen-Timer und Software-Interrupt.

**CSR** (Control and Status Register) – Sonderregister für Systemsteuerung
(Status, Traps, MMU …).


## D

**Device Tree** – eine Baumbeschreibung der Hardware (CPUs, Speicher, Geräte, ihre
Adressen und Interrupts), die der Kernel liest, statt sie fest einkompiliert zu
haben. Binärform = DTB, Quellform = DTS. (Kap. 18, 20)

**DFF** (D-Flipflop) – speichert 1 Bit; übernimmt den Eingang bei jeder Taktflanke.

**DTB / DTS** (Device Tree Blob / Source) – Beschreibung der Hardware für den
Kernel (binär / Textform).


## E

**earlycon** – frühe Kernel-Konsole, noch bevor der richtige Treiber lädt; bei uns
`earlycon=sbi`.

**ecall** (Environment Call) – ein Befehl, der absichtlich einen Trap in die nächste
Privilegebene auslöst; aus S-Mode landet er bei der SBI (M-Mode), aus U-Mode beim
Kernel (Syscall). (Kap. 16, V4)

**ELF** (Executable and Linkable Format) – das Standard-Dateiformat für Programme
und Objektdateien unter Linux; enthält Code-/Datensegmente, Symbole und die
Einsprungadresse. (Kap. G7, G8)

**Exception** (Ausnahme) – ein synchroner Trap, der durch den gerade laufenden Befehl
ausgelöst wird (z. B. ungültiger Zugriff, `ecall`, Page Fault). Gegenstück zum
asynchronen Interrupt. (Kap. 10, G11)


## F

**FAT12 / FAT32** – einfache Dateisysteme (File Allocation Table) mit einer Tabelle,
die Cluster zu Dateiketten verbindet; FAT12 auf kleinen, FAT32 auf größeren
Medien. Für SD-Karten im Projekt genutzt. (Kap. K8)

**Flash** – nichtflüchtiger Speicher, der Daten ohne Strom behält; auf dem Board
liegt dort der Bitstream, der das FPGA beim Einschalten konfiguriert. (Kap. G6, H1)

**fmax** – maximale Taktfrequenz, bei der ein Design noch zuverlässig arbeitet.

**FPGA** (Field Programmable Gate Array) – konfigurierbare Hardware aus LUTs, DFFs
und programmierbaren Verbindungen.

**Frame** (Rahmen) – die Dateneinheit auf Ethernet-Ebene: Präambel, Ziel-/Quell-MAC,
Typ/Länge, Nutzdaten und CRC. (Kap. E4)

**FSM** (Finite State Machine) – Zustandsautomat; das Grundmuster fast aller
Bausteine hier.


## G

**gowin_pack** – das Werkzeug der Open-Source-Kette, das aus dem Place&Route-Ergebnis
den fertigen Bitstream (`.fs`) für Gowin-FPGAs packt. (Kap. 4, S4)


## H

**Hart** (Hardware Thread) – ein RISC-V-Ausführungsfaden (bei uns genau einer,
Hart-ID 0).

**Heartbeat** – in CANopen eine regelmäßig gesendete Statusnachricht eines Knotens;
bleibt sie aus, gilt der Knoten als ausgefallen. (Kap. E1)

**hvc0** – virtuelle Konsole, die Linux über die SBI betreiben kann.


## I

**initramfs** – ein kleines Dateisystem, das in den Kernel eingebettet ist und das
erste Programm (`/init`) enthält.

**Interrupt** – ein asynchrones Signal von außen (Timer, Gerät), das die CPU
veranlasst, die laufende Arbeit zu unterbrechen und eine Behandlungsroutine
anzuspringen. (Kap. 12, G11)

**ISA** (Instruction Set Architecture) – der Befehlssatz (hier RV32IMA).


## K

**Kernel-Modul** – ein nachladbarer Code-Teil des Linux-Kernels (`.ko`), der zur
Laufzeit eingebunden werden kann (`insmod`); muss zum Kernel passen (siehe
vermagic). (Kap. S7)


## L

**Linker** – das Werkzeug, das übersetzte Objektdateien zu einem fertigen Programm
zusammenfügt und dabei Adressen und Symbole auflöst. (Kap. G8)

**Linker-Skript** – eine Datei, die dem Linker vorschreibt, an welche Adressen Code,
Daten und BSS gelegt werden; bei Bare-Metal unverzichtbar, weil kein Lader das
übernimmt. (Kap. G8, 15)

**LUT** (Look-Up-Table) – FPGA-Grundzelle; realisiert jede Logikfunktion weniger
Eingänge als Tabelle.


## M

**MEIP** (Machine External Interrupt Pending) – das Bit/Signal, das einen externen
Interrupt (über den PLIC) im M-Mode anzeigt. (Kap. 12)

**MMU** (Memory Management Unit) – übersetzt virtuelle in physische Adressen.

**mret / sret** – Rückkehr aus einem Trap nach M- bzw. S-Mode.

**MTIP** (Machine Timer Interrupt Pending) – zeigt an, dass der Maschinen-Timer der
CLINT seine Vergleichszeit (`mtimecmp`) erreicht hat. (Kap. 12, V5)


## N

**nextpnr** – das Place&Route-Werkzeug der Open-Source-Kette; es platziert die
synthetisierten Zellen auf dem FPGA und verlegt die Verbindungen. (Kap. 4)


## O

**openFPGALoader** – das Werkzeug, das den fertigen Bitstream ins FPGA bzw. in den
Flash des Boards überträgt. (Kap. 4, S4)


## P

**Page / Seite** – Speichereinheit der MMU (bei Sv32: 4 KB).

**Page Fault** (Seitenfehler) – ein Trap, der ausgelöst wird, wenn ein Zugriff auf
eine nicht vorhandene oder falsch berechtigte Seite trifft; der Kernel entscheidet
dann, was zu tun ist. (Kap. 11, G12)

**Page Fault / Seitenfehler** – Zugriff auf eine nicht/falsch abgebildete Seite.

**PC** (Program Counter) – zeigt auf den nächsten Befehl.

**Pipeline** – überlappende Befehlsverarbeitung (schneller, komplexer); unser Kern
ist *mehrzyklig*, nicht gepipelined.

**Place & Route** – der Schritt nach der Synthese: die Zellen werden auf konkrete
FPGA-Positionen gelegt und verdrahtet (bei uns nextpnr). (Kap. 4)

**PLIC** (Platform-Level Interrupt Controller) – sammelt externe Interrupts.

**PLL** (Phase-Locked Loop) – Taktvervielfacher/-phasenschieber im FPGA.

**Port** – eine 16-Bit-Nummer, die bei TCP/UDP einen Dienst auf einem Host
adressiert (z. B. 80 für HTTP); erst IP + Port benennen einen Endpunkt eindeutig.
(Kap. E4, E5)

**PTE** (Page Table Entry) – Seitentabelleneintrag (physische Seite + Rechte-Flags).


## R

**RISC-V** – offene, modulare RISC-Befehlssatzarchitektur.

**rPLL** – die konkrete PLL im Gowin-FPGA, die aus dem 27-MHz-Quarz die Arbeitstakte
erzeugt; sie liefert auch den phasenverschobenen SDRAM-Takt. (Kap. V9)

**RV32IMA** – unser Befehlssatz: 32-Bit-Integer-Basis (I) plus Multiplikation/Division
(M) plus Atomics (A). (Kap. 6, 7–9)


## S

**satp** – CSR, das die MMU steuert (Modus + Wurzel-Seitentabelle).

**SBI** (Supervisor Binary Interface) – Firmware-Schnittstelle (M-Mode) für den
Kernel; das „BIOS" von RISC-V.

**SDRAM** (Synchronous DRAM) – taktsynchroner dynamischer Hauptspeicher; braucht
Refresh und eine Kommando-Choreografie.

**SoC** (System-on-Chip) – CPU + Peripherie + Speicheranbindung auf einem Chip.

**SPI** (Serial Peripheral Interface) – ein schneller, taktsynchroner Bus mit
getrennten Leitungen für Hin- (MOSI) und Rückrichtung (MISO), Takt (SCLK) und
Chip-Auswahl (CS). Verbindet u. a. W5500 und SD-Karte. (Kap. E2, K7, K9)

**SRAM** (Static RAM) – schneller Speicher aus Flipflop-Zellen; hält Daten ohne
Refresh, braucht aber viel Fläche. Im FPGA als BSRAM verfügbar. (Kap. G6)

**Sv32** – das 32-Bit-Übersetzungsschema von RISC-V (zweistufige Seitentabellen).

**Synthese** – Übersetzung von Verilog in FPGA-Zellen (yosys).

**Syscall** (Systemaufruf) – die Bitte eines User-Programms an den Kernel um einen
Dienst (Datei lesen, Zeit holen …), ausgelöst per `ecall` aus U-Mode. (Kap. 20,
G13)


## T

**text_offset** – Feld im Image-Header: wo im RAM der Kernel liegen soll (meist
2 MB).

**TLB** (Translation Lookaside Buffer) – Cache für MMU-Übersetzungen; unsere MMU hat
*keinen* (bewusste Vereinfachung).

**Trap** – kontrollierter Sprung in eine höhere Ebene (durch Ausnahme oder
Interrupt).


## U

**UART** – serielle Schnittstelle (unsere Konsole, 115200 8N1).


## V

**VCO** (Voltage-Controlled Oscillator) – der durchstimmbare Oszillator im Herzen
einer PLL; die Regelschleife zieht seine Frequenz auf das gewünschte Vielfache des
Referenztakts. (Kap. V9)

**vDSO** – kleine Bibliothek, die der Kernel in jeden Prozess einblendet; braucht
beim Bauen eine Linux-Toolchain.

**Verilog** – Hardware-Beschreibungssprache; beschreibt Schaltungen, kein Programm.

**vermagic** – eine Signatur im Kernel-Modul, die Version und Bauoptionen
festhält; passt sie nicht zum laufenden Kernel, wird das Modul abgelehnt. (Kap. S7)

**virtuelle / physische Adresse** – die virtuelle Adresse benutzt das Programm, die
physische zeigt auf echtes RAM; die MMU rechnet die eine in die andere um. (Kap. 11,
G12)

**volatile** – C-Schlüsselwort: „diese Speicherstelle nicht wegoptimieren" (Pflicht
bei Hardware-Registern).

**VPN** (Virtual Page Number) – die zu übersetzenden oberen Bits einer virtuellen
Adresse.


## W

**W5500** – der Hardware-TCP/IP-Chip des Projekts: er wickelt Ethernet und den
TCP/IP-Stack selbst ab und wird von der CPU über SPI als Satz von Sockets
angesprochen (Offload). (Kap. E4, K9)

**wire / reg** – Verilog-Signaltypen: Leitung (kombinatorisch) / zuweisbares Signal
(oft Register).


## Y

**yosys** – das Open-Source-Synthesewerkzeug, das Verilog in die Zellen des FPGAs
übersetzt; erster Schritt vor nextpnr und gowin_pack. (Kap. 4)

**yosys / nextpnr / gowin_pack / openFPGALoader** – die Open-Source-Werkzeugkette:
Synthese / Place&Route / Bitstream / Flashen.

