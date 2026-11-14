# NanoSipeed IDE

Grafische **Schaltplan-IDE** für das **Sipeed Tang Nano 20K** (FPGA `GW2AR-18C`).
Bausteine werden auf einer Zeichenfläche platziert und verdrahtet; die IDE erzeugt
daraus **Verilog** + **Gowin-Constraints** und fährt die komplette Open-Source-Toolchain
(Synthese → Place&Route → Bitstream → Flashen). Enthalten sind außerdem ein
**Simulator**, ein **Debugger** (Waveform-Viewer + Seriell-Monitor), ein **Programmer**
und ein **RISC-V-SoC-Generator** (PicoRV32, RV32I).

Technik: **Electron** (Desktop, Linux), reiner Vanilla-JS, keine nativen Abhängigkeiten.

---

## Funktionen

| Bereich | Werkzeug | Beschreibung |
|---|---|---|
| Entwurf | Schaltplan-Editor | Blöcke (Takt, LED, Taster, Gatter, Flipflop, Blinker …) verdrahten |
| Codegen | — | erzeugt `top.v` + `top.cst` live aus dem Schaltplan |
| Synthese | `yosys` | `synth_gowin` |
| P&R | `nextpnr-himbaechel` | Device `GW2AR-LV18QN88C8/I7`, Family `GW2A-18C` |
| Bitstream | `gowin_pack` (apicula) | erzeugt `top.fs` |
| Programmer | `openFPGALoader` | `-b tangnano20k`, SRAM (flüchtig) oder SPI-Flash (dauerhaft) |
| Simulator | `iverilog` + `vvp` | automatische Testbench → `sim.vcd` |
| Analyse | yosys + nextpnr | **Logikoptimierung** (Zellstatistik) + **Laufzeitanalyse** (max. Takt, Ressourcen-Auslastung) |
| Debugger | eingebaut | Waveform-Viewer mit Zeit-Cursor + Signalwerte, Seriell-Monitor, **PIC16-Instruktions-Debugger** (Einzelschritt/Breakpoints/Register) |
| RISC-V | PicoRV32 + `riscv-gcc` | kompletten RV32I-SoC bauen, Firmware in C schreiben & flashen |
| MCU | PIC8 (eigener Core) | 8-Bit-Mikrocontroller im PIC-Stil, **eingebauter Assembler** – kein externes Tool nötig |
| MCU16 | PIC16 + CAN | 16-Bit-MCU mit Peripherie (GPIO/Timer/**UART TX+RX**/**SPI**/**I²C**/**PWM**/**Interrupts**/**SD-Karte**) und **CAN-2.0A-Sender + -Empfänger** |

---

## Installation

### 1. IDE
```bash
cd nanosipeed_ide
npm install
npm start
```

**Desktop-Icon unter Ubuntu/Linux einrichten** (Menü- und Schreibtisch-Starter,
ohne root):
```bash
./install.sh      # legt Starter + Icons in ~/.local an
./uninstall.sh    # entfernt sie wieder
```
Danach ist „NanoSipeed IDE“ im Anwendungsmenü und auf dem Schreibtisch zu finden
und startet die App aus diesem Projektordner. Das Icon liegt als SVG in
`assets/` und wird von `assets/make-icon.py` als PNG erzeugt.

### 2. FPGA-Toolchain (empfohlen: oss-cad-suite)
Die **oss-cad-suite** bündelt yosys, nextpnr-himbaechel, apicula (`gowin_pack`),
`openFPGALoader`, `iverilog`/`vvp` in einem Download:

1. Release laden von <https://github.com/YosysHQ/oss-cad-suite-build/releases>
   (Linux-x64), z. B. nach `~/oss-cad-suite` entpacken.
2. In der IDE oben rechts **„Toolchain…“** klicken und den Ordner
   `~/oss-cad-suite` (oder dessen `bin/`) auswählen.
   Alternativ vor dem Start `source ~/oss-cad-suite/environment` ausführen.

Die Statusanzeige oben rechts wird grün, sobald alle Tools gefunden wurden
(`OK + Sim`, wenn auch die Simulation verfügbar ist).

### 3. USB-Zugriff aufs Board (Linux)
Damit `openFPGALoader` ohne `sudo` flashen kann, udev-Regeln installieren:
```bash
sudo cp ~/oss-cad-suite/share/openFPGALoader/99-openfpgaloader.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger
```
Für den Seriell-Monitor ggf. in die Gruppe `dialout` aufnehmen:
```bash
sudo usermod -aG dialout $USER   # danach neu anmelden
```

