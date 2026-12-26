# V11 – An SD Block Read (CMD17) Clock by Clock

[Chapter K8](K8-code-sd-fat.md) did the **code walkthrough**: how the RISC-V
initializes the SD card, fetches a block and mounts FAT on it. Here we are *not*
going over the mount logic again, but the level beneath it: the **SPI timing, clock
by clock**. We watch how the byte engine in `src/cores/sd_spi.v` generates a
falling and a rising edge, when it drives `mosi` and when it samples `miso` – and
follow a complete CMD17 from the first command bit to the last discarded CRC byte.

All signal and state names in this chapter appear exactly like this in the real
source. Anyone who wants to map them is best off keeping `sd_spi.v` open alongside.

## V11.1 SPI mode 0: the rules of the game

The core talks to the card in **SPI mode 0** (CPOL=0, CPHA=0). This means:

- `sck` **rests low**. Each bit consists of two half-bits: first `sck` goes
  **high** (rising edge), then back **low** (falling edge).
- `miso` is **sampled** (read in) on the **rising** edge.
- The next `mosi` bit is **output** on the **falling** edge (so that it is
  reliably stable for the next rising edge).
- Transmission is **MSB first**.

A half-bit lasts **`DIV` system clocks**. The module header sets the divider as a
parameter:

```verilog
module sd_spi #(parameter DIV = 34) (
```

At 27 MHz and `DIV=34` this gives an SPI clock frequency of

```
   f_sck = f_clk / (2 · DIV) = 27 MHz / 68 ≈ 397 kHz
```

i.e. just below the 400 kHz that a fresh card tolerates at most during init
([K8.1](K8-code-sd-fat.md)). `DIV` is a synthesis constant – after init the core
does **not** switch to a faster clock, so the entire block read runs at ~400 kHz.
That is slow, but robust and entirely sufficient for a home-built design.

## V11.2 The byte engine in detail

At the bottom of the module sits the state machine that sends **exactly one byte**
and simultaneously receives one (SPI is full duplex). This is the entire clock
generator:

```verilog
always @(posedge clk) begin
    bdone <= 1'b0;
    if (bstart) begin
        shreg <= bstart_tx; mosi <= bstart_tx[7];
        bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; sck <= 1'b0; brun <= 1'b1;
    end else if (brun) begin
        if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
        else begin
            bdiv <= DIV[15:0]-16'd1;
            if (!sck) begin
                sck <= 1'b1; shreg <= {shreg[6:0], miso};   // rising edge: sample
            end else begin
                sck <= 1'b0;
                if (bbit == 4'd1) begin
                    brun <= 1'b0; bdone <= 1'b1; rxb <= shreg; mosi <= 1'b1;
                end else begin
                    bbit <= bbit - 4'd1; mosi <= shreg[7];
                end
            end
        end
    end
end
```

We go through the registers one by one:

| Signal | Role |
|--------|------|
| `bstart` | one-clock pulse: "start a new byte" (the byte to send is in `bstart_tx`) |
| `shreg` | 8-bit shift register: shifts received `miso` bits in, outputs send bits at the top |
| `bbit` | bit counter, counts down from 8 |
| `bdiv` | half-bit clock counter, counts from `DIV-1` to 0 |
| `brun` | 1 while the transfer is running |
| `bdone` | one-clock acknowledgement "byte done" |
| `rxb` | the completely received byte (taken from `shreg` at `bdone`) |

**The starting shot** (`bstart`): `shreg` is loaded with the send byte, and the top
bit `bstart_tx[7]` goes **immediately** to `mosi` – that is the first MSB, before
`sck` has moved (mode 0: the first bit is already there before the first rising
edge). `bbit` is set to 8, `bdiv` to `DIV-1`, `sck` explicitly to 0, `brun` to 1.

**The counting down** (`bdiv`): As long as `bdiv != 0`, it is only decremented –
these are the `DIV-1` "idle clocks" of a half-bit. Only when `bdiv == 0` does an
edge happen, and `bdiv` is reloaded with `DIV-1`. So **every half-bit costs exactly
`DIV` clocks**.

**The rising edge** (`if (!sck)`): `sck` goes to 1, and in the same clock `miso` is
shifted in at the bottom of the shift register: `shreg <= {shreg[6:0], miso}`. This
is the **sampling**.

