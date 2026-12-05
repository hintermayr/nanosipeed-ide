# WIZ – Ethernet with the WIZnet W5500 (SPI Connection)

This chapter attaches a **WIZnet W5500** to our own RISC-V SoC – a
"hardwired TCP/IP" Ethernet chip that handles TCP/UDP/IP entirely on its own and is accessed over
**SPI**. This gives the processor ordinary **Ethernet/
TCP-IP** (web interface, Telnet/SSH transport, data logger).

> Scope note: this is **classic Ethernet**, **not EtherCAT**. EtherCAT needs
> an on-the-fly slave controller and a real MII PHY – the W5500 cannot do that
> in principle (see chapter [ECAT](ECAT-ethercat-konzept.md)).

---

## WIZ.1 Why a W5500 – and How It Is Connected

Building a complete Ethernet MAC + PHY + TCP/IP stack in FPGA logic would be a
huge project. The **W5500** takes that off our hands: it contains a MAC, a PHY (100BASE-TX) and a
**hardware TCP/IP stack** with 8 sockets. The CPU only talks to its registers
and socket buffers over SPI – a small SPI master in the fabric is enough.

```
   RISC-V-SoC                       W5500
  +-----------+   SPI (4 Draht)   +-----------+     RJ45
  | spi_master|----SCK----------->|           |----[ Magnetics ]---> LAN
  |  0x0200A  |----MOSI---------->| MAC + PHY |
  |           |<---MISO-----------| TCP/IP-HW |
  |           |----CS------------>| 8 Sockets |
  +-----------+                   +-----------+
```

The SPI master `src/cores/spi_master.v` transfers one byte per transfer (mode 0, MSB
first); **CS** is controlled via a register so that software can build W5500
frames of any length.

---

## WIZ.2 Register Map of the SPI Master (Base 0x0200_A000)

| Offset | Name | Direction | Meaning |
|---|---|---|---|
| 0x00 | SPI_DATA | write | send byte (starts a transfer if not busy) |
| 0x00 | SPI_DATA | read | last received byte |
| 0x04 | SPI_STAT | read | bit0 = busy (transfer in progress) |
| 0x08 | SPI_CS | write | bit0 = CS level (0 = active/low, 1 = inactive/high) |

---

## WIZ.3 The W5500 SPI Frame Protocol

Every access is an SPI frame while CS is low:

```
  [ Adresse 16 Bit ] [ Control 8 Bit ] [ Daten ... ]
     AddrHi  AddrLo     BSB RWB OM
```

- **Address** (2 bytes): offset within the selected block.
- **Control** (1 byte): bits[7:3] = **BSB** (block select: 0 = common registers, 1 =
  socket 0 registers, 2 = socket 0 TX buffer, 3 = socket 0 RX buffer, …), bit[2] = **RWB**
  (1 = write, 0 = read), bits[1:0] = **OM** (00 = variable-length mode with
  address auto-increment).
- **Data**: any number of bytes; in VDM the address counts up automatically.

---

## WIZ.4 Driver in C (Commented)

First the SPI byte primitive and the CS control:

```c
#define SPI_DATA (*(volatile unsigned int*)0x0200A000u)  // write=send, read=receive
#define SPI_STAT (*(volatile unsigned int*)0x0200A004u)  // bit0 = busy
#define SPI_CS   (*(volatile unsigned int*)0x0200A008u)  // bit0 = CS level

// Exchange one byte over SPI: byte out, simultaneously one byte in.
static unsigned spi_xfer(unsigned b){
    SPI_DATA = b & 0xFFu;        // start transfer (byte into the shift register)
    while (SPI_STAT & 1u){}      // wait until the hardware transfer is done
    return SPI_DATA & 0xFFu;     // return the byte received at the same time
}
static void cs(int level){ SPI_CS = level; }   // 0 = CS active (low), 1 = CS inactive
```

On top of it, the generic W5500 access (one complete SPI frame):

