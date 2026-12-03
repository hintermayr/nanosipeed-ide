# PINS – Pin-Übersicht: alle Anschlüsse des eigenen SoC

Dieses Kapitel ist die **Nachschlagetafel**: Welcher Draht geht an welchen Pin des
Tang Nano 20K, wenn der selbstgebaute RISC-V-SoC mit SD-Karte, HDMI-Konsole und
PS/2-Tastatur läuft? Alle Angaben stammen aus der real geflashten Constraints-Datei
[`soc_sdram_sd_board.cst`](../soc_sdram_sd_board.cst) – das ist die Quelle der
Wahrheit, nicht ein Datenblatt-Auszug. Wer nachbaut, verdrahtet exakt nach dieser
Tabelle.

Das Board trägt den **GW2AR-18C** (Package QN88P, 88 Pins). Die Pin-Nummern unten
sind die **physischen Padnummern**, wie sie auch im offiziellen Tang-Nano-20K-Pinout
aufgedruckt sind. Ein Constraint in der `.cst` hat immer zwei Teile: `IO_LOC`
(welcher Pin) und `IO_PORT` (elektrischer Typ, Pull-Up usw.).

```
IO_LOC  "ps2_clk" 73;                 // Signal ps2_clk -> physischer Pin 73
IO_PORT "ps2_clk" IO_TYPE=LVCMOS33 PULL_MODE=UP;   // 3,3-V-CMOS, interner Pull-Up
```

## PINS.1 Gesamtübersicht

| Funktion              | Signal(e)            | Pin(s)        | I/O-Typ   | Besonderheit            |
|-----------------------|----------------------|---------------|-----------|-------------------------|
| **Takt**              | `clk27`              | 4             | LVCMOS33  | 27-MHz-Quarz vom Board  |
| **UART TX**           | `uart_tx_pin`        | 69            | LVCMOS33  | → FT2232 → ttyUSB1      |
| **UART RX**           | `uart_rx_pin`        | 70            | LVCMOS33  | Pull-Up                 |
| **LEDs**              | `led[0]`…`led[5]`    | 15,16,17,18,19,20 | LVCMOS33 | aktiv-low (Diagnose)  |
| **microSD CLK**       | `sdc_sck`            | 83            | LVCMOS33  | SPI-Takt                |
| **microSD MOSI**      | `sdc_mosi`           | 82            | LVCMOS33  | CMD                     |
| **microSD MISO**      | `sdc_miso`           | 84            | LVCMOS33  | D0, Pull-Up             |
| **microSD CS**        | `sdc_cs`             | 81            | LVCMOS33  | D3/Chip-Select          |
| **HDMI Takt**         | `tmds_clk_p/n`       | 33 / 34       | TLVDS     | True-LVDS-Paar          |
| **HDMI D0 (Blau)**    | `tmds_d0_p/n`        | 35 / 36       | TLVDS     | True-LVDS-Paar          |
| **HDMI D1 (Grün)**    | `tmds_d1_p/n`        | 37 / 38       | TLVDS     | True-LVDS-Paar          |
| **HDMI D2 (Rot)**     | `tmds_d2_p/n`        | 39 / 40       | TLVDS     | True-LVDS-Paar          |
| **PS/2 Takt**         | `ps2_clk`            | 73            | LVCMOS33  | Open-Drain, Pull-Up     |
| **PS/2 Daten**        | `ps2_data`           | 74            | LVCMOS33  | Open-Drain, Pull-Up     |
| **SDRAM**             | `O_sdram_*`, `IO_sdram_dq` | — (intern) | —      | magische Namen, keine `.cst` |

Der **SDRAM** ist im GW2AR-18C eingebettet (8 MB) und hängt über fest verdrahtete
interne Pins am Chip. Seine Portnamen (`O_sdram_clk`, `IO_sdram_dq` …) sind für die
Gowin-Toolchain *magisch* – sie dürfen **keine** `IO_LOC`-Zeile bekommen, sonst
scheitert der Bitstream. Darum taucht der SDRAM in der Tabelle ohne Pin auf.

## PINS.2 Der HDMI/DVI-Ausgang (TMDS, Pins 33–40)

HDMI überträgt Video nicht als einzelne Spannungspegel, sondern als vier
**differenzielle Paare**: ein Takt- und drei Datenkanäle (je ein Draht `p` und einer
`n`, gegenläufig). Auf dem FPGA erzeugt das ein `TLVDS_OBUF` (True-LVDS-Output-Buffer)
aus einem seriellen Bitstrom. Die acht Pins liegen paarweise nebeneinander:

```
Pin 33 (+) ─┐  Takt-Paar       Pin 37 (+) ─┐  Grün (D1)
Pin 34 (−) ─┘                  Pin 38 (−) ─┘
Pin 35 (+) ─┐  Blau (D0)       Pin 39 (+) ─┐  Rot  (D2)
Pin 36 (−) ─┘                  Pin 40 (−) ─┘
```

Wichtig: In der `.cst` steht pro Paar **nur der `p`-Pin**, gefolgt vom `n`-Pin, in
einer Zeile – die Toolchain erkennt das Paar an der benachbarten Padnummer:

```
IO_LOC "tmds_clk_p" 33,34;        // p=33, n=34
IO_LOC "tmds_d0_p"  35,36;
IO_LOC "tmds_d1_p"  37,38;
IO_LOC "tmds_d2_p"  39,40;
```

Der Tang-Nano-20K-HDMI-Stecker führt **TMDS**, das elektrisch identisch zu **DVI-D**
ist. Ein einfacher HDMI→DVI-Adapter genügt (Video, kein Ton). Die Reihenfolge
Takt/Blau/Grün/Rot entspricht der bewährten `hdmi.cst` des HDMI-Testbilds aus Band 3,
Kapitel [K14](K14-code-hdmi-tmds.md).

