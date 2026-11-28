# S11 – Den Bitstream dauerhaft brennen und von Flash booten

In [S4](S4-bitstream-board.md) hast du deinen RISC-V zum ersten Mal auf echter
Hardware zum Laufen gebracht – aber nur **flüchtig**: Kaum war der Strom weg, war
auch das FPGA wieder leer. Für einen echten „Einschalten und es läuft"-Computer
fehlt der letzte Schritt. Dieses Kapitel zeigt ihn: Wir **brennen** den Bitstream
in den SPI-Flash des Tang Nano 20K, sodass das Board nach jedem Einschalten
selbstständig deinen SoC hochfährt – ganz ohne PC.

Alle Befehle in diesem Kapitel stammen aus den realen Projekt-Skripten
(`build_board.sh`, `build_sdram_board.sh`, `build_boot_linux.sh`,
`build_mp_board.sh`) und aus `linux/upload-linux.py`. Es wird nichts erfunden.

## S11.1 Zwei Ziele: FPGA-SRAM oder SPI-Flash

Das FPGA auf dem Tang Nano 20K ist ein **SRAM-basierter** Baustein. Seine
Konfiguration (also deine Logik) steht in flüchtigen Speicherzellen – sie sind nach
dem Abschalten leer. Damit das Board trotzdem alleine booten kann, sitzt neben dem
FPGA ein kleiner, **nichtflüchtiger SPI-Flash-Chip**. Beim Einschalten lädt das FPGA
seine Konfiguration selbsttätig aus diesem Flash.

`openFPGALoader` kann beide Ziele bedienen – der Unterschied steckt im einen
Flag `-f`:

| Ziel | Befehl | Was passiert | Nach Power-off |
|------|--------|--------------|----------------|
| **FPGA-SRAM** | `openFPGALoader -b tangnano20k x.fs` | lädt die Konfiguration direkt ins FPGA (per JTAG) | **weg** – muss neu geladen werden |
| **SPI-Flash** | `openFPGALoader -b tangnano20k -f x.fs` | brennt den Bitstream dauerhaft in den Flash-Chip | **bleibt** – FPGA lädt beim Einschalten von dort |

Merksatz:

- **ohne `-f`** = Testlauf. Schnell, beliebig oft, überschreibt nichts dauerhaft.
  Perfekt zum Entwickeln.
- **mit `-f`** = fertig gebaut. Der SoC gehört jetzt zum Board und startet von
  selbst – auch an einem reinen USB-Netzteil ohne Rechner.

In der NanoSipeed IDE entsprechen das die Knöpfe **⚡ Flash (SRAM)** und
**⬇ In Flash** (siehe [S1](S1-werkzeuge-ide.md), Abschnitt S1.6).

> **Faustregel für die Praxis:** Erst mit `-b` testen, bis alles sitzt. **Dann**
> einmal mit `-f` dauerhaft brennen. So brennst du nie eine halbfertige Version in
> den Flash.

## S11.2 Der komplette Weg vom Verilog zum Flash

Bevor überhaupt etwas gebrannt werden kann, muss der Bitstream (`*.fs`) existieren.
Dieser Weg ist genau derselbe wie in [S4](S4-bitstream-board.md) – hier noch einmal
als Gesamtbild, mit dem Flash-Schritt als Ziel:

```mermaid
graph LR
  V["*.v<br/>(Verilog-Quellen)"] -->|"yosys<br/>synth_gowin"| J["*.json<br/>(Netzliste)"]
  C["*.cst<br/>(Pin-Constraints)"] --> N
  FW["firmware.hex<br/>(Boot-BRAM)"] --> G
  J --> N["nextpnr-himbaechel<br/>(Place & Route)"]
  N -->|"*_pnr.json"| G["gowin_pack"]
  G --> FS["*.fs<br/>(Bitstream)"]
  FS -->|"-b tangnano20k"| SRAM["FPGA-SRAM<br/>(flüchtig, Test)"]
  FS -->|"-b tangnano20k -f"| FLASH["SPI-Flash<br/>(dauerhaft)"]
```

Die ersten drei Pfeile (yosys → nextpnr → gowin_pack) sind die klassische
FPGA-Toolchain aus der oss-cad-suite. Erst der **letzte** Pfeil ist neu: `-b` lädt
flüchtig, `-b … -f` brennt dauerhaft.

Wichtig zu verstehen: Die **Boot-Firmware** (`firmware.hex`) ist zu diesem Zeitpunkt
schon **im Bitstream enthalten**. `gowin_pack` legt sie als Vorladung ins Boot-BRAM
(siehe [V8](V8-boot-vorgang-detail.md)). Wenn du also den Bitstream in den Flash
brennst, brennst du Logik **und** Boot-Firmware in einem Rutsch mit.

