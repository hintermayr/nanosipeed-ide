# Retro-Computer auf dem Tang Nano 20K (ZX81 / C64)

Dieses Dokument beschreibt den Stand und die **Integration** von Retro-Rechnern.
Wichtig vorab, ehrlich:

- Ein **lauffähiger ZX81 oder C64** besteht aus einem vollständigen CPU-Kern,
  den **Original-ROMs** und einer **Video-Ausgabe** – das ist jeweils ein großes
  Projekt. Hier liegt ein **Gerüst** für den ZX81 bereit; der C64 ist nur grob
  eingeordnet.
- **ROMs sind nicht enthalten.** Das ZX81-ROM und die C64-ROMs (KERNAL/BASIC)
  sind urheberrechtlich geschützt. Du musst deine **eigenen Dumps** beisteuern.
- Der **Z80-/6502-Core ist nicht enthalten.** Es wird ein vorhandener
  Open-Source-Kern eingebunden (du fügst die Dateien hinzu).

---

## ZX81 (`src/cores/zx81.v`)

Ein Gerüst mit:
- **Z80-Einbindung** über die Instanz `tv80s` (Projekt **tv80**, BSD-Lizenz).
- **ROM** 8 KiB (0x0000–0x3FFF, gespiegelt) aus `zx81rom.hex`.
- **RAM** 16 KiB (0x4000–0x7FFF).
- **Tastatur** stark vereinfacht über die zwei Board-Taster (Platzhalter).
- **Video** nur als Sync-Platzhalter (noch keine echte ULA-Bilderzeugung).

### Integration – Schritt für Schritt
1. **Z80-Core hinzufügen.** Die tv80-Dateien (`tv80_core.v`, `tv80_alu.v`,
   `tv80_mcode.v`, `tv80_reg.v`, `tv80s.v`) aus dem tv80-Projekt besorgen und in
   `src/cores/` legen. Der Core nutzt den Portnamen `do`, daher mit
   **Verilog-2001** kompilieren (`iverilog -g2001`, bei yosys `read_verilog`
   ohne `-sv`).
2. **ROM beisteuern.** Deinen eigenen 8-KiB-ZX81-ROM-Dump als `zx81rom.hex`
   (ein Byte je Zeile, hex) neben `zx81.v` legen (wird per `$readmemh` geladen
   und in den Bitstream eingebacken).
3. **Bauen** (Kommandozeile, Beispiel):
   ```bash
   yosys -p "read_verilog src/cores/zx81.v src/cores/tv80*.v; synth_gowin -top zx81 -json zx81.json"
   nextpnr-himbaechel --json zx81.json --write zx81_pnr.json \
     --device "GW2AR-LV18QN88C8/I7" --vopt family=GW2A-18C --vopt cst=zx81.cst
   gowin_pack -d GW2A-18C -o zx81.fs zx81_pnr.json
   openFPGALoader -b tangnano20k zx81.fs
   ```

### Noch zu tun (für einen echten ZX81)
- **ULA / Bilderzeugung:** Der ZX81 erzeugt das Bild CPU-getrieben. Die ULA muss
  während der Bildzeilen den Z80-Bus beobachten, das Zeichen-ROM (im 8K-ROM ab
  0x1E00) ansprechen und Pixel + HSYNC/NMI erzeugen. Das ist der aufwändigste
  Teil und im Gerüst nur als Sync-Platzhalter angelegt.
- **Video-Ausgang:** Der Tang Nano 20K gibt über **HDMI** aus – es fehlt ein
  HDMI-/DVI-Encoder (TMDS). Alternativ VGA über GPIO-Pins mit Widerstands-DAC.
- **Tastatur:** echte 8×5-Matrix (z. B. über GPIO-Pins oder USB-HID).
- **NMI-Generator / Slow-Fast-Mode** für korrektes Timing.

---

## Virtueller Datenspeicher für die Emulatoren (seriell + SD)

Die Emulatoren können ihr Programm/ROM aus einem **virtuellen Datenspeicher**
laden – so spielst du echte ROMs ein, ohne neu zu kompilieren. Zwei Wege:

- **Seriell (USB-UART):** Protokoll – das Gerät sendet `0x06` („bereit"), dann
  sendet der Host `0x7E` (Sync) + **2-Byte-Länge (LE)** + die Bytes. Die Firmware
  lädt sie in den ROM-Bereich. Funktionen: `stor_load_serial`/`stor_save_serial`.
- **SD-Karte (FAT):** lädt/speichert eine Datei über das FAT-Dateisystem
  (`stor_load_sd(name,...)`/`stor_save_sd`), nutzt den SD-Blockcontroller.

Umgesetzt in der **CPC-Firmware** (`soc_gfx`): beim Start lädt sie das
Z80-Programm erst seriell, dann von SD (`CPC.ROM`), sonst das eingebaute Demo.
Der Z80-ROM-Bereich (`z80rombuf`) ist dafür beschreibbar. **Ebenso der Apple II:**
der 6502-Kern (M6502_C) wurde auf einen beschreibbaren ROM-Puffer `m6502rombuf`
(0xE000, 8 KiB) umgebaut; `fwApple2` lädt erst seriell, dann von SD (`APPLE2.ROM`),
sonst Demo. C64 nutzt denselben Puffer (eigenes Programm). So laden **beide
Grafik-Emulatoren** (CPC/Z80 und Apple II/6502) ihr Programm aus dem Datenspeicher.
**Auch die Text-Emulatoren** ZX80 (Z80) und C64 (6502) auf `soc_hdmi` laden jetzt
**seriell** (soc_hdmi hat keinen SD-Slot): Bereit-Byte 0x06 → `0x7E` + Länge +
Bytes in den jeweiligen ROM-Puffer (`z80rombuf` bzw. `m6502rombuf`); kommt nichts
(Timeout), läuft das eingebaute Demo. Damit laden **alle vier emulierten Rechner**
(ZX80, C64, CPC, Apple II) ihr Programm aus dem Datenspeicher. Verifiziert: ein über die serielle Schnittstelle geladenes
Z80-Programm läuft im Emulator und zeichnet aufs HDMI (Framebuffer = gesendetes
Muster, nicht das Demo). Der Grafik-SoC hat dafür zusätzlich den SD-Controller
(Pins 81–84); Vollbau 3718 LUT4, 32 BSRAM.

**IDE-Plugin „Datenspeicher (seriell)"** (Seriell-Monitor-Tab): Datei wählen
(`.bin/.rom/.prg/.z80/.com/.dat`), Ziel wählen, „Senden" – die IDE trennt den
Monitor, wartet (optional) auf das Bereit-Byte 0x06 und schickt dann den Rahmen.
Zwei Ziele:
- **Emulator-RAM:** `0x7E` + 2-Byte-Länge (LE) + Daten in den virtuellen
  Emulatorspeicher (CPC/Apple II). Keine Rückmeldung.
- **SD-Karte:** `0x7E` + 1-Byte-Namenslänge + Name (8.3) + 4-Byte-Länge (LE) +
  Daten; das Board antwortet mit 0x06 (ok) / 0x15 (Fehler).

Umgesetzt in `storageUpload({mode})` (`src/main/toolchain.js`, IPC
`storage:upload`/`storage:pickFile`), UI im Seriell-Tab (`index.html`/`app.js`).

### Seriell → SD-Karte (Firmware `ser2sd`)

Die Firmware **„Seriell → SD-Karte"** (`fwSer2Sd` in `soc.js`, SoC = generisches
`soc_top` mit SD) empfängt Dateien vom PC und legt sie per FAT auf der SD-Karte
ab: Bereit-Byte 0x06 → Rahmen (Sync + Name + 4-Byte-Länge + Daten, max. 16 KiB)
→ `fat_create`/`fat_write` → Status 0x06/0x15. Läuft in einer Schleife (mehrere
Dateien nacheinander). Dafür hat der generische SoC jetzt einen **UART-Empfänger**
(`uart_rx.v`, memory-mapped 0x02000014, Status-Bit1 = Byte da; Pin 70). RAM auf
≥ 12288 Wörter (48 KiB) stellen. **Verifiziert:** SoC+UART-RX synthetisiert+P&R
(3834 LUT4, 24 BSRAM, 117 MHz); serieller Empfangspfad end-to-end im SoC-Sim
(Rahmen TEST.BIN → Firmware echot `Empfangen: TEST.BIN len=0004 d0=DE`); der
FAT-Schreibpfad ist bereits host-verifiziert (gegen echte mkfs.vfat-Images).

