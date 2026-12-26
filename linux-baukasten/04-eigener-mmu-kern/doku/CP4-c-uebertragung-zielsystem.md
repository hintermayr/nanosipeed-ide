# CP4 — Übertragung zum Zielsystem: von der Firmware aufs Silizium

Dies ist der **vierte und letzte** Teil der C-Anleitung. Die Firmware ist geschrieben
([CP1](CP1-c-hardwarenah-grundlagen.md)), gebaut ([CP2](CP2-c-compilieren-toolchain.md))
und in der Simulation geprüft ([CP3](CP3-c-debuggen.md)). Jetzt soll sie auf **echter
Hardware** laufen — dem Tang Nano 20K mit dem selbst gebauten RISC-V.

Das Besondere unseres Aufbaus: Die Firmware ist **kein separates Programm**, das man ins
laufende System lädt. Sie wird **Teil des FPGA-Bitstreams** — in das Boot-BRAM
eingebacken. Dieser Teil zeigt die ganze Kette `firmware.hex → Bitstream → Board`, die
beiden Flash-Ziele (flüchtig vs. dauerhaft), die UART-Konsole und — für große Images —
den Weg über UART und SD-Karte. Die Grundlagen stehen in
[S4](S4-bitstream-board.md) und [S11](S11-flash-brennen.md); hier geht es um den
**praktischen Vollzug** aus Sicht des C-Programmierers. Alle Befehle sind echt
(`build_board.sh`, `build_sd_board.sh`).

## CP4.1 Der Kernunterschied: Firmware steckt im Bitstream

Auf dem PC lädt ein Betriebssystem ein Programm. Hier gibt es das nicht — der Reset-Vektor
des Kerns ist `0x0`, und dort liegt das **Boot-BRAM**. Die Firmware muss also schon
*beim Konfigurieren des FPGA* im BRAM stehen. Der Weg dahin:

```mermaid
flowchart LR
    C["app.c — dein C"]
    HEX["firmware.hex — Hex-Worte"]
    BRAM["ins BRAM — Verilog readmemh"]
    FS["Bitstream .fs — Logik PLUS Firmware"]
    HW["Board — RISC-V startet bei 0x0"]
    C -->|gcc objcopy bin2hex| HEX
    HEX --> BRAM
    BRAM -->|yosys nextpnr gowin_pack| FS
    FS -->|openFPGALoader| HW
```

Die entscheidende Stelle: Der Verilog-Code des SoC lädt die `firmware.hex` beim
Synthetisieren in das Block-RAM — per `$readmemh`:

```verilog
reg [31:0] bram [0:4095];                  // 16 KiB Boot-BRAM = 4096 Worte
initial $readmemh("firmware.hex", bram);   // Firmware VORLADEN
```

`gowin_pack` legt diesen vorgeladenen BRAM-Inhalt mit in den Bitstream. **Deshalb
enthält der fertige `.fs` deine Firmware schon** — es gibt kein separates „Firmware
hochladen". Flashst du den Bitstream, kommt die Firmware mit (siehe
[S11.2](S11-flash-brennen.md)).

## CP4.2 Die Firmware ins Hex-Format: `bin2hex.py` und `$readmemh`

Der Übergang von der ELF zur `firmware.hex` wurde in
[CP2.8](CP2-c-compilieren-toolchain.md) gebaut. Hier noch einmal, warum das Format genau
so aussieht, wie es `$readmemh` braucht:

```bash
"$TC/riscv-none-elf-objcopy" -O binary app.elf app.bin   # ELF -> rohe Bytes
python3 -I "$MK/bin2hex.py" app.bin firmware.hex          # Bytes -> Hex-Worte
```

`bin2hex.py` setzt je **vier Bytes little-endian** (CP1.7) zu einem 32-Bit-Wort zusammen
und schreibt **ein Wort je Zeile**:

```python
w = data[i] | (data[i+1] << 8) | (data[i+2] << 16) | (data[i+3] << 24)
words.append('%08x' % w)        # z. B. "00008137"
```

Ergebnis ist eine Textdatei wie:

```text
00008137
0000a103
0040a023
...
```

Genau dieses „ein Hex-Wort pro Zeile" ist das Format, das Verilogs
`$readmemh("firmware.hex", bram)` erwartet — **Wort 0 landet in `bram[0]`** (Adresse
`0x0`), Wort 1 in `bram[1]` (Adresse `0x4`), usw. Darum beginnt die Ausführung nach dem
Reset mit dem allerersten Wort deiner Firmware — dem `_start` aus `start_main.S`.

⚠️ **Größenfalle.** Das Boot-BRAM von `soc_core_board` fasst **16384 Byte** (4096 Worte).
`build_sd_board.sh` prüft es sogar explizit: `muss < 16384 fuer BRAM`. Passt die Firmware
nicht, hilft `-Os` (CP2.3) — oder der Weg über SDRAM/SD (CP4.8).

## CP4.3 Die ganze Übertragungskette als Bild

```mermaid
flowchart LR
    V["Verilog .v — SoC-Logik"]
    J["Netzliste .json"]
    CST[".cst — Pin-Zuordnung"]
    FW["firmware.hex — ins BRAM"]
    PNR["platziert — pnr.json"]
    FS["Bitstream .fs"]
    SRAM["FPGA-SRAM — fluechtig"]
    FLASH["SPI-Flash — dauerhaft"]
    V -->|yosys synth_gowin| J
    CST --> PNR
    J --> PNR
    FW --> FS
    PNR -->|gowin_pack| FS
    FS -->|openFPGALoader -b tangnano20k| SRAM
    FS -->|openFPGALoader -b tangnano20k -f| FLASH
```

Die drei FPGA-Schritte sind die klassische oss-cad-suite-Kette (ausführlich in
[Kapitel 4](04-toolchain.md) und [S4](S4-bitstream-board.md)); hier die festen Parameter
und Befehle aus `build_board.sh`:

```bash
TC="$HOME/oss-cad-suite/bin"
DEVICE="GW2AR-LV18QN88C8/I7"      # der Gowin-Chip auf dem Tang Nano 20K
FAMILY="GW2A-18C"                 # die Chip-Familie

# 1/3  Synthese (Verilog -> Netzliste)
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_core_board -json soc_core_board.json"

# 2/3  Place & Route (platzieren + verdrahten; liefert Auslastung + fmax)
"$TC/nextpnr-himbaechel" --json soc_core_board.json --write soc_core_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst

# 3/3  Bitstream packen (Logik + vorgeladenes BRAM -> .fs)
"$TC/gowin_pack" -d "$FAMILY" -o soc_core_board.fs soc_core_board_pnr.json
```

In der Praxis ruft man nicht die Einzelbefehle, sondern das fertige Skript:

```bash
cd linux-baukasten/04-eigener-mmu-kern
./build_board.sh      # baut firmware.hex UND soc_core_board.fs in einem Rutsch
```

## CP4.4 Flashen ins SRAM: flüchtig, zum Testen

`openFPGALoader` lädt den Bitstream ins FPGA. **Ohne** `-f` geht er direkt in die
flüchtigen Konfigurationszellen des FPGA (SRAM-basiert) — ideal zum Ausprobieren:

```bash
"$TC/openFPGALoader" -b tangnano20k soc_core_board.fs
```

- `-b tangnano20k` wählt das **Board** (sagt openFPGALoader, welches JTAG-Kabel/welcher
  Flash dranhängt). Den JTAG-Pfad (`ttyUSB0`) findet es von selbst.
- Der Bitstream ist **sofort** aktiv — nach Sekunden läuft dein RISC-V.
- **Nach dem Ausschalten ist er weg.** Beim nächsten Einschalten ist das FPGA wieder
  leer. Perfekt zum Entwickeln: beliebig oft überschreiben, nichts bleibt kleben.

