# E4 – Ethernet & TCP/IP: a thorough introduction

Until now our RISC-V spoke to the outside world only over UART. Now we give it a
**network connection**: an Ethernet jack, an IP address, and in the end a
**small web server** that you can reach from a browser. This chapter explains
from the ground up *how* networks work – from a single bit on the cable all the
way to an HTTP response – and *how* we achieve that with manageable hardware.

> **Guiding thread:** We build the explanation layer by layer from the bottom up
> (cable → Ethernet → IP → TCP → HTTP). Each layer adds an "envelope." Anyone who
> has understood the principle of envelopes understands the whole Internet.

## E4.1 Why think of networks in layers?

A network has to solve a great many problems at once: electrical signals on
cables, the question "which device is meant?", the path across several routers,
coping with lost packets, and finally the actual application (web, email, …). If
you tried to handle all of that in *one* program, it would be unmaintainable.

That is why the task is broken into **layers**. Each layer:
- fulfills exactly one subtask,
- offers the layer above it a simple service,
- and uses the layer below it without knowing its internals.

There are two common models: the **OSI model** (7 layers, didactic) and the
**TCP/IP model** (4 layers, the one actually used). We work with TCP/IP but name
the OSI numbers alongside, because you hear them everywhere ("Layer 2", "Layer 7").

```mermaid
flowchart TB
    subgraph TCPIP["TCP/IP model (real)"]
        A4["Application<br/>HTTP, DNS, SSH"]
        A3["Transport<br/>TCP, UDP"]
        A2["Internet<br/>IP, ICMP"]
        A1["Network access<br/>Ethernet, WLAN"]
    end
    A4 --> A3 --> A2 --> A1
    A1 -. "corresponds to OSI 1+2" .-> A2
```

| TCP/IP layer | OSI | Unit | Address | Example |
|---|---|---|---|---|
| Application | 5–7 | Message | – | HTTP, DNS, SSH |
| Transport | 4 | Segment | Port number | TCP, UDP |
| Internet | 3 | Packet | IP address | IPv4, ICMP |
| Network access | 1–2 | Frame | MAC address | Ethernet |

## E4.2 The envelope principle (encapsulation)

When our web server wants to send "Hello," this payload travels top to bottom
through the layers. Each layer prepends its own **header** (and Ethernet
additionally appends a check value). This is called **encapsulation**:

```
            [ HTTP data "Hello"                                    ]
       [ TCP header | HTTP data                                    ]
   [ IP header | TCP header | HTTP data                            ]
[ Eth header | IP header | TCP header | HTTP data | Eth CRC        ]
 \__________________________ goes onto the cable __________________/
```

At the receiver it runs in reverse: Ethernet removes its header, passes the rest
to IP, IP to TCP, TCP to the application. Each layer "reads only its own
envelope." It is exactly this principle that lets a W5500 handle the lower three
envelopes entirely in hardware and hand us only the payload.

## E4.3 Layer 1/2: Ethernet

### Physics

Classic Ethernet over twisted pair (100BASE-TX) uses two wire pairs, one per
direction, with differential signal transmission. A component called a **PHY**
(Physical Layer Transceiver) converts between the bits of the digital world and
the voltage levels on the cable. The PHY takes care of clock recovery, line
coding (MLT-3/4B5B at 100 Mbit), auto-negotiation (speed, full/half duplex) and
galvanic isolation via a small transformer in the RJ45 jack.

> **Important for our project:** Building a PHY yourself is practically impossible
> in an FPGA (analog high-frequency engineering). That is why we use a ready-made
> module – the WIZnet W5500 – that contains the PHY **and** the layers above it
> (see E4.9).

### The Ethernet II frame

At Layer 2, data is packed into **frames**. The Ethernet II frame in common use
today looks like this:

```
 Preamble(7) SFD(1) | Dest MAC(6) | Src MAC(6) | Type(2) | Payload(46..1500) | FCS/CRC(4)
 \___ clock sync ___/   \________ managed by the W5500 ________/                \_ checksum _/
```

- **MAC address:** 48 bit, usually written as `00:08:DC:01:02:03`. The upper
  24 bit (OUI) belong to a manufacturer; `00:08:DC` is WIZnet. It is (unlike the
  IP) tied to the hardware and valid **only within the local network**.