**The falling edge** (`else`): `sck` goes to 0. If this is the last falling edge
(`bbit == 4'd1`), the byte ends: `brun` falls, `bdone` pulses for one clock, the
result `shreg` moves to `rxb`, and `mosi` goes to idle at 1. Otherwise `bbit` is
decremented and the **next send bit** `shreg[7]` is put on `mosi`.

💡 **Why `shreg[7]` fits after shifting:** Shifting at the rising edge moves the
send byte to the left; the next bit to be output thus slides to position 7. At the
falling edge it is then ready as `shreg[7]` – one register, two jobs (sending and
receiving).

## V11.3 Timing of a single byte

This is what a byte looks like on the three lines (shown schematically with a short
half-bit; in reality it is `DIV` clocks per half-bit):

```
            │ Bit7 │ Bit6 │ Bit5 │ ... │ Bit0 │
   sck    __│▔▔│__│▔▔│__│▔▔│__   ...   __│▔▔│____
            ▲  ▼  ▲  ▼  ▲  ▼               ▲  ▼
            │  │  │  │                        └ letzte fallende Flanke: bdone=1, rxb<=shreg
   mosi   ──X────X────X──  ...        treibt an jeder fallenden Flanke das nächste Bit
            ▲(bstart: Bit7 schon da)
   miso   ───⟨d7⟩─⟨d6⟩─⟨d5⟩  ...      abgetastet an jeder steigenden Flanke (▲)
   bdiv     D-1→0 D-1→0 ...           je DIV Takte zwischen den Flanken
```

Legend: `▲` = rising edge (`miso` → `shreg`), `▼` = falling edge
(`mosi` ← `shreg[7]`).

**Clock budget of one byte:** 8 bits × 2 half-bits × `DIV` clocks = **16·DIV
clocks**, plus the one `bstart` clock for loading. With `DIV=34` that is about 544
clocks per byte.

## V11.4 CMD17 as a timing trace, clock by clock

Now the whole read operation. CMD17 is triggered in `S_IDLE` (the setup is in
[K8.4](K8-code-sd-fat.md) – here we only follow *when* which byte goes over the
line):

```verilog
end else if (read_start && ready) begin
    busy <= 1'b1; error <= 1'b0; pending_rd <= 1'b1;
    start_cmd(8'd17, blk, 8'hFF, S_RD);
end
```

`start_cmd` assembles the 6-byte command and pulls `cs` low:

```verilog
task start_cmd(input [7:0] c, input [31:0] arg, input [7:0] crc, input [5:0] nxt);
    begin
        cmd <= {2'b01, c[5:0], arg, crc};   // start bit 0, transmit 1, 6-bit index
        ci <= 3'd0; retst <= nxt; st <= S_CMD; cs <= 1'b0;
    end
endtask
```

The timeline – each line is a whole byte transfer (about 16·DIV clocks each of the
engine from V11.2):

```
   Phase          State       bstart_tx   What happens on the bus
   ─────────────  ──────────  ──────────  ───────────────────────────────────
   Command 1/6    S_CMD       0x51        0x40|17 = index 17, start bits 01
   Command 2/6    S_CMD       blk[31:24]  argument MSB
   Command 3/6    S_CMD       blk[23:16]
   Command 4/6    S_CMD       blk[15:8]
   Command 5/6    S_CMD       blk[7:0]    argument LSB
   Command 6/6    S_CMD       0xFF        CRC dummy (SPI: irrelevant)
   R1 poll        S_R1        0xFF        read until rxb[7]==0 (MSB=0)  ──┐
   R1 poll        S_R1        0xFF        ... possibly several filler bytes │ up to 10×
   Token search   S_RDTOKEN   0xFF        read until rxb==0xFE  ─────────┤
   Token search   S_RDTOKEN   0xFF        ... card access time           │ up to 65536×
   Data byte 0    S_RDDATA    0xFF        rxb → buffer[0]
   Data byte 1    S_RDDATA    0xFF        rxb → buffer[1]
    ...                                   ...
   Data byte 511  S_RDDATA    0xFF        rxb → buffer[511]
   CRC 1/2        S_RDDATA    0xFF        read, discarded (dcount==512)
   CRC 2/2        S_RDDATA    0xFF        read, discarded → cs=high, S_DONE
```

During all these bytes `mosi` stays practically at `0xFF` (when reading, the host
sends only filler bytes and thereby clocks the data out of the card). The command
itself is shifted out byte by byte from the shift register `cmd` by `S_CMD`:

```verilog
S_CMD: if (!brun && !bstart) begin
    bstart <= 1'b1; bstart_tx <= cmd[47:40];
    cmd <= {cmd[39:0], 8'hFF};
    if (ci == 3'd5) begin st <= S_R1; rtry <= 4'd0; end
    else ci <= ci + 3'd1;
end
```

Worth noting: `cmd` shifts up by 8 bits after each byte and pulls in `0xFF` at the
bottom – so the next byte to send is always in `cmd[47:40]`.

After the 6th byte (`ci == 5`) it proceeds to `S_R1`. There it polls until a byte
with **MSB=0** arrives – that is `R1`:

```verilog
S_R1: if (bdone) begin
    if (!rxb[7]) begin r1 <= rxb; st <= retst; end
    else if (rtry == 4'd9) begin st <= S_ERR; end
    else begin rtry <= rtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end else if (!brun && !bstart && rtry == 4'd0) begin
    bstart <= 1'b1; bstart_tx <= 8'hFF;          // kick off the first read byte
end
```

`retst` was set to `S_RD` by `start_cmd` – so after a valid `R1` it continues
there.

### The transition into the data stream

```verilog
S_RD: if (r1 == 8'h00) begin st <= S_RDTOKEN; tokto <= 16'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; end
      else st <= S_ERR;
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; dcount <= 10'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; cbuf_we <= 1'b0; end
    else if (tokto == 16'hFFFF) st <= S_ERR;
    else begin tokto <= tokto + 16'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end
S_RDDATA: if (bdone) begin
    if (dcount < 10'd512) begin
        cbuf_addr <= dcount[8:0]; cbuf_din <= rxb; cbuf_we <= 1'b1;
        dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF;
    end else if (dcount == 10'd512) begin
        cbuf_we <= 1'b0; dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; // CRC1
    end else begin
        cbuf_we <= 1'b0; cs <= 1'b1; pending_rd <= 1'b0; st <= S_DONE;              // CRC2 discarded
    end
end
```

As a Mermaid diagram of the flow (one edge = one completed byte, i.e. one
`bdone`):

```mermaid
stateDiagram-v2
    [*] --> S_CMD: read_start, cs=0
    S_CMD --> S_CMD: byte 1..5 (index+argument)
    S_CMD --> S_R1: after 6th byte (CRC dummy)
    S_R1 --> S_R1: rxb[7]==1 (filler byte 0xFF)
    S_R1 --> S_RD: rxb[7]==0 (R1 valid)
    S_RD --> S_RDTOKEN: r1==0x00
    S_RD --> S_ERR: r1!=0
    S_RDTOKEN --> S_RDTOKEN: rxb!=0xFE (card still 0xFF)
    S_RDTOKEN --> S_RDDATA: rxb==0xFE (data token!)
    S_RDTOKEN --> S_ERR: tokto==0xFFFF (timeout)
    S_RDDATA --> S_RDDATA: dcount<512 (buffer[dcount]<=rxb)
    S_RDDATA --> S_RDDATA: dcount==512 (discard CRC1)
    S_RDDATA --> S_DONE: dcount==513 (CRC2, cs=1)
    S_DONE --> [*]: busy=0
```

## V11.5 The buffer write-port multiplexer

The 512-byte buffer is a plain block RAM. Its **write port is multiplexed**: during
block reads (`busy`) the controller writes, otherwise the host:

```verilog
reg  [7:0] buffer [0:511];
reg  [8:0] cbuf_addr;
reg  [7:0] cbuf_din;
reg        cbuf_we;
wire [8:0] w_addr = busy ? cbuf_addr : host_waddr;
wire       w_we   = busy ? cbuf_we   : host_we;
wire [7:0] w_din  = busy ? cbuf_din  : host_wdata;
reg  [7:0] b_dout;
always @(posedge clk) begin
    if (w_we) buffer[w_addr] <= w_din;
    b_dout <= buffer[cbuf_addr];
end
assign host_rdata = buffer[host_raddr];
```

As long as `busy` is set – which is the case during the entire CMD17 –
`w_addr`/`w_we`/`w_din` belong to the controller: `cbuf_we` from `S_RDDATA`
switches the write on, `cbuf_addr=dcount` selects the cell, `cbuf_din=rxb` supplies
the data byte. The host cannot write to the same port during this time – it reads
its block only after `busy` has fallen anyway.

**The `b_dout` latency.** The registered read port `b_dout <= buffer[cbuf_addr]`
delivers the buffer byte **one clock later** than the address is applied. For block
reading this is irrelevant – we only *write*. `b_dout` is only needed when
**writing** (CMD24, `S_WRDATA`), where the comment in the code expressly accounts
for the latency:

