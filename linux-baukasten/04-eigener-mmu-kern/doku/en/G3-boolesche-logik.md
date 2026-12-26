# G3 – Boolean Algebra and Combinational Circuits

In [Chapter 2](02-fpga-grundlagen.md) we saw that a LUT4 realizes *any* logic
function of four inputs – as a 16-bit table. But *which* function should go in
there? And why do two or three simple basic gates suffice to build an entire
processor? This chapter delivers the **theory beneath the Verilog**: Boolean
algebra and the combinational circuits (combinational logic) that arise from it.
[Chapter 3](03-verilog-crashkurs.md) showed *how* to write this down in Verilog –
here we understand *what* is actually being described.

> **Rule of thumb:** A combinational circuit has **no memory**. Its output depends
> only on the *current* inputs – not on the past. Everything that remembers
> something (registers, counters) comes only with the clock in
> [Chapter G4](G4-flipflops-fsm.md).

## G3.1 Two values, three operations

Digital logic knows only **two values**: 0 and 1 (false and true, low and high).
That is the whole foundation – from these two values and three operations,
everything else arises. The three basic operations of **Boolean algebra** (after
George Boole, 1854):

| Name  | Symbol (math) | Verilog | In plain words                         |
|-------|---------------|---------|----------------------------------------|
| NOT   | ¬A, Ā         | `~a`    | "not A" – flips the value              |
| AND   | A · B, A ∧ B  | `a & b` | "A and B" – 1 only if **both** are 1   |
| OR    | A + B, A ∨ B  | `a \| b`| "A or B" – 1 if **at least one** is 1  |

⚠️ **Risk of confusion.** In Boolean algebra, `+` is the **OR** and `·` the **AND**
– not ordinary arithmetic! `1 + 1 = 1` (OR), not 2. The `+` for real addition
(with carry) only comes with the adder in G3.8. Here we mostly spell out
AND/OR/NOT to avoid confusion.

The complete definition lies in the **truth tables** – they list the output for
*every* input combination:

```
   NICHT        UND            ODER
   A │ Ā      A B │ A·B      A B │ A+B
   ──┼──      ────┼────      ────┼────
   0 │ 1      0 0 │  0       0 0 │  0
   1 │ 0      0 1 │  0       0 1 │  1
              1 0 │  0       1 0 │  1
              1 1 │  1       1 1 │  1
```

From these three basic gates the ubiquitous **NAND**, **NOR** and above all
**XOR** (exclusive or) are derived:

| A | B | NAND (¬(A·B)) | NOR (¬(A+B)) | XOR (A⊕B) | XNOR |
|---|---|:-------------:|:------------:|:---------:|:----:|
| 0 | 0 |       1       |      1       |     0     |  1   |
| 0 | 1 |       1       |      0       |     1     |  0   |
| 1 | 0 |       1       |      0       |     1     |  0   |
| 1 | 1 |       0       |      0       |     0     |  1   |

💡 **Background – why NAND is "universal".** With *only* NAND gates you can build
any conceivable logic (NAND is a "complete" gate). Real chips exploit this; our
FPGA goes one step further and fills an entire LUT4 with the finished table (see
[Chapter 2](02-fpga-grundlagen.md)). **XOR** is the star among the derived gates:
it is 1 exactly when the inputs *differ* – the heart of every adder and every
checksum.

## G3.2 The laws: calculating with 0 and 1

Boolean expressions can be **transformed** – just like in school algebra. This is
no academic luxury: every transformation that makes an expression *shorter* later
saves **gates** (and thus LUTs, area, delay). The most important laws:

| Law              | AND form                      | OR form                       |
|------------------|-------------------------------|-------------------------------|
| Identity         | A · 1 = A                     | A + 0 = A                     |
| Domination       | A · 0 = 0                     | A + 1 = 1                     |
| Idempotence      | A · A = A                     | A + A = A                     |
| Complement       | A · Ā = 0                     | A + Ā = 1                     |
| Commutative      | A · B = B · A                 | A + B = B + A                 |
| Associative      | (A·B)·C = A·(B·C)             | (A+B)+C = A+(B+C)             |
| Distributive     | A·(B+C) = A·B + A·C           | A+(B·C) = (A+B)·(A+C)         |
| Absorption       | A · (A+B) = A                 | A + (A·B) = A                 |
| Double negation  | ¬(¬A) = A                     | —                             |

📐 **Example – absorption saves a gate.** The expression `A + (A·B)` looks like
two gates (one AND, one OR). But:

```
   A + (A·B) = A·1 + A·B      (identity: A = A·1)
             = A·(1 + B)      (distributive, factor out A)
             = A·1            (domination: 1 + B = 1)
             = A              (identity)
```

The whole `(A·B)` is superfluous – `B` plays no role. Two gates become *zero*
gates. The synthesis step of the toolchain performs exactly such simplifications
automatically, and that is exactly why it pays to know the mechanism.

## G3.3 De Morgan – the most important tool

Two laws deserve their own attention because one needs them *constantly*:
**De Morgan's laws**. They connect AND and OR via negation:

> **De Morgan:**
> ¬(A · B) = Ā + B̄    ("not (A and B)" = "not A or not B")
> ¬(A + B) = Ā · B̄    ("not (A or B)" = "not A and not B")

In words: you may "pull a negation inward" if you **turn every AND into an OR (and
vice versa)** and negate each term individually. Verification by truth table for
the first form:

| A | B | A·B | ¬(A·B) | Ā | B̄ | Ā + B̄ |
|---|---|:---:|:------:|:-:|:-:|:-----:|
| 0 | 0 |  0  |   1    | 1 | 1 |   1   |
| 0 | 1 |  0  |   1    | 1 | 0 |   1   |
| 1 | 0 |  0  |   1    | 0 | 1 |   1   |
| 1 | 1 |  1  |   0    | 0 | 0 |   0   |

The columns `¬(A·B)` and `Ā + B̄` are **identical** – the rule holds.

💡 **Why this is so useful.** De Morgan allows you to convert a circuit from one
gate type to another. If a chip has only NAND gates cheaply available, you
translate all ANDs/ORs to NAND. In our RISC-V core De Morgan shows up hidden
everywhere: every "is *not* everything zero?" (for the not-equal comparison) is a
negated AND over all bits.

## G3.4 From the truth table to the expression: the DNF

So far we have started from a finished expression. In practice it is the other
way around: you *know* what the circuit should do (the truth table) and are looking
for the expression. This works **always** and **mechanically** via the
**disjunctive normal form (DNF)**, also called "sum of products" (SOP).

The recipe has three steps:

1. Take every row of the truth table in which the output is **1**.
2. For each such row form an **AND** over all inputs – each input negated if it is
   0 in that row (such a full AND is called a **minterm**).
3. Join all these minterms with **OR**.

📐 **Example – deriving the XOR function from the table.** XOR is 1 in the rows
`01` and `10`:

```
   A B │ Y        Zeile A=0,B=1 →  Minterm  Ā·B
   ────┼──        Zeile A=1,B=0 →  Minterm  A·B̄
   0 0 │ 0
   0 1 │ 1  ◄── Minterm Ā·B      DNF:  Y = (Ā·B) + (A·B̄)
   1 0 │ 1  ◄── Minterm A·B̄
   1 1 │ 0
```

The DNF `Y = (Ā·B) + (A·B̄)` can be translated **one to one** into a gate network:
each minterm becomes an AND gate (with the appropriately negated inputs), and an
OR gate collects the minterms. This is exactly the mechanical path from table to
circuit:

```mermaid
flowchart LR
    A["A"] --> NA["NOT A"]
    B["B"] --> NB["NOT B"]
    NA --> U1["AND · first minterm"]
    B --> U1
    A --> U2["AND · second minterm"]
    NB --> U2
    U1 --> OR["OR · collects the minterms"]
    U2 --> OR
    OR --> Y["Y equals A XOR B"]
```

