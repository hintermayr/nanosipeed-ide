# K6 – The 32-bit SDRAM Controller in Code

[Chapter 13](13-sdram.md) explained *how* SDRAM physically ticks (capacitor cells,
row/column grid, refresh, command choreography), and
[Deep Dive V3](V3-sdram-timing.md) dissected the timings clock by clock. This
chapter is the **code walkthrough**: we read `sdram32.v` – the 32-bit controller for
the embedded GW2AR die of the Tang Nano 20K – line by line and see how theory
becomes *synthesizable Verilog*.

The controller is milestone **M9b.2** and grew out of the verified 16-bit
predecessor (`sdram.v`, M7). The decisive difference is already in the file header:

```verilog
// sdram32.v – 32-bit SDR SDRAM controller (milestone M9b.2) for the embedded
// GW2AR die of the Tang Nano 20K: 64 Mbit, 4 banks, 2M×32 bit (IO_sdram_dq[31:0]).
// Developed from the verified 16-bit controller (sdram.v, M7), widened
// to a 32-bit data path with 4-bit DQM. As a result, byte-accurate write accesses
// are masked directly via DQM – the 32↔16 bridge (and the read-modify-write) from
// soc_linux_top disappear completely: one 32-bit SoC bus = one access.
```

Exactly this last line is the goal: **one CPU bus access = exactly one SDRAM
access**, byte-accurately masked, without detour.

## K6.1 Module header, parameters and pins

```verilog
module sdram32 #(
    parameter ROWBITS = 4,
    parameter COLBITS = 4,
    parameter BABITS  = 2,
    parameter T_RCD   = 2,
    parameter T_RP    = 2,
    parameter CL      = 2,
    parameter T_RFC   = 4,
    parameter T_MRD   = 2,
    parameter INIT_WAIT = 8,
    parameter REF_INTERVAL = 128
) (
    input  wire        clk,
    input  wire        resetn,
    // User side (32-bit, one access per 32-bit word)
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  wmask,      // byte enables (1 = write); -> DQM = ~wmask
    input  wire [BABITS+ROWBITS+COLBITS-1:0] addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output reg  [31:0] rdata,
    // SDRAM pins (32-bit die)
    output reg         sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [1:0]  sd_ba,
    output reg  [12:0] sd_a,
    output reg  [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq
);
```

Two sides, cleanly separated:

- **User side** (toward the CPU / bus fabric): `req`, `we`, `wmask[3:0]`, `addr`,
  `wdata[31:0]` in, `ready`, `rdata[31:0]` out.
- **SDRAM pins** (toward the die): `sd_cke`, `sd_cs_n`, `sd_ras_n`, `sd_cas_n`,
  `sd_we_n`, `sd_ba[1:0]`, `sd_a[12:0]`, `sd_dqm[3:0]` and the bidirectional data bus
  `sd_dq[31:0]`.

All timings and the geometry are **parameters**. This is deliberate: the defaults are
*small* (for simulation against the model), the real die gets the large values. The
file header says it explicitly:

```verilog
// Timings/geometry as parameters (small for simulation). For the real die:
// set ROWBITS=11, COLBITS=8, BABITS=2 and timings for the target clock (~65–130 MHz).
```

| Parameter | Default (sim) | Purpose |
|-----------|--------------:|---------|
| `ROWBITS` | 4 | width of the row address (die: 11) |
| `COLBITS` | 4 | width of the column address (die: 8) |
| `BABITS`  | 2 | bank address bits (4 banks) |
| `T_RCD`   | 2 | ACTIVE → READ/WRITE (open row) |
| `T_RP`    | 2 | PRECHARGE duration (close row) |
| `CL`      | 2 | CAS latency: READ → data valid |
| `T_RFC`   | 4 | AUTO-REFRESH duration |
| `T_MRD`   | 2 | MODE-REGISTER-SET → ready |
| `INIT_WAIT` | 8 | power-up wait time (real ~100 µs) |
| `REF_INTERVAL` | 128 | clocks between auto-refreshes |

💡 **Why parameterizable?** The behavioral model `sdram32_model.v` knows no real
nanoseconds; it only counts clocks and checks the *command sequence*. With small
timings the simulation runs through quickly, but the logic remains identical. On
silicon the same code then counts off the real, large wait times.

