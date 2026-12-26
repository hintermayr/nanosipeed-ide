# G14 – Serial Interfaces and Buses Compared

Our RISC-V talks to the outside world in many ways: it outputs a console
(UART), reads a flash chip (SPI), polls a sensor (I2C), drives a
fieldbus (CAN) and outputs sound (I2S). All five of these interfaces **really** exist in the
project – as Verilog cores of our own with verified drivers. This
chapter sits one level **above** the concrete cores: it places the five buses in
a common picture, explains the basic principles of serial vs. parallel, and
gives a decision aid for *which* bus is right for *what*.

💡 **Scope.** G14 is the **comparative conceptual level** – the terms and
trade-offs found in every engineering textbook. The bit-exact cores are
elsewhere and are only **referenced** here, not repeated:

| Bus | Core/code in the project | Chapter |
|-----|----------------------|---------|
| UART | `uart_tx.v`, `uart_rx.v`, RX FIFO | [K11](K11-code-uart.md) |
| SPI  | `spi_master.v` (+ flash, SD) | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)–[K9](K9-code-ethernet.md) |
| I2C  | `i2c_master.v` (+ slave model) | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md) |
| CAN  | `can_tx.v`, `can_rx.v`, `can_mac.v` | [E1](E1-can-canopen.md) |
| I2S  | `i2s_tx.v` | [E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md) |

## G14.1 Why Serial at All?

Data can fundamentally be transmitted in two ways:

- **Parallel:** all bits of a word lie simultaneously, each on its own
  line. An 8-bit word needs 8 data lines plus a clock – the path inside
  the CPU core, between registers and ALU, is built exactly like this.
- **Serial:** the bits travel **one after another** over a single line. A byte
  then takes at least 8 bit times, but gets by with far fewer wires.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 200" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f" font-size="13">parallel &#8211; 8 bits at once</text>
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
  <text x="20" y="190" fill="#10233f">8 lines + clock &#183; short, equal-length run</text>
  <text x="380" y="20" fill="#10233f" font-size="13">serial &#8211; 8 bits one after another</text>
  <text x="380" y="82" fill="#10233f">one line:</text>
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
  <text x="380" y="140" fill="#10233f">8 bit times &#183; few pins, long distance,</text>
  <text x="380" y="156" fill="#10233f">no skew between lines</text>
</svg>

For the connection between **chips** or even **devices**, serial has prevailed almost
everywhere. The reasons:

- **Pin count.** Pins are expensive – on the FPGA, on the microcontroller, on the connector.
  Two lines (I2C) instead of a 16-bit bus save package size and board space.
- **Length & interference.** The longer the run, the harder it becomes to keep many
  parallel lines the same length. A differential pair (CAN) runs
  interference-free over many meters; 16 parallel single wires do not.
- **Clock skew.** On parallel buses, all bits have to arrive **simultaneously**.
  The higher the clock, the worse it hurts that one line is a
  few picoseconds longer than another. A serial line does not have this
  problem – there is only one data path.

📐 **Rule of thumb.** Parallel is fast over *short, equal-length* runs (inside the chip).
Serial wins as soon as pins, cables or distance come into play. That is why
all five *bus* interfaces covered here are serial.

## G14.2 Two Basic Questions for Every Serial Bus

Before we look at the five buses one by one, two questions are worthwhile that place each of them:

**1. Where does the clock come from?** Sender and receiver must know *when* a bit
is valid. There are two camps:

- **Synchronous:** a separate **clock line** runs along (SPI: `SCK`, I2C: `SCL`,
  I2S: `BCLK`). The receiver takes over one bit on every clock edge – simple and
  robust, but costs a line.
- **Asynchronous:** **no clock** runs along (UART). Both sides must have agreed beforehand
  on the same **baud rate** and each counts the bit times on its own
  (details of mid-bit sampling: [K11](K11-code-uart.md)). CAN is a special case:
  likewise without a clock line, but with bit stuffing and resynchronization on every
  edge.

**2. Who may send when?** That is, the **topology**:

- **Point-to-point** (UART): exactly two partners, no addressing needed.
- **Master/slave** (SPI, I2C): one master provides the clock and addresses slaves;
  in SPI via a dedicated `CS` line, in I2C via an address.
