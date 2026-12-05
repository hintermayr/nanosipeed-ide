# ECAT – Understanding EtherCAT: How It Works, Why Not a WIZnet, and the Path to an FPGA Slave

## 1. Introduction – the Honest Answer First

The request was: "an EtherCAT interface with the WIZ module". The honest,
technically correct answer is: **that does not work.** You cannot turn a
WIZnet module (W5500) into an EtherCAT participant – neither a master nor
a slave. This is not a question of diligence or patience, but of
principle: the W5500 works at a level that is fundamentally
unsuitable for EtherCAT. This is justified in detail further below (section 4).

So that this chapter is useful anyway, it delivers two things without pretending anything
false:

1. **Understanding** – what EtherCAT really is, why it is so fast and so
   exactly synchronous, and what building blocks an EtherCAT slave consists of.
2. **A roadmap** – what it would take to build a *real* EtherCAT slave in FPGA logic on exactly this platform
   (self-built RISC-V SoC on the Tang Nano 20K, FPGA GW2AR-18) – honestly stated with effort
   and the concrete blockers (above all: the suitable PHY hardware is missing on the
   board).

Important for putting it in context: this chapter describes **no** built, no
verified hardware module. It is pure documentation and a roadmap.
In contrast, the WIZnet is a very good choice for **standard Ethernet and TCP/IP**
– but that is a different task (see the separate WIZnet chapter).
And the object dictionary concept that EtherCAT uses via CoE is already known to us
from the CANopen chapter (CANH).

---

## 2. What EtherCAT Is and Why It Is So Fast

**EtherCAT** stands for *Ethernet for Control Automation Technology*. It was developed by
Beckhoff, is maintained by the EtherCAT Technology Group (ETG) and is
standardized in **IEC 61158**. It is an **industrial
real-time fieldbus** – intended for the deterministic, cyclic control of
drives, valves, sensors and I/O modules in machines and plants.

The decisive point for understanding:

- EtherCAT uses **physically perfectly ordinary Ethernet frames** (100 Mbit/s Fast
  Ethernet, 100BASE-TX). Recognizable by its own **EtherType 0x88A4**.
- EtherCAT is **not TCP/IP**. It does not run "over" TCP or UDP. It sits
  directly on the Ethernet layer. There is no connection setup, no
  routing, no sockets in the classical sense.

### 2.1 The Core Principle: "Processing on the Fly"

EtherCAT's big trick is that **not** a separate frame is sent and answered for each
participant. Instead:

- The **master** (often a PC or a controller) sends **one single
  Ethernet frame** on its way.
- This frame **passes through all slaves one after another** (in a line or ring).
- Each slave reads and writes **its** data areas **as the frame flies
  past** – it does not stop the frame, it processes it in passing and forwards
  it immediately. The delay per slave is only **a few
  nanoseconds**.
- At the end of the line the frame is sent back and returns – through the same
  slaves – to the master.

This "processing in passing" (*processing on the fly*) is the reason
for two outstanding properties:

- **Very short cycle times** – often under 100 µs for a complete network.
- **Exact synchronicity** – all slaves are effectively served simultaneously,
  and with the distributed clocks (see section 3) actions can be triggered
  network-wide at the same moment to within **nanoseconds**.

A normal Ethernet network would send and receive a separate packet per participant for the same task,
with switch latencies, stacks and buffer times – that is
orders of magnitude slower and not deterministic.

### 2.2 Topology

EtherCAT slaves typically have **two ports** (IN and OUT). This allows
them to be chained into a **line** or a **ring**. No switches are needed:
the pass-through mechanism replaces them. A ring additionally offers
redundancy (tolerance of a cable break).

### 2.3 ASCII Sketch: a Frame Passing Through

A single frame that flies past three slaves and at each one processes exactly its
area:

```
   MASTER
     |
     |  (1) sendet EINEN Frame los
     v
  +----------------------------------------------------------+
  | ETH-Header (Ziel/Quelle, EtherType 0x88A4) | EtherCAT-   |
  |                                             | Datagramme  |
  +----------------------------------------------------------+
        |                |                |
        v                v                v
   +---------+      +---------+      +---------+
   | Slave 1 | ---> | Slave 2 | ---> | Slave 3 | ---> (Linienende)
   +---------+      +---------+      +---------+           |
     ESC: liest       ESC: liest       ESC: liest         | kehrt um
     Bereich A,       Bereich B,       Bereich C,         |
     schreibt A',     schreibt B',     schreibt C'        v
     ~ns Delay        ~ns Delay        ~ns Delay     zurueck zum Master
```

