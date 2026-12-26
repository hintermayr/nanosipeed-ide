# K11 – The UART interface in code (transmitter, receiver, RX FIFO)

Without a serial interface our RISC-V would be a mute computer: no
boot banner, no shell, no `printf`. The UART is the narrowest conceivable
window to the outside – two lines, one out (`TXD`), one in (`RXD`) – and
yet it carries the complete console from the SBI firmware to the MicroPython REPL
([K10](K10-code-micropython.md)). This chapter shows the three real building blocks:
the transmitter `uart_tx.v`, the receiver `uart_rx.v` and the **RX FIFO**, which sits in the
SoC top (`soc_linux_top32.v`) between the receiver and the CPU. Every shown
line stands exactly like this in the repository.

## K11.1 UART basics in three sentences

UART stands for *Universal Asynchronous Receiver/Transmitter*. **Asynchronous** means:
**no clock** runs along on the line – unlike SPI or I²C. The transmitter and
receiver must have agreed beforehand on the same **baud rate** (bits per second)
and then each count off the bit times for themselves. A byte is transmitted as a **frame**
in the **8N1** format:

```
Ruhe   Start   D0 D1 D2 D3 D4 D5 D6 D7   Stop   Ruhe
 1       0     <-- 8 Datenbits, LSB zuerst -->  1    1
        \___/ fallende Flanke = Startsignal
```

- The line idles at **high** (`1`).
- A **start bit** (`0`) announces a byte – the falling edge is the
  timing signal to which the receiver synchronizes.
- There follow **8 data bits**, the least significant first (LSB-first).
- A **stop bit** (`1`) closes the frame; afterwards the next start bit may
  immediately follow.

The "N" in 8N1 stands for *no parity* – we transmit no check bit. How long a
bit stays on the line is determined by the **baud rate divisor** `DIVISOR`: it says
how many system clocks a bit lasts. In our SoC it holds that

```
DIVISOR = Systemtakt / Baudrate = 27 MHz / 115200 ≈ 234,4 → 234
```

The parameter is called `DIVISOR` or `UART_DIV` everywhere in the code and is set to **234**
– exactly the value from the comment in `soc_core_board.v`:
"`UART_DIV = 234, // 27 MHz / 115200`". With this the console runs at the usual
**115200 8N1**.

## K11.2 The transmitter: module header of `uart_tx.v`

```verilog
// uart_tx – einfacher UART-Sender (8N1). Eigenständige Datei für SoC-Designs,
// die kein pic16.v/soc.v mit eingebautem Sender verwenden.
`default_nettype none

module uart_tx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);
```

The interface is tiny: a clock `clk`, a start pulse `start`, the byte to be
sent `data`, the serial output line `tx` and a `busy` flag. The
handoff works like with a printer: you place `data`, pulse `start` –
and as long as `busy` is high, the output runs. `DIVISOR` is settable
via parameter, default 234.

## K11.3 The frame in the register

```verilog
    reg [31:0] clkcnt = 0;
    reg [3:0]  bitidx = 0;
    reg [9:0]  frame = 10'h3FF;
    reg        sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;
```

The whole trick of the transmitter sits in the 10-bit register `frame`: it holds the
**complete frame** – start bit, 8 data bits, stop bit – as a finished bit pattern.
`bitidx` points to the currently output bit, `clkcnt` counts the clocks within
a bit, and `sending` is at the same time the `busy` signal. In the idle state (`initial
tx = 1'b1`) the line is at high.

## K11.4 The transmit state machine

```verilog
    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin frame <= {1'b1, data, 1'b0}; bitidx <= 0; clkcnt <= 0; sending <= 1'b1; end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0; else bitidx <= bitidx + 4'd1;
            end else clkcnt <= clkcnt + 1;
        end
    end
endmodule
```

Here everything essential happens. In the idle state (`!sending`) the transmitter holds the
line high and waits for `start`. When the pulse comes, the frame is **assembled**:

```verilog
frame <= {1'b1, data, 1'b0};
//        ^Stop  ^8 Bit ^Start
```

Verilog's `{...}` is concatenation; `bitidx` runs from `0` (rightmost bit =
**start bit** `0`) over the data bits up to `9` (**stop bit** `1`). Because `frame[0]`
is the start bit and `data` sits LSB-first in the middle part, the
correct order automatically comes onto the line – without a single case distinction.

