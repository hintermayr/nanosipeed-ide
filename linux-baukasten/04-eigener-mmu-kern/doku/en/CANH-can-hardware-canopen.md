# CANH – Complete CAN Communication: Hardware Controller and CANopen

This chapter gathers the entire CAN communication of the project into a single,
self-contained presentation: from the individual bits on the bus, through the
home-built hardware controller, up to the CANopen protocol stack in software. It
is meant for learners who want not only to use CAN but to truly understand it and
program it themselves.

Shorter views of the same topic already exist elsewhere:

- **E1 (`E1-can-canopen.md`)** – a concise overview of CAN and CANopen in the
  project.
- **K3 (`K3-code-canopen.md`)** – the software code (`canopen.c`) from the
  programming perspective.
- **V12 (`V12-canopen-fluss-detail.md`)** – the message flow in detail (who sends
  what, and when).

This chapter does not repeat those three line by line, but bundles hardware and
software into one complete, precise overall picture. Where it makes sense,
references to E1/K3/V12 are given.

---

## 1. Introduction: hardware below, software above

The most important question first, clearly answered:

> **Is the CAN port hardware?** – **YES.**

The actual CAN bit transmission and the assembly of the data frames (framing) run
in real logic on the FPGA, not in software. The project has two dedicated Verilog
cores for this:

- `can_tx.v` – the **transmitter** at bit level (produces a complete CAN 2.0A data
  frame),
- `can_rx.v` – the **receiver** at bit level (detects frames and takes them apart
  again).

On top of that sits a memory-mapped **controller** `can_mac.v`. It gives the
processor a handful of registers through which you send a CAN message or read out
a received one. This is the interface between hardware and software.

At the very top, as pure software on the RISC-V core, runs the **CANopen stack**
`canopen.c`. CANopen is a standardized application protocol (CiA 301) that turns
the raw 8-byte messages into a proper device model: state machine, object
dictionary, services for reading/writing parameters and for the cyclic exchange of
process data.

The layering from bottom to top:

```
  +-----------------------------------------------+
  |  canopen.c       (CANopen, CiA 301, Software)  |
  +-----------------------------------------------+
  |  can_mac.v       (Register-Controller, HW)     |
  +-----------------------------------------------+
  |  can_tx.v / can_rx.v   (Bit & Framing, HW)     |
  +-----------------------------------------------+
  |  CAN-Bus  (dominant=0 / rezessiv=1)            |
  +-----------------------------------------------+
```

A mnemonic for the whole chapter: **CAN is hardware, CANopen is software on top of
it.** On the bus the following always holds: **recessive = 1**, **dominant = 0**.

---

## 2. CAN fundamentals

### 2.1 The differential bus

CAN (Controller Area Network) is a serial two-wire bus. The two lines are called
CAN_H and CAN_L. Transmission is **differential**: it is not the voltage level of a
single line that counts, but the *difference* between CAN_H and CAN_L. This makes
the bus robust against interference, because coupled-in noise hits both lines
equally and largely cancels out when the difference is formed. That is why CAN is
so popular in cars and in industry.

All nodes hang on the same pair of wires (a linear topology with terminating
resistors at the ends). There is no master that hands out transmission times –
everyone may in principle transmit. To make this work without destructive
collisions anyway, CAN uses two bus states with a special property.

### 2.2 Dominant and recessive

Every bit on the bus is either **dominant (0)** or **recessive (1)**. The bus
behaves like a wired AND: as soon as *any* node transmits dominant (0), the bus is
dominant – no matter how many others transmit recessive (1) at the same time.
Recessive prevails only if *all* transmit recessive.

| Node A transmits | Node B transmits | Bus state |
|---|---|---|
| recessive (1) | recessive (1) | recessive (1) |
| recessive (1) | dominant (0) | dominant (0) |
| dominant (0) | recessive (1) | dominant (0) |
| dominant (0) | dominant (0) | dominant (0) |

This property is the core of CAN. It permits arbitration without collision damage.

### 2.3 Arbitration by ID (concept)

When a node wants to transmit, it begins with a dominant start bit and then sends
out its 11-bit **identifier (ID)**, MSB first. While transmitting, it simultaneously
reads back the bus state. As long as what it reads back equals what it sent, it may
continue transmitting.