The flow in words:

```
t0  Master builds a frame: it contains data areas for A, B and C.
t1  Frame reaches slave 1: the ESC reads/writes ONLY area A in passing,
    increments the working counter, forwards the frame immediately.
t2  Slave 2: the same for area B.
t3  Slave 3: the same for area C; then end of line -> return path.
t4  Frame travels (via the second port of each slave) back to the master.
t5  Master reads all input data A', B', C' from the same frame.
    => ONE frame, ONE round trip, ALL participants served.
```

The **working counter (WKC)** is the built-in acknowledgment: every slave that
has successfully processed a data area intended for it increments this
counter. At the end, the master checks whether the WKC has the expected value and
thus immediately recognizes whether all slaves cooperated correctly.

---

## 3. The Building Blocks of an EtherCAT Slave

An EtherCAT slave cannot do its magic in ordinary software on a CPU
– any CPU would be too slow and too irregular for that. The "on the fly"
happens in dedicated hardware: the **EtherCAT Slave Controller (ESC)**.

An ESC is either

- an **ASIC** (finished chip, e.g. Beckhoff **ET1100** or **ET1200**), or
- **ESC IP in an FPGA** (a logic description that reproduces the ESC function in the
  FPGA fabric).

It is exactly this second route that would be conceivable on the GW2AR-18 – for that, see the roadmap in
section 6.

### 3.1 What the ESC Provides

