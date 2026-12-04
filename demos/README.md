# Demo-Bitstreams (Tang Nano 20K)

Fertige Bitstreams zum direkten Flashen mit `openFPGALoader`.

## `soc_gfx_maustast.fs` — PS/2-Maus + Tastatur über HDMI

RISC-V-Grafik-SoC (`soc_gfx`) mit der Firmware **„PS/2-Maus + Tastatur →
HDMI-Grafik"**. Auf dem HDMI-Bildschirm (640×480, dunkler Hintergrund):

- **Maus** bewegt einen weißen **Hardware-Mauszeiger** (8×8-Pfeil); die **linke
  Taste** stempelt einen gelben Block.
- **Tastatur**: getippte Zeichen erscheinen über einen eigenen 8×8-Font direkt
  auf dem Bild (40×24 Zeichen) und werden zusätzlich über UART (Pin 69, 115200)
  ausgegeben. Enter = neue Zeile, Backspace löscht.
- Läuft mit **Maus und Tastatur**, **nur Tastatur** oder **nur Maus** – fehlt
  die Maus, meldet die Firmware „Nur Tastatur" (nach ~0,5 s Timeout) und läuft
  weiter.

### Verdrahtung (PS/2, Open-Drain, 5 V)

| Gerät    | CLK    | DATA   | VCC | GND |
|----------|--------|--------|-----|-----|
| Maus     | Pin 71 | Pin 72 | 5 V | GND |
| Tastatur | Pin 73 | Pin 74 | 5 V | GND |

HDMI am Board-HDMI-Anschluss. Ohne angeschlossene Geräte zeigt der Demo den
Mauszeiger auf dunklem Hintergrund.

### Flashen

```bash
# flüchtig ins SRAM (bis zum Ausschalten):
openFPGALoader -b tangnano20k demos/soc_gfx_maustast.fs

# dauerhaft ins SPI-Flash:
openFPGALoader -b tangnano20k -f demos/soc_gfx_maustast.fs
```

Oder in der IDE: Firmware „PS/2-Maus + Tastatur → HDMI-Grafik" wählen →
„SoC bauen" → „Flash (SRAM)".

Erzeugt mit der offenen Toolchain (yosys → nextpnr-himbaechel → gowin_pack).
Auslastung: 4016 LUT4 (19 %), 32 BSRAM (69 %), ~93 MHz.

## `soc_hdmi_c64_tastatur.fs` — C64-Emulator mit PS/2-Tastatur über HDMI

RISC-V-Text-SoC (`soc_hdmi`) mit der Firmware **„C64-6502-Emulator → HDMI"**.
Der emulierte 6502 liest die **PS/2-Tastatur** über die eingebaute Firmware und
schreibt die getippten Zeichen in den C64-Bildspeicher ($0400); sie erscheinen
oben links auf dem HDMI-Textbild (640×480, hellblau). Ohne Programm aus dem
Datenspeicher läuft das eingebaute Tipp-Demo – einfach lostippen.

Die Tastatur spricht den Emulator über die **echte C64-Schnittstelle** an
(CIA1-Matrix `$DC00`/`$DC01`) plus einen Komfort-ASCII-Port (`$DF00`, vom Demo
genutzt). Nur Großbuchstaben, Ziffern, Leertaste, Enter und Punkt sind gemappt.

### Verdrahtung (PS/2-Tastatur, Open-Drain, 5 V)

| Gerät    | CLK    | DATA   | VCC | GND |
|----------|--------|--------|-----|-----|
| Tastatur | Pin 71 | Pin 72 | 5 V | GND |

HDMI am Board-HDMI-Anschluss.

### Flashen

```bash
# flüchtig ins SRAM:
openFPGALoader -b tangnano20k demos/soc_hdmi_c64_tastatur.fs
# dauerhaft ins SPI-Flash:
openFPGALoader -b tangnano20k -f demos/soc_hdmi_c64_tastatur.fs
```

Oder in der IDE: Firmware „C64-6502-Emulator → HDMI" wählen → „SoC bauen" →
„Flash (SRAM)". Auslastung: 2883 LUT4 (13 %), 23 BSRAM (50 %), ~88 MHz.
Der PS/2→Firmware→Emulator-Pfad ist in der SoC-Simulation verifiziert (ein
getipptes 'X' erscheint im Zeichen-RAM); auf echter PS/2-Hardware noch ungetestet.

## `soc_hdmi_zx80_tastatur.fs` — ZX80 (Z80) mit PS/2-Tastatur über HDMI

RISC-V-Text-SoC (`soc_hdmi`) mit der Firmware **„ZX80-Z80-Emulator → HDMI"**.
Der emulierte Z80 liest die **PS/2-Tastatur** (Pin 71/72) über die echte
ZX80/ZX81-Tastaturmatrix (`IN A,(0xFE)`, Zeilenauswahl A8..A15) und zeigt die
getippten Zeichen im HDMI-Textbild. Beim Start erscheint ein Banner mit
Bedien-Prompt – auch ohne Tastatur sofort sichtbar.