If two nodes transmit at the same time, the ID decides: if one transmits recessive
(1) at a bit position and another dominant (0), the dominant 0 wins thanks to
wired-AND. The node that wanted the 1 but reads back a 0 recognizes: "I have lost
arbitration." It withdraws immediately and tries again later. The winner notices
nothing of all this and transmits its frame to the end.

Consequence: **the smaller ID wins** (more leading zeros = higher priority).
Arbitration is non-destructive – the winner's message is not damaged.

> Important for this project: this concept is taken from the CAN standard. The
> *hardware of this project* does **not** yet implement real arbitration (see
> section 3.3). But you have to know the principle to understand CAN.

### 2.4 Structure of a standard data frame

A CAN 2.0A data frame (standard format, 11-bit ID) consists of these fields, in this
order:

| Field | Length | Meaning |
|---|---|---|
| SOF | 1 bit (dominant) | Start of Frame, marks the beginning of the frame |
| Identifier | 11 bits | CAN ID, MSB first, also the priority |
| RTR | 1 bit | Remote Transmission Request (0 = data frame) |
| IDE | 1 bit | Identifier Extension (0 = standard, 11 bits) |
| r0 | 1 bit | reserved |
| DLC | 4 bits | Data Length Code, number of data bytes 0 to 8 |
| Data | 0 to 8 bytes | payload, byte 0 first, each byte MSB first |
| CRC | 15 bits | checksum over the preceding fields |
| CRC delimiter | 1 bit (recessive) | separator |
| ACK slot | 1 bit | receivers acknowledge here with dominant |
| ACK delimiter | 1 bit (recessive) | separator |
| EOF | 7 bits (recessive) | End of Frame |

### 2.5 Bit stuffing

CAN has no clock signal of its own; the receivers synchronize to the edges in the
data stream. If very many identical bits came in a row, there would be no edge for
a long time and the receivers would drift out of step. **Bit stuffing** helps
against this: after **five identical bits** the transmitter automatically inserts a
sixth, opposite bit. The receiver knows the rule and removes this inserted stuff bit
again (de-stuffing).

Stuffing applies to the range **from SOF up to and including the CRC**. The fields
after that (CRC delimiter, ACK, EOF) are fixed and are not stuffed.

### 2.6 CRC-15

For error detection, the frame carries a 15-bit checksum (CRC-15) with the
polynomial **0x4599**. Transmitter and receiver compute the same checksum over the
bits from SOF to the last data bit. If the transmitter's CRC and the receiver's own
computed CRC do not match, the message is defective.

The computation rule, bit by bit, is exactly this in this project (`b` is the input
bit currently being processed, `crc` the 15-bit register):

```
x   = b XOR crc[14]            // combine top CRC bit with input bit
crc = (crc << 1) XOR (x ? 0x4599 : 0)
```

In words: the input bit is XORed with the top CRC bit (bit 14); then the CRC
register is shifted left by one, and if the result `x` was 1, the polynomial 0x4599
is additionally XORed in. More on the CRC idea in general is in
`G15-fehlererkennung-crc.md`.

---

## 3. The hardware in detail

### 3.1 The transmitter `can_tx.v`

`can_tx.v` is a CAN 2.0A transmitter at bit level. It produces **exactly one**
standard data frame and puts its bits onto the bus line one after another. The order
of the fields is exactly that of section 2.4:

1. **SOF** – one dominant bit (0).
2. **11-bit ID**, MSB first.
3. **RTR**, **IDE**, **r0**.
4. **4-bit DLC** (data length 0 to 8).
5. **0 to 8 data bytes**, byte 0 first, MSB first within each byte.
6. **CRC-15** (polynomial 0x4599).
7. **CRC delimiter** (recessive).
8. **ACK slot**.
9. **ACK delimiter**.
10. **EOF** (7 recessive bits).

While sending SOF through CRC, it applies **bit stuffing**: after five identical
bits it inserts an opposite bit. It computes the CRC along the way by the rule from
section 2.6 (`x = b XOR crc[14]; crc = (crc << 1) XOR (x ? 0x4599 : 0)`).

The **bit time** – how many clock cycles a single bus bit lasts – is set via the
parameter **`DIV`** (bit time = `DIV` clock cycles). This gives the bus speed: baud
rate = system clock / `DIV`.

