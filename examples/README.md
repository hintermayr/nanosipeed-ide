# Beispielprogramme für die emulierten Rechner

Kleine, fertige Maschinencode-Programme, die du auf die emulierten Rechner
(ZX80, C64, CPC, Apple II) **hochlädst und laufen siehst** – ganz ohne
PS/2-Tastatur. Jedes schreibt einen Text in den Bildspeicher des emulierten
Rechners; das Ergebnis erscheint am HDMI-Bild (unter dem Start-Banner).

Alle Programme sind **host-seitig im jeweiligen Emulator verifiziert** (geladen,
ausgeführt, Bildinhalt geprüft).

## So lädst du ein Programm hoch

1. Passenden Emulator-Bitstream aufs Board bringen (z. B. aus `demos/` flashen
   oder in der IDE „SoC bauen" → „Flash").
2. In der IDE: Plugin **„Datenspeicher (seriell)"** (Seriell-/Monitor-Tab):
   - **Ziel:** „Emulator-RAM"
   - **Datei:** die passende `.bin` (siehe Tabelle)
   - **Senden**
3. Der Emulator meldet beim Start `0x06` („bereit"), lädt das Programm und führt
   es **statt des eingebauten Demos** aus (UART-Meldung „geladen").

> Tipp: Läuft der Emulator schon und wartet (Banner steht), dann die IDE-Option
> „auf Bereit-Byte warten" aktiviert lassen – die IDE sendet, sobald das Board
> `0x06` schickt (kurz nach dem Hochlauf / Reset).

## Enthaltene Programme

| Datei | CPU | Rechner | Lädt nach | Zeigt |
|-------|-----|---------|-----------|-------|
| `zx80_cpc_hallo.bin` | Z80 | ZX80 **und** CPC | 0x0000 | „HALLO VOM Z80 PROGRAMM" |
| `z80_anim.bin` | Z80 | ZX80 **und** CPC | 0x0000 | **animiert:** ein „*" wandert über die Zeile |
| `c64_hallo.bin` | 6502 | C64 | 0xE000 | „HALLO VOM 6502 C64" |
| `apple2_hallo.bin` | 6502 | Apple II | 0xE000 | „HALLO VOM APPLE II 6502" |

Zu jedem `.bin` gibt es eine `.asm.txt` mit kommentiertem Listing (Adresse,
Bytes, Assembler) – zum Nachlesen und als Vorlage für eigene Programme. Die
`.bin` ist maßgeblich; die `.asm.txt` beschreibt sie.

## Eigene Programme schreiben

- **Z80 (ZX80/CPC):** Programm ab `0x0000`, Bildspeicher ab `0x4000` (ASCII-Bytes,
  Großbuchstaben/Ziffern). ZX80 zeigt die erste Zeile; CPC rendert als 40×-Raster.
- **6502 (C64/Apple II):** Programm ab `0xE000` (Reset-Vektor → `0xE000`),
  Bildspeicher ab `0x0400`. **C64** erwartet **Screen-Codes** (A–Z = 1…26,
  Ziffern/Space wie ASCII); **Apple II** erwartet **ASCII**.
- Keine Endlosschleife mit `HALT`/Selbst-`JMP` schadet – die Firmware rendert
  fortlaufend weiter, das Programm darf also einfach stehen bleiben.

Die Emulatoren sind vereinfacht (eigene CPU-Kerne, nicht jeder Opcode/kein
Timing, keine Original-Chips, C64 nur 8 KiB RAM). Kleine eigene Programme laufen
gut; vollständige Original-ROMs nicht unbedingt.