- **Multi-master** (CAN): every node may send on its own initiative; collisions are resolved
  non-destructively by **arbitration**.

The three topologies side by side – they determine how many lines and how
much protocol overhead a bus needs:

```mermaid
flowchart LR
    subgraph P2P["Point-to-point (UART)"]
        direction LR
        A1[CPU] <-->|TXD/RXD| A2[Peer]
    end
    subgraph MS["Master/slave (SPI, I2C)"]
        direction TB
        M[Master] --> S1[Slave 1]
        M --> S2[Slave 2]
        M --> S3[Slave 3]
    end
    subgraph MM["Multi-master (CAN)"]
        direction LR
        N1[Node A] --- BUS((Bus))
        N2[Node B] --- BUS
        N3[Node C] --- BUS
    end
```

With **point-to-point** there is nothing to select – there is only one partner. With
**master/slave**, the master alone determines the clock and chooses *whom* it talks to
(SPI via `CS`, I2C via the address); the slaves stay silent until they are
addressed. With **multi-master**, all sit on the same wire as equals and
must agree by arbitration on who is sending at the moment.

## G14.3 UART – Asynchronous, Point-to-Point

The **UART** (*Universal Asynchronous Receiver/Transmitter*) is the slimmest
conceivable connection: one line out (`TXD`), one in (`RXD`), **no clock**.
Both sides agree on a **baud rate** (115200 bit/s in the project). A byte
is transmitted as an **8N1** frame: 1 start bit, 8 data bits (LSB first), no
parity bit (the "N"), 1 stop bit.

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
  <text x="80" y="22" text-anchor="middle" fill="#10233f">Idle=1</text>
  <text x="124" y="22" text-anchor="middle" fill="#b23b3b">Start</text>
  <text x="324" y="22" text-anchor="middle" fill="#10233f">D0 &#8230; D7 (LSB first)</text>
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

Because no clock runs along, the receiver synchronizes to the **falling
edge** of the start bit and samples every following bit in its **middle** – that
is the whole trick of getting by without a common clock. Typical use:
the **console** (boot banner, SBI output, REPL). A UART cannot handle more than two partners;
there is no addressing.

🔧 **In the project:** transmitter, receiver and a 16-deep RX FIFO are fully
explained in [K11](K11-code-uart.md); the timing behavior is deepened in [V7](V7-uart-timing.md).

## G14.4 SPI – Synchronous, Full Duplex, Fast

**SPI** (*Serial Peripheral Interface*) is the **fast** synchronous bus. Four
lines, all clocked by the master:

| Line | Direction | Meaning |
|---------|----------|-----------|
| `SCK`  | master → slave | clock (provided by the master) |
| `MOSI` | master → slave | Master Out, Slave In |
| `MISO` | slave → master | Master In, Slave Out |
| `CS`   | master → slave | chip select (one pin **per** slave) |

On each clock edge the master shifts **one bit out** (`MOSI`) and **simultaneously one
in** (`MISO`) – that is **full duplex**: sending and receiving at the same time. SPI
is as simple as can be (basically just a shift register on each side) and reaches
very high clock rates (many MHz). The price: every additional slave needs its
**own `CS` line** – many chips mean many pins.

🔧 **In the project:** `spi_master.v` ([E2](E2-pwm-spi-i2c-i2s.md)), building on it
the SPI flash and the SD card ([K8](K8-code-sd-fat.md)) as well as the Ethernet module
([K9](K9-code-ethernet.md)). Verified among other things by **loopback** (`rx == tx`).

## G14.5 I2C – Synchronous, Two Lines, Addressed

**I2C** (*Inter-Integrated Circuit*) is the counterpart to SPI: it saves lines
by hanging many devices on just **two** shared lines:

- `SDA` – data (bidirectional)
- `SCL` – clock (from the master)

Because both lines are **open-drain** (everyone may only pull to ground, never
actively drive high), **pull-up resistors** are needed. This allows
several participants to share the same line without destroying each other. Transmission is
**half duplex** – either the master or the slave sends, never both at once.