```verilog
bstart <= 1'b1; bstart_tx <= b_dout;               // buffer byte (1 clock latency ok)
cbuf_addr <= dcount[8:0] + 9'd1;
```

Remember: only the host reads **asynchronously** (`host_rdata =
buffer[host_raddr]`, a pure `assign`); the controller read port is **registered**
and lags one clock behind.

## V11.6 ⚠️ The 1-byte pipeline and the "byte offset"

Here lurks the finest timing subtlety of the entire core. Look closely at the
moment the token is recognized:

```verilog
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; ... bstart <= 1'b1; bstart_tx <= 8'hFF; ... end
```

In the clock in which `bdone` pulses and `rxb == 0xFE`, the token byte has
**already been read**. In the same clock, however, `bstart` is already set for the
**next** byte. So there is always exactly **one byte "in the pipeline"**: when the
next `bdone` arrives, `rxb` no longer contains the token but the **first data
byte** – and `S_RDDATA` correctly stores it into `buffer[0]`. Every `bdone` means:
"the byte just *finished* is in `rxb`, and the *next* one is already running."

```
   Zustand     bdone-Ereignis      rxb-Inhalt      Aktion
   ──────────  ──────────────────  ──────────────  ─────────────────────────
   S_RDTOKEN   (Token angekommen)  0xFE            erkannt → nächstes Byte anstoßen
   S_RDDATA    (1. Byte fertig)    Datenbyte 0     buffer[0] <= rxb, Byte anstoßen
   S_RDDATA    (2. Byte fertig)    Datenbyte 1     buffer[1] <= rxb, Byte anstoßen
    ...                            ...             ...
```

This one-byte shift is **intended and correct** – but exactly such "byte-offset"
sequences are the classic source of errors. On the first pass, the **simulation
model** `sd_model_multi.v` answered with a one-byte offset: it assembled the CMD17
argument from the **wrong** command bytes (bytes 1..3 plus the CRC byte instead of
bytes 1..4). With `blk=0` it therefore read `cmd_arg = 0x000000FF = 255` – i.e.
**block 255** instead of block 0, the read path delivered an empty sector, and the
mount failed. The complete debugging is in [K8.11](K8-code-sd-fat.md) (the
`cmd_arg` bug) and in the debug chapter [S9](S9-simulation-debugging.md).

💡 **The lesson for timing:** An SD read path is full of "natural" one-byte
offsets – between command and `R1`, between token and first byte, between address
and registered `b_dout`. All are handled correctly in the core. A *wrong* offset
(like the one in the model) looks almost identical and only shows up in
interaction. That is why every byte step is counted so meticulously here.

## V11.7 Worked example: how long does a block take?

Now the hands-on question: how long does a 512-byte block read take at `DIV=34` and
27 MHz?

Per byte the engine costs (V11.3):

```
   Clocks/byte ≈ 8 bits · 2 half-bits · DIV = 8 · 2 · 34 = 544 clocks
```

For the pure data stream (512 data + 2 CRC = 514 bytes):

```
   Clocks(data) = 514 · 544 ≈ 279,616 clocks
   Time         = 279,616 / 27,000,000 Hz ≈ 10.4 ms
```

On top comes the small command preamble: 6 command bytes + typically 1–2 `R1`
filler bytes + a few token filler bytes, so roughly 10–20 bytes ≈ 0.3–0.5 ms. The
card access time (`S_RDTOKEN` waits for `0xFE`) amounts, depending on the card, to
a few hundred more microseconds.

**Result:** A block read takes about **10.5–11 ms**, entirely dominated by the data
stream at ~400 kHz. As a rule of thumb:

```
   t_block ≈ (bytes · 8 · 2 · DIV) / f_clk
```

This explains why the naive "one block per FAT access" approach does not set the
world on fire: with 512 bytes of payload and ~11 ms, that amounts to just under
**47 kB/s**. For mounting a `HELLO.TXT` that is entirely enough; for large amounts
of data, a smaller `DIV` (faster SPI clock after init) or the native SD 4-bit bus
would be the next step.

📐 **Checking the formula:** `f_sck = f_clk/(2·DIV)`, and a byte is 8 bits, so
`t_byte = 8/f_sck = 8·2·DIV/f_clk` – exactly the clocks/byte from above. The
formula is just the engine time, viewed once from the clock side and once from the
bit-rate side.