---

## PS/2-Tastatur / -Maus (`src/cores/ps2_rx.v` / `ps2_host.v`)

Eingabe über **PS/2** (als realistischer Ersatz für USB – der Tang Nano 20K hat
keinen USB-Host). `ps2_rx.v` empfängt den PS/2-Rahmen (Start, 8 Datenbits
LSB-first, ungerade Parität, Stopp; Abtastung an der fallenden PS/2-Taktflanke)
und liefert das Byte + `valid`. Für Tastatur UND Maus (beide senden PS/2-Frames).

- **Verdrahtung:** PS/2-**CLK → Pin 71**, **DATA → Pin 72**, dazu **3,3 V** und
  **GND** zum Gerät (z. B. über einen USB↔PS/2-Adapter oder eine PS/2-Buchse).
  Interne Pull-Ups sind gesetzt.
- **Terminal:** Das RISC-V-Terminal (`soc_hdmi`, Firmware `terminal`) liest die
  Tastatur, setzt Scancodes (Satz 2) per Tabelle auf ASCII um und zeigt sie auf
  dem HDMI-Bildschirm (Groß­buchstaben-Font). Memory-mapped unter `0x02000018`
  (Bit8 = Scancode vorhanden, [7:0] = Scancode; Lesen leert).
- Verifiziert: Scancode-Dekodierung (0x1C/0xF0-Break), End-to-End im SoC
  (Taste 'H' erscheint auf dem Bildschirm), **auf dem Board geflasht**.
- **Maus (fertig):** über den bidirektionalen `ps2_host.v` (Senden + Empfangen).
  Im Grafik-SoC `soc_gfx` integriert: memory-mapped Maus-RX 0x02000018 (bit8=da,
  [7:0]=Byte) + Maus-TX 0x0200001C (schreiben=senden, bit0=busy). Die Firmware
  **„PS/2-Maus → HDMI-Grafik"** (`fwMaus` in `soc.js`) initialisiert die Maus
  (Reset 0xFF → 0xFA/0xAA/0x00, Enable 0xF4 → 0xFA), dekodiert die 3-Byte-
  Bewegungspakete (Vorzeichen-Bits, dx/dy) und steuert einen **Hardware-Mauszeiger**.
- **Hardware-Mauszeiger** in `gfx_gen.v`: weißer 8×8-Pfeil (eigene Form), per
  `cur_en`/`cur_x`/`cur_y` eingeblendet, memory-mapped 0x02000030/34/38. Linke
  Maustaste stempelt einen gelben Block in den Framebuffer; Tasten liegen auf den
  LEDs. Verdrahtung wie Tastatur (CLK→71, DATA→72, 3,3 V, GND).
- **Verifiziert:** Mauszeiger-Overlay isoliert (cur_en=1 → 140 weiße Pixel =
  8×8-Pfeil 2× skaliert, cur_en=0 → 0, Gegenprobe); PS/2-Maus end-to-end im
  SoC-Sim mit Gerätemodell (Init-Handshake + Bewegungspakete → Zeiger bewegt sich);
  `soc_gfx` mit Maus synthetisiert+P&R (3960 LUT4, 32 BSRAM, ~88 MHz).

### Maus UND Tastatur gleichzeitig (`fwMausTastatur`)

Der Grafik-SoC hat **beide** PS/2-Geräte gleichzeitig: die **Maus** am
bidirektionalen `ps2_host` (Pins 71/72), die **Tastatur** an einem eigenen
`ps2_rx` (Pins **73/74**, memory-mapped 0x02000040). Die Firmware
**„PS/2-Maus + Tastatur → HDMI-Grafik"** bewegt mit der Maus den Hardware-Zeiger
und schreibt getippte Zeichen über einen **eigenen 8×8-Font** direkt in den
Framebuffer (byteausgerichtet, ohne Read-Modify-Write) plus UART-Echo; die linke
Maustaste stempelt weiter einen Block. **Verifiziert:** simultan im SoC-Sim
(Maus bewegt den Zeiger *und* Taste 'A' wird empfangen+angezeigt); `soc_gfx` mit
Maus+Tastatur synthetisiert+P&R (4016 LUT4, 32 BSRAM, ~93 MHz).

