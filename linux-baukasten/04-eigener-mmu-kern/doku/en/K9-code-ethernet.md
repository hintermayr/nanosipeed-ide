# K9 – Ethernet & Web Server in Code (W5500)

The theory is in place: [E4](E4-ethernet-tcpip.md) explained the layers from the cable up to HTTP,
[E5](E5-socket-programmierung.md) the socket programming model. Now we walk through the
**real source code** – three files, line by line:

- `eth_mac.v` – the memory-mapped **SPI master** to the W5500 (hardware, Verilog),
- `web_demo.c` – the **HTTP web server driver** (firmware, C),
- `w5500_model.v` – the **behavioral model** of the W5500 for simulation (Verilog).

This chapter does *not* repeat how TCP or the SPI frame format work
(that is in E4/E5), but shows **how it looks in code** – including a
real trap that appeared during the build.

## K9.1 `eth_mac.v`: Three Registers, Nothing More

The SPI master is memory-mapped at base `0x02005000`. It gives the CPU exactly
three registers – the whole complexity of SPI hides behind them:

| Offset | Name | Write | Read |
|---|---|---|---|
| `0x00` | `DATA` | starts an 8-bit transfer of the byte `wdata[7:0]` | last received byte `rxb` |
| `0x04` | `CS` | bit0 = 1 → CS active (low); 0 → CS inactive (high) | – |
| `0x08` | `STAT` | – | bit0 = `busy` (transfer in progress) |

The module header names this interface and the SPI lines to the outside:

```verilog
module eth_mac #(parameter DIV = 4) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // SPI lines to the W5500
    output reg         eth_sck,
    output reg         eth_mosi,
    input  wire        eth_miso,
    output reg         eth_cs
);
    wire [7:0] off = addr[7:0];
```

💡 `DIV = 4` is a **parameter**: one SPI half-bit lasts `DIV` clock cycles, so the clock
can be adapted to the W5500 at instantiation time. `off` cuts out the
lower 8 address bits – the register selection needs nothing more.

The block diagram from the point of view of a single byte: the CPU writes to `eth_mac`, which
shifts it out as SPI bits to the W5500, which in turn serves the TCP/IP stack and the PHY
and ends up at the RJ45 jack:

```mermaid
flowchart LR
    CPU["RISC-V core<br/>wen/ren, addr, wdata/rdata"]
    EMAC["eth_mac.v<br/>DATA 0x00 / CS 0x04 / STAT 0x08<br/>SPI byte engine"]
    W["W5500<br/>TCP/IP + MAC + PHY"]
    RJ(("RJ45<br/>LAN"))
    CPU -- "Bus 0x02005000" --> EMAC
    EMAC -- "eth_sck / eth_mosi" --> W
    W -- "eth_miso" --> EMAC
    W -- "twisted pair" --> RJ
```

## K9.2 The SPI Byte Engine: Edges and Registers

The engine works in **SPI mode 0, MSB first**. Its registers are the heart of the
module:

```verilog
    reg  [7:0] shreg;     // shift register (TX out / RX in)
    reg  [3:0] bbit;      // remaining bits of this transfer
    reg [15:0] bdiv;      // clock divider counter (half-bit)
    reg        brun;      // engine running
    reg        bstart;    // start pulse (one clock)
    reg  [7:0] txbyte;    // byte to send
    reg  [7:0] rxb;       // last received byte
    reg        busy;      // for STAT
```

📐 `shreg` is a real shift register: it outputs the MSB onto `MOSI` and at the same time
takes in the `MISO` bit on the other side. After eight steps the
received byte sits complete in it – exactly the principle that makes SPI
a simultaneous send-and-receive in the first place.

## K9.3 How the CPU Controls CS and Shifts Bytes

The clocked block responds to reset, then to register accesses, then it drives
the engine. Reset brings all lines to the idle state (SCK low, MOSI high,
CS **high** = inactive):

```verilog
    always @(posedge clk) begin
        if (!resetn) begin
            eth_sck <= 1'b0; eth_mosi <= 1'b1; eth_cs <= 1'b1;
            brun <= 1'b0; busy <= 1'b0; bstart <= 1'b0;
        end else begin
            bstart <= 1'b0;
            // --- register accesses ---
            if (wen) begin
                case (off)
                8'h00: begin txbyte <= wdata[7:0]; bstart <= 1'b1; busy <= 1'b1; end
                8'h04: eth_cs <= ~wdata[0];          // bit0=1 -> CS active (low)
                default: ;
                endcase
            end
```

