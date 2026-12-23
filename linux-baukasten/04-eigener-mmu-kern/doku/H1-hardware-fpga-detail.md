# H1 – Die Hardware im Detail: Tang Nano 20K, Schaltplan und der GW2AR-FPGA

Dieses Kapitel geht einen Schritt tiefer als das Board-Kapitel
[1b](01b-board-detail.md) und die FPGA-Grundlagen aus [Kapitel 2](02-fpga-grundlagen.md).
Dort haben wir das Board *von außen* betrachtet (was sitzt drauf, welche Pins
nutzen wir) und *allgemein* erklärt, was ein FPGA ist (LUT, DFF, BSRAM, DSP).
Hier schauen wir **ins Silizium**: Wie ist die Logikzelle des GW2AR konkret
aufgebaut? Wie viele Register hängen an wie vielen LUT4? Was steckt in den 46
BSRAM-Blöcken und in den DSPs? Und wie sieht ein *vollständiger* Lehr-Schaltplan
des Moduls aus – mit Debugger-Chip, Taktpfad, den beiden eingebetteten Dies und
der Stromversorgung?

> 💡 **Lesehinweis.** Wo eine Zahl aus unseren eigenen Builds oder aus [1b](01b-board-detail.md)
> stammt, steht sie ohne Zusatz. Wo ein Wert aus dem Hersteller-Datenblatt der
> GW2A-Familie kommt und wir ihn nicht selbst gemessen haben, steht ausdrücklich
> **„Richtwert"** bzw. **„laut Datenblatt"**. Nichts in diesem Kapitel ist frei
> erfunden – im Zweifel ist der Wert als Richtwert gekennzeichnet.

---

## H1.1 Das Modul auf einen Blick

Das **Sipeed Tang Nano 20K** ist ein etwa 5 × 2 cm großes Entwicklungsboard. Sein
Zentrum ist das FPGA **Gowin GW2AR-LV18QN88C8/I7** (Familie **GW2A-18C**, Gehäuse
QN88 mit 88 Pins). Das Besondere dieses Bausteins steckt schon im Namen: Das „R"
in **GW2A*R*** bedeutet, dass im selben Gehäuse neben dem FPGA-Die noch ein
zweites Die sitzt – ein **64-Mbit-SDR-SDRAM** (8 MByte). Man bekommt also FPGA
*und* Arbeitsspeicher in einem Bauteil.

Rund um das FPGA gruppiert das Board alles, was ein kleiner Computer braucht:

| Baustein | Funktion | Im Projekt |
|----------|----------|------------|
| GW2AR-18C | FPGA + eingebettetes SDRAM | der ganze SoC (CPU, Bus, Peripherie) |
| eingebettetes SDRAM | 8 MB, 2M × 32, 4 Bänke | Haupt-RAM (via „magische" Pins) |
| SPI-Flash (extern) | nichtflüchtiger Bitstream-Speicher | dauerhaftes Flashen (`-f`) |
| BL616 Debug-MCU | USB ⇄ JTAG + USB ⇄ UART-Brücke | Flashen (ttyUSB0), Konsole (ttyUSB1) |
| 27-MHz-Oszillator | Referenztakt | `clk27`, Quelle aller abgeleiteten Takte |
| USB-C-Buchse | Strom + Daten (ein Kabel genügt) | Versorgung + Programmierung + Konsole |
| 6 LEDs / 2 Taster / RGB-LED | Statusanzeige, Eingabe, WS2812 | Lauflicht, optionaler Reset/User-Button |
| 2 × 20-Pin-Header | ~40 GPIO (3,3 V) | UART, PS/2, SPI, I²C, I²S, CAN … |
| HDMI-Buchse | 4 TMDS-Paare aus dem FPGA | Grafik-/Textausgabe |
| microSD-Slot | Karte über SPI/SD | optionaler Massenspeicher |

📐 **Blockbild – das ganze Modul als Mermaid-Graph:**

```mermaid
graph TB
  USB["USB-C<br/>5 V + Daten"] --> PWR["Spannungsregler<br/>3,3 V · 1,2 V"]
  USB --> BL["BL616<br/>Debug-MCU"]
  PWR -->|Versorgung| FPGA
  BL -->|JTAG| FPGA
  BL -->|UART| FPGA
  OSC["27-MHz-<br/>Oszillator"] -->|clk27| FPGA

  subgraph GEH["GW2AR-18C (ein Gehäuse, zwei Dies)"]
    FPGA["FPGA-Logik<br/>LUT4 · DFF · BSRAM · DSP · rPLL"]
    SDR["SDRAM-Die<br/>64 Mbit · 2M×32"]
    FPGA <-->|magische Pins| SDR
  end

  FPGA <-->|SPI| FLASH["SPI-Flash<br/>(Bitstream)"]
  FPGA --> HDMI["HDMI<br/>4× TMDS"]
  FPGA --> LED["6 LEDs · RGB-LED"]
  BTN["2 Taster"] --> FPGA
  FPGA <--> HDR["2× 20-Pin-Header<br/>GPIO 3,3 V"]
  FPGA <-->|SPI/SD| SD["microSD"]
```

Die drei fett hervorzuhebenden Dinge, die dieses Modul so bequem machen: **ein
Kabel** (USB-C) für alles, **ein Chip** (GW2AR) für FPGA *und* RAM, und **ein
Takt** (27 MHz), aus dem die PLLs alles Weitere erzeugen.

---

## H1.2 Der vollständige Schaltplan (Lehr-Darstellung)

Das Blockbild aus [1b.2](01b-board-detail.md) zeigt die groben Blöcke. Hier
zeichnen wir die **Verbindungen und Spannungen** vollständiger – als
nachvollziehbaren *Lehr-Schaltplan*. Er ist funktional korrekt in dem, was wir im
Projekt belegen und messen; einzelne Detailwerte (exakte LDO-Typen, genaue
Flash-Größe) sind **plausible Richtwerte** und als solche markiert.

```
 ┌─────────────────────────────── Tang Nano 20K ──────────────────────────────────┐
 │                                                                                 │
 │   ╔═══════╗   5 V                                                               │
 │   ║ USB-C ║────┬───────────────► [LDO 3V3] ──┬──► VCCIO 3,3 V (I/O-Bänke)       │
 │   ╚═══╦═══╝    │                              └──► 3,3 V für BL616, Flash, SD   │
 │       ║ D+/D-  │                                                                │
 │       ║        └───────────────► [LDO 1V2] ─────► VCCINT 1,2 V (FPGA-Core)*     │
 │       ▼                                                     *Richtwert          │
 │   ┌────────────┐                                                                │
 │   │  BL616     │   JTAG (TCK/TMS/TDI/TDO)   ┌──────────────────────────────┐    │
 │   │  Debug-MCU │═══════════════════════════►│  FPGA  Konfigurations-Port   │    │
 │   │ (USB-Brücke)│  UART (TX/RX)             │                              │    │
 │   │            │───────────────────────────►│  Pin 69 (uart_tx)            │    │
 │   │  ttyUSB0 = JTAG                         │  Pin 70 (uart_rx)            │    │
 │   │  ttyUSB1 = UART (115200 8N1)            │                              │    │
 │   └────────────┘                            │        GW2AR-18C             │    │
 │                                             │  ┌───────────┐  ┌──────────┐ │    │
 │   ┌──────────────┐    clk27                 │  │  FPGA-    │  │  SDRAM   │ │    │
 │   │ 27-MHz-Oszi. │──────────────────────────►│ │  Logik    │◄►│  64 Mbit │ │    │
 │   └──────────────┘   Pin 4                   │  │ (Fabric)  │  │ 2M×32    │ │    │
 │                                             │  └─────┬─────┘  └──────────┘ │    │
 │                                             │        │  O_sdram_* (intern) │    │
 │                                             └────────┼─────────────────────┘    │
 │                                                      │ GPIO / dedizierte I/O    │
 │   ┌──────────┐  SPI (CS/CLK/MOSI/MISO)               │                          │
 │   │ SPI-Flash│◄──────────────────────────────────────┤                          │
 │   │ (Bitstr.)│                                        │                          │
 │   └──────────┘                                        │                          │
 │        ┌──────────┬──────────┬──────────┬──────────┬──┴───────┬──────────┐      │
 │        ▼          ▼          ▼          ▼          ▼          ▼          ▼      │
 │   ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ ┌────────┐ │
 │   │ HDMI   │ │ 6 LEDs │ │ RGB-LED│ │ 2 Tast.│ │ microSD│ │ Header │ │ Header │ │
 │   │ 4×TMDS │ │ 15–20  │ │ WS2812 │ │Reset/U │ │ SPI/SD │ │ links  │ │ rechts │ │
 │   └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ └────────┘ │
 │                                                                                 │
 └─────────────────────────────────────────────────────────────────────────────────┘

 Legende:  ═══ Mehrdrahtbus (JTAG/UART/SPI)     ──► einzelnes Signal / Richtung
           [LDO] Linearregler                   * Richtwert, nicht aus Projekt belegt
```

> ⚠️ **Lehr-Schaltplan, kein Produktionsschaltplan.** Die Topologie (USB-C →
> BL616 → JTAG+UART → FPGA; 27 MHz → Pin 4; FPGA ⇄ eingebettetes SDRAM; FPGA ⇄
> SPI-Flash; FPGA-I/O → Peripherie; 5 V → LDOs → 3,3 V/1,2 V) ist belegt bzw.
> funktional notwendig. Exakte Bauteiltypen der Regler und die genaue Flash-Größe
> sind **Richtwerte** – für das Verständnis des Datenflusses irrelevant, für einen
> Nachbau schlägt man sie im offiziellen Sipeed-Schaltplan nach.

Zwei Dinge sind an diesem Plan didaktisch wichtig:

1. **Der BL616 ist ein Doppelagent.** Ein einziger Chip erzeugt aus dem einen
   USB-Datenstrom *zwei* serielle Geräte am PC: `ttyUSB0` spricht JTAG (Flashen),
   `ttyUSB1` ist die UART-Konsole (115200 8N1). Deshalb ziehen sich diese beiden
   Gerätenamen durch das ganze Projekt.
2. **Das SDRAM hat keinen Draht nach außen.** Die Verbindung FPGA ⇄ SDRAM läuft
   *im Gehäuse* und taucht im Platinen-Schaltplan gar nicht als Leiterbahn auf.
   Das ist der Kern des „AR"-Tricks (siehe [H1.7](#h17-das-besondere-das-eingebettete-sdram-der-ar-teil)).

---

## H1.3 Ins Silizium: die Logikzelle des GW2AR

[Kapitel 2](02-fpga-grundlagen.md) hat LUT4 und DFF einzeln erklärt. Jetzt setzen
wir sie zu der Struktur zusammen, in der Gowin sie tatsächlich anordnet. Die
Hierarchie der GW2A-Familie heißt (von klein nach groß):

```
   LUT4 + DFF   →   CLS (Combinational Logic Slice)   →   CLU/Logikblock
   (1 Zelle)        (Richtwert: 2 LUT4 + 2 DFF)            (mehrere CLS)
```

📐 **Blockbild – eine Logikzelle (LUT4 + DFF):**

```
        A ─┐
        B ─┤   ┌──────────┐            ┌─────────────┐
        C ─┼──►│  LUT4    │─── comb ──►│  Mux        │──► Ausgang (kombinatorisch)
        D ─┘   │ (16-Bit- │            │ reg/komb?   │
               │  Tabelle)│       ┌───►│             │
               └──────────┘       │    └──────┬──────┘
                                  │           │
                                  │      ┌────▼────┐
   clk ───────────────────────────┼─────►│  DFF    │──► Ausgang (registriert, Q)
   (globales Taktnetz)            │      │  D → Q  │
                                  │      └─────────┘
                        optionale Rückkopplung /
                        Carry-Kette zum Nachbarn
```

Jede Zelle liefert also **wahlweise** einen *kombinatorischen* Ausgang (direkt aus
der LUT) **oder** einen *registrierten* Ausgang (durch das DFF getaktet) – oder
beides. Genau deshalb konnten wir in [Kapitel 2](02-fpga-grundlagen.md) sagen: Ein
Prozessor ist „ein Haufen DFFs plus LUT-Logik, die bestimmt, was bei der nächsten
Flanke in jedes Register wandert". Hier sieht man es im Baustein.

**Die Carry-Kette** (unten im Bild angedeutet) ist der Grund, warum Addierer auf
FPGAs effizient sind: Benachbarte Zellen reichen das Übertragsbit über eine
dedizierte, schnelle Leitung weiter, statt es durch normales Routing zu schicken.
Unser 32-Bit-ALU-Addierer nutzt diese Ketten – das ist mit ein Grund, warum der
Kern überhaupt auf ~38 MHz kommt.

**Die Zahlen für den GW2AR-18C** (Projektfakt für die LUT4-Summe, der Rest
abgeleitet bzw. Richtwert):

| Größe | Wert | Herkunft |
|-------|------|----------|
| LUT4 gesamt | **20.736** | Projektfakt (daher „20K") |
| DFF / Register | **15.552** | Richtwert, aus 1b.3 übernommen |
| Verhältnis DFF : LUT4 | ~0,75 (3 DFF je 4 LUT4) | ergibt sich aus obigen Zahlen |

> 💡 **Warum nicht ein DFF pro LUT4?** Nicht jede Logikfunktion muss registriert
> werden – viele LUTs liefern rein kombinatorische Zwischenergebnisse. Dass es
> *weniger* DFFs als LUTs gibt, ist bei FPGAs normal und für unseren mehrzykligen
> Kern völlig ausreichend: Wir landen bei rund 28 % LUT4-Auslastung und bleiben
> auch bei den Registern deutlich im grünen Bereich.

---

## H1.4 Block-RAM (BSRAM): die 46 Speicherblöcke

Reine LUT+DFF-Logik ist für *große* Speicher viel zu teuer (siehe die
„149-%-Falle" in [Kapitel 2.5](02-fpga-grundlagen.md)). Dafür hat der GW2AR
**fertige Speicherblöcke**: das **BSRAM** (Block-Static-RAM).

| Eigenschaft | Wert | Herkunft |
|-------------|------|----------|
| Anzahl BSRAM-Blöcke | **46** | Projektfakt |
| Größe je Block | **18 kbit** (Richtwert) | Datenblatt GW2A-Familie |
| Gesamt-BSRAM | ~828 kbit ≈ 103 KByte (Richtwert) | 46 × 18 kbit |
| In unserem SoC genutzt | **8 von 46** | Projektfakt (Boot-RAM, Puffer) |

Ein einzelner BSRAM-Block lässt sich je nach Design unterschiedlich „formen"
(z. B. als tiefer-schmaler oder flacher-breiter Speicher) – die Gesamtkapazität je
Block bleibt der Richtwert 18 kbit. Für uns zählt vor allem: **Boot-RAM gehört ins
BSRAM, nicht in LUTs.**

📐 **Blockbild – ein BSRAM als Dual-Port-Speicher:**

```
          Schreib-Port                         Lese-Port
   wr_addr ─►┌──────────────────────────────┐◄─ rd_addr
   wr_data ─►│   BSRAM-Block (≈18 kbit)     │─► rd_data
   wr_en   ─►│   getaktet, synchron         │◄─ rd_clk
   wr_clk  ─►└──────────────────────────────┘
```

> ⚠️ **Die Lektion aus Kapitel 14 – hier noch einmal am Silizium.** Unser 16-KB-
> Boot-RAM wurde zunächst aus LUTs „nachgebaut" (verteiltes RAM) → 149 %
> Auslastung, passte nicht. Erst als der Lese-Port in einem eigenen Always-Block
> *jeden Takt bedingungslos* las, bildeten die Werkzeuge ihn auf **8 echte
> BSRAM-Blöcke** ab und die LUT-Auslastung fiel auf 27–28 %. Dieselbe Hardware,
> zwei völlig verschiedene Ergebnisse – je nachdem, ob man die Spezialblöcke
> trifft. Details in [Kapitel 14](14-soc-top.md).

Wir haben also noch **38 von 46** BSRAM-Blöcken frei – reichlich Reserve für
Video-RAM, Zeichen-ROMs oder FIFO-Puffer der Peripherie.

---

## H1.5 DSP-Blöcke: die Hardware-Multiplizierer

Multiplikation aus LUTs zu bauen ist ebenfalls teuer. Der GW2AR hat dafür
**DSP-Blöcke** mit fertigen Multiplizierern. Für uns ist der wichtigste der
**MULT36X36** – ein 36×36-Bit-Multiplizierer, der sich auch in kleinere Breiten
(z. B. 2×18×18) aufteilen lässt.

| Eigenschaft | Wert | Herkunft |
|-------------|------|----------|
| DSP-Blöcke gesamt | **48** | aus 1b.3 (Richtwert der Familie) |
| Multiplizierertyp | MULT36X36 u. a. | Projektfakt (so inferiert) |
| In unserem SoC genutzt | für die **M-Extension** (`mul`) | Projektfakt |

Unsere RISC-V-**M-Extension** (Multiplikation/Division) bildet die
Hardware-Multiplikation auf genau so einen DSP-Block ab, statt sie aus Hunderten
von LUTs zu bauen. Das spart Logik *und* bringt Takt. Der Weg dorthin – wie man
Verilog so schreibt, dass die Werkzeuge einen `MULT36X36` einsetzen – steht in
[Vertiefung V10](V10-m-extension-detail.md) und [Kapitel 8](08-m-extension.md).

```
   rs1 (32 Bit) ─►┌────────────────────┐
                  │   DSP: MULT36X36   │─► Produkt (64 Bit) ─► Register
   rs2 (32 Bit) ─►└────────────────────┘
                  (ein Block statt ~hunderte LUTs)
```

---

## H1.6 Takt und PLLs: aus 27 MHz wird alles

Der GW2AR hat mehrere **rPLL** (reconfigurable PLL) zur Taktaufbereitung. Eine PLL
nimmt eine Eingangsfrequenz (`FCLKIN`) und erzeugt daraus höhere oder andere
Frequenzen durch Multiplizieren/Teilen – ohne separaten zweiten Oszillator.

| Eigenschaft | Wert | Herkunft |
|-------------|------|----------|
| rPLL-Blöcke | **2** | aus 1b.3 |
| Eingang `FCLKIN` | **27 MHz** (Pin 4, `clk27`) | Projektfakt |
| In unserem SoC genutzt | **1 rPLL** | Projektfakt |

📐 **Blockbild – Taktbaum von 27 MHz zu den Verbrauchern:**

```
                         ┌────────── rPLL (1 von 2) ──────────┐
   27 MHz  ──► FCLKIN ──►│  ×M / ÷N   (konfigurierbar)        │
   (Pin 4)               └──────┬─────────────┬───────────────┘
                                │             │
                         ┌──────▼─────┐  ┌────▼───────┐    (27 MHz direkt)
                         │ Systemtakt │  │ SDRAM-Takt │    └─► clk27 → Logik,
                         │ (CPU/Bus)  │  │            │        die bei 27 MHz
                         └────────────┘  └────────────┘        laufen darf
```

27 MHz ist bewusst gewählt: Daraus lassen sich per PLL gängige Pixeltakte für
Video erzeugen (z. B. 25,2 MHz oder 74,25 MHz als Richtwerte für HDMI-Modi). Die
genaue Konfiguration der rPLL – Multiplikator, Teiler, Phasen – behandelt
[Vertiefung V9](V9-pll-takt-detail.md). Für den SoC selbst reicht ein Takt deutlich unter
der fmax von ~38 MHz; wir fahren den Kern mit den **27 MHz** des Boards, also mit
Sicherheitsabstand (vgl. die 60-MHz-Falle in [Kapitel 2.4](02-fpga-grundlagen.md)).

---

## H1.7 Das Besondere: das eingebettete SDRAM (der „AR"-Teil)

Hier liegt der eigentliche Clou dieses Chips. Normalerweise ist RAM ein separater
Baustein neben dem FPGA, mit vielen Leiterbahnen dazwischen (Adress-, Daten-,
Steuerbus). Der **GW2A*R*** bringt das SDRAM-Die **im selben Gehäuse** mit, bereits
intern mit dem FPGA-Die verdrahtet.

| Eigenschaft | Wert | Herkunft |
|-------------|------|----------|
| Kapazität | **64 Mbit = 8 MByte** | Projektfakt |
| Organisation | **2M × 32 Bit** | Projektfakt |
| Bänke | **4** | Projektfakt |
| Typ | SDR-SDRAM (Single Data Rate) | Projektfakt |
| Anschluss | „magische" Pins `O_sdram_*` / `IO_sdram_dq[31:0]` | Projektfakt |

📐 **Blockbild – zwei Dies, ein Gehäuse:**

```
   ┌──────────────────── GW2AR-18C (Gehäuse QN88) ────────────────────┐
   │                                                                   │
   │   ┌───────────────────────┐        ┌───────────────────────────┐ │
   │   │     FPGA-Die          │        │       SDRAM-Die           │ │
   │   │  LUT4 · DFF · BSRAM   │        │   64 Mbit (8 MB)          │ │
   │   │  DSP · rPLL · IOB     │        │   2M × 32, 4 Bänke        │ │
   │   │                       │        │                           │ │
   │   │  SDRAM-Controller ────┼───┐    │  ┌─────────────────────┐  │ │
   │   │   (unser Verilog)     │   │    │  │ O_sdram_clk / _cke  │  │ │
   │   └───────────────────────┘   │    │  │ O_sdram_cs/_ras/... │  │ │
   │                               └───►│  │ O_sdram_addr[...]   │  │ │
   │     intern verdrahtet              │  │ IO_sdram_dq[31:0]   │  │ │
   │     (KEINE Leiterbahn              │  └─────────────────────┘  │ │
   │      auf der Platine,              └───────────────────────────┘ │
   │      KEINE .cst-Zuordnung)                                        │
   └───────────────────────────────────────────────────────────────────┘
```

Zwei Konsequenzen, die man kennen muss:

- **Keine Constraints für die SDRAM-Pins.** Die Signale `O_sdram_*` und
  `IO_sdram_dq` tauchen **nicht** in unseren `.cst`-Dateien auf. Die
  himbaechel-Toolchain weiß beim `--device GW2AR-LV18QN88C8/I7`, wo das Die sitzt,
  und verdrahtet sie automatisch. Wer sie versehentlich doch in die `.cst`
  schreibt, bekommt Ärger.
- **Die 32 Datenleitungen sind bidirektional.** `IO_sdram_dq[31:0]` kann senden
  *und* empfangen. Unser SDRAM-Controller erzeugt dafür **32 Tristate-Treiber
  (IOBUFs)** – ein Ausgang, der sich abschalten kann, damit das SDRAM beim Lesen
  selbst treiben darf (vgl. [Kapitel 2.6](02-fpga-grundlagen.md)).

> 💡 **Warum das praktisch ist.** Für unseren Computer ist das SDRAM der
> Haupt-Arbeitsspeicher (Boot, Daten, später Linux-Image). Ohne das „AR" müssten
> wir ein externes RAM-Modul anschließen und 50+ Signale sauber routen. So
> bekommen wir 8 MB „geschenkt" – der Preis ist die 8-MB-Grenze, der härteste
> Gegner beim Linux-Boot ([Kapitel 18](18-linux-anforderungen.md)). Wie der
> Controller das Timing (Refresh, Bankwechsel, CAS-Latenz) bedient, steht in
> [Kapitel 13](13-sdram.md) und [Code-Durchgang K6](K6-code-sdram32.md).

---

## H1.8 I/O-Bänke, Pegel und die Pins, die wir belegen

Am Rand des FPGA-Die sitzen die **I/O-Blöcke (IOB)**, gruppiert in **I/O-Bänke**.
Jede Bank hat eine eigene Versorgungsspannung `VCCIO`, die den I/O-**Pegel**
festlegt. Auf dem Tang Nano 20K sind die nutzbaren Header auf **3,3 V (LVCMOS33)**
ausgelegt; die HDMI-Pins fahren als differenzielles **TMDS**.

| Signal(e) | Pin(s) | Richtung | Pegel |
|-----------|--------|----------|-------|
| `clk27` | 4 | Eingang | LVCMOS33 |
| `uart_tx_pin` | 69 | Ausgang | LVCMOS33 |
| `uart_rx_pin` | 70 | Eingang | LVCMOS33 (Pullup) |
| `led[0..5]` | 15–20 | Ausgang (aktiv-low) | LVCMOS33 |
| `ps2_clk` / `ps2_data` | 71 / 72 | bidirektional | LVCMOS33 (Pullup) |
| HDMI TMDS clk/d0/d1/d2 | 33/34, 35/36, 37/38, 39/40 | Ausgang (diff.) | TMDS |
| `O_sdram_*` / `IO_sdram_dq` | — | — | **„magisch", keine .cst** |

> ⚠️ **Zwei Pin-Welten.** Alles, was aus dem Gehäuse *heraus* soll (Takt, UART,
> LEDs, HDMI, Header), bekommt in der `.cst` eine feste Pin-Nummer und einen
> Pegel. Alles, was zum *eingebetteten* SDRAM geht, wird von der Toolchain
> verdrahtet und steht **nicht** in der `.cst`. Diese Trennung sauber im Kopf zu
> haben, erspart stundenlange Fehlersuche.

---

## H1.9 Wie unser Projekt den Chip ausnutzt

Jetzt die Gesamtschau: Was von all diesen Ressourcen verbraucht unser SoC
tatsächlich? Die Zahlen stammen aus unseren eigenen Builds (yosys `synth_gowin` +
`nextpnr-himbaechel`) bzw. aus [1b](01b-board-detail.md).

| Ressource | Vorhanden | Genutzt | Auslastung | Herkunft |
|-----------|-----------|---------|------------|----------|
| LUT4 | 20.736 | ~5.800 | **~28 %** | Projektfakt |
| DFF/Register | 15.552 (Richtwert) | moderat | im grünen Bereich | abgeleitet |
| BSRAM (18 kbit) | 46 | **8** | ~17 % | Projektfakt |
| DSP (MULT36X36) | 48 | für `mul` (M-Ext.) | gering | Projektfakt |
| rPLL | 2 | **1** | 50 % | Projektfakt |
| eingebettetes SDRAM | 8 MB | 8 MB (ganz) | Haupt-RAM | Projektfakt |
| fmax (Kern) | — | **~38 MHz** | bei 27 MHz betrieben | Projektfakt |

📐 **Auslastungsbild – was belegt ist, was frei bleibt:**

```
   LUT4    [██████████░░░░░░░░░░░░░░░░░░░░░░░░░░]  ~28 %  (5,8k / 20.736)
   BSRAM   [██████░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]  ~17 %  (8 / 46)
   rPLL    [██████████████████░░░░░░░░░░░░░░░░░░]   50 %  (1 / 2)
   DSP     [██░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░]  gering (M-Extension)
   SDRAM   [██████████████████████████████████]   100 % (8 MB als Haupt-RAM)
```

Die Botschaft: **Logik ist reichlich da** (fast drei Viertel der LUT4 und 38 von
46 BSRAM frei), aber **der Arbeitsspeicher ist der Engpass**. Alle späteren
Ausbaustufen – mehr Peripherie, Video-RAM, größere Programme – kosten uns Logik,
die wir haben; das 8-MB-SDRAM dagegen ist der harte Deckel.

📐 **Datenflussbild unseres SoC im Chip (Mermaid):**

```mermaid
graph LR
  subgraph FPGA["FPGA-Die (GW2AR-18C)"]
    CPU["RISC-V-Kern<br/>LUT4 + DFF + DSP"]
    BOOT["Boot-RAM<br/>8× BSRAM"]
    BUS["System-Bus"]
    SDC["SDRAM-Controller<br/>32× IOBUF"]
    PLL["rPLL<br/>27 MHz → sys"]
    UART["UART<br/>Pin 69/70"]
    CPU <--> BUS
    BOOT <--> BUS
    BUS <--> SDC
    BUS <--> UART
    PLL -.Takt.-> CPU
    PLL -.Takt.-> BUS
  end
  SDC <==>|magische Pins| RAM["SDRAM-Die<br/>8 MB"]
  UART <-->|ttyUSB1| PC["PC-Konsole"]
```

---

## H1.10 Flashen: SRAM-Konfiguration vs. SPI-Flash

Zum Schluss der Weg, wie unser Bitstream in den Chip kommt – denn das FPGA ist
**flüchtig**: Seine Konfiguration (die LUT-Inhalte, das Routing) liegt in internem
Konfigurations-SRAM und ist nach dem Ausschalten weg. Es gibt zwei Ziele:

| Ziel | Werkzeug/Befehl | Verhalten |
|------|-----------------|-----------|
| **Konfigurations-SRAM** | `openFPGALoader -b tangnano20k` | sofort aktiv, aber **flüchtig** (weg nach Power-off) |
| **SPI-Flash** | `openFPGALoader -b tangnano20k -f` | **dauerhaft**: FPGA lädt beim Einschalten selbst aus dem Flash |

```
   Build (.fs)
       │
       ├─►  -b tangnano20k      ──► Konfig-SRAM ──► FPGA läuft (bis Strom weg)
       │    (JTAG via BL616,         (flüchtig)
       │     ttyUSB0)
       │
       └─►  -b tangnano20k -f   ──► SPI-Flash ──► beim Einschalten lädt
            (JTAG via BL616)         (dauerhaft)    das FPGA sich selbst
```

> 💡 **Arbeitsweise im Projekt.** Während der Entwicklung flashen wir ins **SRAM**
> (schnell, kein Verschleiß des Flash). Ist ein Stand „fertig", kommt er mit `-f`
> ins **SPI-Flash**, damit das Board auch ohne PC nach dem Einschalten von selbst
> den SoC hochfährt. Beide Wege laufen über den **JTAG-Pfad des BL616**
> (`ttyUSB0`); die Konsole liegt davon getrennt auf `ttyUSB1`.

---

## H1.11 Zusammenfassung

- Das **Tang Nano 20K** ist ein kompletter kleiner FPGA-Rechner um den
  **GW2AR-LV18QN88C8/I7** (Familie **GW2A-18C**), mit allem über **ein USB-C-Kabel**.
- Der **Lehr-Schaltplan** zeigt den ganzen Datenfluss: USB-C → **BL616** →
  JTAG + UART → FPGA; **27 MHz** → Pin 4; FPGA ⇄ **eingebettetes SDRAM**; FPGA ⇄
  **SPI-Flash**; FPGA-I/O → LEDs/Taster/Header/HDMI; **5 V → LDOs → 3,3 V/1,2 V**
  (Spannungswerte als Richtwerte).
- Im **Silizium** besteht der Chip aus LUT4+DFF-Zellen (**20.736 LUT4**, ~15.552
  DFF als Richtwert), **46 BSRAM** (je 18 kbit, Richtwert), **48 DSP**
  (`MULT36X36`) und **2 rPLL** (`FCLKIN` 27 MHz).
- Das **„AR"-Besondere**: ein **64-Mbit-SDRAM** (8 MB, 2M×32, 4 Bänke) im selben
  Gehäuse, über **„magische" Pins** `O_sdram_*`/`IO_sdram_dq` ohne `.cst`
  angebunden – geschenkter Arbeitsspeicher, aber zugleich der harte 8-MB-Deckel.
- Unser SoC nutzt davon **~28 % LUT4, 8/46 BSRAM, 1 rPLL, DSP für `mul`**, läuft
  bei **27 MHz** (fmax ~38 MHz) und belegt das **ganze SDRAM** als Haupt-RAM.
- Geflasht wird über den **BL616-JTAG-Pfad**: `-b tangnano20k` ins flüchtige SRAM,
  `-f` dauerhaft ins SPI-Flash.

Mit diesem genauen Bild des Bausteins im Kopf verstehen wir in den folgenden
Kapiteln jede Auslastungszahl und jede Timing-Entscheidung als das, was sie ist:
der Umgang mit *diesem konkreten Silizium*.

---

*Querverweise: Board-Überblick [1b](01b-board-detail.md) · FPGA-Grundlagen
[Kapitel 2](02-fpga-grundlagen.md) · SDRAM [Kapitel 13](13-sdram.md)/[K6](K6-code-sdram32.md) ·
M-Extension/DSP [Kapitel 8](08-m-extension.md)/[V10](V10-m-extension-detail.md) ·
PLL/Takt [V9](V9-pll-takt-detail.md) · SoC-Top & fmax [Kapitel 14](14-soc-top.md).*
