# U1 – Exercises with Worked Solutions

This closing chapter gathers the whole book into **exercises with fully worked
model solutions**. It is meant for *self-testing*: cover the solution, work it out
yourself, compare. The exercises are loosely grouped by part of the book and, within
each group, sorted **easy → medium → challenging**. Every solution shows the
**calculation or the reasoning**, not just the result – just like the rest of the
book.

> **How to read this chapter.** Grab a piece of paper. Read only the **Exercise**
> block, work it out, and only then open up the **Solution** block below it. The 💡
> hints point to the chapter where the material is covered.

---

## U1.1 – Converting number systems *(easy)*

**Exercise.** Convert – in each case into both of the other systems:
1. `0b1011_0101` → decimal and hexadecimal
2. `181` (decimal) → binary
3. `0x2F` → decimal and binary

**Solution.**

*(1) Binary → decimal:* add up the place values of the set bits (see
[G2](G2-zahlensysteme.md)):

```
   1011 0101
   ││││ │││└ 2⁰ = 1·1 =   1
   ││││ ││└─ 2¹ = 2·0 =   0
   ││││ │└── 2² = 4·1 =   4
   ││││ └─── 2³ = 8·0 =   0
   │││└───── 2⁴ =16·1 =  16
   ││└────── 2⁵ =32·0 =   0
   │└─────── 2⁶ =64·1 =  64
   └──────── 2⁷=128·1 = 128
                       ─────
                        181
```

*Binary → hex:* split into groups of four: `1011 | 0101` → `B | 5` = **`0xB5`**.

*(2) Decimal → binary:* divide by 2 repeatedly, read the remainders from bottom to top:

```
   181 : 2 = 90 R 1   ▲
    90 : 2 = 45 R 0   │  read from the bottom:
    45 : 2 = 22 R 1   │  1011 0101
    22 : 2 = 11 R 0   │
    11 : 2 =  5 R 1   │
     5 : 2 =  2 R 1   │
     2 : 2 =  1 R 0   │
     1 : 2 =  0 R 1   │
```

→ `0b1011_0101` (check: identical to exercise 1 ✓).

*(3)* `0x2F`: convert the hex digits to nibbles one by one: `2`→`0010`, `F`→`1111` → `0b0010_1111`.
Decimal: `2·16 + 15 = 47`.

| Value | binary | decimal | hex |
|-------|--------|--------:|-----|
| a | `1011 0101` | 181 | `0xB5` |
| b | `1011 0101` | 181 | `0xB5` |
| c | `0010 1111` | 47 | `0x2F` |

---

## U1.2 – Two's complement: −5 as an 8-bit value *(easy)*

**Exercise.** Represent `−5` as an 8-bit two's complement number (recipe: invert, +1).
Give the result in hex and prove by back-calculation that it really is `−5`.

**Solution.**

```
   +5         :  0000 0101
   invert     :  1111 1010    (flip every bit = one's complement)
   +1         :  1111 1011    = −5   →  0xFB
```

**Check** via the place values – in two's complement the top bit has the place value
**−128** (see [G2.6](G2-zahlensysteme.md)):

```
   1111 1011
   └ −128 +64 +32 +16 +8 +0 +2 +1
     = −128 + 123 = −5   ✓
```

💡 **As a sanity check, the pattern for −1:** inverting `0000 0001` → `1111 1110`,
+1 → `1111 1111` = `0xFF`. In two's complement, **−1 is always "all bits 1"**,
regardless of the word width.

---

## U1.3 – 8-bit addition with carry and overflow detection *(medium)*

**Exercise.** Add in 8 bits and state the **carry-out** (unsigned overflow) and the
**overflow** (signed overflow) in each case. Interpret the result once as unsigned and
once as signed:
1. `100 + 50`
2. `200 + 100`

**Solution.** Rule of thumb ([G2.10](G2-zahlensysteme.md)): **Carry** reports the
overflow of the *unsigned* interpretation (the carry falls out of bit 7); **overflow**
reports the *signed* overflow and occurs exactly when the carry **into** the top bit
and the carry **out of** the top bit are *different*.

*(1) 100 + 50:*

```
   100 = 0110 0100
    50 = 0011 0010
       + ─────────
         1001 0110   = 0x96
```

- Carry-out = **0** (no carry out of bit 7). Unsigned: `100+50 = 150` fits into
  0…255 → **correct**, no carry.
- Overflow: carry **into** bit 7 = 1 (from bit 6: `1+0+carry`), carry **out of**
  bit 7 = 0 → **different → overflow = 1**. Signed: both addends are positive
  (MSB 0), the result `1001 0110` has MSB 1 = **−106** → visibly wrong (`+100+50`
  can never be negative).

*(2) 200 + 100:*

```
   200 = 1100 1000
   100 = 0110 0100
       + ─────────
       1 0010 1100   = carry 1, byte 0x2C
```

- Carry-out = **1**. Unsigned: `200+100 = 300` does **not** fit into 0…255; the byte
  shows `0x2C = 44 = 300 − 256` → **unsigned overflow**.
- Overflow: read as signed, `200 = −56` and `100 = +100`; the sum `44` lies within
  −128…+127 → **no** signed overflow (the carries into and out of bit 7 are both 1,
  hence *equal*).