💡 Here the division of labor between CPU and hardware becomes visible: a write
to `DATA` (`0x00`) puts the byte into `txbyte`, sets the single-clock pulse `bstart`
and immediately pulls `busy` high. A write to `CS` (`0x04`) inverts bit0 – the
firmware thinks in "1 = active", but the line is active-low, hence the `~`.

The actual edge dance: `bstart` loads the byte, after which `brun` runs. The
divider `bdiv` counts a half-bit down; at 0 an edge is generated:

```verilog
            // --- byte engine ---
            if (bstart) begin
                shreg <= txbyte; eth_mosi <= txbyte[7];
                bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; eth_sck <= 1'b0; brun <= 1'b1;
            end else if (brun) begin
                if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
                else begin
                    bdiv <= DIV[15:0]-16'd1;
                    if (!eth_sck) begin
                        eth_sck <= 1'b1; shreg <= {shreg[6:0], eth_miso};  // rising edge: sample
                    end else begin
                        eth_sck <= 1'b0;
                        if (bbit == 4'd1) begin
                            brun <= 1'b0; rxb <= shreg; eth_mosi <= 1'b1; busy <= 1'b0;
                        end else begin
                            bbit <= bbit - 4'd1; eth_mosi <= shreg[7];
                        end
                    end
                end
            end
        end
    end
```

The two edges share the work cleanly (mode 0):

| Edge | Action |
|---|---|
| **rising** (`eth_sck` becomes 1) | sample MISO and shift it into `shreg`: `{shreg[6:0], eth_miso}` |
| **falling** (`eth_sck` becomes 0) | put the next MSB on MOSI (`shreg[7]`), count `bbit` down |

⚠️ The **last** bit is a special case: at `bbit == 1`, on the falling
edge nothing is shifted further; instead the transfer is ended (`brun<=0`), the
finished byte copied to `rxb`, MOSI put into the idle state and `busy`
cleared. If you decremented `bbit` here as usual, the engine would run a
half-bit too long.

The read-path mapping is purely combinational – `DATA` returns `rxb`, `STAT` the
`busy` flag:

```verilog
    always @(*) begin
        rdata = 32'd0;
        if (ren) begin
            case (off)
            8'h00: rdata = {24'd0, rxb};     // DATA: last received byte
            8'h08: rdata = {31'd0, busy};    // STAT: bit0 = busy
            default: rdata = 32'd0;
            endcase
        end
    end
```

That explains the whole SPI master: ~85 lines of Verilog, no third-party IP. The
CPU sets CS, shifts bytes through `DATA`, polls `STAT` – the rest is edge logic.

## K9.4 `web_demo.c`: The Two SPI Primitives

On the C side everything starts with two tiny functions that serve exactly the three
registers from K9.1:

```c
#define ETH 0x02005000u
#define ETH_DATA (*(volatile unsigned*)(ETH+0x00u))
#define ETH_CS   (*(volatile unsigned*)(ETH+0x04u))
#define ETH_STAT (*(volatile unsigned*)(ETH+0x08u))
static unsigned char spi(unsigned char b){ ETH_DATA=b; while(ETH_STAT&1u){} return (unsigned char)ETH_DATA; }
static void cs(int on){ ETH_CS = on?1u:0u; }
```

💡 `spi()` is the hinge between firmware and hardware: write the byte into `DATA`
(starts the engine, `busy` goes to 1), wait with `while(ETH_STAT&1u)`
until `busy` is 0 again, then read the simultaneously received byte from `DATA`.
One `spi()` call = one full 8-bit SPI exchange. `cs(1)` activates, `cs(0)`
deactivates chip select – matching the bit0 logic of the `CS` register.

## K9.5 The Frame Functions `wr()` / `rd()`

Every W5500 access is an SPI frame of **2 address bytes + 1 control byte + N
data bytes**, with CS staying active the whole time (E4.9). This is exactly what
`wr()` (write) and `rd()` (read) implement:

```c
/* control byte = (BSB<<3) | (RW<<2) | OM(=0, variable data length) */
static void wr(int bsb, unsigned a, const unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|(1<<2));
    for(unsigned i=0;i<n;i++) spi(buf[i]);
    cs(0);
}
static void rd(int bsb, unsigned a, unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|0);
    for(unsigned i=0;i<n;i++) buf[i]=spi(0xFF);
    cs(0);
}
```

The control byte is composed of three fields:

| Field | Bits | Value here | Meaning |
|---|---|---|---|
| BSB | `[7:3]` | `bsb<<3` | block select (which memory block) |
| RW | `[2]` | `1<<2` when writing, `0` when reading | read/write direction |
| OM | `[1:0]` | `0` | variable data length mode (the address auto-increments) |

💡 When reading, `spi(0xFF)` shifts out a **dummy byte**, merely to generate the eight clocks
– the payload byte comes back simultaneously over MISO. When writing,
the loop sends the real data bytes. Both are N-byte frames in **one**
CS window: thanks to OM=00 a single address at the start suffices, the W5500 counts up internally.

The four block-select values are named symbolically:

```c
#define BSB_COMMON 0   /* common register         */
#define BSB_S0_REG 1   /* socket-0 register       */
#define BSB_S0_TX  2   /* socket-0 TX buffer      */
#define BSB_S0_RX  3   /* socket-0 RX buffer      */
```

## K9.6 Convenient Accessors: `wr8` / `rd8` / `wr16` / `rd16`

On top of `wr`/`rd` sit four convenience helpers that serve typical 1- and 2-byte
registers:

```c
static void wr8(int bsb, unsigned a, unsigned char v){ wr(bsb,a,&v,1); }
static unsigned char rd8(int bsb, unsigned a){ unsigned char v; rd(bsb,a,&v,1); return v; }
static unsigned rd16(int bsb, unsigned a){ unsigned char b[2]; rd(bsb,a,b,2); return (b[0]<<8)|b[1]; }
static void wr16(int bsb, unsigned a, unsigned v){ unsigned char b[2]={(unsigned char)(v>>8),(unsigned char)v}; wr(bsb,a,b,2); }
```

⚠️ `rd16`/`wr16` transfer the **high byte first** (`b[0]<<8`, `v>>8`) – that is the
big-endian order in which the W5500 expects its 16-bit registers (port, pointers). It is the same network byte order as with `htons()` (E5.9); if you
swap high/low here, you get e.g. port `80` as port `20480`.

The relevant register offsets are given as `#define`s in the code – exclusively real
W5500 addresses:

```c
/* common registers */
#define VERSIONR 0x0039u        /* reports a fixed 0x04            */
#define GAR  0x0001u            /* gateway address                 */
#define SUBR 0x0005u            /* subnet mask                     */
#define SHAR 0x0009u            /* own MAC address                 */
#define SIPR 0x000Fu            /* own IP address                  */
/* socket-0 registers */
#define Sn_MR 0x0000u           /* mode (0x01 = TCP)               */
#define Sn_CR 0x0001u           /* command                         */
#define Sn_SR 0x0003u           /* status                          */
#define Sn_PORT 0x0004u         /* listening/source port           */
#define Sn_RX_RSR 0x0026u       /* number of received bytes        */
#define Sn_RX_RD  0x0028u       /* RX read pointer                 */
#define Sn_TX_WR  0x0024u       /* TX write pointer                */
```

## K9.7 The Server Flow in `main()`

`main()` is the complete web server: check the chip, configure the network, open the socket,
listen, wait for a connection, read the request, send the response, close.
As a state machine – read directly off the code steps:

```mermaid
stateDiagram-v2
    [*] --> Pruefen
    Pruefen --> Konfig: rd8(VERSIONR)==0x04
    Pruefen --> Fehler: otherwise '$' + endless loop
    Konfig --> Oeffnen: SHAR/GAR/SUBR/SIPR written
    Oeffnen --> Lauschen: Sn_MR=TCP, Sn_PORT=80, Sn_CR=OPEN -> Sn_SR==INIT
    Lauschen --> Warten: Sn_CR=LISTEN -> Sn_SR==LISTEN
    Warten --> Lesen: Sn_SR==ESTABLISHED
    Lesen --> Senden: RX_RSR bytes read, Sn_CR=RECV
    Senden --> Schliessen: build_response into TX, Sn_TX_WR+=n, Sn_CR=SEND
    Schliessen --> [*]: Sn_CR=DISCON, '$'
```

