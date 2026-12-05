# V7 – The SoC Bus and Address Decoding, Clock by Clock

This chapter is the "slow motion" of the **bus fabric**. [Chapter 14](14-soc-top.md)
showed *that* CPU, boot RAM, UART, CLINT, PLIC and SDRAM are connected via a
shared bus. [Deep Dive V1](V1-datenpfad-detail.md)
followed how the CPU internally executes an instruction and in the process puts `mem_valid`,
`mem_addr` & co. on the outside. Here we close the circle: we follow,
**clock by clock**, how an address applied by the CPU becomes a response from the
*right* component – which `is_*` signal fires, how `mem_rdata` and
`mem_ready` are assembled, and how the small SDRAM adapter FSM
(`A_IDLE → A_REQ → A_RESP → A_LOW`) attaches the multi-clock memory to the simple
CPU bus.

The entire presentation follows **only** the real source file
`soc_linux_top32.v` (SoC top with native 32-bit SDRAM, milestone M9b.2). All
signal names, addresses and states come verbatim from this file. Where it is
instructive, we briefly compare with the older 16-bit variant
`soc_linux_top.v`.

## V7.1 What is an SoC bus?

A **bus** is the shared connection path between the CPU and everything it
accesses. Our bus is deliberately minimal: it knows only *one* master (the
CPU) and several *slaves* (boot RAM, UART, CLINT, PLIC, SDRAM). There is no
arbiter, no burst protocols, no out-of-order responses – a single
**req/ready handshake** per access. This is the so-called PicoRV32 memory bus,
and it consists of exactly these lines:

| Signal | Direction | Meaning |
|--------|-----------|---------|
| `mem_valid` | CPU → fabric | "I want an access" (request pending) |
| `mem_addr[31:0]` | CPU → fabric | byte address of the access |
| `mem_wdata[31:0]` | CPU → fabric | data to be written |
| `mem_wstrb[3:0]` | CPU → fabric | byte write mask (0 = read, otherwise write) |
| `mem_instr` | CPU → fabric | 1 = instruction fetch access (unused here in decode) |
| `mem_ready` | fabric → CPU | "access done" (1 clock; on a read `rdata` is present) |
| `mem_rdata[31:0]` | fabric → CPU | data read |