---

## Schnellstart

1. **Beispiel ▾** im Menü wählen (8 fertige Schaltpläne, s. u.), z. B. „Blinky“.
2. **▶ Simulieren** → Waveform im Tab *Simulator / Debugger*; in die Kurve klicken
   setzt den Cursor, rechts stehen alle Signalwerte (auch interne Zählerbits).
3. **⚙ Bauen** → Synthese bis Bitstream, Ausgabe im Tab *Konsole*.
4. Board per USB-C anstecken, **⚡ Flash (SRAM)** (flüchtig) oder **⬇ In Flash** (dauerhaft).
5. **Seriell-Monitor** → Gerät wählen (`/dev/ttyUSBx`), Baud setzen, *Verbinden*.

---

## Bausteine

- **Board:** 27-MHz-Takt, LED (Pin 15–20, aktiv LOW), Taster (Pin 88/87, aktiv LOW)
- **Logik:** Konstante 0/1, NOT, AND, OR, XOR, NAND, NOR, XNOR, AND3, OR3
- **Makros:** MUX 2:1, MUX 4:1, DEMUX 1:2, Dekoder 2→4, Vergleicher (=),
  Halbaddierer, Volladdierer, T-Flipflop
- **Bus (Mehrbit):** Zähler (N-Bit, mit Vorteiler), LED-Bank (6-Bit → alle LEDs),
  Bit-Auswahl (Bus → 1 Bit), Bus-Register (N-Bit DFF), Addierer & Subtrahierer
  (N-Bit, mit Carry/Borrow), Shifter (links/rechts), Bus-Konstante,
  Bus-AND/OR/XOR, Bus-MUX 2:1, Bus-Vergleicher (=), LUT/ROM (freie Wertetabelle:
  Adresse → Datenwort, z. B. für 7-Segment-Dekoder oder Muster). Bus-Ports als Quadrate.

