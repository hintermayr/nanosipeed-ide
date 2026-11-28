# D2 – Glossar, erweitert

Dieses zweite Glossar ergänzt das [Glossar D](D-glossar.md) um Begriffe, die dort
noch fehlen – vor allem aus den neueren Kapiteln zu Netzwerk (W5500, TCP/IP),
Peripherie (CAN/CANopen, SPI, I2C, I2S, PWM, SD-Karte), Speichertechnik, der
Sv32-MMU im Detail und der SoC-Bus-Fabric. Die Begriffe sind alphabetisch nach
Anfangsbuchstaben gruppiert. Jede Erklärung ist kurz gehalten (1–3 Sätze); in
Klammern steht, wo im Buch der Begriff genauer behandelt wird.

Projektfakten, die immer wieder auftauchen: unser Kern ist ein **RV32IMA**
(32-Bit, Integer + Mul/Div + Atomics), die MMU spricht **Sv32**, der Ethernet-Chip
ist ein **W5500**, der Grundtakt kommt von einem **27-MHz**-Quarz, und unsere
vereinfachte MMU hat **weder TLB noch Cache**.

---

## A

**AMO** (Atomic Memory Operation) – atomare Lese-Ändere-Schreibe-Befehle der
A-Extension (z. B. `amoadd.w`, `amoswap.w`); die CPU liest, verknüpft und schreibt
in einem unteilbaren Schritt zurück. (Kap. 9, V6)

**ARP** (Address Resolution Protocol) – ermittelt im lokalen Netz zu einer
IP-Adresse die zugehörige MAC-Adresse, indem per Broadcast gefragt wird „wer hat
IP x.x.x.x?". Erst danach kann ein Ethernet-Rahmen an den richtigen Empfänger
gehen. (Kap. E4)

**Adressdekodierung** – die Logik im SoC-Top, die anhand der oberen Adressbits
entscheidet, welches Gerät (RAM, UART, CLINT …) auf einen Buszugriff antwortet.
(Kap. 14, V7)

**Arbiter** – Schaltung, die bei mehreren gleichzeitigen Anforderern (z. B.
Instruktions- und Datenzugriff) entscheidet, wer den Bus als Nächstes bekommt.
(Kap. 14)

**Assert / Deassert** – ein Signal auf seinen aktiven bzw. inaktiven Pegel setzen;
bei aktiv-low-Signalen (oft mit `_n`) ist „asserted" = low. (Kap. G4)

## B

**Baudrate** – Anzahl der Symbol-/Bitwechsel pro Sekunde einer seriellen
Verbindung; bei der UART bestimmt sie zusammen mit dem Takt den Teiler. Unsere
Konsole läuft mit 115200 Baud (8N1). (Kap. K11, E2)

**BPB** (BIOS Parameter Block) – der Kopfbereich des ersten Sektors eines
FAT-Dateisystems; enthält Sektorgröße, Cluster-Größe, Anzahl FATs und wo das
Root-Verzeichnis liegt. (Kap. K8)

**Broadcast** – ein Rahmen/Paket, das an alle Teilnehmer eines Netzsegments geht;
die Ziel-MAC `ff:ff:ff:ff:ff:ff` ist die Broadcast-Adresse (von ARP genutzt).
(Kap. E4)

**Burst** – mehrere aufeinanderfolgende Speicherzugriffe nach nur einer
Adressangabe; SDRAM liefert so mehrere Datenworte hintereinander effizient.
(Kap. 13, V3)

**Byte-Enable / wstrb** – Steuerbits, die bei einem Schreibzugriff angeben, welche
einzelnen Bytes eines Datenworts tatsächlich geschrieben werden. Beim Wort-Bus
heißt das Signal oft `wstrb` (write strobe), beim SDRAM übernimmt DQM diese Rolle.
(Kap. 14, V7)

## C

**Cache** – schneller Zwischenspeicher für häufig genutzte Daten/Befehle, der die
Lücke zwischen CPU-Tempo und RAM-Latenz überbrückt. Unser Kern hat bewusst
**keinen** Cache (Einfachheit vor Geschwindigkeit). (Kap. G9)