### 3.2 The receiver `can_rx.v`

`can_rx.v` is the counterpart. Its flow:

1. **Detect SOF**: it waits for the falling recessive-to-dominant edge (1 to 0) that
   marks the beginning of the frame.
2. **Sample at mid-bit**: a bit-time counter measures the bit time and samples each
   bit at its *middle* – that is where the level is most stable.
3. **De-stuffing**: after five identical bits it expects the inserted stuff bit and
   removes it again.
4. **Dissect**: it separates out the fields ID, RTR, IDE, r0, DLC and the data
   bytes.
5. **Check CRC**: it computes the CRC-15 in parallel and compares it with the
   received CRC.

Its outputs:

| Output | Meaning |
|---|---|
| `valid` | one-clock pulse as soon as a complete frame has been received |
| `crcok` | 1 if the computed CRC matches the received one |
| `busy` | 1 while a frame is currently being received |

The parameter `DIV` must **match the transmitter** – both sides must use the same
bit time, otherwise the receiver samples at the wrong points.

### 3.3 Honest limitations

This hardware is deliberately kept lean so that it stays small, understandable and
suited to the Tang Nano 20K. It is **not** a complete CAN controller according to
the standard. What is missing should be named openly:

- **Only a transmitter, no real arbitration.** `can_tx` does not read the bus back
  bit by bit and does not withdraw when another node transmits dominant. In the
  testbench, therefore, only one node is transmitting at a time; there is no
  contention for the bus as in section 2.3.
- **No error handling / no error frames.** Standard-compliant CAN knows error frames
  and error counters (TEC/REC) that take defective nodes off the bus. None of that
  is implemented here. If `can_rx` detects a CRC error, it only reports
  `crcok = 0`; it does not send an error frame.
- **No resynchronization within the frame.** `can_rx` synchronizes only at SOF. If
  the clocks drift apart during a long frame, there is no readjustment.
- **`DIV` must be the same on both sides** – there is no automatic baud rate
  detection.

That is entirely sufficient for operating and understanding CANopen on a closed,
well-clocked bus (for example in simulation or between a few synchronously clocked
FPGAs). For operation on a real, mixed CAN bus, the points above would have to be
retrofitted (see section 8).

---

## 4. The controller `can_mac.v`

`can_mac.v` is the memory-mapped controller that attaches `can_tx`/`can_rx` to the
system bus. The processor addresses it through a register block. In the project, the
base address is e.g. **0x0200_2000**; the offset is in each case `addr[7:0]`.

| Offset | Access | Name | Meaning |
|---|---|---|---|
| 0x00 | W | TX_ID | bits 10..0 = CAN ID (11 bits) |
| 0x04 | W | TX_DLC | bits 3..0 = data length 0 to 8 |
| 0x08 | W | TX_DATA_LO | data bytes 0..3 (byte 0 = bits 7..0) |
| 0x0C | W | TX_DATA_HI | data bytes 4..7 |
| 0x10 | W | TX_START | writing starts transmission, if not busy |
| 0x10 | R | TX_STAT | bit 0 = tx_busy |
| 0x14 | R | RX_STAT | bit 0 = rx_pending, bit 1 = crcok, bit 2 = rx_busy |
| 0x18 | R | RX_ID | bits 10..0 = received CAN ID |
| 0x1C | R | RX_DLC | bits 3..0 = received data length |
| 0x20 | R | RX_DATA_LO | received data bytes 0..3 |
| 0x24 | R | RX_DATA_HI | received data bytes 4..7 |
| 0x28 | W | RX_ACK | writing acknowledges/clears rx_pending |

The typical **transmit sequence** from the software's point of view:

1. Check that `TX_STAT` bit 0 (tx_busy) is 0 (transmitter free).
2. Write `TX_ID`, `TX_DLC`, `TX_DATA_LO`, `TX_DATA_HI`.
3. Write to `TX_START` – the transmitter begins.

The typical **receive sequence** (polling):

1. Read `RX_STAT` and check bit 0 (rx_pending).
2. If something is there, read out `RX_ID`, `RX_DLC`, `RX_DATA_LO`, `RX_DATA_HI`.
   (Bit 1 `crcok` says whether the frame was error-free.)
3. Write to `RX_ACK` to clear `rx_pending` and make room for the next frame.