Der Button **?** oben rechts (oder **F1**) öffnet eine Übersicht aller
Tastenkürzel und Maus-Gesten.
- **Sequentiell:** D-Flipflop, Blinker (Taktteiler), **Mikrocontroller (8-Bit)**
  – ein kleiner Demo-CPU-Block mit 8-Bit-Akkumulator und Mini-Programm (Property
  „Programm", Hex-Bytes). Befehl = 1 Byte (oberes Nibble Opcode, unteres Operand):
  `1`=LDI n, `2`=ADD n, `3`=SUB n, `4`=OUT, `5`=JMP n, `6`=JZ n, `7`=SHL, `8`=IN,
  `9`=AND n. Mit `clk` takten, `out` (8-Bit-Bus) z. B. an die LED-Bank; `prescale`
  bestimmt das Tempo. Beispiel **„Mikrocontroller zählt auf LEDs"**.

Das Beispiel **„Binärzähler auf LEDs"** zeigt einen 6-Bit-Zähler direkt auf den
sechs LEDs – ganz ohne RISC-V.

- **Eigene Makros:** Im Tab **Eigene Makros** ein Verilog-Modul (1-Bit-Ports)
  einfügen → die Ports werden automatisch erkannt und das Modul erscheint als
  Baustein unter „Eigene Makros“ in der Palette. Beim Bauen/Simulieren wird es
  als Modul-Instanz eingebunden; der Modul-Quelltext wird mitgeneriert. Eigene
  Makros werden lokal gespeichert (localStorage).

Der Tab **Board / Pinout** zeigt grafisch, welcher Gowin-Pin wo am Board sitzt
(LEDs, Taster, Takt, UART, HDMI, TF-Karte) plus eine Pin-Tabelle. Der Tab
**Simulator / Debugger** ist zoombar (Strg+Mausrad oder −/+/Fit) und per
**„⤢ Ablösen“** in ein eigenes Fenster lösbar.

Draht ziehen: an einem **Ausgang** (rechts, blau) drücken und auf einem
**Eingang** (links, grün) loslassen. Baustein/Draht auswählen und **Entf** löscht.
Die Fläche ist **zoombar** (Toolbar −/+/⟲ oder Strg+Mausrad) und mit der
**mittleren Maustaste** schwenkbar. **Rückgängig/Wiederholen** über die Toolbar
(↶ ↷) oder **Strg+Z / Strg+Y** (bzw. Strg+Umschalt+Z). Ausgewählten Baustein
**kopieren/einfügen/duplizieren** mit **Strg+C / Strg+V / Strg+D** und mit den
**Pfeiltasten** verschieben (Umschalt = 1 px fein).

**Mehrfachauswahl**: Rahmen auf leerer Fläche ziehen oder **Umschalt+Klick**;
**Strg+A** wählt alles, **Esc** hebt auf. Ausgewählte Bausteine lassen sich
gemeinsam verschieben, löschen und duplizieren. **Rechtsklick** öffnet ein
Kontextmenü (Duplizieren / Nach vorn / Löschen bzw. Einfügen).

Der Tab **Prüfung** sammelt alle Probleme (nicht verbundene Eingänge, doppelt
belegte Pins, doppelte Signalnamen); Klick auf einen Eintrag springt zum
Baustein. Dock-Höhe, Zoom und Fenstergröße werden sitzungsübergreifend gemerkt.
Projekte (`.nsproj`) speichern verwendete eigene Makros mit und sind portabel.
Eine **Statusleiste** zeigt Baustein-/Draht-/Auswahl-Zahl, Zoom und Toolchain-Status;
im Tab **Programmer** öffnet „📁 Build-Ordner öffnen“ das Verzeichnis mit den
generierten Dateien (top.v, top.cst, top.fs …).

### Mitgelieferte Beispiele (Menü „Beispiel ▾“)

| Beispiel | Zeigt |
|---|---|
| Blinky | Taktteiler → LED blinkt |
| Taster schaltet LED | Eingang → Ausgang |
| UND / ODER / XOR (2 Taster) | kombinatorische Gatter; XOR = Wechselschalter |
| Inverter (NOT) | LED an, wenn Taster *nicht* gedrückt |
| Zwei LEDs, zwei Takte | ein Takt, zwei Teiler → zwei Blinkraten |
| Toggle-Flipflop | DFF-Rückkopplung; Taster schaltet LED um |

---

## RISC-V-Prozessor bauen

Der Tab **RISC-V** erzeugt einen vollständigen **PicoRV32**-SoC (RV32I) mit RAM,
memory-mapped LEDs/Tastern und UART-Sender.

**Memory-Map**

| Adresse | Funktion |
|---|---|
| `0x00000000` | RAM (Programm + Daten, aus `firmware.hex`) |
| `0x02000000` | GPIO-Ausgang → 6 LEDs (Bit = 1 → LED an) |
| `0x02000004` | GPIO-Eingang ← 2 Taster (gedrückt = 1) |
| `0x02000008` | UART-TX: Byte schreiben sendet (115200 Baud, Pin 69) |
| `0x0200000C` | UART-Status (Bit0 = busy) |
| `0x02000010` | Timer: frei laufender 32-Bit-Zyklenzähler @27 MHz (read-only) |
| `0x02000020` | SD_CTRL: schreiben Bit0=init, Bit1=lesen, Bit2=schreiben; lesen Bit0=busy, Bit1=ready, Bit2=error |
| `0x02000024` | SD_BLK: Blocknummer (LBA) |
| `0x02000028` | SD_DATA: Pufferbyte (Zeiger zählt automatisch hoch) |
| `0x0200002C` | SD_IDX: Pufferzeiger setzen |

Der RISC-V-SoC nutzt denselben SD-Blockcontroller (`sd_spi.v`) wie der PIC16; der
Firmware-Header bringt einen C-Treiber (`sd_init`, `sd_read_block`,
`sd_write_block`) mit. Darauf setzt ein **FAT16/FAT32-Dateisystem** auf
(`fat_mount`/`fat_open`/`fat_read`/`fat_create`/`fat_write`, Wurzelverzeichnis) –
Firmware „SD-Karte: FAT – Datei schreiben + lesen“. Der FAT-Code ist gegen echte
`mkfs.vfat`-Images (FAT16 & FAT32) geprüft (`fsck.vfat` bestätigt die Struktur).

**Ablauf**

1. Tab **RISC-V** öffnen – über „Beispiel“ eine Firmware wählen (Lauflicht+UART,
   LED-Binärzähler, Taster→LEDs, UART-Zähler) oder den C-Code frei bearbeiten.
2. **Firmware compilieren** → ruft die RISC-V-GCC auf, Ergebnis landet als Hex
   rechts im Feld. *Ohne* installierte `riscv-gcc` kann man dort auch fertiges
   Hex (ein 32-Bit-Wort pro Zeile) einfügen.
3. **SoC bauen** → synthetisiert PicoRV32 + SoC + Firmware zum Bitstream.
4. **Flash (SRAM)** / **In Flash** (Tab Programmer) überträgt aufs Board.
5. **Seriell-Monitor** öffnen (115200 Baud), um die UART-Ausgabe zu sehen.

Die RISC-V-GCC ist **nicht** in der oss-cad-suite enthalten. Geprüft funktioniert
z. B. die self-contained **xPack `riscv-none-elf-gcc`** (nach Home entpacken, die
IDE erkennt den Prefix automatisch) oder das Distributionspaket
`riscv64-unknown-elf-gcc`. PicoRV32 (`src/cores/picorv32.v`, ISC-Lizenz) ist
mitgeliefert.

> ✓ End-to-End verifiziert (oss-cad-suite 2026-11-12 + xPack GCC 15.2.0):
> C-Firmware → ELF → `firmware.hex` → SoC-Synthese (RAM als 8/46 BSRAM, Init aus
> `firmware.hex`) → P&R → `gowin_pack` → Bitstream. Der Flash aufs reale Board
> steht noch aus.

---

## 8-Bit-Mikrocontroller (PIC8)

Der Tab **MCU (PIC8)** erzeugt einen kompakten 8-Bit-Mikrocontroller im PIC-Stil –
mit **eingebautem Assembler** (kein externes Tool nötig, anders als beim RISC-V-SoC).

- **Architektur:** Akku-Register `W`, Harvard (256×16 Programm-ROM + 16 Datenregister
  `0x00–0x0F`), 8-stufiger Call-Stack, 2 Takte pro Befehl.
- **IO:** `GPIO_OUT` = `0x10` (6 LEDs), `GPIO_IN` = `0x11` (2 Taster, gedrückt = 1).
- **Befehle:** MOVLW/MOVWF/MOVF, ADDLW/ADDWF/SUBLW/SUBWF, ANDLW/IORLW/XORLW,
  INCF/DECF, GOTO, BZ/BNZ/BC/BNC, CALL/RET, CLRW/CLRF, NOP, HALT sowie die
  PIC-typischen Bit-Befehle **BSF/BCF** (Bit setzen/löschen), **BTFSS/BTFSC**
  (überspringen, wenn Bit gesetzt/gelöscht) und **RLF/RRF** (Rotation durch Carry).
  Labels & `;`-Kommentare.

**Ablauf:** Tab **MCU** öffnen → Beispiel wählen (Zähler, Lauflicht, Taster) oder
Assembler frei schreiben → **Assemblieren** (erzeugt `program.hex`) →
**Bauen** (Bitstream) oder **Simulieren** (Wellenform) → **Flashen**.

> ✓ End-to-End verifiziert: Assembler → Simulation (Zähler läuft, LEDs zählen) →
> Synthese → P&R (≈435 LUT4, ROM in 1 BSRAM). PIC8-Core: `src/cores/pic8.v`.

---

## 16-Bit-Mikrocontroller mit CAN (PIC16)

Der Tab **MCU16 (CAN)** erzeugt einen 16-Bit-PIC-Core mit Peripherie und einer
CAN-Schnittstelle (Senden **und** Empfangen). Gleicher Assembler-Stil wie beim
PIC8, aber 16-bit.

- **Peripherie (memory-mapped):** `GPIO_OUT` 0x10, `GPIO_IN` 0x11, `TMR` 0x12
  (16-bit).
- **Serielle Schnittstelle (UART, 8N1):** Senden über `UART_TX` 0x13 / `UART_ST`
  0x14 (busy). Empfangen über `uart_rx.v` am Pin `uartrx`: `UART_RX` 0x15 liefert
  das Byte, `UART_RST` 0x16 Bit0 = neues Byte vorhanden (Schreiben löscht).
- **SPI-Master (Mode 0, MSB zuerst):** `spi_master.v` an den Pins `sck`/`mosi`/
  `miso`. `SPI_DATA` 0x28 (Schreiben startet einen 8-Bit-Transfer, Lesen liefert
  das empfangene Byte), `SPI_ST` 0x29 Bit0 = busy, `SPI_CS` 0x2A Bit0 steuert den
  Chip-Select-Pin `spics`.
- **I²C-Master:** `i2c_master.v` an `i2c_scl`/`i2c_sda` (SDA Open-Drain). Byte-
  orientiert: `I2C_ADDR` 0x30 (7-Bit-Adresse), `I2C_DATA` 0x31 (Schreiben = zu
  sendendes Byte, Lesen = empfangenes Byte), `I2C_CMD` 0x32 (Bit0 = schreiben:
  START+Adr+Byte+STOP, Bit1 = lesen: START+Adr+Byte+NACK+STOP), `I2C_ST` 0x33
  (Bit0 = busy, Bit1 = ackerr, wenn ein ACK fehlt). Kein Clock-Stretching.
- **PWM:** `pwm.v` am Pin `pwm_out`. `PWM_DUTY` 0x34 (0..255) stellt den Tastgrad
  (Tastgrad/256) ein; PWM-Frequenz = Takt/256.
- **SD-Karte (SPI):** `sd_spi.v` am microSD-Slot des Tang Nano 20K (SCK=83,
  MOSI=82, MISO=84, CS=81). Hardware-Blockcontroller: Karteninitialisierung
  (CMD0/CMD8/ACMD41/CMD58, SDHC/SDv2) und 512-Byte-Block lesen/schreiben
  (CMD17/CMD24) mit internem 512-Byte-Puffer. Register: `SD_CTRL` 0x36 (schreiben
  Bit0=init, Bit1=lesen, Bit2=schreiben; lesen Bit0=busy, Bit1=ready, Bit2=error),
  `SD_BLKL`/`SD_BLKH` 0x37/0x38 (Blocknummer), `SD_DATA` 0x39 (Pufferbyte, Zeiger
  zählt automatisch hoch), `SD_IDX` 0x3A (Pufferzeiger setzen). Verifiziert gegen
  ein SD-Kartenmodell (Block schreiben → lesen → 512/512 Byte korrekt). Der
  gleiche Controller lässt sich später vom RISC-V-SoC mit FAT-Dateisystem nutzen.
- **UART-Bootloader:** Programme lassen sich **ohne Neusynthese/Flashen** laden.
  Das Programm liegt in einem RAM-Programmspeicher (per `$readmemh` mit einem
  Standardprogramm vorbelegt). **Taster 0** am Board hält die CPU an und schaltet
  in den Bootloader-Modus (LED5 leuchtet); dann sendet die IDE über den Button
  **„⬆ Upload (UART)"** die Bytefolge `0xA5 0x5A` + 256 Programmwörter (je 4 Byte,
  MSB zuerst) über die On-Board-USB-Brücke (115200 Baud, `uartrx` = Pin 70).
  Danach läuft das neue Programm sofort. Einmal den Bootloader-Bitstream flashen,
  danach nur noch hochladen.