**CAN-Bus** (Controller Area Network) – robuster, differentieller Zweidraht-Bus
(CAN_H/CAN_L) mit Arbitrierung über die Nachrichten-ID; ursprünglich aus dem
Automobil, verbreitet in der Automatisierung. (Kap. E1, K3)

**CANopen** – ein Anwendungsprotokoll auf CAN, das Geräte standardisiert ansprechbar
macht (Objektverzeichnis, Dienste wie SDO/PDO/NMT). (Kap. E1, K3)

**CLB / Logikzelle** – die kleinste Baueinheit eines FPGAs, meist aus LUT plus
Flipflop; viele davon ergeben zusammen die konfigurierbare Logik. (Kap. 2, H1)

**COB-ID** (Communication Object Identifier) – die 11-Bit-ID eines CANopen-Telegramms;
sie codiert zugleich Funktion (z. B. SDO, PDO, Heartbeat) und Knotennummer. (Kap. E1)

**CRC** (Cyclic Redundancy Check) – eine Prüfsumme per Polynomdivision, mit der
Übertragungen (Ethernet-Rahmen, CAN, SD-Karte) auf Bitfehler geprüft werden.
(Kap. E1, K8, K9)

**CSR** (Control and Status Register) – Sonderregister zur Systemsteuerung (Status,
Traps, MMU, Timer); wird mit eigenen Befehlen (`csrr`, `csrw` …) angesprochen.
(Kap. 10, V5)

## D

**Device Tree** – eine Baumbeschreibung der Hardware (CPUs, Speicher, Geräte, ihre
Adressen und Interrupts), die der Kernel liest, statt sie fest einkompiliert zu
haben. Binärform = DTB, Quellform = DTS. (Kap. 18, 20)

**DQM** (Data Mask) – SDRAM-Byte-Maske: erlaubt beim Schreiben, einzelne Bytes
auszublenden, und dient so als Byte-Enable des SDRAM. (Kap. 13, V3)

**Drei-Wege-Handschlag** (Three-Way Handshake) – der Verbindungsaufbau von TCP in
drei Schritten: SYN → SYN/ACK → ACK; danach steht die Verbindung. (Kap. E4, E5)

**DRAM** (Dynamic RAM) – Speicher, der jedes Bit in einem winzigen Kondensator hält;
billig und dicht, muss aber regelmäßig aufgefrischt werden (Refresh). (Kap. G6)

**DSP-Block** – fester Hardware-Multiplizierer (oft mit Addierer) im FPGA; schneller
und sparsamer als ein aus LUTs gebauter Multiplizierer. (Kap. 2, H1)

**DTB / DTS** → siehe Device Tree.

## E

**ecall** (Environment Call) – ein Befehl, der absichtlich einen Trap in die nächste
Privilegebene auslöst; aus S-Mode landet er bei der SBI (M-Mode), aus U-Mode beim
Kernel (Syscall). (Kap. 16, V4)

**ELF** (Executable and Linkable Format) – das Standard-Dateiformat für Programme
und Objektdateien unter Linux; enthält Code-/Datensegmente, Symbole und die
Einsprungadresse. (Kap. G7, G8)

**Ethernet** – die verbreitetste Technik für lokale Netze; Daten laufen in Rahmen
(Frames) mit Ziel-/Quell-MAC und Prüfsumme. Bei uns übernimmt ein W5500 die
Ethernet-Hardware. (Kap. E3, E4)

**Exception** (Ausnahme) – ein synchroner Trap, der durch den gerade laufenden Befehl
ausgelöst wird (z. B. ungültiger Zugriff, `ecall`, Page Fault). Gegenstück zum
asynchronen Interrupt. (Kap. 10, G11)

## F

**FAT12 / FAT32** – einfache Dateisysteme (File Allocation Table) mit einer Tabelle,
die Cluster zu Dateiketten verbindet; FAT12 auf kleinen, FAT32 auf größeren
Medien. Für SD-Karten im Projekt genutzt. (Kap. K8)