The contract is simple: the CPU holds `mem_valid=1` together with address/data stable
**until** the fabric acknowledges with a single `mem_ready=1` clock. On a
read access, `mem_rdata` must also be valid in exactly this `mem_ready` clock.
After that the CPU withdraws `mem_valid` (see
[Deep Dive V1](V1-datenpfad-detail.md), the CPU's FSM). Whether the acknowledgment comes after
*one* clock (boot RAM, UART) or after *many* (SDRAM) does not matter to the protocol
– which is exactly what makes it so convenient.

This is how the CPU hooks in at the SoC top (`soc_linux_top32.v`, lines 40–45):

```verilog
rv32ima_mmu_core cpu (
    .clk(clk), .resetn(resetn),
    .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
    .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
    .mem_ready(mem_ready), .mem_rdata(mem_rdata),
    .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext));
```

The three `irq_*` lines are not part of the bus, but the
interrupt signals from CLINT (timer/software) and PLIC (external) – they run
in parallel alongside the bus.

📐 **Diagram – the bus fabric at a glance:**

```
  ┌──────────┐  mem_valid, mem_addr, mem_wdata, mem_wstrb  ──────►
  │   CPU     │                                                   │
  │ rv32ima  │  ◄── mem_ready, mem_rdata ────────────────────────┤
  │  +MMU    │                                                   │
  └──────────┘                                                   │
       │   Address decoder: is_ram / is_sdram / is_clint /       │
       ▼                    is_plic / is_utx / is_ustat / is_urx │
  ┌────────────────────────────────────────────────────────────┐ │
  │  sc_access = mem_valid && !mem_ready && !is_sdram           │ │
  └────────────────────────────────────────────────────────────┘ │
       │                 │                          │             │
  ┌─────────┐      ┌───────────────────┐     ┌──────────────┐     │
  │ Boot-   │      │ UART / CLINT /     │     │  SDRAM       │     │
  │ BRAM    │      │ PLIC (1 clock)     │     │  adapter FSM │     │
  │ bram_do │      │ sc_ready, sc_rdata │     │ A_IDLE..A_LOW│     │
  └─────────┘      └───────────────────┘     │ sdram_ready, │     │
       │                 │                   │ sdram_rdata  │     │
       └──── sel_ram ────┘                   └──────────────┘     │
             sc_rdata_mux                          │              │
                    │                              │              │
   mem_ready = sc_ready | sdram_ready              │              │
   mem_rdata = sdram_ready ? sdram_rdata ──────────┘◄─────────────┘
                           : sc_rdata_mux
```

## V7.2 Address decoding: the memory map in Verilog

The CPU applies a 32-bit **byte address**. *Who* answers it is decided
purely combinationally by a set of `is_*` wires. Each of them is a comparison against
an address range – the memory map from [Chapter 1](01-einleitung.md), cast directly
into hardware (`soc_linux_top32.v`, lines 47–55):

```verilog
wire is_ram   = (mem_addr < (BRAM_WORDS*4));
wire is_sdram = (mem_addr[31] == 1'b1);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_plic  = (mem_addr[31:24] == 8'h0C);
wire is_utx   = (mem_addr == 32'h0200_0008);
wire is_ustat = (mem_addr == 32'h0200_000C);
wire is_urx   = (mem_addr == 32'h0200_0014);
wire is_write = (mem_wstrb != 4'b0);
wire sc_access = mem_valid && !mem_ready && !is_sdram;
```

This yields the real **memory map** of the SoC:

| Range (byte address) | Signal | Component | Decoding rule |
|----------------------|--------|-----------|---------------|
| `0x0000_0000` .. `0x0001_FFFF` | `is_ram` | Boot BRAM | `mem_addr < BRAM_WORDS*4` |
| `0x0200_0008` | `is_utx` | UART transmit (TX) | exact address |
| `0x0200_000C` | `is_ustat` | UART status (tx_busy, rx_has) | exact address |
| `0x0200_0014` | `is_urx` | UART receive (RX) | exact address |
| `0x0201_0000` .. `0x0201_FFFF` | `is_clint` | CLINT (mtime/mtimecmp/msip) | `mem_addr[31:16]==0x0201` |
| `0x0C00_0000` .. `0x0CFF_FFFF` | `is_plic` | PLIC | `mem_addr[31:24]==0x0C` |
| `0x8000_0000` .. | `is_sdram` | SDRAM main memory | `mem_addr[31]==1` |

Two things are noteworthy here:

- **BRAM size from a parameter.** `is_ram` does not compare against a fixed number,
  but against `BRAM_WORDS*4`. With `BRAM_WORDS = 32768` (default) that is
  `32768*4 = 131072 = 0x2_0000` bytes, i.e. 128 KiB. If you enlarge the boot RAM,
  the boundary moves automatically.
- **SDRAM by the top bit.** `is_sdram` checks only `mem_addr[31]`. Everything from
  `0x8000_0000` on belongs to the SDRAM. This is cheap in hardware (a single bit)
  and fits the RISC-V convention of placing main memory high.

The last line is the secret star: `sc_access` summarizes *when* a
single-cycle slave ("single-cycle", hence `sc_`) is up at all –
`mem_valid && !mem_ready && !is_sdram`. That is: a request is pending, it is
not yet acknowledged, **and** it does not target the SDRAM. That cleanly splits the bus
into two worlds: `is_sdram` → adapter FSM, everything else → the
`sc_access` path.

## V7.3 Read/write multiplexing: how `mem_rdata` and `mem_ready` come about

All single-cycle slaves share **one** always block, which on every
`sc_access` produces exactly one `sc_ready` clock and puts the matching read data into
`sc_rdata` (`soc_linux_top32.v`, lines 98–122):

```verilog
reg        sc_ready, sel_ram; reg [31:0] sc_rdata;
wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
always @(posedge clk) begin
    sc_ready <= 1'b0; utx_start <= 1'b0;
    if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; end
    else begin
        // ... RX-FIFO-Buchhaltung (siehe V7.5) ...
        if (sc_access) begin
            sc_ready <= 1'b1; sel_ram <= is_ram;
            if (is_write) begin
                if (is_utx) begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
            end else begin
                if      (is_clint) sc_rdata <= clint_rdata;
                else if (is_plic)  sc_rdata <= plic_rdata;
                else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
                else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};   // Kopf des FIFO
                else               sc_rdata <= 32'd0;
            end
        end
    end
end
wire [31:0] sc_rdata_mux = sel_ram ? bram_do : sc_rdata;
```

There is a subtle but important mechanism here:

1. **`sc_ready` is 0 by default** (first line in the block) and is set to 1 for *exactly
   one* clock only on an `sc_access`. As a result the acknowledgment automatically
   arrives one clock after the request – the registered (clocked) access
   provides the one-clock latency.
2. **Writing** is almost a no-op: only the UART TX has an effect
   (`utx_byte`/`utx_start`). CLINT and PLIC write via their *own*
   `wen` inputs (see below), not via this `sc_rdata` branch.
3. **Reading** is a priority cascade (`if/else if`) over the `is_*` signals.
   If none matches, the bus returns `0`.
4. **The BRAM is a special case.** It does *not* appear in the `sc_rdata` cascade at all.
   Instead the block remembers in `sel_ram` whether the current access was a
   BRAM access, and the final mux `sc_rdata_mux` chooses between the
   BRAM read port `bram_do` and the general `sc_rdata`. Why that *has* to be so
   is explained in V7.5.

CLINT and PLIC get their write/read enables directly from the decoding
(`soc_linux_top32.v`, lines 69–78):

```verilog
wire clint_wen = is_clint && sc_access && is_write;
wire plic_wen  = is_plic  && sc_access && is_write;
wire plic_ren  = is_plic  && sc_access && !is_write;
```

This way each of these slaves gets an active `wen`/`ren` only when it is
actually addressed, the bus is driving an access (`sc_access`) and the
direction matches. Their `rdata` flows into the `sc_rdata` cascade above.

At the very end of the module the two worlds (single-cycle vs. SDRAM) are merged
into the CPU's response (`soc_linux_top32.v`, lines 167–168):

```verilog
assign mem_ready = sc_ready | sdram_ready;
assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata_mux;
```

That is the whole "fabric": an **OR** over the two `ready` sources and a
**mux** over the two `rdata` sources. Because `sc_access` by construction never
fires when `is_sdram` holds, `sc_ready` and `sdram_ready` can never both be 1 in the same
clock – the mux is conflict-free.

### V7.3.1 A read access to the UART status, clock by clock

A read access to `UART_STAT` (`0x0200_000C`) proceeds like this:

| Clock | `mem_valid` | `mem_addr` | `is_ustat` | `sc_access` | `sc_ready` | to the CPU |
|-------|-------------|------------|------------|-------------|------------|------------|
| 1 | 1 | `0x0200000C` | 1 | 1 | 0 | – (no acknowledgment yet) |
| 2 | 1 | `0x0200000C` | 1 | 0¹ | **1** | `mem_ready=1`, `mem_rdata={30'b0, rx_has, utx_busy}` |
| 3 | 0 | – | – | 0 | 0 | CPU has taken the datum, withdraws `valid` |

¹ In clock 2, `sc_access` is already 0 again because `mem_ready` is now 1
(`sc_access = mem_valid && !mem_ready && …`). The access is a
**one-clock transaction**: in clock 1 `sc_access` fires, registers `sc_ready<=1`
and `sc_rdata<=…`; in clock 2 both are present and the CPU reads.

## V7.4 The SDRAM adapter as a small state machine

The SDRAM does **not** answer in one clock. Its controller (`sdram32.v`,
[Chapter 13](13-sdram.md)) speaks its own `req/ready` protocol over the
signals `sd_req`, `sd_we`, `sd_wmask`, `sd_waddr`, `sd_wdata32` → `sd_ready`,
`sd_rdata`. The adapter translates between this multi-clock controller bus and
the simple CPU bus. It is a **four-state FSM**
(`soc_linux_top32.v`, lines 139–165):

```verilog
localparam A_IDLE=0, A_REQ=1, A_RESP=2, A_LOW=3;
reg [1:0]  astate;
reg        sdram_ready; reg [31:0] sdram_rdata;
wire [AW-1:0] word_addr = mem_addr[AW+1:2];   // 32-Bit-Wortadresse im SDRAM

always @(posedge clk) begin
    if (!resetn) begin astate<=A_IDLE; sd_req<=1'b0; sdram_ready<=1'b0; end
    else begin
        sdram_ready <= 1'b0;
        case (astate)
            A_IDLE: begin
                sd_req <= 1'b0;
                if (mem_valid && is_sdram) begin
                    sd_req   <= 1'b1; sd_we <= is_write;
                    sd_wmask <= is_write ? mem_wstrb : 4'hF;
                    sd_waddr <= word_addr; sd_wdata32 <= mem_wdata;
                    astate   <= A_REQ;
                end
            end
            A_REQ: if (sd_ready) begin
                       sdram_rdata <= sd_rdata; sd_req <= 1'b0; astate <= A_RESP;
                   end
            A_RESP: begin sdram_ready <= 1'b1; astate <= A_LOW; end
            A_LOW:  if (!mem_valid) astate <= A_IDLE;
        endcase
    end
end
```

Let's walk through the four states:

- **`A_IDLE`** – rest. `sd_req` is 0. As soon as `mem_valid && is_sdram`, the
  request is *latched*: write/read direction (`sd_we = is_write`), the
  byte mask (`sd_wmask`, see below), the word address (`sd_waddr = word_addr`)
  and the write data (`sd_wdata32 = mem_wdata`). `sd_req` goes to 1, and the FSM
  moves to `A_REQ`.
- **`A_REQ`** – waiting for the controller. The FSM stays here **until** the
  SDRAM controller reports `sd_ready`. Then it takes over the data read
  (`sdram_rdata <= sd_rdata`), withdraws `sd_req` and goes to `A_RESP`. On
  a write access `sd_rdata` is meaningless, but is latched anyway –
  cheaper than a case distinction.
- **`A_RESP`** – acknowledgment to the CPU. Precisely here (and only here) the FSM sets
  `sdram_ready <= 1'b1`. Because `sdram_ready` is 0 by default at the start of the block,
  this is a **one-clock pulse** – exactly the `mem_ready` clock that the CPU bus
  expects. Then on to `A_LOW`.
- **`A_LOW`** – the "gap". The FSM waits until the CPU *withdraws* `mem_valid`,
  and only then returns to `A_IDLE`.

⚠️ **Why `A_LOW` is not a luxury.** Without this state the FSM would fall straight back from
`A_RESP` to `A_IDLE`. Then in the next clock `mem_valid` would often
still be asserted (the CPU needs one clock to withdraw `valid`), and the FSM would start the
*same* transaction a second time – a double access. `A_LOW`
enforces that `mem_valid` must have been 0 before a new request is
accepted. The source calls this, in line 138, the "gap for `armed`,
SB_LOW against double start".

### V7.4.1 Forming the address and the mask

Two conversions happen in the transition from the byte bus to the SDRAM:

- **`word_addr = mem_addr[AW+1:2]`** – the byte address becomes the
  **32-bit word address**. The lower two bits (`[1:0]`) are the byte position
  within the word and drop out; `AW = BABITS + ROWBITS + COLBITS` is the
  word address width of the SDRAM (bank + row + column, see
  [Chapter 13](13-sdram.md)). Because the 32-bit controller delivers exactly one 32-bit word per
  access, this is a simple right shift by 2 – no
  read-modify-write, no halfword splitting.
- **`sd_wmask = is_write ? mem_wstrb : 4'hF`** – on writes the
  CPU byte mask `mem_wstrb` is passed unchanged through to the **DQM** lines of the SDRAM
  (byte-accurate writing directly in hardware). On reads the mask
  is meaningless and is set to "all bytes" (`4'hF`).

That is the central gain of the 32-bit variant: one CPU access = **one**
SDRAM access. The byte-accurate `wstrb` mask (from
[Deep Dive V1](V1-datenpfad-detail.md), trace SW) travels directly to the
DQM pins.

📐 **Diagram – the adapter FSM:**

```mermaid
stateDiagram-v2
    [*] --> A_IDLE
    A_IDLE --> A_REQ: mem_valid and is_sdram · sd_req=1, latch
    A_IDLE --> A_IDLE: otherwise, sd_req=0
    A_REQ --> A_REQ: not sd_ready, wait
    A_REQ --> A_RESP: sd_ready · take rdata, sd_req=0
    A_RESP --> A_LOW: sdram_ready=1, 1-clock pulse to CPU
    A_LOW --> A_LOW: mem_valid, wait
    A_LOW --> A_IDLE: not mem_valid, gap against double start
```

### V7.4.2 An SDRAM read access, clock by clock

Suppose the CPU reads a word from `0x8000_0040`, and the SDRAM controller
needs (simplified) three clocks until `sd_ready`:

| Clock | `astate` | `sd_req` | `sd_ready` | `sdram_ready` | Action |
|-------|----------|----------|------------|---------------|--------|
| 1 | A_IDLE | 0→1 | 0 | 0 | `mem_valid && is_sdram`: latch request, `sd_req<=1`, → A_REQ |
| 2 | A_REQ | 1 | 0 | 0 | wait |
| 3 | A_REQ | 1 | 0 | 0 | wait |
| 4 | A_REQ | 1→0 | **1** | 0 | `sd_ready`: `sdram_rdata<=sd_rdata`, → A_RESP |
| 5 | A_RESP | 0 | – | **1** | **`mem_ready=1`**, `mem_rdata=sdram_rdata` → CPU reads |
| 6 | A_LOW | 0 | – | 0 | CPU withdraws `mem_valid`, → A_IDLE |

Depending on timing, the SDRAM thus needs considerably more than the three to five clocks
of a boot RAM access ([Deep Dive V1](V1-datenpfad-detail.md)) – the reason
why the Linux boot from SDRAM is measured in minutes rather than seconds.

### V7.4.3 Brief comparison: the 16-bit bridge in `soc_linux_top.v`

The older SoC variant `soc_linux_top.v` is attached to a **16-bit** SDRAM. There
every 32-bit word has to be split into **two** 16-bit transfers, and a
byte-accurate write becomes a **read-modify-write** (first read both halves,
merge in the bytes, write both halves back). The FSM there is correspondingly large – eleven states instead of four
(`soc_linux_top.v`: `SB_IDLE, SB_RD0, SB_RD0G, SB_RD1, SB_RD1G, SB_WR0, SB_WR0G,
SB_WR1, SB_WR1G, SB_RESP, SB_LOW`) with two halfword addresses `half0`/`half1`.
The 32-bit variant `soc_linux_top32.v` saves precisely this complexity: `word_addr`
instead of `half0`/`half1`, `sd_wmask = mem_wstrb` instead of RMW, `A_REQ` instead of the four
`SB_RD*`/`SB_WR*` pairs. The `SB_LOW`/`A_LOW` gap against double start is equally important in *both*.

## V7.5 Real project pitfalls

### Pitfall 1: BSRAM inference of the boot RAM

The boot RAM must be mapped to **block RAM (BSRAM)**, not to distributed
LUT-RAM – otherwise the design doesn't fit on the FPGA (covered in detail in [Chapter 14](14-soc-top.md):
149 % → 27 % utilization). The solution in the real code is to put the RAM
in a **separate** always block with an **unconditional registered read port**
(`soc_linux_top32.v`, lines 81–95):