Step 1 – **detect the chip**. `VERSIONR` reports a fixed `0x04` on a real W5500;
if that is not the case, the wiring is wrong:

```c
unsigned char ver = rd8(BSB_COMMON, VERSIONR);
ps("W5500 VERSIONR = 0x"); pd(ver); pc('\n');
if (ver != 0x04){ ps("W5500 nicht erkannt!\n"); pc('$'); for(;;){} }
```

Step 2 – **configure the network**. Four block writes set MAC, gateway,
mask and own IP. That this works with the same `wr()` as everything else shows the
elegance of the variable-length mode (6 and 4 bytes in one frame, respectively):

```c
{ unsigned char mac[6]={0x00,0x08,0xDC,0x01,0x02,0x03}; wr(BSB_COMMON, SHAR, mac, 6); }
{ unsigned char gw[4] ={192,168,1,1};   wr(BSB_COMMON, GAR,  gw, 4); }
{ unsigned char sn[4] ={255,255,255,0}; wr(BSB_COMMON, SUBR, sn, 4); }
{ unsigned char ip[4] ={192,168,1,50};  wr(BSB_COMMON, SIPR, ip, 4); }
```

Step 3 – **open the socket and listen**. Here the TCP states from
E5.4 appear as polling loops:

```c
wr8 (BSB_S0_REG, Sn_MR, 0x01);        /* TCP */
wr16(BSB_S0_REG, Sn_PORT, 80);
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);
while (rd8(BSB_S0_REG, Sn_SR) != SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, CR_LISTEN);
while (rd8(BSB_S0_REG, Sn_SR) != SR_LISTEN){}
ps("Socket 0 lauscht auf Port 80 ... warte auf Verbindung.\n");

/* wait for a connection */
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}
ps("Verbindung hergestellt!\n");
```

💡 `Sn_CR = OPEN` is the `socket()`+`bind()`, `LISTEN` the `listen()`, and the
polling for `SR_ESTAB` (`0x17`) is the `accept()` from E5.3 – except that here no
kernel blocks, but the CPU busy-waits. The status constants are again
the real W5500 codes: `SR_INIT=0x13`, `SR_LISTEN=0x14`, `SR_ESTAB=0x17`.

## K9.8 Buffer-Pointer Arithmetic – the Classic Trap

Now comes the part where most W5500 drivers fail first (E4.11,
E5.9). When **receiving**, you ask how many bytes are there (`Sn_RX_RSR`), read from
the current read pointer (`Sn_RX_RD`), advance it by the length read,
and acknowledge with `RECV`:

```c
unsigned rsr = rd16(BSB_S0_REG, Sn_RX_RSR);
if (rsr){
    if (rsr > sizeof(reqbuf)) rsr = sizeof(reqbuf);
    unsigned rd_ptr = rd16(BSB_S0_REG, Sn_RX_RD);
    rd(BSB_S0_RX, rd_ptr, reqbuf, rsr);           /* read from the RX buffer block */
    wr16(BSB_S0_REG, Sn_RX_RD, rd_ptr + rsr);     /* advance the read pointer      */
    wr8 (BSB_S0_REG, Sn_CR, CR_RECV);             /* acknowledge to the W5500      */
    ps("--- HTTP-Anfrage ("); pd(rsr); ps(" Byte) ---\n");
    for (unsigned i=0;i<rsr;i++) pc(reqbuf[i]);
    ps("--- Ende Anfrage ---\n");
}
```

When **sending** it is a mirror image: read the write pointer `Sn_TX_WR`, write the data starting
there into the TX buffer block, advance the pointer by the length, trigger `SEND`:

```c
unsigned n = build_response();
unsigned tx_wr = rd16(BSB_S0_REG, Sn_TX_WR);
wr(BSB_S0_TX, tx_wr, resp, n);                    /* into the TX buffer block   */
wr16(BSB_S0_REG, Sn_TX_WR, tx_wr + n);            /* advance the write pointer  */
wr8 (BSB_S0_REG, Sn_CR, CR_SEND);
```