**Flash** – nichtflüchtiger Speicher, der Daten ohne Strom behält; auf dem Board
liegt dort der Bitstream, der das FPGA beim Einschalten konfiguriert. (Kap. G6, H1)

**fmax** – die maximale Taktfrequenz, bei der ein Design die Timing-Vorgaben noch
einhält; sie wird durch den kritischen Pfad bestimmt. (Kap. G5, V9)

**Frame** (Rahmen) – die Dateneinheit auf Ethernet-Ebene: Präambel, Ziel-/Quell-MAC,
Typ/Länge, Nutzdaten und CRC. (Kap. E4)

## G

**Gateway** – der Router im lokalen Netz, an den Pakete gehen, deren Ziel außerhalb
des eigenen Subnetzes liegt. Ohne Gateway bleibt die Kommunikation lokal. (Kap. E4)

**gowin_pack** – das Werkzeug der Open-Source-Kette, das aus dem Place&Route-Ergebnis
den fertigen Bitstream (`.fs`) für Gowin-FPGAs packt. (Kap. 4, S4)

## H

**Handshake (req/ready)** – ein Zwei-Signal-Protokoll, mit dem Sender und Empfänger
einen Transfer abstimmen: der eine zeigt mit `req`/`valid` „ich habe etwas", der
andere mit `ready` „ich nehme es". So brauchen beide Seiten nicht gleich schnell
zu sein. (Kap. G10, V7)

**Hart** (Hardware Thread) – ein eigenständiger RISC-V-Ausführungsfaden; unser SoC
hat genau einen (Hart-ID 0). (Kap. 6)

**Heartbeat** – in CANopen eine regelmäßig gesendete Statusnachricht eines Knotens;
bleibt sie aus, gilt der Knoten als ausgefallen. (Kap. E1)

**Hold-Zeit** – die Mindestzeit, die ein Dateneingang nach der Taktflanke noch stabil
bleiben muss, damit ein Flipflop zuverlässig übernimmt (Gegenstück zur Setup-Zeit).
(Kap. G5)

**HTTP** (HyperText Transfer Protocol) – das Text-Protokoll des Web (Anfrage mit
`GET /…`, Antwort mit Statuszeile, Headern und Rumpf); läuft meist über TCP auf
Port 80. Unser Mini-Webserver spricht HTTP. (Kap. E4, E5)

## I

**I2C** (Inter-Integrated Circuit) – ein Zweidraht-Bus (SDA Daten, SCL Takt) mit
Adressierung, an dem mehrere langsame Chips (Sensoren, EEPROMs) hängen können.
(Kap. E2, K7)

**I2S** (Inter-IC Sound) – eine serielle Schnittstelle speziell für digitale
Audiodaten (Bittakt, Worttakt/LRCLK, Datenleitung). (Kap. E2, K7)

**ICMP** (Internet Control Message Protocol) – das „Meldeprotokoll" von IP für
Diagnose und Fehler; bekanntester Dienst ist der Ping (Echo Request/Reply).
(Kap. E4)

**Interrupt** – ein asynchrones Signal von außen (Timer, Gerät), das die CPU
veranlasst, die laufende Arbeit zu unterbrechen und eine Behandlungsroutine
anzuspringen. (Kap. 12, G11)

**IOBUF** – ein bidirektionaler I/O-Treiber im FPGA für Pins, die abwechselnd senden
und empfangen (z. B. SDRAM-Daten); ein Enable-Signal schaltet zwischen Treiben und
Hochohmig um. (Kap. 13, V7)

**IP-Adresse** – die logische Adresse eines Geräts im Netz (IPv4: vier Byte wie
`192.168.1.50`); sie bleibt gleich, auch wenn sich die MAC unterscheidet. (Kap. E4)

## K

**Kernel-Modul** – ein nachladbarer Code-Teil des Linux-Kernels (`.ko`), der zur
Laufzeit eingebunden werden kann (`insmod`); muss zum Kernel passen (siehe
vermagic). (Kap. S7)

**kritischer Pfad** – der längste Signalweg zwischen zwei Flipflops in einem Design;
er legt fest, wie hoch der Takt maximal sein darf (fmax). (Kap. G5, V9)

