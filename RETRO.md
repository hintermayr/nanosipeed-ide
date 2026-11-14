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

## C64 – Einordnung (nicht gescaffolded)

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
