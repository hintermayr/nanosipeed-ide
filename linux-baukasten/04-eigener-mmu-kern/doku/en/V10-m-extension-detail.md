# V10 – Multiplying and Dividing in Hardware (M-Extension) Clock by Clock

[Chapter 8](08-m-extension.md) explained *what* the M-Extension can do. This deep dive
is the "slow motion": we follow `mul` and `div` **clock by clock** through the real
core `rv32im_core.v` and see exactly which signal carries which value when. The big
contrast: multiplying is finished in **one** clock, dividing takes **over thirty**.
Why, the code itself shows.

All signal and state names in this chapter are quoted verbatim from `rv32im_core.v` –
nothing is invented.

## V10.1 The eight M-instructions

The M-Extension consists of eight R-format instructions (register × register →
register). The core recognizes them by a single condition:

```verilog
wire is_op     = (opcode==7'b0110011);
wire is_opimm  = (opcode==7'b0010011);
wire is_muldiv = is_op && (f7==7'b0000001);     // M-Extension
```

So: OP opcode **plus** `funct7 == 0000001`. Which of the eight instructions is meant is
then determined solely by `f3` (funct3):

| `f3` | Instruction | Meaning | Path in the core |
|------|--------|-----------|--------------|
| `000` | `MUL` | lower 32 bits of a·b | multiplier, 1 clock |
| `001` | `MULH` | upper 32 bits, **signed × signed** | multiplier, 1 clock |
| `010` | `MULHSU` | upper 32 bits, **signed × unsigned** | multiplier, 1 clock |
| `011` | `MULHU` | upper 32 bits, **unsigned × unsigned** | multiplier, 1 clock |
| `100` | `DIV` | quotient a÷b, signed | divider `S_DIV`, ~33 clocks |
| `101` | `DIVU` | quotient a÷b, unsigned | divider `S_DIV`, ~33 clocks |
| `110` | `REM` | remainder a mod b, signed | divider `S_DIV`, ~33 clocks |
| `111` | `REMU` | remainder a mod b, unsigned | divider `S_DIV`, ~33 clocks |

Two bits of `f3` control the entire logic: **`f3[2]`** separates multiplying (`0xx`)
from dividing (`1xx`), **`f3[1]`** separates, within division, `DIV`/`DIVU` (`10x`) from
`REM`/`REMU` (`11x`). Both bits reappear directly in the code.

💡 **Why four `MUL` variants?** A 32×32 product is **64 bits** wide. `MUL` delivers the
lower half, the three `MULH*` instructions the upper – and for the upper half it is
decisive whether the operands are read as signed (see [Chapter 6](06-riscv-isa.md)).

## V10.2 The multiplier: three products in parallel, one clock

The multiplier is pure combinational logic. The core computes all three required
sign combinations **simultaneously** with Verilog's `*`:

```verilog
// ---- Multiplizierer (1 Takt) ----
wire [63:0]        m_uu = x_rs1 * x_rs2;                            // u*u
wire signed [63:0] m_ss = $signed(x_rs1) * $signed(x_rs2);         // s*s
wire signed [64:0] m_su = $signed(x_rs1) * $signed({1'b0, x_rs2}); // s*u
```

- **`m_uu`** – both operands unsigned. Delivers both the lower word for `MUL` and the
  upper word for `MULHU`.
- **`m_ss`** – both interpreted as `$signed`. Upper word = `MULH`.
- **`m_su`** – `x_rs1` signed, `x_rs2` **unsigned** (zero-extended to 33 bits via
  `{1'b0, x_rs2}` so that `$signed` does not wrongly see the sign bit). Upper word =
  `MULHSU`. This is why `m_su` is 65 bits wide: a signed 32-bit value times a 33-bit
  non-negative value.

A downstream `case` over `f3` picks out the right half:

```verilog
reg [31:0] mul_res;
always @* begin
    case (f3)
        3'b000: mul_res = m_uu[31:0];     // MUL
        3'b001: mul_res = m_ss[63:32];    // MULH
        3'b010: mul_res = m_su[63:32];    // MULHSU
        3'b011: mul_res = m_uu[63:32];    // MULHU
        default: mul_res = 32'd0;
    endcase
end
```

