# G1 – From the Transistor to the Logic Gate

This book promises an arc: from the **transistor** all the way to **Linux**.
Before we step into the FPGA in the next chapter – into LUTs, flip-flops and
bitstreams – we have to start one level deeper. For an FPGA *pretends to* consist
of gates; real chips truly consist of gates, and gates consist of
**transistors**. That is the real beginning.

This chapter is pure foundational knowledge. Anyone who knows digital
electronics at the transistor level may safely skip ahead to the
[FPGA chapter](02-fpga-grundlagen.md). For everyone else, it shows what
everything that follows physically rests on: how a voltage-controlled switch
becomes a computing element – and why, in the end, millions of such switches add
up to a computer.

## G1.1 The starting question: how does matter "compute"?

A computer knows only two values: **0** and **1**. Everything – numbers, letters,
images, the Linux kernel – is ultimately a long sequence of these two states. The
obvious question is: how do you get a piece of silicon to *compute* with 0 and 1?

The answer is surprisingly simple. You need exactly two ingredients:

1. a way to **represent** the values 0 and 1 **physically**, and
2. a component that **computes new values** from input values.

For (1) one uses **voltage**: "no voltage" (near 0 volts) means logical 0, "full
voltage" (e.g. 3.3 volts) means logical 1. For (2) one needs a **controllable
switch** – a component that lets electric current pass or blocks it, depending on
which voltage you apply *to a control pin*. This switch is the **transistor**. It
has been the smallest common denominator of almost all electronics since the
1960s.

