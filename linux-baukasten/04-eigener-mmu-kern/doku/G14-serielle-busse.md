# G14 – Serielle Schnittstellen und Busse im Vergleich

Unser RISC-V redet auf vielerlei Weise mit der Außenwelt: Er gibt eine Konsole aus
(UART), liest einen Flash-Baustein (SPI), fragt einen Sensor ab (I2C), fährt einen
Feldbus (CAN) und gibt Töne aus (I2S). Alle fünf dieser Schnittstellen gibt es im
Projekt **wirklich** – als eigene Verilog-Cores mit verifizierten Treibern. Dieses
Kapitel steht eine Ebene **über** den konkreten Cores: Es ordnet die fünf Busse in
ein gemeinsames Bild ein, erklärt die Grundprinzipien seriell vs. parallel, und
gibt eine Entscheidungshilfe, *welcher* Bus *wofür* der richtige ist.

💡 **Abgrenzung.** G14 ist die **vergleichende Konzept-Ebene** – die Begriffe und
Kompromisse, die in jedem Technik-Lehrbuch stehen. Die bit-genauen Cores stehen
woanders und werden hier nur **verwiesen**, nicht wiederholt:

| Bus | Core/Code im Projekt | Kapitel |
|-----|----------------------|---------|
| UART | `uart_tx.v`, `uart_rx.v`, RX-FIFO | [K11](K11-code-uart.md) |
| SPI  | `spi_master.v` (+ Flash, SD) | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)–[K9](K9-code-ethernet.md) |
| I2C  | `i2c_master.v` (+ Slave-Modell) | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md) |
| CAN  | `can_tx.v`, `can_rx.v`, `can_mac.v` | [E1](E1-can-canopen.md) |
| I2S  | `i2s_tx.v` | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md) |

## G14.1 Warum überhaupt seriell?

Daten lassen sich grundsätzlich auf zwei Arten übertragen:

- **Parallel:** Alle Bits eines Wortes liegen gleichzeitig auf je einer eigenen
  Leitung. Ein 8-Bit-Wort braucht 8 Datenleitungen plus Takt – der Weg innerhalb
  des CPU-Kerns, zwischen Registern und ALU, ist genau so gebaut.
- **Seriell:** Die Bits laufen **nacheinander** über eine einzige Leitung. Ein Byte
  dauert dann mindestens 8 Bitzeiten, kommt aber mit weit weniger Drähten aus.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 200" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f" font-size="13">parallel &#8211; 8 Bit gleichzeitig</text>
  <g stroke="#3a5a8c" stroke-width="1.8">
    <line x1="60" y1="45" x2="235" y2="45"/>
    <line x1="60" y1="62" x2="235" y2="62"/>
    <line x1="60" y1="79" x2="235" y2="79"/>
    <line x1="60" y1="96" x2="235" y2="96"/>
    <line x1="60" y1="113" x2="235" y2="113"/>
    <line x1="60" y1="130" x2="235" y2="130"/>
    <line x1="60" y1="147" x2="235" y2="147"/>
    <line x1="60" y1="164" x2="235" y2="164"/>
  </g>
  <g fill="#3a5a8c">
    <path d="M235,41 L246,45 L235,49 Z"/>
    <path d="M235,58 L246,62 L235,66 Z"/>
    <path d="M235,75 L246,79 L235,83 Z"/>
    <path d="M235,92 L246,96 L235,100 Z"/>
    <path d="M235,109 L246,113 L235,117 Z"/>
    <path d="M235,126 L246,130 L235,134 Z"/>
    <path d="M235,143 L246,147 L235,151 Z"/>
    <path d="M235,160 L246,164 L235,168 Z"/>
  </g>
  <g fill="#10233f" text-anchor="end">
    <text x="52" y="49">D0</text>
    <text x="52" y="66">D1</text>
    <text x="52" y="83">D2</text>
    <text x="52" y="100">D3</text>
    <text x="52" y="117">D4</text>
    <text x="52" y="134">D5</text>
    <text x="52" y="151">D6</text>
    <text x="52" y="168">D7</text>
  </g>
  <text x="20" y="190" fill="#10233f">8 Leitungen + Takt &#183; kurze, gleich lange Strecke</text>
  <text x="380" y="20" fill="#10233f" font-size="13">seriell &#8211; 8 Bit nacheinander</text>
  <text x="380" y="82" fill="#10233f">eine Leitung:</text>
  <rect x="380" y="92" width="240" height="26" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <g stroke="#1a3a6b" stroke-width="1">
    <line x1="410" y1="92" x2="410" y2="118"/>
    <line x1="440" y1="92" x2="440" y2="118"/>
    <line x1="470" y1="92" x2="470" y2="118"/>
    <line x1="500" y1="92" x2="500" y2="118"/>
    <line x1="530" y1="92" x2="530" y2="118"/>
    <line x1="560" y1="92" x2="560" y2="118"/>
    <line x1="590" y1="92" x2="590" y2="118"/>
  </g>
  <g fill="#10233f" text-anchor="middle">
    <text x="395" y="109">b0</text>
    <text x="425" y="109">b1</text>
    <text x="455" y="109">b2</text>
    <text x="485" y="109">b3</text>
    <text x="515" y="109">b4</text>
    <text x="545" y="109">b5</text>
    <text x="575" y="109">b6</text>
    <text x="605" y="109">b7</text>
  </g>
  <line x1="620" y1="105" x2="650" y2="105" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M650,101 L661,105 L650,109 Z" fill="#3a5a8c"/>
  <text x="380" y="140" fill="#10233f">8 Bitzeiten &#183; wenige Pins, lange Strecke,</text>
  <text x="380" y="156" fill="#10233f">kein Flattern zwischen Leitungen</text>