Every device has a **7-bit address**. The flow:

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
    <text x="141" y="51">Addr(7)+R/W</text>
    <text x="228" y="51">ACK</text>
    <text x="308" y="51">Data(8)</text>
    <text x="388" y="51">ACK</text>
    <text x="450" y="51">&#8230;</text>
    <text x="516" y="51">STOP</text>
  </g>
  <g stroke="#3a5a8c" stroke-width="1.2">
    <line x1="228" y1="64" x2="228" y2="78"/>
    <line x1="388" y1="64" x2="388" y2="78"/>
  </g>
  <g fill="#10233f" text-anchor="middle" font-size="11">
    <text x="228" y="92">Slave pulls</text>
    <text x="228" y="106">SDA to 0</text>
    <text x="388" y="92">Slave pulls</text>
    <text x="388" y="106">SDA to 0</text>
  </g>
</svg>

After every byte the receiver acknowledges with an **ACK** (it pulls `SDA` to 0).
If the ACK is missing (`NACK`), there is no device at the address or it does not want
any more. I2C is slower than SPI (standard 100 kHz, fast 400 kHz), but for
*any number of* sensors the same two lines are always enough.

🔧 **In the project:** `i2c_master.v` with START/address/ACK/STOP, verified against a
slave model (`i2c_slave_model.v`, address `0x50`) – see [E2](E2-pwm-spi-i2c-i2s.md)
and the code walkthrough [K7](K7-code-periph.md).

## G14.6 CAN – Differential, Multi-Master, Robust

**CAN** (*Controller Area Network*) is the only one of the five buses built for
**harsh environments over distance**: automotive, industry, vehicle technology.
Two special features:

- **Differential:** the data lie as a voltage **difference** between `CANH`
  and `CANL`. Interference hits both wires equally and cancels out in the difference
  – hence the high immunity to interference over many meters.
- **Multi-master with arbitration:** every node may send at any time. If two send
  simultaneously, the message **ID** decides: a "dominant" bit (0) prevails
  over a "recessive" one (1) (*wired-AND*). The node with the smaller
  ID wins, the other backs off and sends again later – **without
  any message being destroyed**. Smaller ID = higher priority.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 110" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="22" fill="#10233f" font-size="12">CAN data frame (standard format)</text>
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
    <text x="334" y="57">Data 0..8 B</text>
    <text x="406" y="57">CRC</text>
    <text x="454" y="57">ACK</text>
    <text x="498" y="57">EOF</text>
  </g>
  <text x="95" y="88" text-anchor="middle" fill="#b23b3b" font-size="11">smaller ID = higher priority</text>
  <text x="406" y="88" text-anchor="middle" fill="#2e7d32" font-size="11">CRC-15 protects the frame</text>
</svg>

CAN is **message-based** rather than addressed: not "send to device X", but
"here is a message with ID Y" – whoever needs it listens. Up to 8
data bytes per frame, protected by a CRC. At the FPGA pin there is only a logic signal; the
differential bus lines are generated by an external **transceiver** (e.g. SN65HVD230).

🔧 **In the project:** `can_tx.v`/`can_rx.v` with bit stuffing and CRC-15, wrapped in
`can_mac.v`, on top of it a complete **CANopen slave** – covered in detail in
[E1](E1-can-canopen.md).

## G14.7 I2S – Synchronous, for Audio

**I2S** (*Inter-IC Sound*) is not a general-purpose bus but specialized for **audio**.
It carries a steady stream of samples to a DAC. Three lines:

| Line | Meaning |
|---------|-----------|
| `BCLK` | bit clock (one clock per data bit) |
| `LRCK` | left/right select (high = right, low = left) |
| `SD`   | serial data, MSB first |

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 150" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="40" fill="#10233f">LRCK</text>
  <polyline points="80,30 320,30 320,70 560,70" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="320" y1="24" x2="320" y2="134" stroke="#dbe3f0" stroke-width="1"/>
  <text x="200" y="22" text-anchor="middle" fill="#10233f">high = right</text>
  <text x="440" y="92" text-anchor="middle" fill="#10233f">low = left</text>
  <text x="20" y="120" fill="#10233f">SD</text>
  <g fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5">
    <rect x="80" y="104" width="240" height="30"/>
    <rect x="320" y="104" width="240" height="30"/>
  </g>
  <text x="200" y="123" text-anchor="middle" fill="#10233f">L15 &#8230; L0 (MSB first)</text>
  <text x="440" y="123" text-anchor="middle" fill="#10233f">R15 &#8230; R0</text>