💡 **Background – why exactly two values?** One *could* also compute with ten
voltage levels (just as we use ten digits in the decimal system). But two values
are robust: between "almost off" and "almost on" lies a wide gap in which nothing
can be mixed up. Noise, temperature, manufacturing tolerances – a system that
only has to distinguish "clearly low" from "clearly high" tolerates all of that.
We return to this in [G1.9](#g19-pegel-rauschabstand-und-fan-out).

## G1.2 The transistor as a switch: the MOSFET

The most important transistor type for digital electronics is the **MOSFET**
(metal-oxide-semiconductor field-effect transistor). The unwieldy name describes
its construction; for us the behavior counts: it is a **voltage-controlled
switch** with three terminals.

| Terminal | Name | Role |
|----------|------|------|
| **G** | Gate | the **control input** – here the voltage decides whether the switch conducts |
| **D** | Drain | one end of the switching path |
| **S** | Source | the other end of the switching path |

The crucial point: between the gate and the rest lies a **wafer-thin insulating
layer** (the "oxide"). The gate is therefore *not* electrically connected to the
switching path – it controls purely through its **electric field** (hence "field
effect"). That is why **practically no current** flows at the gate at rest. This
property is the reason modern chips work with acceptable power consumption at
all – remember it, it will come up again shortly.

📐 **Diagram – the MOSFET as a switch:**

```
        Steuerung                     D (Drain)
           │                          │
           ▼                      ────┴────
      ┌─────────┐                 Schaltstrecke
   G ─┤  Gate   │  Feld wirkt     (leitet oder sperrt,
      │ (isol.) │ ───────────►     je nach Gate-Spannung)
      └─────────┘                 ────┬────
                                      │
                                   S (Source)

   Gate-Spannung niedrig  →  Strecke SPERRT  (Schalter offen)
   Gate-Spannung hoch     →  Strecke LEITET  (Schalter zu)
```

The same behavior once more as a decision flow – this is how one thinks through a
MOSFET in every analysis: first you look at the gate voltage, then the state of
the switching path follows.

```mermaid
flowchart LR
    GIN["Apply gate voltage U_GS"] --> CMP{"U_GS above the threshold V_th?"}
    CMP -->|"yes · clearly above"| ON["Channel conducts · drain connected to source"]
    CMP -->|"no · clearly below"| OFF["Channel blocks · drain disconnected from source"]
    ON --> USE["Switch closed"]
    OFF --> USE2["Switch open"]
```

Note that the gate itself draws **no** appreciable current in either case – it acts
purely through its electric field on the channel beneath it. You can think of the
gate as the plate of a tiny capacitor: charge it, and a conductive channel forms
in the semiconductor underneath; discharge it, and the channel disappears again.
Because charging this "gate capacitor" takes time, no real transistor switches
infinitely fast – a thought that leads straight to the gate delay in
[G1.8](#g18-gatterlaufzeit-logik-braucht-zeit).

### The threshold voltage

A MOSFET does not switch at just any voltage, but only when the gate voltage
exceeds a certain **threshold** – the **threshold voltage** (symbol
$V_\text{th}$). Below it: switch open. Above it: switch closed. Depending on the
technology, the threshold lies at a few tenths up to about one volt.

> **Key idea:** A MOSFET is not a linear component that you turn "halfway" open –
> in digital electronics we operate it as a **yes/no switch**. Either the gate
> voltage is clearly below the threshold (blocks), or clearly above (conducts). We
> avoid the region in between.

### Two flavors: NMOS and PMOS

MOSFETs come in two complementary types that behave exactly *oppositely*. This is
no coincidence, but the key to the next section.

| Type | conducts when gate … | blocks when gate … | "connects well to" |
|------|----------------------|--------------------|--------------------|
| **NMOS** | **high** (1) | low (0) | 0 (ground / GND) |
| **PMOS** | **low** (0) | high (1) | 1 (supply / VDD) |

You can remember them as a pair: the NMOS turns "on at 1", the PMOS "on at 0". The
NMOS pulls an output cleanly down to **0**, the PMOS pulls it cleanly up to **1**.
Both together – one for the 0, one for the 1 – make up the ingenious circuit that
powers practically every chip in the world: **CMOS**.

## G1.3 The CMOS principle: pull-up and pull-down

**CMOS** stands for *Complementary MOS*. The idea: for each logic output one
builds **two networks** of transistors that complement each other:

- a **pull-up network** of **PMOS** transistors that pulls the output **up** (to
  1, VDD) when needed, and
- a **pull-down network** of **NMOS** transistors that pulls the output **down**
  (to 0, GND) when needed.

The two networks are built so that **exactly one** of them always conducts –
never both at once, never neither. The output is thus at all times **firmly
connected to either 0 or 1** and is never left "in the fog".

📐 **Diagram – the basic CMOS principle:**

```
                    VDD (= logisch 1, z. B. 3,3 V)
                     │
              ┌──────┴──────┐
              │  Pull-up    │   ← PMOS-Netz: leitet,
              │  (PMOS)     │     wenn Ausgang 1 sein soll
              └──────┬──────┘
                     ├─────────────► Ausgang Y
              ┌──────┴──────┐
              │  Pull-down  │   ← NMOS-Netz: leitet,
              │  (NMOS)     │     wenn Ausgang 0 sein soll
              └──────┬──────┘
                     │
                    GND (= logisch 0, 0 V)

   Regel: Pull-up UND Pull-down sind NIE gleichzeitig leitend.
```

### Why CMOS draws so little current

Here lies the real stroke of genius. Let us look at when current flows *from VDD
to GND* – because only then is power consumed (heat).

- If the output is **stable at 0**: the pull-down conducts, the pull-up blocks.
  So there is **no continuous path** from VDD to GND. → almost no current.
- If the output is **stable at 1**: the pull-up conducts, the pull-down blocks.
  Again **no continuous path**. → almost no current.

In **both resting states** the chain from top to bottom is interrupted. And
because the gate (see [G1.2](#g12-der-transistor-als-schalter-der-mosfet)) is
insulated, hardly any current flows into the control inputs either. A CMOS gate
that is *doing nothing* therefore consumes **almost zero** power. Current flows
almost only at the **moment of switching** – a short pulse while both networks
conduct a little at the same time for fractions of a second and the loads are
recharged.

💡 **Background – why this saves entire data centers.** Had gates been built from
plain resistors (the older "NMOS logic" partly did this), current would flow
constantly through the pull-up resistor in the "output 0" state. With millions of
gates that would be death by heat. CMOS consumes energy essentially only
*in proportion to switching activity* – which is exactly why it scales to the
billions of transistors in modern chips. That your phone does not glow is a
direct consequence of this principle.

⚠️ **Pitfall – the "short-circuit current".** During switching there is a tiny
moment in which *both* networks conduct a little at once and a small cross current
flows from VDD to GND (*shoot-through*). This is normal and unavoidable, but it is
the reason why clocking faster means more current and more heat: more switching
events per second = more of these small pulses. The "heartbeat" from the
[FPGA chapter](02-fpga-grundlagen.md) therefore has a price.

## G1.4 The first gate: the CMOS inverter (NOT)

The simplest gate of all is the **inverter** (NOT gate). Its job: it turns a 0
into a 1 and a 1 into a 0. Nothing more – and yet it is the perfect illustration
of the CMOS principle, because it needs **exactly two transistors**: a PMOS on
top, an NMOS at the bottom, both with the *same* input at the gate.

📐 **Diagram – the CMOS inverter (circuit diagram):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 420 300" font-family="DejaVu Sans, Arial" font-size="12">
  <!-- VDD -->
  <line x1="190" y1="18" x2="230" y2="18" stroke="#1a3a6b" stroke-width="2"/>
  <text x="235" y="22" fill="#b23b3b" font-weight="bold">VDD = 1</text>
  <line x1="210" y1="18" x2="210" y2="60" stroke="#3a5a8c" stroke-width="1.6"/>
  <!-- PMOS -->
  <rect x="175" y="60" width="70" height="44" rx="4" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.6"/>
  <text x="210" y="87" text-anchor="middle" fill="#10233f">PMOS</text>
  <!-- NMOS -->
  <rect x="175" y="156" width="70" height="44" rx="4" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.6"/>
  <text x="210" y="183" text-anchor="middle" fill="#10233f">NMOS</text>
  <!-- Middle: output Y -->
  <line x1="210" y1="104" x2="210" y2="156" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210" y1="130" x2="330" y2="130" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="210" cy="130" r="3.2" fill="#3a5a8c"/>
  <text x="335" y="126" fill="#1a3a6b" font-weight="bold">Y</text>
  <text x="335" y="139" fill="#3a5a8c" font-size="10">Output = NOT A</text>
  <!-- GND -->
  <line x1="210" y1="200" x2="210" y2="244" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="190" y1="244" x2="230" y2="244" stroke="#1a3a6b" stroke-width="2"/>
  <text x="235" y="248" fill="#2e7d32" font-weight="bold">GND = 0</text>
  <!-- Input A to both gates -->
  <text x="18" y="134" fill="#10233f" font-weight="bold">A</text>
  <line x1="30" y1="130" x2="60" y2="130" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="60" y1="82" x2="60" y2="178" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="60" y1="82" x2="168" y2="82" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="162" cy="82" r="5" fill="#fff" stroke="#1a3a6b" stroke-width="1.4"/>
  <line x1="60" y1="178" x2="175" y2="178" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="60" cy="130" r="3.2" fill="#3a5a8c"/>
  <!-- Notes -->
  <text x="260" y="84" fill="#3a5a8c" font-size="10">conducts at A = 0 (circle at gate)</text>
  <text x="260" y="180" fill="#3a5a8c" font-size="10">conducts at A = 1</text>
</svg>

Let us play through both cases – this is exactly how one always thinks through
CMOS circuits:

- **A = 0** (low): The PMOS conducts (PMOS turns on at 0), the NMOS blocks. Y is
  connected to VDD through the PMOS → **Y = 1**.
- **A = 1** (high): The PMOS blocks, the NMOS conducts (NMOS turns on at 1). Y is
  connected to GND through the NMOS → **Y = 0**.

That is exactly the NOT function. And lo and behold: in both resting states only
one of the two transistors conducts – no path from VDD to GND, no standing
current. The inverter is the CMOS principle in its purest form.

**Truth table NOT:**

| A | Y = ¬A |
|---|--------|
| 0 | 1 |
| 1 | 0 |

## G1.5 NAND and NOR at the transistor level

An inverter can only flip. For real computation we need gates with **several
inputs** that *combine* values. The two most important building blocks, which fall
out directly and economically in CMOS, are **NAND** and **NOR**. In CMOS they are
even *more natural* than AND and OR – an important point that is explained
shortly.

The construction rule for CMOS is always the same and wonderfully systematic:

> - **Transistors in series** (one behind the other) conduct only if **all**
>   conduct → logical **AND** of the switching conditions.
> - **Transistors in parallel** (side by side) conduct if **at least one**
>   conducts → logical **OR** of the switching conditions.
>
> The pull-down network (NMOS) and the pull-up network (PMOS) are always wired
> **oppositely**: if one is in series, the other is in parallel.

### NAND (A AND B, then negated)

For a **NAND**, the output should become 0 only when **both** inputs are 1. So:
the pull-down network (which pulls to 0) must conduct only when A=1 **and** B=1 →
two NMOS **in series**. The pull-up network is the counterpart → two PMOS **in
parallel**.

📐 **Diagram – CMOS NAND (2 inputs, 4 transistors):**

```
                    VDD
                     │
          ┌──────────┴──────────┐
     A ───┤ PMOS        PMOS ├─── B      (PMOS parallel:
          └──────────┬──────────┘         einer reicht, um Y=1 zu ziehen)
                     ├────────────► Y
                 ┌───┴───┐
     A ──────────┤ NMOS  │                (NMOS in Reihe:
                 └───┬───┘                  nur A=1 UND B=1
                 ┌───┴───┐                  schalten Y auf 0)
     B ──────────┤ NMOS  │
                 └───┬───┘
                     │
                    GND
```

- If **A=1 and B=1**: both NMOS conduct, the series closes → Y is pulled to 0.
  Both PMOS block.
- Otherwise (any input 0): the NMOS series is interrupted, but at least one PMOS
  conducts → Y is pulled to 1.

**Truth table NAND:**

| A | B | Y = ¬(A·B) |
|---|---|------------|
| 0 | 0 | 1 |
| 0 | 1 | 1 |
| 1 | 0 | 1 |
| 1 | 1 | 0 |

At the gate level – one abstraction step above the four transistors – the same
circuit shrinks to a single symbol. This is how we will keep drawing from
[G1.6](#g16-die-grundgatter-im-überblick) on:

```mermaid
flowchart LR
    A["Input A"] --> N["NAND gate"]
    B["Input B"] --> N
    N --> Y["Output Y equals not A and B"]
```

### NOR (A OR B, then negated)

For a **NOR**, the output should be 1 only when **both** inputs are 0. Built the
other way around: pull-down (NMOS) **in parallel**, pull-up (PMOS) **in series**.

**Truth table NOR:**

| A | B | Y = ¬(A+B) |
|---|---|------------|
| 0 | 0 | 1 |
| 0 | 1 | 0 |
| 1 | 0 | 0 |
| 1 | 1 | 0 |

💡 **Background – why NAND/NOR and not AND/OR?** In CMOS the negation comes "for
free" – the pull-up/pull-down pair *inverts* by nature (as already with the
inverter). A plain AND would have to be built as a NAND **plus** a downstream
inverter, i.e. with **more** transistors (6 instead of 4). NAND and NOR are
therefore the *cheaper, faster* basic building blocks. Real chips consequently
consist largely of NAND and NOR gates, not of AND/OR.

### Why NAND (and NOR) are "universal"

An astonishing theorem of digital electronics states: **With NAND gates alone you
can build every conceivable logic function.** The same holds for NOR. They are
therefore called **functionally complete** or *universal gates*.

The proof is constructive – one simply shows that the three basic operations NOT,
AND and OR can be assembled from NAND, and thereby (since every logic function
can be composed of NOT/AND/OR) **everything**:

| Desired | built from NAND | Idea |
|---------|-----------------|------|
| **NOT A** | `NAND(A, A)` | both inputs equal → inverted |
| **AND A,B** | `NOT(NAND(A,B))` | NAND, then invert with a NAND used as NOT |
| **OR A,B** | `NAND(NOT A, NOT B)` | De Morgan: ¬(¬A · ¬B) = A + B |

This is what **AND from two NANDs** looks like as a gate network: one NAND
combines the inputs, the second (with its inputs tied together) flips the result
back. The small detour via two gates is exactly the "price" the next box talks
about.

```mermaid
flowchart LR
    A["A"] --> N1["NAND 1"]
    B["B"] --> N1
    N1 --> N2["NAND 2 wired as an inverter"]
    N2 --> Y["Y equals A and B"]
```

And here a first real **gate network** – several gates that together form a
composite function, here `Y = (A and B) or C`. Each box is one of the symbols
from [G1.6](#g16-die-grundgatter-im-überblick); the output of one becomes the
input of the next. All larger blocks of the book consist of exactly such
networks.

```mermaid
flowchart LR
    A["A"] --> AND["AND gate"]
    B["B"] --> AND
    AND --> OR["OR gate"]
    C["C"] --> OR
    OR --> Y["Output Y"]
```

💡 **Background – the practical significance.** Because a single gate type
suffices, a chip manufacturer can tune a fabrication process to *one* highly
optimized NAND basic cell and build everything from it. And it explains why in
the next chapter we can so easily "fill in" any function with the **LUT**: the
universality is already present at the lowest level. Keep the term "universal" in
mind – the LUT is nothing but *universality taken to the extreme*.

## G1.6 The basic gates at a glance

For the rest of the book we no longer work with individual transistors, but with
**gates** as building blocks. Each has a standardized **symbol** and a **truth
table**. Here are the six you must know.

```
   NOT (Inverter)      AND              OR
      ___                ___              ___
  A──| >o── Y       A──|   \         A──\   \
     |___|          B──|    )── Y     B──|    )── Y
   Y = ¬A             |___/            \___/
                    Y = A·B          Y = A+B

   NAND             NOR              XOR
      ___              ___              ___
  A──|   \o        A──\   \o        A──\\   \
  B──|    )── Y    B──|    )── Y    B──|)    )── Y
     |___/          \___/            \___/
   Y = ¬(A·B)       Y = ¬(A+B)       Y = A⊕B
```

(The small **circle** `o` at the output always means "negated" – that is why NOT,
NAND and NOR carry it, and AND/OR/XOR do not.)

**The big truth table – all two-input gates side by side:**

| A | B | AND | OR | NAND | NOR | XOR | XNOR |
|---|---|-----|----|------|-----|-----|------|
| 0 | 0 | 0 | 0 | 1 | 1 | 0 | 1 |
| 0 | 1 | 0 | 1 | 1 | 0 | 1 | 0 |
| 1 | 0 | 0 | 1 | 1 | 0 | 1 | 0 |
| 1 | 1 | 1 | 1 | 0 | 0 | 0 | 1 |

This is how to read them in words:

- **AND** – "both": 1 only if A and B are both 1.
- **OR** – "at least one": 1 as soon as any input is 1.
- **NAND / NOR** – the negated versions (circle at the output), the CMOS
  favorites.
- **XOR** – "exactly one, not both" (exclusive or): 1 if the inputs *differ*. This
  is the heart of every **addition** (0+1=1, but 1+1=0 with a carry) – which is
  why XOR meets us later in every adder of the CPU.
- **XNOR** – the negation of XOR: 1 if both inputs are *equal* ("equality
  checker").

⚠️ **Pitfall – XOR is not a basic gate.** XOR looks elementary, but internally it
is composed of several NAND/NOR (typically four NANDs). So it is "more expensive"
than AND or OR. In an FPGA this does not matter (there every 4-input function
costs the same – one LUT), but at the real transistor level you should know: XOR
costs more silicon than you think.

## G1.7 A small computing example: the half adder

So that the gates do not stay abstract, we build the smallest meaningful
arithmetic unit: a **half adder** that adds two single bits. Adding two bits
yields a **sum** (the lower bit) and a **carry** (the upper bit) – just as 1+1 in
decimal is "0, carry 1".

The insight: the sum is an **XOR**, the carry an **AND**.

```
   A ──────┬────────────┐
           │           ┌┴┐
           │           │X│ XOR ──► Summe  S
   B ──────┼────┬──────┤O│
           │    │      └R┘
           │    │      ┌─┐
           └────┼──────┤A│
                └──────┤N│ AND ──► Übertrag  C
                       │D│
                       └─┘
```

The same as a clean gate graph – two inputs, two gates, two outputs. You can see
immediately that `A` and `B` both run **both** into the XOR **and** into the AND
(the wires branch, a so-called *fan-out* of two):

```mermaid
flowchart LR
    A["Input A"] --> X["XOR gate"]
    B["Input B"] --> X
    A --> U["AND gate"]
    B --> U
    X --> S["Sum S · lower bit"]
    U --> C["Carry C · upper bit"]
```

**Truth table half adder:**

| A | B | Carry C (AND) | Sum S (XOR) | as a number: A+B |
|---|---|---------------|-------------|------------------|
| 0 | 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 | 1 |
| 1 | 0 | 0 | 1 | 1 |
| 1 | 1 | 1 | 0 | 2 (= "10" binary) |

🔧 **In practice – from here to the CPU.** If you chain such adders one per bit
(and pass the carry on – then it is called a *full adder*), you get a **32-bit
adder**: exactly the arithmetic unit our RISC-V uses for every `add`. The path
from the XOR gate to the processor's adder is thus short and straightforward. The
adder of our core (the "ALU") is basically a large array of exactly these full
adders – except that in the FPGA it is *rebuilt* from LUTs instead of *etched*
from transistors.

🔧 **The same half adder in Verilog.** What we have just drawn as a gate graph is
written in Verilog as two assignments. The toolchain recognizes "an XOR and an
AND" from it by itself and maps them to LUTs – so you describe *behavior*, not
individual transistors:

```verilog
// Half adder: adds two single bits a and b.
// Result: summe (lower bit) and carry (carry, upper bit).
module halbaddierer(
    input  wire a,       // first  addend (1 bit)
    input  wire b,       // second addend (1 bit)
    output wire summe,   // sum bit  = a XOR b
    output wire carry    // carry    = a AND b
);
    assign summe = a ^ b;   // '^' is XOR: 1 if a and b differ
    assign carry = a & b;   // '&' is AND: 1 only if a=1 AND b=1
endmodule
```

Both `assign` statements describe **pure combinational logic** – there is no
clock, no memory. Apply `a` and `b`, and after the gate delay `summe` and `carry`
are settled. This very "instant" reaction is the topic of the next two sections:
it is, after all, not quite instant.

## G1.8 Gate delay: logic takes time

So far we acted as if a gate were finished instantly. In truth, a signal needs
**time** to "flow" through a gate. This **gate delay** (*propagation delay*)
arises because the transistors, when switching, have to recharge the tiny
**capacitances** at the output – every wire, every following gate acts like a
small capacitor that first wants to be "filled up". This takes a few picoseconds
up to nanoseconds.

📐 **Diagram – delay at an inverter:**

```
   Eingang A   ▁▁▁▁▔▔▔▔▔▔▔▔▔▔    (springt zum Zeitpunkt t auf 1)
                   │
                   │◄─ t_pd ─►│     (Gatterlaufzeit)
                   │          │
   Ausgang Y   ▔▔▔▔▔▔▔▔▔▁▁▁▁▁▁    (reagiert erst VERZÖGERT, fällt auf 0)
                              ▲
                         erst hier steht Y fest
```

Gates connected in series **add** their delays. A chain of ten gates is roughly
ten times as slow as one. The longest such chain in a circuit is called the
**critical path**, and it determines how fast the circuit may be clocked.

💡 **Background – here the circle closes back to the FPGA.** These very gate
delays are the physical reason for the **fmax** from the
[FPGA chapter](02-fpga-grundlagen.md): between two clock edges the signal must
have time to run through all gates (or LUTs) of the critical path and settle. The
longer the chain, the lower the maximum clock. That our core "only" reaches
38 MHz is a direct consequence of how many gate delays add up in its longest
path.

## G1.9 Levels, noise margin and fan-out

To conclude, three terms that explain why digital logic works reliably at all in
the *analog, messy* real world.

### Levels – 0 and 1 are voltage bands, not points

A logical 1 is not "exactly 3.3 volts", but "**somewhere in the upper band**".
Every logic family defines four thresholds:

| Symbol | Meaning | roughly (for 3.3 V logic) |
|--------|---------|---------------------------|
| $V_\text{OH}$ | output sends a 1 *at least* with … | ~3.0 V |
| $V_\text{IH}$ | input recognizes a 1 *from* … | ~2.0 V |
| $V_\text{IL}$ | input recognizes a 0 *up to* … | ~0.8 V |
| $V_\text{OL}$ | output sends a 0 *at most* with … | ~0.4 V |

```
   3,3 V ┬──────────────  VOH  (Ausgang „1" mind. hier)
         │   sicher 1
   2,0 V ┼──────────────  VIH  (ab hier liest Eingang „1")
         │ ▒▒ verboten ▒▒       ← die „Grauzone": hier ist nichts gültig
   0,8 V ┼──────────────  VIL  (bis hier liest Eingang „0")
         │   sicher 0
   0,4 V ┴──────────────  VOL  (Ausgang „0" höchstens hier)
   0,0 V
```

### Noise margin – the safety buffer

Note: an output *sends* a 1 with at least 3.0 V, but an input *accepts* it already
from 2.0 V. In between lies about **1 volt of headroom**. This reserve is called
the **noise margin**. It means: even if up to ~1 V of disturbance is added on the
way from sender to receiver (crosstalk, pickup, voltage drop), the 1 is still read
correctly as a 1.

> **This is the real answer to G1.1:** Why compute in binary? Because the wide
> forbidden region and the noise margin make the system **self-correcting**. A
> slightly noisy signal that is still in the right band is "refreshed" by the next
> gate back to a *clean* level. Errors do not propagate – they are ironed out
> stage by stage. With ten voltage levels this would be impossible.

### Fan-out – how many loads an output drives

A gate output cannot feed an arbitrary number of following inputs. Each attached
input is a small capacitive load; the more there are, the longer the recharging
takes – the [gate delay](#g18-gatterlaufzeit-logik-braucht-zeit) rises, and at
some point the levels become unclean. The number of inputs an output can *still
safely* drive is called **fan-out**.

⚠️ **Pitfall – an overloaded output.** If you hang too many gates on one output,
the edge becomes so sluggish that the level thresholds are reached too late – the
circuit gets slower or even delivers wrong values. Remedy: a **driver/buffer**
(basically two inverters in series) that "amplifies" the signal. In the FPGA
world the toolchain takes care of this automatically during *place & route*; on a
real board the designer has to think of it.

## G1.10 The hierarchy: from the transistor to Linux

Let us summarize the arc of this chapter – and right away stretch it over the
whole book. Everything that follows stands on exactly this ladder:

```mermaid
flowchart TB
    T["Transistor MOSFET · a voltage-controlled switch"] --> P["CMOS pair · PMOS pull-up plus NMOS pull-down"]
    P --> G["Logic gates · NOT · NAND · NOR · AND · OR · XOR"]
    G --> F["Function blocks · adders · multiplexers · registers"]
    F --> C["Processor CPU · our RISC-V core"]
    C --> S["Operating system · Linux boots"]
```

And this is how it relates to the **FPGA**, the topic of the next chapter:

```mermaid
flowchart LR
    subgraph Echter_Chip["Real chip · ASIC"]
        A1["Transistors"] --> A2["fixed gates"] --> A3["fixed circuit"]
    end
    subgraph FPGA["FPGA · Tang Nano 20K"]
        B1["Transistors"] --> B2["LUTs plus flip-flops"] --> B3["configurable circuit"]
    end
    A3 -.->|"same behavior · different path"| B3
```

The difference is fundamental and yet small:

- In the **real chip** (ASIC) the transistors are *etched permanently into gates*,
  and the gates are *hard-wired*. The circuit is fixed forever.
- In the **FPGA** the transistors are grouped into a **LUT** (look-up table) that
  can reproduce *any* gate function, and the connections are *programmable*. The
  circuit comes into being only when the bitstream is loaded.

💡 **Background – the central punchline of the book's title.** An FPGA does not
rebuild gates from *fewer*, but from *more* transistors: a LUT4 is a 16-bit memory
plus selection logic – dozens of transistors to imitate the function that a fixed
gate performs with four transistors. So one "pays" with transistors for
**flexibility**. This very trade lets us build an entire processor without our own
chip fab – and in the end boot Linux on it. The next chapter shows how the LUT
does this in detail.

## G1.11 Summary

- Logic begins with **two voltage levels** (0 and 1) and a **voltage-controlled
  switch**, the **MOSFET**.
- A MOSFET conducts only above its **threshold voltage**; **NMOS** turns on at 1
  (pulls to 0), **PMOS** at 0 (pulls to 1) – they are complementary.
- **CMOS** combines a **PMOS pull-up** and an **NMOS pull-down** so that the
  output is always firmly at 0 or 1 and **almost no current** flows at rest – the
  reason why chips with billions of transistors do not burn up.
- The **inverter** (NOT) is CMOS in its pure form: two transistors. **NAND** and
  **NOR** fall out *more naturally* in CMOS than AND/OR and are **universal** –
  from them alone any logic can be built.
- The **six basic gates** NOT/AND/OR/NAND/NOR/XOR with their truth tables are the
  building blocks with which the rest of the book works; **XOR** is the heart of
  every addition.
- **Gate delay**, **fan-out**, **levels** and **noise margin** explain why digital
  logic is fast but not infinitely fast – and why it nevertheless works reliably
  in the real, noisy world.
- Millions of these gates make up a processor. In the **FPGA** they are *rebuilt*
  as **LUTs** – and on that, at the end of this book, runs a real **Linux**.

---

*Continue with [Chapter 2 – How an FPGA Works](02-fpga-grundlagen.md).*