- **Type field:** `0x0800` = an IPv4 packet is inside, `0x0806` = ARP.
- **FCS:** a CRC-32 over the frame; defective frames are discarded.

### Switch vs. hub, broadcast domain

A **switch** remembers which MAC sits behind which port and forwards frames in a
targeted way. A **broadcast MAC** `FF:FF:FF:FF:FF:FF` reaches all devices in the
same local network – that requires ARP (next section).

## E4.4 Who has which MAC? – ARP

IP software thinks in IP addresses (`192.168.1.50`), but Ethernet thinks in MAC
addresses. The bridge is **ARP** (Address Resolution Protocol):

```mermaid
sequenceDiagram
    participant A as PC 192.168.1.10
    participant N as Network (Broadcast)
    participant B as RISC-V 192.168.1.50
    A->>N: ARP request "Who has 192.168.1.50?" (to FF:FF:FF:FF:FF:FF)
    B->>A: ARP reply "I do – my MAC is 00:08:DC:01:02:03"
    Note over A,B: Both enter the mapping into their ARP cache
```

After that the PC can address IP packets to our MAC. The W5500 handles this on
its own as well – we only set our MAC and IP once.

## E4.5 Layer 3: IP – addresses, netmask, gateway

### IPv4 addresses

An IPv4 address is 32 bit long, written as four decimal octets:
`192.168.1.50`. It splits into a **network** and a **host** portion. The
boundary is determined by the **netmask**:

```
 IP     192.168.1.50   = 11000000.10101000.00000001.00110010
 Mask   255.255.255.0  = 11111111.11111111.11111111.00000000
                          \_________ network ______/\_ host _/
 Network   192.168.1.0    (all host bits 0)
 Broadcast 192.168.1.255  (all host bits 1)
```

With `/24` (= 255.255.255.0) you have 254 usable hosts (`.1` to `.254`). Devices
in the same network reach each other directly over Ethernet/ARP.

### Gateway and routing

If a packet is to go into a **different** network (e.g. the Internet), the host
sends it to the **default gateway** (the router, usually `192.168.1.1`). The
router decides from its routing table where it goes next. The sender's decision
logic:

```mermaid
flowchart TD
    S["Determine destination IP"] --> Q{"Destination in own<br/>network? (IP & mask)"}
    Q -->|yes| L["direct: ARP for dest MAC, send"]
    Q -->|no| G["send to gateway MAC<br/>(router routes onward)"]
```

That is why our web server needs three settings: **IP**, **netmask** and
**gateway** – exactly the three that `web_demo.c` writes into the W5500 registers
`SIPR`, `SUBR` and `GAR`.

### The IPv4 header (abridged)

```
 Version|IHL | DSCP/ECN | Total length | ID | Flags/Fragment offset
 TTL | Protocol(6=TCP,17=UDP,1=ICMP) | Header checksum
 Source IP (4) | Dest IP (4) | [Options] | Data...
```

- **TTL** (Time To Live): every router counts it down; at 0 the packet is
  discarded (prevents endless loops). `ping`/`traceroute` use this.
- **Protocol:** says what is in the payload (TCP/UDP/ICMP).

### DHCP – obtaining the IP automatically

So far we have entered IP, mask and gateway **statically** (static configuration).
On home and office networks a server usually does this automatically: **DHCP**
(Dynamic Host Configuration Protocol). The basic idea is a short four-step
dialogue, often with the mnemonic **DORA**:

| Step | Name | Direction | Content |
|---|---|---|---|
| 1 | DISCOVER | Client -> Broadcast | "Is there a DHCP server? I don't have an IP yet." |
| 2 | OFFER | Server -> Client | "Here is an offer: IP 192.168.1.50, mask, gateway, lease duration." |
| 3 | REQUEST | Client -> Broadcast | "I accept this offer (from this server)." |
| 4 | ACK | Server -> Client | "Confirmed, the IP is yours for the lease time." |

DHCP runs over **UDP** (client port 68, server port 67) and initially uses
broadcast, because the client does not yet have its own IP. The assigned address
is valid only for a **lease duration** and must be renewed beforehand.

