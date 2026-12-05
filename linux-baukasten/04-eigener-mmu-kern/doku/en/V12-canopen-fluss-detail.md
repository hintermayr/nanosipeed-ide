# V12 – The CANopen message flow on the bus

[E1](E1-can-canopen.md) explained CAN and CANopen as a concept, [K3](K3-code-canopen.md)
walked through the C code of `canopen.c`. Here we look at what's **really on
the wire**: the actual CAN frames with their COB-IDs and data bytes, in the
order in which they occur over time. Not how the code is structured
(that's K3), but *which message goes over the bus when with what content* –
documented against `canopen.c` and `tb_canopen.v`.

## V12.1 Starting point: a slave named "node 10"

Our RISC-V is a **CANopen slave** with the fixed **node ID 10**. In the code this is
in a single line:

```c
#define NODEID 0x0Au    /* Knoten-ID 10 */
```

The testbench confirms the same number: `localparam NODE = 11'h00A;`. The node ID is
the pivot in CANopen: almost every COB-ID (CAN identifier) arises from
a fixed **function base** plus the node ID. For node 10 this gives, concretely:

```
   0x000           NMT-Kommandos        (Master -> alle Knoten, keine Node-ID)
   0x080           SYNC                 (Master -> alle Knoten, keine Node-ID)
   0x180 + 10 = 0x18A   TPDO1           (Knoten 10 SENDET Prozessdaten)
   0x200 + 10 = 0x20A   RPDO1           (Knoten 10 EMPFÄNGT Prozessdaten)
   0x580 + 10 = 0x58A   SDO-Antwort     (Knoten 10 -> Master)
   0x600 + 10 = 0x60A   SDO-Anfrage     (Master -> Knoten 10)
   0x700 + 10 = 0x70A   Heartbeat / Bootup (Knoten 10 -> alle)
```

💡 **Why the base plus node ID?** Every slave on the bus has a different node ID and
thus automatically different COB-IDs. This way up to 127 devices talk on the same wire without
their IDs colliding – and the lower ID wins the arbitration on top of that
([E1](E1-can-canopen.md)). The "broadcast" services NMT (`0x000`) and SYNC (`0x080`)
carry *no* node ID: they go to everyone.

Two things are hardwired in the code and will meet us again shortly: the
send routine `can_send(id, dlc, lo, hi)` writes the ID, length (DLC), and up to 8
data bytes into the controller `can_mac.v`. The 8 bytes are present as two 32-bit words
`lo` and `hi`; **byte 0 is the least-significant byte of `lo`** (little-endian),
byte 4 the least-significant of `hi`. We need this ordering to read the
data bytes correctly below.

## V12.2 The life cycle as a message flow

Before we dissect individual frames, the whole dialog master ↔ node 10 as a
sequence – exactly the order that `tb_canopen.v` plays through and signs off with *PASS 5/5*:

```mermaid
sequenceDiagram
    participant M as CANopen master (TB)
    participant B as CAN bus (wired-AND)
    participant N as Node 10 (RISC-V)
    Note over N: Reset -> Init
    N->>B: 0x70A  [00]            (Bootup)
    B->>M: Bootup received
    Note over N: State = PRE-OPERATIONAL (0x7F)
    M->>B: 0x60A  [40 00 10 00 ..] (SDO read index 0x1000)
    B->>N: SDO request
    N->>B: 0x58A  [43 00 10 00 00 00 00 00] (SDO response: DeviceType=0)
    B->>M: value read
    M->>B: 0x000  [01 0A]          (NMT start to node 10)
    B->>N: NMT command
    Note over N: State = OPERATIONAL (0x05)
    N->>B: 0x70A  [05]            (Heartbeat, now Operational)
    N->>B: 0x18A  [A5 00]         (TPDO1: digital input + counter)
    B->>M: process data
    M->>B: 0x20A  [xx]            (RPDO1: set digital output)
    B->>N: RPDO received
    loop cyclic
        N->>B: 0x70A [05] Heartbeat
        N->>B: 0x18A [A5 nn] TPDO1
    end
```

Every arrow is a real CAN frame. The following sections document, data byte by
data byte, where each value comes from.

## V12.3 Frame 1 – the bootup message (`0x70A`)

Right after reset, as the very first act in `main()`, the node announces itself:

```c
can_send(0x700u+NODEID, 1, 0x00u, 0);   /* Bootup */
nmt = ST_PREOP;
```

On the bus this gives:

| Field | Value |
|------|------|
| COB-ID | `0x70A` (= 0x700 + 10) |
| DLC | 1 (one data byte) |
| Data byte 0 | `0x00` |

The bootup message is, in CiA 301, a **special case of the heartbeat**: the same
COB-ID `0x700+id`, but the data byte `0x00` means "I was just born and
go to Pre-Operational". `tb_canopen.v` recognizes it exactly that way:

```verilog
if (mrid==11'h70A && (mrdata[7:0]==8'h00)) got_bootup=1;
```

💡 **Why does the bootup come first?** The master doesn't know beforehand whether a node is on the
bus and whether it's alive. The bootup is the "hello, I'm here" – only after that may
the master begin to configure. That's why the TB master in `mstate 0` explicitly
waits for `got_bootup` before it sends anything.

After the bootup the node stands in **Pre-Operational**. In this state the
SDO server already runs (configuration is allowed), but **no PDOs** flow yet –
those only come in Operational.

## V12.4 Frame 2 & 3 – reading an OD entry via SDO (`0x60A` → `0x58A`)

Now the master wants to know *what kind* of device is answering there. It reads the
**device type**, OD index `0x1000` subindex `0x00` – the mandatory entry of every
CANopen device. This is an **expedited SDO upload** (a read operation that fits into a
single frame).

### The request (master → node 10)

From the testbench, `mstate 0`:

```verilog
mid<=11'h60A; mdlc<=8;
mdata<={32'h0,8'h00,8'h10,8'h00,8'h40}; // b0=0x40, idx=0x1000, sub=0
```

| Field | Value |
|------|------|
| COB-ID | `0x60A` (= 0x600 + 10) |
| DLC | 8 |
| Data bytes | `40 00 10 00 00 00 00 00` |

The node breaks these bytes apart in `handle_sdo()` exactly like this:

```c
unsigned cmd = lo&0xFF;                               /* 0x40 */
unsigned idx = ((lo>>8)&0xFF)|(((lo>>16)&0xFF)<<8);   /* 0x1000 */
unsigned sub = (lo>>24)&0xFF;                         /* 0x00 */
```

- **Byte 0 = `0x40`** is the SDO command byte: the upper bits `010` = "initiate
  upload request" – the master *reads*.
- **Byte 1/2 = `00 10`** are the index, read little-endian so `0x1000`.
- **Byte 3 = `0x00`** is the subindex.
- Bytes 4..7 are meaningless on a read request (`00`).

### The response (node 10 → master)

The node finds `idx==0x1000` and answers with `sdo_resp(0x43, idx, sub, od_1000)`,
where `od_1000 = 0x00000000` (device type). `sdo_resp` assembles the bytes like this:

```c
unsigned lo = b0 | ((idx&0xFF)<<8) | (((idx>>8)&0xFF)<<16) | ((sub&0xFF)<<24);
can_send(0x580u+NODEID, 8, lo, val);
```

| Field | Value |
|------|------|
| COB-ID | `0x58A` (= 0x580 + 10) |
| DLC | 8 |
| Data bytes | `43 00 10 00 00 00 00 00` |

- **Byte 0 = `0x43`** is the response command byte. Decoded: `scs=010` (upload
  response), `n=00` → 0 invalid bytes, so **all 4 data bytes valid**, `e=1`
  (expedited), `s=1` (size given). In short: "here are 4 bytes of payload".
- **Byte 1/2/3 = `00 10 00`** mirror back index `0x1000` and subindex `0x00` –
  so the master knows which request was answered.
- **Byte 4..7 = `00 00 00 00`** is the value: device type `0x00000000`.

The testbench checks exactly this command byte as its own point:

```verilog
chk(got_sdoresp && sdoresp_data[7:0]==8'h43, "SDO cmd=0x43 (4-Byte Upload)");
```

### Other OD entries, other command bytes

`handle_sdo()` knows several entries, and the command byte of the response depends on the
**data size** – that's not a freely chosen value but CiA-301 encoding:

| Index | Meaning | Value | Response cmd | Data bytes on the bus |
|-------|-----------|------|-------------|------------------------|
| `0x1000` | device type | `0x00000000` | `0x43` (4 bytes) | `43 00 10 00 00 00 00 00` |
| `0x1017` | heartbeat time [ms] | `1000` (`0x3E8`) | `0x4B` (2 bytes) | `4B 17 10 00 E8 03 00 00` |
| `0x6000` | digital input (8 bit) | `0xA5` | `0x4F` (1 byte) | `4F 00 60 00 A5 00 00 00` |
| `0x6200` | digital output (8 bit) | var. | `0x4F` (1 byte) | `4F 00 62 00 vv 00 00 00` |

💡 **Where do the cmd bytes 0x43 / 0x4B / 0x4F come from?** All of them carry `010` (upload
response) at the top and `e=s=1`. Only the field `n` (bits 3..2) counts the **un**used
data bytes: `0x43` → n=0 → 4 valid, `0x4B` → n=2 → 2 valid, `0x4F` → n=3 → 1 valid.
The 2 bytes of heartbeat time `0x03E8` appear little-endian as `E8 03`.

If the node doesn't find an index, it sends, instead of data, an **abort**:
`sdo_resp(0x80, idx, sub, 0x06020000u)` – command byte `0x80`, abort code `0x06020000`
("object does not exist in the object dictionary"). A write attempt on a non-writable
entry returns `0x06010002` ("unsupported access to object").

## V12.5 Frame 4 – NMT start: the node is "armed" (`0x000`)

The master has identified the device and switches it into the working state. For this
the NMT command. From the testbench, `mstate 1`:

```verilog
mid<=11'h000; mdlc<=2; mdata<={48'h0,NODE[7:0],8'h01};
```

| Field | Value |
|------|------|
| COB-ID | `0x000` (NMT, highest priority on the whole bus) |
| DLC | 2 |
| Data byte 0 | `0x01` (command "Start Remote Node") |
| Data byte 1 | `0x0A` (target node ID = 10) |

The node evaluates this in `handle_nmt()`:

```c
unsigned cs = lo&0xFF, target = (lo>>8)&0xFF;   /* cs=0x01, target=0x0A */
if (target!=0 && target!=NODEID) return;        /* nicht für uns? ignorieren */
if (cs==0x01){ nmt=ST_OPER; ps("NMT -> OPERATIONAL\n"); }
```

- **Byte 0 = command specifier (cs):** `0x01` = start, `0x02` = stop, `0x80` =
  back to Pre-Operational, `0x81`/`0x82` = reset.
- **Byte 1 = target node ID:** `0x0A` (10). A `0` here would mean "to all nodes".

💡 **Why does the NMT frame carry the node ID *in the data byte*, not in the COB-ID?** Because
`0x000` is the only COB-ID that all nodes listen to simultaneously. Only byte 1
decides who is really meant. This way a master with `target=0` can start the whole
bus in one frame.

After this frame, `nmt = ST_OPER` (`0x05`). Now – and only now – process data flows.

## V12.6 Frame 5+ – TPDO1, RPDO1, and the operational heartbeat

### The heartbeat changes its content

The heartbeat producer runs periodically the whole time and always sends under `0x70A`
– but its **data byte is the current NMT state**:

```c
can_send(0x700u+NODEID, 1, nmt, 0);   /* Datenbyte = nmt */
```

That's why the *content* of the same frame changes over the life cycle:

| Point in time | COB-ID | Data byte 0 | Meaning |
|-----------|--------|-------------|-----------|
| after reset | `0x70A` | `0x00` | Bootup |
| Pre-Operational | `0x70A` | `0x7F` | Pre-Operational |
| after NMT start | `0x70A` | `0x05` | Operational |
| after NMT stop | `0x70A` | `0x04` | Stopped |

These numbers aren't an invention but the CiA-301 status codes; in the code they are
`ST_PREOP 0x7F`, `ST_OPER 0x05`, `ST_STOP 0x04`. The testbench requires the
operational heartbeat as its own check point:

```verilog
if (mrid==11'h70A && (mrdata[7:0]==8'h05)) got_ophb=1;
```

### TPDO1 – the node sends process data (`0x18A`)

In the operational state the node fires its first transmit PDO cyclically:

```c
if (nmt==ST_OPER && (int)(MTIME_LO - next_pdo) >= 0){
    can_send(0x180u+NODEID, 2, od_6000 | ((pdocnt&0xFF)<<8), 0);
    pdocnt++;
}
```

| Field | Value |
|------|------|
| COB-ID | `0x18A` (= 0x180 + 10) |
| DLC | 2 |
| Data byte 0 | `0xA5` (= `od_6000`, the digital input) |
| Data byte 1 | `pdocnt` (counter, +1 on each TPDO: `00`, `01`, `02`, …) |

So the first TPDO is on the bus as `A5 00`, the next as `A5 01`, etc. The
PDO needs – unlike the SDO – **no protocol command byte**: all 8 bytes are
pure payload. That's the whole point of PDOs: maximum throughput, minimal
overhead. The testbench catches it with:

```verilog
if (mrid==11'h18A) got_tpdo=1;
```

### RPDO1 – the node receives process data (`0x20A`)

Conversely, the node accepts process data under `0x20A` – but only in the
operational state:

```c
else if (id==0x200u+NODEID && nmt==ST_OPER){
    od_6200 = lo&0xFF;            /* Byte 0 -> digitaler Ausgang */
    ps("RPDO: out="); ph(od_6200); pc('\n');
}
```

| Field | Value |
|------|------|
| COB-ID | `0x20A` (= 0x200 + 10) |
| DLC | 1 (min.) |
| Data byte 0 | new value of the digital output `od_6200` |

💡 **TPDO and RPDO are mirror images.** What one node sends as TPDO `0x18A`,
another can receive as RPDO on exactly this COB-ID – you only have to "wire" the
COB-IDs appropriately (PDO mapping/linking). The bus itself knows no
"sender" and "receiver", only identifiers. That's why here it's `0x200+id` on
receive and `0x180+id` on send: two separate function bases for the two
directions.

For completeness: the COB-ID **`0x080` (SYNC)** belongs to the
CiA-301 scheme and synchronizes all PDOs to one beat in large networks.
Our minimal slave evaluates no SYNC (`canopen.c` handles only
`0x000`, `0x60A`, and `0x20A` in the receive switch); its TPDOs are time-controlled
via the CLINT counter. SYNC is thus part of the scheme but deliberately not implemented
in this firmware.

## V12.7 The NMT state machine

Behind all these messages stands a state machine that *decides which
frames are allowed at all*. It lives in the variable `nmt` and is switched by the
NMT commands (`0x000`):

```mermaid
stateDiagram-v2
    [*] --> Init: Power-On / Reset
    Init --> PreOperational: Bootup 0x70A [00] automatic
    PreOperational --> Operational: NMT 0x000 [01,0A]  (cs=0x01)
    Operational --> PreOperational: NMT 0x000 [80,0A]  (cs=0x80)
    Operational --> Stopped: NMT 0x000 [02,0A]  (cs=0x02)
    Stopped --> Operational: NMT 0x000 [01,0A]
    Stopped --> PreOperational: NMT 0x000 [80,0A]
    PreOperational --> Init: NMT 0x000 [81/82,0A] (Reset)
    Operational --> Init: NMT 0x000 [81/82,0A] (Reset)
    Stopped --> Init: NMT 0x000 [81/82,0A] (Reset)
    note right of PreOperational
        Heartbeat: 0x70A [7F]
        SDO allowed, NO PDO
    end note
    note right of Operational
        Heartbeat: 0x70A [05]
        SDO + TPDO 0x18A + RPDO 0x20A
    end note
    note right of Stopped
        Heartbeat: 0x70A [04]
        only NMT + Heartbeat
    end note
```

The transitions correspond to byte 0 of the NMT frame in `handle_nmt()`:

| cs (byte 0) | Transition | What happens immediately on the bus |
|-------------|----------|---------------------------------|
| `0x01` | → Operational | next heartbeat carries `0x05`, TPDOs begin |
| `0x02` | → Stopped | next heartbeat carries `0x04`, PDOs stop |
| `0x80` | → Pre-Operational | heartbeat carries `0x7F`, PDOs stop |
| `0x81` / `0x82` | → Reset | a **new bootup** `0x70A [00]` is sent |

The reset path is especially visible in the code, because it triggers a bootup again –
the life cycle begins anew:

```c
else if (cs==0x81||cs==0x82){ nmt=ST_PREOP; can_send(0x700u+NODEID,1,0x00,0); ps("NMT -> RESET\n"); }
```

💡 **What does the state mean for the bus traffic?** Pre-Operational: configure via
SDO, but no process data. Operational: full speed – SDO, TPDO, RPDO, heartbeat.
Stopped: radio silence except for heartbeat and NMT (the node stays commandable but does
nothing). Exactly for this reason the code gates the PDO logic with `nmt==ST_OPER`: the
state machine *is* the access control to the bus.

An honest limitation: strictly by CiA 301, in the *Stopped* state no
SDO should run either. Our minimal firmware gates only the **PDOs** on the state; the
SDO server stays reachable in all states. For this project's teaching and simulation purposes,
this is deliberately simplified ([K3](K3-code-canopen.md)).

## V12.8 The time axis: when does which frame fire?

The periodic frames hang on the CLINT counter `MTIME_LO`. `canopen.c` deliberately sets
**simulation-small** intervals, so that the testbench sees several
heartbeats and TPDOs in a few milliseconds:

```c
unsigned next_hb  = MTIME_LO + 20000u;   /* Heartbeat alle 20000 Ticks */
unsigned next_pdo = MTIME_LO + 30000u;   /* TPDO alle 30000 Ticks      */
```

- The **heartbeat** goes out every ~20000 ticks – in real operation these would be the
  **1000 ms** stored in OD entry `0x1017` (this value is of course readable via SDO,
  see V12.4).
- The **TPDO** goes out in the operational state every ~30000 ticks.
- The order isn't rigid: heartbeat and TPDO have different periods and
  different COB-IDs (`0x70A` vs. `0x18A`), they interleave on the bus. On a
  simultaneous send request the smaller COB-ID wins the arbitration – `0x18A`
  (TPDO) has priority over `0x70A` (heartbeat) ([E1](E1-can-canopen.md)).

The overflow-safe comparison `(int)(MTIME_LO - next) >= 0` ensures that the
due-time test stays correct even across the 32-bit counter overflow – a
detail that's in [K3](K3-code-canopen.md), but which here explains *why* the frames
stay cleanly timed.

## V12.9 Verification: PASS 5/5 in simulation

The entire message flow described above is **verified in simulation**.
`tb_canopen.v` ties the node and a TB master together over a **wired-AND bus**
(`assign canbus = dut_tx & m_can;`) and logs every frame with:

```
[BUS] id=0x70A dlc=1 data=0x0000000000000000 crc=1
[BUS] id=0x58A dlc=8 data=0x0000000000100043 crc=1
[BUS] id=0x18A dlc=2 data=0x00000000000000A5 crc=1
...
CANopen PASS 5/5
```

The five check points are exactly the frames of this chapter:

1. **Bootup** `0x70A [00]`
2. **SDO response** `0x58A`
3. **SDO cmd `0x43`** (4-byte upload of index `0x1000`)
4. **Operational heartbeat** `0x70A [05]`
5. **TPDO1** `0x18A`

Start via:

```bash
./sim_can.sh      # erwartet: CANopen PASS 5/5
```

⚠️ **Simulation is not the real bus.** In the testbench a simple
`dut_tx & m_can` replaces the physical bus. For a *real* CAN bus you need a
**transceiver** (e.g. SN65HVD230) that turns the FPGA logic level into the differential
lines CANH/CANL, together with 120 Ω termination resistors at both ends. The
COB-IDs and sequences then stay bit for bit the same – only the bus level is then
real ([E1](E1-can-canopen.md)).

## V12.10 Summary

- Our node is a **CANopen slave node ID 10**; every COB-ID is base + 10:
  `0x70A` (heartbeat/bootup), `0x60A`/`0x58A` (SDO), `0x18A` (TPDO1), `0x20A` (RPDO1),
  plus the broadcast services `0x000` (NMT) and `0x080` (SYNC).
- The life cycle on the bus: **bootup** `0x70A [00]` → **SDO dialog**
  `0x60A` → `0x58A` → **NMT start** `0x000 [01 0A]` → **Operational** with
  cyclic **heartbeat** `0x70A [05]` and **TPDO** `0x18A [A5 nn]`.
- Every frame was documented with concrete COB-IDs and data bytes from `canopen.c` and
  `tb_canopen.v` – including the SDO command bytes `0x40`/`0x43`/`0x4B`/`0x4F`.
- The **NMT state machine** (Init → Pre-Operational → Operational/Stopped)
  decides which frames are allowed at all, and switches the state via the
  NMT command `0x000`.
- Everything is **verified in simulation** (`sim_can.sh` → *PASS 5/5*); the real bus
  additionally needs a transceiver.

---

*The C code behind this is shown by [K3 – Code walkthrough: the CANopen slave](K3-code-canopen.md),
the fundamentals of CAN and CANopen by [E1 – CAN bus & CANopen stack](E1-can-canopen.md).
Back to the [table of contents](00-index.md).*
