# WIZL – Networking under Linux: Controlling the W5500 from the Shell

In [Chapter E4](#chap-E4-ethernet-tcpip) and [WIZ](#chap-WIZ-ethernet-wiznet) we
got to know the WIZnet W5500: a chip that handles the **complete TCP/IP stack in
hardware** and is addressed only over SPI. There, the web server ran *bare-metal*
([`web_demo.c`](../web_demo.c)). This chapter brings the same chip
**under the running Linux** – as two shell commands `netup` and `httpd`, without a
single kernel network driver. This is the pragmatic path to "networking" on 8 MB of RAM.

## WIZL.1 Why Not a Linux Network Stack?

The obvious path would be a **netdev driver**: you write a kernel driver
that runs the W5500 in MACRAW mode (raw Ethernet frames) and let Linux put its
own TCP/IP stack on top. That is powerful – `ping`, `ssh`, every program
would then speak over sockets. But it has a cost: Linux's network stack (`CONFIG_INET`, ARP,
routing, socket layer) takes up code and RAM, and on 8 MB every kilobyte is noticeable.

The insight: **the W5500 already does TCP/IP itself.** We don't need Linux's stack at
all to establish a connection. It is enough to give the chip its
IP address from the shell and operate its socket registers. That is smaller, faster
to implement, and shows an immediate result. (The full netdev driver remains possible
as a later, larger step.)

## WIZL.2 The Access Path: `/dev/mem` instead of direct MMIO

Bare-metal, `web_demo.c` simply writes to the address of the `eth_mac`:

```c
#define ETH_DATA (*(volatile unsigned*)0x02005000u)   /* geht nur ohne MMU/OS */
```

Under Linux in user mode this does **not** work – the process sees only virtual
memory, physical MMIO addresses are invisible. The detour is the device
`/dev/mem`: it maps physical memory as a file. You position the
file pointer with `lseek` to the physical address and read/write 32-bit words there
– exactly what the shell commands `peek`/`poke` from [Chapter 23](#chap-23-interaktive-shell)
already do. From this we build our SPI byte transfer:

```c
#define ETH_BASE 0x02005000u
static void     eth_w(long fd, unsigned off, unsigned v){ mem_seek(fd, ETH_BASE+off); SC3(SYS_write, fd, &v, 4); }
static unsigned eth_r(long fd, unsigned off){ unsigned v=0; mem_seek(fd, ETH_BASE+off); SC3(SYS_read, fd, &v, 4); return v; }

static unsigned espi(long fd, unsigned b){     /* ein SPI-Byte senden/empfangen */
    eth_w(fd, 0x00, b);                         /* DATA schreiben startet Transfer   */
    while(eth_r(fd, 0x08) & 1u){}               /* STAT Bit0 = busy -> warten         */
    return eth_r(fd, 0x00) & 0xFFu;             /* zuletzt empfangenes Byte           */
}
```

Each SPI byte thus costs a few syscalls – measurably slower than direct MMIO, but
for a few hundred register accesses per HTTP request completely sufficient (a few
milliseconds). On top sits the same W5500 framing as bare-metal: two address bytes,
a control byte `(BSB<<3)|(RW<<2)`, then the data – encapsulated in `w5wr`/`w5rd` and
the 8/16-bit variants.

## WIZL.3 `netup`: Set IP, Ping Works

The first visible step is surprisingly small. As soon as the W5500 knows its
network identity, it **answers ICMP ping completely on its own** – the
hardware does ARP and echo reply, without a single byte passing through Linux.

```c
static void cmd_netup(const char *iparg){
    long fd = eth_open();                                   /* /dev/mem */
    if(w5r8(fd, BSB_COM, 0x0039) != 0x04){ /* VERSIONR muss 0x04 sein */ return; }
    unsigned char mac[6] = {0x00,0x08,0xDC,0x01,0x02,0x03};
    w5wr(fd, BSB_COM, 0x0009, mac, 6);                      /* SHAR = MAC          */
    unsigned char gw[4] = {192,168,1,1};  w5wr(fd, BSB_COM, 0x0001, gw, 4);  /* GAR  */
    unsigned char sn[4] = {255,255,255,0};w5wr(fd, BSB_COM, 0x0005, sn, 4);  /* SUBR */
    unsigned char ip[4] = {192,168,1,50}; w5wr(fd, BSB_COM, 0x000F, ip, 4);  /* SIPR */
}
```

Then on the PC:

```
$ ping 192.168.1.50
64 bytes from 192.168.1.50: icmp_seq=1 ttl=128 time=0.4 ms
```

This is the moment when your own processor is "on the network" for the first time – and it
was just writing four registers.

## WIZL.4 `httpd`: Serving a Page

The second step uses **socket 0** of the W5500 as a TCP server. The state machine
is the same as bare-metal, except that every register now goes over `/dev/mem`:

```mermaid
flowchart TD
  A["Sn_MR = TCP"] --> B["Sn_CR = OPEN"]
  B --> C{"Sn_SR = INIT?"}
  C --> D["Sn_CR = LISTEN"]
  D --> E{"Sn_SR = LISTEN"}
  E --> F{"Sn_SR = ESTABLISHED?"}
  F --> G["RX lesen: Sn_RX_RSR / Sn_RX_RD / RECV"]
  G --> H["Antwort in TX: Sn_TX_WR / SEND"]
  H --> I["Sn_CR = DISCON"]
```

Two practical details that make the difference between "demo" and "usable":

- **Cancellable.** The wait loop for a connection (`while Sn_SR != ESTABLISHED`)
  would otherwise freeze the shell. `httpd` briefly switches `stdin` into raw,
  non-blocking mode (termios `VMIN=0, VTIME=0`) and checks on each pass
  with a `read` whether a key came – then it aborts cleanly and restores the
  terminal. In addition, each wait loop has a counter as an emergency brake.
- **Content-Length correct.** The server measures the length of the HTML page and writes
  it into the HTTP header, otherwise the browser waits forever for more data.

In the browser, this then appears:

> **Hello from your own RISC-V!**
> This web server runs under Linux on a self-built RV32IMA processor in the
> Tang Nano 20K, connected via a WIZnet W5500.

## WIZL.5 Wiring and Classification

The `eth_mac` core lives in the SoC at `0x0200_5000`; the SPI lines are routed to free
header pins (see [Pin Overview](#chap-PINS-pin-uebersicht)):

| W5500 | Tang Nano pin |
|-------|---------------|
| SCLK  | 76 |
| MOSI  | 77 |
| MISO  | 48 (pull-up) |
| SCS   | 49 |
| 3V3 / GND | supply |

Deliberately **not** on pin 85/86 – those are in the microSD area and would otherwise
share with the card socket.

Honest limits: this is a **hardware socket** approach, not a Linux network stack.
`ping` and a TCP server work, but `ssh`, `wget`, or arbitrary network programs
would need either the W5500 in MACRAW mode with a real netdev driver **or**
a dedicated service per application. For the next big step – encrypted
access (SSH) – at least the transport layer is now present; the crypto part
remains a project of its own.