**Erwartung** (Kern-Variante): Beim Reset erscheint das Banner über die UART, die LEDs
zeigen ein Lauflicht, getippte Zeichen kommen eingerahmt zurück (`[A]`). Dann läuft dein
selbst gebauter Prozessor auf Silizium.

## CP4.5 Flashen in den SPI-Flash: dauerhaft

Für einen echten „Einschalten und es läuft"-Computer brennt man denselben Bitstream mit
**`-f`** in den nichtflüchtigen SPI-Flash-Chip neben dem FPGA:

```bash
"$TC/openFPGALoader" -b tangnano20k -f soc_core_board.fs
```

| Ziel | Befehl | Nach Power-off |
|------|--------|----------------|
| **FPGA-SRAM** | `openFPGALoader -b tangnano20k x.fs` | **weg** (neu laden) |
| **SPI-Flash** | `openFPGALoader -b tangnano20k -f x.fs` | **bleibt** (FPGA lädt beim Einschalten von dort) |

Der **ganze Unterschied ist das `-f`**. Zwei Dinge sind dabei wichtig:

- **Es dauert länger**: openFPGALoader muss den Flash löschen, beschreiben und
  zurücklesen (verifizieren). Lass das Board in Ruhe, zieh nicht das Kabel.
- **Power-up-Reconfig nötig**: Direkt nach dem Brennen zeigt das FPGA oft noch die alte
  Konfiguration. Erst ein **Power-Cycle** (USB-C ab/an) oder **Reset-Taster** lädt
  wirklich aus dem Flash — und beweist, dass der Flash-Inhalt stimmt.

> **Faustregel:** Erst **ohne** `-f` testen, bis alles sitzt — **dann** einmal **mit**
> `-f` brennen. So brennst du nie eine halbfertige Version in den Flash. (Vollständig in
> [S11](S11-flash-brennen.md).)

## CP4.6 Die wichtigste Board-Regel: ttyUSB0 vs. ttyUSB1

Der Tang Nano 20K meldet sich am PC mit **zwei** seriellen Geräten. Sie zu verwechseln
ist die häufigste Stolperstelle:

| Gerät | Rolle | Wofür |
|-------|-------|-------|
| `/dev/ttyUSB0` | **JTAG** | Flashen — `openFPGALoader` spricht hierüber |
| `/dev/ttyUSB1` | **UART** @ 115200 | Konsole: Banner, Echo, Logs, REPL |

⚠️ **Die zentrale Regel.** Beide Geräte hängen am **selben FTDI/BL-Chip**. Hast du beim
Flashen ein Terminal (`picocom`/`screen`) auf `ttyUSB1` offen, kann das den
openFPGALoader **stören**. Darum:

> **Schließe `ttyUSB1` (die UART-Konsole), bevor du `openFPGALoader` startest.** Erst
> flashen, dann das Terminal wieder öffnen.

Prüfen, welche Geräte da sind:

```bash
ls /dev/ttyUSB*            # ttyUSB0 = JTAG, ttyUSB1 = UART
"$TC/openFPGALoader" --detect   # sollte den Gowin-Chip GW2A(R)-18 melden
```

Fehlen Rechte, liegt es meist an der Gruppe (`dialout`/`plugdev`, siehe
[S1](S1-werkzeuge-ide.md)).

## CP4.7 Die UART-Konsole: mitlesen und tippen

Die laufende Firmware redet über die UART (`ttyUSB1`, **115200 Baud, 8N1**). Zum Mitlesen
öffnet man ein Terminalprogramm:

```bash
picocom -b 115200 /dev/ttyUSB1     # leicht, beenden mit Strg-A Strg-Q
# oder:
screen /dev/ttyUSB1 115200          # beenden mit Strg-A k
```