## PINS.3 Die PS/2-Tastatur (Pins 73/74)

PS/2 kommt mit **zwei Leitungen** aus: Takt (`ps2_clk`, Pin 73) und Daten
(`ps2_data`, Pin 74). Beide sind **Open-Drain** – das Gerät (die Tastatur) zieht die
Leitung aktiv auf 0 und lässt sie sonst durch einen Pull-Up auf High. Darum stehen in
der `.cst` die internen Pull-Ups:

```
IO_LOC "ps2_clk"  73;
IO_PORT "ps2_clk"  IO_TYPE=LVCMOS33 PULL_MODE=UP;
IO_LOC "ps2_data" 74;
IO_PORT "ps2_data" IO_TYPE=LVCMOS33 PULL_MODE=UP;
```

> ⚠️ **Pegel-Hinweis (ehrlich):** Die Pins 73/74 liegen auf einer **3,3-V-Bank**.
> PS/2-Tastaturen arbeiten nominell mit **5 V**. Viele moderne Tastaturen kommen mit
> den 3,3-V-Pegeln und dem internen Pull-Up zurecht, weil sie die Leitungen ohnehin
> nur gegen Masse ziehen. Bleibt eine Tastatur stumm, ist der erste Verdacht ein zu
> schwacher High-Pegel: dann extern einen Pull-Up (z. B. 2,2 kΩ) nach **5 V** an CLK
> und DATA setzen – oder einen kleinen Pegelwandler verwenden. Die 5-V- und
> GND-Versorgung der Tastatur kommt direkt von den 5V/GND-Pins des Boards.

Tastatur-Verdrahtung (PS/2-Stecker → Board):

| PS/2-Signal | Board-Anschluss |
|-------------|-----------------|
| CLK         | Pin 73          |
| DATA        | Pin 74          |
| +5 V        | 5V-Pin          |
| GND         | GND-Pin         |

## PINS.4 Die Konsole auf dem Monitor: `console_hdmi`

Die eigentliche Neuerung ist der Core
[`console_hdmi.v`](../console_hdmi.v): eine **speicher-gemappte Textkonsole**, die die
komplette Linux-`hvc0`-Konsole auf den HDMI-Monitor spiegelt und die PS/2-Tastatur als
Eingabe annimmt – **ohne eine einzige Zeile Linux-Treiber**. Der Trick: Die Konsole
läuft über **SBI**, und SBI *ist* die Boot-Firmware ([boot_sd.c](../boot_sd.c)). Jedes
Zeichen, das der Kernel per SBI ausgibt, schreibt die Firmware zusätzlich ins
Text-RAM des Cores; jeden PS/2-Tastendruck liefert sie als SBI-`getchar` zurück.

Der Core liegt im MMIO-Raum bei Basis **0x0200_8000** und hat vier Register:

| Offset | R/W | Name | Bedeutung                                               |
|--------|-----|------|---------------------------------------------------------|
| 0x00   | RW  | ADDR | Schreib-/Cursor-Zelle (`Zeile*80 + Spalte`, 0…4799)     |
| 0x04   | W   | CHAR | Zeichencode → `charram[ADDR]`, Farbe → `colram`, dann ADDR++ |
| 0x08   | RW  | ATTR | Farbattribut (Bit[3:0] Vordergrund, Bit[7:4] Hintergrund) |
| 0x0C   | R   | KEY  | `{valid, 23'b0, scancode}`; Lesen löscht `valid` (Pop)  |

Textmodus **80×60** Zeichen (8×8-Font) auf **640×480@60**, grün auf schwarz
(Attribut 0x03). Ein eigener Video-PLL macht aus 27 MHz die **126 MHz** Serientakt,
`CLKDIV ÷5` daraus die **25,2 MHz** Pixeltakt. Die TMDS-Kette (drei
`tmds_encoder` + vier `oser10x` + vier `TLVDS_OBUF`) ist dieselbe wie in Kapitel
[K14](K14-code-hdmi-tmds.md).

Weil das Text-RAM **nur beschreibbar** ist, führt die Firmware einen
**Schattenpuffer** (`con_scr[4800]`) für das Scrollen: Beim Zeilenüberlauf schiebt sie
den Puffer eine Zeile hoch und zeichnet den Schirm neu. Die PS/2-Seite übersetzt
**Set-2-Scancodes** in ASCII (Tabellen `sc2`/`sc2s`) und behandelt die Präfixe
`0xF0` (Break/Taste losgelassen), `0xE0` (Extended) und die Shift-Tasten
`0x12`/`0x59`.

## PINS.5 Warum diese Pins frei waren

Der SoC belegt nur, was er braucht. Die Wahl fiel bewusst so:

- **HDMI 33–40:** feste True-LVDS-fähige Pads – nur dort kann `TLVDS_OBUF` sitzen.
  Dieselben Pads nutzt das HDMI-Testbild, also erprobt.
- **PS/2 73/74:** freie GPIO-Pads nach dem HDMI-Block, nah beieinander, mit
  Pull-Up-fähiger Bank.
- **SD 81–84, UART 69/70, LEDs 15–20, Takt 4:** unverändert aus den früheren Ständen,
  damit der bestehende Aufbau und die SD-Karte ohne Umstecken weiterlaufen.

Damit ist der eigene Prozessor an allen vier klassischen Computer-Schnittstellen
verdrahtet: **Rechnen** (CPU+SDRAM), **Sehen** (HDMI), **Tippen** (PS/2) und
**Speichern** (microSD) – plus UART als Servicekonsole.