```c
// Reads/writes 'len' bytes starting at 'addr' in block 'bsb'. write=1 -> write.
// Builds the W5500 frame: 2 address bytes, 1 control byte, then the payload.
static void w5500_rw(unsigned bsb, unsigned addr, int write,
                     unsigned char* buf, int len){
    cs(0);                                   // assert CS -> frame begins
    spi_xfer((addr >> 8) & 0xFF);            // address high
    spi_xfer(addr & 0xFF);                   // address low
    spi_xfer((bsb << 3) | (write ? 0x04:0)); // control: block + R/W + VDM
    for (int i = 0; i < len; i++){
        if (write) spi_xfer(buf[i]);         // write: byte out
        else       buf[i] = spi_xfer(0x00);  // read: dummy out, byte in
    }
    cs(1);                                    // deassert CS -> frame ends
}
```

A typical network init would then look like this (concept): write gateway/subnet/MAC/IP
into the common block, open socket 0 in TCP mode, connect/listen, send and receive data
through the socket TX/RX buffers – all via `w5500_rw` with the
appropriate `bsb`.

---

## WIZ.5 Verification

`sim_wiz.sh` runs `test_wiz.c` on `soc_wiz_top` (core + BRAM + UART + SPI master) against
the behavioral model `w5500_model.v`, which reproduces the SPI frame protocol. Result:

```
VERSIONR=04  OK          <- Chipkennung 0x04 korrekt gelesen (SPI-Rahmen + Lesepfad)
Reg RW=a5    OK          <- Register geschrieben und zurückgelesen (Schreibpfad)
Puffer-Loopback OK       <- 8-Byte-Puffer mit Auto-Increment geschrieben + gelesen
PASS 3/3
```

The VERSIONR test (common register 0x0039 must return 0x04) is exactly the "Is the
chip alive?" check that real W5500 drivers perform first.

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_wiz.sh        # expected: PASS 0x3/0x3 + '$'
```

---

## WIZ.6 Socket Access: open, send, recv (Verified)

The W5500 has 8 hardware sockets, each with its own TCP/IP stack. A socket is controlled through its
register block (BSB = 1) and uses its own buffers: TX buffer (BSB = 2),
RX buffer (BSB = 3). The most important socket 0 registers:

| Offset (BSB 1) | Name | Meaning |
|---|---|---|
| 0x0000 | Sn_MR | mode (0x01 = TCP, 0x02 = UDP) |
| 0x0001 | Sn_CR | command: OPEN 0x01, SEND 0x20, RECV 0x40, CLOSE 0x10 |
| 0x0003 | Sn_SR | status: SOCK_INIT 0x13, SOCK_ESTABLISHED 0x17, SOCK_CLOSED 0x00 |
| 0x0024 / 0x0025 | Sn_TX_WR | write pointer in the TX buffer (hi/lo) |
| 0x0026 / 0x0027 | Sn_RX_RSR | number of received bytes (hi/lo) |
| 0x0028 / 0x0029 | Sn_RX_RD | read pointer in the RX buffer (hi/lo) |

The flow (TCP, simplified) has three steps – and this is exactly how it was tested:

```c
// One-byte helpers based on w5500_rw (SPI frame from WIZ.4):
static void w1(unsigned bsb, unsigned a, unsigned v){ unsigned char b=v; w5500_rw(bsb,a,1,&b,1); }
static unsigned r1(unsigned bsb, unsigned a){ unsigned char b=0; w5500_rw(bsb,a,0,&b,1); return b; }

// 1) OPEN socket 0 in TCP mode
w1(1, 0x0000, 0x01);                 // Sn_MR = TCP
w1(1, 0x0001, 0x01);                 // Sn_CR = OPEN
// afterwards Sn_SR must be 0x13 (SOCK_INIT):  r1(1, 0x0003)

// 2) SEND: payload into the TX buffer, set length, SEND command
w5500_rw(2, 0x0000, 1, msg, len);    // into the TX buffer (BSB=2)
w1(1, 0x0024, len>>8); w1(1, 0x0025, len & 0xFF);   // Sn_TX_WR = len
w1(1, 0x0001, 0x20);                 // Sn_CR = SEND