> Sim-Hinweis: `fb_fill` (16000 Framebuffer-Schreibzugriffe beim Start) dauert in
> der Simulation ~288k Takte; eine Testbench muss darauf warten (z. B. bis sich
> der Zeiger bewegt), bevor sie Tastatur-/Maus-Ereignisse einspeist.

---

## Tastatureingabe IN die Emulatoren (ZX80 / C64 / CPC / Apple II)

Die PS/2-Tastatur geht nicht nur an die Firmware, sondern **in die emulierte
CPU**: jeder Rechner liest sie über die **authentische Tastatur-Hardware seiner
Originalmaschine**, damit später eingespielte Original-ROMs ohne Patch
funktionieren. Zusätzlich gibt es einen **Komfort-ASCII-Port** für die
eingebauten Tipp-Demos. Dafür laufen die Emulatoren jetzt **durchgehend**
(Tastatur abfragen → CPU-Scheibe ausführen → Bild aktualisieren) statt einmalig
durchzulaufen und einzufrieren.

Gemeinsame Schicht `kbdLayer(addr)` in `soc.js`: liest den PS/2-Scancode-Port
der SoC-Variante (`soc_hdmi` 0x02000018, `soc_gfx` 0x02000040), erzeugt
Make-/Break-Ereignisse (behandelt die Präfixe `F0` Break und `E0` Extended) und
führt eine Scancode→ASCII-Tabelle (Satz 2, Großbuchstaben). Der Z80-Kern
(`Z80_C`) ruft echte `z80_in`/`z80_out` auf (`IN A,(n)` mit A auf A8..A15,
`ED`-`IN/OUT r,(C)`); der 6502-Kern (`M6502_C`) hat IO-Hooks `mach_rd`/`mach_wr`.

| Rechner | Authentische Tastatur-Schnittstelle | Komfort-Port (Demo) |
|---------|-------------------------------------|---------------------|
| **ZX80** (Z80) | ZX80/ZX81-Matrix: `IN A,(0xFE)`, Halbzeilen-Auswahl über A8..A15, Bit=0 gedrückt | `IN A,(0x1F)` → ASCII |
| **C64** (6502) | CIA1-Matrix: `$DC00` Zeilenauswahl (aktiv-low) / `$DC01` Spalten lesen (0=gedrückt) | `$DF00` → ASCII |
| **CPC** (Z80) | PSG-Register 14 über PPI-Port-C (Zeilenauswahl Bits 0–3, PSG-Steuerung Bits 6/7) | `IN A,(0x1F)` → ASCII |
| **Apple II** (6502) | `$C000` (Bit7 = Taste bereit + 7-Bit-ASCII), `$C010` (Strobe löschen) | – (`$C000` ist schon ASCII) |

Die eingebauten Demos sind kleine CPU-Programme, die den Komfort-Port lesen und
die getippten Zeichen in den Bildspeicher schreiben – auf den Text-SoCs (ZX80,
C64) direkt, auf den Grafik-SoCs (CPC, Apple II) über den gemeinsamen 8×8-Font
(`GFXFONT_C`, `draw_char`). So erscheint Getipptes sofort auf dem Bild. Nur
Großbuchstaben, Ziffern, Leertaste, Enter und Punkt sind gemappt (Shift,
Cursor- und Sondertasten sind bewusst minimal gehalten).

**Build (zwei wichtige Korrekturen, von der RTL-Sim aufgedeckt):**
- `start.S` **nullt jetzt den `.bss`** vor `main()` (`_sbss`/`_ebss` aus dem
  Linker-Script). `firmware.hex` deckt nur die geladenen Abschnitte ab – ohne
  dieses Nullen wären uninitialisierte C-Globals (hier der Tastaturzustand
  `kb_brk`/`ascii_last`) undefiniert; ein Make-Code wurde dann fälschlich als
  Break gewertet. (Die Firmwares nullen ihre Arrays weiterhin explizit, wo ein
  anderer Startwert als 0 gebraucht wird, z. B. Matrix = 0xFF.)
- Übersetzung mit `-ffunction-sections -fdata-sections -Wl,--gc-sections`
  (ungenutzte Laufzeithelfer wie `__udivsi3` fallen weg); zusätzlich nutzt der
  C64 nur **8 KiB** Arbeitsspeicher (Makro `M6502_RAM`), damit auf dem 32-KiB-
  `soc_hdmi` neben Code+Daten genügend **Stack** bleibt – sonst lief der
  Emulator-Aufrufkeller in den Tastaturzustand. Der Apple II auf dem 48-KiB-
  `soc_gfx` behält 16 KiB.