Für **Automatisierung** (Daten senden/empfangen aus einem Skript) nimmt man `pyserial`.
So liest man das Banner mit und schickt ein Zeichen zurück — das die Echo-Firmware
eingerahmt zurückgibt:

```python
#!/usr/bin/env python3
import serial                                   # pip install pyserial
s = serial.Serial('/dev/ttyUSB1', 115200, timeout=1)
print(s.read(200).decode('latin1'), end='')     # Banner mitlesen
s.write(b'A')                                    # ein Byte senden
print(s.read(8).decode('latin1'))                # Firmware antwortet "[A]"
s.close()
```

💡 **Dieselbe UART ist Ein- und Ausgang.** Senden (`UART_TX`, 0x02000008) und Empfangen
(`UART_RX`, 0x02000014, Bit 1 von `UART_STAT` zeigt „Byte da") laufen über **eine**
Leitung. Deshalb kann derselbe Draht Log ausgeben *und* Kommandos/Daten entgegennehmen —
die Basis für den nächsten Abschnitt.

## CP4.8 Große Images: per UART oder SD laden statt ins BRAM

Kleine Firmware (Echo, SDRAM-Test, FAT-Demo) passt komplett ins 16-KiB-BRAM und steckt
damit im Bitstream — einmal `-f`, fertig. Ein **Linux-Kernel-Image** ist dafür aber
**viel zu groß**. Zwei Wege führen weiter.

**(a) Über die UART nachladen.** Man brennt nur eine kleine **Loader-Firmware** ins
BRAM, die den eigentlichen Payload beim Start über die UART in den SDRAM
(`0x80000000`, 8 MB) holt und hineinspringt. Der Loader (`boot_linux.c`) druckt beim Boot
einmal `SENDKERNEL`, dann schickt der Host ein einfaches Längen-vorangestelltes
Protokoll:

```text
[ksize u32 LE][dsize u32 LE][kernel-bytes][dtb-bytes]
```

also die Länge des Kernel-Images, die Länge des Device-Tree-Blobs und danach beide
Dateien roh (alle Längen **little-endian**, CP1.7). Ausgelöst wird es vom Host:

```bash
./build_boot_linux.sh                              # Loader-Firmware bauen
"$TC/openFPGALoader" -b tangnano20k -f boot_linux.fs
# Board neu starten -> es meldet sich und wartet auf den Kernel:
python3 linux/upload-linux.py                      # Kernel + DTB über ttyUSB1 @115200
```

Eine solche **Protokoll-Idee** kannst du für eigene Payloads nachbauen: erst die Länge
senden (damit der Empfänger weiß, wie viel kommt), dann die Bytes. Der Loader liest Byte
für Byte über `UART_RX`, setzt die vier Längen-Bytes mit `le32()` (CP1.7) zusammen und
schreibt den Rest wortweise in den SDRAM (CP1.4).

**(b) Von SD-Karte / FAT32 laden.** Noch größer oder PC-unabhängig: Der Payload liegt als
Datei auf einer **FAT32-SD-Karte**, und die Firmware liest ihn über den SD-Controller
(`soc_sd_board`, gebaut mit `build_sd_board.sh`). Das ist der Weg für ein wirklich
autonomes System — das Board braucht dann keinen PC mehr. Der FAT32-Zugriff (Sektor
lesen, Verzeichnis parsen, Cluster-Kette folgen) ist in `fat32_demo.c` umgesetzt; die
Register liegen wie gewohnt memory-mapped, und ein 512-Byte-Sektor wird als Array gelesen
(CP1.4). Details in [K8 – SD/FAT-Code](K8-code-sd-fat.md).

| Payload-Größe | Weg | Wohin | autonom ohne PC? |
|---------------|-----|-------|------------------|
| < 16 KiB | ins BRAM (im Bitstream) | BRAM @ 0x0 | **ja** |
| mittel/groß | per UART nachladen | SDRAM @ 0x80000000 | nein (PC schickt) |
| groß | von SD/FAT32 | SDRAM @ 0x80000000 | **ja** |

## CP4.9 Prüfen, ob die Übertragung geklappt hat

Das eine entscheidende Erfolgskriterium nach dem **dauerhaften** Brennen: Das Board
startet **nach einem Power-Cycle ohne erneutes Flashen** von selbst.

1. Mit `-f` brennen (CP4.5).
2. USB-C abziehen, kurz warten, wieder anstecken (oder Reset-Taster).
3. Konsole öffnen (vorher sicherstellen, dass beim Brennen keine offen war — CP4.6):
   ```bash
   picocom -b 115200 /dev/ttyUSB1
   ```
4. **Erwartung:** Das Banner deiner Firmware erscheint von selbst — ohne dass du vorher
   `openFPGALoader` aufgerufen hast. Genau das beweist, dass die Konfiguration **aus dem
   Flash** kommt.

Je nach Variante sieht „geklappt" so aus:

| Variante | Erfolgssignal nach Power-Cycle |
|----------|-------------------------------|
| `soc_core_board` | Banner + LED-Lauflicht + UART-Echo (`[A]`) |
| `soc_sd_board` | FAT32-Demo liest die SD-Karte, meldet Dateien |
| `boot_linux` | wartet auf `SENDKERNEL` (Kernel dann per UART) |

## CP4.10 Zusammenfassung

- Die Firmware ist **Teil des Bitstreams**: `bin2hex.py` → `firmware.hex` →
  `$readmemh` lädt sie ins Boot-BRAM → `gowin_pack` packt sie in die `.fs`. Reset-Vektor
  `0x0` = erstes Wort der Firmware.
- **Kette**: Verilog → `yosys synth_gowin` → `nextpnr-himbaechel`
  (`--device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=…`) → `gowin_pack`
  (`-d GW2A-18C`) → `*.fs`. In der Praxis: `./build_board.sh`.
- **Flashen**: `openFPGALoader -b tangnano20k x.fs` = **SRAM, flüchtig** (Test);
  **`-f`** = **SPI-Flash, dauerhaft** (braucht Power-up-Reconfig). Der ganze Unterschied
  ist das `-f`.
- **Board-Regel**: `ttyUSB0` = **JTAG** (Flashen), `ttyUSB1` = **UART** @115200
  (Konsole) — selber FTDI/BL-Chip, deshalb **`ttyUSB1` beim Flashen geschlossen halten**.
- **Konsole**: `picocom`/`screen` zum Mitlesen, `pyserial` zum Automatisieren
  (115200 8N1). Dieselbe UART ist Ein- und Ausgang (`UART_TX`/`UART_RX`).
- **Große Images**: passen nicht ins 16-KiB-BRAM → per **UART** nachladen
  (`[len][len][daten]`-Protokoll, upload-linux.py) oder von **SD/FAT32** — jeweils in den
  SDRAM (`0x80000000`, 8 MB).
- **Erfolgsbeweis**: Banner erscheint nach einem Power-Cycle **ohne** erneutes Flashen →
  das Board bootet autonom aus dem Flash.

Damit ist die Kette vollständig: vom ersten `volatile`-Register ([CP1](CP1-c-hardwarenah-grundlagen.md))
über das Compilieren ([CP2](CP2-c-compilieren-toolchain.md)) und Debuggen
([CP3](CP3-c-debuggen.md)) bis zum laufenden Programm auf dem selbst gebauten RISC-V.

---

*Siehe auch: [S4 – Vom Kern zum Bitstream](S4-bitstream-board.md),
[S11 – Bitstream brennen und von Flash booten](S11-flash-brennen.md),
[Kapitel 4 – Die Toolchain](04-toolchain.md),
[K8 – SD/FAT-Code](K8-code-sd-fat.md).*