Per bit `clkcnt` counts to `DIVISOR - 1` (i.e. 234 clocks = one bit time),
then switches to the next bit (`bitidx + 1`). After bit 9 (the stop bit) `sending` falls
back to `0` → `busy` becomes free, the next byte may come. Read as a
state machine:

```mermaid
stateDiagram-v2
    [*] --> RUHE
    RUHE --> RUHE: !start / tx=1
    RUHE --> SENDEN: start / frame={1,data,0}, bitidx=0
    SENDEN --> SENDEN: clkcnt<DIVISOR-1 / clkcnt++
    SENDEN --> NAECHSTES_BIT: clkcnt==DIVISOR-1 & bitidx<9
    NAECHSTES_BIT --> SENDEN: bitidx++
    SENDEN --> RUHE: clkcnt==DIVISOR-1 & bitidx==9 / sending=0
    note right of SENDEN
        tx <= frame[bitidx]
        bitidx 0..9:
        Start, D0..D7, Stop
    end note
```

Strictly speaking the code knows only two flags (`sending` yes/no); the picture makes
the two logical phases "output bit" and "advance" visible.

## K11.5 The receiver: module header of `uart_rx.v`

On receive the matter is trickier: **no clock runs along**, the receiver
must hit the bit centers itself. The header:

```verilog
// uart_rx – einfacher UART-Empfänger (8N1) für die NanoSipeed IDE
// Ruhepegel high. Startbit = fallende Flanke, Abtastung jeweils in der Bitmitte,
// 8 Datenbits LSB-first, ein Stoppbit. 'ready' pulst 1 Takt, wenn ein Byte da ist.
`default_nettype none

module uart_rx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        ready
);
    localparam IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;
    reg [1:0]  st = IDLE;
    reg [31:0] cnt = 0;
    reg [2:0]  bi = 0;
    reg        rx1 = 1'b1, rx2 = 1'b1;   // Synchronisierer