```verilog
(* syn_ramstyle = "block_ram" *)
reg [31:0] bram [0:BRAM_WORDS-1];
initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
wire [31:0] bram_widx = mem_addr >> 2;
wire        ram_we = sc_access && is_write && is_ram;
reg  [31:0] bram_do;
always @(posedge clk) begin
    if (ram_we) begin
        if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
        if (mem_wstrb[1]) bram[bram_widx][15:8]  <= mem_wdata[15:8];
        if (mem_wstrb[2]) bram[bram_widx][23:16] <= mem_wdata[23:16];
        if (mem_wstrb[3]) bram[bram_widx][31:24] <= mem_wdata[31:24];
    end
    bram_do <= bram[bram_widx];      // bedingungslos, jeden Takt
end
```

The key is the **last line**: `bram_do <= bram[bram_widx]` sits *outside*
any `if` condition. The RAM delivers a word to `bram_do` every clock, regardless of whether
a BRAM access is running at all. Exactly this pattern – a clocked, synchronous
read port without enable – is recognized by synthesis as genuine BSRAM. The `(*
syn_ramstyle = "block_ram" *)` attribute reinforces this.

The price is that `bram_do` *always* contains something, even for accesses to
other slaves. That is why the `sel_ram` mux from V7.3 is needed: the general block
remembers `sel_ram <= is_ram`, and `sc_rdata_mux = sel_ram ? bram_do : sc_rdata`
selects the BRAM read port only when the access really concerned the boot RAM.
The unconditional read port (for synthesis) and the selective mux (for
correctness) thus belong together.