> **For our project:** The W5500 handles ARP, IP and ICMP itself, but **not DHCP**
> – that is an application protocol and would have to be rebuilt in the driver
> (open a UDP socket, build the DORA packets by hand). For a lab device a
> **static IP** is therefore simpler and entirely sufficient; DHCP is a possible
> later convenience, not a must.

### MTU and fragmentation

An Ethernet frame carries at most **1500 bytes** of payload – that is the **MTU**
(Maximum Transmission Unit). If an IP packet does not fit, it has to be
**fragmented** (chopped up) and reassembled at the receiver; the fields ID, Flags
and Fragment offset in the IP header serve this. Fragmentation is slow and
error-prone, so it is avoided: at connection setup TCP negotiates an **MSS**
(Maximum Segment Size) – typically 1460 bytes (1500 MTU minus 20 bytes IP minus
20 bytes TCP header) – and cuts its byte stream from the outset so that each
segment fits into exactly one frame.

| Term | Value (typical) | What it limits |
|---|---|---|
| MTU | 1500 bytes | Payload of an Ethernet frame (IP packet) |
| MSS | 1460 bytes | TCP payload per segment (MTU minus IP and TCP header) |
| Jumbo frames | up to ~9000 bytes | only on special LANs, not generally |

> **Relation to the W5500:** Its 2 KB socket buffers and the internal stack
> themselves ensure that outgoing data is broken into MSS-sized segments. We only
> push a byte stream into the TX buffer; the chip handles splitting it into frames.

## E4.6 ICMP – "ping" and error messages

**ICMP** carries control and error messages. The best known is `ping`
(Echo request/Echo reply): checking reachability and round-trip time. If you get
"Destination unreachable" or "Time exceeded," that too comes from ICMP. The W5500
answers pings automatically as soon as an IP is set – a handy first test
(`ping 192.168.1.50`), even before a single socket is open.

## E4.7 Layer 4: UDP and TCP

The Internet layer delivers packets **without guarantee**: they can get lost,
overtake each other, or arrive twice. The transport layer repairs that – in two
fundamentally different ways.

### Ports

Both use **port numbers** (16 bit) to distinguish several conversations on one
host. By convention a web server listens on **port 80** (HTTP) or **443**
(HTTPS). A connection is uniquely determined by the **four-tuple**
(source IP, source port, destination IP, destination port).

### UDP – fast and connectionless

UDP adds only source/destination port, length and checksum – nothing else. No
connection setup, no retransmission, no ordering. Ideal for DNS, time (NTP),
audio/video, where speed comes before completeness.

```
 UDP header: Source port(2) | Dest port(2) | Length(2) | Checksum(2) | Data...
```

### TCP – reliable and connection-oriented

TCP turns the unreliable packet service into a **reliable byte stream**:

- **Sequence numbers** number every byte → ordering and duplicate detection.
- **ACKs** confirm received bytes → lost ones are resent.
- **Window** controls how much data may be in flight unacknowledged
  → flow control.
- **Checksum** protects the data.

```
 TCP header: Source port | Dest port | Seq num(4) | ACK num(4)
             DataOffset|Flags(SYN,ACK,FIN,RST,PSH,URG) | Window | Checksum | Urg
```

### The three-way handshake

Before data flows, both sides negotiate sequence numbers:

```mermaid
sequenceDiagram
    participant C as Client (Browser)
    participant S as Server (our RISC-V)
    C->>S: SYN (seq=x)
    S->>C: SYN, ACK (seq=y, ack=x+1)
    C->>S: ACK (ack=y+1)
    Note over C,S: Connection ESTABLISHED – now HTTP data flows
    C->>S: PSH "GET / HTTP/1.1 ..."
    S->>C: PSH "HTTP/1.1 200 OK ..."
    C->>S: FIN
    S->>C: FIN, ACK
    Note over C,S: Connection closed
```

These states – LISTEN, SYN-RECEIVED, ESTABLISHED, CLOSE-WAIT, … – are managed on
the W5500 by the chip itself. In our driver we see them again in the register
`Sn_SR` (E4.10).

### Checksums – each layer protects its own part

So that corrupt data is noticed, almost every layer carries its own **checksum**:

| Layer | Checksum | Covers | Who computes it |
|---|---|---|---|
| Ethernet | FCS (CRC-32) | whole frame | MAC/PHY in hardware |
| IP | Header checksum (16 bit) | only the IP header | IP stack |
| UDP/TCP | Checksum (16 bit) | header + data + "pseudo-header" | transport stack |