⚠️ **The trap:** **three** things are needed, not one. (1) The data into the
right block (`BSB_S0_TX` or `BSB_S0_RX`, *not* into the socket registers!).
(2) Advance the pointer (`Sn_TX_WR` / `Sn_RX_RD`) by the length – if you forget
that, the W5500 transmits nothing, or reads the same bytes again endlessly.
(3) The command (`SEND` / `RECV`) that tells the W5500 "execute now". If you leave out any one
of them, you get a connection that stands but stays mute. Note also
the length limit `if (rsr > sizeof(reqbuf)) rsr = sizeof(reqbuf);` – an
overflow of `reqbuf[600]` would otherwise trash neighboring memory.

Final step – **close**:

```c
wr8 (BSB_S0_REG, Sn_CR, CR_DISCON);
ps("Verbindung geschlossen. FERTIG.\n");
pc('$');
```

## K9.9 `build_response()`: HTTP with a Correct Content-Length

The HTTP response is assembled byte by byte. The key point is the **self-computed**
`Content-Length` – it must match the body length exactly, otherwise the
browser waits for missing bytes or truncates:

```c
unsigned char resp[768];
static unsigned build_response(void){
    unsigned n=0; const char*p;
    unsigned blen=0; while(BODY[blen]) blen++;        /* count body length       */
    p="HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: ";
    while(*p) resp[n++]=*p++;                         /* status line + headers   */
    { char b[10]; int c=0; unsigned v=blen; if(!v) b[c++]='0';
      while(v){b[c++]='0'+v%10u; v/=10u;} while(c) resp[n++]=b[--c]; }  /* blen as decimal */
    resp[n++]='\r'; resp[n++]='\n'; resp[n++]='\r'; resp[n++]='\n';     /* blank line */
    for(unsigned i=0;i<blen;i++) resp[n++]=BODY[i];   /* append body             */
    return n;                                         /* total length for SEND   */
}
```

💡 `blen` is first determined by counting the null-terminated `BODY[]` constant,
then written into the header as a decimal number (we already know the little
digit-reversing idiom from `pd()`). The four bytes
`\r\n\r\n` are the **blank line** that separates headers and body (E4.8). The
return value `n` is the exact total length that `main()` passes on to `Sn_TX_WR`
– which is why the byte count in the test run comes out right (301 bytes, K9.13).

## K9.10 `w5500_model.v`: Decoding the SPI Frame Protocol

Without a real module we test against a **behavioral model**. It must understand the
SPI frame format as a mirror image of the firmware. First the memory and
the initial values:

```verilog
    reg [7:0] creg [0:63];     // common registers (0x00..0x3F)
    reg [7:0] s0reg[0:63];     // socket-0 registers
    reg [7:0] txmem[0:2047];   // TX buffer socket 0
    reg [7:0] rxmem[0:2047];   // RX buffer socket 0
    ...
    creg[8'h39] = 8'h04;                 // VERSIONR: W5500 reports 0x04
    s0reg[8'h03] = SR_CLOSED;            // Sn_SR
    s0reg[8'h20] = 8'h08; s0reg[8'h21]=8'h00; // Sn_TX_FSR = 2048 free
```

💡 `creg[0x39]=0x04` is the value the firmware reads in K9.7 as its detection test.
In `rxmem[]` sits a hard-embedded HTTP request
`"GET / HTTP/1.1\r\nHost: w5500\r\n\r\n"` (31 bytes, `REQLEN=31`), which the server
later fetches from the RX buffer.

The frame decoder runs over a byte index `fb` (frame byte). The SPI engine
calls `byte_done()` on every complete byte, and that is where the actual
protocol logic lives:

```verilog
    reg [2:0]  fb=0;            // 0,1=address, 2=control, >=3 data
    reg [15:0] fraddr=0;        // running address (auto-increment)
    reg [4:0]  bsb=0;           // block select
    reg        rw=0;            // 1=write
```

```verilog
    task byte_done(input [7:0] rb); begin
        out_sh <= 8'hFF;
        case (fb)
        3'd0: begin fraddr[15:8] <= rb; fb<=3'd1; end     // 1st address byte (high)
        3'd1: begin fraddr[7:0]  <= rb; fb<=3'd2; end     // 2nd address byte (low)
        3'd2: begin                                       // control byte
            bsb <= rb[7:3]; rw <= rb[2]; fb<=3'd3;
            if (!rb[2]) begin
                out_sh <= rd_mem(rb[7:3], fraddr);        // read: preload first data byte
                if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
            end
        end
        default: begin                                    // data phase
            if (rw) begin                                 // write
                case (bsb)
                5'h00: creg[fraddr[5:0]]  <= rb;
                5'h01: begin s0reg[fraddr[5:0]] <= rb;
                             if (fraddr[5:0]==6'h01) cmd_req <= rb; end  // Sn_CR written
                5'h02: txmem[fraddr[10:0]] <= rb;
                5'h03: rxmem[fraddr[10:0]] <= rb;
                default: ;
                endcase
                fraddr <= fraddr + 16'd1;
            end else begin                                // read: preload next byte
                out_sh <= rd_mem(bsb, fraddr + 16'd1);
                fraddr <= fraddr + 16'd1;
            end
        end
        endcase
    end endtask
```