---

## 5. Programming raw CAN (C)

Before we get to CANopen, it is worth addressing the controller "naked" once. That
shows what CANopen builds on.

### 5.1 Byte order

The eight possible data bytes are packed into two 32-bit registers:

- `TX_DATA_LO` holds bytes 0 to 3, **byte 0 in the lowest 8 bits** (bits 7..0),
  byte 1 in bits 15..8, byte 2 in bits 23..16, byte 3 in bits 31..24.
- `TX_DATA_HI` holds bytes 4 to 7 analogously.

On the bus, byte 0 goes out first, MSB first within each byte. For reception the
same division applies with `RX_DATA_LO`/`RX_DATA_HI`.

### 5.2 Sending and receiving

```c
#include <stdint.h>

/* Base address of the CAN controller (see B-speicherkarte.md) */
#define CAN_BASE   0x02002000u

#define CAN_TX_ID        (*(volatile uint32_t *)(CAN_BASE + 0x00))
#define CAN_TX_DLC       (*(volatile uint32_t *)(CAN_BASE + 0x04))
#define CAN_TX_DATA_LO   (*(volatile uint32_t *)(CAN_BASE + 0x08))
#define CAN_TX_DATA_HI   (*(volatile uint32_t *)(CAN_BASE + 0x0C))
#define CAN_TX_START     (*(volatile uint32_t *)(CAN_BASE + 0x10))
#define CAN_TX_STAT      (*(volatile uint32_t *)(CAN_BASE + 0x10))
#define CAN_RX_STAT      (*(volatile uint32_t *)(CAN_BASE + 0x14))
#define CAN_RX_ID        (*(volatile uint32_t *)(CAN_BASE + 0x18))
#define CAN_RX_DLC       (*(volatile uint32_t *)(CAN_BASE + 0x1C))
#define CAN_RX_DATA_LO   (*(volatile uint32_t *)(CAN_BASE + 0x20))
#define CAN_RX_DATA_HI   (*(volatile uint32_t *)(CAN_BASE + 0x24))
#define CAN_RX_ACK       (*(volatile uint32_t *)(CAN_BASE + 0x28))

/* Status bits */
#define TX_BUSY       (1u << 0)   /* in TX_STAT */
#define RX_PENDING    (1u << 0)   /* in RX_STAT */
#define RX_CRCOK      (1u << 1)   /* in RX_STAT */
#define RX_BUSY       (1u << 2)   /* in RX_STAT */

/* Send a CAN message.
 *   id  : 11-bit CAN ID
 *   dlc : data length 0..8
 *   lo  : bytes 0..3 (byte0 in bits 7..0)
 *   hi  : bytes 4..7
 */
void can_send(uint32_t id, uint32_t dlc, uint32_t lo, uint32_t hi)
{
    while (CAN_TX_STAT & TX_BUSY)   /* wait until the transmitter is free */
        ;
    CAN_TX_ID      = id & 0x7FFu;   /* only 11 bits */
    CAN_TX_DLC     = dlc & 0xFu;    /* 0..8 */
    CAN_TX_DATA_LO = lo;
    CAN_TX_DATA_HI = hi;
    CAN_TX_START   = 1;             /* start sending */
}

/* Fetch a received message (polling).
 * Return 1 = message delivered, 0 = nothing there.
 * On return 1, *id/*dlc/*lo/*hi contain the data,
 * *crcok says whether the frame was error-free.
 */
int can_poll(uint32_t *id, uint32_t *dlc,
             uint32_t *lo, uint32_t *hi, int *crcok)
{
    uint32_t st = CAN_RX_STAT;
    if (!(st & RX_PENDING))
        return 0;                  /* nothing received */

    *crcok = (st & RX_CRCOK) ? 1 : 0;
    *id    = CAN_RX_ID & 0x7FFu;
    *dlc   = CAN_RX_DLC & 0xFu;
    *lo    = CAN_RX_DATA_LO;
    *hi    = CAN_RX_DATA_HI;

    CAN_RX_ACK = 1;                /* clear rx_pending, make room */
    return 1;
}
```

A single data byte is fetched from the packed registers with a shift/mask
operation, e.g. byte 2:

```c
uint8_t byte2 = (uint8_t)((lo >> 16) & 0xFF);
```