## K6.2 The user side – a req/ready handshake

Outwardly the controller is deliberately simple (cf. [13.6](13-sdram.md)):

| Signal | Direction | Meaning |
|--------|-----------|---------|
| `req`  | → | "I want an access" |
| `we`   | → | write (1) or read (0) |
| `wmask[3:0]` | → | byte enables, 1 = write this byte |
| `addr` | → | word address (bank/row/column packed together) |
| `wdata[31:0]` | → | write data |
| `ready` | ← | high for 1 clock; on a read, `rdata` is now valid |
| `rdata[31:0]` | ← | data read |

The `addr` is deliberately only as wide as necessary:
`[BABITS+ROWBITS+COLBITS-1:0]`. It contains **no** byte offsets – addressing is in
32-bit words, and the byte selection is done by `wmask`. That is exactly why an `SB`
(store one byte) can do without read-modify-write: the lane selection is a signal of
its own, not part of the address.

## K6.3 The command encoding

An SDRAM command lies in the combination `{ras_n, cas_n, we_n}` (with `cs_n`
active). The controller stores the valid patterns as `localparam`:

```verilog
localparam [2:0] C_NOP=3'b111, C_ACT=3'b011, C_READ=3'b101, C_WRITE=3'b100,
                 C_PRE=3'b010, C_REF=3'b001, C_MRS=3'b000;
task cmd(input [2:0] c); begin
    sd_cs_n<=1'b0; sd_ras_n<=c[2]; sd_cas_n<=c[1]; sd_we_n<=c[0];
end endtask
task nop; begin sd_cs_n<=1'b0; sd_ras_n<=1'b1; sd_cas_n<=1'b1; sd_we_n<=1'b1; end endtask
```

The small `task cmd(...)` wires a 3-bit pattern onto the three control lines
(`c[2]`→`ras_n`, `c[1]`→`cas_n`, `c[0]`→`we_n`) and pulls `cs_n` to 0. `nop` is the
"do nothing" command (all lines recessive). That way the FSM later reads like a
command list: `cmd(C_ACT)`, `cmd(C_READ)`, `cmd(C_REF)` …

| Command | Pattern `{ras,cas,we}` | Purpose |
|---------|------------------------|---------|
| `C_NOP`   | `111` | do nothing |
| `C_ACT`   | `011` | ACTIVE – open row |
| `C_READ`  | `101` | READ – read column |
| `C_WRITE` | `100` | WRITE – write column |
| `C_PRE`   | `010` | PRECHARGE – close row |
| `C_REF`   | `001` | AUTO REFRESH |
| `C_MRS`   | `000` | MODE REGISTER SET |

🔧 **The bidirectional data bus.** `sd_dq` is `inout`. The controller switches on its
driver only when writing:

```verilog
reg        dq_oe;
reg [31:0] dq_out;
assign sd_dq = dq_oe ? dq_out : 32'bz;
```

If `dq_oe` is 0, `sd_dq` is high-impedance (`32'bz`) – then the die drives (when
reading). Only in the write beat does the controller set `dq_oe<=1'b1`.

## K6.4 The address geometry: bank / row / column

The flat word address `addr` is split into three fields – purely combinationally:

```verilog
localparam AW = BABITS+ROWBITS+COLBITS;
wire [BABITS-1:0]  a_bank = addr[AW-1 -: BABITS];
wire [ROWBITS-1:0] a_row  = addr[COLBITS +: ROWBITS];
wire [COLBITS-1:0] a_col  = addr[0 +: COLBITS];
```

Read as: `a_bank` is the **topmost** `BABITS` bits, `a_col` the **lowest** `COLBITS`
bits, `a_row` lies in between (from bit `COLBITS`, `ROWBITS` wide). The Verilog
notation `[start +: width]` means "from `start`, that many bits upward".

```mermaid
stateDiagram-v2
    direction LR
    MSB --> Bank: bank bits BABITS
    Bank --> Row: row bits ROWBITS
    Row --> Col: column bits COLBITS
    Col --> LSB
```

Or as a bit field (default geometry, `BABITS=2, ROWBITS=4, COLBITS=4`, so
`AW=10`):

