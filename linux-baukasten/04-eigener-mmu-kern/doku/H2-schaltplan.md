# H2 – Der offizielle Schaltplan Blatt für Blatt

Kapitel 1b und H1 beschreiben das Board und das FPGA-Silizium. Dieses Kapitel geht
an den **echten, offiziellen Schaltplan** des Tang Nano 20K – Sheet für Sheet, mit
den tatsächlichen Netznamen, IC-Typen und FPGA-Pinnummern. Am Ende jedes Abschnitts
ist das zugehörige Original-Schaltplanblatt eingebunden.

> **Quelle & Rechte:** Die eingebundenen Blätter stammen aus dem *offiziellen Sipeed-
> Schaltplan „Tang Nano 20K", Rev 1.31* (KiCad, veröffentlicht unter
> [dl.sipeed.com/TANG/Nano_20K](https://dl.sipeed.com/TANG/Nano_20K/)). Sie sind hier
> nur zu **Referenz-/Lernzwecken** eingebunden; © Sipeed. Unser Projekt nutzt davon
> nur die frei herausgeführten Pins und die „magischen" SDRAM-Anschlüsse.

## H2.1 Aufbau des Schaltplans

Der KiCad-Schaltplan ist in sieben Blätter gegliedert (hierarchische Sheets unter
dem Top-Level `MAIN`):

| Blatt | Inhalt |
|---|---|
| 1 | Titel & Revisionshistorie |
| 2 | **MAIN** – FPGA (IC1), Oszillator, Flash, JTAG-Header, Sheet-Verbindungen |
| 3 | **AUDIO** – I²S-DAC + Verstärker |
| 4 | **PERIPHERALS** – Tasten, microSD, Takt-Generator, WS2812, LEDs |
| 5 | **POWER** – Spannungsregler (Buck + LDO), PLL-Versorgung |
| 6 | **USB_JTAG** – USB-C + BL616-Debugger |
| 7 | **DISPLAY** – RGB-LCD-Stecker + DVI/HDMI-Ausgang |

![Titelblatt des offiziellen Tang-Nano-20K-Schaltplans, Rev 1.31](images/tn20k-sch-1.png)

> 💡 Die Revisionen heißen **3850 → 3920 → 3921 → 3923**. Elektrisch ist das Board
> identisch; die späteren Revisionen korrigieren nur Netz-**Beschriftungen** (siehe
> H2.9). Wir beziehen uns auf **3921/3923** (Rev 1.31).

## H2.2 Blatt MAIN: das FPGA und seine Pins

Im Zentrum sitzt **IC1 = GW2AR-LV18-QN88C8/I7** im **QFN88**-Gehäuse (88 Pins +
Masse-Pad 89). Jeder Pin trägt im Schaltplan seinen Gowin-Ballnamen (z. B.
`IOR25B/TMS`) **und** eine Netzbezeichnung mit Pinnummer (z. B. `PIN05_SYS_TMS`).
Die für unser Projekt wichtigsten Pins:

| Pin | Gowin-Funktion | Netz / Nutzung |
|----:|---|---|
| 4 | IOL7A/**LPLL1_T_in** | `SYS_CLK` – 27-MHz-Systemtakt vom Oszillator U3 |
| 5 | IOR25B/**TMS** | JTAG TMS (Konfiguration) |
| 6 | IOR26A/**TCK** | JTAG TCK |
| 7 | IOR26B/**TDI** | JTAG TDI |
| 8 | IOR25A/**TDO** | JTAG TDO |
| 9 | IOR31B/**RECONFIG_N** | Rekonfiguration |
| 10/11 | IOL29A/B **GCLKT/C_6** | `5351CKP/N` – Zusatztakt vom MS5351 |
| 15–20 | IOL47/49/51 | **LED0…LED5** (6 Nutzer-LEDs) |
| 51 | IOR45A/**RPLL2_T_in** | `PA_SD/EN` – Audio-Verstärker ein/aus |
| 54/55/56 | IOR38A/36B/36A | **I²S** `DIN` / `LRCK` / `BCLK` |
| 69 | IOT50A | `SYS_TX` – UART vom BL616 (Konsole) |
| 70 | IOT44B | `SYS_RX` – UART zum BL616 |
| 79 | IOT27B/**GCLKC_0** | `WS2812` – serielle RGB-LED |
| 80–85 | IOT17/6/4 … | **microSD** SDIO (D2/D3/CMD/CLK/D0/D1) |
| 87/88 | IOR30A/B **MODE0/1** | **Taster S1/S2** (zugleich Boot-Mode-Pins) |

> 🔧 **Bezug zu unserem Projekt:** Genau diese Nummern stehen in unserer
> Constraints-Datei `soc_core_board.cst` – `clk27 = 4`, `uart_tx = 69`,
> `uart_rx = 70`, die sechs LEDs auf 15–20. Darum passt unser Bitstream auf das Board
> (Kapitel S4).

**Weitere Bausteine auf Blatt MAIN:**
- **U3 – 27-MHz-Oszillator** (`OSC_27MHz`): treibt Pin 4. Unsere einzige
  Taktquelle; die rPLL macht daraus System- und SDRAM-Takt (Kapitel [V9](V9-pll-takt-detail.md)).
- **U2 – 64-Mbit-SPI-Flash** (W25Q64/XT25F64): hängt an den **dedizierten
  SPI-Konfigurationspins** (`MSPI_*`), aus denen das FPGA beim Einschalten den
  Bitstream lädt. Hier speichern wir den Bitstream dauerhaft (`openFPGALoader -f`,
  Kapitel [S11](S11-flash-brennen.md)).
- **J5/J6 – zwei 20-polige Stiftleisten**: die frei nutzbaren GPIOs (plus 3V3/5V/GND).
- ⚠️ **Das eingebettete SDRAM taucht im Schaltplan NICHT als eigener Chip auf** –
  es sitzt als zweiter Die **im selben QFN88-Gehäuse** (das „AR" in GW2A**R**) und
  ist intern verdrahtet. Darum braucht es keine CST-Pins (Kapitel 13/[K6](K6-code-sdram32.md)).

![Blatt MAIN – GW2AR-18-FPGA mit Pinout, Oszillator, Flash und JTAG-Headern](images/tn20k-sch-2.png)

## H2.3 Blatt POWER: die Stromversorgung

Aus den **5 V** der USB-C-Buchse (über die 2-A-Sicherung FU1) erzeugt das Board
mehrere Spannungen:

```
   USB-C 5V
     ├─► U9  MT3520B  (Step-up/Buck, L1 2,2µH) ─► FB2 ─► +3V3   (I/O-Logik)
     ├─► U10 MT3520B  (L2 2,2µH)               ─► FB3 ─► +1V0   (VCORE, FPGA-Kern)
     ├─► U4  ME6211C33 (LDO)                    ─────► VCCO_4   (Bank-I/O 3,3V)
     └─► U11 ME6211C33 (LDO)                    ─────► VCCO_5   (Bank-I/O 3,3V)
   +1V0 ─► FB4 ─► VCCPLLL   (PLL-Analogversorgung links)
   +1V0 ─► FB5 ─► VCCPLLR   (PLL-Analogversorgung rechts)
```

| Spannung | Erzeugt von | Versorgt |
|---|---|---|
| +5 V | USB-C (FU1) | Regler, Audio-Verstärker, WS2812, HDMI |
| **+1V0** | U10 (Buck) | **VCORE** – FPGA-Logikkern |
| **+3V3** | U9 (Buck) | I/O, Flash, Peripherie-Logik |
| VCCO_4/5 | U4/U11 (LDO) | I/O-Bank-Versorgung |
| VCCPLLL/R | Ferritperle FB4/FB5 | **PLL** (sauberer Analog-1V0) |

> 💡 **Warum Ferritperlen (FB4/FB5)?** Die PLL ist analog und empfindlich. Die
> Ferrite (MPZ1608S101) filtern Störungen vom digitalen 1V0 ab, damit die rPLL einen
> stabilen Takt liefert (Jitter!). Das ist der Grund, warum CL=2 und die 180°-Phase
> bei unserem SDRAM auf Anhieb stimmten (Kapitel V9).

![Blatt POWER – Buck-Wandler (1V0/3V3), LDOs und gefilterte PLL-Versorgung](images/tn20k-sch-5.png)

## H2.4 Blatt USB_JTAG: der BL616-Debugger

Der Clou des Boards: Es braucht **keinen separaten Programmieradapter**. Ein
**BL616C-50** (U5, ein RISC-V-Mikrocontroller von Bouffalo Lab, 40-MHz-Quarz Y2)
sitzt zwischen der **USB-C-Buchse (J1)** und dem FPGA und stellt **zwei** Funktionen
bereit:

- **JTAG** (`JTAG_TMS/TCK/TDI/TDO` → FPGA-Pins 5–8): zum Konfigurieren/Flashen.
- **UART** (`BL616_UART_TX/RX` ↔ `SYS_RX/SYS_TX`, FPGA-Pins 70/69): die serielle
  Konsole.

Am PC erscheinen dadurch **zwei** Geräte: **`/dev/ttyUSB0` = JTAG** (für
`openFPGALoader`) und **`/dev/ttyUSB1` = UART-Konsole** (115200 Baud). Genau diese
Zuordnung nutzen wir im ganzen Projekt.

> ⚠️ **Falle aus der Praxis:** Nicht die beiden ttyUSB verwechseln – Bitstream geht
> über ttyUSB0 (JTAG), die Programmausgabe liest man auf ttyUSB1.

![Blatt USB_JTAG – BL616-Debugger (USB↔JTAG+UART) und USB-C-Buchse](images/tn20k-sch-6.png)

## H2.5 Takterzeugung: 27 MHz und der MS5351

Zwei Taktquellen:
1. **U3 – 27-MHz-Oszillator** (Blatt MAIN) → Pin 4, unser Haupttakt.
2. **U12 – MS5351M** (Blatt PERIPHERALS, ein Si5351-kompatibler **programmierbarer
   Taktgenerator**, 25-MHz-Quarz Y1). Das FPGA stellt ihn über **I²C**
   (`5351_IIC_SCL/SDA`) ein; seine Ausgänge gehen als `GCLKT_6`, `LPLL2_in` u. a.
   zurück ins FPGA (Pins 10/11/13). So lassen sich z. B. **HDMI-Pixeltakte** erzeugen,
   die kein ganzzahliges Vielfaches von 27 MHz sind.

Unser eigener RISC-V nutzt nur die 27 MHz + rPLL; den MS5351 brauchen wir nicht. Er
ist aber der Grund, warum das Board auch anspruchsvolle Videomodi schafft.

## H2.6 Blatt DISPLAY: RGB-LCD und DVI/HDMI

Ein Blatt, zwei Ausgänge, die sich **FPGA-Pins teilen**:
- **RGB-LCD** über den **FPC-40-Stecker J2** (paralleles RGB: `R0–7`, `G0–7`,
  `B0–7`, plus `CLK`/`HS`/`VS`/`DE`) mit Hintergrundlicht-Booster **LP3320 (U6)**.
- **DVI/HDMI** über die **HDMI-Buchse J3**: die differenziellen **TMDS-Paare**
  `DVI_TX0/1/2` + Takt `DVI_TXC` (jeweils P/N), geschützt durch ESD-Arrays
  **RCLAMP0524P (U7/U8)**. Die TMDS-Paare werden direkt aus FPGA-LVDS-Pins getrieben.

Unser **Bitcoin-Miner** (Kapitel [K13](K13-code-bitcoin-miner.md)/[K14](K14-code-hdmi-tmds.md))
nutzt genau diesen DVI-TX-Ausgang, um den Hash anzuzeigen. EDID/DDC (`SCL`/`SDA` an
der HDMI-Buchse) läuft über zwei FPGA-Pins (Blatt-Netze `EDID_CLK/DAT`).

![Blatt DISPLAY – RGB-LCD-Stecker, DVI-TX/HDMI mit TMDS-Paaren, Backlight-Booster](images/tn20k-sch-7.png)

## H2.7 Blatt AUDIO: I²S-DAC

**IC3 = MAX98357A** ist ein **I²S-Eingang-DAC mit Klasse-D-Verstärker** (mono, bis
~3 W). Er bekommt vom FPGA die drei I²S-Signale `I2S_DIN` (Pin 54), `I2S_LRCK`
(Pin 55), `I2S_BCLK` (Pin 56) und wird über `PA_SD/EN` (Pin 51) ein-/ausgeschaltet.
Der Lautsprecherausgang liegt am 2-poligen Stecker J4.

> 🔧 Unser **I²S-Sender** aus Kapitel [E2](E2-pwm-spi-i2c-i2s.md)/[K7](K7-code-periph.md)
> (`i2s_tx.v`) erzeugt genau diese drei Signale – damit ließe sich der MAX98357A
> direkt ansteuern und Ton ausgeben.

![Blatt AUDIO – MAX98357A I²S-DAC mit Klasse-D-Verstärker](images/tn20k-sch-3.png)

## H2.8 Blatt PERIPHERALS: SD-Karte, Tasten, LEDs, WS2812

- **microSD-Slot J7** (mit Einschub-Erkennung): SDIO-Bus auf Pins **80–85**
  (`D2/D3/CMD/CLK/D0/D1`), `SDIO_CLK` über einen 22-Ω-Serienwiderstand (R49), mit
  10-kΩ-Pull-ups (R53–R57). Wir sprechen die Karte im **SPI-Modus** an
  (Kapitel [K8](K8-code-sd-fat.md)): CLK/CMD/D0/D3 ≙ SCK/MOSI/MISO/CS.
- **Zwei Taster S1/S2** an Pins 88/87 (zugleich die Boot-**MODE**-Pins) mit
  Entprell-Kondensatoren.
- **WS2812B-RGB-LED** (U1) an Pin 79 – eine einzelne adressierbare Farb-LED.
- **Sechs orange LEDs** an Pins 15–20, je über 510 Ω.

![Blatt PERIPHERALS – microSD, Taster, Taktgenerator MS5351, WS2812 und LEDs](images/tn20k-sch-4.png)

## H2.9 Revisionen und Netz-Korrekturen

Die späteren Board-Revisionen (Rev 1.31) sind elektrisch gleich, korrigieren aber
Netz-**Beschriftungen**, deren kodierte Pinnummer nicht zum echten IC-Pin passte –
wichtig, damit eine Constraints-Datei die **richtigen** Pins nennt:

| Korrektur (Rev 3923) | alt → neu |
|---|---|
| microSD-SDIO (J7) war vom FPGA getrennt | `PIN86_SDIO_D2 → PIN80_SDIO_D2` (und D3/CMD/D0/D1 analog) |
| Display `LCD_INIT0..3` | auf `PIN18/19/20/17_SYS_LED*` berichtigt |
| Audio `PA_SD_EN` | `PIN53 → PIN51` (tatsächlich IC1.51) |
| Pin 13 Doppelfunktion | vereinheitlicht zu `PIN13_SPI_SCLK_5351clk2` |

> ⚠️ **Lehre:** Ein Schaltplan-Label mit „PINxx" ist nur so gut wie seine
> Korrektheit – stimmt die Nummer nicht, verdrahtet die Toolchain die falsche
> Leitung. Für unsere `.cst` haben wir die **korrigierten** Pinnummern (3921/3923)
> verwendet.

## H2.10 Zusammenfassung

- Der offizielle Schaltplan gliedert sich in sieben Blätter; wir haben jedes an den
  echten Netzen und Pinnummern durchgesprochen.
- **IC1 (GW2AR-18, QFN88)** mit 27-MHz-Takt (Pin 4), JTAG (5–8), UART (69/70),
  LEDs (15–20), I²S (54–56), SDIO (80–85) – genau die Pins unserer `.cst`.
- **BL616** als Onboard-Debugger liefert ttyUSB0 (JTAG) + ttyUSB1 (Konsole).
- Die Stromversorgung macht aus 5 V die Domänen 1V0 (Kern), 3V3 (I/O) und gefilterte
  PLL-Rails; der **MS5351** liefert optionale Zusatztakte.
- Das **eingebettete SDRAM** ist im Gehäuse, nicht im Schaltplan.

Damit ist die Hardware vollständig: Überblick (1b), Silizium (H1) und nun der echte
Schaltplan (H2). Als Nächstes gießen wir Logik hinein (Teil II).