## V11.8 Summary

- The core runs **SPI mode 0**: `sck` rests low, `miso` is sampled on the
  **rising** edge, `mosi` is driven on the **falling** edge, MSB first.
- One half-bit = **`DIV` clocks**; the byte engine (`shreg`, `bbit`, `bdiv`, `brun`,
  `bdone`, `rxb`) costs **16·DIV clocks** per byte.
- CMD17 runs as a fixed byte sequence: **6 command bytes → poll `R1` → wait for
  `0xFE` → 512 data bytes → discard 2 CRC bytes** (`S_CMD`/`S_R1`/`S_RD`/
  `S_RDTOKEN`/`S_RDDATA`).
- The buffer write port is **multiplexed** (`busy ? cbuf : host`); the controller
  read port `b_dout` is **registered** (1 clock latency), the host reads
  **asynchronously**.
- Between token detection and the first data byte lies a **1-byte pipeline** –
  intended in the core, but exactly the sort of offset that once made the model read
  `blk=255` instead of `blk=0`.
- **Calculation:** ~544 clocks/byte, ~514 bytes → ~10.5 ms per block (~47 kB/s) at
  `DIV=34` and 27 MHz.

## V11.9 Appendix: The init sequence byte by byte

Before a CMD17 may run at all, the card must be **initialized**. K8.3 showed the
state machine; here we count through the init as meticulously as the block access
above – each command is again a 6-byte sequence over the byte engine from V11.2.

**Phase 0 – wake-up.** Before the very first command, `S_PWR` holds `cs=high` and
shifts **≥ 10 filler bytes `0xFF`** (= 80 clocks, more than the required 74). Only
this moves the card from native SD into **SPI mode**. Without these clocks the card
answers nothing at all.

```
   cs=high, mosi=0xFF ×10   →   ≥ 74 clocks   →   card now listens for SPI commands
```

**Phases 1–5 – the command sequence.** Each row is a complete 6-byte command
(byte 0 = `0x40|index`, bytes 1..4 = argument MSB→LSB, byte 5 = CRC7+stop bit),
followed by the `R1` byte (and for CMD8/CMD58 further response bytes):

| Phase | Command | Byte 0 | Argument (bytes 1..4) | Byte 5 (CRC) | Expectation | Additional response |
|-------|---------|--------|-----------------------|--------------|-------------|---------------------|
| 1 | **CMD0** (GO_IDLE) | `0x40` | `00 00 00 00` | **`0x95`** | `R1 = 0x01` (idle) | — |
| 2 | **CMD8** (SEND_IF_COND) | `0x48` | `00 00 01 AA` | **`0x87`** | `R1 = 0x01` | skip 4 bytes **R7** (echo `…01AA`) |
| 3 | **CMD55** (APP_CMD) | `0x77` | `00 00 00 00` | `0xFF` | `R1 = 0x01` | — (prefix for ACMD) |
| 4 | **ACMD41** (OP_COND) | `0x69` | `40 00 00 00` | `0xFF` | `R1 = 0x00` done, otherwise `0x01` → **repeat CMD55+ACMD41** | — |
| 5 | **CMD58** (READ_OCR) | `0x7A` | `00 00 00 00` | `0xFF` | `R1 = 0x00` | skip 4 bytes **OCR** (card type, CCS bit) |

💡 The value `byte 0 = 0x40 | index` results from start bit `0` + transmit bit `1` +
6-bit index. CMD17 is therefore `0x40|17 = 0x51` (as in the trace in V11.4), CMD0 is
`0x40`, ACMD41 is `0x40|41 = 0x69`.

⚠️ Only **CMD0** (`0x95`) and **CMD8** (`0x87`) carry a *real* CRC7 – in SPI mode
CRC checking is off afterwards, and `0xFF` suffices as a dummy. These two values are
hard-coded in the code because the card still checks them before switching over.

⚠️ **ACMD41 is a wait loop.** The card needs several milliseconds for its internal
initialization and answers with `R1=0x01` until then. The state machine counts up
`a41to` and sends **CMD55+ACMD41 again** until `R1=0x00` arrives (see K8.3). The
`arg=0x40000000` sets **HCS=1** ("host understands block addressing") – only then
does an SDHC card report itself as SDHC.

## V11.10 The R1 response byte – bit by bit

After every command the card sends filler bytes `0xFF` until a byte with **MSB = 0**
arrives. This byte is **R1** – the central status byte in SPI mode. This is exactly
what `S_R1` polls for (`if (!rxb[7]) …`):