| Calculation | Byte result | Carry | Overflow | unsigned | signed |
|-------------|-------------|:-----:|:--------:|----------|--------|
| 100 + 50 | `1001 0110` | 0 | **1** | 150 ✓ | −106 ✗ |
| 200 + 100 | `0010 1100` | **1** | 0 | 44 ✗ (=300−256) | 44 ✓ |

💡 The same addition can report one and not the other – that is why
RV32 keeps the two cases apart and has *no* flags at all, but checks in software
when needed.

---

## U1.4 – Applying De Morgan *(easy)*

**Exercise.** Transform using De Morgan and simplify the C condition so that **no
outer `!`** remains:

```c
if ( !(x > 0 && y < 10) ) { ... }
```

**Solution.** De Morgan ([G3](G3-boolesche-logik.md)):
`¬(A ∧ B) = ¬A ∨ ¬B` and `¬(A ∨ B) = ¬A ∧ ¬B`. The `!` is pulled inwards;
in the process `∧ ↔ ∨` **flips** and **each sub-statement is negated**:

```
   ¬( (x>0) ∧ (y<10) )
 = ¬(x>0) ∨ ¬(y<10)
 = (x<=0) ∨ (y>=10)
```

The negated comparisons: `¬(x>0)` is `x<=0`, `¬(y<10)` is `y>=10`. So:

```c
if ( x <= 0 || y >= 10 ) { ... }
```

💡 **Cross-check with a corner case:** `x=5, y=20`. Original: `!(true && false)=!(false)=true`.
Transformed: `(5<=0) || (20>=10) = false || true = true` ✓. Both yield the same –
this must hold for *all* combinations, otherwise the transformation was wrong.

---

## U1.5 – Minimizing a truth table *(medium)*

**Exercise.** Given the function `F(A,B,C)`, which is `1` exactly when
**at least two** of the three inputs are `1` (the *majority function*). Set up the
truth table and minimize `F` to the shortest possible Boolean expression.

**Solution.** Truth table (`1` as soon as ≥ 2 ones):

| A | B | C | F |
|:-:|:-:|:-:|:-:|
| 0 | 0 | 0 | 0 |
| 0 | 0 | 1 | 0 |
| 0 | 1 | 0 | 0 |
| 0 | 1 | 1 | **1** |
| 1 | 0 | 0 | 0 |
| 1 | 0 | 1 | **1** |
| 1 | 1 | 0 | **1** |
| 1 | 1 | 1 | **1** |

The four ones as minterms: `F = A'BC + AB'C + ABC' + ABC`.

Minimization by **combining adjacent terms** (in each case one variable drops out,
because it appears in both its `0` and `1` form):

```
   ABC' + ABC = AB         (C drops out)
   AB'C + ABC = AC         (B drops out)
   A'BC + ABC = BC         (A drops out)
```

`ABC` may be used several times (idempotent: `X + X = X`). Result:

```
   F = AB + AC + BC
```

💡 This is the well-known **majority (carry) logic**: precisely the `Cout` of the
full adder from [G2.8](G2-zahlensysteme.md) is `Cout = AB + Cin·A + Cin·B` –
the same structure. From 4 terms with 3 variables each down to 3 terms with 2 variables each –
fewer gates, shorter path.

---

## U1.6 – Rebuilding with NAND only *(medium)*

**Exercise.** NAND is a **universal gate**: any logic can be built from NAND alone.
Show how to realize **NOT, AND and OR** using only NAND gates.

**Solution.** Starting point: `A NAND B = ¬(A ∧ B)`.

**NOT** – tie both inputs together:

```
   NOT A = A NAND A = ¬(A ∧ A) = ¬A        (1 gate)
```

**AND** – NAND already negates; so negate the result once more:

```
   A AND B = ¬(A NAND B) = (A NAND B) NAND (A NAND B)   (2 gates)
```

**OR** – via De Morgan: `A ∨ B = ¬(¬A ∧ ¬B)`. The two `¬` are one NAND each,
the outer `¬(… ∧ …)` is the NAND itself:

```
   A OR B = (A NAND A) NAND (B NAND B)                  (3 gates)
            └─ ¬A ─┘        └─ ¬B ─┘
          = ¬(¬A ∧ ¬B) = A ∨ B
```

📐 **OR from three NANDs:**

```
   A ─┬─[NAND]── ¬A ─┐
      └──┘            ├─[NAND]── A OR B
   B ─┬─[NAND]── ¬B ─┘
      └──┘
```

💡 This is exactly why an FPGA with just a single cell type (the LUT, see
[Chapter 2](02-fpga-grundlagen.md)) can form *any* function – universality at
gate level. For the Boolean algebra behind it: [G3](G3-boolesche-logik.md).

---

## U1.7 – Designing a small FSM *(medium)*

**Exercise.** Design a **Moore machine** that detects the bit sequence **`101`** on a
serial input `x` (one bit per clock) and outputs `y=1` in the clock cycle of the match.
Overlaps count (`10101` contains two matches). Give the **state table** and
a state diagram.

**Solution.** Four states, named after the prefix matched so far:

| State | Meaning (seen) | x=0 → | x=1 → | Output y |
|-------|----------------|-------|-------|:--------:|
| **S0** | nothing / reset | S0 | S1 | 0 |
| **S1** | `…1` | S2 | S1 | 0 |
| **S2** | `…10` | S0 | **S3** | 0 |
| **S3** | `…101` (match!) | S2 | S1 | **1** |

Rationale for the tricky edges:
- In **S1** on another `1`: the old `1` is used up, the new `1` is now
  the prefix → stay in S1.
- In **S3** (`101` just detected) the **overlap** counts: the last `1` can be the
  start of the next `101`. On `1` → S1, on `0` → S2 (`…10`).

```mermaid
stateDiagram-v2
    [*] --> S0
    S0 --> S1: x=1
    S0 --> S0: x=0
    S1 --> S1: x=1
    S1 --> S2: x=0
    S2 --> S3: x=1
    S2 --> S0: x=0
    S3 --> S1: x=1
    S3 --> S2: x=0
    note right of S3: y = 1
```

💡 **Run through `1 0 1 0 1`:** S0→S1→S2→**S3 (y=1)**→S2→**S3 (y=1)**. Two matches,
overlapping – as required. For the theory of state machines and their implementation in
flip-flops: [G4](G4-flipflops-fsm.md). Our SDRAM controller and the UART are
exactly such FSMs ([Chapter 13](13-sdram.md), [K11](K11-code-uart.md)).

---

## U1.8 – Setup time and fmax from gate delays *(challenging)*

**Exercise.** A register-to-register path has the following delays:

| Quantity | Symbol | Value |
|----------|--------|-------|
| Clock-to-Q of the source flip-flop | t_cq | 0.5 ns |
| combinational logic (4 gates at 1.2 ns each) | t_logic | 4.8 ns |
| wiring (routing) | t_route | 0.8 ns |
| Setup time of the destination flip-flop | t_su | 0.3 ns |

Calculate the **minimum clock period** and the **maximum clock frequency** `fmax`.
How much headroom (slack) remains at our **27 MHz**?

**Solution.** For the data to be stable at the destination FF **in time before** the
next clock edge, the clock period must accommodate all delays along the path
(see [G5](G5-pipelining-timing.md)):

```
   T_min = t_cq + t_logic + t_route + t_su
         = 0.5 + 4.8 + 0.8 + 0.3   ns
         = 6.4 ns
```

From that, the maximum frequency:

```
   fmax = 1 / T_min = 1 / 6.4 ns = 156.25 MHz
```

At **27 MHz** the clock period is `1 / 27 MHz = 37.0 ns`. Only
6.4 ns are needed, so a **slack** of `37.0 − 6.4 = 30.6 ns` remains – very comfortable.

⚠️ **Pitfall.** The longest such path in the entire design determines `fmax` – the
**critical path**. If there were 20 gates in series instead of 4 (`t_logic = 24 ns`),
`T_min = 25.6 ns` → `fmax ≈ 39 MHz`; 27 MHz would still work, 50 MHz would not. That is why
hardware likes short logic chains (cf. the long ripple-carry path in
[G2.9](G2-zahlensysteme.md)).

---

## U1.9 – Encoding an `addi` instruction by hand *(medium)*

**Exercise.** Encode `addi x5, x6, 10` into the 32-bit machine word (hex). Use the
I-format from [Chapter 6](06-riscv-isa.md).

**Solution.** Collect the fields:
- `opcode` (OP-IMM) = `0010011`
- `funct3` (ADDI) = `000`
- `rd = x5` = `00101`
- `rs1 = x6` = `00110`
- `imm = 10` = 12-bit constant `0000 0000 1010`

I-format layout: `imm[11:0] | rs1 | funct3 | rd | opcode`

```
   imm[11:0]      rs1    f3   rd     opcode
   000000001010   00110  000  00101  0010011
```

Pushed together into 32 bits and grouped into nibbles:

```
   0000 0000 1010 0011 0000 0010 1001 0011
     0    0    A    3    0    2    9    3
```

→ **`0x00A30293`**

💡 **Cross-check technique:** when decoding, `ir[11:7]` yields `rd`. From `0x00A30293`,
`ir[11:7] = 00101 = x5` ✓ and `ir[19:15] = 00110 = x6` ✓. This splitting by
bit selection is exactly the *decode* stage of our core ([K1](K1-code-rv32i.md)).

---

## U1.10 – Encoding an `lw` instruction *(medium)*

**Exercise.** Encode `lw x15, 8(x2)` (load a word from address `x2 + 8` into `x15`).
`lw` is also I-format, but with `opcode = 0000011` and `funct3 = 010`.

**Solution.**
- `opcode` (LOAD) = `0000011`
- `funct3` (LW) = `010`
- `rd = x15` = `01111`
- `rs1 = x2` = `00010`
- `imm = 8` = `0000 0000 1000`

```
   imm[11:0]      rs1    f3   rd     opcode
   000000001000   00010  010  01111  0000011
```

In nibbles:

```
   0000 0000 1000 0001 0010 0111 1000 0011
     0    0    8    1    2    7    8    3
```

→ **`0x00812783`**