## S11.3 Die realen Build-Skripte

Jedes Projekt-Skript baut genau ein `*.fs` und sagt dir am Ende, wie du es flashst.
Hier die vier relevanten Varianten mit ihren Ausgabedateien:

| Skript | SoC-Variante | Bitstream | Boot-Firmware im BRAM |
|--------|--------------|-----------|-----------------------|
| `build_board.sh` | Kern ohne SDRAM | `soc_core_board.fs` | `board_boot.c` |
| `build_sdram_board.sh` | Kern + 32-Bit-SDRAM | `soc_sdram_board.fs` | `board_sdram.c` (SDRAM-Test) |
| `build_boot_linux.sh` | SDRAM + Linux-Loader | `boot_linux.fs` | `boot_linux.c` (SBI + Kernel-Loader) |
| `build_mp_board.sh` | SDRAM + MicroPython | `mp_board.fs` | `boot_mp.c` (MicroPython-Loader) |

Alle vier nutzen dieselben festen Parameter – gut zu wissen, falls du die Befehle
von Hand nachbaust:

```bash
TC="$HOME/oss-cad-suite/bin"          # die oss-cad-suite-Werkzeuge
DEVICE="GW2AR-LV18QN88C8/I7"          # der Chip auf dem Tang Nano 20K
FAMILY="GW2A-18C"                     # die Chip-Familie
```

Als Beispiel der Kern aus `build_board.sh` (gekürzt auf die drei FPGA-Schritte):

```bash
# 1/3  Synthese
"$TC/yosys" -q -p "read_verilog -sv $SRC; \
    synth_gowin -top soc_core_board -json soc_core_board.json"

# 2/3  Place & Route
"$TC/nextpnr-himbaechel" --json soc_core_board.json \
    --write soc_core_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst

# 3/3  Bitstream packen
"$TC/gowin_pack" -d "$FAMILY" -o soc_core_board.fs soc_core_board_pnr.json
```

Am Ende meldet das Skript wörtlich:

```
FERTIG. Flashen:  .../oss-cad-suite/bin/openFPGALoader -b tangnano20k soc_core_board.fs
```

Das ist der **SRAM**-Befehl (ohne `-f`). Für dauerhaft hängst du `-f` an – dazu
gleich mehr.

## S11.4 Schritt 1: Erst flüchtig testen (SRAM)

Bevor du brennst, prüfe am flüchtigen Lauf, dass wirklich alles stimmt. Das ist
exakt der Ablauf aus [S4](S4-bitstream-board.md):

```bash
cd linux-baukasten/04-eigener-mmu-kern
./build_board.sh                                    # -> soc_core_board.fs
openFPGALoader -b tangnano20k soc_core_board.fs     # ins FPGA-SRAM (flüchtig)
picocom -b 115200 /dev/ttyUSB1                       # UART-Konsole öffnen
```

**Erwartung:** Beim Reset erscheint das Banner über die UART, die LEDs zeigen ein
Lauflicht, getippte Zeichen kommen eingerahmt zurück. Läuft das sauber, ist der
Bitstream gut – und *erst dann* lohnt sich das Brennen.

Falls kein Board erkannt wird, hilft derselbe Check wie in
[S1](S1-werkzeuge-ide.md):

```bash
ls /dev/ttyUSB*         # ttyUSB0 = JTAG (Flashen), ttyUSB1 = UART (Konsole)
openFPGALoader --detect # sollte den Gowin-Chip (GW2A(R)-18) melden
```

## S11.5 Schritt 2: Dauerhaft brennen (SPI-Flash)

Jetzt der eigentliche Punkt dieses Kapitels. Du nimmst **denselben** Bitstream und
hängst nur `-f` an:

```bash
# flüchtiger Test (wie oben)
openFPGALoader -b tangnano20k soc_core_board.fs

# dauerhaft in den SPI-Flash brennen:
openFPGALoader -b tangnano20k -f soc_core_board.fs
```

Für die anderen Varianten entsprechend mit ihrer `*.fs`-Datei:

```bash
openFPGALoader -b tangnano20k -f soc_sdram_board.fs   # SDRAM-Variante
openFPGALoader -b tangnano20k -f boot_linux.fs         # Linux-Loader
openFPGALoader -b tangnano20k -f mp_board.fs           # MicroPython
```