| Bit | Value | Name | Meaning |
|-----|-------|------|---------|
| 7 | `0x80` | (always 0) | start marker – this is how the code recognizes the R1 at all |
| 6 | `0x40` | Parameter Error | argument outside the valid range |
| 5 | `0x20` | Address Error | address not aligned |
| 4 | `0x10` | Erase Sequence Error | error in the erase sequence |
| 3 | `0x08` | CRC Error | CRC of the command wrong |
| 2 | `0x04` | Illegal Command | command not allowed in this state |
| 1 | `0x02` | Erase Reset | erase sequence interrupted |
| 0 | `0x01` | **In Idle State** | card still in init (expected after CMD0) |

Two values you must know by heart:

- **`R1 = 0x01`** – "idle": correct directly after CMD0 and while ACMD41 is still
  running.
- **`R1 = 0x00`** – "ready": all error bits 0 **and** no longer idle. This is the
  condition `S_IDONE` (ACMD41 done) and `S_RD` (CMD17 accepted) wait for.

🔧 Every set bit except `0x01` is a real error. `R1 = 0x05` (`Illegal Command` +
`Idle`) after CMD8, for example, means "card does not understand CMD8" – a sign of a
very old SDv1 card.

## V11.11 SDHC vs. SDSC: block number or byte address

The addressing in CMD17/CMD24 depends on the **card type** – determined by the
**CCS bit** (Card Capacity Status) in the OCR that CMD58 returns:

| Type | Capacity | CCS (OCR bit 30) | Addressing in CMD17/24 | Argument for block *n* |
|------|----------|------------------|------------------------|------------------------|
| **SDSC** (standard) | ≤ 2 GB | 0 | **byte-addressed** | `n * 512` |
| **SDHC/SDXC** | > 2 GB | 1 | **block-addressed** (block number) | `n` |

📐 In CMD17 the core simply passes `blk` on as the argument (`start_cmd(8'd17, blk,
…)`, V11.4) – i.e. the **block number**. This is the **SDHC convention**. For an old
SDSC card one would have to send `blk*512`; since practically every ≥ 4 GB microSD
is SDHC, block addressing is the right and only variant used in the project. The OCR
from CMD58 is read in by the core, but **skipped** (`S_I58` → `S_RDY2`) – the core
relies on a modern card being SDHC.

💡 Good to know for troubleshooting: if an SDSC card were inserted by mistake, every
block access would be "slipped" by a factor of 512 – block 0 would still be right
(0·512 = 0), but block 1 would already be interpreted as byte address 1 and read the
same sector. A classic "everything-twice" pattern.

## V11.12 Troubleshooting: SPI timing & block access

| Symptom | Probable cause | Check / remedy |
|---------|----------------|----------------|
| Card never answers (only `0xFF`) | wake-up clocks missing / `cs` low during init | `S_PWR` must shift ≥ 10×`0xFF` with `cs=high` (74-clock rule) |
| CMD0 returns no `R1=0x01` | wrong CRC7, clock too fast, `MISO` floating | CRC `0x95` fixed; `DIV` large enough (≤ 400 kHz); pull-up on `MISO` |
| ACMD41 never becomes `0x00` | timeout too small, HCS not set | `a41to` loop long enough; `arg=0x40000000` (HCS=1); CMD55 before it |
| `S_RDTOKEN` runs into timeout | card never sends `0xFE` | wait for the card access time (`tokto` up to `0xFFFF`); check wiring/clock |
| Data bytes shifted by 1 | faulty byte offset (not the intended one from V11.6) | count every `bdone` step; token byte is read *before* `buffer[0]` |
| Block access far too slow | `DIV` not reduced after init | intentional (robust); for throughput smaller `DIV` or SD 4-bit bus (V11.7) |
| Reads wrong block (e.g. 255) | argument built from CRC byte | argument = command bytes 1..4 (K8.11, V11.6) |
| Writing fails (CMD24) | data-response nibble ≠ `0x05`, busy not awaited | check `(rxb & 0x1F)==0x05`; wait for `S_WRBUSY` until `0xFF` (K8.5) |

---

*See also the code/mount walkthrough [K8 – SD Card & FAT Mount in Code](K8-code-sd-fat.md),
the debugging in [S9 – Simulation & Debugging](S9-simulation-debugging.md) and
the related memory timing in [Deep Dive V3 – SDRAM Timing in Detail](V3-sdram-timing.md).*