```
   addr-Bit:   9  8 | 7  6  5  4 | 3  2  1  0
               ──────┼────────────┼────────────
   Feld:       Bank  |    Zeile   |   Spalte
               a_bank|   a_row    |   a_col
```

📐 On the real die (`BABITS=2, ROWBITS=11, COLBITS=8`) only the width of the fields
grows, not the scheme: bank on top, then row, column at the bottom. That the bank
sits *on top* is a deliberate choice – consecutive word addresses stay in the same
bank/row for a long time, which suits later caches.

## K6.5 The init sequence as real states

After power-on, SDRAM must run through a fixed warm-up sequence (cf.
[V3.4](V3-sdram-timing.md)). To do so, the controller counts down a counter register
`cnt` and works its way through the init states. In reset everything is set:

```verilog
if (!resetn) begin
    state<=S_INIT0; cnt<=INIT_WAIT; init_ref<=0; ref_timer<=REF_INTERVAL; ref_due<=0;
    ready<=0; dq_oe<=0; sd_cke<=0; sd_dqm<=4'b1111; sd_ba<=0; sd_a<=0;
    sd_cs_n<=1; sd_ras_n<=1; sd_cas_n<=1; sd_we_n<=1; armed<=1'b1;
end
```

Note: `sd_dqm<=4'b1111` in reset – all bytes masked as long as nothing is defined
yet. From the first non-reset clock on, two default assignments stand at the head of
the `else` branch, which every state overrides as needed:

```verilog
end else begin
    ready<=1'b0; dq_oe<=1'b0; nop;
    sd_cke<=1'b1; sd_dqm<=4'b0000;
    ...
```

`sd_cke` thus goes permanently to 1 after reset (clock enable), and `sd_dqm` defaults
to `0000` (all bytes enabled) – only the write beat sets the mask selectively here.
The actual init FSM:

```verilog
S_INIT0:  if (cnt!=0) cnt<=cnt-16'd1; else begin
              cmd(C_PRE); sd_a[10]<=1'b1;
              cnt<=T_RP; state<=S_WPRE; end
S_WPRE:   if (cnt!=0) cnt<=cnt-16'd1; else begin
              cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; state<=S_WREF; end
S_WREF:   if (cnt!=0) cnt<=cnt-16'd1; else begin
              if (init_ref<4'd8) begin cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; end
              else begin cmd(C_MRS); sd_ba<=2'b00;
                   sd_a<= (CL<<4);
                   cnt<=T_MRD; state<=S_WMRS; end
          end
S_WMRS:   if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

Step by step:

1. **`S_INIT0`** – power-up wait: `cnt` counts down from `INIT_WAIT` (real ~100 µs),
   then `C_PRE` with `sd_a[10]<=1'b1`. Address bit **A10=1** means "all banks" on
   PRECHARGE (PRECHARGE ALL).
2. **`S_WPRE`** – after `T_RP`, the first `C_REF` (AUTO REFRESH), `init_ref` counts
   along.
3. **`S_WREF`** – inserts further `C_REF` until `init_ref` reaches eight (the required
   **8× AUTO REFRESH**). Then `C_MRS` (MODE REGISTER SET): `sd_ba` to 0, and
   `sd_a <= (CL<<4)` writes the CAS latency into the mode-register field A[6:4].
   Burst length and type stay 0 → **burst length 1**, matching the word-by-word
   access.
4. **`S_WMRS`** – after `T_MRD` the die is ready: transition to `S_IDLE`.

💡 `sd_a <= (CL<<4)` is the point at which controller and die agree on the *same* CAS
latency. The parameter `CL` appears twice: here in the mode register and later when
counting before the data tap. Both must match – otherwise the controller reads too
early or too late.

## K6.6 The main state machine

The FSM names are declared as constants:

```verilog
localparam S_INIT0=0, S_PRE_ALL=1, S_WPRE=2, S_REFI=3, S_WREF=4, S_MRS=5, S_WMRS=6,
           S_IDLE=7, S_ACT=8, S_WRCD=9, S_RDPRE=10, S_WCL=11, S_DONE=12, S_WWR=13,
           S_REF=14, S_WRFC=15;
reg [4:0] state;
```