## L

**lr/sc** (Load-Reserved / Store-Conditional) – ein Befehlspaar der A-Extension:
`lr` merkt sich eine Adresse reserviert, `sc` schreibt nur dann erfolgreich, wenn
dazwischen niemand die Stelle verändert hat. Grundbaustein für sperrenfreie
Synchronisation. (Kap. 9, V6)

**Linker** – das Werkzeug, das übersetzte Objektdateien zu einem fertigen Programm
zusammenfügt und dabei Adressen und Symbole auflöst. (Kap. G8)

**Linker-Skript** – eine Datei, die dem Linker vorschreibt, an welche Adressen Code,
Daten und BSS gelegt werden; bei Bare-Metal unverzichtbar, weil kein Lader das
übernimmt. (Kap. G8, 15)

**LUT** (Look-Up-Table) – die FPGA-Grundzelle; sie realisiert eine beliebige
Logikfunktion weniger Eingänge als gespeicherte Wahrheitstabelle. (Kap. 2)

## M

**MAC-Adresse** – die weltweit eindeutige 6-Byte-Hardwareadresse einer
Netzwerkschnittstelle; sie adressiert Geräte auf Ethernet-Ebene, bevor IP ins
Spiel kommt. (Kap. E4)

**Memory-mapped I/O** (MMIO) – Technik, bei der Geräteregister wie normale
Speicheradressen gelesen und geschrieben werden; so braucht es keine eigenen
I/O-Befehle. Zugriffe müssen in C `volatile` sein. (Kap. G10, 14)

**MEIP** (Machine External Interrupt Pending) – das Bit/Signal, das einen externen
Interrupt (über den PLIC) im M-Mode anzeigt. (Kap. 12)

**mret / sret** – Rückkehrbefehle aus einem Trap nach M- bzw. S-Mode; sie stellen
die gesicherte Privilegebene und den Programmzähler wieder her. (Kap. 10, V5)

**MSIP** (Machine Software Interrupt Pending) – zeigt einen Software-Interrupt an,
den die CLINT per Schreibzugriff auslöst (z. B. zur Kernkommunikation). (Kap. 12)

**MTIP** (Machine Timer Interrupt Pending) – zeigt an, dass der Maschinen-Timer der
CLINT seine Vergleichszeit (`mtimecmp`) erreicht hat. (Kap. 12, V5)

**MXR** (Make eXecutable Readable) – ein Bit in `sstatus`, das lesbar macht, was als
nur-ausführbar markiert ist; eine der MMU-Zugriffsregeln neben SUM. (Kap. 11)

## N

**nextpnr** – das Place&Route-Werkzeug der Open-Source-Kette; es platziert die
synthetisierten Zellen auf dem FPGA und verlegt die Verbindungen. (Kap. 4)

**NMT** (Network Management) – der CANopen-Dienst, der Knoten in Betriebszustände
schaltet (z. B. Pre-Operational, Operational, Stopped). (Kap. E1)

**-nostdlib / freistehend** – Übersetzungsmodus ohne Standardbibliothek und
Startcode; nötig bei Bare-Metal, weil es kein Betriebssystem gibt, das `main`
aufruft. (Kap. 15, G8)

## O

**Offload** – das Auslagern von Netzwerkaufgaben (TCP/IP-Stack, Prüfsummen) vom
Prozessor in einen eigenen Chip. Der W5500 ist ein solcher Hardware-TCP/IP-Offload:
die CPU spricht nur noch Sockets an. (Kap. E4, K9)

**openFPGALoader** – das Werkzeug, das den fertigen Bitstream ins FPGA bzw. in den
Flash des Boards überträgt. (Kap. 4, S4)

## P

**Page Fault** (Seitenfehler) – ein Trap, der ausgelöst wird, wenn ein Zugriff auf
eine nicht vorhandene oder falsch berechtigte Seite trifft; der Kernel entscheidet
dann, was zu tun ist. (Kap. 11, G12)