// 3) RECEIVE: how many bytes? read from the RX buffer, acknowledge with RECV
unsigned rsr = (r1(1,0x0026) << 8) | r1(1,0x0027);  // Sn_RX_RSR
w5500_rw(3, 0x0000, 0, rx, rsr);     // from the RX buffer (BSB=3)
w1(1, 0x0001, 0x40);                 // Sn_CR = RECV
```

`sim_eth.sh` runs `test_eth.c` against the extended socket model `w5500_sock_model.v`
(with loopback: what was sent shows up in the RX buffer). Result:

```
W5500 erkannt (VERSIONR=04)
Sn_SR=13 (SOCK_INIT) OK
RX_RSR=07 OK
Empfangen="Hi5500!" OK
PASS 3/3
```

This verifies the complete **open/send/recv** flow at register level – on the
real chip, the actual remote peer across the network would take the place of the loopback. For a
TCP server, all that is still missing is `LISTEN`/`CONNECT` and polling `Sn_SR` for
`SOCK_ESTABLISHED`.

---

## WIZ.7 Complete Register Tables

The previous sections showed only the registers the test needed
directly. Here are the more complete tables for your own drivers. First the
**common block** (BSB = 0) – it applies to the whole chip, not to a single
socket:

| Address | Name | Width | Meaning |
|---|---|---|---|
| 0x0000 | MR | 1 byte | mode: reset (bit7), ping block, PPPoE, etc. |
| 0x0001 .. 0x0004 | GAR | 4 bytes | gateway IP (router) |
| 0x0005 .. 0x0008 | SUBR | 4 bytes | subnet mask |
| 0x0009 .. 0x000E | SHAR | 6 bytes | own MAC address (Source Hardware Address) |
| 0x000F .. 0x0012 | SIPR | 4 bytes | own IP address (Source IP) |
| 0x0017 | IR | 1 byte | interrupt summary register (which socket is reporting?) |
| 0x0039 | VERSIONR | 1 byte | chip ID, fixed 0x04 – the "Is the chip alive?" check |

Then the **socket 0 registers** (BSB = 1). For socket n, the same registers live in
block n*4 + 1; the offsets within the block are the same for all sockets:

| Offset | Name | Width | Meaning |
|---|---|---|---|
| 0x00 | Sn_MR | 1 byte | socket mode: 0x01 = TCP, 0x02 = UDP |
| 0x01 | Sn_CR | 1 byte | command (see table below) – self-clearing after execution |
| 0x02 | Sn_IR | 1 byte | socket interrupt: CON, DISCON, RECV, TIMEOUT, SEND_OK |
| 0x03 | Sn_SR | 1 byte | socket status (see table below) |
| 0x04 .. 0x05 | Sn_PORT | 2 bytes | own port (server listen port or source port) |
| 0x20 .. 0x21 | Sn_TX_FSR | 2 bytes | free space in the TX buffer (free size), read only |
| 0x22 .. 0x23 | Sn_TX_RD | 2 bytes | TX buffer read pointer (maintained by the chip) |
| 0x24 .. 0x25 | Sn_TX_WR | 2 bytes | TX buffer write pointer (the driver advances it) |
| 0x26 .. 0x27 | Sn_RX_RSR | 2 bytes | number of received, not yet read bytes |
| 0x28 .. 0x29 | Sn_RX_RD | 2 bytes | RX buffer read pointer (the driver advances it) |

The **commands** (Sn_CR) – the driver writes a value, the chip executes it
and afterwards resets Sn_CR to 0 by itself:

| Value | Command | Effect |
|---|---|---|
| 0x01 | OPEN | open the socket in the selected mode (Sn_MR) |
| 0x02 | LISTEN | wait for an incoming connection as a TCP server |
| 0x04 | CONNECT | connect to the remote peer as a TCP client |
| 0x08 | DISCON | terminate the TCP connection gracefully (FIN) |
| 0x10 | CLOSE | close the socket immediately |
| 0x20 | SEND | send the TX buffer contents up to Sn_TX_WR |
| 0x40 | RECV | acknowledge the RX bytes read (make Sn_RX_RD effective) |

The most important **status values** (Sn_SR) – this is how the driver recognizes where the
connection currently stands:

| Value | Status | Meaning |
|---|---|---|
| 0x00 | SOCK_CLOSED | socket closed (initial state) |
| 0x13 | SOCK_INIT | after OPEN in TCP mode, ready for LISTEN/CONNECT |
| 0x14 | SOCK_LISTEN | server waiting for an incoming connection |
| 0x17 | SOCK_ESTABLISHED | connection is up – data may now flow |

---

## WIZ.8 TCP Server and TCP Client

The difference between server and client lies in just **one** command after the
OPEN – after that the flow is identical (wait for Sn_SR = SOCK_ESTABLISHED, then
send/receive).

**TCP server (listens, waits for a client):**

| Step | Register action | Wait until |
|---|---|---|
| 1 | Sn_MR = 0x01 (TCP) | — |
| 2 | Sn_PORT = desired port (e.g. 5000) | — |
| 3 | Sn_CR = OPEN (0x01) | Sn_SR == SOCK_INIT (0x13) |
| 4 | Sn_CR = LISTEN (0x02) | Sn_SR == SOCK_LISTEN (0x14) |
| 5 | (wait passively) | Sn_SR == SOCK_ESTABLISHED (0x17) |
| 6 | send/receive | — |

**TCP client (actively establishes the connection):**

| Step | Register action | Wait until |
|---|---|---|
| 1 | Sn_MR = 0x01 (TCP) | — |
| 2 | Sn_PORT = any source port | — |
| 3 | Sn_CR = OPEN (0x01) | Sn_SR == SOCK_INIT (0x13) |
| 4 | set destination IP (Sn_DIPR) and destination port (Sn_DPORT) | — |
| 5 | Sn_CR = CONNECT (0x04) | Sn_SR == SOCK_ESTABLISHED (0x17) |
| 6 | send/receive | — |

Polling Sn_SR is the linchpin here. What matters – as already learned with the web server in
chapter E4 – is not to wait blindly for **one** transient
intermediate state, but to check robustly: "target reached or fallen through?".
A good loop also bails out on SOCK_CLOSED (the remote peer refused or
disconnected) instead of hanging forever.

---

## WIZ.9 Buffer Ring Management (Sn_TX_WR / Sn_RX_RD)

Each socket has a **TX** and an **RX buffer** (2 KB each by default), which work as
**ring buffers**. The driver nevertheless addresses them with simple,
steadily increasing 16-bit pointers – the chip folds the address into the ring itself
(masking with the buffer size). So you do not have to compute the wraparound by hand.

**Sending (TX):**

```
1. Sn_TX_FSR lesen  -> genug freier Platz fuer 'len' Byte? (sonst warten)
2. Sn_TX_WR lesen   -> aktueller Schreibzeiger
3. Nutzdaten in den TX-Puffer (BSB=2) ab diesem Zeiger schreiben
4. Sn_TX_WR = alter Wert + len   (Zeiger weiterruecken)
5. Sn_CR = SEND                  -> Chip sendet alles bis zum neuen Sn_TX_WR
6. (optional) auf Sn_IR Bit SEND_OK warten
```

**Receiving (RX):**

```
1. Sn_RX_RSR lesen  -> wie viele Bytes liegen bereit? (0 -> nichts tun)
2. Sn_RX_RD lesen   -> aktueller Lesezeiger
3. Nutzdaten aus dem RX-Puffer (BSB=3) ab diesem Zeiger lesen
4. Sn_RX_RD = alter Wert + gelesene Laenge
5. Sn_CR = RECV     -> quittieren; erst jetzt gibt der Chip den Platz frei
```

The most common beginner mistake is forgetting step 4 or the RECV/SEND command:
then the pointer stays put, the chip thinks nothing happened, and the buffer
seemingly never drains or fills. Because the chip does the ring folding itself, the
whole arithmetic is pleasantly simple: always just "old pointer + length", never a
modulo in the driver.

---

## WIZ.10 Larger Example: TCP Echo Server (Commented)

The following example builds on `w5500_rw`, `w1` and `r1` from sections WIZ.4
and WIZ.6 and puts everything together: first the **network identity** (MAC, IP,
mask, gateway) into the common block, then a **TCP server on port 5000** that sends back every
received byte (echo).

```c
// --- Common block: set network identity (once at startup) ---
static void w5500_netconfig(void){
    unsigned char mac[6] = {0x00,0x08,0xDC,0x11,0x22,0x33}; // OUI 00:08:DC = WIZnet
    unsigned char ip [4] = {192,168,1,50};
    unsigned char sub[4] = {255,255,255,0};
    unsigned char gw [4] = {192,168,1,1};
    w5500_rw(0, 0x0009, 1, mac, 6);   // SHAR  = own MAC
    w5500_rw(0, 0x000F, 1, ip , 4);   // SIPR  = own IP
    w5500_rw(0, 0x0005, 1, sub, 4);   // SUBR  = subnet mask
    w5500_rw(0, 0x0001, 1, gw , 4);   // GAR   = gateway
}

