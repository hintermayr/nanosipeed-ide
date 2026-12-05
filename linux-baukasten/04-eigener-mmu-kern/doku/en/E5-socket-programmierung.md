# E5 – Socket Programming and Communication

In the previous chapter we saw *how* data travels through the network. Now it is about
the **programming model**: How do you write software that communicates over the
network? For over 40 years the answer has been the **socket**. This chapter
explains the socket concept thoroughly – first in general (BSD sockets, as under
Linux), then concretely on our W5500 RISC-V – and shows server, client, TCP, and
UDP in runnable examples.

## E5.1 What Is a Socket?

A **socket** is a communication endpoint – the "end of a line" from the viewpoint
of a program. You can picture it like a **file** that you
write to (send) and read from (receive), except that at the other end there is no
storage medium but another computer.

A socket is uniquely determined by **protocol + IP + port**. An active
connection is the aforementioned **four-tuple**:

```
 (Protokoll, Quell-IP, Quell-Port, Ziel-IP, Ziel-Port)
  z. B. (TCP, 192.168.1.10, 51000, 192.168.1.50, 80)
```

This is why thousands of browser tabs can talk to the same server on port 80
simultaneously: They differ in the source port.

```mermaid
flowchart LR
    subgraph Client
        P1["Process"] --- S1["Socket<br/>192.168.1.10:51000"]
    end
    subgraph Server
        S2["Socket<br/>192.168.1.50:80"] --- P2["Process"]
    end
    S1 <== "TCP connection (byte stream)" ==> S2
```

## E5.2 Two Communication Patterns

| | **TCP (Stream)** | **UDP (Datagram)** |
|---|---|---|
| Connection | yes (handshake) | no |
| Reliable | yes (ACK, resend) | no |
| Ordering | guaranteed | not guaranteed |
| Boundaries | byte stream (no packet boundaries) | message boundaries preserved |
| Typical for | web, SSH, file transfer | DNS, NTP, streaming, telemetry |

A common beginner mistake with TCP: assuming one `send()` corresponds to one
`recv()`. Wrong – TCP is a **byte stream**. One message can arrive in several
`recv()` calls, or several messages in one. You need a
**framing scheme** (fixed length, length prefix, or separator such as `\r\n` in HTTP).

## E5.3 The BSD Socket API (as Under Linux)

The "mother tongue" of network programming comes from Berkeley Unix and lives on
unchanged in Linux. The central calls:

| Call | Meaning |
|---|---|
| `socket()` | create new endpoint (choose TCP/UDP) |
| `bind()` | bind socket to IP+port |
| `listen()` | server: go into listen mode |
| `accept()` | server: accept next incoming connection |
| `connect()` | client: establish connection |
| `send()`/`recv()` | send/receive data |
| `close()` | close socket |

### Server and Client Flow

```mermaid
sequenceDiagram
    participant Srv as Server
    participant Cli as Client
    Srv->>Srv: socket()
    Srv->>Srv: bind port 80
    Srv->>Srv: listen()
    Srv->>Srv: accept blocks
    Cli->>Cli: socket()
    Cli->>Srv: connect 192.168.1.50:80
    Note over Srv,Cli: TCP handshake, accept returns new socket
    Cli->>Srv: send GET / HTTP/1.1
    Srv->>Cli: send HTTP/1.1 200 OK
    Cli->>Cli: recv, then close
    Srv->>Srv: close()
```

### A Minimal Linux TCP Server in C

This example runs 1:1 on the **custom RISC-V under Linux** (as soon as the kernel
boots) as well as on the host – it is the same API:

```c
#include <sys/socket.h>
#include <netinet/in.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    int s = socket(AF_INET, SOCK_STREAM, 0);      // TCP
    int one = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a = { .sin_family = AF_INET,
                             .sin_port = htons(80),
                             .sin_addr.s_addr = INADDR_ANY };
    bind(s, (struct sockaddr*)&a, sizeof a);
    listen(s, 4);
    for (;;) {
        int c = accept(s, 0, 0);                   // wartet auf Verbindung
        char buf[512];
        recv(c, buf, sizeof buf, 0);               // Anfrage lesen
        const char *resp =
            "HTTP/1.1 200 OK\r\nContent-Length: 12\r\n"
            "Connection: close\r\n\r\nHallo Welt!\n";
        send(c, resp, strlen(resp), 0);
        close(c);
    }
}
```

`htons()` turns the port number into **network byte order** (big-endian) – a
classic stumbling block, because RISC-V/x86 are little-endian.

## E5.4 The W5500 as a "Hardware Socket API"

The beautiful thing about the W5500: Its register model is **almost one to one** the socket API –
except that the functions are not library calls but register writes.
The comparison makes this tangible:

| BSD socket | W5500 equivalent |
|---|---|
| `socket(SOCK_STREAM)` | `Sn_MR = 0x01` (TCP) |
| `bind(port)` | `Sn_PORT = port` |
| `socket`/activate | `Sn_CR = OPEN` → `Sn_SR == INIT` |
| `listen()` | `Sn_CR = LISTEN` → `Sn_SR == LISTEN` |
| `accept()` occurs | `Sn_SR == ESTABLISHED` |
| `recv()` | read `Sn_RX_RSR`/`Sn_RX_RD`, then `Sn_CR = RECV` |
| `send()` | fill TX buffer, increase `Sn_TX_WR`, `Sn_CR = SEND` |
| `close()` | `Sn_CR = DISCON`/`CLOSE` |

Our `web_demo.c` is therefore, from above, exactly the server from E5.3 – except
that `accept` is a polling of `Sn_SR` and `send`/`recv` operate the buffer
registers. Whoever has understood the socket API also understands the W5500 driver, and
vice versa.

### The Socket State Machine of the W5500

```mermaid
stateDiagram-v2
    [*] --> CLOSED
    CLOSED --> INIT: OPEN (TCP)
    INIT --> LISTEN: LISTEN (server)
    INIT --> SYNSENT: CONNECT (client)
    LISTEN --> ESTABLISHED: incoming SYN
    SYNSENT --> ESTABLISHED: SYN-ACK
    ESTABLISHED --> CLOSE_WAIT: peer FIN
    ESTABLISHED --> CLOSED: DISCON/CLOSE
    CLOSE_WAIT --> CLOSED: DISCON
```

The same state machine is in **every** TCP implementation – whether in the
Linux kernel, in the W5500, or in the textbook. The `Sn_SR` register is, so to speak, a
window into the TCP state machine.

## E5.5 As a Client: Connecting Actively

Servers listen, clients connect. For a W5500 client, little
changes: instead of `LISTEN` you set the target address and `CONNECT`.

```c
/* Ziel 192.168.1.10 : 1234 */
unsigned char dip[4] = {192,168,1,10};
wr (BSB_S0_REG, Sn_DIPR, dip, 4);     /* Ziel-IP   (0x000C..0F) */
wr16(BSB_S0_REG, Sn_DPORT, 1234);     /* Ziel-Port (0x0010..11) */
wr8 (BSB_S0_REG, Sn_MR, 0x01);        /* TCP */
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);     while (rd8(..,Sn_SR)!=SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, 0x04 /*CONNECT*/);
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}   /* verbunden */
/* ab hier send()/recv() wie beim Server */
```

The handshake runs identically, only now **our** side initiates it (SYN
out, SYN-ACK in, ACK out).

## E5.6 UDP: Messages Instead of a Stream

For UDP you open the socket with `Sn_MR = 0x02`. There is no connection setup;
each datagram sent/received carries sender/recipient with it. In the RX buffer,
the W5500 prepends to each datagram an **8-byte header** (sender IP, port,
length), which the driver evaluates. A typical use on our board: a small
**telemetry sender** that periodically sends measured values as a UDP packet – without the
overhead of a connection.