Das Brennen dauert spürbar länger als der SRAM-Lauf: openFPGALoader muss den
Flash-Chip **löschen, beschreiben und zurücklesen (verifizieren)**. Lass das Board
dabei in Ruhe und ziehe nicht das Kabel.

> **Hinweis zum `-b`-Flag beim Brennen:** `-b tangnano20k` wählt in beiden Fällen
> das **Board** (es sagt openFPGALoader, welches JTAG-Kabel/welcher Flash dranhängt).
> Ob flüchtig oder dauerhaft, entscheidet allein das zusätzliche `-f`. Manche
> openFPGALoader-Versionen akzeptieren auch einen expliziten Modus- oder Offset-
> Parameter; die Projekt-Skripte verwenden ihn **nicht**, deshalb bleiben wir bei
> der schlichten Form `-b tangnano20k [-f] datei.fs`, die hier nachweislich
> funktioniert.

### Nach dem Brennen: Reset / Power-Cycle

Direkt nach dem Flashen ist das FPGA oft noch im Zustand des letzten Ladevorgangs.
Damit das Board **wirklich aus dem Flash** startet (und du siehst, dass es das tut),
machst du einen sauberen Neustart:

- **Reset-Taster** drücken, **oder**
- USB-C **einmal abziehen und wieder anstecken** (Power-Cycle).

Jetzt lädt das FPGA seine Konfiguration aus dem SPI-Flash – nicht mehr vom PC.

## S11.6 Was beim Einschalten passiert (Boot aus Flash)

Steckt der Bitstream erst im Flash, läuft beim Anlegen der Spannung eine feste Kette
ab. Entscheidend ist die Reihenfolge: **Erst** konfiguriert sich das FPGA aus dem
Flash, **dann** startet dein SoC, **dann** läuft die Firmware.

```mermaid
graph TD
  PWR["Power-on / Reset<br/>(USB-C oder Reset-Taster)"] --> CFG["FPGA liest Konfiguration<br/>aus dem SPI-Flash"]
  CFG --> LOGIK["SoC-Logik steht:<br/>CPU, BRAM, UART, SDRAM-Ctrl, CLINT/PLIC"]
  LOGIK --> BRAM["Boot-BRAM ist vorgeladen<br/>mit firmware.hex"]
  BRAM --> RST["Kern-Reset: pc = 0x0000_0000"]
  RST --> FW["Firmware läuft los<br/>(Banner über UART)"]
  FW --> APP["Anwendung:<br/>Echo / SDRAM-Test / Linux-Loader / MicroPython-REPL"]
```

Zwei Dinge sind hier wichtig und stehen so im Projekt:

1. **Das Boot-BRAM wird beim Konfigurieren vorgeladen.** Die Firmware
   (`firmware.hex`) ist Teil des Bitstreams; `gowin_pack` hat sie in die
   Block-RAMs gelegt. Beim Laden aus dem Flash kommt sie automatisch mit. Es gibt
   also **kein** separates „Firmware in den Flash schieben" – sie steckt schon drin.
2. **Der Reset-Vektor ist 0x0.** Der Kern beginnt bei `pc = 0x0000_0000`, und genau
   dort liegt das 128 KiB große Boot-BRAM. Der erste Befehl nach dem Reset ist
   damit der erste Befehl deiner Firmware. Alle Details Takt für Takt in
   [V8](V8-boot-vorgang-detail.md).

## S11.7 Die große Falle: Linux passt nicht ins BRAM

Hier kommt die wichtigste reale Einschränkung des Projekts. Für kleine Firmware
(Echo-Demo, SDRAM-Selbsttest) ist alles einfach: Sie passt komplett ins Boot-BRAM
und steckt damit im gebrannten Bitstream. Einmal `-f`, fertig.

Ein **Linux-Kernel-Image** ist dafür aber **viel zu groß** – es passt nicht in die
128 KiB Boot-BRAM. Deshalb brennt man bei der Linux-Variante **nicht** den Kernel,
sondern nur eine kleine **Loader-Firmware** (`boot_linux.c`) in den Flash. Diese
Firmware holt sich den eigentlichen Kernel beim Start **über die UART** vom PC.

Der Ablauf (aus `build_boot_linux.sh` und `linux/upload-linux.py`):

```bash
# 1) Bitstream mit dem Linux-Loader bauen und dauerhaft brennen
./build_boot_linux.sh                              # -> boot_linux.fs
openFPGALoader -b tangnano20k -f boot_linux.fs     # Loader-Firmware in den Flash

# 2) Board neu starten (Power-Cycle). Es meldet sich und wartet auf den Kernel.
# 3) Kernel-Image + DTB über die UART schicken:
python3 linux/upload-linux.py                      # Default: /dev/ttyUSB1 @115200
```