</svg>

The special feature: `LRCK` toggles at the **sampling rate** (e.g. 44.1 kHz) and thereby marks
whether the left or the right channel is currently running. I2S is synchronous like SPI, but optimized for
the **steady, gapless** flow of samples – a brief
stutter is heard as a crackle. For real sound, an external **I2S DAC**
(e.g. PCM5102) is attached to `BCLK`/`LRCK`/`SD`.

🔧 **In the project:** `i2s_tx.v` generates `BCLK`/`LRCK` itself and serializes a
stereo 16-bit sample – see [E2](E2-pwm-spi-i2c-i2s.md) and [K7](K7-code-periph.md).

## G14.8 The Big Comparison Table

All five buses side by side:

| Property | **UART** | **SPI** | **I2C** | **CAN** | **I2S** |
|-------------|----------|---------|---------|---------|---------|
| Lines (data) | 2 (TXD, RXD) | 3 + n·CS | 2 (SDA, SCL) | 2 (CANH, CANL) | 3 (BCLK, LRCK, SD) |
| Clock | asynchronous | synchronous (SCK) | synchronous (SCL) | asynchronous* | synchronous (BCLK) |
| Duplex | full duplex | full duplex | half duplex | half duplex | simplex (data stream) |
| Participants | 2 (P2P) | 1 master + n slaves | 1 master + n slaves | many (multi-master) | 1 → 1 (sender→DAC) |
| Selection/addressing | none | `CS` line per slave | 7-bit address + ACK | message ID (priority) | `LRCK` (L/R only) |
| typ. speed | 9k…3M baud (here 115200) | up to many MHz (very fast) | 100k/400k Hz | 125k…1M bit/s | audio clock (e.g. 44.1 kHz · 32 bit) |
| typical use | console, modem, GPS | flash, SD, display, ADC | sensors, EEPROM, RTC | vehicle, industry, fieldbus | audio DAC/ADC |
| Range | medium (meters) | short (cm, board) | short (cm, board) | long (up to ~40 m) | short (board) |
| Electrical | push-pull | push-pull | open-drain + pull-ups | differential (transceiver) | push-pull |
| external component | — (direct) | chip + level shifter if needed | pull-ups | transceiver | DAC |

\* CAN runs without a clock line but resynchronizes on every bit edge – not
purely "asynchronous" like UART and no clock wire like SPI.

💡 **The basic pattern.** You see the same trade-off again and again: **more lines =
faster & simpler** (SPI), **fewer lines = more participants per wire, but
slower & more complex in protocol** (I2C). UART is the special case without a clock for
exactly two partners, CAN the special case for distance and many equal
nodes, I2S the specialist for audio.

## G14.9 Electrical: Push-Pull, Open-Drain, Differential

A detail that the table only touches on, but which constantly causes trouble in practice,
is the **electrical** nature of the line – *how* a 0 and a 1 physically come about:

- **Push-pull** (UART, SPI, I2S): the driver actively pulls the line to high *or*
  to low. Fast and unambiguous – but there may only ever be **one** driver on the
  line, otherwise two outputs fight each other (short circuit). That is why
  these buses are point-to-point or strictly master-clocked.
- **Open-drain** (I2C): every participant can only **pull the line to ground**,
  never actively to high. The high level is established by an external **pull-up resistor**.
  That is the trick that lets many devices share one line without destroying
  each other: if anyone pulls to 0, it is 0 (*wired-AND*); only when **all**
  let go does the pull-up pull it to 1.
- **Differential** (CAN): the information lies in the **difference** of two wires
  (`CANH` − `CANL`). Interference picked up hits both wires equally and drops out
  when the difference is formed – that is the reason for CAN's range and
  robustness. For this it needs an external **transceiver**.

⚠️ **Typical traps.** Open-drain **without** pull-ups stays silent (the line
never reaches high). SPI with two masters on the same `MOSI` without arbitration ends
in a driver fight. And a UART connection with a *slightly* different baud rate on the two sides
seems to work at first, but loses the bit middle from the last data bit on –
the frame visibly "falls apart" as character salad.

