# E1 – CAN Bus & CANopen Stack

The custom RISC-V can do more than compute – it can also become **fieldbus-capable**. In
this chapter it gets a **CAN interface** (hardware) and a
**CANopen stack** (software), as you find them in industrial, automotive, and
automation technology.

## E1.1 What Is CAN?

**CAN** (Controller Area Network) is a robust, differential two-wire bus
for short messages. Properties:
- **message-based**: each message has an **ID** (11 bits for CAN 2.0A), which
  also determines the priority (smaller ID = higher priority).
- **up to 8 data bytes** per frame, protected with a CRC.
- **wired-AND bus**: a "dominant" bit (0) wins over "recessive" (1)
  → non-destructive arbitration.

```
   Frame:  SOF | ID (11) | RTR | IDE | r0 | DLC (4) | Daten (0..8 B) | CRC | ACK | EOF
```

## E1.2 The CAN Hardware (`can_mac.v`)

The project has ready-made cores `can_tx.v` (transmitter) and `can_rx.v` (receiver) with
bit stuffing and CRC-15. We wrap them in a **memory-mapped controller**
`can_mac.v`:

| Register | Purpose |
|----------|-------|
| TX_ID, TX_DLC, TX_DATA_LO/HI | assemble frame |
| TX_START / TX_STAT | send / busy |
| RX_STAT | frame received? CRC ok? |
| RX_ID, RX_DLC, RX_DATA_LO/HI | received frame |
| RX_ACK | acknowledge reception |

For a real bus you connect `can_tx_o`/`can_rx_i` to a **CAN
transceiver** (e.g. SN65HVD230) – which turns the FPGA logic level into the
differential bus lines CANH/CANL. In simulation we couple several
nodes via **wired-AND**.

## E1.3 What Is CANopen?

**CANopen** (CiA 301) is an **application protocol** on top of CAN. It defines *how*
devices announce themselves, configure themselves, and exchange data. Core concepts:

- **Object dictionary (OD):** a table of all parameters/data of a device,
  addressed via index (16 bits) + subindex (8 bits). E.g. `0x1000` = device type,
  `0x1017` = heartbeat time, `0x6000` = digital input.
- **NMT (Network Management):** state machine Init → Pre-Operational →
  Operational / Stopped, controlled by the master.
- **SDO (Service Data Object):** targeted reading/writing of individual OD entries
  (COB-ID `0x600+id` request, `0x580+id` response).
- **PDO (Process Data Object):** fast, cyclic process data exchange
  (TPDO `0x180+id` sends, RPDO `0x200+id` receives).
- **Heartbeat:** `0x700+id` periodically reports the state (sign of life).

## E1.4 The COB-ID Overview

```
   0x000           NMT-Kommandos (Master -> alle)
   0x080           SYNC
   0x180 + NodeID  TPDO1 (Knoten sendet Prozessdaten)
   0x200 + NodeID  RPDO1 (Knoten empfängt Prozessdaten)
   0x580 + NodeID  SDO-Antwort (Knoten -> Master)
   0x600 + NodeID  SDO-Anfrage (Master -> Knoten)
   0x700 + NodeID  Heartbeat / Bootup
```

## E1.5 Our CANopen Slave (`canopen.c`)

The firmware implements a **CANopen slave** (Node ID 10):
```mermaid
stateDiagram-v2
    [*] --> Init
    Init --> PreOp: Send bootup (0x70A, 0x00)
    PreOp --> Operational: NMT start (0x000, [0x01,10])
    Operational --> Stopped: NMT stop
    Stopped --> PreOp: NMT PreOp
    Operational --> Operational: Send TPDO + heartbeat
```
Sequence in operation:
1. **Bootup:** at start a heartbeat `0x70A` with data byte `0x00` → state
   Pre-Operational.
2. **SDO server:** to a read request `0x600+id` (e.g. index `0x1000`) the
   node responds with `0x580+id` and the value.
3. **NMT:** command `0x000` `[0x01, 10]` → **Operational**.
4. **Operational:** the node cyclically sends **TPDO1** (`0x18A`) and
   **heartbeat** (`0x70A`, state `0x05`).

## E1.6 Verification (Simulation)

`tb_canopen.v` places the node + a **TB master** on a shared CAN bus
(wired-AND). The master waits for the bootup, sends SDO read + NMT start, and
checks the responses:
```bash
./sim_can.sh      # erwartet: CANopen PASS 5/5
```
Checked: bootup, SDO response (command `0x43`, 4-byte upload), operational
heartbeat (`0x05`), TPDO1.

## E1.7 On Real Hardware

For a physical bus: `can_tx_o`/`can_rx_i` to a **CAN transceiver**
(external module), whose CANH/CANL go to the bus, with 120-Ω termination resistors at
the ends. Then the custom RISC-V can talk to real CANopen devices/masters.

## E1.8 Summary

- **CAN** is a robust, priority-driven message bus; `can_mac.v`
  makes it available memory-mapped (external transceiver for the bus level).
- **CANopen** defines the object dictionary, NMT, SDO, PDO, heartbeat.
- `canopen.c` is a functional **CANopen slave** (bootup, SDO server,
  NMT, TPDO, heartbeat).
- Verified against a TB master: **PASS 5/5**.

---

*Continue with [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).*