</svg>

Für die Verbindung zwischen **Chips** oder gar **Geräten** hat sich seriell fast
überall durchgesetzt. Die Gründe:

- **Pin-Zahl.** Pins sind teuer – am FPGA, am Mikrocontroller, am Steckverbinder.
  Zwei Leitungen (I2C) statt eines 16-Bit-Busses sparen Gehäusegröße und Platine.
- **Länge & Störungen.** Je länger die Strecke, desto schwieriger werden viele
  parallele Leitungen gleich lang zu halten. Ein differenzielles Paar (CAN) läuft
  über viele Meter störsicher; 16 parallele Einzeladern tun das nicht.
- **Takt-Schieflauf (Skew).** Bei parallelen Bussen müssen alle Bits **gleichzeitig**
  ankommen. Je höher der Takt, desto schlimmer stört, dass die eine Leitung ein
  paar Pikosekunden länger ist als die andere. Eine serielle Leitung kennt dieses
  Problem nicht – es gibt nur einen Datenweg.

📐 **Merksatz.** Parallel ist schnell über *kurze, gleich lange* Strecken (im Chip).
Seriell gewinnt, sobald Pins, Kabel oder Entfernung ins Spiel kommen. Deshalb sind
alle fünf hier behandelten *Bus*-Schnittstellen seriell.

## G14.2 Zwei Grundfragen jedes seriellen Busses

Bevor wir die fünf Busse einzeln ansehen, lohnen zwei Fragen, die jeden von ihnen
einordnen:

**1. Woher kommt der Takt?** Sender und Empfänger müssen wissen, *wann* ein Bit
gültig ist. Dafür gibt es zwei Lager:

- **Synchron:** Eine eigene **Taktleitung** läuft mit (SPI: `SCK`, I2C: `SCL`,
  I2S: `BCLK`). Der Empfänger übernimmt bei jeder Taktflanke ein Bit – einfach und
  robust, kostet aber eine Leitung.
- **Asynchron:** Es läuft **kein Takt** mit (UART). Beide Seiten müssen vorher
  dieselbe **Baudrate** vereinbart haben und zählen die Bitzeiten jeder für sich ab
  (Details der Bitmitten-Abtastung: [K11](K11-code-uart.md)). CAN ist ein Sonderfall:
  ebenfalls ohne Taktleitung, aber mit Bit-Stuffing und Resynchronisierung an jeder
  Flanke.

**2. Wer darf wann senden?** Also die **Topologie**:

- **Punkt-zu-Punkt** (UART): genau zwei Partner, keine Adressierung nötig.
- **Master/Slave** (SPI, I2C): ein Master gibt den Takt vor und spricht Slaves an;
  bei SPI per eigener `CS`-Leitung, bei I2C per Adresse.
- **Multi-Master** (CAN): jeder Knoten darf von sich aus senden; Kollisionen löst
  eine **Arbitrierung** zerstörungsfrei auf.

Die drei Topologien nebeneinander – an ihnen hängt, wie viele Leitungen und wie
viel Protokoll-Aufwand ein Bus braucht:

```mermaid
flowchart LR
    subgraph P2P["Punkt-zu-Punkt (UART)"]
        direction LR
        A1[CPU] <-->|TXD/RXD| A2[Gegenstelle]
    end
    subgraph MS["Master/Slave (SPI, I2C)"]
        direction TB
        M[Master] --> S1[Slave 1]
        M --> S2[Slave 2]
        M --> S3[Slave 3]
    end
    subgraph MM["Multi-Master (CAN)"]
        direction LR
        N1[Knoten A] --- BUS((Bus))
        N2[Knoten B] --- BUS
        N3[Knoten C] --- BUS
    end
```

