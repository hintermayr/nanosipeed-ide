# S4 – Vom Kern zum Bitstream aufs Board

Die Simulation ist grün – jetzt soll der eigene RISC-V auf **echter Hardware**
laufen. Dieses Kapitel führt vom Verilog zum blinkenden/sprechenden Board.

## S4.1 Der erste Hardware-Beweis: der Kern ohne SDRAM

Am einfachsten startet man mit dem SoC **ohne** externen SDRAM (CPU + BRAM + UART +
LEDs):
```bash
./build_board.sh
# yosys → nextpnr → gowin_pack → soc_core_board.fs
openFPGALoader -b tangnano20k soc_core_board.fs      # ins SRAM (flüchtig)
picocom -b 115200 /dev/ttyUSB1                        # Konsole öffnen
```
**Erwartung:** Beim Reset erscheint ein Banner über UART, die LEDs zeigen ein
Lauflicht, und getippte Zeichen werden eingerahmt zurückgeschickt (`[A]`). Damit
läuft dein selbst gebauter Prozessor auf Silizium.

## S4.2 Was der Build genau tut

```mermaid
graph LR
  F["board_boot.c"] -->|gcc+objcopy+bin2hex| H["firmware.hex (ins BRAM)"]
  S["soc_core_board.v + *.v"] -->|yosys| J[Netzliste]
  C["soc_core_board.cst"] --> N
  J --> N[nextpnr-himbaechel]
  N --> P[platziert]
  P --> G[gowin_pack]
  H --> G
  G --> FS["soc_core_board.fs"]
```
Die Firmware landet im **Boot-BRAM**, die Logik wird synthetisiert, platziert und
gepackt. Am Ende steht `*.fs` – der Bitstream.

## S4.3 Auslastung und Timing lesen

`nextpnr` meldet z. B.:
```
   LUT4: 5758/20736 (27%)   BSRAM: 8/46   fmax: 36 MHz (bei 27 MHz Zieltakt)
```
- **Auslastung** < 100 % → es passt.
- **fmax ≥ Zieltakt** (27 MHz) → das Timing ist erfüllt.

⚠️ **Falle:** Ein BRAM, falsch beschrieben, wird zu LUT-RAM und sprengt die
Auslastung (149 %). Lösung: eigener Always-Block mit bedingungslosem Leseport
([Kapitel 14](14-soc-top.md)).

## S4.4 Den SDRAM dazunehmen

Für die vollen 8 MB (nötig für Linux/MicroPython):
```bash
./build_sdram_board.sh                                # soc_sdram_board.fs
openFPGALoader -b tangnano20k soc_sdram_board.fs
picocom -b 115200 /dev/ttyUSB1
```
**Erwartung:** Ein Selbsttest schreibt Muster über das SDRAM und meldet
„SDRAM OK: alle Muster korrekt zurückgelesen".

⚠️ **Fallen (real):**
- rPLL-**VCO** muss 500–1250 MHz sein (`ODIV_SEL` passend, [Kapitel 13](13-sdram.md)).
- nextpnr **nicht** mit `--vopt ioreg_in_iob` (sonst SDRAM-Reads = 0).
- Die SDRAM-Pins stehen **nicht** in der `.cst` (magisch).

## S4.5 SRAM vs. SPI-Flash

| Methode | Befehl | Eigenschaft |
|---------|--------|-------------|
| **SRAM** | `openFPGALoader -b tangnano20k x.fs` | flüchtig, schnell, zum Testen |
| **SPI-Flash** | `openFPGALoader -b tangnano20k -f x.fs` | dauerhaft, bleibt nach Neustart |

In der IDE entsprechen das die Knöpfe **⚡ Flash (SRAM)** und **⬇ In Flash**.

## S4.6 Eigene Pins zuordnen (.cst)

Willst du eigene Peripherie (CAN, SPI, I2S …) herausführen, ergänzt du die
Constraints:
```
IO_LOC "can_tx_pin" 25;
IO_PORT "can_tx_pin" IO_TYPE=LVCMOS33;
```
Pin-Nummern findest du im **Board/Pinout**-Tab der IDE bzw. im Sipeed-Schaltplan.
Jede Zeile **mit Semikolon** abschließen ([Kapitel 4](04-toolchain.md)).

## S4.7 Fehlersuche am Board

Auf dem Board siehst du nur die UART. Methoden:
- **LEDs** als Statusanzeige nutzen (ein LED-Register setzen an markanten Stellen).
- **UART-Ausgaben** einstreuen (`printf`-artig).
- Eine **Diagnose-Firmware** bauen, die gezielt Werte ausgibt (wie wir es beim
  Linux-Boot mit der SBI-Sonde taten, [Kapitel 21](21-debugging-ausblick.md)).

## S4.8 Zusammenfassung

- Erst den **Kern ohne SDRAM** bauen/flashen (`build_board.sh`) → Banner, LEDs,
  UART-Echo = Prozessor läuft auf Silizium.
- Dann **mit SDRAM** (`build_sdram_board.sh`) → „SDRAM OK".
- **Auslastung < 100 %** und **fmax ≥ Takt** prüfen.
- **SRAM** (flüchtig) zum Testen, **SPI-Flash** (`-f`) dauerhaft.
- Eigene Pins über die **`.cst`** zuordnen (Semikolon!).
- Fehlersuche über **LEDs + UART + Diagnose-Firmware**.

---

*Weiter mit [S5 – Linux komplett selbst bauen und booten](S5-linux-selbst-bauen.md).*