| Building block | Task |
| --- | --- |
| Datagram processing | Reads the passing EtherCAT frame, recognizes commands and addresses, processes its own areas in passing, increments the working counter and forwards the frame. |
| FMMU (Fieldbus Memory Management Unit) | Maps logical process data addresses (which the master uses in the frame) onto the slave's local physical memory – even bit by bit. This way each slave reads exactly "its window" from the shared logical process image. |
| SyncManager (SM) | Buffer and synchronize the data exchange so that master and local application do not read half-finished data from each other. There are SMs for cyclic process data and SMs for the mailbox. At least 2 to 4 SyncManagers are common. |
| Distributed Clocks (DC) | Distributed clocks. All slaves get a common network time aligned to nanoseconds. This allows, e.g., drives in an entire machine to accept a setpoint at exactly the same moment. |
| EtherCAT State Machine (ESM) | The slave's state machine (INIT, PRE-OP, SAFE-OP, OP), controlled via the registers AL-Control (the master's wish) and AL-Status (the slave's response). |
| Mailbox / CoE | Channel for acyclic data (parameters, diagnostics). CoE = CANopen over EtherCAT uses the same object dictionary and SDO concept as CANopen. |

### 3.2 Process Data vs. Mailbox

EtherCAT cleanly separates two kinds of data:

- **Process data (PDO, Process Data Objects)** – run **cyclically** and
  deterministically. These are the fast real-time data: setpoints, actual values,
  I/O states. They ride along in the passing frame.
- **Mailbox data** – run **acyclically**, i.e. only on demand. These are
  parameters, configuration and diagnostics. For this there are several
  mailbox protocols:

| Mailbox protocol | Meaning / purpose |
| --- | --- |
| CoE | CANopen over EtherCAT – object dictionary and SDO accesses as in CANopen (see chapter CANH). The most common case. |
| EoE | Ethernet over EtherCAT – tunnels normal Ethernet/TCP-IP over the bus (e.g. for a web server in the device). |
| FoE | File over EtherCAT – file transfer, typically for firmware updates. |
| SoE | Servo Drive Profile over EtherCAT – for drives following the SERCOS profile. |

### 3.3 The EtherCAT State Machine (ESM)

A slave passes through fixed states on startup. The master requests a
state via the register **AL-Control**, and the slave reports in the register
**AL-Status** which state it has actually reached (or an error
code).

| State | Mailbox communication | Process data | Meaning |
| --- | --- | --- | --- |
| INIT | no | no | Basic state after power-on. No communication except the basic registers. The master sets up the SyncManagers for the mailbox. |
| PRE-OP (Pre-Operational) | yes | no | Mailbox runs, so parameters via CoE are possible. Process data not yet. The slave is configured here. |
| SAFE-OP (Safe-Operational) | yes | inputs only | The slave sends its input process data but does NOT yet accept outputs. Safe intermediate state. |
| OP (Operational) | yes | inputs and outputs | Full operation. Input and output process data run cyclically. The normal operation of the plant. |

The path normally leads upward **INIT -> PRE-OP -> SAFE-OP -> OP** and
back down again on errors.

#### The Transitions in Detail – Who Triggers What

Each transition has a fixed name (e.g. "IP" for INIT->PRE-OP) and a clearly
defined task. The master writes the desired state into the register AL-Control;
the slave checks whether it meets the prerequisites, and reports via AL-Status
either the new state or, in the register AL-Status-Code, a reason for failure.

| Transition | Short name | Trigger (master writes AL-Control) | What the slave does | Typical error |
| --- | --- | --- | --- | --- |
| INIT -> PRE-OP | IP | request state PRE-OP | check and activate mailbox SyncManagers (SM0/SM1), start mailbox communication | mailbox SM misconfigured (address/length) |
| PRE-OP -> SAFE-OP | PS | request state SAFE-OP | check process data SyncManagers (SM2/SM3) and FMMU, input data starts flowing | PDO mapping invalid, SM length does not match the FMMU |
| SAFE-OP -> OP | SO | request state OP | accept output process data, full operation | master delivers no valid output data / DC not locked |
| OP -> SAFE-OP | OS | request fallback (or slave forces it) | outputs to safe state, only send inputs | process data watchdog expired |
| any -> INIT | xI | restart communication | reset all SM/FMMU | severe error, reinitialization |

What matters is the logic behind it: states are **never skipped** (no direct
jump INIT->OP). The master goes up step by step and after each step waits
until the slave confirms it in AL-Status. If the confirmation fails to appear or an
error code comes back, the slave stays at the last valid step – this is the
same principle of "do not proceed blindly" that also disciplines the web server state machine
in the WIZnet chapter.

### 3.4 FMMU: the Address Mapping Worked Through

The FMMU is the building block that makes EtherCAT so efficient: in the passing frame the master addresses
**one single, large logical process image** (up to 4 GB
of logical address space), and each slave uses its FMMU to cut out exactly
its window and place it onto its local physical memory (the
process RAM in the ESC). That way the master does not need to know at which physical address
in the slave the data lies – it only knows the logical one.

At its core, an FMMU configuration is this mapping:

| FMMU field | Meaning | Example value |
| --- | --- | --- |
| Logical start address | where in the logical process image the window begins | 0x0001_0000 |
| Length | size of the window in bytes | 4 |
| Logical start bit / stop bit | bit-exact boundaries (EtherCAT can map bit-wise) | 0 / 7 |
| Physical start address | offset in the local ESC RAM | 0x1000 |
| Physical start bit | bit offset in the local RAM | 0 |
| Direction | read (inputs) or write (outputs) | read |

**Worked example.** Three slaves are in a line, each has 4 bytes
of input data. The master creates a logical process image and distributes it:

| Slave | Logical window (master's view) | FMMU maps to (local) | What lies there |
| --- | --- | --- | --- |
| 1 | 0x0001_0000 .. 0x0001_0003 | ESC RAM 0x1000 .. 0x1003 | 4 bytes I/O of slave 1 |
| 2 | 0x0001_0004 .. 0x0001_0007 | ESC RAM 0x1000 .. 0x1003 | 4 bytes I/O of slave 2 |
| 3 | 0x0001_0008 .. 0x0001_000B | ESC RAM 0x1000 .. 0x1003 | 4 bytes I/O of slave 3 |

Crucially: all three slaves have the same physical RAM offset 0x1000 locally –
but their FMMU is each set to a **different logical window**. A
single logical read command from the master (LRD over 12 bytes from 0x0001_0000) is
thus served in passing by slave 1 in bytes 0..3, by slave 2 in bytes
4..7, by slave 3 in bytes 8..11 – each one hits exactly its
section "as it flies past". That is the reason why a single LRW datagram (read and write
in one) can serve an entire network at once.

The bit-wise granularity is no luxury: a slave with 3 digital inputs occupies
only 3 bits in the logical image, not 3 bytes. The FMMU shifts and packs these
bits precisely – that is why start bit and stop bit are so important in the FMMU field above.

### 3.5 SyncManager: Operating Modes in Detail

The SyncManager (SM) prevents two sides (the passing frame and the
local application) from seeing **half-finished** data. It knows two fundamentally different
operating modes:

| Operating mode | Use | Principle | Consistency |
| --- | --- | --- | --- |
| Buffered mode (3-buffer) | cyclic process data (PDO) | three buffers rotate: one side always writes into a free buffer, the other always reads the most recently completely written one | the reader always gets a complete, consistent data set – never a mix of old and new; it never blocks |
| Mailbox mode (1-buffer, handshake) | acyclic mailbox (CoE/FoE/…) | a single buffer with locking: once written, it must first be read (emptied) before it may be written again | no data loss; the writer may have to wait, however |

The **3-buffer mechanism** is the key trick for real-time data: because a free
buffer is always available, neither the passing frame nor the local CPU ever has to wait for
the other. No matter when the frame passes, it finds a consistent
buffer – and no matter when the application computes, it does not block the bus. That is
exactly the property that gives EtherCAT its hard cycle fidelity.

**Mailbox mode**, by contrast, may be slow: parameters and diagnostics only arrive occasionally,
but nothing may be lost – so handshake instead of rotation.

Typical assignment in a simple slave:

| SyncManager | Direction | Operating mode | Content |
| --- | --- | --- | --- |
| SM0 | master -> slave | Mailbox | mailbox output (parameters in) |
| SM1 | slave -> master | Mailbox | mailbox input (responses out) |
| SM2 | master -> slave | Buffered (3) | output process data (setpoints) |
| SM3 | slave -> master | Buffered (3) | input process data (actual values) |

### 3.6 Distributed Clocks: Offset and Drift Compensation

Distributed clocks (DC) solve a problem that normal Ethernet does not know at all:
all slaves are supposed to have a **common network time**, accurate to **nanoseconds**
– so that, e.g., ten drives in a machine accept a setpoint at exactly the same instant
although the frame reached them physically one after another.

DC works in three stages:

| Stage | Task | Mechanism |
| --- | --- | --- |
| 1. Choose a reference | One clock is the truth | The first DC-capable slave provides the reference clock; all others align to it (not to the master – the PC clock is too unsteady) |
| 2. Offset compensation | Remove the start offset | Each slave measures the frame's **propagation delay** up to itself (via timestamps at input and output port) and subtracts this constant offset from its local clock |
| 3. Drift compensation | Brake the divergence | Crystals run minimally differently fast; the master cyclically reads out the local clocks, compares them with the reference and writes a small correction – a closed control loop that keeps the clocks together permanently |

The delay measurement exploits the fact that every slave timestamps the frame at both ports. From the difference of the timestamps on the outbound and return path,
the line and pass-through delay of each individual slave can be determined exactly.
From this the master computes an individual offset for each slave – the result
is a network-wide synchronous time, as if every slave were attached to the same clock.

For a first, simple slave, DC is **optional**: many real devices run without
DC (then the frame pass-through determines the order, not a common time).
Full ns synchronicity is the most elaborate building block – see the roadmap, step 8.

### 3.7 CoE and the Object Dictionary – the Bridge to CANopen

CoE (CANopen over EtherCAT) is the most important mailbox protocol, and it is especially nice for
this book because it introduces **no new concept**: it uses exactly the
**object dictionary** and the **SDO accesses** from the CANopen chapter (CANH).

| CANopen (chapter CANH) | CoE (this chapter) | common concept |
| --- | --- | --- |
| Object dictionary with index/subindex | identical object dictionary | every device object has a 16-bit index plus 8-bit subindex address |
| SDO (Service Data Object) for parameter access | SDO over the EtherCAT mailbox | targeted reading/writing of individual objects, acyclic |
| PDO mapping objects (0x1600/0x1A00) | identical PDO mapping objects | define which objects move cyclically into the process data |
| Device profiles (e.g. CiA 402 for drives) | the same profiles | a CiA 402 drive behaves the same on CAN as on EtherCAT |

Concretely, this means: a parameter like "object 0x6040 (controlword), subindex 0" is
written in CANopen via SDO over a CAN frame – in CoE via SDO over the
EtherCAT mailbox. The **transport** is different (CAN bus versus EtherCAT mailbox),
the **content** is identical. Anyone who has understood the CANopen object dictionary
only has to swap the envelope for CoE, not the letter.

---

## 4. Why the WIZnet (W5500) Cannot Do This

Now the justification in detail. The W5500 is a so-called **"hardwired
TCP/IP" offload chip**, attached via **SPI**. Its whole reason for existing
is to **relieve** a small CPU of the TCP/IP work: the chip handles
Ethernet, IP, ARP, ICMP, TCP and UDP internally and only passes on to the CPU the
**payload of a socket**. For normal internet tasks this is
excellent – for EtherCAT it is exactly the wrong thing.

EtherCAT needs access to the **raw Ethernet frames at the MAC/PHY level**
and must process them **on the fly in hardware**. The W5500 cannot offer either
of these by its very design.

### 4.1 Comparison

| EtherCAT requirement | EtherCAT slave controller (ESC) | WIZnet W5500 |
| --- | --- | --- |
| Access to raw Ethernet frames (EtherType 0x88A4) | yes, directly at the MAC level | no, the chip terminates TCP/UDP/IP internally and only hands out socket payload |
| Processing on the fly (read/write the frame in passing and forward it immediately) | yes, that is its core | no, no pass-through, no forwarding to a second port |
| Two ports for line/ring | yes (IN/OUT) | no, only one connection |
| Latency per participant | a few nanoseconds | SPI transfer packet by packet, microseconds to milliseconds, far too high and too irregular |
| Throughput of the connection | internal MAC at 100 Mbit/s Fast Ethernet | SPI at a few Mbit/s, packet by packet – orders of magnitude too slow |
| Distributed clocks (ns-accurate network time) | yes | no, completely absent |
| Working counter, FMMU, SyncManager, ESM | yes, in hardware | no, none of them |
| Determinism / real time | yes, deterministic | no, best effort via a software stack |

### 4.2 The Basic Problem in One Sentence

The W5500 works **above** the level at which EtherCAT lives: it hides
Ethernet and IP from the CPU, whereas EtherCAT needs exactly this Ethernet level
**unaltered and in real time**. A chip built to *hide* frames
cannot be a device that *passes along and co-processes* frames at nanosecond pace.
It is not a tuning problem but an architecture problem.

---

## 5. Comparison: EtherCAT vs. CAN/CANopen vs. Standard Ethernet (WIZnet)

For context, the three worlds side by side that appear in this book:

| Property | EtherCAT (this chapter) | CAN / CANopen (chapter CANH) | Standard Ethernet / TCP-IP (WIZnet chapter) |
| --- | --- | --- | --- |
| Physical layer | 100BASE-TX, 100 Mbit/s, Ethernet PHY, 2 ports | CAN bus (twisted pair), typ. up to 1 Mbit/s | Ethernet, 10/100 Mbit/s (W5500) |
| Basic frame | Ethernet frame, EtherType 0x88A4 | CAN frame (11- or 29-bit identifier) | Ethernet + IP + TCP/UDP |
| Real time / determinism | very high, cycles often under 100 us | good, priority-based via arbitration | low, best effort |
| Synchronicity | ns-accurate via distributed clocks | no network-wide ns synchronicity | none |
| Topology | line or ring without switches | bus (multidrop) | star via switches |
| Parameter model | object dictionary via CoE (as in CANopen) | object dictionary, SDO/PDO | free, mostly custom protocols over sockets |
| Role of the W5500 | unsuitable (see section 4) | not applicable (different bus) | very well suited |
| Effort on this FPGA | very high, PHY missing (see roadmap) | moderate (CAN controller logic) | low (W5500 can be connected ready-made) |

The most important bridge: EtherCAT's **CoE** and **CANopen** share the same
object dictionary concept (index/subindex, SDO accesses). Anyone who has understood CANopen from the
CANH chapter understands CoE immediately – the difference lies only in the
transport.

---

## 6. Roadmap: a Real EtherCAT Slave in FPGA Logic

Suppose you really want to build an EtherCAT slave on this platform –
not with a WIZnet, but as **ESC IP in the FPGA fabric** of the GW2AR-18. Here
is the honest plan. It is extensive (on the order of several weeks of work)
and has a hard blocker right at the start.

### 6.1 The Steps

| Step | What has to be built / procured | Effort | Blocker / note |
| --- | --- | --- | --- |
| 1. PHY hardware | A real 100BASE-TX Ethernet PHY on the board, connected via MII or RMII. For line/ring even TWO PHYs (IN/OUT). | hardware, external | HARD BLOCKER: the Tang Nano 20K has no such PHY. The WIZnet is not one (it is a TCP/IP chip, not an MII/RMII PHY). Without this hardware nothing works at all. |
| 2. Ethernet MAC | MAC RX and MAC TX in FPGA logic: receive frames, check/generate preamble/CRC, clock bytes to the further logic. | high | Clocking and timing to the PHY (RMII typ. 50 MHz) must be exactly right. |
| 3. Frame/datagram parser | Recognize EtherCAT datagrams in passing: command, addressing (ADP/ADO), length; read/write own area; increment the working counter (WKC); pass the frame on with minimal latency. | very high | This is the actual "on the fly" core. Latency must stay in the ns range. |
| 4. Process data RAM | Local memory in which the process data lies and which both the frame parser and the local application (the RISC-V core) access. | medium | Dual-port or properly arbitrated access needed. |
| 5. FMMU | Map the master's logical process data addresses onto the local RAM (also bit-wise). | high | Centerpiece for integration into the logical process image. |
| 6. SyncManager | At least 2 to 3 SyncManagers: for cyclic process data and for the mailbox; with buffering and consistency protection. | high | Prevents half-finished data from being read. |
| 7. ESM registers | Implement AL-Control / AL-Status and run the state machine INIT -> PRE-OP -> SAFE-OP -> OP. | medium | Controlled by the master; report error codes back cleanly. |
| 8. Distributed clocks | DC unit for the ns-accurate network time and synchronous outputs. | very high | Only needed if real network-wide synchronicity is required; elaborate and timing-critical. |
| 9. Mailbox + CoE | Mailbox channel and CoE (object dictionary, SDO) for parameters. | medium to high | Conceptually builds on the CANopen object dictionary (chapter CANH). |
| 10. ESI/XML | Write an ESI file (EtherCAT Slave Information, XML) so that a master knows and can configure the slave. | medium | No FPGA logic, but mandatory for operation on the master. |

### 6.2 Honest Assessment of the Effort

- The **GW2AR-18 probably has enough room logically** for a lean
  ESC logic (without any frills). The logic is not the first problem.
- The **first and biggest problem is step 1**: without a real
  100BASE-TX PHY (preferably two, for line/ring) on the board, you cannot even touch EtherCAT
  physically. The WIZnet does **not supply this PHY level
  in usable form** – it sits one level too high.
- **Distributed clocks** (step 8) are the second big chunk. A first,
  simple slave can initially be built **without DC** (many real slaves
  run that way); full network-wide ns synchronicity comes later.
- Realistically this is a **multi-week project** with external hardware,
  thorough timing work and a lot of testing against a real master.

---

## 7. Conclusion – What Realistically Comes Next

In summary, without sugarcoating:

- **EtherCAT with the WIZnet module is not possible.** The W5500 is a
  TCP/IP offload chip; EtherCAT needs raw frame processing on the fly at
  the MAC/PHY level with ns latency and distributed clocks. These are
  incompatible architectures.
- **What the WIZnet, on the other hand, does excellently:** standard Ethernet and TCP/IP –
  i.e. the obvious next step when the device is to go "onto the network"
  (web server, sockets, simple protocols). The separate
  WIZnet chapter covers that.
- **A real EtherCAT slave** on this platform is conceivable, but only as
  **ESC IP in FPGA logic** and only **with additional PHY hardware**. The
  FPGA fabric of the GW2AR-18 would offer room logically; the blocker is the missing
  100BASE-TX PHY hardware (ideally two ports), not the FPGA itself.
- **Use the kinship:** anyone who has understood CANopen (chapter CANH) has, with
  the object dictionary, already understood the heart of CoE. That is the
  gentlest entry into the EtherCAT world – first on paper, later,
  if the PHY hardware arrives, in the fabric.

In short: for "onto the network" use the WIZnet today. For "real EtherCAT" first
sort out the PHY hardware – after that the roadmap in
section 6 is worth a look.