📐 You see the three frame phases from K9.5 again, only from the receiver's point of view:
`fb=0,1` collect the address in `fraddr`, `fb=2` splits the control byte into `bsb`
(`rb[7:3]`) and `rw` (`rb[2]`), from `fb=3` on comes the data phase. The
**auto-increment** is the `fraddr <= fraddr + 1` in every data phase – with it
the model mirrors the variable-length mode. On a write to
`Sn_CR` (socket-register offset `0x01`) the model stores the command in
`cmd_req`, which the FSM then executes.

## K9.11 The Socket FSM: OPEN → LISTEN → ESTABLISHED → SEND

Independently of the SPI clock, a small state machine runs that carries out the commands
and establishes the simulated connection:

```verilog
    if (cmd_req != 8'h00) begin
        case (cmd_req)
        CR_OPEN:   s0reg[8'h03] <= SR_INIT;
        CR_LISTEN: s0reg[8'h03] <= SR_LISTEN;   // connection only once the host has read LISTEN
        CR_RECV:   begin s0reg[8'h26]<=8'h00; s0reg[8'h27]<=8'h00; end  // RX_RSR=0
        CR_DISCON, CR_CLOSE: begin s0reg[8'h03] <= SR_CLOSED; connected<=0; connecting<=0; end
        CR_SEND:   send_capture;
        default: ;
        endcase
        s0reg[8'h01] <= 8'h00;   // clear Sn_CR after execution
        cmd_req <= 8'h00;
    end
```

💡 Each command sets the status `Sn_SR` as the real chip would: `OPEN` →
`INIT`, `LISTEN` → `LISTEN`, `DISCON`/`CLOSE` → `CLOSED`. `RECV` sets `Sn_RX_RSR`
to 0 (data collected), `SEND` calls `send_capture`. Afterwards `Sn_CR` is
zeroed – this too is real W5500 behavior (the command register clears
itself).

The `SEND` capture prints what the firmware wrote into the TX buffer –
exactly between the read and write pointers:

```verilog
    task send_capture; reg [15:0] wr, rd; integer i; begin
        rd = {s0reg[8'h22], s0reg[8'h23]};        // Sn_TX_RD
        wr = {s0reg[8'h24], s0reg[8'h25]};        // Sn_TX_WR
        $write("\n[W5500 TX %0d Byte]\n", wr - rd);
        for (i=rd; i<wr; i=i+1) $write("%c", txmem[i[10:0]]);
        $write("\n[/W5500 TX]\n");
        s0reg[8'h22] <= s0reg[8'h24]; s0reg[8'h23] <= s0reg[8'h25]; // TX_RD = TX_WR
    end endtask
```

The pointer arithmetic from K9.8 closes here: the server has increased `Sn_TX_WR` by `n`;
the model reads exactly `wr - rd` bytes from `txmem` and prints them as text
(this is how the HTTP response appears on the simulation console). At the end `TX_RD` is moved up to
`TX_WR` – the buffer counts as emptied.

## K9.12 ⚠️ The Lesson: Wait Loops on Transient States

On the first build a subtle bug appeared that is worth telling
honestly. The naive first version of the model switched **immediately** after `CR_LISTEN`
to `ESTABLISHED`. But the firmware has two separate wait loops:

```c
while (rd8(BSB_S0_REG, Sn_SR) != SR_LISTEN){}   /* (A) wait for LISTEN     */
...
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}    /* (B) wait for connection */
```

A single `rd8` takes around **256 clock cycles** via the SPI engine. If the status
jumped directly from `LISTEN` to `ESTAB` between (A) and (B), loop (A) could **miss**
the `LISTEN` state entirely and hang forever – it only saw
`ESTAB`, but never the expected `LISTEN`.