More examples and the relation to the finished stack code are shown in
`K3-code-canopen.md`.

---

## 6. CANopen in detail

CANopen (here according to **CiA 301**) turns the raw messages into a standardized
device model. Each node has a configurable **node ID** (`NODEID`), an object
dictionary with its parameters, a state machine and several standardized services.
The following presentation corresponds to the implementation in `canopen.c`.

### 6.1 The COB-ID scheme

Every CANopen message gets its CAN ID according to a fixed scheme, the
**Communication Object Identifier (COB-ID)**: the upper 4 bits are the function
code, the lower 7 bits the node ID.

| Service | COB-ID | Direction / purpose |
|---|---|---|
| NMT | 0x000 | network management (to all), always highest priority |
| SYNC | 0x080 | synchronization message |
| Emergency | 0x080 + id | error message from a node |
| TPDO1 | 0x180 + id | process data, node transmits (Transmit PDO) |
| RPDO1 | 0x200 + id | process data, node receives (Receive PDO) |
| SDO-TX | 0x580 + id | SDO response, server to client |
| SDO-RX | 0x600 + id | SDO request, client to server |
| Heartbeat / NMT error | 0x700 + id | sign of life and bootup |

Because NMT has the COB-ID 0x000 (all leading zeros), it has the highest priority on
the bus – exactly as described in section 2.3.

### 6.2 The NMT state machine

Network management (NMT) determines the operating state a node is in. After
power-up it automatically passes through *initialization* and then sends its bootup
message; after that it is *pre-operational*. An NMT master controls the further
transitions through messages on COB-ID 0x000.

| State | What runs | What does not run |
|---|---|---|
| Initialization | internal startup, then send bootup | no PDOs, no SDOs |
| Pre-operational | SDO, heartbeat, NMT | no PDOs |
| Operational | SDO, heartbeat, NMT, TPDO, RPDO | – (everything active) |
| Stopped | only NMT and heartbeat | no PDOs, no SDOs |

The NMT message has the command in byte 0 and the addressed node ID in byte 1 (0 =
all nodes):

| Byte 0 | Command | Effect |
|---|---|---|
| 0x01 | Start | switch to operational |
| 0x02 | Stop | switch to stopped |
| 0x80 | Enter pre-operational | switch to pre-operational |
| 0x81 | Reset node | reset, to pre-op, send bootup again |
| 0x82 | Reset communication | reset communication, to pre-op, send bootup again |

A brief excerpt in the style of `canopen.c` that processes an NMT message:

```c
/* NMT states */
enum { NMT_INIT, NMT_PREOP, NMT_OPERATIONAL, NMT_STOPPED };

static int nmt_state = NMT_PREOP;   /* after bootup */

void handle_nmt(uint32_t lo)
{
    uint8_t cmd  = (uint8_t)(lo & 0xFF);          /* byte 0 */
    uint8_t node = (uint8_t)((lo >> 8) & 0xFF);   /* byte 1 */

    if (node != 0 && node != NODEID)
        return;                                   /* not addressed to us */

    switch (cmd) {
    case 0x01: nmt_state = NMT_OPERATIONAL; break;   /* Start */
    case 0x02: nmt_state = NMT_STOPPED;     break;   /* Stop  */
    case 0x80: nmt_state = NMT_PREOP;       break;   /* Enter Pre-Op */
    case 0x81:                                       /* Reset Node */
    case 0x82:                                       /* Reset Comm */
        nmt_state = NMT_PREOP;
        send_bootup();                               /* bootup again */
        break;
    }
}
```

### 6.3 Heartbeat and bootup

At startup, every node sends a bootup message **once**: a heartbeat frame on COB-ID
**0x700 + NODEID** with a single data byte **0x00**. This signals to the network: "I
am here, I am now pre-operational."

After that the **heartbeat producer** takes over: it cyclically sends a byte with
the current NMT state on **0x700 + NODEID**. The interval in milliseconds is in the
object dictionary under **0x1017** (heartbeat producer time). This lets every node
see whether a node is still alive and in which state it is.