💡 For a store (`sw`, S-format) the immediate is *split* across two fields
(`imm[11:5]` and `imm[4:0]`), because the register fields `rs1`/`rs2` are to
stay in fixed positions – see the format figure in [6.4](06-riscv-isa.md).

---

## U1.11 – Encoding a `beq` branch *(challenging)*

**Exercise.** Encode `beq a0, a1, 16` – a conditional branch **+16 bytes** forward
if `a0 == a1`. The B-format scatters the immediate in a particularly tricky way.

**Solution.** `a0 = x10 = 01010`, `a1 = x11 = 01011`, `opcode (BRANCH) = 1100011`,
`funct3 (BEQ) = 000`. The branch offset is always **even** (bit 0 implicitly 0); the
immediate encodes `imm[12:1]`.

`16` = `0b1_0000`, so `imm[4] = 1`, all other bits 0. The B-format fields:

| Field | Bits in the instruction | Value |
|-------|-------------------------|-------|
| `imm[12]` | bit 31 | 0 |
| `imm[10:5]` | bits 30–25 | 000000 |
| `rs2 = a1` | bits 24–20 | 01011 |
| `rs1 = a0` | bits 19–15 | 01010 |
| `funct3` | bits 14–12 | 000 |
| `imm[4:1]` | bits 11–8 | 1000 |
| `imm[11]` | bit 7 | 0 |
| `opcode` | bits 6–0 | 1100011 |

Assembled and in nibbles:

```
   0000 0000 1011 0101 0000 1000 0110 0011
     0    0    B    5    0    8    6    3
```

→ **`0x00B50863`**

💡 **Check by decoding back:** `imm[12]=0, imm[11]=0, imm[10:5]=000000,
imm[4:1]=1000` → `imm[12:1] = 0b000000001000` → ·2 (bit 0 = 0) = **16** ✓. The
twisted bit distribution saves hardware: `rs1`/`rs2` sit in the
same place in *all* formats, so the decoder never has to look for them ([6.4](06-riscv-isa.md)).

---

## U1.12 – Reading assembly + the register ABI *(medium)*

**Exercise.** What does this snippet do, and how often is the body executed?

```asm
        addi t0, zero, 10     # (1)
loop:
        addi t0, t0, -1       # (2)
        bne  t0, zero, loop   # (3)
```

Also answer: (a) Which register holds the **return address** after
a `jal`? (b) Which register is the **stack pointer**? (c) Is `t0`
*caller-saved* or *callee-saved*?

**Solution.** Flow:
- `(1)` loads `t0 = 0 + 10 = 10` (`zero` is the hard-wired zero register `x0`).
- `(2)` subtracts `1` in every round.
- `(3)` jumps back to `loop` **as long as `t0 ≠ 0`**.

`t0` runs `10 → 9 → … → 1 → 0`. At the value `0`, `bne` is *not* satisfied and the loop
terminates. The body (`(2)`+`(3)`) is therefore executed **10 times**. It is a
simple **counting loop** `for (i=10; i!=0; i--)`.

ABI answers ([6.3](06-riscv-isa.md)):

| Question | Register | Remark |
|----------|----------|--------|
| (a) return address | `ra = x1` | `jal` stores the address of the following instruction there |
| (b) stack pointer | `sp = x2` | points to the top of the stack |
| (c) `t0 = x5` | **caller-saved** (temporary) | whoever needs `t0` across a call must save it themselves |

💡 The ABI is purely a *software convention*, but it shows up everywhere – e.g. when
jumping into the Linux kernel, where `a0` holds the hart ID and `a1` the device-tree pointer
([Chapter 17](17-boot-chain.md)).

---

## U1.13 – Translating a virtual address with Sv32 *(challenging)*

**Exercise.** Translate the virtual address **`0x0080_3ABC`** to a physical one. Given:
- `satp` points to the root page table at physical **`0x0020_0000`**,
- the root entry (level 1) for this address is a **pointer** to the next
  table at physical `0x0020_1000` (not a leaf),
- the leaf entry (level 0) maps to the physical page **`0x0005_6000`**
  (`V,R,W` set).

First split it into VPN[1] / VPN[0] / offset and go through the walk step by step
(cf. [V2](V2-mmu-walk-beispiel.md), [Chapter 11](11-mmu-sv32.md)).

**Solution.** Sv32 splits the 32-bit address into **10 + 10 + 12 bits**:

```
   0x0080_3ABC = 0000 0000 1000 0000 0011 1010 1011 1100
                 └──── VPN[1] ───┘└──── VPN[0] ──┘└ Offset ┘
```

```
   VPN[1] = VA >> 22            = 0x00803ABC >> 22        = 2
   VPN[0] = (VA >> 12) & 0x3FF  = 0x803 & 0x3FF           = 3
   Offset = VA & 0xFFF                                    = 0xABC
```

**Step 1 – read the level-1 entry** (index = VPN[1]):

```
   Address = root base + VPN[1]·4 = 0x0020_0000 + 2·4 = 0x0020_0008
```

There sits a **pointer PTE** (R=W=X=0) → next table at `0x0020_1000`.

**Step 2 – read the level-0 entry** (index = VPN[0]):

