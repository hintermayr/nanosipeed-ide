# NanoSipeed IDE – Vollständige Dokumentation

Grafische IDE für das **Sipeed Tang Nano 20K** (Gowin **GW2AR-LV18QN88C8/I7**,
Familie GW2A-18C) mit vollständig **offener Toolchain**. Schaltpläne grafisch
entwerfen, in C programmieren (RISC-V), in Assembler (PIC8/PIC16), simulieren,
analysieren, bauen und aufs Board flashen – alles aus einer Electron-App.

> Kurzfassung in der App: Tab **„Hilfe“**. Tastenkürzel: **F1**.

Inhalt:
1. [Architektur & Toolchain](#1-architektur--toolchain)
2. [Installation](#2-installation)
3. [Oberfläche](#3-oberfläche)
4. [Arbeitsablauf](#4-arbeitsablauf)
5. [Schaltplan-Editor](#5-schaltplan-editor)
6. [Baustein-Referenz](#6-baustein-referenz)
7. [Eigene Makros & Design-Check](#7-eigene-makros--design-check)
8. [Simulation & Wellenform](#8-simulation--wellenform)
9. [Analyse: Logikoptimierung & Laufzeit](#9-analyse-logikoptimierung--laufzeit)
10. [Bauen & Flashen](#10-bauen--flashen)
11. [RISC-V-SoC](#11-risc-v-soc)
12. [PIC8-Mikrocontroller](#12-pic8-mikrocontroller)
13. [PIC16-Mikrocontroller](#13-pic16-mikrocontroller)
14. [PIC16-Peripherie im Detail](#14-pic16-peripherie-im-detail)
15. [UART-Bootloader](#15-uart-bootloader)
16. [PIC-Debugger](#16-pic-debugger)
17. [SD-Karte](#17-sd-karte)
18. [Seriell-Monitor](#18-seriell-monitor)
19. [Projektstruktur](#19-projektstruktur)
20. [Fehlerbehebung](#20-fehlerbehebung)
21. [Grenzen & geplant](#21-grenzen--geplant)

---

## 1. Architektur & Toolchain

Die IDE ist eine **Electron-App** (Hauptprozess + Renderer, `contextIsolation`,
IPC über `contextBridge`). Der Renderer enthält den Schaltplan-Editor, die
Code-/Assembler-Editoren und die Generatoren; der Hauptprozess ruft die
Werkzeuge der Toolchain als Unterprozesse auf.

| Schritt | Werkzeug | Aufruf |
|---|---|---|
| Synthese | `yosys` | `synth_gowin -top <top>` |
| Place & Route | `nextpnr-himbaechel` | `--device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=<datei>` |
| Bitstream | `gowin_pack` (apicula) | `-d GW2A-18C -o top.fs` |
| Flashen | `openFPGALoader` | `-b tangnano20k [-f]` |
| Simulation | `iverilog` + `vvp` | automatische Testbench → `sim.vcd` |
| RISC-V-Firmware | `riscv-none-elf-gcc` | `start.S` + `firmware.c` → ELF → `.bin` → `.hex` |

> **Wichtig:** Aktuelle Apicula hat **kein** `nextpnr-gowin` mehr – Gowin läuft
> über **Himbächel**. Die Familienangabe `--vopt family=GW2A-18C` ist zwingend.

---

## 2. Installation

### 2.1 IDE
```bash
cd nanosipeed_ide
npm install
npm start
```

### 2.2 Desktop-Icon unter Ubuntu/Linux
```bash
./install.sh      # Menü- und Schreibtisch-Starter in ~/.local (ohne root)
./uninstall.sh    # entfernt sie wieder
```
Installierbares Paket: `npm install -D electron-builder && npm run dist`
(erzeugt AppImage + `.deb` in `dist/`).

### 2.3 FPGA-Toolchain (oss-cad-suite)
1. Release von <https://github.com/YosysHQ/oss-cad-suite-build/releases> laden
   (Linux-x64), z. B. nach `~/oss-cad-suite` entpacken.
2. In der IDE oben rechts **„Toolchain…“** klicken und den Ordner wählen
   (oder vor dem Start `source ~/oss-cad-suite/environment`).
3. Die Statusanzeige wird grün: **OK** (Bauen möglich) bzw. **OK + Sim**
   (auch `iverilog`/`vvp` gefunden).

### 2.4 RISC-V-GCC
Eine Bare-Metal-RISC-V-Toolchain installieren (z. B. xPack
`riscv-none-elf-gcc`). Die IDE sucht gängige Präfixe (`riscv-none-elf-`,
`riscv64-unknown-elf-`, `riscv32-unknown-elf-`) im Toolchain-Pfad bzw. in `PATH`.

### 2.5 USB-Zugriff (Linux)
```bash
sudo cp ~/oss-cad-suite/share/openFPGALoader/99-openfpgaloader.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger
sudo usermod -aG dialout $USER   # für den Seriell-Monitor, danach neu anmelden
```

---

## 3. Oberfläche

- **Werkzeugleiste (oben):** ▶ Simulieren · ⚙ Bauen · 📊 Analyse ·
  ⚡ Flash (SRAM) · ⬇ In Flash · Toolchain-Status · „Toolchain…“ · **?** (F1).
- **Palette (links):** Bausteine nach Kategorie.
- **Zeichenfläche (Mitte):** der Schaltplan (SVG, zoom-/schwenkbar).
- **Eigenschaften (rechts):** Properties des markierten Bausteins.
- **Dock (unten, Tabs):** Hilfe · Konsole · Verilog · Constraints · Prüfung ·
  Analyse · Board/Pinout · Eigene Makros · Simulator/Debugger · RISC-V ·
  MCU (PIC8) · MCU16 (CAN) · PIC-Debugger · Programmer · Seriell-Monitor.
  Die Dock-Höhe ist über den Splitter verschiebbar.
- **Statusleiste (unten):** Toolchain-Status, Hinweise.

---

## 4. Arbeitsablauf

1. **Entwerfen** – Bausteine aus der Palette ziehen, Ports verdrahten
   (Ausgang → Eingang ziehen). Oder eine MCU/SoC im jeweiligen Tab programmieren.
2. **Prüfen** – Tab „Prüfung“ meldet offene Eingänge, Pin-Konflikte usw.
3. **Simulieren (▶)** – erzeugt Testbench, ruft iverilog/vvp auf, zeigt
   Wellenformen.
4. **Analyse (📊)** – Ressourcen-Auslastung und maximale Taktfrequenz.
5. **Bauen (⚙)** – erzeugt `top.fs`.
6. **Flashen** – ⚡ SRAM (flüchtig) oder ⬇ Flash (dauerhaft).

---

## 5. Schaltplan-Editor

Vanilla-JS-SVG-Editor mit netzbasierter Verilog-Erzeugung.

**Bedienung / Tastenkürzel:**

| Taste / Maus | Funktion |
|---|---|
| Strg+Z / Strg+Y | Rückgängig / Wiederholen (100 Schritte) |
| Strg+C / V / D | Kopieren / Einfügen / Duplizieren |
| Strg+A | Alles auswählen |
| Entf / Rücktaste | Auswahl löschen |
| Esc | Auswahl aufheben / Hilfe schließen |
| Pfeiltasten | Auswahl verschieben (Umschalt = 1 px) |
| Umschalt+Klick | Mehrfachauswahl |
| Ziehen (leer) | Auswahl-Rahmen |
| Strg+Mausrad | Zoomen |
| Mittlere Maustaste | Schwenken |
| Rechtsklick | Kontextmenü |
| Ausgang → Eingang ziehen | Draht verbinden |

**Bus-Ports** werden als Quadrate gezeichnet (mehrbittig), 1-Bit-Ports als
Kreise. Die Bitbreite steht in den Eigenschaften (z. B. „Breite (Bits)“).

---

## 6. Baustein-Referenz

### Board
- **Takt 27 MHz** (`clk27`, Pin 4) – Systemtakt.
- **Taster** – Pin 88/87, optional aktiv-LOW (gedrückt = 1).
- **LED** / **LED-Bank (6)** – Pins 15–20, aktiv-LOW.

### Logik
NOT, AND2/3, OR2/3, XOR, NAND, NOR, XNOR.

### Makros
MUX 2:1 / 4:1, Vergleicher =, Halb-/Volladdierer, Demux, 2→4-Dekoder, …

### Bus (mehrbittig)
Zähler (N-Bit + Vorteiler), LED-Bank, Bit-Auswahl, Bus-Register, Addierer,
Subtrahierer, Bus-Konstante, Bus-AND/OR/XOR, Bus-MUX, Bus-Vergleicher,
Schieber, **LUT/ROM** (freie Wertetabelle).

### Sequentiell
- **D-Flipflop**, **Blinker (Taktteiler)**.
- **Mikrocontroller (8-Bit)** – Demo-CPU-Block. Properties: `Programm`
  (Hex-Bytes) und `Vorteiler-Bits` (Tempo). 8-Bit-Akkumulator, Ports
  `clk` / `in` (8-Bit) / `out` (8-Bit).

  **Befehlssatz** (1 Byte: oberes Nibble = Opcode, unteres = Operand *n*):

  | Opcode | Befehl | Wirkung |
  |---|---|---|
  | 1 | LDI n | ACC = n |
  | 2 | ADD n | ACC += n |
  | 3 | SUB n | ACC −= n |
  | 4 | OUT | out = ACC |
  | 5 | JMP n | PC = n |
  | 6 | JZ n | wenn ACC==0: PC = n |
  | 7 | SHL | ACC <<= 1 |
  | 8 | IN | ACC = in |
  | 9 | AND n | ACC &= n |

  Beispielprogramm `10 40 21 51` (LDI 0, OUT, ADD 1, JMP 1) zählt den Ausgang
  hoch → an die LED-Bank hängen. Beispiel „Mikrocontroller zählt auf LEDs“.

---

## 7. Eigene Makros & Design-Check

- **Eigene Makros:** Im Tab „Eigene Makros“ ein Verilog-Modul mit 1-Bit-Ports
  einfügen. Der Parser erkennt `input`/`output`-Ports (auch ANSI-Stil) und legt
  einen neuen Baustein an, der in der Palette erscheint. Gespeichert in
  `localStorage`.
- **Design-Check (Tab „Prüfung“):** meldet **offene Eingänge** (Warnung),
  **doppelte Pins** inkl. LED-Bank 15–20 (Fehler), **doppelte Signalnamen**
  (Warnung) und **fehlende Ausgänge** (Info). Klick auf einen Treffer markiert
  den Baustein.

---

## 8. Simulation & Wellenform

- ▶ **Simulieren** erzeugt automatisch eine Testbench, kompiliert mit `iverilog`
  und führt `vvp` aus → `sim.vcd`.
- Der **Wellenform-Viewer** zeigt die Signale mit Zeit-Cursor; rechts stehen die
  Werte am Cursor (auch interne Zählerbits). Das Fenster ist **ablösbar** und
  **zoombar**.

---

## 9. Analyse: Logikoptimierung & Laufzeit

**📊 Analyse** synthetisiert und platziert den aktuellen Schaltplan (ohne
Bitstream) und zeigt im Tab „Analyse“:

- **Laufzeitanalyse:** maximale Taktfrequenz je Takt (fmax) mit „erfüllt/
  verfehlt“ gegenüber dem Zieltakt.
- **Ressourcen-Auslastung:** belegte vs. verfügbare LUT4, DFF, ALU, IOB, BSRAM,
  MUX … mit Balken und Prozent (aus dem nextpnr-„Device utilisation“-Report).
- **Logikoptimierung:** yosys-Zellstatistik des synthetisierten Netzes
  (LUT1–4, ALU, DFF/DFFE/DFFRE, MUX …).

---

## 10. Bauen & Flashen

**⚙ Bauen** führt aus: `yosys synth_gowin` → `nextpnr-himbaechel` →
`gowin_pack` → `top.fs`.

**Flashen (Tab „Programmer“ bzw. Werkzeugleiste):**
- **Flash (SRAM)** – `openFPGALoader -b tangnano20k top.fs` – flüchtig, weg beim
  Stromabziehen, ideal zum Testen (kein Flash-Verschleiß).
- **In Flash** – zusätzlich `-f` – dauerhaft im SPI-Flash.

„Board erkennen“ ruft `openFPGALoader -b tangnano20k --detect` auf (zeigt
`idcode`, `Gowin GW2A(R)-18(C)`).

---

## 11. RISC-V-SoC

Baut einen kompletten **RV32I-SoC** (PicoRV32) mit Firmware in C. RAM als BSRAM,
init aus `firmware.hex`.

**Speicherkarte (memory-mapped):**

| Adresse | Register |
|---|---|
| `0x02000000` | GPIO-Ausgang → 6 LEDs |
| `0x02000004` | GPIO-Eingang ← 2 Taster (gedrückt = 1) |
| `0x02000008` | UART-TX (Byte schreiben sendet, 115200 Baud, Pin 69) |
| `0x0200000C` | UART-Status (Bit0 = busy) |
| `0x02000010` | Timer: freier 32-Bit-Zyklenzähler @27 MHz (read-only) |
| `0x02000020` | SD_CTRL: schreiben Bit0=init, Bit1=lesen, Bit2=schreiben; lesen Bit0=busy, Bit1=ready, Bit2=error |
| `0x02000024` | SD_BLK: Blocknummer (LBA) |
| `0x02000028` | SD_DATA: Pufferbyte (Zeiger auto-inkrement) |
| `0x0200002C` | SD_IDX: Pufferzeiger setzen |

**SD-C-Treiber** (im Firmware-Header): `sd_init()`, `sd_read_block(blk,buf)`,
`sd_write_block(blk,buf)`. Firmware „SD-Karte: Block schreiben + lesen“ zeigt
einen Roundtrip-Selbsttest.

**FAT-Dateisystem** (C): ein kompaktes **FAT16/FAT32** (Wurzelverzeichnis) liegt
im Firmware-Generator bereit: `fat_mount()`, `fat_open(name,&f)`,
`fat_read(&f,buf,len)`, `fat_create(name,&f)`, `fat_write(&f,data,len)`. Das
Blockgerät sind die SD-Funktionen. Firmware „SD-Karte: FAT – Datei schreiben +
lesen“ mountet die Karte, legt `HALLO.TXT` an, schreibt und liest zurück. Der
FAT-Code ist gegen echte `mkfs.vfat`-Images (FAT16 und FAT32) geprüft –
`fsck.vfat` bestätigt die geschriebene Struktur als gültig. (Kleine
Laufzeitroutinen `__mulsi3`/`__udivsi3`/`memcpy` sind eingebaut, da die PicoRV32
ohne Hardware-Mul/Div läuft.)

**Ablauf:** Tab „RISC-V“ → Firmware wählen oder C frei schreiben → **Bauen**
(kompiliert `start.S` + `firmware.c`, erzeugt Bitstream) → **Flashen**.

---

## 12. PIC8-Mikrocontroller

8-Bit-Mikrocontroller im PIC-Stil mit **eingebautem Assembler** (Tab „MCU“).
256×16-ROM, W-Akkumulator, FETCH/EXEC-FSM. Register: `GPIO_OUT` 0x10,
`GPIO_IN` 0x11, `TMR` 0x12.

**Befehlssatz** (Mnemoniks wie PIC16, 16-Bit-Instruktionswort
`[15:8]=Opcode [7:0]=Operand`): NOP, MOVLW, MOVWF, MOVF, ADDLW, ADDWF, SUBLW,
SUBWF, ANDLW, IORLW, XORLW, INCF, DECF, GOTO, BZ, BNZ, BC, BNC, CALL, RET,
CLRW, CLRF, HALT, BSF, BCF, BTFSS, BTFSC, RLF, RRF. Bit-Befehle: `f, bit`.

Beispiele: Zähler, Lauflicht („Knight Rider“), Taster, Bit-LED, BTFSS, Timer.

---

## 13. PIC16-Mikrocontroller

16-Bit-Mikrocontroller mit umfangreicher Peripherie (Tab „MCU16 (CAN)“).
256×32-ROM (bzw. RAM mit Bootloader), 16-Bit-W/ALU, Z/C-Flags, 8-stufiger Stack.

**Instruktionswort (32 bit):** `[31:24]=Opcode`, `[15:0]=Operand`.
Bit-Befehle: Operand = `(bit<<8) | file`.

**Befehlssatz:**

| Opcode | Mnemonik | Wirkung |
|---|---|---|
| 0x00 | NOP | – |
| 0x01 | MOVLW k | W = k |
| 0x02 | MOVWF f | f = W |
| 0x03 | MOVF f | W = f; Z |
| 0x04 | ADDLW k | W = W+k; C,Z |
| 0x05 | ADDWF f | W = W+f; C,Z |
| 0x06 | SUBLW k | W = k−W; C,Z |
| 0x07 | SUBWF f | W = f−W; C,Z |
| 0x08 | ANDLW k | W = W&k; Z |
| 0x09 | IORLW k | W = W\|k; Z |
| 0x0A | XORLW k | W = W^k; Z |
| 0x0B | INCF f | f = f+1; Z |
| 0x0C | DECF f | f = f−1; Z |
| 0x0D | GOTO a | PC = a |
| 0x0E | BZ a | wenn Z: PC = a |
| 0x0F | BNZ a | wenn !Z: PC = a |
| 0x10 | BC a | wenn C: PC = a |
| 0x11 | BNC a | wenn !C: PC = a |
| 0x12 | CALL a | Stack←PC+1; PC = a |
| 0x13 | RET | PC ← Stack |
| 0x14 | CLRW | W = 0; Z |
| 0x15 | CLRF f | f = 0; Z |
| 0x16 | HALT | PC hält |
| 0x17 | BSF f,b | f.bit = 1 |
| 0x18 | BCF f,b | f.bit = 0 |
| 0x19 | BTFSS f,b | überspringt nächsten, wenn f.bit = 1 |
| 0x1A | BTFSC f,b | überspringt nächsten, wenn f.bit = 0 |
| 0x1B | RLF f | Rotation links durch C |
| 0x1C | RRF f | Rotation rechts durch C |
| 0x1D | RETI | PC ← Stack; GIE = 1 (Rückkehr aus ISR) |

**Pin-Belegung (Tang Nano 20K):** clk27=4, LED 15–20, Taster 88/87, uart=69,
uartrx=70, can=72, canrx=71, SPI sck/mosi/miso/cs=73/74/75/76,
I²C scl/sda=77/79, pwm=80, SD cs/mosi/sck/miso=81/82/83/84.

---

## 14. PIC16-Peripherie im Detail

**Register-Übersicht:**

| Adr. | Name | Beschreibung |
|---|---|---|
| 0x10 | GPIO_OUT | 6 LEDs (schreiben) / Rücklesen |
| 0x11 | GPIO_IN | 2 Taster (gedrückt = 1) |
| 0x12 | TMR | 16-Bit-Timer (schreiben = 0 setzen) |
| 0x13 | UART_TX | Byte senden (8N1) |
| 0x14 | UART_ST | Bit0 = Sender busy |
| 0x15 | UART_RX | empfangenes Byte |
| 0x16 | UART_RST | Bit0 = neues Byte da (schreiben löscht) |
| 0x17 | INTCON | Bit0=GIE, Bit1=T0IE, Bit7=T0IF |
| 0x18 | CAN_ID | 11-Bit-Sende-ID |
| 0x19 | CAN_DLC | Datenlänge 0–8 |
| 0x1A–0x1D | CAN_D0–D3 | je 2 Datenbytes |
| 0x1E | CAN_CTRL | schreiben 1 = senden; lesen = busy |
| 0x20 | CAN_RSTAT | Bit0 = neues Frame, Bit1 = CRC ok (schreiben löscht) |
| 0x21 | CAN_RID | empfangene ID |
| 0x22 | CAN_RDLC | empfangene DLC |
| 0x23–0x26 | CAN_RD0–RD3 | empfangene Datenbytes |
| 0x28 | SPI_DATA | schreiben = senden/Transfer; lesen = empfangen |
| 0x29 | SPI_ST | Bit0 = busy |
| 0x2A | SPI_CS | Bit0 → Chip-Select-Pin |
| 0x30 | I2C_ADDR | 7-Bit-Slave-Adresse |
| 0x31 | I2C_DATA | schreiben = zu sendendes Byte; lesen = empfangen |
| 0x32 | I2C_CMD | Bit0 = schreiben, Bit1 = lesen |
| 0x33 | I2C_ST | Bit0 = busy, Bit1 = ackerr |
| 0x34 | PWM_DUTY | Tastgrad 0–255 (Frequenz = Takt/256) |
| 0x35 | IRQ_PER | Timer-Interrupt-Periode (= IRQ_PER×256 Takte; 0 = aus) |
| 0x36 | SD_CTRL | schreiben Bit0=init,1=lesen,2=schreiben; lesen busy/ready/error |
| 0x37/0x38 | SD_BLKL/H | Blocknummer (32 bit) |
| 0x39 | SD_DATA | Pufferbyte (Zeiger auto-inkrement) |
| 0x3A | SD_IDX | Pufferzeiger setzen |

**UART (seriell, 8N1):** Senden über UART_TX/UART_ST; Empfangen über `uart_rx`
am Pin 70 mit UART_RX/UART_RST.

**SPI-Master (Mode 0, MSB zuerst):** 8-Bit-Transfer, CS per SPI_CS.

**I²C-Master:** byte-orientiert, ein Kommando = START + Adresse + 1 Byte + STOP
(schreiben) bzw. + NACK (lesen). SDA ist Open-Drain.

**PWM:** 8-Bit, Tastgrad über PWM_DUTY.

**Interrupts:** Timer-Interrupt. Beim Interrupt wird der Rücksprung auf den
Stack gelegt, nach **ISR_VECTOR (Adresse 1)** gesprungen, GIE automatisch
gelöscht; `RETI` kehrt zurück und setzt GIE. **Programm-Layout:** `GOTO main`
auf Adresse 0, die ISR ab Adresse 1 (mit `RETI` am Ende), danach das
Hauptprogramm.

**CAN 2.0A:** Standard-Datenframe (SOF, 11-Bit-ID, RTR/IDE/r0, DLC, Daten,
**CRC-15** Poly 0x4599, Bit-Stuffing, CRC-Delimiter, ACK, EOF). Sender **und**
Empfänger (De-Stuffing, CRC-Prüfung). Für einen realen Bus ist extern ein
CAN-Transceiver nötig (`can`/`canrx` = TX/RX-Leitungen).

---

## 15. UART-Bootloader

Lädt Programme in den PIC16 **ohne Neusynthese/Flashen**. Der Programmspeicher
ist ein RAM (per `$readmemh` mit einem Standardprogramm vorbelegt).

**Ablauf:**
1. Einmalig den PIC16-Bitstream flashen (enthält den Bootloader).
2. Im Tab „MCU16“ das Programm **Assemblieren**.
3. **Taster 0** am Board gedrückt halten → Bootloader-Modus (LED5 leuchtet,
   CPU im Reset).
4. Gerät (USB-UART) wählen und **„⬆ Upload (UART)“** klicken.
5. Taster loslassen – das neue Programm läuft sofort.

**Protokoll (115200 Baud, Pin 70):** Sync `0xA5 0x5A`, dann **256 Programmwörter
à 4 Byte, MSB zuerst** (1024 Byte). Danach startet die CPU neu.

---

## 16. PIC-Debugger

Instruktions-Simulator für den PIC16 (Tab „PIC-Debugger“), **ganz ohne Board**.
Bildet die Semantik von `pic16.v` nach (16-Bit-W/ALU, Z/C-Flags, Stack,
Timer-Interrupt; Status-Peripherie als „bereit“ stubbed).

- **⟲ Laden/Reset** – lädt den Assembler aus „MCU16“.
- **⏭ Schritt** – ein Befehl (bzw. Interrupt-Annahme).
- **▶ Laufen / ⏸ Pause** – läuft bis Breakpoint oder HALT.
- **Breakpoint** – Klick auf die Zeilennummer.
- Live-Anzeige: PC, W, Z/C, Stackpointer, Timer, GIE/T0IE/T0IF, Datenspeicher
  (0–15), LEDs; **Taster umschaltbar**. Die aktuelle Quellzeile ist
  hervorgehoben.

---

## 17. SD-Karte

Hardware-**Blockcontroller im SPI-Modus** (`sd_spi.v`), nutzbar vom **PIC16**
und vom **RISC-V-SoC**.

- **Init:** CMD0/CMD8/ACMD41/CMD58 (SDHC/SDv2, Blockadressierung).
- **Block lesen** (CMD17) / **schreiben** (CMD24), interner 512-Byte-Puffer.
- **Pins (Tang Nano 20K microSD):** SCK=83, MOSI=82, MISO=84, CS=81.
- **Verifikation:** Block-Roundtrip gegen ein SD-Kartenmodell (512/512 Byte
  korrekt). Der reale Kartentest braucht eine eingesteckte microSD.
- **Grenzen:** geht von SDHC aus (ältere SDSC-Karten bräuchten CMD16); kein
  Dateisystem im Controller (FAT als C-Treiber auf dem RISC-V ist geplant).

---

## 18. Seriell-Monitor

Tab „Seriell-Monitor“: Gerät (`/dev/ttyUSBx`/`ttyACMx`) und Baudrate wählen,
**Verbinden**. Zeigt die UART-Ausgabe des Boards (intern `stty` + `cat`, ohne
native Abhängigkeiten). Pin 69 ist die FPGA-Sendeleitung zur On-Board-USB-Brücke.

### Datenspeicher (seriell)

Unter dem Monitor überträgt das Plugin **„Datenspeicher (seriell)“** eine Datei
vom PC über die serielle Schnittstelle. Ablauf: Ziel wählen, Datei wählen,
Firmware/Emulator starten, **Senden**. Die IDE trennt den Monitor, wartet
(optional) auf das Bereit-Byte `0x06` vom Board und schickt dann den Rahmen.
Zwei Ziele:

- **Emulator-RAM:** `0x7E` + 2-Byte-Länge (LE) + Daten in den virtuellen Speicher
  des emulierten Rechners (CPC/Apple II laden so ihr Programm/ROM). Fertige
  Beispielprogramme zum Hochladen liegen in `examples/` (siehe `examples/README.md`).
- **SD-Karte:** `0x7E` + Namenslänge + Name (8.3) + 4-Byte-Länge (LE) + Daten;
  das Board (Firmware **„Seriell → SD-Karte“**) legt die Datei per FAT ab und
  antwortet mit `0x06` (ok) / `0x15` (Fehler).

Ist der Emulator schon im Lade-Warten, kann „auf Bereit-Byte warten“ abgeschaltet
werden (dann sendet die IDE sofort). Details zu den Emulatoren, zum HDMI-Grafik-
ausgang und zur PS/2-Maus siehe `RETRO.md`.

### Tastatur in den Emulatoren

Alle vier emulierten Rechner (ZX80, C64, CPC, Apple II) nehmen die **PS/2-Tastatur**
entgegen – jeweils über die **echte Tastatur-Schnittstelle der Originalmaschine**
(ZX80/ZX81-Matrix, C64-CIA1, CPC-PSG/PPI, Apple-II-`$C000`), sodass eingespielte
Original-ROMs ohne Änderung funktionieren. Die eingebauten Demos zeigen das
Getippte sofort auf dem Bild. Verdrahtung wie bei der Maus (CLK/DATA + 3,3 V +
GND); auf `soc_hdmi` an Pin 71/72, auf `soc_gfx` liegt die Tastatur an Pin 73/74.
Details siehe `RETRO.md`.

### SoC-Typ (HDMI/Grafik aus der IDE bauen)

Im Tab „RISC-V“ bestimmt die gewählte Firmware automatisch den **SoC-Typ**:
*Generisch* (LED/UART/SD, RAM einstellbar), *HDMI-Text* (Terminal/ZX80/C64) oder
*HDMI-Grafik* (CPC/Apple II/Maus). „SoC bauen“ bündelt dann die passenden Module,
Pins und Init-Daten – Emulatoren, Maus und HDMI lassen sich so direkt bauen und
flashen.

---

## 19. Projektstruktur

```
src/
  main/      Electron-Hauptprozess
    main.js        Fenster, IPC-Handler, Konfiguration
    preload.js     contextBridge-API (window.api)
    toolchain.js   Werkzeug-Aufrufe (build, analyze, simulate, flash, upload, seriell)
  cores/
    picorv32.v     RISC-V-Core (ISC, YosysHQ)
    pic8.v         8-Bit-PIC-MCU
    pic16.v        16-Bit-PIC-MCU mit Peripherie + Bootloader
    can_tx.v       CAN-2.0A-Sender (CRC-15, Bit-Stuffing)
    can_rx.v       CAN-2.0A-Empfänger (De-Stuffing, CRC-Prüfung)
    uart_rx.v      UART-Empfänger (8N1)
    spi_master.v   SPI-Master (Mode 0)
    i2c_master.v   I²C-Master (Open-Drain)
    pwm.v          8-Bit-PWM
    sd_spi.v       SD-Blockcontroller (SPI)
    sd_model.v     SD-Kartenmodell (nur Simulation)
  renderer/  Oberfläche
    index.html, styles.css, app.js   UI & Verdrahtung
    editor.js       SVG-Schaltplan-Editor
    blocks.js       Baustein-Bibliothek + Board-Pins
    codegen.js      Schaltplan → Verilog + .cst + Testbench
    check.js        Design-Check
    waveform.js     VCD-Parser + Wellenform-Viewer
    pinout.js       grafische Pin-Übersicht
    macros.js       eigene Makros
    project.js      Schaltplan-Beispiele
    soc.js          RISC-V-SoC-Generator + Firmware
    pic8.js         PIC8-Assembler + Beispiele
    pic16.js        PIC16-Assembler + Beispiele
    pic16sim.js     PIC16-Instruktions-Simulator (Debugger)
  cores/sd_model.v  nur für die Simulation
assets/      App-Icon (SVG + make-icon.py)
install.sh / uninstall.sh   Desktop-Integration
```

---

## 20. Fehlerbehebung

- **Toolchain-Status rot:** Ordner über „Toolchain…“ setzen oder
  `source ~/oss-cad-suite/environment`. Für Sim werden `iverilog`/`vvp` benötigt.
- **`nextpnr-gowin` nicht gefunden:** richtig – Gowin läuft über
  `nextpnr-himbaechel` (ist eingebaut).
- **Board wird nicht erkannt:** USB prüfen (`openFPGALoader --detect`),
  udev-Regeln installieren. Der ESP32 auf `/dev/ttyACM0` ist nicht das FPGA – das
  Tang Nano 20K meldet sich über FTDI (ft2232).
- **Flashen schlägt fehl:** nicht flashen, während der Seriell-Monitor dieselbe
  Schnittstelle offen hält.
- **SD/Peripherie „hängt“ in der Simulation:** SD ist langsam (DIV-Teiler);
  Sim-Zyklenzahl erhöhen. Im **PIC-Debugger** sind Status-Peripherien als
  „bereit“ modelliert, damit Warteschleifen terminieren.
- **Bootloader-Upload reagiert nicht:** Taster 0 während der Übertragung gedrückt
  halten; richtiges `/dev/ttyUSBx` wählen.

---

## 21. Grenzen & geplant

- **FAT** auf dem RISC-V ist umgesetzt (FAT16/FAT32, Wurzelverzeichnis, lesen +
  schreiben, gegen `mkfs.vfat`-Images verifiziert). Unterverzeichnisse, Löschen
  und FAT12 sind noch offen; der Lauf auf einer echten Karte ist Nutzersache.
- On-Chip-Debug (eingebetteter Logic-Analyzer wie Gowin GAO) ist mit der offenen
  Toolchain noch nicht integriert.
- CAN ohne Arbitrierung/Fehler-Frames (Sender + Empfänger, kein voller MAC).
- SD-Controller nur gegen ein Modell simuliert; realer Kartentest offen.
- **HDMI-Videoausgang:** funktioniert (`src/cores/hdmi.v` + `tmds_encoder.v`,
  640×480@60-Testbild über TMDS/OSER10/TLVDS, geprüft bis Bitstream). Siehe
  **RETRO.md**. Das ist die Video-Grundlage für einen Bildschirm-Rechner; ein
  Text-/Framebuffer-Modus ist noch zu ergänzen.
- **Retro-Computer (ZX81/C64):** ein ZX81-Integrationsgerüst liegt in
  `src/cores/zx81.v`, die Anleitung in **RETRO.md**. Es braucht einen externen
  Z80-Core (tv80) und einen eigenen ROM-Dump. Der C64 ist nur eingeordnet (zu
  groß für einen Neubau). ROMs sind geschützt und nicht enthalten.
