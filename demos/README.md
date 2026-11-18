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