**Verifiziert:** Host-Unit-Tests aller vier Tastaturpfade (Echo-Demo tippt
sichtbar `HI 42` / `APPLE` / `VATER` / `CPC`, und die authentische Matrix-/
Port-Semantik ist geprüft – z. B. C64 „H" auf Zeile 3/Spalte 5, Apple-II-Strobe
nach `$C010`); RISC-V-Build aller 14 Firmwares passt in den jeweiligen SoC-RAM.
C64 zusätzlich auf **RTL-Ebene** (SoC-Sim `soc_hdmi` mit `ps2_rx`): ein per
PS/2 getipptes 'X' erscheint über CPU-Emulator im Zeichen-RAM. Noch keine
PS/2-Tastatur-Hardware beim Nutzer → nur Sim/Host, nicht auf dem Board getestet.

---

## HDMI-GRAFIKausgang (`src/cores/gfx_gen.v` + `gfx_hdmi.v` / `soc_gfx.v`)

Bitmap-Framebuffer über HDMI: **320×200, 4 Farben** (2 Bit/Pixel, 4 Pixel/Byte),
2× auf 640×400 skaliert (oben/unten Rand), eigene 4-Farben-Palette. Lineares
Layout (addr = y·80 + x/4). `gfx_hdmi.v` zeigt ein Testbild (`fb.hex`); `soc_gfx.v`
ist der RISC-V-SoC mit memory-mapped Framebuffer (0x03000000), auf dem die
CPU-Emulatoren zeichnen. Verifiziert: 4 Pixel → 4 Palettenfarben, Synthese+P&R+
Bitstream (gfx_hdmi 351 LUT4 / soc_gfx 2754 LUT4, 24 BSRAM).

### CPC 6128 und Apple II (CPU-Emulatoren → Grafik)

Gleiches Prinzip wie ZX80/C64, aber mit **Grafikausgabe** (`soc_gfx`):
- **CPC 6128 (`fwCpc`):** der **Z80-Emulator** führt ein eigenes Programm aus,
  das Mode-1-Pixelbytes in den Bildspeicher (0x4000) schreibt → Framebuffer →
  HDMI. Verifiziert: Framebuffer = 0xE4-Muster.
- **Apple II (`fwApple2`):** der **6502-Emulator** zeichnet ein Muster nach 0x2000
  (HiRes-Basis) → Framebuffer → HDMI. Verifiziert: Framebuffer = 0xB4-Muster.
- ROMs (CPC OS/BASIC, Apple-II-Monitor/Applesoft) sind geschützt und **nicht
  enthalten** – ersetze `z80rom[]`/`m6502rom[]` durch deine Dumps. Volle Treue
  (CRTC/Gate-Array bzw. Apple-Video, Banking, Timing) ist weiterer Aufwand.

---

## HDMI-Videoausgang (`src/cores/hdmi.v` + `tmds_encoder.v`)

Funktionierender HDMI/DVI-Ausgang über die **offene Toolchain** – die Grundlage
für den Bildschirm eines Retro-Rechners.

- **Auflösung:** 640×480@60 (negative Syncs). Testbild: Farbverlauf.
- **Takte:** `rPLL` erzeugt aus 27 MHz den 5×-Serialtakt **126 MHz**
  (×14/3: IDIV_SEL=2, FBDIV_SEL=13, ODIV_SEL=8), `CLKDIV` ÷5 → **25,2 MHz**
  Pixeltakt.
- **Kodierung:** `tmds_encoder.v` – DVI-1.0-8b/10b (DC-ausgeglichen, geprüft:
  korrekte Steuercodes, Disparität auf ±8 beschränkt). Blau-Kanal trägt
  HSYNC/VSYNC.
- **Serialisierung:** Gowin **OSER10** (10:1) → **TLVDS_OBUF** (echte
  differenzielle Pins). Alle Primitive werden von apicula/nextpnr-himbaechel
  unterstützt.
- **Pins (Tang Nano 20K, True-LVDS-Paare):** clk 33/34, data0 35/36,
  data1 37/38, data2 39/40 (p/n).