That is the familiar definition of XOR: "A and B different". The way there,
however, was purely mechanical – no inspiration needed, only the table. **Every**
truth table can be translated into an expression this way, and thus into a circuit
of AND, OR and NOT gates.

⚠️ **Catch.** The DNF is correct, but often **not minimal**. For a function with
eight 1-rows you would have eight minterms of several gates each – far too much.
That is why simplification follows now.

## G3.5 Minimizing with the Karnaugh-Veitch diagram

You *could* transform with the laws from G3.2 until it is minimal – but that is
error-prone. The **Karnaugh-Veitch diagram (KV or K-map)** makes minimization
*visible*. The idea: arrange the truth table in a grid so that **neighboring cells
differ in exactly one bit**. Adjacent 1-cells can then be merged into larger
blocks – and every merged block saves a variable.

The trick lies in the **Gray-code order** of the columns/rows: not `00, 01, 10,
11`, but `00, 01, 11, 10`. That way only one bit changes from neighbor to
neighbor.

📐 **Worked example.** We want the minimal form of

```
   Y = (Ā·B̄·C) + (Ā·B·C) + (A·B̄·C) + (A·B·C)
```

That is four minterms – the naive implementation would need four AND gates with
three inputs each plus an OR. We enter the 1s into a K-map for three variables
(columns = A,B in Gray code, rows = C):

```
             A B
          00   01   11   10
        ┌────┬────┬────┬────┐
   C=0  │ 0  │ 0  │ 0  │ 0  │
        ├────┼────┼────┼────┤
   C=1  │ 1  │ 1  │ 1  │ 1  │   ◄── the entire lower row is 1
        └────┴────┴────┴────┘
```

All four 1s lie in **one row**: the row `C=1`. In this row **A and B are present
in all combinations** – so they play no role. What remains is only the condition
of the row:

```
   Y = C
```

Four minterms (about 13 gate inputs) become a **single wire**. The check: in the
original formula `Y` is 1 whenever `C=1` – no matter what A and B do. That is
exactly what `Y = C` says.

💡 **The grouping rule.** A block in the K-map may only cover **rectangles of size
1, 2, 4, 8 …** (powers of two), and it may "wrap around" the edges (the diagram is
like a torus). Every **doubling** of the block size **eliminates one variable**.
Goal: cover the 1s with **as few, as large blocks as possible**.

⚠️ **When to do this by hand.** Up to four variables the K-map is worth its weight
in gold – for understanding *and* for checking. Beyond that, the synthesis step of
the toolchain (see [Chapter 4](04-toolchain.md)) takes over the minimization with
algorithms (Quine-McCluskey, Espresso) for dozens of variables. The principle
stays the same: *fewer terms → fewer gates → smaller and faster.*

## G3.6 The combinational building blocks

From AND/OR/NOT one assembles a small assortment of **standard combinational
circuits** that recur in every processor. If you know these four, you recognize
them everywhere in the core.

### The multiplexer (MUX) – the selector

A **multiplexer** selects **one** of several data inputs and puts it on the
output. Which one is determined by the **control lines** (select). The simplest is
the **2-to-1 MUX**: two data inputs `D0, D1`, one select `S`, one output `Y`.

```
   Function:  S = 0 → Y = D0        Boolean expression:
              S = 1 → Y = D1        Y = (S̄ · D0) + (S · D1)

   S │ D1 D0 │ Y            D0 ──►┐
   ──┼───────┼──                  │  2:1   ├──► Y
   0 │  x  0 │ 0            D1 ──►┘  MUX
   0 │  x  1 │ 1                   ▲
   1 │  0  x │ 0                   │
   1 │  1  x │ 1                   S
```

📐 **MUX tree – from small to large.** A **4-to-1 MUX** (two select bits) is built
from three 2:1 MUXes. The select bits work in stages: `S0` selects within the
pairs, `S1` between the results.