The **IP checksum** protects only the head, not the data – transport and Ethernet
are responsible for that. TCP and UDP additionally include a **pseudo-header**
(source IP, destination IP, protocol, length) in their checksum; this way a
misdirected packet whose payload would itself be intact is also caught. The method
is the **one's complement of the 16-bit word sum**: add up all 16-bit words, add
back carries, invert the result – deliberately simple, because it has to run
millions of times per second.

> **Relation to the W5500:** The chip computes all three checksums itself – on
> sending it generates them, on receiving it checks them and silently discards
> defective data. Our driver never sees a checksum. Only someone who (see Chapter
> E5) builds their own stack in software has to program the one's complement
> themselves.

### Byte order: "Network Byte Order"

Multibyte numbers in all Internet headers (ports, lengths, sequence numbers, IP
addresses) are stored in **big-endian**: the most significant byte first. This is
called **Network Byte Order**. Many CPUs – including our RISC-V – work internally
in **little-endian** by contrast (least significant byte first). Anyone building
or reading headers by hand must therefore reorder:

```
 Port 5000 = 0x1388
   Little-endian in the CPU's memory:   88 13
   Network Byte Order on the cable:     13 88   <- high byte first
```

In classic socket programs the macros `htons`/`htonl` (host to network,
short/long) and back `ntohs`/`ntohl` handle this.

> **Relation to the W5500:** Our driver writes 16-bit registers like `Sn_PORT` or
> `Sn_TX_WR` byte by byte high-before-low anyway (see the `w16` helper in the
> WIZnet chapter) – so we hit Network Byte Order automatically, without needing
> `htons`. That is exactly why the drivers always put the high byte first, then
> the low byte.

## E4.8 Layer 7: HTTP

**HTTP** is a text-based request/response protocol. A request:

```
GET / HTTP/1.1
Host: w5500

```

(Blank line = end of the header lines.) The response from our server:

```
HTTP/1.1 200 OK
Content-Type: text/html
Connection: close
Content-Length: 217

<html>...</html>
```

- **Status line** with code: `200 OK`, `404 Not Found`, `500 …`.
- **Header lines**: `Content-Type` (MIME type), `Content-Length` (byte count of
  the body), `Connection: close` (server closes after the response).
- **Blank line**, then the **body** (our HTML page).

It is exactly this response that `build_response()` in `web_demo.c` assembles byte
by byte – including a correctly computed `Content-Length`.

## E4.9 The hardware: WIZnet W5500

### Why an offload chip?

A complete TCP/IP stack in software (like lwIP) needs drivers for an Ethernet MAC,
some tens of KB of code, and careful buffer management. For our small RISC-V with
8 MB RAM that is feasible, but laborious – and we would still need a MAC+PHY in the
FPGA. The **W5500** turns the tables: it contains

- the **PHY** (RJ45, 10/100 Mbit, auto-negotiation),
- the **Ethernet MAC**,
- and a **complete TCP/IP stack in hardware** (ARP, IP, ICMP, UDP, TCP) for up to
  **8 simultaneous sockets**, with 16 KB TX and 16 KB RX buffer.

We talk to it only over **SPI**. For us, "network" thereby reduces to: set
registers, open socket, push bytes.

You can map the layer model from E4.1 directly onto it – it shows exactly where
the dividing line between chip and your own code lies:

| TCP/IP layer | Who handles it | Concretely |
|---|---|---|
| Physics + Ethernet (1–2) | **W5500 hardware** | PHY, MAC, FCS/CRC-32, MAC address (SHAR) |
| ARP, IP, ICMP (3) | **W5500 hardware** | ARP cache, IP routing via gateway, ping reply |
| UDP, TCP (4) | **W5500 hardware** | handshake, sequence/ACK, window, checksums, ring buffer |
| DHCP (helper protocol) | **our code** (optional) | otherwise static IP in SIPR/SUBR/GAR |
| Application, e.g. HTTP (5–7) | **our code** | read request, build response, push through socket |

Everything below the application layer is thus inside the chip – that is why our
driver is so short. All that our firmware still has to do is the top row: shape
the application data and push it through the socket. (The lower DHCP row remains
optional, because we work with a static IP – see E4.5.)

