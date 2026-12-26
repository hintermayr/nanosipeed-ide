# ECATS – EtherCAT Slave: the Datagram Base Skeleton in the FPGA

## 1. Introduction – from Concept to Built Block

The concept chapter **ECAT** (`ECAT-ethercat-konzept.md`) clarified the theory:
what EtherCAT is, why it works so fast and so exactly synchronously, of which
building blocks a real slave consists – and why one **fundamentally cannot build an
EtherCAT participant out of a WIZnet module (W5500)**. The W5500 works
at the TCP/IP level and encapsulates the Ethernet layer away completely; EtherCAT,
however, sits directly on raw Ethernet frames (EtherType `0x88A4`), without TCP, without
sockets. That is a problem of principle, not a problem of diligence. The detailed
reasoning is in ECAT and is not repeated here.

This chapter supplements the concept with what ECAT deliberately left open:
an **actually built, simulation-verified block**. It is called
`src/cores/ecat_esc.v` and is the **datagram base skeleton** of an EtherCAT slave
controller (ESC). Its task is narrowly circumscribed and honestly named:

> It processes **one** EtherCAT datagram as a **byte stream "on the fly"** –
> exactly the heart that was described in the concept chapter as "processing on the fly".
> Each byte of the datagram comes in with a clock strobe,
> is evaluated immediately, and the core returns response bytes and an
> incremented working counter.

What this base skeleton is **not** – PHY, MAC, forwarding, FMMU, SyncManager,
Distributed Clocks – is listed mercilessly in section 5. But first, that
which demonstrably works.

---

## 2. The EtherCAT Datagram in Detail

An EtherCAT frame sits inside a **perfectly ordinary Ethernet frame** with the
EtherType **`0x88A4`**. Behind the EtherCAT header (not treated here) follow
one or more **datagrams**. Exactly one such datagram is processed by the core.

### 2.1 Structure of a Datagram

The order of the fields in the byte stream is fixed. The header comprises **10 bytes**,
after which come the payload data and, at the end, the working counter:

| Offset | Field    | Size     | Meaning                                                |
|-------:|----------|----------|--------------------------------------------------------|
| 0      | Cmd      | 1 byte   | command (read/write, see 2.2)                          |
| 1      | Idx      | 1 byte   | index – assigned by the master, passed through by the slave |
| 2–3    | ADP      | 2 bytes  | address position (device address / position address)  |
| 4–5    | ADO      | 2 bytes  | address offset – the memory offset in the slave        |
| 6–7    | Len      | 2 bytes  | 11-bit length field + flags (remaining bits)           |
| 8–9    | IRQ      | 2 bytes  | interrupt status bits                                  |
| 10 …   | Data     | Len bytes | payload data (written in on a write, overwritten on a read) |
| …+0..1 | WKC      | 2 bytes  | working counter (incremented by the slave)             |

The **address** specification is thus together 4 bytes: ADP (2) + ADO (2). For the
base skeleton, above all the **ADO** counts – it is the offset into the local
process RAM at which reading or writing takes place. The **Len** field carries the
payload length in its lower **11 bits**; the remaining bits of the two bytes
are flags and are not evaluated here.

### 2.2 The Commands (Cmd Byte)

The first byte determines whether and how the slave reacts. EtherCAT knows several
addressing modes (auto-increment, configured, broadcast, logical), each as a
read and write variant:

| Direction | Command  | Cmd byte | Addressing                          |
|-----------|----------|---------:|-------------------------------------|
| Read      | APRD     | `0x01`   | auto-increment physical read        |
| Read      | FPRD     | `0x04`   | configured physical read            |
| Read      | BRD      | `0x07`   | broadcast read                      |
| Read      | LRD      | `0x0A`   | logical read                        |
| Write     | APWR     | `0x02`   | auto-increment physical write       |
| Write     | FPWR     | `0x05`   | configured physical write           |
| Write     | BWR      | `0x08`   | broadcast write                     |
| Write     | LWR      | `0x0B`   | logical write                       |

The core only distinguishes **read versus write** – for the base skeleton the
addressing mode is irrelevant, the local behavior (read from or write to the RAM
from ADO) is the same. The four read codes and four write codes are therefore
combined into one internal signal `is_read` / `is_write` each.

### 2.3 The Working Counter (WKC)