```mermaid
flowchart LR
    D0["D0"] --> M0["2 to 1 MUX"]
    D1["D1"] --> M0
    D2["D2"] --> M1["2 to 1 MUX"]
    D3["D3"] --> M1
    M0 --> M2["2 to 1 MUX"]
    M1 --> M2
    M2 --> Y["Y"]
    S0["S0"] -.->|"Stage 1"| M0
    S0 -.->|"Stage 1"| M1
    S1["S1"] -.->|"Stage 2"| M2
```

💡 **The MUX is the heart of the LUT.** Remember the LUT4 from
[Chapter 2](02-fpga-grundlagen.md)? A LUT basically *is* one big multiplexer: the
16 stored bits are the "data inputs", the four logic inputs are the "select"
lines that switch one of the 16 bits to the output. A 16:1 MUX with fixed data
inputs = a LUT4. That is why the MUX is *the* fundamental building block of the
FPGA.

### The demultiplexer and the decoder

The **demultiplexer (DEMUX)** is the MUX backwards: *one* input is routed to *one
of many* outputs; the remaining outputs stay 0. Its close relative, the
**decoder**, has no data input at all – it turns an n-bit number into exactly *one*
active line out of 2ⁿ. A **2-to-4 decoder**:

```
   Eingang │ Ausgänge           Y0 = Ā·B̄     (nur bei 00)
   A1 A0   │ Y3 Y2 Y1 Y0        Y1 = Ā·B      (nur bei 01)
   ────────┼─────────────       Y2 = A·B̄     (nur bei 10)
    0  0   │  0  0  0  1        Y3 = A·B      (nur bei 11)
    0  1   │  0  0  1  0
    1  0   │  0  1  0  0    „Wähle Zeile Nummer AB aus."
    1  1   │  1  0  0  0
```

💡 **What is it for in the processor?** The SoC's **address decoder** is exactly
such a building block: the upper address bits determine *which* device (RAM, UART,
timer …) is addressed – one active "chip select" line per device. And in the
processor core, a decoder picks the right control signal from the opcode field.
See the bus bridge in [Chapter 14](14-soc-top.md).

### The encoder

