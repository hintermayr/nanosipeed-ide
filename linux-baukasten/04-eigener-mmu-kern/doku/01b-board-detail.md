# Kapitel 1b – Das Tang Nano 20K im Detail

Bevor wir Logik in das FPGA gießen, lohnt ein genauer Blick auf das **Board**: Was
sitzt darauf, wie hängt alles zusammen, welche Anschlüsse nutzen wir? Dieses
Kapitel ist das Datenblatt in verständlicher Form – mit Blockschaltplan, Pinout und
allen Infos, die man im Projekt braucht.

## 1b.1 Überblick: ein kompletter FPGA-Rechner für ~20 €

Das **Sipeed Tang Nano 20K** ist ein kleines Entwicklungsboard (ca. 5 × 2 cm) rund
um das FPGA **Gowin GW2AR-LV18QN88C8/I7** (kurz GW2AR-18C). „20K" steht für die
~20.000 Logikzellen. Es bringt alles mit, was wir für einen eigenen Computer
brauchen: FPGA, **8 MB SDRAM**, Takt, serielle Schnittstelle, HDMI, LEDs, Tasten,
microSD und viele GPIOs – über eine einzige USB-C-Buchse mit Strom versorgt und
programmiert.

## 1b.2 Der Blockschaltplan

```
                       ┌──────────────────── Tang Nano 20K ────────────────────┐
                       │                                                        │
   USB-C ──► 5V ──► [Regler 3V3/1V2] ──► Versorgung aller Bausteine            │
     │                                                                          │
     └──► [BL616 Debug-MCU] ──┬── JTAG ──────────► FPGA (Konfiguration)         │
          (USB-Bridge)        └── UART ──────────► FPGA Pin 69/70 (Konsole)     │
                                                                                │
   27-MHz-Oszillator ─────────────────────────────► FPGA Pin 4 (clk27)         │
                                                                                │
   ┌──────────────── GW2AR-18C (im Gehäuse) ───────────────┐                   │
   │   ┌───────────┐          ┌──────────────┐             │                   │
   │   │  FPGA-    │◄────────►│  8 MB SDRAM   │  (magische  │                   │
   │   │  Logik    │  O_sdram │  2M × 32 Bit  │   Pins)     │                   │
   │   └─────┬─────┘          └──────────────┘             │                   │
   │         │ GPIO / dedizierte Pins                      │                   │
   └─────────┼──────────────────────────────────────────────┘                 │
             │                                                                  │
   ┌─────────┼───────────┬──────────┬──────────┬──────────┬──────────┐        │
   │ HDMI    │ 6 LEDs     │ 2 Tasten │ microSD  │ 2× 20-Pin│ RGB-LED  │        │
   │ (TMDS)  │ (Pin15-20) │ (Reset/  │ (SPI/SD) │ Header   │ (WS2812) │        │
   │         │            │  User)   │          │ (GPIO)   │          │        │
   └─────────┴────────────┴──────────┴──────────┴──────────┴──────────┘        │
                       └────────────────────────────────────────────────────────┘
```

## 1b.3 Das FPGA: GW2AR-18C

Das Herz des Boards. Die für uns relevanten Ressourcen (vgl. [Kapitel 2](02-fpga-grundlagen.md)):

| Ressource | Menge | Unsere Nutzung |
|-----------|-------|----------------|
| LUT4 (Logikzellen) | 20.736 | gesamte Logik (CPU ~5,6k) |
| Flipflops (DFF) | 15.552 | alle Register/Zustände |
| Block-RAM (BSRAM) | 46 × 18 Kbit | Boot-RAM, Video-RAM, Puffer |
| DSP-Blöcke | 48 | Hardware-Multiplizierer |
| PLL (rPLL) | 2 | Takterzeugung (SDRAM, HDMI) |
| Gehäuse | QN88 (88 Pins) | – |

**Besonderheit:** Im selben Gehäuse sitzt ein **64-Mbit-SDR-SDRAM-Die (8 MB,
2M×32)**, intern verdrahtet ([Kapitel 13](13-sdram.md)). Dazu kommt ein externer
**SPI-Flash** auf dem Board, in dem der Bitstream dauerhaft liegen kann.

## 1b.4 Takt: 27 MHz

Ein Quarzoszillator liefert **27 MHz** an **FPGA-Pin 4** (im Design `clk27`). Davon
leiten wir über die PLLs alle anderen Takte ab (Systemtakt, SDRAM-Takt,
Pixeltakt). 27 MHz ist kein Zufall: Es teilt sich gut für Videoauflösungen
(25,2 MHz / 74,25 MHz lassen sich daraus per PLL erzeugen).

## 1b.5 Programmieren & Konsole: der BL616