```c
void send_bootup(void)
{
    can_send(0x700 + NODEID, 1, 0x00, 0);   /* one data byte = 0x00 */
}

/* called periodically, interval = OD entry 0x1017 (ms) */
void heartbeat_tick(void)
{
    uint8_t state;
    switch (nmt_state) {
    case NMT_STOPPED:     state = 0x04; break;
    case NMT_OPERATIONAL: state = 0x05; break;
    case NMT_PREOP:       state = 0x7F; break;
    default:              state = 0x00; break;
    }
    can_send(0x700 + NODEID, 1, state, 0);
}
```

### 6.4 SDO server: reading and writing parameters

The **SDO service (Service Data Object)** serves the targeted reading and writing of
objects in the object dictionary. A client sends a request on **0x600 + NODEID**, the
server answers on **0x580 + NODEID**. For small values (up to 4 bytes) one uses the
**expedited** variant: request and response each fit into one frame.

The structure of an SDO message: byte 0 is the command byte (specifier), bytes 1 and
2 the object index (little-endian), byte 3 the sub-index, bytes 4 to 7 the data.

**Upload (client reads an object):**

- Request: command 0x40, index + sub.
- Server response, command depending on object size:

| Command | Meaning |
|---|---|
| 0x43 | expedited upload response, 4 bytes valid |
| 0x4B | expedited upload response, 2 bytes valid |
| 0x4F | expedited upload response, 1 byte valid |

**Download (client writes an object):**

- Request: command 0x2x (with size indication), index + sub + data.
- Response on success: command **0x60** (download confirmed).

**Abort:** If something goes wrong, the server answers with command **0x80** and a
4-byte abort code in bytes 4..7:

| Abort code | Meaning |
|---|---|
| 0x06020000 | object does not exist |
| 0x06010002 | wrong access (e.g. writing to a read-only object) |

**Upload example** – client reads 0x6000 (digital input, 1 byte, value 0xA5) from a
node with NODEID 5:

```
Anfrage  (COB 0x605):  40 00 60 00 00 00 00 00
Antwort  (COB 0x585):  4F 00 60 00 A5 00 00 00
                       ^^       ^^ ^^ ^^
                       |        |  |  Index 0x6000 (low,high)
                       |        |  Sub-Index 0
                       |        Command 0x4F = 1 Byte gueltig
                       Daten: A5
```

A brief excerpt of an SDO server in the style of `canopen.c`:

```c
/* handle an SDO request on 0x600+NODEID, response on 0x580+NODEID */
void handle_sdo(uint32_t lo, uint32_t hi)
{
    uint8_t  cmd = (uint8_t)(lo & 0xFF);
    uint16_t idx = (uint16_t)(((lo >> 8) & 0xFF) | ((lo >> 8) & 0xFF00));
    uint8_t  sub = (uint8_t)((lo >> 24) & 0xFF);
    uint32_t val;
    int      size;

    if ((cmd & 0xE0) == 0x40) {          /* upload (read) */
        if (od_read(idx, sub, &val, &size)) {
            uint8_t rcmd = (size == 4) ? 0x43 :
                           (size == 2) ? 0x4B : 0x4F;
            uint32_t rlo = rcmd | ((uint32_t)(idx & 0xFF) << 8)
                                | ((uint32_t)(idx >> 8)   << 16)
                                | ((uint32_t)sub          << 24);
            can_send(0x580 + NODEID, 8, rlo, val);
        } else {
            sdo_abort(idx, sub, 0x06020000);   /* does not exist */
        }
    } else if ((cmd & 0xE0) == 0x20) {   /* download (write) */
        if (od_write(idx, sub, hi)) {
            uint32_t rlo = 0x60 | ((uint32_t)(idx & 0xFF) << 8)
                                | ((uint32_t)(idx >> 8)   << 16)
                                | ((uint32_t)sub          << 24);
            can_send(0x580 + NODEID, 8, rlo, 0);   /* confirm */
        } else {
            sdo_abort(idx, sub, 0x06010002);   /* wrong access */
        }
    }
}
```

### 6.5 PDO: process data

While SDO is meant for occasional configuration, **PDOs (Process Data Objects)**
carry the ongoing process data – fast and without protocol overhead. PDOs run only in
the **operational** state.

- **TPDO1** (COB **0x180 + NODEID**): With it the node periodically *sends*, in the
  operational state, the digital input from object **0x6000**.
- **RPDO1** (COB **0x200 + NODEID**): With it the node *receives*, in the operational
  state, and writes the value to the digital output **0x6200**.

