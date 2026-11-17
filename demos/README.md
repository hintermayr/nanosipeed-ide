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