```mermaid
sequenceDiagram
    participant FW as Firmware (polls Sn_SR)
    participant M as w5500_model
    Note over M: Fix: connection only after LISTEN has been read
    FW->>M: Sn_CR = LISTEN
    M-->>M: Sn_SR = LISTEN
    FW->>M: rd8(Sn_SR) == LISTEN  -> arm_connect
    Note over M: now start counter conn_cnt
    M-->>M: after ~40 clocks: Sn_SR = ESTABLISHED
    FW->>M: rd8(Sn_SR) == ESTAB   -> continue
```

The fix is in the decoding (K9.10): only **once the host has read `Sn_SR` in the
LISTEN state** is the connection "armed":

```verilog
// in byte_done, control-byte phase, when reading:
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
```

```verilog
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
if (connecting && !connected) begin
    if (conn_cnt < 40) conn_cnt <= conn_cnt + 1;
    else begin
        connected<=1; connecting<=0;
        s0reg[8'h03] <= SR_ESTAB;                            // connection established
        s0reg[8'h26] <= 8'h00; s0reg[8'h27] <= REQLEN[7:0];  // Sn_RX_RSR = REQLEN
        s0reg[8'h28] <= 8'h00; s0reg[8'h29] <= 8'h00;        // Sn_RX_RD = 0
        s0reg[8'h2A] <= 8'h00; s0reg[8'h2B] <= REQLEN[7:0];  // Sn_RX_WR
    end
end
```

The condition checks specifically: block 1 (socket registers), address `0x0003` (`Sn_SR`),
status currently `LISTEN`. If that applies, `arm_connect` sets the delay FSM
in motion; after ~40 clocks `Sn_SR` jumps to `ESTABLISHED` and `Sn_RX_RSR` to `REQLEN`
(the 31 bytes of the embedded request).

💡 **Lesson:** A connection is an **external** event – it must not occur
earlier than the server can even perceive it. More generally:
wait loops that check for a **transient** intermediate state (`== LISTEN`)
are risky if the state moves on faster than a read cycle takes.
More robust is "**target reached or already past it**" (e.g. `>= LISTEN`) plus an
abort counter against endless loops (E5.9). The fix chosen here additionally makes the model
more *realistic*, because it ties the connection to a real host action.

## K9.13 Verified in Simulation

The test run `sim_web.sh` ties `eth_mac.v`, `w5500_model.v` and `web_demo` as
firmware together and runs through the whole server:

```
W5500 VERSIONR = 0x4
Socket 0 lauscht auf Port 80 ... warte auf Verbindung.
Verbindung hergestellt!
--- HTTP-Anfrage (31 Byte) ---  GET / HTTP/1.1  Host: w5500
[W5500 TX 301 Byte]
HTTP/1.1 200 OK ... <html>...Hallo vom eigenen RISC-V!...</html>
HTTP-Antwort gesendet (301 Byte).  Verbindung geschlossen. FERTIG.
```

That proves the whole chain: `VERSIONR == 0x04` (chip detected), socket
in `LISTEN`, simulated connection (`ESTABLISHED`), the **GET request read**
(31 bytes), the HTTP response sent (**301 bytes**, Content-Length matches) and the
connection closed cleanly.

## K9.14 Summary

- `eth_mac.v`: a lean **SPI master** with three registers (`DATA`/`CS`/`STAT`);
  the byte engine samples MISO on the rising edge, drives MOSI on the falling
  edge.
- `web_demo.c`: `wr()`/`rd()` implement the **frame format** (2 address bytes +
  control byte `BSB<<3|RW<<2|OM` + data); `main()` is a complete
  HTTP server by polling the socket states.
- **Buffer pointers** (`Sn_TX_WR`/`Sn_RX_RSR`/`Sn_RX_RD`) are the most common
  source of errors – data into the right block, advance the pointer, trigger the command.
- `w5500_model.v`: decodes the same frames in reverse and establishes a simulated
  connection; the `arm_connect` solution shows why you should not busy-wait on transient
  states.
- Everything **verified** in simulation (`sim_web.sh`): HTTP 200, 301 bytes sent.

---

*Theory for this: [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md) and
[E5 – Socket Programming](E5-socket-programmierung.md). Back to the
[table of contents](00-index.md).*