**Bauen:**
```bash
yosys -p "read_verilog src/cores/hdmi.v src/cores/tmds_encoder.v; synth_gowin -top hdmi -json hdmi.json"
nextpnr-himbaechel --json hdmi.json --write hdmi_pnr.json \
  --device "GW2AR-LV18QN88C8/I7" --vopt family=GW2A-18C --vopt cst=hdmi.cst
gowin_pack -d GW2A-18C -o hdmi.fs hdmi_pnr.json
openFPGALoader -b tangnano20k hdmi.fs
```
Mit diesem CST (`hdmi.cst`):
```
IO_LOC "clk27" 4;
IO_PORT "clk27" IO_TYPE=LVCMOS33;
IO_LOC "tmds_clk_p" 33,34;
IO_LOC "tmds_d0_p" 35,36;
IO_LOC "tmds_d1_p" 37,38;
IO_LOC "tmds_d2_p" 39,40;
IO_LOC "led[0]" 15; IO_LOC "led[1]" 16; IO_LOC "led[2]" 17;
IO_LOC "led[3]" 18; IO_LOC "led[4]" 19; IO_LOC "led[5]" 20;
```
Status-LED5 = PLL eingerastet.

### HDMI-Textmodus (`src/cores/text_hdmi.v` + `text_gen.v`)

Baut auf dem HDMI-Ausgang einen **Textmodus** auf – die Grundlage für einen
Bildschirm-Rechner.

- **80×60 Zeichen** auf 640×480, 8×8-Font, **16 Farben** (Farb-RAM je Zelle:
  Bit[3:0]=Vordergrund, Bit[7:4]=Hintergrund; eigene 16-Farben-Palette).
  Standard grün auf schwarz; per Farb-RAM änderbar.
- `text_gen.v`: Zeichen-RAM (`screen.hex`, 80×60) + Font-ROM (`font.hex`,
  256×8) → Pixel (2-stufige Pipeline). Enthält einen **Schreibport** für den
  Zeichen-RAM, damit später eine CPU den Bildschirm beschreiben kann.
- **Eigene 8×8-Schrift** (`assets/make-font.py` erzeugt `font.hex` –
  Großbuchstaben, Ziffern, Satzzeichen; keine fremde Schrift).
- `make-font.py`/Demo-`screen.hex` sind frei austauschbar.
- Verifiziert: Textrendering pixelgenau in der Simulation (Glyphe deckt sich mit
  dem Font); Synthese + P&R + Bitstream erfolgreich (227 LUT4, 3 BSRAM,
  Pixeltakt-fmax ~125 MHz).

**Bauen:** wie beim Testbild, aber
`read_verilog src/cores/text_hdmi.v src/cores/text_gen.v src/cores/tmds_encoder.v src/cores/oser10x.v`,
`-top text_hdmi`, und `font.hex` + `screen.hex` müssen im Build-Ordner liegen.

**Nächster Schritt für einen Rechner:** eine CPU (z. B. der ZX81-Z80 oder ein
eigener Core) schreibt über den Zeichen-RAM-Schreibport auf den Bildschirm.

### RISC-V-Terminal mit HDMI (`src/cores/soc_hdmi.v`)

Ein **vollständiger kleiner Rechner mit Bildschirm**: PicoRV32 + RAM +
memory-mapped Video-RAM (Textmodus über HDMI) + UART. Die Firmware ist ein
**serielles Terminal** – über UART getippte Zeichen erscheinen auf dem
HDMI-Bildschirm (mit Cursor, Zeilenumbruch, Scrollen) und werden als Echo
zurückgesendet.

- `soc_hdmi_core.v`: CPU + Bus + Peripherie, **ohne Gowin-Primitive** → voll
  simulierbar. Speicherkarte: `0x02000000` LED, `0x02000008/0C` UART TX/Status
  (Bit1 = RX-Byte da), `0x02000014` UART RX, `0x03000000..` Video-RAM (byteweise).
- `soc_hdmi.v`: Top mit Takterzeugung + TMDS-Ausgabe.
- Firmware „HDMI-Terminal (UART → Bildschirm)" im RISC-V-Tab.
- **Zeichen-RAM ist zweitaktig** (BSRAM): CPU schreibt auf 27 MHz, Anzeige liest
  auf 25,2 MHz.