**PDO** (Process Data Object) – in CANopen die schnelle, kurze Nutzdatenübertragung
ohne Quittung, für zyklische Prozesswerte. Gegenstück zum quittierten SDO. (Kap. E1)

**PLIC** (Platform-Level Interrupt Controller) – sammelt externe Geräteinterrupts,
priorisiert sie und meldet sie der CPU (MEIP). (Kap. 12, K5)

**Port** – eine 16-Bit-Nummer, die bei TCP/UDP einen Dienst auf einem Host
adressiert (z. B. 80 für HTTP); erst IP + Port benennen einen Endpunkt eindeutig.
(Kap. E4, E5)

**Privilegebene (M/S/U)** – die drei Ebenen von RISC-V: Machine (Firmware/SBI),
Supervisor (Kernel) und User (Programme); höhere Ebenen dürfen mehr. (Kap. 10)

**PTE** (Page Table Entry) – ein Seitentabelleneintrag; enthält die physische
Seitennummer und Flags (gültig, lesbar/schreibbar/ausführbar, Nutzer, A/D).
(Kap. 11, V2)

**PWM** (Pulse Width Modulation) – ein Rechtecksignal mit einstellbarem Tastverhältnis;
über den Mittelwert lassen sich Helligkeit, Motordrehzahl o. Ä. steuern. (Kap. E2, K7)

**Place & Route** – der Schritt nach der Synthese: die Zellen werden auf konkrete
FPGA-Positionen gelegt und verdrahtet (bei uns nextpnr). (Kap. 4)

## R

**Refresh** – das regelmäßige Auffrischen der DRAM-/SDRAM-Zellen, damit die
Kondensatorladung nicht verloren geht; der Controller muss es rechtzeitig
einstreuen. (Kap. 13, V3)

**Register-ABI** – die Namenskonvention der RISC-V-Register (`a0`–`a7` Argumente,
`t`-Register flüchtig, `s`-Register erhalten, `sp`, `ra` …); reine Software-Absprache.
(Kap. 6, G7)

**rPLL** – die konkrete PLL im Gowin-FPGA, die aus dem 27-MHz-Quarz die Arbeitstakte
erzeugt; sie liefert auch den phasenverschobenen SDRAM-Takt. (Kap. V9)

**RV32IMA** – unser Befehlssatz: 32-Bit-Integer-Basis (I) plus Multiplikation/Division
(M) plus Atomics (A). (Kap. 6, 7–9)

## S

**satp** (Supervisor Address Translation and Protection) – das CSR, das die MMU
steuert: Modus (bare oder Sv32) und die physische Adresse der Wurzel-Seitentabelle.
(Kap. 11, V2)

**SBI** (Supervisor Binary Interface) – die Firmware-Schnittstelle im M-Mode, die der
Kernel per `ecall` ruft (Konsole, Timer, Neustart); das „BIOS" von RISC-V. (Kap. 16)

**SDO** (Service Data Object) – in CANopen der quittierte Zugriff auf Einträge des
Objektverzeichnisses, z. B. zum Konfigurieren eines Knotens. (Kap. E1)

**SDRAM** (Synchronous DRAM) – taktsynchroner dynamischer Hauptspeicher; braucht
Refresh und eine feste Kommando-Choreografie (ACTIVATE, READ/WRITE, PRECHARGE).
Bei uns 8 MB am eigenen Controller. (Kap. 13, V3)

**Setup-Zeit** – die Mindestzeit, die ein Dateneingang vor der Taktflanke stabil
sein muss, damit ein Flipflop sicher übernimmt. (Kap. G5)

**SHA-256 / SHA-256d** – eine kryptografische Hashfunktion mit 256 Bit Ausgabe;
„d" (double) bedeutet zweimalige Anwendung, wie beim Bitcoin-Mining. (siehe
Bitcoin-Miner-Teil)

**Socket** – die Programmierschnittstelle für Netzwerkverbindungen: ein Endpunkt aus
IP-Adresse und Port, über den Daten gesendet und empfangen werden. (Kap. E5)

