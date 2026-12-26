# UE1 – Exercises, Problems and Solutions (Volume 1)

This chapter bundles Volume 1 ("From Transistor to CPU") into **exercise problems
with fully worked model solutions**. It is meant for *self-testing*: **Cover the
solution, work it out yourself, compare.** The problems are grouped roughly by topic
and, within each group, ordered from **easy → medium → demanding**. Every solution
shows the **calculation or the reasoning**, not just the result – just like in the
rest of the book.

> **How to work through this chapter.** Take paper. Read only the **Problem**
> block, work it out yourself, and only then open the **Solution** block below it.
> The 💡 hints point to the chapter where the material is covered. Everything here
> comes exclusively from Volume 1 – you do not need Volumes 2 and 3 yet.

---

## Group A – Number systems

### UE1.1 – Converting between decimal, binary and hex *(easy)*

**Problem.** Convert each into the two other systems:
1. `0b0110_1110` → decimal and hexadecimal
2. `203` (decimal) → binary and hex
3. `0xC4` → decimal and binary

**Solution.**

💡 Place values and the groups-of-four rule are in
[G2](G2-zahlensysteme.md).

*(1) Binary → decimal:* add up the set bits and their place values:

```
   0110 1110
   ││││ │││└ 2⁰ =  1·0 =   0
   ││││ ││└─ 2¹ =  2·1 =   2
   ││││ │└── 2² =  4·1 =   4
   ││││ └─── 2³ =  8·1 =   8
   │││└───── 2⁴ = 16·0 =   0
   ││└────── 2⁵ = 32·1 =  32
   │└─────── 2⁶ = 64·1 =  64
   └──────── 2⁷ =128·0 =   0
                        ─────
                         110
```

*Binary → hex:* split into groups of four: `0110 | 1110` → `6 | E` = **`0x6E`**.

*(2) Decimal → binary:* divide by 2 repeatedly, read the remainders from bottom to
top:

```
   203 : 2 = 101 R 1   ▲
   101 : 2 =  50 R 1   │  von unten gelesen:
    50 : 2 =  25 R 0   │  1100 1011
    25 : 2 =  12 R 1   │
    12 : 2 =   6 R 0   │
     6 : 2 =   3 R 0   │
     3 : 2 =   1 R 1   │
     1 : 2 =   0 R 1   │
```

→ `0b1100_1011`. In groups of four: `1100 | 1011` = **`0xCB`**.

*(3)* `0xC4`: hex digits individually into nibbles: `C`→`1100`, `4`→`0100` →
`0b1100_0100`. Decimal: `12·16 + 4 = 196`.

| Value | binary | decimal | hex |
|-------|--------|--------:|-----|
| 1 | `0110 1110` | 110 | `0x6E` |
| 2 | `1100 1011` | 203 | `0xCB` |
| 3 | `1100 0100` | 196 | `0xC4` |

---

### UE1.2 – Two's complement, carry and overflow *(medium)*

**Problem.**
1. Represent `−19` as an 8-bit two's complement (recipe: invert, +1), give the hex,
   and convert back as a check.
2. Add the 8-bit values `0x50 + 0x40`. Give the result and decide, with reasoning:
   Does a **carry** occur? Does an **overflow** occur (in the signed
   interpretation)?

**Solution.**

💡 That the top bit in two's complement has the place value **−128** and why
carry ≠ overflow is covered in [G2](G2-zahlensysteme.md).

*(1) −19:*

```
   +19        :  0001 0011
   invertieren:  1110 1100    (Einerkomplement)
   +1         :  1110 1101    = −19   →  0xED
```

**Check** via the place values (top bit = −128):

```
   1110 1101
   = −128 +64 +32 +16 +0 +4 +0 +1
   = −128 + 109 = −19   ✓
```

*(2) 0x50 + 0x40:* `0x50 = 0101_0000` (=80), `0x40 = 0100_0000` (=64).

```
     0101 0000   (80)
   + 0100 0000   (64)
   ───────────
     1001 0000   (= 0x90)
```

- **Carry (unsigned):** There is **no** carry *out of* bit 7 – the result fits as
  `0x90` in 8 bits. So **carry = 0**. Unsigned is correct:
  `80 + 64 = 144 = 0x90` ✓.