Eine kleine Debug-MCU (**BL616** von Bouffalo Lab) hängt an der USB-C-Buchse und
stellt dem PC **zwei** Funktionen bereit:
- **JTAG** zum Laden des Bitstreams (am PC als `/dev/ttyUSB0`),
- **UART** als serielle Konsole zum FPGA (am PC als `/dev/ttyUSB1`, 115200 8N1).

Darum sprechen wir im ganzen Projekt von „ttyUSB0 = Flashen, ttyUSB1 = Konsole".
`openFPGALoader` nutzt den JTAG-Pfad, `picocom`/unsere Upload-Skripte den UART.

## 1b.6 Die Anschlüsse im Einzelnen

| Anschluss | Beschreibung | Im Projekt genutzt für |
|-----------|--------------|------------------------|
| **USB-C** | Strom + JTAG + UART (über BL616) | Flashen, Konsole, Kernel-/Python-Upload |
| **HDMI** | TMDS-Video (DVI-kompatibel) aus dem FPGA | Grafik-/Text-Ausgabe (Retro-Demos, [E3](E3-grafik-tastatur-sd.md)) |
| **6 LEDs** | Pins 15–20, aktiv-low | Statusanzeige, LED-Lauflicht |
| **2 Tasten** | Reset + User-Button | optional (wir nutzen internen Power-On-Reset) |
| **microSD** | SD-Karte über SPI/SD-Modus | Massenspeicher-Option ([E3](E3-grafik-tastatur-sd.md)) |
| **2× 20-Pin-Header** | viele GPIOs (3,3 V) | UART (69/70), PS/2, CAN, SPI, I2C, I2S … |
| **RGB-LED** | adressierbare LED (WS2812) | Spielerei |

## 1b.7 Das Pinout, das wir wirklich verwenden

Aus den Constraints-Dateien (`.cst`) des Projekts – die Pins, die unsere Designs
belegen:

| Signal | Pin | Richtung | Pegel |
|--------|-----|----------|-------|
| `clk27` (27 MHz Takt) | 4 | Eingang | LVCMOS33 |
| `uart_tx_pin` | 69 | Ausgang | LVCMOS33 |
| `uart_rx_pin` | 70 | Eingang | LVCMOS33 (Pullup) |
| `led[0]`…`led[5]` | 15–20 | Ausgang | LVCMOS33 |
| `ps2_clk` / `ps2_data` | 71 / 72 | – | LVCMOS33 (Pullup) |
| HDMI TMDS (clk/d0/d1/d2) | 33/34, 35/36, 37/38, 39/40 | Ausgang (diff.) | TMDS |
| SDRAM (`O_sdram_*`) | – | – | „magisch", **keine** CST nötig |

⚠️ **Wichtig:** Die SDRAM-Pins tauchen **nicht** in der `.cst` auf – die Toolchain
verdrahtet sie automatisch ans eingebettete Die ([Kapitel 13](13-sdram.md)). Für
CAN/SPI/I2C/I2S und die Grafik nutzt man freie Header-Pins, die man im `.cst` selbst
zuordnet.

## 1b.8 Stromversorgung

Alles läuft über die **USB-C-5V**. On-Board-Regler erzeugen die FPGA-Spannungen
(typisch 1,2 V Core, 3,3 V I/O). Der Verbrauch unserer Designs ist gering (wenige
100 mA) – ein normaler USB-Port genügt.

## 1b.9 Was das Board (noch) nicht hat

Ehrlichkeit gehört dazu:
- **Kein Ethernet-PHY** – Netzwerk bräuchte externe Hardware ([E3](E3-grafik-tastatur-sd.md)).
- **Kein Audio-DAC** – I2S gibt das digitale Signal aus, ein DAC-Modul ist extern.
- **Kein CAN-Transceiver** – die CAN-Logik ist im FPGA, der Buspegel-Treiber ist
  extern ([E1](E1-can-canopen.md)).
- **Nur 8 MB RAM** – der härteste Gegner beim Linux-Boot ([Kapitel 18](18-linux-anforderungen.md)).

## 1b.10 Zusammenfassung

- Das **Tang Nano 20K** vereint FPGA (GW2AR-18C), **8 MB SDRAM**, 27-MHz-Takt,
  USB-C (JTAG+UART über BL616), HDMI, LEDs, Tasten, microSD und viele GPIOs.
- Programmiert/bedient wird es über **ttyUSB0 (JTAG)** und **ttyUSB1 (Konsole)**.
- Die **SDRAM-Pins sind magisch** (keine CST); Takt an Pin 4, UART an 69/70, LEDs
  15–20.
- Für CAN/SPI/I2C/I2S/Grafik nutzt man freie Header-Pins (+ externe Treiber/DACs).

Mit diesem Board-Wissen im Rücken geht es weiter zu den FPGA-Grundlagen.

---

*Weiter mit [Kapitel 2 – Wie ein FPGA funktioniert](02-fpga-grundlagen.md).*