- **Debugger (Tab „PIC-Debugger"):** Instruktions-Simulator mit Einzelschritt,
  „Laufen"/„Pause" und **Breakpoints** (Klick auf die Zeilennummer). Zeigt live
  PC, W, Z/C, Stackpointer, Timer, Interrupt-Flags, den Datenspeicher (0–15), die
  LEDs und umschaltbare Taster; die aktuelle Quellzeile wird hervorgehoben. Läuft
  rein in der IDE (kein Board nötig) und bildet die Semantik von `pic16.v` nach.
- **Interrupts:** Timer-Interrupt mit `INTCON` 0x17 (Bit0 = GIE globale Freigabe,
  Bit1 = T0IE Timer-Freigabe, Bit7 = T0IF Flag) und `IRQ_PER` 0x35 (Periode =
  `IRQ_PER`×256 Takte, 0 = aus). Beim Interrupt wird der Rücksprung auf den Stack
  gelegt, nach **ISR_VECTOR (Adresse 1)** gesprungen und GIE automatisch gelöscht;
  `RETI` kehrt zurück und setzt GIE wieder. Programm-Layout: `GOTO main` auf
  Adresse 0, die ISR ab Adresse 1 (mit `RETI` am Ende), danach das Hauptprogramm.
- **CAN senden:** `CAN_ID` 0x18, `CAN_DLC` 0x19, `CAN_D0`–`CAN_D3` 0x1A–0x1D
  (je 2 Bytes), `CAN_CTRL` 0x1E (Schreiben von 1 startet das Senden, Lesen =
  busy). `can_tx.v` erzeugt ein vollständiges CAN-2.0A-Datenframe (SOF,
  11-Bit-ID, DLC, Daten, **CRC-15**, **Bit-Stuffing**, CRC-Delimiter, ACK, EOF)
  auf dem Pin `can`, Bitrate per Takt-Teiler.
- **CAN empfangen:** `can_rx.v` lauscht am Pin `canrx`, erkennt das SOF, tastet
  jedes Bit in der Bitmitte ab, entfernt Stuff-Bits und prüft die CRC-15. Die
  CPU liest `CAN_RSTAT` 0x20 (Bit0 = neues Frame, Bit1 = CRC ok; Schreiben
  löscht das Flag), `CAN_RID` 0x21, `CAN_RDLC` 0x22 und `CAN_RD0`–`CAN_RD3`
  0x23–0x26.
- **Grenzen:** ein Sender + ein Empfänger, keine Arbitrierung, keine
  Fehler-Frames. Für einen realen Bus ist extern ein CAN-Transceiver nötig
  (`can`/`canrx` sind die TX-/RX-Leitungen zum Transceiver).

> ✓ End-to-End verifiziert: Programm schreibt CAN-Register → `can_tx` sendet →
> die abgetasteten Bits de-stuffen zu ID 0x123 / DLC 2 / Daten 0xAB 0xCD mit
> gültiger CRC-15. Im Loopback (`can`→`canrx`) empfängt `can_rx` dasselbe Frame
> wieder (ID/DLC/Daten + CRC ok). UART-Loopback (`uart`→`uartrx`), SPI-Loopback
> (`mosi`→`miso`), I²C gegen ein Slave-Modell (Schreiben 0x3C/ACK, Lesen 0x5C) und
> PWM (50,3 % bei duty=128) ebenfalls verifiziert. PIC16 besteht Synthese + P&R
> (≈2100 LUT4, ~60 MHz).

---

## Projektstruktur
```
src/
  main/      Electron-Hauptprozess: Fenster, IPC, Toolchain-Aufrufe
    main.js, preload.js, toolchain.js
  cores/
    picorv32.v      mitgelieferter RISC-V-Core (ISC-Lizenz, YosysHQ)
    pic8.v          eigener 8-Bit-Mikrocontroller im PIC-Stil
    pic16.v         16-Bit-PIC-MCU mit Peripherie (GPIO/Timer/UART/CAN)
    can_tx.v        CAN-2.0A-Frame-Sender (CRC-15, Bit-Stuffing)
    can_rx.v        CAN-2.0A-Frame-Empfänger (De-Stuffing, CRC-15-Prüfung)
    uart_rx.v       UART-Empfänger (8N1, Abtastung in Bitmitte)
    spi_master.v    SPI-Master (Mode 0, 8 Bit, MSB zuerst)
    i2c_master.v    I²C-Master (byte-orientiert, Open-Drain-SDA, ACK-Prüfung)
    pwm.v           8-Bit-PWM-Generator
    sd_spi.v        SD-Karten-Blockcontroller (SPI-Modus, 512-Byte-Blöcke)
    sd_model.v      SD-Kartenmodell (nur Simulation)
  renderer/  Oberfläche
    index.html, styles.css, app.js   UI & Verdrahtung
    editor.js       SVG-Schaltplan-Editor
    blocks.js       Baustein-Bibliothek + Tang-Nano-20K-Pins
    codegen.js      Schaltplan → Verilog + .cst + Testbench
    waveform.js     VCD-Parser + Waveform-Viewer
    soc.js          RISC-V-SoC-Generator (Wrapper, CST, Firmware-Vorlage)
    pic8.js         PIC8-Assembler + CST/Testbench + Beispielprogramme
    pic16.js        PIC16-Assembler (16-bit) + CST/Testbench + Beispiele
    pic16sim.js     PIC16-Instruktions-Simulator für den Debugger
    project.js      Projekt-Format + Beispiel
```

Projekte werden als `.nsproj` (JSON) gespeichert. Build-Dateien liegen im
`userData/build`-Ordner der App.

## Paketieren
Installierbares Paket (AppImage + .deb) mit electron-builder bauen:
```bash
npm install -D electron-builder   # einmalig
npm run dist                      # erzeugt dist/ mit AppImage und .deb
```
Das Paket bringt Icon und Desktop-Eintrag (`assets/icon.png`, Konfiguration unter
`build.linux` in `package.json`) selbst mit. Für einen Starter ohne Paketbau
genügt `./install.sh` (siehe Installation).

## Grenzen / geplant
- On-Chip-Debug (eingebetteter Logic-Analyzer wie Gowin GAO) ist mit der offenen
  Toolchain noch nicht integriert; „Debugger“ umfasst aktuell Simulation + Seriell-Monitor.
- Bus-/Vektor-Verdrahtung, eigene Verilog-Module als Blöcke, UART-Baustein: geplant.