```
   Address = 0x0020_1000 + VPN[0]·4 = 0x0020_1000 + 3·4 = 0x0020_100C
```

There sits a **leaf PTE** (R/W set) → physical page `0x0005_6000`.

**Step 3 – combine the page with the unchanged offset:**

```
   physical address  = physical page | offset
                     = 0x0005_6000 | 0xABC
                     = 0x0005_6ABC
```

**Result:** `0x0080_3ABC` (virtual) → **`0x0005_6ABC`** (physical).

💡 **4 KB vs. 4 MB.** The **offset always stays the same** – it is never translated.
Here the level-1 PTE was a *pointer*, hence two levels → **4 KB page** (12 offset bits).
Had the level-1 PTE itself been a **leaf**, it would map a **4 MB megapage**:
then VPN[0] *and* the 12-bit offset together form a 22-bit offset
(2²² = 4 MB) – a walk with only **one** level. Megapages save page tables and
TLB entries for large contiguous regions.

---

## U1.14 – Splitting a linear address into bank / row / column *(medium)*

**Exercise.** For this exercise assume the following SDRAM geometry –
matching our **8 MB** ([Chapter 13](13-sdram.md)):

| Quantity | Bits | Count |
|----------|-----:|------:|
| Byte offset in word | 2 | 4 bytes |
| Column | 8 | 256 |
| Row | 11 | 2048 |
| Bank | 2 | 4 |

(Sum `2+8+11+2 = 23 bits = 2²³ = 8 MB` ✓.) The address layout from bottom to top:
`[ Bank(2) | Row(11) | Column(8) | Byte(2) ]`. Split the **linear byte address
`0x5A_1234`** into bank, row, column and byte offset.

**Solution.** First the address in binary, then cut out the fields according to the layout:

```
   0x5A1234 = 0101 1010 0001 0010 0011 0100   (23 usable bits)
              └Bk┘└───── Row ────┘└─Col──┘└B┘
```

Field by field (by shifting/masking):

```
   Byte   = A        & 0x3           = 0b00                = 0
   Column = (A >> 2) & 0xFF          = 0b1000_1101 = 0x8D  = 141
   Row    = (A >> 10)& 0x7FF         = 0b110_1000_0100     = 1668  (0x684)
   Bank   = (A >> 21)& 0x3           = 0b10                = 2
```

**Result:** bank **2**, row **1668** (`0x684`), column **141** (`0x8D`),
byte offset **0**.

**Check** (reassemble the fields):

```
   Bank·2²¹ + Row·2¹⁰ + Column·2² + Byte
 = 2·2097152 + 1668·1024 + 141·4 + 0
 = 4194304 + 1708032 + 564
 = 5902900 = 0x5A1234   ✓
```

💡 For this access the controller must first open the **row** with `ACTIVE`, then
address the **column** with `READ`/`WRITE` and (with closed-page policy) close it
with `PRECHARGE` – the command choreography from [13.3](13-sdram.md).

---

## U1.15 – Why does DRAM need a refresh? *(easy)*

**Exercise.** Explain in a few sentences **why** a DRAM (and thus our SDRAM)
must be refreshed periodically and what happens without a refresh. Why doesn't SRAM
have this problem?

**Solution.** A DRAM stores each bit as **charge in a tiny capacitor**
([G6](G6-speicher-technologien.md)). Capacitors are not ideal: through
leakage currents the **charge drains away** after a few milliseconds. Without countermeasures,
a stored `1` "fades" into a `0` – the data **decays**.

The **refresh** periodically reads out every row and immediately writes it back with full
charge (opening a row with `ACTIVE` loads the sense amplifiers and
*refreshes the whole row*). Our controller runs an FSM for this that steps through
all rows at fixed intervals ([13.5](13-sdram.md)).

**SRAM**, by contrast, stores each bit in a **feedback latch** (six
transistors) that actively holds its state as long as power is applied – **no decay,
no refresh**. The price: SRAM needs considerably more area per bit, which is why DRAM
is the bulk memory and SRAM only the (small, fast) cache.

💡 "Dynamic" vs. "static" RAM lies precisely in this difference: *dynamic* =
must be refreshed constantly, *static* = holds by itself.

---

## U1.16 – Calculating the UART baud divisor *(easy)*

**Exercise.** Our system runs at **27 MHz**, the console at **115200 baud, 8N1**.
Calculate the **baud-rate divisor** `DIVISOR`. How large is the relative error, and
why is it uncritical?

**Solution.** The divisor says how many system clocks **one bit time** lasts
([K11](K11-code-uart.md)):

```
   DIVISOR = system clock / baud rate
           = 27_000_000 / 115_200
           = 234.375
           → rounded 234
```

The **relative error** of the integer rounding:

```
   actual baud rate = 27_000_000 / 234 = 115_384.6 baud
   error = (115384.6 − 115200) / 115200 ≈ +0.16 %
```

This is **uncritical**: the UART samples each bit in its *middle*, and over an
8N1 frame (10 bits) the offset adds up to only ~1.6 % of a bit time – far below
the critical half bit time. Only errors beyond ~2–3 % per bit tip the
sampling into the neighboring bit.