### Pitfall 2: The UART RX FIFO

The naive UART receive logic has only a single `rx_valid` flag. In the
interactive REPL (type a character → echo back), the next
incoming character then overwrites the previous one before the CPU has read it – input is
lost. The solution is a **16-byte-deep RX FIFO** that decouples reception and CPU reads
(`soc_linux_top32.v`, lines 62–66 and 99–107):

```verilog
reg [7:0] rxfifo[0:15];
reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
wire rx_has  = (rxcount != 5'd0);
wire rx_full = (rxcount == 5'd16);
// ...
wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
// ... im getakteten Block:
if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
if (do_pop) rxr <= rxr + 4'd1;
rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
```

The FIFO fills at the `rxw` pointer when the UART receiver reports a byte
(`urx_ready`), and empties at the `rxr` pointer when the CPU reads `UART_RX`
(`do_pop`). `rxcount` tracks the fill level and can account for both
+1 (new byte) and −1 (CPU reads) in *one* clock. The datum read is always the
head of the FIFO: `is_urx` returns `{24'b0, rxfifo[rxr]}` (see V7.3). The `rx_has`
bit also reports an external interrupt to the PLIC
(`.src({6'b0, rx_has})`, line 78) and appears in the `UART_STAT` word. Details and
the REPL story are in [Chapter K12](K12-uart-rx-fifo.md).