```c
/* send TPDO1: carries the digital input (0x6000) */
void send_tpdo1(void)
{
    if (nmt_state != NMT_OPERATIONAL)
        return;
    uint8_t din = od_digital_input();      /* object 0x6000 */
    can_send(0x180 + NODEID, 1, din, 0);
}

/* receive RPDO1: writes the digital output (0x6200) */
void handle_rpdo1(uint32_t lo)
{
    if (nmt_state != NMT_OPERATIONAL)
        return;
    od_set_digital_output((uint8_t)(lo & 0xFF));   /* object 0x6200 */
}
```

The timing relationship (when TPDO, when RPDO, how this interacts with NMT start) is
presented in detail in `V12-canopen-fluss-detail.md`.

### 6.6 The object dictionary

The object dictionary (OD) is the central table of all parameters of a node,
addressed by index and sub-index. In the project it contains at least these entries:

| Index | Name | Value / meaning |
|---|---|---|
| 0x1000 | Device type | = 0 |
| 0x1017 | Heartbeat producer time | = 1000 ms |
| 0x6000 | 8-bit digital input | = 0xA5, sent via TPDO |
| 0x6200 | 8-bit digital output | set via RPDO/SDO |

This is how the services interlock: SDO reads/writes these objects in a targeted way,
TPDO1 cyclically sends 0x6000, RPDO1 cyclically writes 0x6200, and 0x1017 determines
the heartbeat interval.

---

## 7. Verification

The entire stack – hardware plus software – is tested automatically. The script
**`sim_can.sh`** builds `canopen.c` and lets it run on the SoC (`rv32ima_mmu_core`
together with `can_mac`), against a simulated CAN master in the testbench
**`tb_canopen.v`**. Several nodes there are connected via a **wired-AND** to the
common bus – exactly the dominant/recessive behavior from section 2.2.

The check comprises five sub-tests:

| No. | Sub-test | Checks |
|---|---|---|
| 1 | Bootup / heartbeat | node sends bootup 0x700+id and cyclic heartbeat |
| 2 | SDO upload | targeted reading of an object yields the correct value |
| 3 | SDO download | targeted writing is accepted and confirmed |
| 4 | NMT start with TPDO | after NMT start the node sends TPDO1 |
| 5 | RPDO | received RPDO1 sets the digital output 0x6200 |

The result of the run reads:

```
CANopen PASS 5/5
```

With that, bootup/heartbeat, both SDO directions as well as TPDO and RPDO in
interplay with the NMT state machine are demonstrated.

---

## 8. Use and outlook

### 8.1 What CANopen is good for

CANopen is a protocol widely used in industry and vehicle technology for
**distributed I/O** and device networking: sensors, actuators, drives and controllers
hang on the same two-wire bus and exchange data via a standardized device model.
Thanks to the COB-ID priority scheme, important messages get through first, and the
state machine makes the startup and shutdown of the network manageable. For a
home-built SoC, CANopen is a tangible example of how raw bit transmission becomes a
real application protocol.

### 8.2 Next hardware steps (honestly)

The project hardware is deliberately minimal (section 3.3). To go onto a real, mixed
CAN bus, these steps would be necessary:

- **Real arbitration:** `can_tx` would have to read back the bus during the ID phase
  and *lose* arbitration as soon as it transmits recessive (1) but reads back
  dominant (0) from a foreign, higher-priority ID – then withdraw and transmit again
  later.
- **Error frames and error counters:** error frames per the CAN standard as well as
  transmit/receive error counters (TEC/REC) with the states error-active,
  error-passive and bus-off, so that defective nodes do not block the bus.
- **Extended frames:** support for the 29-bit IDs (CAN 2.0B) in addition to the
  current 11-bit standard format.
- **More PDOs:** beyond TPDO1/RPDO1, further PDO channels and their configuration
  (PDO mapping) in the object dictionary.
- **Linux connection:** a **SocketCAN** driver, so that the CAN controller appears
  under Linux as a normal network interface (`can0`) and standard tools such as
  `candump`/`cansend` become usable. This fits the Linux-toolkit roadmap of this
  project.

With these extensions, today's easily understood minimal CAN would become a more
standard-conforming controller – without anything having to change in the clean
layering (bit level, controller, CANopen).