### Verdrahtung (PS/2-Tastatur, Open-Drain, 5 V)

| Gerät    | CLK    | DATA   | VCC | GND |
|----------|--------|--------|-----|-----|
| Tastatur | Pin 71 | Pin 72 | 5 V | GND |

### Flashen

```bash
openFPGALoader -b tangnano20k demos/soc_hdmi_zx80_tastatur.fs       # SRAM, flüchtig
openFPGALoader -b tangnano20k -f demos/soc_hdmi_zx80_tastatur.fs    # SPI-Flash, dauerhaft
```

Auslastung: 2883 LUT4 (13 %), 23 BSRAM (50 %), ~88 MHz. Banner-/Tastatur-Pfad
in Sim+Host verifiziert; auf echter PS/2-Hardware noch ungetestet.

## `soc_gfx_cpc_tastatur.fs` — CPC 6128 (Z80) mit PS/2-Tastatur über HDMI

RISC-V-Grafik-SoC (`soc_gfx`) mit der Firmware **„CPC 6128 (Z80) → HDMI-Grafik"**.
Der emulierte Z80 liest die **PS/2-Tastatur** (hier an **Pin 73/74**, da der
Grafik-SoC die Maus an 71/72 hat) und zeigt die getippten Zeichen über den
eingebauten 8×8-Font im Grafik-Framebuffer. Beim Start erscheint ein Banner mit
Bedien-Prompt – auch ohne Tastatur sofort sichtbar.

Die Tastatur spricht den Emulator über den **echten CPC-Weg** an (PSG-Register 14
über PPI-Port C) plus einen Komfort-ASCII-Port (`IN A,(0x1F)`, vom Demo genutzt).

### Verdrahtung (PS/2-Tastatur, Open-Drain, 5 V)

| Gerät    | CLK    | DATA   | VCC | GND |
|----------|--------|--------|-----|-----|
| Tastatur | Pin 73 | Pin 74 | 5 V | GND |

### Flashen

```bash
openFPGALoader -b tangnano20k demos/soc_gfx_cpc_tastatur.fs       # SRAM, flüchtig
openFPGALoader -b tangnano20k -f demos/soc_gfx_cpc_tastatur.fs    # SPI-Flash, dauerhaft
```

Auslastung: 3997 LUT4 (19 %), 32 BSRAM (69 %), ~75 MHz. Banner-/Tastatur-Pfad
in Sim+Host verifiziert; auf echter PS/2-Hardware noch ungetestet.

## `soc_gfx_apple2_tastatur.fs` — Apple II (6502) mit PS/2-Tastatur über HDMI

RISC-V-Grafik-SoC (`soc_gfx`) mit der Firmware **„Apple II (6502) → HDMI-Grafik"**.
Der emulierte 6502 liest die **PS/2-Tastatur** (Pin 73/74) über die echte
Apple-II-Schnittstelle (`$C000` Daten+Strobe, `$C010` Strobe löschen) und zeigt
die getippten Zeichen über den 8×8-Font im Framebuffer. Beim Start erscheint ein
Banner mit Bedien-Prompt – auch ohne Tastatur sofort sichtbar.

### Verdrahtung (PS/2-Tastatur, Open-Drain, 5 V)

| Gerät    | CLK    | DATA   | VCC | GND |
|----------|--------|--------|-----|-----|
| Tastatur | Pin 73 | Pin 74 | 5 V | GND |

### Flashen

```bash
openFPGALoader -b tangnano20k demos/soc_gfx_apple2_tastatur.fs       # SRAM, flüchtig
openFPGALoader -b tangnano20k -f demos/soc_gfx_apple2_tastatur.fs    # SPI-Flash, dauerhaft
```

Auslastung: 3997 LUT4 (19 %), 32 BSRAM (69 %), ~75 MHz. Banner-/Tastatur-Pfad
in Sim+Host verifiziert; auf echter PS/2-Hardware noch ungetestet.

## `soc_hdmi_bitcoin_miner.fs` — Bitcoin-Miner (SHA-256d) mit HDMI-Anzeige

Reines **Hardware-Demo** (kein RISC-V, kein Emulator): ein eigener
**SHA-256d-Miner** rechnet `SHA256(SHA256(Blockheader))` und sucht die Nonce mit
den meisten führenden Nullen. Der 80-Byte-Header ist der kanonische Bitcoin-Block
**#125552**; die Suche läuft ab Nonce 0. Auf dem HDMI-Textbild (640×480, grün)
erscheinen live:

- **NONCE** – aktuell geprüfte Nonce
- **HASHES** – Anzahl berechneter Doppel-Hashes (hex)
- **BEST ZEROS** – bestes Ergebnis (führende Null-Bits der Anzeige) + zugehörige Nonce
- **HASH** – zuletzt berechneter Hash (Anfang … Ende)
- **TREFFER!** – sobald 24 niederwertige Null-Bits erreicht sind (≈ alle paar Minuten)