- Verifiziert: End-to-End-Simulation – „HI" per UART getippt erscheint nach dem
  Prompt auf dem gerenderten Bildschirm; Synthese + P&R + Bitstream erfolgreich
  (2880 LUT4, 20 BSRAM, CPU 108 MHz / Pixel 142 MHz).

**Bauen:**
```bash
yosys -p "read_verilog src/cores/soc_hdmi.v src/cores/soc_hdmi_core.v src/cores/picorv32.v src/cores/text_gen.v src/cores/tmds_encoder.v src/cores/oser10x.v src/cores/uart_tx.v src/cores/uart_rx.v; synth_gowin -top soc_hdmi -json sh.json"
# nextpnr/gowin_pack wie üblich, cst = src/cores/soc_hdmi.cst
# firmware.hex (Firmware „terminal" bauen), font.hex, screen.hex im Build-Ordner
```
Danach HDMI-Monitor anschließen und im Seriell-Monitor (115200) tippen.

---

## Emulatoren auf dem RISC-V (ZX80 / C64) → HDMI

Statt eines Hardware-CPU-Kerns laufen **CPU-Emulatoren als RISC-V-Firmware**, die
ihr Bild in den HDMI-Video-RAM legen (Firmwares im RISC-V-Tab). Die CPU-Befehls-
sätze sind offen; die Emulatoren sind **eigene Implementierungen**. Die
Original-**ROMs sind nicht enthalten** (geschützt) – es läuft jeweils ein eigenes
Testprogramm; ersetze `z80rom[]` bzw. `c64prog[]`/Reset-Vektor durch deine Dumps.

- **ZX80 (Z80):** `fwZx80` in `soc.js` – eigener Z80-Emulator (Haupt-/CB-/ED-/
  IX-IY-Teil, ALU mit Flags, Sprünge, Stack). Testprogramm schreibt eine Meldung
  in den Bildspeicher (0x4000) → HDMI. Verifiziert: „Z80-EMULATOR AUF HDMI"
  erscheint auf dem gerenderten Bildschirm.
- **C64 (6502/6510):** `fwC64` in `soc.js` – eigener 6502-Emulator (voller
  dokumentierter Befehlssatz, alle Adressierungsarten, Flags). Testprogramm
  schreibt **C64-Screen-Codes** nach 0x0400; eine Screen-Code→Font-Umsetzung
  bringt sie aufs HDMI, in C64-typischem Hellblau (Farb-RAM 0x03010000).
  Verifiziert: „C64-EMULATOR AUF HDMI" in Farbe.

Der 6502-Kern wurde zusätzlich **isoliert auf dem Host** geprüft (Reset-Vektor,
Programmausführung, Bildspeicher-Inhalt).

**Für die echten Maschinen fehlt:** die Original-ROMs (deine Dumps), volle
Opcode-/Timing-Treue und die Bildchips (ZX80-ULA bzw. C64-VIC-II, Farbe,
Sprites). Die Emulator-Engines + der HDMI-Weg stehen; das ist die Grundlage.

---

## C64 – Hardware-Einordnung (nicht gescaffolded)

Ein C64 ist deutlich größer als ein ZX81:
- **6510-CPU** (6502 + I/O-Port),
- **VIC-II** (Farbvideo, Sprites, Raster-IRQs),
- **SID** (3-Stimmen-Soundchip),
- **2× CIA** (Timer, Tastatur, I/O),
- **KERNAL + BASIC + Zeichen-ROM** (geschützt, selbst beisteuern),
- Farb-Video über HDMI.

Realistisch bindet man dafür einen **vollständigen, erprobten Open-Source-C64-
Core** ein (es gibt FPGA-Portierungen) und stellt die eigenen ROM-Dumps bereit.
Ein von Grund auf neu gebauter, verifizierter C64 sprengt den Rahmen dieser IDE.
Empfehlung: zuerst den ZX81-Pfad (Z80 + Video) fertigstellen – die dabei
entstehende Video-/HDMI-Ausgabe ist auch die Grundlage für den C64.

---

## Rechtlicher Hinweis

ROM-Abbilder von ZX81 und C64 sind urheberrechtlich geschützt. Dieses Projekt
enthält **keine** ROMs und bildet sie nicht nach. Verwende nur Dumps, zu deren
Nutzung du berechtigt bist.