Note the subtlety: `MUL` takes `m_uu[31:0]`, even though it is actually the "signed"
`mul` instruction. This is correct – the **lower** 32 bits of a product are identical
regardless of sign (two's complement arithmetic is the same modulo 2³²). That is why
`m_uu` suffices for `MUL`, and you save a dedicated multiplier.

📐 **Diagram – the multiplier datapath (Diagram 1):**

```
   x_rs1 ─┬─────────────► [ * ]  ──► m_uu [63:0]  ─┬─► [63:32] ─► MULHU  (f3=011)
          │        x_rs2 ─┘  (u*u)                 └─► [31:0]  ─► MUL    (f3=000)
          │
          ├─► $signed ──► [ * ]  ──► m_ss [63:0]  ────► [63:32] ─► MULH   (f3=001)
          │   $signed ──┘  (s*s)
          │
          └─► $signed ──► [ * ]  ──► m_su [64:0]  ────► [63:32] ─► MULHSU (f3=010)
       {1'b0,x_rs2} ──► $signed ─┘  (s*u)
                                                   mul_res ◄── case(f3) ──┘
```

Three `*` side by side look wasteful, but they are not: synthesis maps each `*` onto a
**DSP hard block** of the FPGA (`MULT36X36` on the GW2AR, see
[Chapter 2](02-fpga-grundlagen.md)). DSP blocks are present on the chip anyway; using
them costs no LUTs and computes the product in a single clock cycle. The `case` is only
a 4:1 multiplexer.

### V10.3 `MUL` clock by clock

Because `mul_res` is already available combinationally, multiplying needs **no state of
its own**. The instruction runs through the same FSM as an `add`. In `S_EXEC` it falls
into the OP branch:

```verilog
7'b0110011: begin wb = is_muldiv ? mul_res : alu; wb_en = 1'b1; end
```

If `is_muldiv` is set, the write-back value `wb` comes from `mul_res` instead of the
normal `alu`. After that the same standard completion as for every arithmetic
instruction takes effect:

```verilog
end else begin
    if (wb_en && rd != 5'd0) regs[rd] <= wb;
    pc <= npc; state <= S_FETCH;
end
```

Trace for `MUL x7, x5, x6` (with `x5=6`, `x6=7`, instruction at PC `0x100`):

| Clock | `state` | Action | Signals |
|------|---------|--------|---------|
| 1 | `S_FETCH` | request instruction | `mem_valid=1, mem_addr=0x100` |
| 2 | `S_FWAIT` | instruction arrives → `ir` | `mem_ready=1, mem_rdata=⟨mul word⟩` |
| 3 | `S_EXEC` | `is_muldiv=1`; `mul_res=m_uu[31:0]=42` → `wb`; **`regs[7]=42`**; `pc→0x104` | — |
| 4 | `S_FETCH` | next instruction | `mem_addr=0x104` |

**Three clocks** – exactly as fast as an `ADDI` ([Deep Dive V1](V1-datenpfad-detail.md)).
The DSP block does the work within clock 3, in parallel with the rest of the decode
logic.

## V10.4 The divider: the iterative restoring algorithm

For division there is no "`/` DSP block". The core builds a classic **restoring
divider** that works bit by bit – exactly like long division by hand, only binary. This
costs a dedicated state `S_DIV` and 32 iterations.

### V10.4.1 The divider's state registers

```verilog
// ---- Dividierer-Zustand (iterativ, restoring) ----
reg [32:0] dvd_rem;               // Rest-Register (33 Bit, für den Schiebe-Übertrag)
reg [31:0] dvd_quo, dvd_div;      // Quotient-Schieberegister, Divisor
reg [5:0]  dvd_cnt;               // Iterationszähler (32 → 0)
reg        dvd_neg_q, dvd_neg_r, dvd_is_rem;   // Vorzeichen-/Modus-Merker
reg [4:0]  dvd_rd;                // gemerktes Zielregister
reg [32:0] r2; reg [31:0] q2;     // Schritt-Temporäre (kombinatorisch im Takt)
```

`dvd_quo` has a dual role: initially it holds the **dividend**, and with each iteration
it is shifted left out of the register, while the **quotient bits** move in from the
right. After 32 iterations the dividend is completely consumed and `dvd_quo` contains
only the quotient – an elegant trick that saves two registers.

### V10.4.2 Separating out the sign (before the start)

The restoring algorithm only works with non-negative numbers. Signed operands are
therefore converted to their magnitude **before** the start:

```verilog
wire sg = (f3==3'b100) || (f3==3'b110);            // DIV/REM signiert
wire [31:0] ua = (sg && x_rs1[31]) ? (~x_rs1 + 1'b1) : x_rs1;
wire [31:0] ub = (sg && x_rs2[31]) ? (~x_rs2 + 1'b1) : x_rs2;
```

`sg` is true exactly when the instruction is the signed variant (`DIV`=`100` or
`REM`=`110`; the unsigned `DIVU`/`REMU` have `f3[0]=1`). `ua`/`ub` are the magnitudes
(`~x + 1` is the two's complement negation). The sign of the result is remembered
separately and only reapplied at the end – more on that shortly.

### V10.4.3 The transition `S_EXEC → S_DIV`

When `S_EXEC` encounters a division instruction (`is_muldiv && f3[2]`), it loads the
start values and jumps into the iteration state:

```verilog
end else if (is_muldiv && f3[2]) begin         // DIV/DIVU/REM/REMU
    if (x_rs2 == 32'd0) begin
        ...                                     // Sonderfall, siehe V10.6
    end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin
        ...                                     // Sonderfall, siehe V10.6
    end else begin                              // iterative Division starten
        dvd_rem <= 33'd0; dvd_quo <= ua; dvd_div <= ub; dvd_cnt <= 6'd32;
        dvd_neg_q <= sg && (x_rs1[31] ^ x_rs2[31]);
        dvd_neg_r <= sg && x_rs1[31];
        dvd_is_rem <= f3[1]; dvd_rd <= rd;
        state <= S_DIV;
    end
end
```

The sign rules per the RISC-V spec, directly from the code:
- **`dvd_neg_q`** – the quotient is negative when the operands have **different** signs
  (`x_rs1[31] ^ x_rs2[31]`).
- **`dvd_neg_r`** – the remainder always carries the sign of the **dividend**
  (`x_rs1[31]`), never that of the divisor.
- **`dvd_is_rem`** = `f3[1]` – remembers whether the quotient or the remainder goes back
  at the end.
- **`dvd_rd`** – the target register is remembered, because `ir` stays valid until the
  end of the 32 iterations but you want to be sure to hit the right `rd`.

### V10.4.4 One iteration step in `S_DIV`

The heart of the divider, executed once per clock:

```verilog
S_DIV: begin
    if (dvd_cnt != 6'd0) begin
        r2 = {dvd_rem[31:0], dvd_quo[31]};                 // 1. schieben: Bit nachziehen
        q2 = {dvd_quo[30:0], 1'b0};                        //    Quotient links schieben
        if (r2 >= {1'b0, dvd_div}) begin                   // 2. passt der Divisor?
            r2 = r2 - {1'b0, dvd_div}; q2[0] = 1'b1;        //    ja: subtrahieren, Bit=1
        end
        dvd_rem <= r2; dvd_quo <= q2; dvd_cnt <= dvd_cnt - 6'd1;
    end else begin
        ...                                                // Rückschreiben, siehe V10.5
    end
end
```

Each clock performs exactly the three operations of long division:
1. **Shift** – the topmost bit of the dividend (`dvd_quo[31]`) is appended at the bottom
   of the remainder: `r2 = {dvd_rem[31:0], dvd_quo[31]}`. At the same time `dvd_quo`
   shifts one position to the left (`q2`) and makes room at the bottom for the new
   quotient bit.
2. **Compare** – does the divisor fit into the new remainder? (`r2 >= dvd_div`, both
   zero-extended to 33 bits for the unsigned comparison).
3. **Subtract** – if yes: `r2 -= dvd_div` and the quotient bit `q2[0] = 1`. If no: both
   unchanged (the "restoring" is implicit here – it simply does not subtract in the
   first place, instead of adding back as in textbook restoring).

📐 **Diagram – the divider as a state machine (Diagram 2):**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: mem_valid=1, addr=pc
    S_FWAIT --> S_EXEC: mem_ready, ir=rdata
    S_EXEC --> S_FETCH: MUL or normal instruction
    S_EXEC --> S_DIV: DIV/REM, divisor not equal 0 · dvd_cnt=32
    S_DIV --> S_DIV: dvd_cnt not equal 0 · shift/subtract · dvd_cnt minus 1
    S_DIV --> S_FETCH: dvd_cnt==0 · write result, pc=pc+4
    S_FETCH --> S_FETCH
```

The FSM self-transition `S_DIV → S_DIV` is the actual computation core: it is run
**32 times** (`dvd_cnt` counting down from 32) before `dvd_cnt==0` releases the exit.
Multiplication, by contrast, runs through `S_EXEC` only once and returns immediately to
`S_FETCH`.

## V10.5 A worked numeric example: `DIVU x7, x5, x6` with 13 ÷ 3

Let us take `x5 = 13`, `x6 = 3` (unsigned, so `sg=0`, no sign prelude). Start:
`dvd_quo = 13 = 0x0000000D`, `dvd_div = 3`, `dvd_rem = 0`, `dvd_cnt = 32`.

Because 13 only occupies the lowest four bits, the **first 28 iterations** (`dvd_cnt`
32 → 5) do nothing interesting: `dvd_quo[31]` is 0, `r2` stays 0, the comparison
`0 >= 3` is false, there is only shifting. After these 28 clocks the `1101` (=13) has
moved all the way to the top: `dvd_quo = 0xD0000000`, `dvd_rem = 0`, `dvd_cnt = 4`. Now
the four decisive steps:

| `dvd_cnt` | `dvd_quo[31]` pulled in | `r2` before compare | `r2 >= 3`? | quotient bit `q2[0]` | `dvd_rem` after | `dvd_quo` after |
|-----------|---------------------|--------------------|-----------|----------------------|------------------|------------------|
| 4 | 1 | 1 | no | 0 | 1 | `0xA0000000` |
| 3 | 1 | `{1,1}` = 3 | **yes** → 3−3 | 1 | 0 | `0x40000001` |
| 2 | 0 | 0 | no | 0 | 0 | `0x80000002` |
| 1 | 1 | `{0,1}` = 1 | no | 0 | 1 | `0x00000004` |

After the step at `dvd_cnt=1`, `dvd_cnt` is 0. On the next `S_DIV` entry the `else`
branch takes effect and writes back:

```verilog
end else begin
    if (dvd_rd != 5'd0) begin
        if (dvd_is_rem)
            regs[dvd_rd] <= dvd_neg_r ? (~dvd_rem[31:0] + 1'b1) : dvd_rem[31:0];
        else
            regs[dvd_rd] <= dvd_neg_q ? (~dvd_quo + 1'b1) : dvd_quo;
    end
    pc <= pc + 32'd4; state <= S_FETCH;
end
```

`dvd_is_rem=0`, `dvd_neg_q=0` → `regs[7] <= dvd_quo = 0x00000004 = 4`. And indeed:
**13 ÷ 3 = 4**, remainder `dvd_rem = 1`. Had we computed `REMU` (`dvd_is_rem=1`),
`dvd_rem[31:0] = 1` would stand in `regs[7]` at the end.

The sign post-processing also comes into play here: for signed `DIV`/`REM`, `dvd_neg_q`
or `dvd_neg_r` would negate the magnitude result again at the end (`~x + 1`). The actual
iteration core always works sign-free.

### V10.5.1 The clock budget of a division

| Phase | Clocks |
|-------|-------|
| `S_FETCH` + `S_FWAIT` + `S_EXEC` | 3 |
| `S_DIV` iterations (`dvd_cnt` 32 → 1) | 32 |
| `S_DIV` write-back clock (`dvd_cnt==0`) | 1 |
| **Total** | **36** |

A division is therefore roughly **twelve times more expensive** than a multiplication
(36 vs. 3 clocks). This matches the overall calculation in
[Deep Dive V1](V1-datenpfad-detail.md) ("division ~3 + 32").

## V10.6 ⚠️ The special cases: division by 0 and overflow

The RISC-V spec prescribes **exact** results for two edge cases. Both are caught in
`S_EXEC`, **before** `S_DIV` even starts – a comparison `r2 >= dvd_div` with
`dvd_div = 0` would otherwise always be true and would produce nonsense.

**Case 1 – division by 0:**

```verilog
if (x_rs2 == 32'd0) begin                  // Division durch 0
    if (rd != 5'd0) regs[rd] <= f3[1] ? x_rs1 : 32'hFFFFFFFF; // REM->a, DIV->-1/allF
    pc <= npc; state <= S_FETCH;
end
```

Per spec, `DIV`/`DIVU` on division by 0 returns **all ones** (`0xFFFFFFFF`, i.e. −1 in
two's complement), and `REM`/`REMU` the **dividend itself** (`x_rs1`). The `f3[1]`
selects exactly that: `f3[1]=1` for `REM`/`REMU` → `x_rs1`, otherwise `0xFFFFFFFF`. No
`S_DIV`, no iterating – the instruction is done in the usual three clocks.

**Case 2 – signed overflow `INT_MIN ÷ (−1)`:**

```verilog
end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin // Überlauf
    if (rd != 5'd0) regs[rd] <= f3[1] ? 32'd0 : 32'h80000000;        // REM->0, DIV->INT_MIN
    pc <= npc; state <= S_FETCH;
end
```

`0x80000000` is `INT_MIN` (−2³¹). Its magnitude (+2³¹) no longer fits into 32 signed
bits – the true result +2³¹ is not representable. RISC-V therefore defines: `DIV` here
returns `INT_MIN` itself (`0x80000000`), `REM` returns `0`. This case too is caught
before `S_DIV` (`sg` ensures that only the signed variants are affected – `DIVU`/`REMU`
would simply see `0xFFFFFFFF` as the large number 4294967295).

These two `if` branches in the `S_EXEC` block are the reason why the iterative part
(`S_DIV`) never has to worry about a zero divisor or overflow – it is guaranteed to
receive only "well-behaved" operands.

## V10.7 Why multiplication costs 1 clock, division many

The difference is no accident but a deliberate hardware trade-off (cf.
[Fundamentals G5](G5-flaeche-timing-tradeoffs.md)):

| | Multiplication | Division |
|---|----------------|----------|
| Hardware | **DSP hard block** (present in the FPGA) | self-built iterative divider |
| Area | ~0 LUTs (DSP is "free") | shift register, subtractor, counter |
| Clocks | **1** | **~33** (one bit per clock) |
| Code | 3× `*` + mux | dedicated state `S_DIV` + FSM logic |

A combinational 32-bit **divider** (one clock like the multiplier) would be possible,
but huge: it would need 32 cascaded subtractor stages one after another. The signal
propagation delay through this chain would drag the maximum clock frequency of the
entire design down into the basement ([Fundamentals G5](G5-flaeche-timing-tradeoffs.md)).
The **iterative** solution trades time for area: it uses **one** stage 32 times in
succession. That is slow, but small and fast-clocked – and division in real code is rare
enough that the compromise pays off.

Multiplication, by contrast, is frequent (address computation, array indices) and gets
for free, thanks to the DSP block, what division has to work hard for.

## V10.8 Verification: differentially against PicoRV32

The entire M block is verified **differentially** (test script `sim_m2`): a test
program forces each of the eight M instructions via inline assembler with several
operand pairs – **including** the two special cases from V10.6. The same program runs on
`rv32im_core.v` **and** on a PicoRV32 with `ENABLE_MUL`/`ENABLE_DIV` enabled. The
outputs of both cores must be **byte-identical**.

This proves not just "it computes" but "it computes **bit-exactly like a proven
reference**" – including the sign rules and the meticulously specified edge cases (more
on this in [Chapter 8, section 8.5](08-m-extension.md)).

## V10.9 Summary

- The eight M instructions are recognized by `is_muldiv = is_op && (f7==0000001)`; `f3`
  selects the concrete instruction, `f3[2]` separates mul from div.
- **Multiplication**: three parallel `*` (`m_uu`, `m_ss`, `m_su`) on DSP blocks, a
  `case` mux onto `mul_res` – **one clock**, no dedicated state.
- The four `MUL` variants differ only in the selected half and sign interpretation;
  `MUL` uses `m_uu[31:0]` (lower bits are sign-independent).
- **Division**: iterative restoring divider in the state `S_DIV`, which
  shifts/compares/subtracts 32 times (`r2`/`q2`, `dvd_cnt` 32 → 0) – **~36 clocks**
  total.
- Signs are separated out before the start (`ua`/`ub`, `dvd_neg_q`/`dvd_neg_r`) and
  reapplied at the end; the core computes sign-free internally.
- The **special cases** (division by 0 → all-ones/dividend; `INT_MIN÷−1` → `INT_MIN`/0)
  are caught before `S_DIV`.
- Verified **differentially against PicoRV32**, byte-identical.

---

*Cross-references: the overview in [Chapter 8 – The M-Extension](08-m-extension.md), the
ISA encoding in [Fundamentals G2](G2-riscv-befehlskodierung.md), the area-vs-timing
trade-off in [Fundamentals G5](G5-flaeche-timing-tradeoffs.md). Continue with the next
code walkthrough.*