- **Overflow (signed):** Here lies the difference. Two **positive** numbers (bit 7 =
  0 for both) yield a result with **bit 7 = 1**, i.e. a *negative* number
  (`0x90 = −112` in two's complement). But two positive addends can never become
  negative → **overflow = 1**. The correct result 144 does not fit into the signed
  8-bit range (−128…+127).

**Mnemonic:** *Carry* = carry out of the top bit (matters for unsigned arithmetic).
*Overflow* = the sign "flips wrongly" (matters for signed arithmetic). The hardware
performs the **same** addition – only the interpretation differs.

---

### UE1.3 – Little-endian and shifting as multiply/divide *(medium)*

**Problem.**
1. The 32-bit value `0xDEAD_BEEF` is stored in memory starting at address `0x1000`.
   Our core is **little-endian**. Which byte is at `0x1000`, `0x1001`, `0x1002`,
   `0x1003`?
2. Why is `x << 3` the same as `x · 8`, and `x >> 2` (logical) the same as `x / 4`
   (rounded down)? Show it with `x = 52`.

**Solution.**

💡 Little-endian and shift operations: [G2](G2-zahlensysteme.md).

*(1)* Little-endian means: **the least significant byte sits at the smallest
address.** `0xDEAD_BEEF` breaks down into the bytes `DE AD BE EF`, where `EF` is the
least significant:

| Address | Byte | Role |
|---------|------|------|
| `0x1000` | `0xEF` | least significant byte (bits 7..0) |
| `0x1001` | `0xBE` | bits 15..8 |
| `0x1002` | `0xAD` | bits 23..16 |
| `0x1003` | `0xDE` | most significant byte (bits 31..24) |

If you read the bytes in address order, it looks "twisted" (`EF BE AD DE`) – that is
the typical little-endian stumbling block when reading a hex dump.

*(2)* Shifting one place to the left doubles the value (just as appending a 0 in the
decimal system multiplies by ten). `<< 3` shifts by 3 places, so `· 2³ = · 8`.
`>> 2` shifts by 2 places to the right, so `· 2⁻² = / 4`, where bits that fall off
"cut off" the fractional places (rounding down):

```
   52        = 0011 0100
   52 << 3   = 0011 0100 000   = 1 0100 0000 = 416   (= 52·8  ✓)
   52 >> 2   = 00 1101         = 0000 1101   = 13    (= 52/4  ✓, hier exakt)
```

Check with a remainder: `50 >> 2` = `0011 0010 >> 2` = `0000 1100` = 12 = ⌊50/4⌋
(50/4 = 12.5 → truncated to 12).

---

## Group B – Digital logic

### UE1.4 – Truth table, Boolean simplification, 2:1 MUX *(easy)*

**Problem.**
1. Set up the truth table of `y = (a AND b) OR (a AND NOT b)` and simplify the
   expression.
2. A **2:1 multiplexer** outputs `d0` if `s=0`, and `d1` if `s=1`. Write the Boolean
   equation and the truth table.

**Solution.**

💡 Gates, truth tables and Boolean laws: [G3](G3-boolesche-logik.md).

*(1)* Table:

| a | b | a·b | a·¬b | y = a·b + a·¬b |
|---|---|-----|------|----------------|
| 0 | 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 0 | 0 |
| 1 | 0 | 0 | 1 | 1 |
| 1 | 1 | 1 | 0 | 1 |

`y` is **1 exactly when `a=1`** – independent of `b`. Algebraically:

```
   y = a·b + a·¬b = a·(b + ¬b) = a·1 = a
```

(Factor out using the distributive law, then `b + ¬b = 1`.) So the gate for `b` is
superfluous – this is exactly how the synthesis tool saves logic.

*(2)* 2:1 MUX: "take `d1` if `s`, otherwise `d0`":

```
   y = (¬s AND d0) OR (s AND d1)
```

| s | d1 | d0 | y |
|---|----|----|---|
| 0 | x | 0 | 0 |
| 0 | x | 1 | 1 |
| 1 | 0 | x | 0 |
| 1 | 1 | x | 1 |

("x" = don't care). If `s=0`, only `d0` counts; if `s=1`, only `d1`. The MUX is the
basic building block of every datapath: it chooses *which* source is currently
switched onto a line (e.g. which operand goes into the ALU).

---

### UE1.5 – From half adder to full adder *(medium)*

**Problem.** A **half adder** adds two bits `a`, `b` and yields sum `s` and carry
`c`. A **full adder** additionally adds an input carry `cin`.
1. Give the equations of the half adder.
2. Build a full adder from **two half adders** and give the equations for `s` and
   `cout`. Verify with `a=1, b=1, cin=1`.

**Solution.**

💡 XOR as "sum without carry", the adder chain: [G3](G3-boolesche-logik.md),
hardware addition in [G2](G2-zahlensysteme.md).

*(1) Half adder:*

```
   s = a XOR b      (sum bit)
   c = a AND b      (carry)
```

| a | b | c | s |
|---|---|---|---|
| 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 |
| 1 | 0 | 0 | 1 |
| 1 | 1 | 1 | 0 |

*(2) Full adder from two half adders:* First `a+b`, then the intermediate result
`+ cin`:

```
   HA1:  s1   = a XOR b        c1 = a AND b
   HA2:  s    = s1 XOR cin     c2 = s1 AND cin
   cout = c1 OR c2
```

So:

```
   s    = a XOR b XOR cin
   cout = (a AND b) OR ((a XOR b) AND cin)
```

**Check** `a=1, b=1, cin=1` (should give `1 + 1 + 1 = 3 = binary 11`, i.e. `s=1,
cout=1`):

```
   s1   = 1 XOR 1       = 0
   c1   = 1 AND 1       = 1
   s    = 0 XOR 1       = 1        ✓
   c2   = 0 AND 1       = 0
   cout = 1 OR 0        = 1        ✓   → Ergebnis 11 = 3 ✓
```

If you chain `n` full adders (each `cout` into the next `cin`), you get a
**ripple-carry adder** for `n`-bit numbers – exactly the adder in our ALU.

---

## Group C – Flip-flops and state machines

### UE1.6 – D flip-flop, setup and hold time *(easy)*

**Problem.**
1. What does a **D flip-flop** capture, and when?
2. An FF has `t_setup = 2 ns` and `t_hold = 1 ns`. The clock rises at time
   `t = 100 ns`. In which time window must the data signal `D` be **stable**?
3. What happens if `D` changes too close to the clock edge?

**Solution.**

💡 Edge triggering, setup/hold and metastability: [G4](G4-flipflops-fsm.md) and
[G17](G17-digitale-signale.md).

*(1)* A D flip-flop transfers the value at the `D` input to the output `Q` **exactly
at the active clock edge** (for us the rising edge). Between the edges it *holds* its
value – it is the 1-bit memory of the hardware.

*(2)* `D` must stay quiet in a window around the edge:

```
                      Taktflanke bei t = 100 ns
                              │
     ──── stabil ───►│◄── setup ──►│◄── hold ──►│◄─── darf wieder wechseln
                     98 ns        100 ns       101 ns
```

- **Setup:** `D` must be in place **2 ns before** → from `t = 98 ns`.
- **Hold:** `D` must **remain** for **1 ns after** → until `t = 101 ns`.
- Stable window: **98 ns … 101 ns**.

*(3)* If `D` changes within this window, you violate setup or hold. The output can
then end up in an undefined intermediate state (**metastability**) and only "tip
over" after an indeterminate time. In synchronous designs, asynchronous signals are
therefore caught with a **two-FF synchronizer** ([G17](G17-digitale-signale.md)).

---

### UE1.7 – Designing a small FSM: the "101" detector *(demanding)*

**Problem.** Design a **Moore state machine** that reads a serial bit stream (1 bit
per clock) and sets its output `treffer = 1` for one clock as soon as the bit
sequence **`1 0 1`** has been recognized (overlap allowed). Give the state diagram,
transition table and a clocked Verilog skeleton. Play through the input
`1 1 0 1 0 1`.

**Solution.**

💡 Moore vs. Mealy automaton, FSM in Verilog: [G4](G4-flipflops-fsm.md).

**States** (remember "how far does the pattern match already?"):

| State | Meaning |
|-------|---------|
| `S0` | nothing matching yet |
| `S1` | just saw a `1` (start of "101") |
| `S10` | saw "10" |
| `S101` | "101" complete → `treffer=1` |

**Transition table** (next state depending on the input bit):

| State | on `0` | on `1` | `treffer` |
|-------|--------|--------|-----------|
| `S0` | `S0` | `S1` | 0 |
| `S1` | `S10` | `S1` | 0 |
| `S10` | `S0` | `S101` | 0 |
| `S101` | `S10` | `S1` | 1 |

The overlap lies in the arrows out of `S101`: after a hit, the last `1` is already
again the possible start of the next pattern, which is why on `1` it goes to `S1` and
on `0` to `S10` (the "...101**0**" ends in "10").

```
         1          0          1
   S0 ──────► S1 ──────► S10 ──────► S101  (treffer=1)
    ▲ \0       \1         \0  ◄──┐0    │1
    └──┘      (bleibt S1)  └► S0 │      ▼
                                └──────S1
```

**Verilog skeleton** (Moore: the output depends only on the state):

```verilog
module erk101(input clk, input rstn, input bit_in, output treffer);
    localparam S0=2'd0, S1=2'd1, S10=2'd2, S101=2'd3;
    reg [1:0] z;
    always @(posedge clk) begin
        if (!rstn) z <= S0;
        else case (z)
            S0:   z <= bit_in ? S1   : S0;
            S1:   z <= bit_in ? S1   : S10;
            S10:  z <= bit_in ? S101 : S0;
            S101: z <= bit_in ? S1   : S10;
        endcase
    end
    assign treffer = (z == S101);   // Moore: depends only on the state
endmodule
```

**Playing through** the stream `1 1 0 1 0 1` (start in `S0`):

| Clock | bit | State before | State after | treffer (after) |
|-------|-----|--------------|-------------|-----------------|
| 1 | 1 | S0 | S1 | 0 |
| 2 | 1 | S1 | S1 | 0 |
| 3 | 0 | S1 | S10 | 0 |
| 4 | 1 | S10 | **S101** | **1** |
| 5 | 0 | S101 | S10 | 0 |
| 6 | 1 | S10 | **S101** | **1** |

Two hits: at "1**101**" (clock 4) and, overlapping, at "101**01**" (clock 6). ✓

---

## Group D – FPGA fundamentals

### UE1.8 – Filling a LUT4 *(medium)*

**Problem.** A **LUT4** in the GW2AR has 4 inputs (`a,b,c,d`) and is nothing other
than a table of 16 stored result bits (the "INIT word"). Implement the function
`y = (a AND b) OR (c AND NOT d)`. What 16-bit INIT value does the LUT get if the
table index is `i = d·8 + c·4 + b·2 + a` (`a` = least significant bit)?

**Solution.**

💡 That a LUT *is* a freely fillable truth table is covered in
[Chapter 2](02-fpga-grundlagen.md); the cell in the GW2AR in
[H1](H1-hardware-fpga-detail.md).

Compute `y` for each of the 16 input combinations. The INIT word is
`INIT[i] = y(i)`:

| i | d c b a | a·b | c·¬d | y |
|---|---------|-----|------|---|
| 0 | 0 0 0 0 | 0 | 0 | 0 |
| 1 | 0 0 0 1 | 0 | 0 | 0 |
| 2 | 0 0 1 0 | 0 | 0 | 0 |
| 3 | 0 0 1 1 | 1 | 0 | 1 |
| 4 | 0 1 0 0 | 0 | 1 | 1 |
| 5 | 0 1 0 1 | 0 | 1 | 1 |
| 6 | 0 1 1 0 | 0 | 1 | 1 |
| 7 | 0 1 1 1 | 1 | 1 | 1 |
| 8 | 1 0 0 0 | 0 | 0 | 0 |
| 9 | 1 0 0 1 | 0 | 0 | 0 |
| 10 | 1 0 1 0 | 0 | 0 | 0 |
| 11 | 1 0 1 1 | 1 | 0 | 1 |
| 12 | 1 1 0 0 | 0 | 0 | 0 |
| 13 | 1 1 0 1 | 0 | 0 | 0 |
| 14 | 1 1 1 0 | 0 | 0 | 0 |
| 15 | 1 1 1 1 | 1 | 0 | 1 |

The INIT word is read from **index 15 (MSB) down to index 0 (LSB)**:

```
   i:    15 14 13 12 11 10  9  8  7  6  5  4  3  2  1  0
   y:     1  0  0  0  1  0  0  0  1  1  1  1  1  0  0  0
         └──── 1000 ──┘└── 1000 ─┘└── 1111 ─┘└── 1000 ─┘
             = 8          = 8        = F        = 8
```

→ **INIT = `0b1000_1000_1111_1000` = `0x88F8`**.

Exactly this 16-bit word is written by the bitstream into the one LUT4 cell.
"Programming" an FPGA means, at its base: filling such tables (and the wiring in
between) with bits.

---

### UE1.9 – fmax, critical path, BRAM vs. DSP *(medium)*

**Problem.**
1. The board runs at **27 MHz**. How long is one clock period (in ns)?
2. A design reports a **critical path of 26 ns**. What is `fmax`? Does timing pass at
   27 MHz?
3. A (hypothetical) change drives the critical path to **40 ns**. What is `fmax` now,
   and what does that mean for the board?
4. You need (a) a 32×32-bit multiplication in one clock cycle, (b) a 4 KB program
   memory. Which FPGA resource do you take for each – **BRAM** or **DSP**?

**Solution.**

💡 Period, critical path and `fmax` (with the real nextpnr line): [G5](G5-pipelining-timing.md);
BRAM/DSP blocks of the GW2AR: [H1](H1-hardware-fpga-detail.md), multiplier in the DSP:
[Chapter 8](08-m-extension.md).

*(1)* `T = 1 / f = 1 / 27·10⁶ Hz ≈ 37 ns`. (Mnemonic: `1000 ns / 27 ≈ 37 ns`.)

*(2)* `fmax = 1 / t_crit = 1 / 26 ns ≈ 38.5 MHz`. Since `fmax (≈38 MHz) > 27 MHz`
(target clock), timing **passes** with margin – exactly the statement delivered by
the nextpnr line `Max frequency ... (PASS at 27.00 MHz)`.

*(3)* `fmax = 1 / 40 ns = 25 MHz`. Now `fmax (25 MHz) < 27 MHz` → timing **fails**. The
bitstream could still be built and loaded onto the board, but the chip then operates
**unreliably** at 27 MHz (setup violations, sporadic errors). Remedy: clock slower,
split the path into two clock cycles (pipelining) or simplify the logic.

*(4)*
- **(a) Multiplication** → **DSP block** (`MULT36X36`). It computes a 32×32 product
  in one clock cycle; in Verilog `a * b` is enough.
- **(b) 4 KB memory** → **BRAM** (block RAM). DSP blocks are arithmetic units, not
  memories; large logic-LUT registers would be a waste. BRAM is the dedicated clocked
  memory block – we build our boot RAM from it.

---

## Group E – Verilog

### UE1.10 – Combinational vs. clocked, blocking vs. non-blocking *(medium)*

**Problem.**
1. What does `always @(*)` describe, what does `always @(posedge clk)`?
2. Two clocked blocks are supposed to *swap* `a` and `b`. Which of the following does
   that correctly – and why not the other?

```verilog
// Variant 1                         // Variant 2
always @(posedge clk) begin          always @(posedge clk) begin
    a = b;                               a <= b;
    b = a;                               b <= a;
end                                  end
```
3. Rule of thumb: when do you use `=` and when `<=`?

**Solution.**

💡 The two `always` forms and the assignment types: [Chapter 3](03-verilog-crashkurs.md).

*(1)*
- `always @(*)` describes **combinational** logic: the block is "re-evaluated" as
  soon as any input changes. It becomes a pure gate network (no flip-flops). Typical:
  decoders, ALU arithmetic unit.
- `always @(posedge clk)` describes **clocked** logic: assignments take effect only
  **at the rising clock edge**. Every register described this way becomes a
  flip-flop.

*(2)* **Variant 2 (`<=`) swaps correctly.** `<=` is *non-blocking*: first **all
right-hand sides are read simultaneously** with the *old* values, then all left-hand
sides are written. So `a` gets the old `b` and `b` the old `a` → swap ✓.

**Variant 1 (`=`) does not swap.** `=` is *blocking*: the lines run one after
another. After `a = b`, `a` already contains the `b` value; `b = a` writes this
just-copied value back → **both registers become equal** (`b`), the old `a` value is
lost.

```
   Start:  a=3, b=7
   Var.1:  a = b → a=7 ;  b = a → b=7     ⇒ a=7, b=7   ✗
   Var.2:  a<=b, b<=a (gleichzeitig, alte Werte) ⇒ a=7, b=3  ✓
```

*(3)* **Rule of thumb:** In `always @(posedge clk)` (clocked) **always `<=`**; in
`always @(*)` (combinational) **always `=`**. Mixing leads to the most common
simulation/synthesis discrepancies of all.

---

## Group F – RISC-V ISA and instruction encoding

### UE1.11 – Instruction formats and ABI register names *(easy)*

**Problem.**
1. Assign which format encodes which kind of instruction: R, I, S, B, U, J.
2. What ABI names do `x0`, `x1`, `x2`, `x10` carry? What do they stand for?

**Solution.**

💡 The six formats and the ABI names: [Chapter 6](06-riscv-isa.md), overview in
[A](A-befehlsreferenz.md).

*(1)*

| Format | Typically encodes | Examples |
|--------|-------------------|----------|
| **R** | register-register arithmetic | `add`, `sub`, `and`, `mul` |
| **I** | arithmetic with immediate, loads, `jalr` | `addi`, `lw`, `jalr` |
| **S** | storing (store) | `sw`, `sb` |
| **B** | conditional jumps (branch) | `beq`, `bne`, `blt` |
| **U** | 20-bit upper value | `lui`, `auipc` |
| **J** | unconditional long jump | `jal` |

*(2)*

| Register | ABI name | Meaning |
|----------|----------|---------|
| `x0` | `zero` | hard-wired 0 (writing has no effect) |
| `x1` | `ra` | *return address* (set by `jal`/`jalr`) |
| `x2` | `sp` | *stack pointer* |
| `x10` | `a0` | first argument / first return value |

`x0` is the trick by which many pseudo-instructions work: `mv rd, rs` is really
`addi rd, rs, 0`, and `nop` is `addi x0, x0, 0`.

---

### UE1.12 – Hand-encoding `addi` *(medium)* — HAND ENCODING

**Problem.** Encode `addi x5, x6, 10` into a 32-bit hex word. Build up the fields of
the I format individually.

**Solution.**

💡 The I format and the field boundaries: [Chapter 6](06-riscv-isa.md), complete
encodings in [BR](BR-befehlsliste-vollstaendig.md).

**I format:**

```
   31                20 19   15 14 12 11   7 6      0
  ┌────────────────────┬───────┬─────┬──────┬────────┐
  │   imm[11:0]         │ rs1   │ f3  │  rd  │ opcode │
  └────────────────────┴───────┴─────┴──────┴────────┘
```

Fields for `addi x5, x6, 10`:

| Field | Value | binary |
|-------|-------|--------|
| `imm[11:0]` = 10 | 10 | `0000 0000 1010` (12 bits) |
| `rs1` = x6 | 6 | `00110` (5 bits) |
| `funct3` (ADDI) | 0 | `000` (3 bits) |
| `rd` = x5 | 5 | `00101` (5 bits) |
| `opcode` (OP-IMM) | `0x13` | `0010011` (7 bits) |

Lined up (from bit 31 to 0):

```
   000000001010 00110 000 00101 0010011
   └─ imm ────┘ └rs1┘ └f3┘└ rd┘ └opcode┘
```

In groups of four from the left:

```
   0000 0000 1010 0011 0000 0010 1001 0011
     0    0    A    3    0    2    9    3
```

→ **`addi x5, x6, 10` = `0x00A30293`**.

Check of the fields: `0x...0293` ends in `0010011` ✓ (OP-IMM), `funct3=000` ✓,
`imm` field `0x00A = 10` ✓.

---

### UE1.13 – Hand-encoding `add` and `sw` *(medium)* — HAND ENCODING

**Problem.** Encode
1. `add x1, x2, x3` (R format) and
2. `sw x11, 12(x2)` (S format)
each into 32-bit hex.

**Solution.**

💡 R and S format, the split store immediate: [Chapter 6](06-riscv-isa.md),
[BR](BR-befehlsliste-vollstaendig.md).

*(1) `add x1, x2, x3` – R format:*

```
   31      25 24  20 19  15 14 12 11  7 6     0
  ┌──────────┬──────┬──────┬─────┬─────┬───────┐
  │ funct7   │ rs2  │ rs1  │ f3  │ rd  │opcode │
  └──────────┴──────┴──────┴─────┴─────┴───────┘
```

| Field | Value | binary |
|-------|-------|--------|
| `funct7` (ADD) | 0 | `0000000` |
| `rs2` = x3 | 3 | `00011` |
| `rs1` = x2 | 2 | `00010` |
| `funct3` (ADD) | 0 | `000` |
| `rd` = x1 | 1 | `00001` |
| `opcode` (OP) | `0x33` | `0110011` |

```
   0000000 00011 00010 000 00001 0110011
   → 0000 0000 0011 0001 0000 0000 1011 0011
     = 0x003100B3
```

→ **`add x1, x2, x3` = `0x003100B3`**. (Note: `sub` would be identical, but with
`funct7 = 0100000` → `0x403100B3`.)

*(2) `sw x11, 12(x2)` – S format:* Here the **immediate is split up** – `imm[11:5]`
at the top, `imm[4:0]` at the bottom. `imm = 12 = 0000 0000 1100`, so
`imm[11:5] = 0000000`, `imm[4:0] = 01100`.

```
   31      25 24  20 19  15 14 12 11   7 6     0
  ┌──────────┬──────┬──────┬─────┬──────┬───────┐
  │imm[11:5] │ rs2  │ rs1  │ f3  │imm4:0│opcode │
  └──────────┴──────┴──────┴─────┴──────┴───────┘
```

| Field | Value | binary |
|-------|-------|--------|
| `imm[11:5]` | 0 | `0000000` |
| `rs2` = x11 (source) | 11 | `01011` |
| `rs1` = x2 (base) | 2 | `00010` |
| `funct3` (SW) | 2 | `010` |
| `imm[4:0]` = 12 | 12 | `01100` |
| `opcode` (STORE) | `0x23` | `0100011` |

```
   0000000 01011 00010 010 01100 0100011
   → 0000 0000 1011 0001 0010 0110 0010 0011
     = 0x00B12623
```

→ **`sw x11, 12(x2)` = `0x00B12623`**. Remember: for `sw`, `rs2` is the *stored*
source and `rs1` the *base address* – there is no `rd`, hence the split immediate.

---

### UE1.14 – Encoding `beq` with a negative offset *(demanding)* — HAND ENCODING

**Problem.** A loop jumps backward. At address `0x0000_0020` stands
`beq x5, x6, LABEL`, and `LABEL` is at `0x0000_0018`. Encode the instruction into
32-bit hex. Pay attention to the B format and its nested immediate.

**Solution.**

💡 The B format encodes `imm[12|10:5]` and `imm[4:1|11]` separately, and the bit
`imm[0]` is always 0 (jump targets are 2-byte aligned): [Chapter 6](06-riscv-isa.md),
[BR](BR-befehlsliste-vollstaendig.md).

**Step 1 – compute the offset.** Branches are **PC-relative**:

```
   offset = Ziel − aktueller PC = 0x18 − 0x20 = −8
```

**Step 2 – −8 as a 13-bit two's complement** (the B immediate extends from bit 12 to
bit 1, bit 0 is implicitly 0):

```
   +8  (13 Bit): 0 0000 0000 1000
   −8          : 1 1111 1111 1000
                 └ Bit12          └ Bit0 (=0)
```

Extract the fields: `imm[12]=1`, `imm[11]=1`, `imm[10:5]=111111`, `imm[4:1]=1100`.

**Step 3 – insert into the B format:**

```
   31  30     25 24  20 19  15 14 12 11    8   7    6     0
  ┌───┬─────────┬──────┬──────┬─────┬────────┬─────┬───────┐
  │b12│imm[10:5]│ rs2  │ rs1  │ f3  │imm[4:1]│b11  │opcode │
  └───┴─────────┴──────┴──────┴─────┴────────┴─────┴───────┘
```

| Field | Value | binary |
|-------|-------|--------|
| `imm[12]` | 1 | `1` |
| `imm[10:5]` | `111111` | `111111` |
| `rs2` = x6 | 6 | `00110` |
| `rs1` = x5 | 5 | `00101` |
| `funct3` (BEQ) | 0 | `000` |
| `imm[4:1]` | `1100` | `1100` |
| `imm[11]` | 1 | `1` |
| `opcode` (BRANCH) | `0x63` | `1100011` |

```
   1 111111 00110 00101 000 1100 1 1100011
   → 1111 1110 0110 0010 1000 1100 1110 0011
     = 0xFE628CE3
```

→ **`beq x5, x6, −8` = `0xFE628CE3`**.

**Cross-check (forward jump).** If the target were `+16` away (`offset = +16`), then
`imm = 0 0000 0001 0000`: `imm[12]=0, imm[11]=0, imm[10:5]=000000, imm[4:1]=1000`
→ `0x00628863`. You can see: the upper byte `0x00` vs. `0xFE` carries the sign of
the jump – that is exactly what the top immediate bit is for.

---

## Group G – Our own core

### UE1.15 – Multi-cycle FSM: how many clock cycles? *(medium)*

**Problem.** Our core is **multi-cycle** with the FSM
`S_FETCH → S_FWAIT → S_EXEC → (S_LWAIT / S_SWAIT) → S_FETCH`.
1. Roughly how many clock cycles does an `add` need, an `lw`?
2. The M extension: how many clock cycles does `mul` cost, how many `div`? Why the
   difference?
3. What is special about `amoswap.w` and the pair `lr.w`/`sc.w` in the datapath?

**Solution.**

💡 The FSM and its states: [Chapter 7](07-rv32i-kern.md); multiplier/divider:
[Chapter 8](08-m-extension.md); atomics: [Chapter 9](09-a-extension.md).

*(1)*
- **`add`:** runs through `FETCH → FWAIT → EXEC` → back to FETCH. That is **3
  states**, so roughly **3 clock cycles** (plus any memory wait cycles when
  fetching).
- **`lw`:** additionally `S_LWAIT`, to wait for the data:
  `FETCH → FWAIT → EXEC → LWAIT` → **4 clock cycles** (more if the memory
  acknowledges slowly, e.g. SDRAM).

Key point: because there is only *one* set of hardware, the FSM switches it over
clock by clock – not every instruction is equally fast.

*(2)*
- **`mul`:** **1 clock cycle** in the arithmetic unit. Synthesis maps
  `x_rs1 * x_rs2` onto a **DSP block** (`MULT36X36`), which delivers the 64-bit
  product in one clock cycle.
- **`div`:** **~32 clock cycles**. There is no division DSP; the core computes
  iteratively (restoring division) in state `S_DIV` – **one clock cycle per result
  bit**, i.e. 32 for a 32-bit result.
- **Why:** Multiplication can be done in one go with lots of parallel hardware (the
  DSP); division is inherently serial (each digit depends on the remainder of the
  previous one), like long division on paper.

*(3)* `amoswap.w` is an **indivisible** read-modify-write sequence: for it, the core
passes through its own states (`S_AMO_LD` loads the old word, `S_AMO_ST` writes the
new one back), without any other access getting the bus in between. With
`lr.w`/`sc.w`, the core remembers a **reservation** on the loaded address; `sc.w`
writes only if the reservation still holds (success → 0, failure → 1, without
writing). Both are the hardware basis for locks – important as soon as more than one
hart competes for memory.

---

### UE1.16 – Traps, CLINT timer and SoC address decoding *(medium)*

**Problem.**
1. Which `mcause` code appears after (a) `ecall` from U-mode, (b) `ecall` from
   S-mode, (c) an illegal instruction, (d) a machine timer interrupt?
2. The `mtime` counter runs at **27 MHz** (+1 per clock). To what value must you set
   `mtimecmp` so that the timer fires in exactly **1 ms** or **in 10 ms** (starting
   from `mtime = T`)?
3. The CPU places the address `0x8020_503C`. Which SoC block responds – and why? And
   for `0x0200_0008`?

**Solution.**

💡 `mcause` codes and the trap flow: [Chapter 10](10-privilegien-csr-traps.md);
CLINT `mtime`/`mtimecmp`: [Chapter 12](12-clint-plic.md); the bus fabric and address
map: [Chapter 14](14-soc-top.md).

*(1)* The top bit of `mcause` separates **interrupt (1)** from **exception (0)**:

| Event | mcause |
|-------|--------|
| (a) `ecall` from U-mode | `8` |
| (b) `ecall` from S-mode | `9` (that is the line to the SBI) |
| (c) illegal instruction | `2` |
| (d) machine timer interrupt | `0x8000_0007` (bit 31 = interrupt, code 7 = timer) |

*(2)* 27 MHz → **27000 clock cycles = 1 ms** (27·10⁶ / 1000). So:

```
   1 ms : mtimecmp = T + 27000      (= T + 0x6978)
   10 ms: mtimecmp = T + 270000     (= T + 0x41EB0)
```

⚠️ After writing, `mtime` must first rise *above* `mtimecmp`; if you forget the
calculation and set too small a value (`≤ mtime`), the timer fires again immediately
– the classic continuous firing ([Chapter 12](12-clint-plic.md)).

*(3)* The bus fabric decodes by upper address bits:
- `0x8020_503C`: **bit 31 = 1** → the access goes to the **SDRAM** (via the adapter).
  (It is exactly the physical address from UE1.17 below.)
- `0x0200_0008`: exact hit address of the **UART** (transmit register). Boot RAM
  would be at `0x0000_00xx` (`< BRAM_BYTES`), CLINT at `0x0200_4000`/`0x0200_BFF8`.

---

### UE1.17 – Sv32 page walk by hand *(demanding)* — WORKING IT OUT

**Problem.** Translate the virtual address **`0x0100_703C`** (S-mode, read/write
access) to physical. Given:
- `satp` points to the root table at physical **`0x8000_0000`**, mode Sv32.
- The root entry for this address is a **pointer** to a second table at physical
  **`0x8000_1000`**.
- The leaf entry maps to the physical page **`0x8020_5000`** (rights V R W A D).

Work step by step: split the fields, determine both PTE addresses, form the PTEs,
assemble the physical address.

**Solution.**

💡 Sv32 splits the address into VPN[1] | VPN[0] | offset; the walker reads a PTE
twice: [Chapter 11](11-mmu-sv32.md), fully worked through in
[V2](V2-mmu-walk-beispiel.md).

**Step 0 – split the address** (offset 12 bits, VPN[0] and VPN[1] 10 bits each):

```
   0x0100703C = 0000 0001 0000 0000 0111 0000 0011 1100
                └──── VPN[1] ───┘└──── VPN[0] ──┘└─ Offset ─┘
                   Bits 31..22      Bits 21..12    Bits 11..0
```

- **VPN[1]** = `0x0100703C >> 22` = **4**
- **VPN[0]** = `(0x0100703C >> 12) & 0x3FF` = `0x1007 & 0x3FF` = **7**
- **Offset** = `0x0100703C & 0xFFF` = **`0x03C`** (stays unchanged!)

**Step 1 – root table from `satp`.** Base = `0x8000_0000`. (`satp` would have the
value `(1<<31) | (0x80000000 >> 12) = 0x8008_0000`.)

**Step 2 – read the level-1 entry** (index VPN[1]=4, 4 bytes per entry):

```
   Adresse = Wurzelbasis + VPN[1]·4 = 0x8000_0000 + 4·4
           = 0x8000_0000 + 0x10 = 0x8000_0010
```

There lies the **pointer** to the 2nd table (`0x8000_1000`):

```
   PTE1 = (0x80001000 >> 12) << 10 | V
        = 0x80001 << 10 | 1 = 0x2000_0401
```

Check: V=1 ✓, R=W=X=0 → **pointer**, not leaf. Next table:
`(0x20000401 >> 10) << 12 = 0x8000_1000` ✓.

**Step 3 – read the level-2 entry** (index VPN[0]=7):

```
   Adresse = 0x8000_1000 + VPN[0]·4 = 0x8000_1000 + 7·4
           = 0x8000_1000 + 0x1C = 0x8000_101C
```

There lies the **leaf** to page `0x8020_5000` with rights V|R|W|A|D
(`1|2|4|64|128 = 0xC7`):

```
   PTE2 = (0x80205000 >> 12) << 10 | 0xC7
        = 0x80205 << 10 | 0xC7 = 0x2008_14C7
```

Check: V=1 ✓, R/W set → **leaf**, rights fit read/write in S-mode ✓, A=1 → no
write-back needed. Physical page: `(0x200814C7 >> 10) << 12 = 0x8020_5000`.

**Step 4 – assemble the physical address** (page + unchanged offset):

```
   PA = 0x8020_5000 | 0x03C = 0x8020_503C
```

**Result:** `0x0100_703C` (virtual) → **`0x8020_503C`** (physical).

```
   VA 0x0100703C
     │ VPN1=4              VPN0=7            Offset=0x03C
     ▼                                            │
   satp → Wurzel @0x8000_0000                     │
     │ +4·4 = +0x10                                │
     ▼                                            │
   Zeiger → 2.Tabelle @0x8000_1000                 │
     │ +7·4 = +0x1C                                │
     ▼                                            │
   Blatt → phys. Seite 0x8020_5000 ───────────────┤
                                                   ▼
                     physisch: 0x8020_5000 | 0x03C = 0x8020_503C
```

(This physical address, since bit 31 = 1, lands at the **SDRAM** in UE1.16.)

---

## Group H – Multicore and simulation

### UE1.18 – Estimating CPI/MIPS, and why "green in iverilog" does not mean "runs on the board" *(demanding)*

**Problem.**
1. Our core needs on average **5 clock cycles per instruction** (CPI = 5) and runs at
   **27 MHz**. How many instructions per second (roughly, in MIPS) does one hart
   manage?
2. A **dual core** (two identical harts) shares the same memory bus. Does the
   computing power really double? Give reasons.
3. A testbench runs through error-free in **iverilog** (waveform "green"), but on the
   board the design **hangs**. Name three typical causes.

**Solution.**

💡 Multi-cycle and CPI: [Chapter 7](07-rv32i-kern.md), [G5](G5-pipelining-timing.md);
the dual core: [MC](MC-multicore-variante.md); simulation vs. real hardware:
[G17](G17-digitale-signale.md), [Chapter 14](14-soc-top.md).

*(1)* Instructions per second = clock / CPI:

```
   IPS = 27·10⁶ Hz / 5 = 5,4·10⁶  ≈ 5,4 MIPS
```

A single hart thus manages roughly **5.4 million instructions per second**. (For
comparison: a pipeline with CPI ≈ 1 would be about 5× faster at the same clock –
but bought with a shorter critical path, see [G5](G5-pipelining-timing.md).)

*(2)* **No, not quite double.** Two harts could in theory execute 2× as many
instructions, but they **share one memory bus**. If core A is just loading while
core B also has to access, one waits – the fabric serializes the accesses. Real
speedup < 2×, depending on how often both want the bus at the same time (memory
contention). That is why atomics ([Chapter 9](09-a-extension.md)) and fair bus
arbitration are necessary as soon as two harts touch the same data.

*(3)* "Green in simulation, dead on the board" almost always has one of the
following causes – the simulation doesn't know the *physics*:

| Cause | Why iverilog doesn't see it |
|-------|-----------------------------|
| **Timing violated** (`fmax < 27 MHz`) | iverilog simulates *functionally*, without gate delays – a too-long critical path only shows up on the real chip ([G5](G5-pipelining-timing.md)). |
| **Clock/reset differ in reality** (PLL not locked, reset released asynchronously) | In simulation the clock is ideal and the reset synchronous; on the board you need a clean reset synchronizer ([G17](G17-digitale-signale.md)). |
| **Metastability at asynchronous inputs** (button, UART RX) | In simulation all changes are "edge-clean"; in reality you must synchronize through two FFs, otherwise an FF tips over uncontrolled ([G17](G17-digitale-signale.md)). |

Further classics: a memory model in the testbench that acknowledges faster/more
ideally than the real SDRAM, or pin assignments (constraints) that exist only on the
board. **Mnemonic:** The simulation proves the *logic*, not the *electronics* – both
must be right.

---

*End of the exercises for Volume 1. Anyone who can work through all 18 problems
without looking at the solution has truly understood the path from the transistor to
the finished CPU.*