Das in `upload-linux.py` dokumentierte Protokoll: Das Board druckt beim Boot einmal
`SENDKERNEL`, dann schickt der Host nacheinander

```
[ksize u32 LE][dsize u32 LE][kernel-bytes][dtb-bytes]
```

also die Länge des Kernel-Images, die Länge des Device-Tree-Blobs und danach beide
Dateien roh. Die Loader-Firmware schreibt den Kernel ins SDRAM (dafür braucht die
Linux-Variante den SDRAM!) und springt hinein. Danach redet Linux über **dieselbe
UART** weiter.

> **Konsequenz fürs Brennen:** Bei der Linux-Variante ist der Flash-Inhalt
> **dauerhaft**, aber das System ist nach dem Einschalten noch **nicht
> autonom** – es wartet auf den Kernel vom PC. Für einen wirklich eigenständigen
> Linux-Boot ohne PC müsste der Kernel aus einem größeren nichtflüchtigen Speicher
> (SPI-Flash-Partition / SD-Karte) nachgeladen werden; das ist der nächste
> Ausbauschritt, nicht der Stand des gebrannten Boot-BRAM.

Dieselbe Idee nutzt die MicroPython-Variante (`build_mp_board.sh`): Geflasht wird
der kleine Loader `boot_mp.c`, die eigentliche Nutzlast kommt per
`python/upload_mp.py` über die UART – danach hast du eine Python-REPL auf dem Board.

## S11.8 Die zwei USB-Geräte: ttyUSB0 und ttyUSB1

Der Tang Nano 20K meldet sich am PC mit **zwei** seriellen Geräten. Verwechsle sie
nicht – es ist eine klassische Stolperstelle:

| Gerät | Rolle | Wofür du es brauchst |
|-------|-------|----------------------|
| `/dev/ttyUSB0` | **JTAG** | Flashen (openFPGALoader spricht hierüber) |
| `/dev/ttyUSB1` | **UART** @ 115200 | Konsole: Banner, Echo, Linux-Log, REPL |

- `openFPGALoader` findet den **JTAG**-Pfad (ttyUSB0) von selbst – du musst ihn
  nicht angeben.
- Deine Terminal-Programme (`picocom`, `upload-linux.py`) sprechen die **UART**
  (ttyUSB1) mit **115200 Baud** an.

```bash
picocom -b 115200 /dev/ttyUSB1          # Konsole zum Mitlesen
```

Wenn du beim Brennen „kein Gerät" siehst, aber beim Terminal schon, hast du
vermutlich die Nummern vertauscht – oder es fehlen die Rechte (Gruppe `plugdev` /
`dialout`, siehe [S1](S1-werkzeuge-ide.md)).

## S11.9 Prüfen, ob es geklappt hat

Das eine entscheidende Erfolgskriterium: Nach einem **Power-Cycle ohne weiteren
Flash-Vorgang** startet dein SoC trotzdem. So gehst du vor:

1. Board mit `-f` brennen (Abschnitt S11.5).
2. USB-C abziehen, kurz warten, wieder anstecken (oder Reset-Taster).
3. Konsole öffnen:
   ```bash
   picocom -b 115200 /dev/ttyUSB1
   ```
4. **Erwartung:** Das **Banner** deiner Firmware erscheint von selbst – ganz ohne
   dass du vorher `openFPGALoader -b …` aufgerufen hast. Genau das beweist, dass die
   Konfiguration aus dem **Flash** kommt.

Noch strenger prüfst du so: Stecke das Board an ein reines **USB-Netzteil** (oder
eine Powerbank) ohne PC. Zeigen die LEDs ihr Lauflicht bzw. kommt beim Anstecken an
einen anderen Rechner sofort das Banner, läuft dein Computer autonom aus dem Flash.

Je nach Variante sieht das „geklappt" so aus:

| Variante | Erfolgssignal nach Power-Cycle |
|----------|-------------------------------|
| `soc_core_board` | Banner + LED-Lauflicht + UART-Echo (`[A]`) |
| `soc_sdram_board` | Meldung „SDRAM OK: alle Muster korrekt zurückgelesen" |
| `boot_linux` | Board meldet sich und wartet auf `SENDKERNEL` (Kernel dann per UART) |
| `mp_board` | wartet auf die REPL-Nutzlast, danach Python-Prompt |

## S11.10 Häufige Fallen beim Brennen