```

Four states (`IDLE`, `START`, `DATA`, `STOP`), a clock counter `cnt`, a
bit counter `bi` – and two flip-flops `rx1`/`rx2`. The latter are the
**metastability synchronizer**: the input signal `rx` is asynchronous to the
system clock; if one used it directly, a flip-flop could "jitter" between 0 and 1.
Two cascaded registers give the signal time to
settle – that is why the FSM works only with the stable `rx2`.

## K11.6 Start bit detection and center sampling

```verilog
    always @(posedge clk) begin
        rx1 <= rx; rx2 <= rx1;            // zwei Flipflops gegen Metastabilität
        ready <= 1'b0;
        case (st)
        IDLE:
            if (rx2 == 1'b0) begin st <= START; cnt <= 0; end   // Startbit erkannt
        START:
            if (cnt == (DIVISOR / 2) - 1) begin                  // Mitte des Startbits
                cnt <= 0;
                if (rx2 == 1'b0) begin st <= DATA; bi <= 0; end  // gültiger Start
                else st <= IDLE;                                 // Störimpuls
            end else cnt <= cnt + 1;
```

This is the heart of the receive. In `IDLE` the FSM waits for the **falling edge**:
as soon as `rx2` goes to `0`, a start bit is announced → switch to `START`.

Now comes the decisive trick: instead of immediately sampling further, the
receiver counts only **half a bit time** (`DIVISOR / 2`) and then checks again. This
shifts the sampling point exactly into the **center** of the bit – there, where the
signal is most stable, far away from the edges. If `rx2` is still `0` there,
it was a real start; if it is `1`, it was only a **glitch** and the FSM
returns to `IDLE`. This "first half, then whole bit times" principle
is the heart of every oversampling-free UART receiver: the divisor `DIVISOR` is
at the same time the oversampling grid.

## K11.7 Shifting in the data bits and finishing the byte

```verilog
        DATA:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0;
                data <= {rx2, data[7:1]};                        // LSB-first einschieben
                if (bi == 3'd7) st <= STOP; else bi <= bi + 3'd1;
            end else cnt <= cnt + 1;
        STOP:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0; st <= IDLE;
                if (rx2 == 1'b1) ready <= 1'b1;                  // Stoppbit ok -> Byte gültig
            end else cnt <= cnt + 1;
        endcase
    end
endmodule
```

From now on the FSM counts **full** bit times (`DIVISOR - 1`) – after the half
bit time in the start state every further sampling point lands cleanly back in the
bit center again. At every bit `rx2` is **shifted in from the top**:

```verilog
data <= {rx2, data[7:1]};
```

Because the UART sends LSB-first and the new bit moves into the shift register from the
left, after 8 bits the complete byte stands the right way around in `data`. `bi` counts
the data bits (0…7); at 7 it goes to `STOP`.

In the stop bit the receiver checks once more: only if `rx2 == 1` (i.e. the line
has correctly returned to the idle level) does the byte count as valid and
`ready` pulses for **exactly one clock**. This one-clock pulse is the signal for the
SoC: "now a fresh byte is at `data` – fetch it!" As a state machine:

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> START: rx2==0, falling edge
    START --> DATA: after DIVISOR/2, rx2 still 0
    START --> IDLE: after DIVISOR/2, rx2==1 glitch
    DATA --> DATA: shift in bit, bi less than 7
    DATA --> STOP: bi==7, 8 bits complete
    STOP --> IDLE: stop bit, rx2==1, ready pulse
    note right of START
        Half bit time = jump
        to the bit center
    end note
```

## K11.8 Why a FIFO is a must – a real pitfall

The receiver delivers only **a single clock** `ready` per byte. If at
this instant the CPU does not fetch the byte, it is **gone**. In theory the CPU
reads fast enough. In practice we stumbled over a real pitfall:

> ⚠️ **The echo pitfall.** An interactive console (the MicroPython REPL,
> [K10](K10-code-micropython.md)) does an **echo**: every received character
> is immediately sent back so that the user sees their input. The
> sending back runs over the same UART transmitter and takes a **whole frame**
> (10 bit times ≈ 87 µs at 115200 baud). If the user types – or pastes a
> block of text – while the CPU is still busy with the echo of the previous character,
> the receiver overwrites `data` with the next byte before
> anyone has fetched it. Result: **character loss**, the REPL swallows
> input, pastes arrive mangled.

The solution is an **RX FIFO** directly in hardware: a small buffer memory that
accepts incoming bytes and stores them temporarily until the CPU has time. The
receive is thereby **decoupled** from the CPU read – exactly as the comment
in the SoC top notes: "*16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo
blockiert sonst RX)*".

## K11.9 The 16-deep ring buffer in the SoC top

The FIFO stands in `soc_linux_top32.v`, right next to the UART instances:

```verilog
    // UART
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_txd), .busy(utx_busy));
    wire [7:0] urx_byte; wire urx_ready;
    uart_rx #(.DIVISOR(UART_DIV)) u_rx (.clk(clk), .rx(uart_rxd), .data(urx_byte), .ready(urx_ready));
    // 16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo blockiert sonst RX)
    reg [7:0] rxfifo[0:15];
    reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
    wire rx_has  = (rxcount != 5'd0);
    wire rx_full = (rxcount == 5'd16);
```

A FIFO is a **ring buffer**: an array `rxfifo[0:15]` (16 bytes) with two
pointers. `rxw` is the **write pointer** (where the next incoming byte goes),
`rxr` the **read pointer** (where the CPU fetches the next byte). Both are 4 bits
wide, so run from 0…15 and **wrap by themselves** back to 0 – hence "ring".
`rxcount` (5 bits, so that the 16 also fits) counts how many bytes are currently in the buffer.
From it two status lines are derived:

- `rx_has` = "buffer **not empty**" → there is a byte to read.
- `rx_full` = "buffer **full to the brim** (16 bytes)" → no more space.

```mermaid
stateDiagram-v2
    direction LR
    state "rxfifo 0..15 ring buffer" as Ring {
        z0 --> z1
        z1 --> z2
        z2 --> z3
        z3 --> z4
        z4 --> z5
        z5 --> zf
        zf --> z0
        z1: Index1 occupied
        z2: Index2 occupied
        z3: Index3 occupied
        z4: Index4, rxw write slot
        z5: Index5
        zf: Index15
    }
    note right of Ring
        rxr points to Index1, which the CPU reads.
        rxw minus rxr = rxcount occupied bytes.
        Both pointers wrap from 15 to 0.
    end note
```

## K11.10 Filling and emptying – even simultaneously

The actual FIFO logic is astonishingly compact:

```verilog
    wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
    always @(posedge clk) begin
        sc_ready <= 1'b0; utx_start <= 1'b0;
        if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; end
        else begin
            // FIFO befüllen (ankommendes Byte) und leeren (CPU-Lesen) – ggf. gleichzeitig
            if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
            if (do_pop) rxr <= rxr + 4'd1;
            rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
            ...
```

Three things happen here per clock, and that **independently of each other**:

1. **Push:** if `urx_ready` pulses (a new byte from the receiver) *and* the buffer
   is not full, then `urx_byte` is written to the position `rxfifo[rxw]` and the
   write pointer `rxw` advanced by one. If the buffer is full (`rx_full`),
   the byte is discarded – better a lost character on overflow than a
   stalled bus.
2. **Pop:** `do_pop` is the signal "the CPU is currently reading the UART RX register and
   something is in the buffer" (`is_urx && rx_has`). Then the read pointer `rxr`
   advances by one – the byte counts as fetched.
3. **Counter maintenance:** `rxcount` is updated in **one** line: plus 1 for
   a push, minus 1 for a pop. Because both can occur in the same clock
   (a byte comes in while the CPU reads one out), both terms are
   computed together – so the counter stays correct even with simultaneous push and pop.
   It is exactly this simultaneity that is the reason why the FIFO solves the
   echo problem.

The read itself always delivers the **head** of the buffer:

```verilog
                    else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};   // Kopf des FIFO
```

The CPU therefore gets `rxfifo[rxr]` back as the lower byte of a 32-bit word,
while the same read access advances the pointer via `do_pop`.

## K11.11 The memory map of the UART

The CPU addresses the UART via three memory-mapped registers. The addresses stand
as decoder constants in the SoC top:

```verilog
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);
```

From this follows the following assignment:

| Address        | Name     | Access | Meaning |
|----------------|----------|---------|-----------|
| `0x0200_0008`  | UART_TX  | write | byte in `mem_wdata[7:0]` → starts the transmitter (`utx_byte`, `utx_start`) |
| `0x0200_000C`  | UART_STAT| read   | status word: **bit 0 = `utx_busy`** (transmitter busy), **bit 1 = `rx_has`** (FIFO has a byte) |
| `0x0200_0014`  | UART_RX  | read   | head of the RX FIFO (`rxfifo[rxr]`); the read removes the byte (pop) |

The status word arises in exactly one line:

```verilog
    else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
```

A driver therefore sends a character by polling before the write to `UART_TX`
until bit 0 of `UART_STAT` is free; and it receives by checking bit 1
and, if `rx_has` is set, reading from `UART_RX`. The write path of the transmitter is
likewise terse:

```verilog
                    if (is_utx) begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
```

Additionally `rx_has` feeds the **interrupt controller**: in the PLIC connection it appears
as a source (`.src({6'b0, rx_has})`), so that incoming characters can also be processed
by interrupt instead of by polling.

## K11.12 Verified

All three building blocks are **proven** in simulation:

- **Transmitter:** the boot banner is output in the simulation bit by bit over the real
  `uart_txd` pin and decoded by the testbench monitor as a correct 8N1
  stream – the frame structure `{Stop, data, Start}` is correct on the line.
- **Receiver + FIFO:** input into the console lands cleanly in the ring buffer; even
  while the transmitter outputs an echo, no character is lost any more – the
  echo pitfall from K11.8 is thereby closed.
- **Regression:** the SoC Linux run stays **11/11** green with the FIFO; the
  UART console carries the banner, SBI output and REPL input without data loss.

## K11.13 Summary

- The **UART** transmits bytes asynchronously as an 8N1 frame; the **baud rate divisor**
  `DIVISOR = 234` sets the 115200 baud at 27 MHz.
- `uart_tx.v` builds the frame `{1'b1, data, 1'b0}` into a 10-bit register and
  shifts it out bit by bit with `busy` as the status.
- `uart_rx.v` detects the start bit at the falling edge, jumps via half a
  bit time into the **bit center**, shifts 8 bits LSB-first into `data` and pulses
  `ready` for one clock – secured by a two-flip-flop synchronizer.
- The **RX FIFO** (`rxfifo[0:15]`, `rxw`/`rxr`/`rxcount`) decouples the receive
  from the CPU read and solves the **echo pitfall** – the reason why an interactive
  REPL runs without loss at all.
- Three registers (`UART_TX 0x0200_0008`, `UART_STAT 0x0200_000C`,
  `UART_RX 0x0200_0014`) represent the whole interface to the CPU.

---

How these UART signals are hooked into the bus fabric of the whole SoC – alongside
CLINT, PLIC, BRAM and SDRAM – is shown in [Chapter 14 – The SoC top and the bus fabric](14-soc-top.md);
the bit-accurate timing computation of divisor, bit center and frame duration is deepened by
[V7 – UART timing in detail](V7-uart-timing.md).

*Continue with the [table of contents](00-index.md).*
