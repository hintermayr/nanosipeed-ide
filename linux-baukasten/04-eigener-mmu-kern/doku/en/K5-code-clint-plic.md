# K5 – CLINT & PLIC in code

In [Chapter 12](12-clint-plic.md) we went through the **theory** of the two
interrupt blocks: the CLINT does the timer and the
software interrupt, the PLIC collects and prioritizes the external sources.
Now we look at the **real source texts** – `clint.v` and `plic.v`,
register by register, signal by signal. Both modules are deliberately kept tiny
(together under 120 lines of Verilog), but complete enough that
firmware and the Linux kernel run with them.

💡 This chapter is the **code walkthrough**. If you want to know *why* there are
MTIP, MSIP and MEIP at all, first read [Chapter 12](12-clint-plic.md).
Here it is about the *how* in hardware.

---

## K5.1 The CLINT – module header

```verilog
module clint (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,        // 1-Takt-Schreibstrobe (Zugriff in CLINT-Bereich)
    input  wire [31:0] addr,       // volle Adresse (nur untere Bits relevant)
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,      // kombinatorisch
    output wire        mtip,       // -> irq_timer
    output wire        msip_o      // -> irq_soft
);
```

The CLINT (**Core-Local Interruptor**) has toward the outside only a narrow
register bus (`wen/addr/wdata/rdata`) and **two interrupt lines**:
`mtip` (Machine Timer Interrupt Pending) and `msip_o` (Machine Software
Interrupt Pending). The comments already reveal where they go: `mtip`
is later connected at the core as `irq_timer`, `msip_o` as `irq_soft`
(→ [K5.8](#k58-anbindung-an-die-cpu-mtipmsipmeip)).

`rdata` is declared as `reg`, but is produced in an `always @*` block –
the read data is therefore purely **combinatorial** (no wait clock).

## K5.2 The CLINT registers

```verilog
    reg [63:0] mtime, mtimecmp;
    reg        msip;
    wire [15:0] off = addr[15:0];
    initial begin mtime=0; mtimecmp=64'hFFFFFFFFFFFFFFFF; msip=0; end
```

Three state registers, no more does a CLINT need:

| Register | Width | Meaning |
|----------|--------|-----------|
| `mtime`    | 64 bit | free-running machine time counter |
| `mtimecmp` | 64 bit | compare value; timer IRQ as soon as `mtime` reaches it |
| `msip`     | 1 bit  | software interrupt flag (set by the CPU itself) |

The **offset** `off` is the lower 16 address bits. The base address (in the SoC
`0x0201_0000`, see [K5.8](#k58-anbindung-an-die-cpu-mtipmsipmeip)) is not
evaluated here at all – the address decoding higher up in the SoC has already
selected the block, the CLINT only looks at the offset.

📐 The memory map is modeled on **QEMU/SiFive** (relative to the base):

| Offset   | Register        | Access |
|----------|-----------------|---------|
| `0x0000` | `msip`          | R/W (only bit 0) |
| `0x4000` | `mtimecmp[31:0]`  | R/W |
| `0x4004` | `mtimecmp[63:32]` | R/W |
| `0xBFF8` | `mtime[31:0]`     | R/W |
| `0xBFFC` | `mtime[63:32]`    | R/W |

⚠️ **The most important pitfall is already in the `initial` block:** `mtimecmp` is initialized to
`64'hFFFFFFFFFFFFFFFF` (all ones). This is **intentional** – in
practice `mtime` never gets that big, so the timer IRQ does **not** fire before
the firmware writes a real compare value. If `0` stood here,
`mtime >= mtimecmp` would already be true in the first clock and the core would immediately run into a
timer interrupt loop, even before a handler is installed at all.

## K5.3 mtime counts, register writing

```verilog
    always @(posedge clk) begin
        if (!resetn) begin mtime<=0; mtimecmp<=64'hFFFFFFFFFFFFFFFF; msip<=0; end
        else begin
            mtime <= mtime + 64'd1;
            if (wen) case (off)
                16'h0000: msip <= wdata[0];
                16'h4000: mtimecmp[31:0]  <= wdata;
                16'h4004: mtimecmp[63:32] <= wdata;
                16'hBFF8: mtime[31:0]  <= wdata;   // (gewinnt gegen +1 bei gleichzeitigem Schreiben)
                16'hBFFC: mtime[63:32] <= wdata;
                default: ;
            endcase
        end
    end
```

The whole clocked part is a three-liner with `case`:

- **`mtime <= mtime + 64'd1;`** – the counter increments by **1 every clock**.
  On real hardware `mtime` thus ticks with the system clock (for QEMU/SiFive
  it would be 1 MHz); for the simulation "1 per clock" is deliberately chosen fast,
  so that timer tests do not need millions of clocks.
- **Write accesses** (`wen`) land via the offset in the matching register.
  Only `msip` takes just `wdata[0]`, the others each a 32-bit half of the
  64-bit value.

💡 Note the line `16'hBFF8: mtime[31:0] <= wdata;`: if the firmware writes
`mtime` in the same clock in which the `+1` would also happen, **the
write value wins** – both assignments concern `mtime`, and in Verilog
the later non-blocking assignment in the same `always` block overrides
the earlier one. `mtime` is therefore settable by the firmware (e.g. zeroing the time).

## K5.4 Read path and interrupt generation

```verilog
    always @* case (off)
        16'h0000: rdata = {31'd0, msip};
        16'h4000: rdata = mtimecmp[31:0];
        16'h4004: rdata = mtimecmp[63:32];
        16'hBFF8: rdata = mtime[31:0];
        16'hBFFC: rdata = mtime[63:32];
        default:  rdata = 32'd0;
    endcase
    assign mtip   = (mtime >= mtimecmp);
    assign msip_o = msip;
```

The read `case` mirrors the write side exactly: the same offsets, the same
registers. `msip` comes back zero-extended as bit 0.

The two **last lines are the actual heart of the timer**:

- **`assign mtip = (mtime >= mtimecmp);`** – a purely combinatorial
  comparison. As soon as the free-running counter reaches or
  exceeds the compare value, `mtip` goes to 1 and stays there until the firmware
  **raises** `mtimecmp` (not, say, clears a flag!). That is exactly how
  the RISC-V specification demands it: MTIP is a *level* signal, not a buffered flag.
- **`assign msip_o = msip;`** – the software interrupt is simply the
  `msip` bit directly. The CPU sets it itself via a store to offset `0x0000`
  (or clears it again).

🔧 **This is how you clear a timer interrupt correctly:** in the handler the
firmware writes a *new, larger* `mtimecmp` (`mtime + interval`). Thereby
`mtime >= mtimecmp` becomes false again, `mtip` falls, and the next tick comes
only after the interval. This is the classic "periodic tick" pattern.

### From the counter to the CPU trap

```mermaid
flowchart TD
    A["clock: mtime <= mtime + 1"] --> B{"mtime >= mtimecmp ?"}
    B -- "no" --> A
    B -- "yes" --> C["assign mtip = 1"]
    C --> D["SoC wiring: mtip -> irq_timer"]
    D --> E["CPU: mip bit 7 (MTIP) = 1 mirrored"]
    E --> F{"mstatus.MIE and mie.MTIE set?"}
    F -- "no" --> E
    F -- "yes" --> G["trap: PC -> mtvec, mcause = timer IRQ"]
    G --> H["handler: mtimecmp = mtime + interval"]
    H --> I["mtip falls back to 0"]
    I --> A
```

---

## K5.5 The PLIC – module header and registers

```verilog
module plic (
    input  wire        clk,
    input  wire        resetn,
    input  wire        ren,        // 1-Takt-Lesestrobe (für Claim-Seiteneffekt)
    input  wire        wen,        // 1-Takt-Schreibstrobe
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire [7:1]  src,        // externe Interrupt-Leitungen (Pegel)
    output wire        meip        // -> irq_ext
);
    reg [7:1] pending, enable;
    reg [2:0] prio [1:7];
    reg [2:0] threshold;
    reg [7:1] src_q;
    integer k;
    wire [23:0] off = addr[23:0];
```

The PLIC (**Platform-Level Interrupt Controller**) is laid out for **one context**:
hart 0 in M-mode. Accordingly there is only **one** output line
`meip` (Machine External Interrupt Pending → later `irq_ext`). New compared to
the CLINT is the separate **read strobe `ren`**: on the PLIC, reading has a
*side effect* (the claim, → [K5.7](#k57-claimcomplete-im-code)), so the
block must know the read access as an event.

The sources `src[7:1]` are **7 level lines** (source 0 does not exist on a PLIC
per specification). The registers:

| Register    | Width    | Meaning |
|-------------|-----------|-----------|
| `pending`   | bit 1..7  | is a source pending? |
| `enable`    | bit 1..7  | is the source enabled for the context? |
| `prio[1:7]` | 3 bit each  | priority of each source (0 = off) |
| `threshold` | 3 bit     | threshold; only `prio > threshold` counts |
| `src_q`     | bit 1..7  | **delayed** source levels (for edge detection) |

`off` here is the lower **24** address bits – the PLIC address space is larger
(standard layout), the base in the SoC is `0x0C00_0000`.

📐 Memory map (relative to the base, modeled on the standard layout):

| Offset              | Register               | Access |
|---------------------|------------------------|---------|
| `0x000004 + 4*id`   | `priority[id]`         | R/W (id = 1..7) |
| `0x001000`          | `pending` (bits 1..7)  | R |
| `0x002000`          | `enable` (bits 1..7)   | R/W |
| `0x200000`          | `threshold`            | R/W |
| `0x200004`          | `claim` (read) / `complete` (write) | R/W |

## K5.6 The priority selection and `meip`

```verilog
    // höchstpriore anstehende & freigegebene Quelle über Schwelle
    reg [3:0] best; reg [2:0] bestp;
    always @* begin
        best = 4'd0; bestp = 3'd0;
        for (k=1;k<=7;k=k+1)
            if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp))
                begin best = k[3:0]; bestp = prio[k]; end
    end
    assign meip = (best != 4'd0);
```

This is the **arbiter** of the PLIC, completely combinatorial. A loop runs over all seven
sources and searches for the source that **simultaneously**:

1. is pending (`pending[k]`),
2. is enabled (`enable[k]`),
3. is above the threshold (`prio[k] > threshold`) **and**
4. has higher priority than the best so far (`prio[k] > bestp`).

`best` is in the end the number of the winning source (0 = none), `bestp` its
priority. Because `>` (not `>=`) is compared, on a tie the
**smaller** source number wins – it is run through first and is not displaced
by a later one of equal height.

💡 **`assign meip = (best != 4'd0);`** is the whole interrupt logic toward
the outside: if there is *any* winning source, the PLIC reports an external
interrupt to the CPU. `best` serves at the same time as the **claim ID** (→ below).

## K5.7 Gateways, edges, claim/complete in code

```verilog
    always @(posedge clk) begin
        if (!resetn) begin pending<=0; enable<=0; threshold<=0; src_q<=0; end
        else begin
            src_q <= src;
            for (k=1;k<=7;k=k+1)
                if (src[k] && !src_q[k]) pending[k] <= 1'b1;   // steigende Flanke
            if (wen) begin
                if (off>=24'h000004 && off<=24'h00001C) prio[off[4:2]] <= wdata[2:0];
                else if (off==24'h002000) enable    <= wdata[7:1];
                else if (off==24'h200000) threshold <= wdata[2:0];
                // 0x200004 complete: kein Effekt (Gateway re-armt über Quellflanke)
            end
            if (ren && off==24'h200004 && best!=4'd0) pending[best] <= 1'b0; // Claim
        end
    end
```

Here the actual dynamics happen. Four things in sequence:

- **Edge detection (gateway):** `src_q <= src;` remembers the source levels from the
  previous clock. If a source is now 1, but was still 0 a moment ago
  (`src[k] && !src_q[k]`), then that is a **rising edge** → `pending[k]`
  is set. Thus a sustained level becomes exactly **one** pending
  interrupt that stays stored until the claim.
- **`priority` writing:** `off[4:2]` is the source ID. For offset `0x04`
  `off[4:2] = 1`, for `0x08 = 2` … for `0x1C = 7` – exactly the formula
  `0x000004 + 4*id` from the table, read backwards.
- **`enable` / `threshold`** are taken directly from `wdata`.
- **Claim:** `if (ren && off==24'h200004 && best!=4'd0) pending[best] <= 1'b0;`
  – if the claim register is **read** and there is a winner, then
  exactly its `pending` bit is **cleared**. The read *delivers* the ID (next
  block) and *acknowledges* it in one go.

⚠️ **Complete is deliberately a no-op.** Writing to `0x200004`
(complete) has *no* effect here (see the comment in the code). In this
simplified PLIC the gateway "re-arms" solely via a new **source edge** –
there is no second gateway state that complete would have to reset. The
firmware writes complete anyway (that is what the PLIC protocol wants), only
nothing further happens in the hardware. That suffices as long as the source actually
goes back to 0 between two interrupts.

```verilog
    always @* begin
        rdata = 32'd0;
        if      (off==24'h001000) rdata = {24'd0, pending, 1'b0};
        else if (off==24'h002000) rdata = {24'd0, enable,  1'b0};
        else if (off==24'h200000) rdata = {29'd0, threshold};
        else if (off==24'h200004) rdata = {28'd0, best};
        else if (off>=24'h000004 && off<=24'h00001C) rdata = {29'd0, prio[off[4:2]]};
    end
```

The read path. Two subtleties:

- For `pending` and `enable` a `1'b0` is appended at the bottom (`{..., pending, 1'b0}`),
  because bit 0 (source 0) does not exist – the sources start at bit 1.
- **`off==24'h200004: rdata = {28'd0, best};`** – this is the **claim read**:
  it delivers the number of the highest-priority source. The same offset that clears
  the `pending` bit in the clocked block returns the value here. Reading
  and acknowledging thus collapse onto exactly one register.

### Claim/complete sequence

```mermaid
sequenceDiagram
    participant Q as Source (src[k])
    participant GW as PLIC gateway
    participant CPU as CPU (M-mode)
    Q->>GW: rising edge -> pending[k] = 1
    GW->>GW: arbiter selects best, prio > threshold
    GW->>CPU: meip = 1  (-> irq_ext -> mip bit 11)
    CPU->>GW: read 0x200004 (claim)
    GW-->>CPU: delivers ID = best
    GW->>GW: pending[best] = 0  (claim side effect)
    Note over CPU: handler services the source
    CPU->>GW: write 0x200004 (complete)
    GW->>GW: no effect (re-arms on next edge)
    Note over GW: meip falls as soon as no source wins any more
```

---

## K5.8 Connection to the CPU – MTIP/MSIP/MEIP

Both blocks are wired in the SoC top (`soc_linux_top.v`). First the
**address decoding**:

```verilog
    wire is_clint = (mem_addr[31:16] == 16'h0201);   // -> Basis 0x0201_0000
    wire is_plic  = (mem_addr[31:24] == 8'h0C);       // -> Basis 0x0C00_0000
```

Thus the CLINT sits at `0x0201_0000`, the PLIC at `0x0C00_0000` – the
offsets from the tables above add to those respectively. The instances connect
their interrupt outputs directly to the three IRQ inputs of the core:

```verilog
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata),
                   .mtip(irq_timer), .msip_o(irq_soft));

    plic  u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                  .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                  .src({6'b0, rx_valid}), .meip(irq_ext));
```

| CLINT/PLIC output | CPU input | Mirroring in the `mip` register |
|--------------------|-------------|------------------------------|
| `mtip`   | `irq_timer` | bit 7 (MTIP) – `0x0000_0080` |
| `msip_o` | `irq_soft`  | bit 3 (MSIP) – `0x0000_0008` |
| `meip`   | `irq_ext`   | bit 11 (MEIP) – `0x0000_0800` |

💡 The source `src` is wired as `{6'b0, rx_valid}`: **only PLIC source 1**
is occupied – the UART RX "byte available" level. Sources 2..7 are reserved
and can later (Ethernet, SPI …) be connected.

In the core itself (`rv32ima_priv_core.v`) the three lines are mirrored into the
standard bits of the `mip` CSR:

```verilog
    // mip: externe IRQ-Leitungen in die Standard-Bits spiegeln (MTIP7,MSIP3,MEIP11)
    wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                         | (irq_soft  ? 32'h00000008 : 0)
                         | (irq_timer ? 32'h00000080 : 0)
                         | (irq_ext   ? 32'h00000800 : 0);
```

The mask `0x0000_0888` is exactly the three bits MSIP (3), MTIP (7) and MEIP
(11). `mip_live` is therefore the `mip` written by the firmware **plus** the
three lines driven by the hardware – exactly as the
RISC-V privileged spec provides for machine-local interrupts. Whether a real trap
results from it is then decided (as shown in the timer diagram) by
`mstatus.MIE` together with the enable bits in `mie`.

## K5.9 Summary

- The **CLINT** (`clint.v`, ~47 lines) is a free-running 64-bit counter
  `mtime`, a compare value `mtimecmp` and a software flag `msip`. The
  timer IRQ arises purely combinatorially from `mtime >= mtimecmp` → `mtip`.
- ⚠️ `mtimecmp` starts at **all-ones**, so the timer does not fire immediately;
  MTIP is cleared by **raising** `mtimecmp`, not by a flag.
- The **PLIC** (`plic.v`, ~67 lines) is a one-context controller for 7
  level sources with `priority`, `pending`, `enable`, `threshold` and
  `claim/complete`. The gateway sets `pending` on a **rising edge**, the
  **claim read** clears it again, the arbiter drives `meip`.
- Both connect via `mtip→irq_timer`, `msip_o→irq_soft`, `meip→irq_ext` to the
  core, which mirrors them into `mip` bits 7/3/11. The CLINT sits at `0x0201_0000`,
  the PLIC at `0x0C00_0000`.

---

*Theory background and the firmware view of these blocks:
[Chapter 12 – CLINT & PLIC](12-clint-plic.md).*