The **working counter** is the last 2 bytes of the datagram. It is the
acknowledgment system of EtherCAT: Every slave that has **successfully** processed an
access **increments the WKC by 1** while the frame passes through. The master
knows in advance exactly which WKC value it expects back (e.g. "three slaves should
process this datagram → WKC must be 3 higher"). If the returning
value deviates, the master immediately recognizes that a slave was missing or did not react –
without a timeout, without individual polling. That is the heart of EtherCAT's robustness.

#### How the WKC Reveals the Processed Slaves to the Master

The trick of the working counter is that it is **not reported back per slave**, but
**incremented in the same field** while the frame passes through. The master sets the
WKC to 0 when sending and knows from its configuration how many accesses the
datagram should trigger. Every increment rule is fixed:

| Access type in the slave | WKC increase | Meaning |
| --- | --- | --- |
| Successful read (e.g. FPRD) | +1 | slave placed its data into the frame |
| Successful write (e.g. FPWR) | +1 | slave took the data from the frame |
| Successful read and write (LRW) | +3 | +1 for the read part, +2 for the write part (so the master distinguishes both) |
| No hit (address/status does not match) | +0 | this slave was not meant or not ready |

**Worked through:** If the master expects three writing slaves for a datagram, the
returning WKC must be exactly 3. If 2 comes back, exactly one slave is missing –
the master immediately knows "one did not participate", without polling every slave
individually and without waiting for a timeout. This one number replaces the entire
acknowledgment business that, with TCP, runs individually per connection. The core built in the
project implements exactly the first two rows of the table (+1 per read or
write access), see section 3.3.

### 2.4 The Datagram Pass Byte by Byte

To make "on the fly" tangible, here is the same data stream from the core's view – an
FPWR datagram that writes 4 bytes to offset 0x10:

```
Takt  in_valid in_byte  Phase  Aktion im Kern
----  -------- -------  -----  --------------------------------------------
 1       1      0x05    H hb0  cmd = 0x05 (FPWR) -> is_write wird wahr
 2       1      0x00    H hb1  Idx (ignoriert)
 3       1      0x00    H hb2  ADP low (ignoriert)
 4       1      0x00    H hb3  ADP high (ignoriert)
 5       1      0x10    H hb4  ado = 0x10  (Speicheroffset gemerkt)
 6       1      0x00    H hb5  ADO high (ignoriert)
 7       1      0x04    H hb6  len[7:0] = 4
 8       1      0x00    H hb7  len[10:8] = 0  -> len = 4
 9       1      0x00    H hb8  IRQ low (ignoriert)
10       1      0x00    H hb9  IRQ high -> Umschalten in Datenphase, di=0
11       1      0xDE    D di0  ram[0x10] <= 0xDE
12       1      0xAD    D di1  ram[0x11] <= 0xAD
13       1      0xBE    D di2  ram[0x12] <= 0xBE
14       1      0xEF    D di3  ram[0x13] <= 0xEF ; di==len-1 -> wkc+1, done=1
```

You can see: The core buffers **nothing** in advance – each byte is processed in the clock
in which it arrives. The entire "latency" of an access is thus a single clock per
byte plus the one clock for the phase change. That is exactly what "processing on the fly" means:
No waiting for the complete frame, no intermediate storage, no copy. A
read command (FPRD) would run identically, except that in the data phase, instead of `ram[...] <= byte`,
the reverse `out_byte <= ram[...]` with `out_valid=1` generates the response stream.

---

## 3. The Core `ecat_esc.v`

### 3.1 Interface

The block is deliberately kept narrow – a byte stream in, a byte stream
out, plus status lines:

| Signal              | Direction | Width  | Meaning                                           |
|---------------------|-----------|-------:|---------------------------------------------------|
| `clk`, `resetn`     | in        | 1      | clock, active-low reset                           |
| `in_valid`          | in        | 1      | a datagram byte is present (clock strobe)         |
| `in_byte[7:0]`      | in        | 8      | the present byte                                  |
| `out_valid`         | out       | 1      | a response byte is present (only on read)         |
| `out_byte[7:0]`     | out       | 8      | the response byte                                 |
| `wkc[15:0]`         | out       | 16     | working counter, sticky, +1 per access           |
| `done`              | out       | 1      | 1 clock high after a complete datagram            |
| `dbg_addr[7:0]`     | in        | 8      | debug read address into the process RAM           |
| `dbg_data[7:0]`     | out       | 8      | debug read data (combinational)                   |

The **process RAM** comprises **256 bytes** (`reg [7:0] ram [0:255]`). The debug port
lets the testbench (and later the CPU) look into the RAM at any time, without
disturbing the datagram stream.

### 3.2 Two Phases: Parse Header, Then Process Data

The processing is a tiny state machine with two states: **Header
(H)** and **Data (D)**. In the header state, `hb` counts the 10 header bytes (index
0..9) and picks out the three fields it needs: command (`cmd`),
the address offset `ADO` (whose low byte is at header index 4) and the
11-bit length `len`. Idx, ADP, ADO-high, and IRQ are skipped.

```verilog
reg [7:0]  ram [0:255];
localparam H=1'b0, D=1'b1;
reg        st;
reg [3:0]  hb;                  // Header-Byteindex 0..9
reg [7:0]  cmd, ado;
reg [10:0] len, di;

wire is_read  = (cmd==8'h01)||(cmd==8'h04)||(cmd==8'h07)||(cmd==8'h0A);
wire is_write = (cmd==8'h02)||(cmd==8'h05)||(cmd==8'h08)||(cmd==8'h0B);
assign dbg_data = ram[dbg_addr];
```

### 3.3 The Data Phase: Read/Write Path and WKC

As soon as the tenth header byte is through (`hb==9`), the core switches into the
data phase and sets the data index `di` to 0. Now for every further byte:

- **Write command** (`is_write`): The incoming byte is written into the process RAM
  at the location `ado + di`. This way the payload data of the datagram lands
  in RAM exactly from the specified offset.
- **Read command** (`is_read`): The core outputs the RAM content at `ado + di` as a
  response byte (`out_byte`, `out_valid=1`). This produces the response stream that
  in the real frame replaces the placeholder bytes sent along.

After the last data byte (`di == len-1`), the core returns to the header state,
reports `done` for one clock – and **increments the working counter by 1 on every successful read
or write access**:

```verilog
always @(posedge clk) begin
    out_valid <= 1'b0; done <= 1'b0;
    if (!resetn) begin st<=H; hb<=4'd0; wkc<=16'd0; end
    else if (in_valid) begin
        if (st==H) begin
            case (hb)
                4'd0: cmd        <= in_byte;        // Kommando
                4'd4: ado        <= in_byte;        // ADO low = Speicheroffset
                4'd6: len[7:0]   <= in_byte;        // Laenge low
                4'd7: len[10:8]  <= in_byte[2:0];   // Laenge high (11 Bit)
                default: ;                          // Idx/ADP/ADO-high/IRQ ignoriert
            endcase
            if (hb==4'd9) begin st<=D; di<=11'd0; end
            else hb <= hb + 4'd1;
        end else begin                               // Datenphase
            if (is_write) ram[ado+di[7:0]] <= in_byte;
            if (is_read)  begin out_byte <= ram[ado+di[7:0]]; out_valid <= 1'b1; end
            if (di == len-11'd1) begin
                st <= H; hb <= 4'd0;
                if (is_read || is_write) wkc <= wkc + 16'd1;  // Working-Counter erhoehen
                done <= 1'b1;
            end else di <= di + 11'd1;
        end
    end
end
```

Remarkable is how small this is: The entire "on the fly" processing of a
datagram fits into a single clocked `always` block FSM. That is exactly the
reason why EtherCAT slaves in hardware need so little logic and such low
pass-through delay – the frame is processed byte by byte in passing,
not first completely buffered.

---

## 4. Verification: FPWR, Then FPRD

The core is tested with the testbench `src/cores/tb_ecat.v`, started via
`src/cores/sim_ecat.sh`. The test plays through exactly the basic scenario that a
master would trigger: first write, then read back.

**Sequence:**

1. **FPWR** (`Cmd 0x05`): writes 4 data bytes `DE AD BE EF` to `ADO = 0x10`.
2. **FPRD** (`Cmd 0x04`): reads 4 bytes back from `ADO = 0x10`.

**Result:**

| Check                        | Expected            | Observed            | Status |
|------------------------------|---------------------|---------------------|:------:|
| process RAM at `0x10`        | `0xDE`              | `0xDE`              | PASS   |
| response stream (FPRD)       | `DE AD BE EF`       | `DE AD BE EF`       | PASS   |
| working counter after 2 accesses | `2`             | `2`                 | PASS   |

The WKC stands at **2** after the two accesses (one write + one read) –
each processed access incremented it by 1 as intended. The testbench reports
finally:

```
ECAT PASS 3/3
```

This proves: The datagram processor parses the header correctly, deposits
write data at the correct offset, delivers read data as a response stream, and keeps
the working counter the way the EtherCAT acknowledgment principle requires.

---

## 5. Honest Limit and Roadmap

Now the truth, clearly named: **This is only the datagram processor.** It is
the heart – but a real EtherCAT slave hanging on the network needs a whole
chain of further building blocks that this base skeleton deliberately does (not yet) contain:

| Missing block         | Task                                                           | Blocker / effort                               |
|------------------------|----------------------------------------------------------------|------------------------------------------------|
| **100BASE-TX PHY (MII)** | electrical Ethernet layer, connect 100 Mbit/s over MII        | **hardware missing** – no PHY on the board     |
| **Ethernet MAC + CRC** | receive/send frames, check and generate FCS (CRC-32)           | pure logic, but only useful with a PHY in front |
| **Forwarding**         | pass the frame "on the fly" to the next slave in the line      | needs a second port + PHY; the ns delay        |
| **FMMU**               | map logical master addresses to local offsets                  | logic, builds on the RAM path                  |
| **SyncManager**        | buffer process data/mailbox, ensure access direction/consistency | logic, complex with multiple buffers           |
| **Distributed Clocks** | ns-accurate synchrony of all slaves (shared time base)         | own counters/latch logic + drift correction    |

The hardest blocker is the **PHY**: Without 100BASE-TX physics on the board there is no
signal that a MAC could even receive. That is why this base skeleton is
consistently verified **in simulation** – exactly where you can feed the datagram stream
synthetically, without real hardware.

### 5.1 Detailed Roadmap with Effort and Order

The following table arranges the missing blocks in the natural build order
and names effort, dependency, and what would ultimately be verifiable. "Effort"
is thought of roughly in person-days, not as a promise but to classify the
proportions.

| # | Block | Builds on | Effort (rough) | Type | Verifiable by |
| --- | --- | --- | --- | --- | --- |
| 0 | ecat_esc.v (done) | — | done | FPGA logic | testbench FPWR/FPRD, WKC (ECAT PASS 3/3) |
| 1 | 100BASE-TX PHY on the board | hardware | procurement + board | external HW | link LED, PHY registers readable via MDIO |
| 2 | Ethernet MAC (RX/TX) + CRC-32 | PHY (1) | 5–10 days | FPGA logic | loopback frame with valid FCS |
| 3 | EtherCAT frame parser around ecat_esc | MAC (2) | 2–4 days | FPGA logic | real 0x88A4 frame generates WKC increment |
| 4 | Forwarding (second port) | 2nd PHY + MAC | 5–8 days | FPGA logic + HW | frame passes through slave and reaches the next |
| 5 | FMMU (log. -> phys. mapping) | parser (3) | 4–7 days | FPGA logic | LRD/LRW hits the local window correctly |
| 6 | SyncManager (3-buffer + mailbox) | RAM path | 5–10 days | FPGA logic | consistent buffers under simultaneous access |
| 7 | ESM registers (AL control/status) | SM (6) | 2–4 days | FPGA logic | master drives INIT->PRE-OP->SAFE-OP->OP |
| 8 | Mailbox + CoE (object dictionary/SDO) | ESM (7) | 4–8 days | FPGA logic + SW | SDO read/write of an object |
| 9 | Distributed Clocks | forwarding (4) | 8–15 days | FPGA logic | network-wide time, ns offset/drift regulated |
| 10 | ESI/XML description | — | 1–3 days | file | master recognizes and configures the slave |

Reading aid for the dependencies:

- **Everything from step 3 on** builds on the already-built `ecat_esc.v` – the core is
  deliberately cut so that the MAC byte stream can dock directly onto its `in_valid`/`in_byte`.
- **Step 1 is the only one that cannot be solved in logic.** Every other step
  is pure FPGA or software work and could – like the core itself – first be
  secured in simulation.
- **Step 9 (DC) is optional** for a first runnable slave and at the same time the
  by far most expensive and most timing-critical. A slave without DC is a perfectly
  legitimate, market-common device type.
- **Step 10 (ESI)** is not hardware but mandatory: Without the XML description
  no master knows which objects, PDOs, and SyncManagers the slave has.

**The roadmap** thus rests on a solid foundation: The base skeleton is the
verified **starting point**. The next steps build on it in natural order
– first MAC and CRC around the byte stream, then FMMU and SyncManager
on the RAM path, after that forwarding and Distributed Clocks for real
line operation. Each of these steps would be pure FPGA logic on the existing
core – except one, which just cannot be solved in logic: the **PHY hardware** on the
board. The concept for it is in ECAT; the verified block on which everything
builds is here.