## G14.10 Decision Aid: Which Bus for What?

Which bus to take almost always follows from a few questions – number of partners,
speed, distance, type of data:

```mermaid
flowchart TD
    A[What is to be connected?] --> B{Audio samples<br/>to a DAC?}
    B -- yes --> I2S[**I2S**<br/>BCLK/LRCK/SD]
    B -- no --> C{Distance &gt; 1 m<br/>or noisy environment<br/>or many masters?}
    C -- yes --> CAN[**CAN**<br/>differential, arbitration]
    C -- no --> D{Only two partners,<br/>no clock wire wanted?}
    D -- yes --> UART[**UART**<br/>asynchronous, 8N1]
    D -- no --> E{What matters more?}
    E -- Speed<br/>few chips --> SPI[**SPI**<br/>fast, CS per slave]
    E -- few pins<br/>many chips --> I2C[**I2C**<br/>2 wires, addresses]
```

Stated as rules of thumb:

- **A console / two devices, no clock wanted** → **UART**.
- **Fast and only a few chips on the board** (flash, display, SD) → **SPI**.
- **Many small sensors, pins scarce** → **I2C** (one address per chip, two wires
  for all).
- **Over meters, interference-proof, several equal control units** → **CAN**.
- **Digital sound to the DAC** → **I2S**.

## G14.11 Two Timing Examples Compared

The sharpest difference between UART (asynchronous) and SPI (synchronous) becomes visible in
the timing.

**UART – one byte (`0x4D` = `0100_1101`, LSB first), 8N1, no clock:**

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
  <text x="20" y="118" fill="#10233f">0x4D, LSB first &#183; red dots = sampling at mid-bit &#183; 1 bit = DIVISOR clocks (1 baud time)</text>
</svg>

There is **no clock line** – the receiver measures the time itself. `0x4D` appears
on the line LSB first: `1,0,1,1,0,0,1,0`.

**SPI – one byte (`0x4D` = `0100_1101`, MSB first), with a clock line:**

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
  <text x="290" y="260" text-anchor="middle" fill="#10233f">CS low = transfer active &#183; MOSI/MISO MSB first, simultaneous (full duplex)</text>
</svg>

Here the master specifies **every clock itself** with `SCK`; the receiver does not need to measure
time but only to sample on the edge. And because `MOSI` and `MISO`
run in parallel, data is sent **and** received in the same transfer (full duplex) –
unlike UART, where `TXD` and `RXD` are indeed separate, but each runs
without a clock.

📐 **The core difference.** UART invests **time measurement** instead of a clock wire –
saves a line, but demands exactly the same baud rate on both sides. SPI invests
a **clock line** – costs a pin, but makes the protocol trivial and
arbitrarily fast.

## G14.12 Summary

- **Serial beats parallel** as soon as pins, cable length or clock skew matter –
  that is why all five buses are serial.
- Two questions place every bus: **where does the clock come from?** (synchronous/asynchronous)
  and **who may send?** (point-to-point / master-slave / multi-master).
- **UART**: asynchronous, point-to-point, no clock, baud rate, 8N1 → console
  ([K11](K11-code-uart.md)).
- **SPI**: synchronous, full duplex, fast, `SCK`/`MOSI`/`MISO`/`CS`, one `CS` per
  slave → flash, SD, Ethernet ([K7](K7-code-periph.md)–[K9](K9-code-ethernet.md)).
- **I2C**: synchronous, half duplex, two open-drain lines, 7-bit address + ACK →
  many sensors on two wires ([E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)).
- **CAN**: differential, multi-master, arbitration by ID, robust over distance →
  fieldbus/CANopen ([E1](E1-can-canopen.md)).
- **I2S**: synchronous, `BCLK`/`LRCK`/`SD`, gapless audio stream → DAC
  ([E2](E2-pwm-spi-i2c-i2s.md), [K7](K7-code-periph.md)).
- The same trade-off every time: **more lines = simpler & faster**,
  **fewer lines = more participants, but a more complex protocol**.

---

*Continue with the next fundamentals chapter.*