⚠️ **Nichts erscheint nach dem Power-Cycle.** Hast du wirklich mit `-f` gebrannt
(nicht nur `-b`)? Ohne `-f` liegt der Bitstream nur im flüchtigen FPGA-SRAM und ist
nach dem Abschalten weg.

⚠️ **Kein Reset nach dem Brennen.** Direkt nach `-f` kann das FPGA noch die alte
Konfiguration zeigen. Erst der **Power-Cycle / Reset** lädt sicher aus dem Flash –
und beweist, dass der Flash-Inhalt stimmt.

⚠️ **Falsches Gerät zum Flashen.** openFPGALoader nutzt den JTAG-Pfad (ttyUSB0),
die Konsole liegt auf der UART (ttyUSB1). Lass beim Brennen besser kein
`picocom`/Terminal auf der UART offen, das kann stören.

⚠️ **Linux bootet nicht „von alleine".** Das ist **kein** Fehler: Nur der kleine
Loader steckt im Flash, der Kernel kommt per `upload-linux.py` über die UART (siehe
S11.7). Das Board, das nach dem Einschalten auf `SENDKERNEL` wartet, hat korrekt
aus dem Flash gebootet.

⚠️ **Kabel während des Brennens gezogen.** Ein unterbrochener Flash-Vorgang kann den
Flash-Inhalt beschädigen. Dann einfach erneut flüchtig testen (`-b`) und sauber neu
brennen (`-f`). Das FPGA selbst nimmt dabei keinen Schaden.

⚠️ **SDRAM-Variante liest nur Nullen.** Das ist der bekannte Projekt-Bug aus
[S4](S4-bitstream-board.md): nextpnr **ohne** `--vopt ioreg_in_iob` bauen. Die
Build-Skripte (`build_sdram_board.sh`, `build_boot_linux.sh`) tun das bereits
richtig – ein Grund mehr, die fertigen Skripte zu nutzen statt die Befehle frei
zusammenzustellen.

## S11.11 Von Hand oder per IDE

Wie überall im Projekt gilt: Alles geht auf beiden Wegen.

- **Kommandozeile:** `./build_*.sh` baut das `*.fs`, dann
  `openFPGALoader -b tangnano20k -f *.fs`.
- **NanoSipeed IDE:** Knopf **Build**, dann **⚡ Flash (SRAM)** zum Testen und
  **⬇ In Flash** zum dauerhaften Brennen (siehe [S1](S1-werkzeuge-ide.md),
  Abschnitt S1.6). Die Knöpfe rufen im Hintergrund genau dieselben
  openFPGALoader-Befehle auf.

## S11.12 Zusammenfassung

- Das FPGA ist **flüchtig** (SRAM); der **SPI-Flash** ist nichtflüchtig. Beim
  Einschalten lädt das FPGA seine Konfiguration **aus dem Flash**.
- `openFPGALoader -b tangnano20k x.fs` = **flüchtig** (Test).
  `openFPGALoader -b tangnano20k -f x.fs` = **dauerhaft** (Flash). Der ganze
  Unterschied ist das `-f`.
- Der Bitstream entsteht wie in [S4](S4-bitstream-board.md):
  Verilog → `yosys synth_gowin` → `nextpnr-himbaechel` → `gowin_pack` → `*.fs`.
  Die Build-Skripte liefern `soc_core_board.fs`, `soc_sdram_board.fs`,
  `boot_linux.fs`, `mp_board.fs`.
- Die **Boot-Firmware** (`firmware.hex`) steckt bereits im Bitstream (vorgeladenes
  Boot-BRAM, Reset-Vektor `0x0`) – beim Brennen kommt sie mit.
- **Linux passt nicht ins BRAM:** Geflasht wird nur der Loader `boot_linux.c`, der
  Kernel kommt per `upload-linux.py` über die **UART** (`ttyUSB1` @ 115200). Siehe
  [V8](V8-boot-vorgang-detail.md).
- **JTAG = ttyUSB0** (Flashen), **UART = ttyUSB1** (Konsole). Nach dem Brennen
  **Reset / Power-Cycle**.
- **Erfolgsbeweis:** Banner erscheint nach einem Power-Cycle **ohne** erneutes
  Flashen – dann bootet dein Computer autonom aus dem Flash.

---

*Querverweise: [S4 – Vom Kern zum Bitstream aufs Board](S4-bitstream-board.md) für
den Build-Flow im Detail, und [V8 – Der Boot-Vorgang Takt für Takt](V8-boot-vorgang-detail.md)
für das vorgeladene Boot-BRAM und den Reset-Vektor.*