Eigener Code (`sha256.v` + `sha256d_miner.v` + `miner_hdmi.v`), gegen echte
Bitcoin-Testvektoren verifiziert: SHA-256(„abc") und der komplette Doppel-Hash
von Block #125552 (Nonce-Wort `0x42a14695`, 64 Null-Bits) stimmen bit-genau.
**Hinweis:** reines Lehr-/Demozweck – der Tang Nano 20K schafft nur ~200 000
Hashes/s und ist gegen echte ASIC-Miner (≈10¹⁴ H/s) chancenlos.

### Flashen

```bash
openFPGALoader -b tangnano20k demos/soc_hdmi_bitcoin_miner.fs       # SRAM, flüchtig
openFPGALoader -b tangnano20k -f demos/soc_hdmi_bitcoin_miner.fs    # SPI-Flash, dauerhaft
```

HDMI am Board-HDMI-Anschluss; keine weitere Verdrahtung nötig. Auslastung:
4159 LUT4 (20 %), 2832 DFF (18 %), 4 BSRAM (8 %), Miner-Takt bis ~85 MHz
(läuft mit 27 MHz). SHA-256-Kern + Miner in iverilog gegen Block #125552 verifiziert.

## Eigener RISC-V-Kern auf dem Board (`riscv_core_board.fs`)

Der **komplett selbst geschriebene** RISC-V (RV32IMA + Zicsr + M/S/U + Sv32-MMU,
Linux-fähige ISA) als lauffähiger SoC auf dem Tang Nano 20K: eigene CPU
(`rv32ima_mmu_core`) + Boot-BRAM + UART-Konsole + CLINT + PLIC + GPIO/LEDs.
Quelle und Build: [`../linux-baukasten/04-eigener-mmu-kern/`](../linux-baukasten/04-eigener-mmu-kern/)
(`build_board.sh`, `soc_core_board.v`).

- **UART** 115200 8N1 (ttyUSB1): Banner beim Start, tippt man etwas, echot der Kern
  es eingerahmt zurück (`[A]`) – beweist den RX-Pfad.
- **LEDs**: der CLINT-Maschinen-Timer-Interrupt treibt ein Lauflicht (~4 Hz).

Auslastung: **LUT4 5758/20736 (27 %), BSRAM 8/46 (17 %), DFF 1557 (10 %)**,
fmax 36,5 MHz (läuft mit 27 MHz). Fabric in iverilog verifiziert (`tb_board.v`).
Dies ist die Hardware-Basis für den Linux-Boot (Milestone M9); der externe
8-MB-SDRAM (32-Bit-Die) folgt als nächster Schritt.

### Flashen

```bash
openFPGALoader -b tangnano20k demos/riscv_core_board.fs       # SRAM, flüchtig
openFPGALoader -b tangnano20k -f demos/riscv_core_board.fs    # SPI-Flash, dauerhaft
```

UART danach z. B. mit `picocom -b 115200 /dev/ttyUSB1` ansehen.

## Eigener RISC-V + eigener 8-MB-SDRAM (`riscv_sdram_board.fs`)

Erweitert `riscv_core_board` um den **selbst geschriebenen 32-Bit-SDRAM-Controller**
(`sdram32.v`) am eingebetteten GW2AR-Die (64 Mbit, 2M×32). Damit hat der eigene
RISC-V-Kern seinen vollen **8-MB-Hauptspeicher** – die Basis für Linux.
Quelle/Build: [`../linux-baukasten/04-eigener-mmu-kern/`](../linux-baukasten/04-eigener-mmu-kern/)
(`build_sdram_board.sh`, `soc_sdram_board.v`).

- **rPLL** erzeugt den 27-MHz-Systemtakt und einen 180°-phasenverschobenen
  SDRAM-Takt. SDRAM-Pins sind „magisch" (keine Constraints nötig).
- **Boot-Firmware** `board_sdram.c` testet den SDRAM (Muster über Bänke/Zeilen)
  und meldet das Ergebnis über **UART** (ttyUSB1, 115200): `SDRAM OK …` bzw.
  `SDRAM FEHLER …`, danach Heartbeat `...`. LED0 = PLL-Lock.

Auslastung: LUT4 5986/20736 (28 %), BSRAM 8/46, rPLL 1/2, fmax 38 MHz (läuft mit
27 MHz). **Am Board bestätigt:** UART meldet „SDRAM OK: alle Muster korrekt
zurueckgelesen" – der eigene Kern + eigene 32-Bit-SDRAM-Controller + rPLL laufen
auf echtem Silizium (CAS-Latenz 2 und 180°-`O_sdram_clk`-Phase stimmen).

```bash
openFPGALoader -b tangnano20k demos/riscv_sdram_board.fs       # SRAM
openFPGALoader -b tangnano20k -f demos/riscv_sdram_board.fs    # SPI-Flash
```