💡 That is why the code says `UART_DIV = 234, // 27 MHz / 115200`. The same divisor applies to
transmitter *and* receiver – both must agree on 234, otherwise the frame "frays".

---

## U1.17 – Setting a PWM duty cycle *(medium)*

**Exercise.** A PWM counter runs at **27 MHz** and counts from `0` to `PERIOD−1`,
then starts over. The output is `1` as long as `counter < COMPARE`.
(a) Choose `PERIOD` for a **PWM frequency of 1 kHz**.
(b) Which `COMPARE` value does a **duty cycle of 40 %** require?
(c) How fine is the smallest possible duty step?

**Solution.** A complete PWM cycle lasts `PERIOD` clocks, so the PWM frequency
is `f_pwm = f_clk / PERIOD` ([E2](E2-pwm-spi-i2c-i2s.md)).

*(a)* Solved for `PERIOD`:

```
   PERIOD = f_clk / f_pwm = 27_000_000 / 1_000 = 27_000
```

*(b)* The duty cycle is the fraction of the period during which the output is `1`:

```
   Duty = COMPARE / PERIOD
   40 % → COMPARE = 0.40 · 27_000 = 10_800
```

So: output `1` for the first 10,800 clocks, `0` for the remaining 16,200 – per
1 ms period.

*(c)* The **finest step** is a single count step:

```
   ΔDuty = 1 / PERIOD = 1 / 27_000 ≈ 0.0037 % = 37 ppm
```

💡 **Trade-off.** A larger `PERIOD` (bigger counter) = finer resolution, but
lower PWM frequency – or you need a faster clock. 1 kHz at 27 MHz
already gives ~14.7 bits of resolution here, more than enough for e.g. LED brightness.

---

## U1.18 – Forming a W5500 control byte *(medium)*

**Exercise.** Every W5500 SPI access starts with 2 address bytes and a
**control byte** in the format `BSB(5) | RW(1) | OM(2)`, i.e.
`byte = (BSB << 3) | (RW << 2) | OM` ([E4](E4-ethernet-tcpip.md)). Form the
control byte for a **write access to a socket-0 register** in
*variable-length* mode. Also form the byte for a **read access to a
common register**.

**Solution.** Determine the fields:
- **BSB** (block select): socket-0 **register** = `1`. Common register = `0`.
- **RW**: write = `1`, read = `0`.
- **OM** (operation mode): variable data length = `00`.

*Write access to a socket-0 register* (BSB=1, RW=1, OM=00):

```
   byte = (1 << 3) | (1 << 2) | 0
        = 0b00001_000 | 0b00000_100 | 0b00
        = 0b0000_1100
        = 0x0C
```

*Read access to a common register* (BSB=0, RW=0, OM=00):

```
   byte = (0 << 3) | (0 << 2) | 0 = 0x00
```

| Access | BSB | RW | OM | Control byte |
|--------|:---:|:--:|:--:|:------------:|
| write socket-0 register | 1 | 1 | 00 | **`0x0C`** |
| read common register | 0 | 0 | 00 | **`0x00`** |

💡 **Check the bit layout:** `0x0C = 0000 1100`. Bits [7:3] = `00001` = BSB 1 ✓, bit [2] =
`1` = write ✓, bits [1:0] = `00` = variable length ✓. This is exactly what
`(bsb<<3)|(1<<2)` produces in the code for writing. In variable-length mode the internal address counts
up automatically per byte – which is why a whole TX buffer can be filled in *one* frame.

---

## U1.19 – Determining the HTTP Content-Length *(easy)*

**Exercise.** Our mini web server ([E4](E4-ethernet-tcpip.md)) sends as its response body
exactly the string

```
   <html><body>Hallo!</body></html>
```

Determine the correct value for the `Content-Length` header. Why do we count **bytes**
and not characters?

**Solution.** `Content-Length` is the **number of bytes in the message body**. With
plain ASCII one character = one byte, so simply count:

```
   <html>   =  6
   <body>   =  6
   Hallo!   =  6
   </body>  =  7
   </html>  =  7
            ─────
             32
```

→ `Content-Length: 32`. The complete header block (each line terminated with `\r\n`,
then an empty line):

```http
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 32

<html><body>Hallo!</body></html>
```

💡 **Bytes, not characters.** After those 32 bytes the browser knows exactly that the
response is complete and does not have to wait for the connection to close. With
UTF-8 content, umlauts take up **2 bytes** (`ä` = `0xC3 0xA4`) – then the
character count differs from the byte count, and only the **byte count** is correct. A value that is too
small truncates the page, one that is too large leaves the browser "hanging".

---

## U1.20 – Justifying the kernel config causal chain *(challenging)*

**Exercise.** When building the kernel ([Chapter 19](19-kernel-bauen.md)) we set three
switches **to `n`**:

```
   # CONFIG_RISCV_ISA_C is not set
   # CONFIG_EFI is not set
   # CONFIG_STRICT_KERNEL_RWX is not set
```

For each one **individually**, justify the causal chain: *why* must it be off – and why
is it not enough to set only the first?

**Solution.** The three are connected; the order of the reasoning matters.