**SPI** (Serial Peripheral Interface) – ein schneller, taktsynchroner Bus mit
getrennten Leitungen für Hin- (MOSI) und Rückrichtung (MISO), Takt (SCLK) und
Chip-Auswahl (CS). Verbindet u. a. W5500 und SD-Karte. (Kap. E2, K7, K9)

**SRAM** (Static RAM) – schneller Speicher aus Flipflop-Zellen; hält Daten ohne
Refresh, braucht aber viel Fläche. Im FPGA als BSRAM verfügbar. (Kap. G6)

**Subnetzmaske** – trennt eine IP-Adresse in Netz- und Hostanteil und entscheidet so,
ob ein Ziel im eigenen Subnetz liegt (dann direkt) oder über das Gateway geht.
(Kap. E4)

**SUM** (permit Supervisor User Memory access) – ein Bit in `sstatus`, das dem Kernel
erlaubt, auf User-Seiten zuzugreifen; sonst ist das zum Schutz gesperrt. (Kap. 11)

**Syscall** (Systemaufruf) – die Bitte eines User-Programms an den Kernel um einen
Dienst (Datei lesen, Zeit holen …), ausgelöst per `ecall` aus U-Mode. (Kap. 20,
G13)

**Synthese** – der erste Toolchain-Schritt: Verilog wird in FPGA-Zellen (LUTs, DFFs,
DSPs) übersetzt (bei uns yosys). (Kap. 4)

## T

**TCP** (Transmission Control Protocol) – ein verbindungsorientiertes,
zuverlässiges Transportprotokoll: es nummeriert Daten, quittiert und sendet
Verlorenes neu. Basis für HTTP. (Kap. E4, E5)

**TLB** (Translation Lookaside Buffer) – ein Cache für bereits berechnete
MMU-Übersetzungen; unsere Sv32-MMU hat bewusst **keinen** und läuft die
Seitentabelle bei jedem Zugriff frisch. (Kap. 11, G12)

**Trap** – der Oberbegriff für den kontrollierten Sprung in eine höhere Ebene, egal
ob durch Exception (synchron) oder Interrupt (asynchron) ausgelöst. (Kap. 10, V5)

## U

**UART** (Universal Asynchronous Receiver/Transmitter) – die serielle Schnittstelle
ohne Taktleitung; Sender und Empfänger müssen dieselbe Baudrate kennen. Unsere
Konsole: 115200 8N1. (Kap. K11, E2)

**UDP** (User Datagram Protocol) – ein verbindungsloses, ungesichertes
Transportprotokoll: schnell und einfach, aber ohne Quittung oder
Reihenfolgegarantie. (Kap. E4)

## V

**VCO** (Voltage-Controlled Oscillator) – der durchstimmbare Oszillator im Herzen
einer PLL; die Regelschleife zieht seine Frequenz auf das gewünschte Vielfache des
Referenztakts. (Kap. V9)

**vermagic** – eine Signatur im Kernel-Modul, die Version und Bauoptionen
festhält; passt sie nicht zum laufenden Kernel, wird das Modul abgelehnt. (Kap. S7)

**virtuelle / physische Adresse** – die virtuelle Adresse benutzt das Programm, die
physische zeigt auf echtes RAM; die MMU rechnet die eine in die andere um. (Kap. 11,
G12)

**volatile** – C-Schlüsselwort, das dem Compiler verbietet, Zugriffe auf eine
Speicherstelle wegzuoptimieren oder umzuordnen; Pflicht bei MMIO-Registern.
(Kap. G10)

## W

**W5500** – der Hardware-TCP/IP-Chip des Projekts: er wickelt Ethernet und den
TCP/IP-Stack selbst ab und wird von der CPU über SPI als Satz von Sockets
angesprochen (Offload). (Kap. E4, K9)

**wstrb** → siehe Byte-Enable.

## Y

**yosys** – das Open-Source-Synthesewerkzeug, das Verilog in die Zellen des FPGAs
übersetzt; erster Schritt vor nextpnr und gowin_pack. (Kap. 4)

---

*Siehe auch das grundlegende [Glossar D](D-glossar.md) und zurück zum
[Inhaltsverzeichnis](00-index.md).*