⚠️ Not all 16 names are actually jumped to. The states actually used in the `case`
are: `S_INIT0`, `S_WPRE`, `S_WREF`, `S_WMRS` (init) as well as `S_IDLE`, `S_WRCD`,
`S_WCL`, `S_RDPRE`, `S_WWR`, `S_WRFC` (operation). The controller folds the issuing
of a command into the wait states instead of keeping a separate state for each step –
`S_PRE_ALL`, `S_REFI`, `S_MRS`, `S_ACT`, `S_DONE` and `S_REF` are just reserved enum
names without a branch of their own. A `default: state<=S_IDLE;` safely catches any
unused value.

Operation as a diagram:

```mermaid
stateDiagram-v2
    [*] --> S_INIT0
    S_INIT0 --> S_WPRE: C_PRE, A10=1
    S_WPRE --> S_WREF: C_REF
    S_WREF --> S_WREF: C_REF, until init_ref=8
    S_WREF --> S_WMRS: C_MRS, CL in bit 4
    S_WMRS --> S_IDLE

    S_IDLE --> S_WRFC: ref_due, C_REF
    S_IDLE --> S_WRCD: req and armed, C_ACT
    S_WRCD --> S_WCL: read = C_READ, wait CL
    S_WRCD --> S_WWR: write = C_WRITE and DQM
    S_WCL --> S_RDPRE: capture rdata, ready
    S_RDPRE --> S_IDLE: T_RP
    S_WWR --> S_IDLE: T_RP, ready
    S_WRFC --> S_IDLE: T_RFC
```

Helper registers for operation:

```verilog
reg [15:0] cnt;
reg [3:0]  init_ref;
reg [15:0] ref_timer;
reg        ref_due;
reg        lat_we; reg [31:0] lat_wdata; reg [3:0] lat_dqm;
reg [BABITS-1:0]  lat_bank;
reg [COLBITS-1:0] lat_col;
reg        armed;
```

The `lat_*` registers are the key: at ACTIVE, write intent, data, byte mask, bank and
column are **buffered** (latched), because the WRITE/READ only happens `T_RCD` clocks
later – by then the user may long since have changed their inputs.

## K6.7 Closed page: ACTIVE → READ/WRITE with auto-precharge

The idle state decides what happens next:

```verilog
S_IDLE: begin
    if (ref_due) begin
        cmd(C_REF); ref_due<=1'b0; ref_timer<=REF_INTERVAL; cnt<=T_RFC; state<=S_WRFC;
    end else if (req && armed) begin
        armed<=1'b0;
        cmd(C_ACT); sd_ba<=a_bank; sd_a<={{(13-ROWBITS){1'b0}}, a_row};
        lat_we<=we; lat_wdata<=wdata; lat_dqm<=~wmask;
        lat_bank<=a_bank; lat_col<=a_col;
        cnt<=T_RCD; state<=S_WRCD;
    end
end
```

A **due refresh** (`ref_due`) has priority. Only when none is pending and an *armed*
request is present (`req && armed`, see K6.11) does an access begin: `C_ACT` opens
bank+row, the row address `a_row` is placed in the lower part of `sd_a`, and in the
same edge all `lat_*` registers are filled. Particularly important:
`lat_dqm<=~wmask` – the **byte mask is latched inverted right away** (see K6.9).

After `T_RCD` clocks the actual column access follows:

```verilog
S_WRCD: if (cnt!=0) cnt<=cnt-16'd1; else begin
            sd_ba<=lat_bank;
            sd_a<= {2'b00, 1'b1, {(10-COLBITS){1'b0}}, lat_col};
            if (lat_we) begin cmd(C_WRITE); dq_oe<=1'b1; dq_out<=lat_wdata;
                              sd_dqm<=lat_dqm;          // byte masks when writing
                              cnt<=T_RP; state<=S_WWR; end
            else        begin cmd(C_READ);  cnt<=CL;   state<=S_WCL; end
        end
```

The column address is assembled like this:
`{2'b00, 1'b1, {(10-COLBITS){1'b0}}, lat_col}`. The set bit in the middle is
**A10=1** – the **auto-precharge flag**. The die thus closes the row by itself as
soon as the access is finished. This is exactly **closed page**: ACTIVE →
READ/WRITE with auto-precharge, no bookkeeping about open rows (cf.
[13.3](13-sdram.md)).