**(1) `RISCV_ISA_C = n` – because our core cannot do "C".** Our decoder reads
**only 32-bit instructions** ([6.9](06-riscv-isa.md)). The compressed extension produces
mixed 16-/32-bit instructions. A compressed instruction in kernel code → **"illegal
instruction"** trap → crash. So the kernel must be compiled **without C**.

**(2) `EFI = n` – otherwise C comes back through the back door.** Here is the nasty trap:
`CONFIG_RISCV_ISA_C` cannot be turned off at first – it keeps
jumping back to "on". Reason: `CONFIG_EFI` (on by default) internally contains a
`select RISCV_ISA_C` and **forces** C. Only when **EFI is off** does C stay off.
We don't need UEFI on our bare SoC anyway (no firmware boot manager).

```
   EFI=y  ──select──►  RISCV_ISA_C=y  (forced!)
   EFI=n  ─────────►  RISCV_ISA_C may be n
```

→ **Causal chain:** `C off` *requires* `EFI off`. Setting only switch (1) is not
enough as long as (2) is still `y` – it silently overrides (1).

**(3) `STRICT_KERNEL_RWX = n` – against the padding, because of 8 MB RAM.**
`STRICT_KERNEL_RWX` sets up separate, **page-/section-aligned** regions
for code (executable, read-only) and data. This alignment **pads** the
image with gaps – the kernel image grows from **~5 MB to ~21 MB**. That simply
does not fit into our **8 MB SDRAM**. Without the switch the sections sit tightly packed
→ ~5 MB, fits. So we trade a security-hardening mechanism for
scarce memory – a deliberate project decision.

💡 **Mnemonic:** (1) *because our ISA has no C*, (2) *because EFI forces C*,
(3) *because 8 MB cannot tolerate 21 MB of padding*. All three are necessary; (1) without (2) is
ineffective.

---

## U1.21 – Why two toolchains? *(medium)*

**Exercise.** The project builds the **Linux kernel** with `riscv64-linux-gnu-gcc`, but
`/init` and the bare-metal firmware with `riscv-none-elf-gcc` (or
`riscv64-unknown-elf-`). Why **two** toolchains instead of one? What is the technical
trigger?

**Solution.** The two toolchains differ in their **target environment**:

| Toolchain | ABI/environment | used for |
|-----------|-----------------|----------|
| `riscv64-linux-gnu-` (**Linux**) | glibc, dynamic linking, **vDSO** | Linux kernel, userspace with libc |
| `riscv-none-elf-` (**bare-metal**) | bare, no OS, static | SBI firmware, bare-metal code |

The concrete **trigger** was the **vDSO** ([19.8](19-kernel-bauen.md)): the kernel
contains a small "virtual dynamic shared object" – a tiny *shared library*
that the kernel maps into every process. Building it needs the **shared-library
machinery** (dynamic symbols, PIC linking), which **only the Linux toolchain**
provides. The bare-metal toolchain knows no dynamic linking and **aborts**.

Conversely, `/init` (or the M-mode firmware) needs *no* Linux environment and runs
deliberately **bare-metal** – for that the lean `riscv-none-elf` toolchain is
the right one. Hence the split:

```
   Kernel (+ vDSO)   →  Linux toolchain  (riscv64-linux-gnu-)
   /init, SBI        →  bare-metal toolchain (riscv-none-elf-)
```

💡 **Don't forget what they have in common:** *both* must compile **without `C`** (see
U1.20), otherwise our core hits "illegal instruction" again. The two toolchains are
thus not arbitrary, but each fits its environment – with the same ISA restriction.

---

## U1.22 – Conceptual question: Why does Linux need an MMU? *(open)*

**Exercise.** Explain *why* a full-fledged Linux requires an **MMU** (in our case Sv32,
[Chapter 11](11-mmu-sv32.md)). Give at least three reasons.

**Model answer.** The MMU translates **virtual** into **physical** addresses and checks
access rights along the way. Linux relies on it several times over:

1. **Memory protection / isolation.** Each process gets its *own* virtual
   address space. Process A cannot even *address* the physical pages of process B
   – a crash or attack stays local. Without an MMU everything would sit in the
   same address space; a program bug could overwrite the kernel or its neighbors.

2. **Separation of user ↔ kernel.** The permission bits in the PTE (U/S, R/W/X) enforce that
   U-mode code cannot read/write/execute kernel pages. This is the
   hardware foundation of the privilege levels ([6.8](06-riscv-isa.md)).

3. **Flexible memory management.** Virtual addresses need not be physically
   contiguous. This permits **demand paging**, `fork` with copy-on-write,
   `mmap`, and shared libraries at a fixed virtual address despite different
   physical locations – all things the Linux VM code takes for granted.

💡 This is precisely why the **Sv32 MMU was a mandatory milestone** (M5) before Linux could
boot at all. Small systems without an MMU run only "no-MMU" Linux
(µClinux) with severe restrictions – our core goes the full way.

---

## U1.23 – Conceptual question: Polling vs. interrupt *(open)*

**Exercise.** Explain the difference between **polling** and **interrupt** using
UART reception as an example. When is which approach appropriate?

**Model answer.**