## V7.6 Verification

The entire bus fabric – address decoding, single-cycle multiplexing **and** the
SDRAM adapter – is verified end to end. The boot firmware `test_m9soc.c`
checks in *one* run the UART console, SDRAM accesses (full word and byte-accurate
via `mem_wstrb` → `sd_wmask` → DQM) and the timer interrupt, all through the real
fabric of this module:

```bash
./sim_m9b2.sh    # SoC-Top (32-Bit-SDRAM nativ, soc_linux_top32.v) → PASS 11/11
```

Result: **11/11**. The same SoC top was subsequently **validated on the board**
as a bitstream ([Chapter 14](14-soc-top.md)).

## V7.7 Summary

- The SoC bus is a minimal **req/ready handshake**: `mem_valid`/`mem_addr`/
  `mem_wdata`/`mem_wstrb` out, `mem_ready`/`mem_rdata` back – acknowledged in exactly
  *one* `mem_ready` clock, no matter how many clocks the slave needs.
- The **address decoding** is a set of `is_*` wires (`is_ram`, `is_sdram`,
  `is_clint`, `is_plic`, `is_utx`, `is_ustat`, `is_urx`) – the memory map in
  Verilog, with SDRAM from `0x8000_0000` (`mem_addr[31]`).
- `sc_access` separates the **single-cycle world** from the **SDRAM world**; at the end
  `mem_ready = sc_ready | sdram_ready` and a mux over `mem_rdata` merge
  both into the CPU's response.
- The **SDRAM adapter** is a four-state FSM (`A_IDLE → A_REQ → A_RESP →
  A_LOW`); `A_LOW` is the gap against double start. `word_addr` and
  `sd_wmask = mem_wstrb` replace the RMW bridge of the 16-bit variant.
- **Pitfalls:** the boot RAM with an **unconditional registered read port**
  (BSRAM inference) plus the `sel_ram` mux; the **RX FIFO** against lost
  REPL input.
- Verified end to end (`sim_m9b2`, **11/11**) and validated on the board.

---

*Cross-reference: the overall view of this SoC top – all components, both
board variants and the path to the bitstream – is in
[Chapter 14 – The SoC Top and the Bus Fabric](14-soc-top.md).*