```mermaid
flowchart LR
    subgraph FPGA["Tang Nano 20K (own RISC-V)"]
        CPU["RISC-V core"] --> EMAC["eth_mac<br/>(SPI master)"]
    end
    EMAC -- "SCK/MOSI/MISO/CS" --> W["W5500<br/>PHY + MAC + TCP/IP"]
    W -- "RJ45" --> NET(("LAN / Router"))
```

### The W5500's SPI frame format

Each access is an SPI frame of **2 address bytes + 1 control byte + N data
bytes**, while CS (Chip Select) stays active (low) the whole time:

```
  | Address[15:8] | Address[7:0] | Control | Data0 | Data1 | ... |
                                   \_ BSB(5) | RW(1) | OM(2) _/
```

- **BSB** (Block Select Bits, 5 bit): selects the **block**:
  `0` = Common register, `1` = Socket 0 register, `2` = Socket 0 TX buffer,
  `3` = Socket 0 RX buffer. (Socket *n*: `n·4 + {1,2,3}`.)
- **RW**: 1 = write, 0 = read.
- **OM** = `00`: Variable Data Length Mode – any number of data bytes; the
  address counts up automatically per byte. This lets you read/write an entire
  512- or 1460-byte block in **one** frame.

### Important registers

```
 Common:  MR(0x0000)  GAR(0x0001..04 Gateway)  SUBR(0x0005..08 Mask)
          SHAR(0x0009..0E MAC)  SIPR(0x000F..12 own IP)  VERSIONR(0x0039=0x04)
 Socket0: Sn_MR(0x00 mode TCP/UDP)  Sn_CR(0x01 command)  Sn_SR(0x03 status)
          Sn_PORT(0x04..05)  Sn_TX_WR(0x24..25)  Sn_RX_RSR(0x26..27)  Sn_RX_RD(0x28..29)
```

Commands (`Sn_CR`): `OPEN=0x01`, `LISTEN=0x02`, `CONNECT=0x04`, `DISCON=0x08`,
`CLOSE=0x10`, `SEND=0x20`, `RECV=0x40`. Status codes (`Sn_SR`): `CLOSED=0x00`,
`INIT=0x13`, `LISTEN=0x14`, `ESTABLISHED=0x17`.

## E4.10 Our hardware side: `eth_mac.v`

`eth_mac.v` is a lean **SPI master** (mode 0, MSB first), memory-mapped at
`0x02005000`. It gives the CPU only three registers:

| Offset | Name | Write | Read |
|---|---|---|---|
| `0x00` | DATA | starts an 8-bit transfer of the byte | last received byte |
| `0x04` | CS | Bit0 = 1 → CS active (low), 0 → CS inactive | – |
| `0x08` | STAT | – | Bit0 = busy |

So the CPU controls CS itself and pushes the frame bytes through one at a time.
The core of the byte engine (identical in principle to SD/SPI) toggles SCK at the
DIV clock and samples MISO on the rising edge:

```verilog
if (!eth_sck) begin
    eth_sck <= 1'b1; shreg <= {shreg[6:0], eth_miso};   // steigende Flanke: abtasten
end else begin
    eth_sck <= 1'b0;
    if (bbit == 4'd1) begin brun<=0; rxb<=shreg; busy<=0; end
    else begin bbit<=bbit-1; eth_mosi<=shreg[7]; end     // fallende Flanke: ausgeben
end
```

## E4.11 The web server: `web_demo.c` step by step

The driver functions implement the frame format. `wr`/`rd` transfer an entire
block in one frame (CS low → address → control → data → CS high):

```c
static void wr(int bsb, unsigned a, const unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|(1<<2));   // Adresse + Kontrolle (RW=1)
    for(unsigned i=0;i<n;i++) spi(buf[i]);
    cs(0);
}
```

The server's flow as a state machine:

```mermaid
stateDiagram-v2
    [*] --> Pruefen
    Pruefen --> Konfig: VERSIONR == 0x04
    Konfig --> Oeffnen: IP/mask/GW/MAC set
    Oeffnen --> Lauschen: Sn_CR=OPEN, Sn_SR==INIT
    Lauschen --> Warten: Sn_CR=LISTEN, Sn_SR==LISTEN
    Warten --> Verbunden: Sn_SR==ESTABLISHED
    Verbunden --> Lesen: Sn_RX_RSR > 0
    Lesen --> Senden: request read, Sn_CR=RECV
    Senden --> Schliessen: response in TX, Sn_CR=SEND
    Schliessen --> [*]: Sn_CR=DISCON
```