Bei **Punkt-zu-Punkt** gibt es nichts auszuwählen – es gibt nur einen Partner. Beim
**Master/Slave** bestimmt allein der Master den Takt und wählt, mit *wem* er redet
(SPI über `CS`, I2C über die Adresse); die Slaves schweigen, bis sie angesprochen
werden. Beim **Multi-Master** hängen alle gleichberechtigt am selben Draht und
müssen sich per Arbitrierung einigen, wer gerade sendet.

## G14.3 UART – asynchron, Punkt-zu-Punkt

Die **UART** (*Universal Asynchronous Receiver/Transmitter*) ist die schmalste
denkbare Verbindung: eine Leitung raus (`TXD`), eine rein (`RXD`), **kein Takt**.
Beide Seiten einigen sich auf eine **Baudrate** (im Projekt 115200 Bit/s). Ein Byte
wird als **8N1**-Frame übertragen: 1 Startbit, 8 Datenbits (LSB zuerst), kein
Paritätsbit (das „N"), 1 Stoppbit.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 620 120" font-family="DejaVu Sans, Arial" font-size="12">
  <g stroke="#dbe3f0" stroke-width="1">
    <line x1="104" y1="28" x2="104" y2="96"/>
    <line x1="148" y1="28" x2="148" y2="96"/>
    <line x1="192" y1="28" x2="192" y2="96"/>
    <line x1="236" y1="28" x2="236" y2="96"/>
    <line x1="280" y1="28" x2="280" y2="96"/>
    <line x1="324" y1="28" x2="324" y2="96"/>
    <line x1="368" y1="28" x2="368" y2="96"/>
    <line x1="412" y1="28" x2="412" y2="96"/>
    <line x1="456" y1="28" x2="456" y2="96"/>
    <line x1="500" y1="28" x2="500" y2="96"/>
  </g>
  <text x="20" y="52" fill="#10233f">TX</text>
  <polyline points="60,35 104,35 104,70 148,70 148,35 192,35 192,70 236,70 236,35 280,35 324,35 324,70 368,70 368,35 412,35 412,70 456,70 500,70 500,35 600,35" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="80" y="22" text-anchor="middle" fill="#10233f">Ruhe=1</text>
  <text x="124" y="22" text-anchor="middle" fill="#b23b3b">Start</text>
  <text x="324" y="22" text-anchor="middle" fill="#10233f">D0 &#8230; D7 (LSB zuerst)</text>
  <text x="522" y="22" text-anchor="middle" fill="#2e7d32">Stop</text>
  <g fill="#10233f" text-anchor="middle" font-size="11">
    <text x="124" y="110" fill="#b23b3b">0</text>
    <text x="170" y="110">1</text>
    <text x="214" y="110">0</text>
    <text x="258" y="110">1</text>
    <text x="302" y="110">1</text>
    <text x="346" y="110">0</text>
    <text x="390" y="110">1</text>
    <text x="434" y="110">0</text>
    <text x="478" y="110">0</text>
    <text x="522" y="110" fill="#2e7d32">1</text>
  </g>
</svg>

Weil kein Takt mitläuft, synchronisiert sich der Empfänger auf die **fallende
Flanke** des Startbits und tastet jedes folgende Bit in seiner **Mitte** ab – das
ist der ganze Trick, wie man ohne gemeinsamen Takt auskommt. Typischer Einsatz:
die **Konsole** (Boot-Banner, SBI-Ausgaben, REPL). Mehr als zwei Partner kann eine
UART nicht; es gibt keine Adressierung.

🔧 **Im Projekt:** Sender, Empfänger und ein 16-tiefer RX-FIFO stehen vollständig
erklärt in [K11](K11-code-uart.md), das Zeitverhalten vertieft [V7](V7-soc-bus-detail.md).

## G14.4 SPI – synchron, Vollduplex, schnell

**SPI** (*Serial Peripheral Interface*) ist der **schnelle** synchrone Bus. Vier
Leitungen, alle vom Master getaktet:

| Leitung | Richtung | Bedeutung |
|---------|----------|-----------|
| `SCK`  | Master → Slave | Takt (gibt der Master vor) |
| `MOSI` | Master → Slave | Master Out, Slave In |
| `MISO` | Slave → Master | Master In, Slave Out |
| `CS`   | Master → Slave | Chip-Select (ein Pin **pro** Slave) |

Pro Taktflanke schiebt der Master **ein Bit raus** (`MOSI`) und **gleichzeitig eines
rein** (`MISO`) – das ist **Vollduplex**: gleichzeitiges Senden und Empfangen. SPI
ist denkbar einfach (im Grunde nur ein Schieberegister auf jeder Seite) und erreicht
sehr hohe Taktraten (viele MHz). Der Preis: Jeder zusätzliche Slave braucht eine
**eigene `CS`-Leitung** – viele Chips bedeuten viele Pins.

🔧 **Im Projekt:** `spi_master.v` ([E2](E2-pwm-spi-i2c-i2s.md)), darauf aufbauend
der SPI-Flash und die SD-Karte ([K8](K8-code-sd-fat.md)) sowie das Ethernet-Modul
([K9](K9-code-ethernet.md)). Verifiziert u. a. per **Loopback** (`rx == tx`).

## G14.5 I2C – synchron, zwei Leitungen, adressiert

**I2C** (*Inter-Integrated Circuit*) ist das Gegenstück zu SPI: Es spart Leitungen,
indem es viele Geräte an nur **zwei** gemeinsame Leitungen hängt:

- `SDA` – Daten (bidirektional)
- `SCL` – Takt (vom Master)

Weil beide Leitungen **Open-Drain** sind (jeder darf nur nach Masse ziehen, nie
aktiv auf High treiben), braucht es **Pull-up-Widerstände**. Das erlaubt, dass sich
mehrere Teilnehmer dieselbe Leitung teilen, ohne sich zu zerstören. Übertragen wird
**halbduplex** – entweder sendet der Master oder der Slave, nie beide zugleich.

Jedes Gerät hat eine **7-Bit-Adresse**. Der Ablauf:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 120" font-family="DejaVu Sans, Arial" font-size="12">
  <g fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5">
    <rect x="20" y="30" width="60" height="34"/>
    <rect x="86" y="30" width="110" height="34"/>
    <rect x="202" y="30" width="52" height="34"/>
    <rect x="260" y="30" width="96" height="34"/>
    <rect x="362" y="30" width="52" height="34"/>
    <rect x="420" y="30" width="60" height="34"/>
    <rect x="486" y="30" width="60" height="34"/>
  </g>
  <g fill="#10233f" text-anchor="middle">
    <text x="50" y="51">START</text>
    <text x="141" y="51">Adr(7)+R/W</text>
    <text x="228" y="51">ACK</text>
    <text x="308" y="51">Daten(8)</text>
    <text x="388" y="51">ACK</text>
    <text x="450" y="51">&#8230;</text>
    <text x="516" y="51">STOP</text>
  </g>
  <g stroke="#3a5a8c" stroke-width="1.2">
    <line x1="228" y1="64" x2="228" y2="78"/>
    <line x1="388" y1="64" x2="388" y2="78"/>
  </g>
  <g fill="#10233f" text-anchor="middle" font-size="11">
    <text x="228" y="92">Slave zieht</text>
    <text x="228" y="106">SDA auf 0</text>
    <text x="388" y="92">Slave zieht</text>
    <text x="388" y="106">SDA auf 0</text>
  </g>
</svg>

Nach jedem Byte quittiert der Empfänger mit einem **ACK** (er zieht `SDA` auf 0).
Bleibt das ACK aus (`NACK`), ist kein Gerät unter der Adresse da oder es will nicht
mehr. I2C ist langsamer als SPI (Standard 100 kHz, Fast 400 kHz), dafür genügen für
*beliebig viele* Sensoren immer dieselben zwei Leitungen.

🔧 **Im Projekt:** `i2c_master.v` mit START/Adresse/ACK/STOP, verifiziert gegen ein
Slave-Modell (`i2c_slave_model.v`, Adresse `0x50`) – siehe [E2](E2-pwm-spi-i2c-i2s.md)
und den Code-Durchgang [K7](K7-code-periph.md).

## G14.6 CAN – differenziell, Multi-Master, robust

**CAN** (*Controller Area Network*) ist der einzige der fünf Busse, der für
**raue Umgebung über Entfernung** gebaut ist: Automobil, Industrie, Fahrzeugtechnik.
Zwei Besonderheiten:

- **Differenziell:** Die Daten liegen als Spannungs**differenz** zwischen `CANH`
  und `CANL`. Eine Störung trifft beide Adern gleich und hebt sich in der Differenz
  auf – daher die hohe Störfestigkeit über viele Meter.
- **Multi-Master mit Arbitrierung:** Jeder Knoten darf jederzeit senden. Sendet man
  gleichzeitig, entscheidet die Nachrichten-**ID**: Ein „dominantes" Bit (0) setzt
  sich gegen ein „rezessives" (1) durch (*wired-AND*). Der Knoten mit der kleineren
  ID gewinnt, der andere zieht sich zurück und sendet später erneut – **ohne dass
  eine Nachricht zerstört wird**. Kleinere ID = höhere Priorität.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 110" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="22" fill="#10233f" font-size="12">CAN-Datenrahmen (Standard-Format)</text>
  <g fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5">
    <rect x="20" y="36" width="40" height="34"/>
    <rect x="60" y="36" width="70" height="34"/>
    <rect x="130" y="36" width="36" height="34"/>
    <rect x="166" y="36" width="36" height="34"/>
    <rect x="202" y="36" width="30" height="34"/>
    <rect x="232" y="36" width="56" height="34"/>
    <rect x="288" y="36" width="92" height="34"/>
    <rect x="380" y="36" width="52" height="34"/>
    <rect x="432" y="36" width="44" height="34"/>
    <rect x="476" y="36" width="44" height="34"/>
  </g>
  <g fill="#10233f" text-anchor="middle">
    <text x="40" y="57">SOF</text>
    <text x="95" y="57">ID (11)</text>
    <text x="148" y="57">RTR</text>
    <text x="184" y="57">IDE</text>
    <text x="217" y="57">r0</text>
    <text x="260" y="57">DLC (4)</text>
    <text x="334" y="57">Daten 0..8 B</text>
    <text x="406" y="57">CRC</text>
    <text x="454" y="57">ACK</text>
    <text x="498" y="57">EOF</text>
  </g>
  <text x="95" y="88" text-anchor="middle" fill="#b23b3b" font-size="11">kleinere ID = hoehere Prioritaet</text>
  <text x="406" y="88" text-anchor="middle" fill="#2e7d32" font-size="11">CRC-15 sichert den Rahmen</text>
</svg>

CAN ist **nachrichtenbasiert** statt adressiert: Nicht „sende an Gerät X", sondern
„hier ist Nachricht mit ID Y" – wer sie braucht, hört zu. Pro Frame bis zu 8
Datenbytes, mit CRC gesichert. Am FPGA-Pin liegt nur ein Logiksignal; die
differenziellen Busleitungen erzeugt ein externer **Transceiver** (z. B. SN65HVD230).

🔧 **Im Projekt:** `can_tx.v`/`can_rx.v` mit Bit-Stuffing und CRC-15, gekapselt in
`can_mac.v`, darüber ein kompletter **CANopen-Slave** – ausführlich in
[E1](E1-can-canopen.md).

## G14.7 I2S – synchron, für Audio

**I2S** (*Inter-IC Sound*) ist kein Universalbus, sondern auf **Audio** spezialisiert.
Er trägt einen stetigen Strom von Abtastwerten zu einem DAC. Drei Leitungen:

| Leitung | Bedeutung |
|---------|-----------|
| `BCLK` | Bit-Takt (ein Takt pro Datenbit) |
| `LRCK` | Links/Rechts-Wahl (high = rechts, low = links) |
| `SD`   | serielle Daten, MSB zuerst |

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 150" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="40" fill="#10233f">LRCK</text>
  <polyline points="80,30 320,30 320,70 560,70" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="320" y1="24" x2="320" y2="134" stroke="#dbe3f0" stroke-width="1"/>
  <text x="200" y="22" text-anchor="middle" fill="#10233f">high = rechts</text>
  <text x="440" y="92" text-anchor="middle" fill="#10233f">low = links</text>
  <text x="20" y="120" fill="#10233f">SD</text>
  <g fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5">
    <rect x="80" y="104" width="240" height="30"/>
    <rect x="320" y="104" width="240" height="30"/>
  </g>
  <text x="200" y="123" text-anchor="middle" fill="#10233f">L15 &#8230; L0 (MSB zuerst)</text>
  <text x="440" y="123" text-anchor="middle" fill="#10233f">R15 &#8230; R0</text>
</svg>

Das Besondere: `LRCK` wechselt im **Abtastraster** (z. B. 44,1 kHz) und markiert so,
ob gerade der linke oder der rechte Kanal läuft. I2S ist synchron wie SPI, aber auf
den **gleichmäßigen, lückenlosen** Fluss von Samples hin optimiert – ein kurzes
Stocken hört man als Knacken. Für echten Ton kommt ein externer **I2S-DAC**
(z. B. PCM5102) an `BCLK`/`LRCK`/`SD`.

🔧 **Im Projekt:** `i2s_tx.v` erzeugt `BCLK`/`LRCK` selbst und serialisiert ein
Stereo-16-Bit-Sample – siehe [E2](E2-pwm-spi-i2c-i2s.md) und [K7](K7-code-periph.md).

## G14.8 Die große Vergleichstabelle

Alle fünf Busse nebeneinander:

| Eigenschaft | **UART** | **SPI** | **I2C** | **CAN** | **I2S** |
|-------------|----------|---------|---------|---------|---------|
| Leitungen (Daten) | 2 (TXD, RXD) | 3 + n·CS | 2 (SDA, SCL) | 2 (CANH, CANL) | 3 (BCLK, LRCK, SD) |
| Takt | asynchron | synchron (SCK) | synchron (SCL) | asynchron* | synchron (BCLK) |
| Duplex | Vollduplex | Vollduplex | Halbduplex | Halbduplex | simplex (Datenstrom) |
| Teilnehmer | 2 (P2P) | 1 Master + n Slaves | 1 Master + n Slaves | viele (Multi-Master) | 1 → 1 (Sender→DAC) |
| Auswahl/Adressierung | keine | `CS`-Leitung pro Slave | 7-Bit-Adresse + ACK | Nachrichten-ID (Priorität) | `LRCK` (nur L/R) |
| typ. Geschwindigkeit | 9k…3M Baud (hier 115200) | bis viele MHz (sehr schnell) | 100k/400k Hz | 125k…1M Bit/s | Audio-Takt (z. B. 44,1 kHz · 32 Bit) |
| typische Nutzung | Konsole, Modem, GPS | Flash, SD, Display, ADC | Sensoren, EEPROM, RTC | Fahrzeug, Industrie, Feldbus | Audio-DAC/ADC |
| Reichweite | mittel (Meter) | kurz (cm, Platine) | kurz (cm, Platine) | lang (bis ~40 m) | kurz (Platine) |
| Elektrik | Push-Pull | Push-Pull | Open-Drain + Pull-ups | differenziell (Transceiver) | Push-Pull |
| externer Baustein | — (direkt) | Chip + ggf. Pegelwandler | Pull-ups | Transceiver | DAC |

\* CAN läuft ohne Taktleitung, resynchronisiert aber an jeder Bitflanke – kein
reines „asynchron" wie bei UART und kein Taktdraht wie bei SPI.

💡 **Das Grundmuster.** Man sieht die immer gleiche Abwägung: **mehr Leitungen =
schneller & einfacher** (SPI), **weniger Leitungen = mehr Teilnehmer pro Draht, aber
langsamer & komplexer im Protokoll** (I2C). UART ist der Sonderfall ohne Takt für
genau zwei Partner, CAN der Sonderfall für Entfernung und viele gleichberechtigte
Knoten, I2S der Spezialist für Audio.

## G14.9 Elektrik: Push-Pull, Open-Drain, differenziell

Ein Detail, das die Tabelle nur streift, aber in der Praxis ständig Ärger macht,
ist die **Elektrik** der Leitung – *wie* eine 0 und eine 1 physikalisch entstehen:

- **Push-Pull** (UART, SPI, I2S): Der Treiber zieht die Leitung aktiv auf High *oder*
  auf Low. Schnell und eindeutig – aber es darf immer nur **ein** Treiber auf der
  Leitung sitzen, sonst kämpfen zwei Ausgänge gegeneinander (Kurzschluss). Deshalb
  sind diese Busse Punkt-zu-Punkt oder streng Master-getaktet.
- **Open-Drain** (I2C): Jeder Teilnehmer kann die Leitung nur nach **Masse ziehen**,
  nie aktiv auf High. Den High-Pegel stellt ein externer **Pull-up-Widerstand** her.
  Das ist der Trick, warum sich viele Geräte eine Leitung teilen können, ohne sich
  zu zerstören: Zieht irgendjemand auf 0, ist sie 0 (*wired-AND*); nur wenn **alle**
  loslassen, zieht der Pull-up auf 1.
- **Differenziell** (CAN): Die Information steckt in der **Differenz** zweier Adern
  (`CANH` − `CANL`). Eine eingestreute Störung trifft beide Adern gleich und fällt
  bei der Differenzbildung heraus – das ist der Grund für CANs Reichweite und
  Robustheit. Dafür braucht es einen externen **Transceiver**.

⚠️ **Typische Fallen.** Open-Drain **ohne** Pull-ups bleibt stumm (die Leitung
kommt nie auf High). SPI mit zwei Mastern am selben `MOSI` ohne Arbitrierung endet
im Treiberkampf. Und eine UART-Verbindung mit beidseitig *leicht* unterschiedlicher
Baudrate läuft erst scheinbar, verliert aber ab dem letzten Datenbit die Bitmitte –
der Frame „zerfällt" sichtbar als Zeichensalat.

## G14.10 Entscheidungshilfe: welcher Bus wofür?

Welchen Bus man nimmt, folgt fast immer aus wenigen Fragen – Partneranzahl,
Geschwindigkeit, Entfernung, Datenart:

```mermaid
flowchart TD
    A[Was soll verbunden werden?] --> B{Audio-Samples<br/>zu einem DAC?}
    B -- ja --> I2S[**I2S**<br/>BCLK/LRCK/SD]
    B -- nein --> C{Entfernung &gt; 1 m<br/>oder stoerige Umgebung<br/>oder viele Master?}
    C -- ja --> CAN[**CAN**<br/>differenziell, Arbitrierung]
    C -- nein --> D{Nur zwei Partner,<br/>kein Taktdraht gewuenscht?}
    D -- ja --> UART[**UART**<br/>asynchron, 8N1]
    D -- nein --> E{Was zaehlt mehr?}
    E -- Tempo<br/>wenige Chips --> SPI[**SPI**<br/>schnell, CS je Slave]
    E -- wenige Pins<br/>viele Chips --> I2C[**I2C**<br/>2 Draehte, Adressen]
```

Als Faustregeln formuliert:

- **Eine Konsole / zwei Geräte, kein Takt gewünscht** → **UART**.
- **Schnell und nur ein paar Chips auf der Platine** (Flash, Display, SD) → **SPI**.
- **Viele kleine Sensoren, Pins knapp** → **I2C** (eine Adresse pro Chip, zwei Drähte
  für alle).
- **Über Meter, störsicher, mehrere gleichberechtigte Steuergeräte** → **CAN**.
- **Digitaler Ton zum DAC** → **I2S**.

## G14.11 Zwei Timing-Beispiele im Vergleich

Der schärfste Unterschied zwischen UART (asynchron) und SPI (synchron) wird am
Timing sichtbar.

**UART – ein Byte (`0x4D` = `0100_1101`, LSB zuerst), 8N1, kein Takt:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 130" font-family="DejaVu Sans, Arial" font-size="11">
  <g stroke="#dbe3f0" stroke-width="1">
    <line x1="104" y1="28" x2="104" y2="80"/>
    <line x1="148" y1="28" x2="148" y2="80"/>
    <line x1="192" y1="28" x2="192" y2="80"/>
    <line x1="236" y1="28" x2="236" y2="80"/>
    <line x1="280" y1="28" x2="280" y2="80"/>
    <line x1="324" y1="28" x2="324" y2="80"/>
    <line x1="368" y1="28" x2="368" y2="80"/>
    <line x1="412" y1="28" x2="412" y2="80"/>
    <line x1="456" y1="28" x2="456" y2="80"/>
    <line x1="500" y1="28" x2="500" y2="80"/>
  </g>
  <text x="20" y="52" fill="#10233f">TXD</text>
  <polyline points="60,35 104,35 104,70 148,70 148,35 192,35 192,70 236,70 236,35 280,35 324,35 324,70 368,70 412,70 412,35 456,35 456,70 500,70 500,35 560,35" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <g fill="#b23b3b">
    <circle cx="170" cy="35" r="3"/>
    <circle cx="214" cy="70" r="3"/>
    <circle cx="258" cy="35" r="3"/>
    <circle cx="302" cy="35" r="3"/>
    <circle cx="346" cy="70" r="3"/>
    <circle cx="390" cy="70" r="3"/>
    <circle cx="434" cy="35" r="3"/>
    <circle cx="478" cy="70" r="3"/>
  </g>
  <text x="124" y="22" text-anchor="middle" fill="#b23b3b">Start (0)</text>
  <text x="522" y="22" text-anchor="middle" fill="#2e7d32">Stop (1)</text>
  <g fill="#10233f" text-anchor="middle" font-size="11">
    <text x="170" y="95">1</text>
    <text x="214" y="95">0</text>
    <text x="258" y="95">1</text>
    <text x="302" y="95">1</text>
    <text x="346" y="95">0</text>
    <text x="390" y="95">0</text>
    <text x="434" y="95">1</text>
    <text x="478" y="95">0</text>
  </g>
  <text x="20" y="118" fill="#10233f">0x4D, LSB zuerst &#183; rote Punkte = Abtastung in der Bitmitte &#183; 1 Bit = DIVISOR Takte (1 Baud-Zeit)</text>
</svg>

Es gibt **keine Taktleitung** – der Empfänger misst die Zeit selbst. `0x4D` steht
LSB zuerst auf der Leitung: `1,0,1,1,0,0,1,0`.

**SPI – ein Byte (`0x4D` = `0100_1101`, MSB zuerst), mit Taktleitung:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 580 262" font-family="DejaVu Sans, Arial" font-size="11">
  <g stroke="#dbe3f0" stroke-width="1">
    <line x1="90" y1="14" x2="90" y2="246"/>
    <line x1="140" y1="14" x2="140" y2="246"/>
    <line x1="190" y1="14" x2="190" y2="246"/>
    <line x1="240" y1="14" x2="240" y2="246"/>
    <line x1="290" y1="14" x2="290" y2="246"/>
    <line x1="340" y1="14" x2="340" y2="246"/>
    <line x1="390" y1="14" x2="390" y2="246"/>
    <line x1="440" y1="14" x2="440" y2="246"/>
    <line x1="490" y1="14" x2="490" y2="246"/>
  </g>
  <g fill="#10233f" text-anchor="middle" font-size="10">
    <text x="115" y="12">b7</text>
    <text x="165" y="12">b6</text>
    <text x="215" y="12">b5</text>
    <text x="265" y="12">b4</text>
    <text x="315" y="12">b3</text>
    <text x="365" y="12">b2</text>
    <text x="415" y="12">b1</text>
    <text x="465" y="12">b0</text>
  </g>
  <text x="15" y="46" fill="#10233f">CS</text>
  <polyline points="40,30 80,30 80,52 520,52 520,30 560,30" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="15" y="108" fill="#10233f">SCK</text>
  <polyline points="40,114 90,114 115,114 115,92 140,92 140,114 165,114 165,92 190,92 190,114 215,114 215,92 240,92 240,114 265,114 265,92 290,92 290,114 315,114 315,92 340,92 340,114 365,114 365,92 390,92 390,114 415,114 415,92 440,92 440,114 465,114 465,92 490,92 490,114 520,114" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="15" y="168" fill="#10233f">MOSI</text>
  <polyline points="90,174 140,174 140,152 190,152 190,174 240,174 290,174 290,152 390,152 390,174 440,174 440,152 490,152" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="15" y="228" fill="#10233f">MISO</text>
  <polyline points="90,212 140,212 140,234 190,234 190,212 240,212 240,234 290,234 340,234 340,212 440,212 440,234 490,234" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="290" y="260" text-anchor="middle" fill="#10233f">CS low = Transfer aktiv &#183; MOSI/MISO MSB zuerst, gleichzeitig (Vollduplex)</text>
</svg>

Hier gibt der Master mit `SCK` **jeden Takt selbst** vor; der Empfänger muss keine
Zeit messen, sondern nur bei der Flanke übernehmen. Und weil `MOSI` und `MISO`
parallel laufen, wird im selben Transfer gesendet **und** empfangen (Vollduplex) –
anders als bei UART, wo `TXD` und `RXD` zwar getrennt sind, aber jeweils ohne Takt
laufen.

📐 **Der Kernunterschied.** UART investiert **Zeitmessung** statt eines Taktdrahts –
spart eine Leitung, verlangt aber beidseitig exakt dieselbe Baudrate. SPI investiert
eine **Taktleitung** – kostet einen Pin, macht das Protokoll aber trivial und
beliebig schnell.

## G14.12 Zusammenfassung

- **Seriell schlägt parallel**, sobald Pins, Kabellänge oder Taktschieflauf zählen –
  deshalb sind alle fünf Busse seriell.
- Zwei Fragen ordnen jeden Bus ein: **Woher kommt der Takt?** (synchron/asynchron)
  und **wer darf senden?** (Punkt-zu-Punkt / Master-Slave / Multi-Master).
- **UART**: asynchron, Punkt-zu-Punkt, kein Takt, Baudrate, 8N1 → Konsole
  ([K11](K11-code-uart.md)).
- **SPI**: synchron, Vollduplex, schnell, `SCK`/`MOSI`/`MISO`/`CS`, ein `CS` je
  Slave → Flash, SD, Ethernet ([K7](K7-code-periph.md)–[K9](K9-code-ethernet.md)).
- **I2C**: synchron, halbduplex, zwei Open-Drain-Leitungen, 7-Bit-Adresse + ACK →
  viele Sensoren an zwei Drähten ([E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)).
- **CAN**: differenziell, Multi-Master, Arbitrierung per ID, robust über Entfernung →
  Feldbus/CANopen ([E1](E1-can-canopen.md)).
- **I2S**: synchron, `BCLK`/`LRCK`/`SD`, lückenloser Audiostrom → DAC
  ([E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)).
- Die immer gleiche Abwägung: **mehr Leitungen = einfacher & schneller**,
  **weniger Leitungen = mehr Teilnehmer, aber komplexeres Protokoll**.

---

*Weiter mit dem nächsten Grundlagen-Kapitel.*