// --- Read 16-bit register (hi/lo), e.g. for RSR/WR/RD ---
static unsigned r16(unsigned bsb, unsigned a){
    return (r1(bsb,a) << 8) | r1(bsb,a+1);
}
static void w16(unsigned bsb, unsigned a, unsigned v){
    w1(bsb,a, (v>>8)&0xFF); w1(bsb,a+1, v&0xFF);
}

// --- Open TCP server and wait for a connection ---
static int tcp_listen(unsigned port){
    w1(1, 0x0000, 0x01);                       // Sn_MR = TCP
    w16(1, 0x0004, port);                      // Sn_PORT = listen port
    w1(1, 0x0001, 0x01);                       // Sn_CR = OPEN
    while (r1(1,0x0003) != 0x13){}             // wait: SOCK_INIT
    w1(1, 0x0001, 0x02);                       // Sn_CR = LISTEN
    while (r1(1,0x0003) != 0x14){}             // wait: SOCK_LISTEN
    for(;;){                                   // wait for client, robustly:
        unsigned s = r1(1,0x0003);
        if (s == 0x17) return 1;               // SOCK_ESTABLISHED -> connection is up
        if (s == 0x00) return 0;               // SOCK_CLOSED -> aborted
    }
}

// --- Receive once and send back unchanged (echo) ---
static void tcp_echo_once(void){
    unsigned rsr = r16(1, 0x0026);             // Sn_RX_RSR: how many bytes?
    if (rsr == 0) return;                      // nothing received
    if (rsr > 256) rsr = 256;                  // limit example buffer

    unsigned char buf[256];
    unsigned rd = r16(1, 0x0028);              // Sn_RX_RD: read pointer
    w5500_rw(3, rd, 0, buf, rsr);              // read from RX buffer (BSB=3)
    w16(1, 0x0028, rd + rsr);                  // advance Sn_RX_RD
    w1 (1, 0x0001, 0x40);                      // Sn_CR = RECV -> acknowledge

    unsigned wr = r16(1, 0x0024);              // Sn_TX_WR: write pointer
    w5500_rw(2, wr, 1, buf, rsr);              // write into TX buffer (BSB=2)
    w16(1, 0x0024, wr + rsr);                  // advance Sn_TX_WR
    w1 (1, 0x0001, 0x20);                      // Sn_CR = SEND -> transmit
}