Concretely in code (abridged):

```c
if (rd8(BSB_COMMON, VERSIONR) != 0x04) { /* Fehler */ }
wr(BSB_COMMON, SIPR, ip, 4);           // 192.168.1.50
wr8 (BSB_S0_REG, Sn_MR, 0x01);         // TCP
wr16(BSB_S0_REG, Sn_PORT, 80);
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);   while(rd8(..,Sn_SR)!=SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, CR_LISTEN); while(rd8(..,Sn_SR)!=SR_LISTEN){}
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}   // auf Verbindung warten
/* Anfrage lesen: RX_RSR, RX_RD -> RX-Puffer; dann Sn_CR=RECV */
/* Antwort bauen und senden: in TX-Puffer, TX_WR erhöhen, Sn_CR=SEND */
wr8 (BSB_S0_REG, Sn_CR, CR_DISCON);
```

### Operating the buffer pointers correctly

When **sending**, you read `Sn_TX_WR` (current write pointer), write the data into
the TX buffer block from that position, increase `Sn_TX_WR` by the length and
trigger `SEND`. When **receiving**, you read `Sn_RX_RSR` (number of received bytes)
and `Sn_RX_RD`, read from the RX buffer block, increase `Sn_RX_RD` and acknowledge
with `RECV`. This pointer arithmetic is the most common source of errors – in the
book's code it is given completely and tested.

## E4.12 Verified in simulation

So that we can test the web server without a real module, there is `w5500_model.v`
– a behavioral model that reproduces the SPI frame format, the registers and a
**simulated incoming connection**. It places an HTTP GET request into the RX
buffer and prints everything the server writes into the TX buffer via `SEND` to
the console. The test run (`sim_web.sh`) shows:

```
W5500 VERSIONR = 0x4
Socket 0 lauscht auf Port 80 ... warte auf Verbindung.
Verbindung hergestellt!
--- HTTP-Anfrage (31 Byte) ---  GET / HTTP/1.1  Host: w5500
[W5500 TX 301 Byte]
HTTP/1.1 200 OK ... <html>...Hallo vom eigenen RISC-V!...</html>
HTTP-Antwort gesendet (301 Byte).  Verbindung geschlossen. FERTIG.
```

A subtle and instructive bug occurred along the way: the model switched from
`LISTEN` to `ESTABLISHED` too quickly. Since a single register access takes ~256
clocks, the firmware "missed" the `LISTEN` state and hung in the wait loop.
Solution: the simulated connection is only initiated **after** the host has read
`Sn_SR` in the `LISTEN` state – more realistic, since a connection is an external
event. Note: wait loops on a *transient* state are tricky; better to check for
"target reached **or** further along."

## E4.13 On real hardware

1. Connect the W5500 module to the SPI pins (SCK/MOSI/MISO/CS) of the Tang Nano
   20K, connect `3V3` and `GND`, RJ45 to the LAN.
2. Integrate `eth_mac` into the board SoC (address `0x02005000`, assign pins in
   the `.cst` – same procedure as with SD/SPI in Chapter S4).
3. Build and flash the bitstream, load `web_demo` as firmware.
4. From the PC `ping 192.168.1.50`, then open `http://192.168.1.50/` in the
   browser.

> **Security:** This is a learning web server without TLS and without input
> validation. It belongs on the local lab network, not on the open Internet.

## E4.14 Summary

- Networks are **layered**; each layer adds an envelope.
- **Ethernet/MAC** addresses within the local network, **IP** across networks,
  **TCP** turns that into a reliable byte stream, **HTTP** is the application.
- The **W5500** handles the lower four envelopes in hardware; we only need an
  **SPI master** (`eth_mac.v`) and a lean driver (`web_demo.c`).
- Everything is **verified** in simulation (`w5500_model.v`, `sim_web.sh`).

In the next chapter (E5) we go deeper into **socket programming** – the
programming model behind all of this, from the W5500 socket to BSD sockets under
Linux.