After that it branches:
- **`lat_we==1`** (write): `C_WRITE`, driver on (`dq_oe`), data from `lat_wdata`,
  mask from `lat_dqm`, then `S_WWR`.
- **`lat_we==0`** (read): `C_READ`, `cnt<=CL`, then `S_WCL`.

## K6.8 The read path and the CAS latency

After the `C_READ` it takes exactly `CL` clocks until the die drives the data:

```verilog
S_WCL:  if (cnt!=0) cnt<=cnt-16'd1; else begin
            rdata<=sd_dq; ready<=1'b1; cnt<=T_RP; state<=S_RDPRE;
        end
S_RDPRE:if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

`S_WCL` counts off the CAS latency; **in the same clock in which `cnt` reaches 0**,
`sd_dq` is captured into `rdata` and `ready` is set for exactly one clock. After that
`S_RDPRE` waits another `T_RP` (the automatic precharge is running) before going back
to `S_IDLE`. Only then is the row safely closed and a new access may start.

## K6.9 The write beat with DQM – byte-accurate without a bridge

This is the heart of M9b.2. When writing, data is applied *simultaneously* with the
`C_WRITE`, and the **DQM masks** decide per byte whether it really goes into the
cell. The controller forms the mask from the CPU-side `wmask`:

```verilog
input  wire [3:0]  wmask,      // byte enables (1 = write); -> DQM = ~wmask
...
lat_dqm<=~wmask;               // latched at ACTIVE
...
sd_dqm<=lat_dqm;               // byte masks when writing (in the C_WRITE clock)
```

The logic is a simple inversion: `wmask` bit = 1 means "write this byte", `sd_dqm`
bit = 0 means "do not mask this byte" (i.e. write it). For an `SB` (one byte,
`wmask=0001`) this yields `sd_dqm=1110`: only byte 0 is written, the other three
remain **untouched** in the SDRAM cell.

The behavioral model confirms this semantics byte by byte:

```verilog
if (c==C_WRITE) begin                       // byte-accurate via DQM
    if (!dqm[0]) mem[waddr][7:0]   <= dq[7:0];
    if (!dqm[1]) mem[waddr][15:8]  <= dq[15:8];
    if (!dqm[2]) mem[waddr][23:16] <= dq[23:16];
    if (!dqm[3]) mem[waddr][31:24] <= dq[31:24];
end
```

💡 **No more read-modify-write.** The 16-bit predecessor had to first read the word
for a single byte, change the byte and write it back (up to four accesses, see
[V3.6](V3-sdram-timing.md)). Here **one** WRITE with the right DQM suffices – the die
masks the three neighboring bytes itself. The 32↔16 bridge in `soc_linux_top` thereby
disappears completely, and a 32-bit bus access remains a single SDRAM access.

The write beat ends in `S_WWR`:

```verilog
S_WWR:  if (cnt!=0) cnt<=cnt-16'd1; else begin ready<=1'b1; state<=S_IDLE; end
```

After `T_RP` (the auto-precharge time) the controller signals `ready` and is free
again. A write access knows no CAS latency – the data goes out with the command.

## K6.10 Auto-refresh – the constant interjection

A refresh timer runs independently and signals when a refresh is due:

```verilog
if (ref_timer!=0) ref_timer<=ref_timer-16'd1; else ref_due<=1'b1;
```

When `ref_timer` reaches zero, `ref_due` is set. The `S_IDLE` state checks this flag
**before** every user access (see K6.7) and inserts a `C_REF` if needed:

```verilog
if (ref_due) begin
    cmd(C_REF); ref_due<=1'b0; ref_timer<=REF_INTERVAL; cnt<=T_RFC; state<=S_WRFC;
end
...
S_WRFC: if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

The refresh reloads `ref_timer`, waits `T_RFC` in `S_WRFC` and returns to `S_IDLE`.
Data retention has **priority** over a waiting user access – exactly as described in
[V3.5](V3-sdram-timing.md).

## K6.11 ⚠️ Pitfalls from the code