// --- Putting it together ---
void echo_server(void){
    w5500_netconfig();                         // set identity
    if (!tcp_listen(5000)) return;             // server on port 5000
    for(;;){                                    // while connected: echo
        if (r1(1,0x0003) != 0x17) break;       // connection gone -> leave
        tcp_echo_once();
    }
    w1(1, 0x0001, 0x08);                       // Sn_CR = DISCON (disconnect cleanly)
}
```

This example combines all four building blocks of the previous sections: the
common registers (identity), the server flow (OPEN/LISTEN, polling for
ESTABLISHED), the ring buffer pointers (Sn_RX_RD/Sn_TX_WR with "old value + length") and
the commands RECV/SEND/DISCON. On a real module you connect, for example, with
`nc 192.168.1.50 5000` and see every typed line come straight back.

---

## WIZ.11 Honest Limits and Outlook

- What has been verified is the **SPI transport + the W5500 register logic** against a model. A
  real network run (ARP, DHCP, TCP handshake) needs the **physical W5500**
  on the board and somewhat more driver code (socket state machine, buffer pointers `Sn_TX_WR` /
  `Sn_RX_RD`).
- For **Linux** you would attach the W5500 as an SPI network device (there is a
  mainline `w5100`/`w5500` driver) – it then appears as a normal `ethX`.
- If you do **not** want a hardware stack, you can instead build your own Ethernet MAC +
  lightweight TCP/IP stack in fabric/software (see chapters E4/E5) – considerably more
  effort, but full control (and the foundation on which a real EtherCAT slave
  would have to be built, chapter ECAT).
