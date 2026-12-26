# S1 – Werkzeuge installieren & die NanoSipeed IDE

Teil VI ist die **praktische Schritt-für-Schritt-Anleitung zum Selbermachen**. Wir
beginnen ganz vorne: Was muss installiert sein, und wie bekommt man die NanoSipeed
IDE zum Laufen? Am Ende dieses Kapitels hast du eine einsatzbereite Umgebung.

## S1.1 Was du brauchst

| Was | Wofür | Woher |
|-----|-------|-------|
| **Tang Nano 20K** | die Hardware | Sipeed / Händler |
| **USB-C-Kabel** | Strom + Programmieren | – |
| **oss-cad-suite** | yosys, nextpnr, gowin_pack, openFPGALoader, iverilog | YosysHQ (GitHub-Releases) |
| **riscv-none-elf-gcc** | Firmware (bare-metal) | xPack / GitHub |
| **riscv64-linux-gnu-gcc** | Linux-Kernel | `apt install gcc-riscv64-linux-gnu` |
| **Node.js + Electron** | die NanoSipeed IDE | nodejs.org / `npm` |
| **Python 3 + pyserial** | Upload-Skripte | `pip install pyserial` |

## S1.2 Die FPGA-Toolchain: oss-cad-suite

Alles, was aus Verilog einen Bitstream macht, steckt in einem einzigen Paket:
```bash
# herunterladen (passende Version von github.com/YosysHQ/oss-cad-suite-build)
tar xf oss-cad-suite-linux-x64-*.tgz -C $HOME
# in jeder Shell verfügbar machen:
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```
🔧 **Test:**
```bash
yosys --version && nextpnr-himbaechel --version && openFPGALoader --version
```

## S1.3 Die RISC-V-Compiler

**Bare-Metal** (Firmware, SBI, MicroPython – ohne Betriebssystem):
```bash
# xPack-Toolchain entpacken (github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack)
tar xf xpack-riscv-none-elf-gcc-*.tar.gz -C $HOME
# liegt dann z. B. unter ~/oss-cad-suite/bin/riscv-none-elf-gcc (oder eigener Pfad)
riscv-none-elf-gcc --version
```
**Linux-gerichtet** (nur für den Kernel-Bau nötig, siehe [S5](S5-linux-selbst-bauen.md)):
```bash
sudo apt install gcc-riscv64-linux-gnu
```

## S1.4 Das Board anschließen und erkennen

USB-C anstecken. Zwei serielle Geräte sollten erscheinen:
```bash
ls /dev/ttyUSB*         # ttyUSB0 = JTAG (Flashen), ttyUSB1 = UART (Konsole)
openFPGALoader --detect # sollte "Gowin GW2A(R)-18(C)" melden
```
Erscheint nichts: Rechte prüfen (Gruppe `plugdev`/`dialout`) oder udev-Regeln von
Sipeed installieren.

## S1.5 Die NanoSipeed IDE installieren

Die IDE ist eine **Electron-App** (plattformübergreifend). Im Projektverzeichnis:
```bash
npm install          # Abhängigkeiten holen
npm start            # IDE starten (electron .)
```
Die IDE findet die oss-cad-suite und die RISC-V-Compiler automatisch über den
`PATH` (bzw. fragt nach dem Pfad). Ein Klick auf „Toolchain erkennen" prüft, ob
alles gefunden wird.

## S1.6 Was die IDE kann (Überblick)

```mermaid
graph LR
  A["Projekt wählen:<br/>SoC-Variante /<br/>Firmware / Blöcke"] --> B["▶ Simulieren<br/>(iverilog + Waves)"]
  A --> C["Build<br/>(yosys→nextpnr→pack)"]
  C --> D["⚡ Flash (SRAM)<br/>flüchtig"]
  C --> E["⬇ In Flash<br/>dauerhaft"]
```

Die IDE vereint:
- **Editor** für Firmware (C/Assembler) und einen **Block-Editor** (grafisch),
- **SoC-Baukasten**: fertige System-Varianten (Mini-Kernel, HDMI-Terminal, Retro-
  Emulatoren …) und den **eigenen RISC-V**,
- **Simulator/Debugger** mit Wellenform-Anzeige,
- **Build** (Bitstream) und **Flash** (SRAM/SPI-Flash) per Knopfdruck,
- einen **Board-/Pinout**-Tab, der die Pin-Zuordnung zeigt,
- Targets auch jenseits von RISC-V (PIC8/PIC16-Mikrocontroller).

Details zur Bedienung in [S2](S2-ide-bedienen.md).

## S1.7 Alles auch „von Hand" (ohne IDE)

Die IDE ist bequem, aber nichts geht ohne sie: Jeder Schritt lässt sich auch pur
auf der Kommandozeile machen – genau das zeigen die Skripte des Projekts
(`build_board.sh`, `sim_m5.sh`, `build-kernel.sh` …). Dieses Buch beschreibt beide
Wege, damit du verstehst, *was* die IDE unter der Haube tut.

## S1.8 Zusammenfassung

- Du brauchst: **oss-cad-suite** (FPGA-Flow), **riscv-none-elf-gcc** (Firmware),
  optional **riscv64-linux-gnu-gcc** (Kernel), **Node/Electron** (IDE), **pyserial**.
- `PATH` auf die oss-cad-suite setzen, Board über USB-C anschließen → **ttyUSB0
  (JTAG)** / **ttyUSB1 (Konsole)**.
- Die IDE mit `npm install && npm start` starten; sie bündelt Editor, SoC-Baukasten,
  Simulator, Build und Flash.
- Alles geht auch **von Hand** auf der Kommandozeile (die Projekt-Skripte zeigen es).

---

*Weiter mit [S2 – Die NanoSipeed IDE bedienen](S2-ide-bedienen.md).*