**1. The `armed` flag (req-handshake deadlock).** Between two accesses `req` must go
to 0 briefly, otherwise the controller does not recognize the following access as a
*new* request and locks up. The solution in the code:

```verilog
if (!req) armed <= 1'b1;        // head of the else branch
...
end else if (req && armed) begin
    armed<=1'b0;                // disarm again on start
```

`armed` is set as soon as `req` is low, and `S_IDLE` accepts only `req && armed`. So a
brief `req` low clock triggers the "re-arming" – without it the bus would hang on
directly consecutive accesses. This bug was found at the time by signal-by-signal
tracing in the simulation ([13.6](13-sdram.md)).

**2. The CAS tap point.** `rdata<=sd_dq` happens *exclusively* in the clock in which
`cnt` reaches zero in `S_WCL` – i.e. exactly `CL` clocks after the `C_READ`. If the
parameter `CL` does not match the mode register (`sd_a<=(CL<<4)`), you read into
nothing. Both places hang on the same parameter – that is intentional.

**3. The refresh interval is parameterized small.** `REF_INTERVAL=128` is a
simulation value. On silicon it must be chosen so that all rows are refreshed within
the deadline required by the die (real ~7.8 µs per row interjection); if the interval
is too large, the SDRAM "forgets" bits.

**4. Sim timings ≠ die timings.** `ROWBITS=4, COLBITS=4` and the small timings are
only for the quick model run. Anyone synthesizing the controller *must* set
`ROWBITS=11, COLBITS=8, BABITS=2` and the timings matching the target clock
(~65–130 MHz) – otherwise the address split does not match the physical die.

**5. `sd_dqm` valid only in the write beat.** By default `sd_dqm<=4'b0000`. Only in
the `C_WRITE` clock is the latched mask `lat_dqm` output. When reading,
`sd_dqm=0000` (all bytes enabled) – the die drives then anyway.

## K6.12 Validated on silicon

Two levels of assurance, both real:

- **Functional (simulation).** The command sequence and the 32-bit data path including
  DQM are checked against the behavioral model `sdram32_model.v`
  (`tb_sdram32.v` / `sim_m9b2.sh`) – **25/25** accesses across banks, rows, columns
  and byte-accurate writing.
- **Physical (silicon).** The embedded GW2AR die can *not* be simulated (there is no
  die model). The final proof came on real hardware: a self-test wrote patterns across
  different banks/rows and read them back without errors. CAS latency and clock phase
  matched at the die – the controller serves the **real** 32-bit SDRAM die of the Tang
  Nano 20K, not just a model.

⚠️ The model deliberately checks **no** timing limits – only command sequence and
data. That the counted wait times really suffice is shown only by the silicon.

## K6.13 Summary

- `sdram32.v` is the **32-bit controller** (M9b.2) for the GW2AR die: `req`/`we`/
  `wmask`/`addr`/`wdata` → `ready`/`rdata`, plus the SDRAM pins.
- It runs **closed page with auto-precharge** (A10=1 in the column command), including
  **init** (`S_INIT0 → S_WPRE → S_WREF → S_WMRS`: PRECHARGE ALL, 8× AUTO REFRESH,
  MODE REGISTER with `CL<<4`) and periodic **auto-refresh** (`ref_timer`/
  `ref_due`/`S_WRFC`).
- The operating FSM (`S_IDLE`, `S_WRCD`, `S_WCL`, `S_RDPRE`, `S_WWR`) latches all
  necessary values into `lat_*` at ACTIVE and accesses the column `T_RCD` later.
- The **write beat** writes byte-accurately via `sd_dqm = ~wmask` – **without** the
  32↔16 bridge and **without** read-modify-write.
- Pitfalls: the **`armed`** handshake flag, the exact **CAS tap** in `S_WCL`,
  `REF_INTERVAL`, and the sim-vs-die parameters.
- Verified against `sdram32_model.v` (**25/25**) and **validated on the real GW2AR
  die** (silicon).

Theory and timing for this code are in [Chapter 13](13-sdram.md) and
[Deep Dive V3](V3-sdram-timing.md).

---

*Continue with [K7 – Code Walkthrough: the SoC Top and the Bus Fabric](K7-code-soc-top.md).*