```mermaid
flowchart LR
    RV["RISC-V (UDP socket)"] -- "Datagram: Temp=23.4" --> COL["Collector PC :5005"]
    RV -- "Datagram: Temp=23.5" --> COL
    Note["no handshake, no ACK – fast, but unsecured"]
```

## E5.7 Blocking vs. Non-Blocking, Polling vs. Interrupt

Our driver **polls** the status registers in wait loops (`while(Sn_SR!=…)`).
That is simple but blocks the CPU. Two alternatives:

- **Non-blocking:** Check `Sn_SR`/`Sn_IR` once per main-loop round
  and continue immediately if nothing is pending. This way a program can serve
  the network *and* other tasks (e.g. sensors, display).
- **Interrupt:** The W5500 has an `INT` output that can be connected to the **PLIC** (Chapter
  12). Then the hardware reports "data ready" / "connection closed" instead of
  the CPU constantly asking. The `Sn_IR` register says *which* event occurred
  (CON, RECV, DISCON, SEND_OK, TIMEOUT).

Under Linux, the kernel handles this: `recv()` puts the process to sleep until data is
there; `select()`/`poll()`/`epoll()` wait on many sockets simultaneously.

## E5.8 Framing: Where Does a Message End?

Because TCP is a byte stream, the application must set boundaries itself. Three common
methods:

```
 1) Trenner:        ...Nachricht\n...Nachricht\n      (Zeilenprotokolle, HTTP-Header)
 2) Längenpräfix:   [Länge=5]Hallo[Länge=3]Hi         (Binärprotokolle)
 3) Feste Größe:    immer genau N Bytes pro Nachricht
```

HTTP combines 1 (a blank line ends the header) and 2 (`Content-Length` gives the
body length). This is why our server, when reading, does not check "one recv = one request",
but relies on the HTTP structure.

## E5.9 Errors and Robustness

Network code must expect errors – unlike local code:

- **Timeouts:** peer does not answer → the W5500 sets `Sn_IR.TIMEOUT`.
  Always give wait loops an abort counter (no infinite loop!).
- **Connection drop:** `Sn_SR` jumps to `CLOSE_WAIT`/`CLOSED` → clean up
  properly and reopen the socket.
- **Partial send:** `Sn_TX_FSR` (free TX space) can be smaller than the
  message → send in chunks and wait for `SEND_OK`.
- **Byte order:** port numbers and IPs in the protocol are big-endian;
  watch for that when assembling the registers (`wr16` writes the high byte first).

## E5.10 From Microcontroller to Linux Socket – the Same Path

The didactic punch line of this chapter: We have the same communication **twice**:

```mermaid
flowchart TB
    subgraph BM["Bare metal (W5500)"]
        B1["eth_mac + web_demo.c"] --> B2["Register = socket API<br/>polling, TCP in hardware"]
    end
    subgraph LX["Linux (custom RISC-V)"]
        L1["socket()/bind()/listen()/accept()"] --> L2["kernel TCP stack<br/>scheduler wakes recv()"]
    end
    B2 -. "same model" .-> L2
```

Below (bare metal) you see every register and every state; above (Linux) the
kernel takes the work off your hands, but the terms remain: socket, port, LISTEN,
ESTABLISHED, send/recv, close. Whoever has built both sides understands
network programming not as a recipe but from the ground up.

## E5.11 Summary

- A **socket** is a communication endpoint (protocol + IP + port); a
  connection is a four-tuple.
- The **BSD socket API** (`socket/bind/listen/accept/connect/send/recv/close`) is
  the standard – under Linux and as a model everywhere.
- The **W5500** maps this API into **registers**; our driver is thus a
  real, only hardware-near socket server or client.
- **TCP** is a byte stream (framing needed), **UDP** preserves message boundaries.
- Robust network code needs **timeouts, error handling, and correct
  byte order**.

With this the network trilogy is complete: E4 (how data travels), this chapter
(how you program for it), and the companion files `eth_mac.v`, `w5500_model.v`,
`web_demo.c`, `tb_web.v`, `sim_web.sh`.