The **encoder** is the decoder backwards: from 2ⁿ input lines (of which one is
active) it produces the n-bit number of the active line. A **priority encoder**
handles the case that *several* lines are active at once by taking the one with the
highest priority – this is needed in **interrupt controllers** ("which interrupt
first?").

### The comparator

A **comparator** compares two numbers and reports `equal`, `less` or `greater`.
The **equality bit** is particularly elegant: two bits are equal if their **XNOR**
is 1; two numbers are equal if *all* bit pairs are equal – so an **AND over all
XNORs**:

```
   A = B   ⟺   (A0 XNOR B0) · (A1 XNOR B1) · (A2 XNOR B2) · …

   1-Bit-Vergleich:
   A B │ A=B (XNOR)
   ────┼──────────
   0 0 │   1
   0 1 │   0
   1 1 │   1
   1 0 │   0
```

The "less/greater" comparison is more involved – it is usually solved via a
**subtraction** (A − B) and looks at the sign. That leads us straight to the ALU.

## G3.7 The adder – computing from gates

Before the ALU comes, it needs its centerpiece: the **adder**. A binary addition
per digit yields a sum *and* a carry. The building block for this is the **full
adder**: three inputs (`A`, `B`, carry-in `Cin`), two outputs (sum `S`, carry-out
`Cout`).

```
   A B Cin │ Cout S          Sum:    S    = A ⊕ B ⊕ Cin
   ────────┼────────         Carry:  Cout = (A·B) + (Cin·(A⊕B))
    0 0  0 │  0   0
    0 0  1 │  0   1       The sum is a triple XOR,
    0 1  0 │  0   1       the carry an "at least two
    0 1  1 │  1   0       of the three inputs are 1".
    1 0  0 │  0   1
    1 0  1 │  1   0
    1 1  0 │  1   0
    1 1  1 │  1   1
```

As a gate graph the full adder arises from two chained half adders (G1.7) plus an
OR for the carry. Follow the paths: `A` and `B` go into the first half adder, whose
sum goes with `Cin` into the second; the two partial carries are combined with an
OR into `Cout`.

```mermaid
flowchart LR
    A["A"] --> X1["XOR 1"]
    B["B"] --> X1
    A --> U1["AND 1"]
    B --> U1
    X1 --> X2["XOR 2"]
    CIN["Cin"] --> X2
    X1 --> U2["AND 2"]
    CIN --> U2
    X2 --> S["Sum S"]
    U1 --> OR["OR"]
    U2 --> OR
    OR --> COUT["Carry Cout"]
```

An **n-bit adder** is built by chaining n full adders: the `Cout` of one position
becomes the `Cin` of the next (**ripple carry**, "trickling-through carry"):

```
   A3 B3   A2 B2   A1 B1   A0 B0
    │ │     │ │     │ │     │ │
   ┌▼─▼┐   ┌▼─▼┐   ┌▼─▼┐   ┌▼─▼┐
   │FA │◄──│FA │◄──│FA │◄──│FA │◄── Cin=0
   └─┬─┘Cout└─┬─┘   └─┬─┘   └─┬─┘
    S3       S2      S1      S0
```

The **carry path** is the decisive thing here. If you draw only the carry chain,
it becomes visible why the adder gets slower with growing bit width: the carry
must pass **one after another** through every stage before the top sum bit is
finally settled.

```mermaid
flowchart LR
    CIN["Cin equals 0"] --> FA0["Full adder bit 0"]
    FA0 -->|"Carry 0"| FA1["Full adder bit 1"]
    FA1 -->|"Carry 1"| FA2["Full adder bit 2"]
    FA2 -->|"Carry 2"| FA3["Full adder bit 3"]
    FA3 --> COUT["Cout · carry out"]
```

🔧 **Full adder and 4-bit adder in Verilog.** You can describe an adder gate by
gate – or you simply write `+` and leave the construction of the carry chain to
synthesis. Both ways lead to the same hardware:

```verilog
// Variant 1: a full adder, explicitly from the logic above.
module volladdierer(
    input  wire a, b, cin,     // two bits plus carry in
    output wire s, cout        // sum and carry out
);
    assign s    = a ^ b ^ cin;              // triple XOR
    assign cout = (a & b) | (cin & (a ^ b)); // "at least two of three are 1"
endmodule

// Variant 2: a 4-bit adder, purely via '+'.
// The toolchain builds a carry chain from it by itself (in the FPGA with
// dedicated carry resources, see below).
module addierer4(
    input  wire [3:0] a, b,    // two 4-bit numbers
    input  wire       cin,     // carry in
    output wire [3:0] summe,   // 4-bit result
    output wire       cout     // carry out (5th bit)
);
    // {cout, summe} combines carry and sum into 5 bits:
    assign {cout, summe} = a + b + cin;
endmodule
```

⚠️ **The price of trickling through.** The top sum bit can only settle once the
carry has run through *all* stages – the "critical path" (see fmax in
[Chapter 2](02-fpga-grundlagen.md)) grows with the bit width. Faster variants
(carry-lookahead) compute the carries in parallel. The FPGA even has dedicated
**carry chains** in hardware for this.

💡 **Subtraction for free.** `A − B` is `A + (¬B) + 1` (two's complement). You need
*no* separate subtractor: you invert `B` and set `Cin = 1`. A single control bit
switches the adder between `+` and `−` – and this very control bit supplies the
comparator with its sign for "less/greater".

## G3.8 The ALU – all arithmetic units under one MUX

Now everything comes together. The **ALU (arithmetic logic unit)** is the
processor's computing center. It receives two operands (`A`, `B`) and a **function
code** and delivers a result. The trick: it computes **all possible operations at
the same time** (combinational circuits are parallel after all!) and lets a
**multiplexer** pick the desired result at the end.

📐 **Block diagram of a simple ALU:**

```mermaid
flowchart TB
    A["Operand A"] --> ADD["Adder subtractor · A plus B or A minus B"]
    B["Operand B"] --> ADD
    A --> ANDG["AND · A and B"]
    B --> ANDG
    A --> ORG["OR · A or B"]
    B --> ORG
    A --> XORG["XOR · A exclusive-or B"]
    B --> XORG
    A --> SLT["Comparison · A less than B"]
    B --> SLT
    ADD --> M["Result MUX"]
    ANDG --> M
    ORG --> M
    XORG --> M
    SLT --> M
    FUNC["ALU function · select"] -.-> M
    M --> R["Result Y"]
```

This is how to read the picture: on the left are the **arithmetic units** (an
adder/subtractor from G3.7, the logic gates from G3.1, the comparator from G3.6).
All of them *always* compute – even those whose result nobody needs at the moment.
The **result MUX** on the right (the centerpiece from G3.6) routes exactly *one*
result through, controlled by the function code. The "waste" (everyone computes) is
intentional: combinational circuits cost nothing extra if their output is ignored,
and so any waiting time disappears.

| Function code | selected operation | building block used       |
|:-------------:|--------------------|---------------------------|
| 000           | A + B              | adder (Cin=0)             |
| 001           | A − B              | adder (¬B, Cin=1)         |
| 010           | A AND B            | AND gate row              |
| 011           | A OR B             | OR gate row               |
| 100           | A XOR B            | XOR gate row              |
| 101           | A < B (set=1)      | subtraction → sign        |

🔧 **The ALU as a Verilog combinational circuit.** Exactly the block diagram above
– all units compute in parallel, a MUX selects – is written in Verilog as *one*
combinational block. The `case` over the function code **is** the result MUX;
there is deliberately no clock:

```verilog
module alu(
    input  wire [31:0] a, b,     // two 32-bit operands
    input  wire [2:0]  funct,    // function code = select of the result MUX
    output reg  [31:0] y         // result (reg only because of always, NOT a register!)
);
    // 'always @*' = pure combinational circuit: y depends only on a, b, funct.
    always @* begin
        case (funct)
            3'b000: y = a + b;                       // addition
            3'b001: y = a - b;                       // subtraction (a + ~b + 1)
            3'b010: y = a & b;                       // bitwise AND
            3'b011: y = a | b;                       // bitwise OR
            3'b100: y = a ^ b;                       // bitwise XOR
            3'b101: y = ($signed(a) < $signed(b))    // signed comparison
                        ? 32'd1 : 32'd0;             //   -> 1 or 0 (like RISC-V SLT)
            default: y = 32'd0;                      // clean fallback
        endcase
    end
endmodule
```

Although in the `case` only one branch "wins" at a time, **every** arithmetic unit
exists in the hardware simultaneously – the adder, the logic gates, the comparator.
The `case` merely describes *which* result the MUX lets through. That is the
difference between software (one branch runs) and hardware (all branches exist,
one is selected).

💡 **Relation to our core.** Exactly this structure is in the ALU of our RISC-V
processor ([Chapter 7](07-alu-und-register.md)): a wide adder, a few logic gates,
shift logic – and a large result MUX controlled by the decoded instruction field
(`funct3`/`funct7` from the opcode). The RISC-V instructions `ADD`, `SUB`, `AND`,
`OR`, `XOR`, `SLT` are nothing but different select values at this one MUX. An ALU
is a **pure combinational circuit** – no clock, no register; the result is there as
soon as the signals have run through.

## G3.9 Glitches and hazards – when pure logic "twitches"

A combinational circuit is not *instantaneous*. Every gate has a small
**propagation delay** (gate delay). If two paths to the same output are *of
different lengths*, the output can briefly show a **wrong intermediate value**
before it settles – a **glitch** (also **hazard**).

📐 **Example.** Consider `Y = (A · B) + (Ā · C)` and the case that B=1, C=1 and A
changes from 1 to 0. Mathematically Y stays 1 the whole time. But:

```
   A wechselt 1 → 0
        │
        ├──► [UND A·B] ───► fällt auf 0   (schnell)
        │
        └──► [NICHT] ─► [UND Ā·C] ─► steigt auf 1  (später, über 2 Gatter)

   Zeitlich:  A·B  ▔▔▔▔▁▁▁▁▁▁▁▁
              Ā·C  ▁▁▁▁▁▁▁▁▔▔▔▔   ◄── kommt verspätet
              Y    ▔▔▔▔▁▁▔▔▔▔▔▔   ◄── kurzer Einbruch = GLITCH!
                        └┬┘
                   falscher 0-Puls
```

For a brief moment one path is already 0 and the other not yet 1 – Y twitches to 0
although it should stay 1.

⚠️ **Why this (mostly) does not matter – and when it does.** In pure combinational
logic whose output is only taken into a register at the next clock edge, glitches
are **harmless**: by the edge everything has settled (that is what the safety
margin to fmax is for, see [Chapter 2](02-fpga-grundlagen.md)). Glitches become
**dangerous** only when a combinational signal directly drives something
*clock-like* or *asynchronous* – e.g. a clock input or an asynchronous reset. Hence
the iron rule of synchronous digital design: **only the clean clock goes to clock
inputs; logic outputs go only into register data inputs.**

## G3.10 Transition: why it does not work without a clock

With combinational circuits alone you can compute, compare, select – but not
**remember** anything. A combinational circuit knows no past; if you switch the
input power around, the old state is gone. A computer, however, needs memory: a
program counter that knows *where* it is; registers that hold intermediate results;
a state machine that knows *in which step* it is.

This memory comes from **feedback plus clock**: you feed the output of a
combinational circuit back to the input through a **flip-flop** (DFF,
[Chapter 2](02-fpga-grundlagen.md)). The DFF "freezes" the value at every clock
edge and thus turns the memoryless combinational circuit into a circuit with
**state** – a **sequential circuit**.

```
   ┌──────────────────────────────────┐
   │                                  │
   ▼                                  │
  [Schaltnetz] ──► [DFF] ──► Ausgang ─┘
   (G3, dieses       ▲        (zurückgekoppelt)
    Kapitel)         │
                    clk  ◄── der Herzschlag (G4)
```

With that we are at the end of pure logic. We now have the two halves of digital
electronics together:

- **Combinational circuits** (this chapter) – compute, memoryless, output =
  f(inputs).
- **Sequential circuits** (next chapter) – remember something, clocked, output =
  f(inputs, state).

## G3.11 Summary

- Boolean algebra knows **two values** (0/1) and three operations: **AND, OR,
  NOT**; from these NAND, NOR, **XOR** are derived.
- **Laws** (commutative, distributive, absorption, **De Morgan**) allow expressions
  to be transformed – every shortening saves gates.
- Every **truth table** becomes a **DNF** (sum of products) mechanically; the
  **Karnaugh diagram** minimizes it visibly (merge adjacent 1s).
- The **building blocks** – **MUX**, DEMUX, decoder/encoder, comparator – recur
  throughout the core. The **MUX is the heart of the LUT** ([Ch. 2](02-fpga-grundlagen.md)).
- An **adder** made of full adders plus logic plus a result **MUX** makes the
  **ALU** – a pure combinational circuit, the computing center of our core
  ([Ch. 7](07-alu-und-register.md)).
- **Glitches** are brief wrong values due to unequal delays – harmless in front of a
  register, dangerous at clock inputs.
- Combinational circuits have **no memory**. State arises only through **clock +
  flip-flop** – the topic of the next chapter.

With that we know the theory that [Chapter 3](03-verilog-crashkurs.md) cast into
Verilog (`&`, `|`, `~`, `assign`, `always @*` are exactly these combinational
circuits). Now only the memory is missing.

---

*Continue with [Chapter G4 – Clocked Logic: Flip-Flops, Registers and State Machines](G4-flipflops-fsm.md).*