- **Polling:** The CPU **actively and repeatedly queries** a status bit ("is a
  byte there yet?") and waits in a loop until it is set:

  ```c
  while (!(uart_status & RX_READY)) { /* do nothing, just wait */ }
  byte = uart_data;
  ```

  Simple, but the CPU **burns clocks waiting** (busy-wait) and can do
  nothing else in the meantime.

- **Interrupt:** The peripheral **reports itself** as soon as a byte is there. The CPU
  works on other things in the meantime; on the event the hardware **interrupts** the running code
  via PLIC/CLINT ([Chapter 12](12-clint-plic.md)), jumps into a
  handler, fetches the byte and returns.

**Trade-offs:**

| Criterion | Polling | Interrupt |
|-----------|---------|-----------|
| CPU load while waiting | high (busy-wait) | ~0 (CPU does other things) |
| Latency | immediate, *if* polled | short, deterministic |
| Complexity | minimal | handler, CSRs, enables required |
| Good for | short, tight sequences; early bring-up | concurrent systems, multiple sources |

💡 **Rule of thumb.** For **bring-up** and for very tight, short waits polling is
perfectly fine (our first UART worked that way). As soon as several devices must be served
concurrently or the CPU is meant to do useful work in parallel, there is no way around
**interrupts** – that is why we build CLINT (timer IRQ) and PLIC (external IRQs) at all.

---

## U1.24 – Conceptual question: Why is division more expensive than multiplication? *(open)*

**Exercise.** In our core `mul` costs **1 clock**, but `div` **~32 clocks**
([G2.12](G2-zahlensysteme.md), [Chapter 8](08-m-extension.md)). Explain the
fundamental reason for this difference.

**Model answer.** The difference lies in the **nature of the algorithms** and in what
can be cast into hardware in parallel:

- **Multiplication = shift + add, but *in parallel*.** All partial products
  (shifted multiplicand for each set bit) can be formed **simultaneously** and
  combined in a tree of adders. The FPGA even has ready-made
  **DSP blocks** (`MULT36X36`) that do this in **one clock**. Multiplication
  is by nature *highly parallelizable*.

- **Division = shift + subtract, but *serial*.** In long division
  in base 2, **each result bit depends on the previous step**: you
  subtract, look at the sign, decide the next bit, shift on.
  This **data dependency** rules out parallelization – you need roughly **one
  bit per clock**, so for 32 bits ~32 clocks. Our core uses a small FSM for this.

```
   Multiplication: all partial products at once → adder tree → 1 clock
   Division:       bit → bit → bit → … (each depends on the previous) → ~32 clocks
```

💡 **The deliberate compromise.** Division is **rarer** than multiplication, so
expensive, large parallel hardware is not worth it. Better small and slow
(iterative) than big and fast – precisely the design decision behind the
M extension. Anyone who can avoid division altogether (e.g. by shifting
for powers of two, [G2.11](G2-zahlensysteme.md)) saves the 32 clocks entirely.

---

## Quick Answer Key

For ticking off after working it out yourself:

| # | Topic | Key result |
|---|-------|------------|
| U1.1 | Number systems | `0xB5=181`, `181=0b1011_0101`, `0x2F=47` |
| U1.2 | Two's complement | `−5 = 1111 1011 = 0xFB` |
| U1.3 | Addition/flags | 100+50: overflow; 200+100: carry |
| U1.4 | De Morgan | `x<=0 || y>=10` |
| U1.5 | Minimization | `F = AB + AC + BC` |
| U1.6 | NAND-only | NOT=1, AND=2, OR=3 NANDs |
| U1.7 | FSM "101" | 4 states, y=1 in S3 |
| U1.8 | fmax | `T=6.4 ns → 156.25 MHz` |
| U1.9 | `addi x5,x6,10` | `0x00A30293` |
| U1.10 | `lw x15,8(x2)` | `0x00812783` |
| U1.11 | `beq a0,a1,16` | `0x00B50863` |
| U1.12 | Assembly/ABI | 10 iterations; `ra=x1`,`sp=x2`, `t0` caller-saved |
| U1.13 | Sv32 walk | `0x0080_3ABC → 0x0005_6ABC` |
| U1.14 | SDRAM split | bank 2, row 1668, col 141, byte 0 |
| U1.15 | Refresh | capacitor leakage current |
| U1.16 | UART divisor | `DIVISOR = 234` (+0.16 %) |
| U1.17 | PWM | `PERIOD=27000`, `COMPARE=10800` |
| U1.18 | W5500 control byte | `0x0C` (write socket-0 reg) |
| U1.19 | Content-Length | `32` |
| U1.20 | Kernel config | C off ⟵ EFI off; RWX off because of 8 MB |
| U1.21 | Two toolchains | vDSO needs shared-library machinery |
| U1.22 | MMU & Linux | isolation, U/S protection, flexible VM |
| U1.23 | Polling/interrupt | busy-wait vs. self-reporting |
| U1.24 | Div vs. mul | parallel (1 clock) vs. serial (~32 clocks) |

---

*That concludes the exercise part. Anyone who can work through all 24 exercises without a cheat sheet
truly has the thread of the book in hand – from the transistor via two's complement, the
RISC-V instruction and the Sv32 MMU to the Linux build. Back to the
[table of contents](00-index.md).*
