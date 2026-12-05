# G2 – Number Systems and Arithmetic in Hardware

[Chapter 5](05-prozessor-grundlagen.md) showed *that* the CPU contains an **ALU**
(the arithmetic unit) that computes with two numbers. This foundations chapter
goes one level deeper: *What* does a number actually look like in hardware, and how
do you build, out of simple gates, an adder that does exactly what the ALU in
Chapter 5 wrote as `a + b`? If you can do two's complement and the full adder in
your sleep, feel free to jump to [Chapter 6](06-riscv-isa.md).

## G2.1 Why Binary at All?

A LUT knows only 0 and 1, a DFF stores exactly one bit (see
[Chapter 2](02-fpga-grundlagen.md)). Physically, hardware can cleanly tell apart
only **two states**: voltage present (`1`) or not (`0`). Everything a
computer does – numbers, letters, images, this text – is ultimately a sequence of
such zeros and ones.

Humans count in decimal (base 10) because we have ten fingers. The machine counts
in binary (base 2) because it has two voltage levels. Both are
**positional number systems**: the *value* of a digit depends on its *position*.

💡 **Key idea – place value.** In the decimal system each position stands for a power
of 10, in the binary system for a power of 2. The number is the sum of
(digit × place value). There is no more mystery to it than that.

```
   Dezimal 2025:                     Binär 1011:
   Stelle   3   2   1   0            Stelle   3   2   1   0
   Wert    10³ 10² 10¹ 10⁰           Wert     2³  2²  2¹  2⁰
         =1000=100=10 =1                   = 8   4   2   1
   Ziffer   2   0   2   5            Ziffer   1   0   1   1
         2·1000 + 0·100 + 2·10 + 5·1       1·8 + 0·4 + 1·2 + 1·1
         = 2025                            = 11  (dezimal)
```

## G2.2 Decimal, Binary, Hexadecimal

Three systems accompany us through the whole book:

| System | Base | Digits | What we use it for |
|--------|------|--------|---------------------|
| **Decimal** | 10 | 0–9 | everyday arithmetic, counting, explanatory text |
| **Binary** | 2 | 0, 1 | the real hardware level (bits, registers) |
| **Hexadecimal** | 16 | 0–9, A–F | compact notation for binary (addresses, instructions) |

**Hexadecimal** (*hex* for short) is just a *more convenient pair of glasses* for
binary. Because 16 = 2⁴, **exactly one hex digit stands for exactly four bits** (a
nibble, see G2.3). Instead of `1011 0101` you write `B5` – shorter and less
error-prone.

So that the reader (and the machine) does not have to guess, the system is marked:

- Binary: prefix `0b`, e.g. `0b1011`
- Hexadecimal: prefix `0x`, e.g. `0xB5`
- Decimal: no prefix, e.g. `181`

📐 **Conversion table 0–16 (worth having in your head):**

| Decimal | Binary | Hex | Decimal | Binary | Hex |
|--------:|------:|:---:|--------:|------:|:---:|
| 0 | 0000 | 0 | 9 | 1001 | 9 |
| 1 | 0001 | 1 | 10 | 1010 | A |
| 2 | 0010 | 2 | 11 | 1011 | B |
| 3 | 0011 | 3 | 12 | 1100 | C |
| 4 | 0100 | 4 | 13 | 1101 | D |
| 5 | 0101 | 5 | 14 | 1110 | E |
| 6 | 0110 | 6 | 15 | 1111 | F |
| 7 | 0111 | 7 | 16 | 1 0000 | 10 |
| 8 | 1000 | 8 | | | |

Note the jump at 16: just as in the decimal system a carry moves into the next
position at 10 (`9` → `10`), hex does so at 16 (`F` → `10`) and binary at 2
(`1` → `10`).

## G2.3 Converting – by Example

**Binary → decimal:** add up the place values of the 1 bits.

```
   0b1011 0100
     ││││ ││││
     ││││ │││└ 2⁰ =   1 · 0 = 0
     ││││ ││└─ 2¹ =   2 · 0 = 0
     ││││ │└── 2² =   4 · 1 = 4
     ││││ └─── 2³ =   8 · 0 = 0
     │││└───── 2⁴ =  16 · 1 = 16
     ││└────── 2⁵ =  32 · 0 = 0
     │└─────── 2⁶ =  64 · 1 = 64
     └──────── 2⁷ = 128 · 1 = 128
                             ─────
                              180
```

**Decimal → binary:** divide repeatedly by 2 and read the remainders from bottom to top.

```
   180 : 2 = 90  Rest 0   ▲ von unten
    90 : 2 = 45  Rest 0   │ nach oben
    45 : 2 = 22  Rest 1   │ lesen:
    22 : 2 = 11  Rest 0   │
    11 : 2 =  5  Rest 1   │ 1011 0100
     5 : 2 =  2  Rest 1   │
     2 : 2 =  1  Rest 0   │
     1 : 2 =  0  Rest 1   │
```

**Binary ↔ hex:** split into **groups of four** starting from the right and take the
hex digit for each group from the table in G2.2 – this is the real argument for
hex:

```
   0b 1011 0100
      ▼    ▼
      B    4      →  0xB4   (und 0xB4 = 180 dezimal, siehe oben)
```

🔧 **In practice.** This is exactly why tools print addresses and instructions in hex. A
32-bit address such as `0x8000_0000` would be `1000 0000 0000 0000 0000 0000
0000` in binary – unreadable. The underscore (`0x8000_0000`) is merely a visual
thousands separator and is allowed in Verilog and C.

## G2.4 Bits, Nibbles, Bytes, Words

Bits are bundled into fixed groups. These terms run through the whole book:

| Term | Bits | Holds | Value range (unsigned) |
|---------|-----:|-------|------------------------------|
| **Bit** | 1 | 0 or 1 | 0 … 1 |
| **Nibble** | 4 | 1 hex digit | 0 … 15 |
| **Byte** | 8 | 2 hex digits | 0 … 255 |
| **Halfword** | 16 | 4 hex digits | 0 … 65 535 |
| **Word (RV32)** | 32 | 8 hex digits | 0 … 4 294 967 295 |

In general an `n`-bit value has **2ⁿ** possible patterns, hence the unsigned
range **0 … 2ⁿ−1**. One byte: 2⁸ = 256 patterns → 0 … 255.

💡 **What is "a word"?** That is defined per architecture. Our core is an
**RV32** – a 32-bit RISC-V. So our word is **32 bits** wide: registers,
ALU, PC, addresses, the data bus – everything is 32 bits (see the register file
`reg [31:0] regs [0:31]` in [Chapter 5](05-prozessor-grundlagen.md)). Whenever
this book says "the word", 32 bits are meant.

📐 **A 32-bit word and its bit numbering:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 120" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="25" y="45" width="152" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <rect x="177" y="45" width="152" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <rect x="329" y="45" width="152" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <rect x="481" y="45" width="152" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="101" y="71" text-anchor="middle" fill="#10233f">Byte 3 (MSB)</text>
  <text x="253" y="71" text-anchor="middle" fill="#10233f">Byte 2</text>
  <text x="405" y="71" text-anchor="middle" fill="#10233f">Byte 1</text>
  <text x="557" y="71" text-anchor="middle" fill="#10233f">Byte 0 (LSB)</text>
  <text x="27" y="38" fill="#3a5a8c" font-size="11">31</text>
  <text x="170" y="38" text-anchor="end" fill="#3a5a8c" font-size="11">24</text>
  <text x="185" y="38" fill="#3a5a8c" font-size="11">23</text>
  <text x="322" y="38" text-anchor="end" fill="#3a5a8c" font-size="11">16</text>
  <text x="337" y="38" fill="#3a5a8c" font-size="11">15</text>
  <text x="474" y="38" text-anchor="end" fill="#3a5a8c" font-size="11">8</text>
  <text x="489" y="38" fill="#3a5a8c" font-size="11">7</text>
  <text x="632" y="38" text-anchor="end" fill="#3a5a8c" font-size="11">0</text>
  <text x="25" y="108" fill="#b23b3b" font-size="11">Bit 31 = MSB (most significant)</text>
  <text x="633" y="108" text-anchor="end" fill="#2e7d32" font-size="11">Bit 0 = LSB (least significant) &#183; value of bit i = 2 to the power i</text>
</svg>

The **LSB** (least significant bit, bit 0) has the smallest place value (2⁰=1),
the **MSB** (most significant bit, bit 31) the largest (2³¹). This direction – which end is
"high" and which is "low" – becomes important shortly, for signs and for little-endian.

## G2.5 Unsigned vs. Signed

So far all numbers were **unsigned**: only magnitudes ≥ 0. For
negative numbers you need an interpretation of the bit pattern. The obvious idea –
a separate sign bit and the rest as magnitude – has two drawbacks:

- There would be **+0 and −0** (two patterns for zero).
- Addition and subtraction would need special cases depending on the signs – costly
  extra hardware.

That is why practically every modern CPU, RISC-V included, uses a different scheme:
**two's complement**.

## G2.6 Two's Complement – the Clever Trick

In two's complement the **top bit gets a negative place value**. With
8 bits, bit 7 is therefore not `+128` but **`−128`**:

```
   Muster   1011 0100  als 8-Bit-Zweierkomplement:
            ││││ ││││
            ││││ │││└ 2⁰ =    1 · 0 =    0
            ││││ ││└─ 2¹ =    2 · 0 =    0
            ││││ │└── 2² =    4 · 1 =    4
            ││││ └─── 2³ =    8 · 0 =    0
            │││└───── 2⁴ =   16 · 1 =   16
            ││└────── 2⁵ =   32 · 0 =    0
            │└─────── 2⁶ =   64 · 1 =   64
            └──────── 2⁷ = −128 · 1 = −128   ← negativ!
                                      ─────
                                       −76
```

So the same pattern `1011 0100` is **180 unsigned** but **−76 signed**. The
bit pattern does not change – only its *interpretation*.

This gives the **signed range** for `n` bits:

| Width | unsigned | signed (two's complement) |
|-------|----------|---------------------------|
| 8 bits | 0 … 255 | −128 … +127 |
| 16 bits | 0 … 65 535 | −32 768 … +32 767 |
| **32 bits (RV32)** | 0 … 4 294 967 295 | **−2 147 483 648 … +2 147 483 647** |
| `n` bits | 0 … 2ⁿ−1 | −2ⁿ⁻¹ … +2ⁿ⁻¹−1 |

There is exactly **one** zero (`0000 0000`), and one more negative value than positive
ones (because zero occupies the "positive" slot 0). Conveniently, the MSB doubles as the
**sign bit**: MSB=1 means negative, MSB=0 means ≥ 0.

### Negating: Invert and +1

You flip the sign with a simple recipe: **invert all bits, then add
1** (the ones' complement plus one).

```
   +76 :  0100 1100
   invertieren (jedes Bit kippen):
          1011 0011
   +1 :   1011 0100   =  −76   ✓  (siehe Rechnung oben)

   Gegenprobe, −76 zurück nach +76:
   −76 :  1011 0100
   invertieren:
          0100 1011
   +1 :   0100 1100   =  +76   ✓
```

💡 **Why this is brilliant – subtraction = addition.** `a − b` is the same as
`a + (−b)`. And `−b` is "invert and +1". The hardware therefore needs **no
separate subtraction unit at all**: it takes the same adder, inverts `b`, and
feeds a 1 into the lowest bit as the carry-in. One arithmetic unit for addition *and* subtraction – exactly what the `case` block of the ALU in
[Chapter 5](05-prozessor-grundlagen.md) meant with `ADD` and `SUB`.

📐 **The number circle (4 bits) – why "past zero" automatically works:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 460 430" font-family="DejaVu Sans, Arial" font-size="12">
<circle cx="230" cy="210" r="150" fill="none" stroke="#aec3e0" stroke-width="1.5"/>
<circle cx="230.0" cy="60.0" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="230.0" y="58.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0000</text>
<text x="230.0" y="69.0" text-anchor="middle" fill="#1a3a6b" font-size="9">0 / 0</text>
<circle cx="287.4" cy="71.4" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="287.4" y="69.4" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0001</text>
<text x="287.4" y="80.4" text-anchor="middle" fill="#1a3a6b" font-size="9">+1</text>
<circle cx="336.1" cy="103.9" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="336.1" y="101.9" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0010</text>
<text x="336.1" y="112.9" text-anchor="middle" fill="#1a3a6b" font-size="9">+2</text>
<circle cx="368.6" cy="152.6" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="368.6" y="150.6" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0011</text>
<text x="368.6" y="161.6" text-anchor="middle" fill="#1a3a6b" font-size="9">+3</text>
<circle cx="380.0" cy="210.0" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="380.0" y="208.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0100</text>
<text x="380.0" y="219.0" text-anchor="middle" fill="#1a3a6b" font-size="9">+4</text>
<circle cx="368.6" cy="267.4" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="368.6" y="265.4" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0101</text>
<text x="368.6" y="276.4" text-anchor="middle" fill="#1a3a6b" font-size="9">+5</text>
<circle cx="336.1" cy="316.1" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="336.1" y="314.1" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0110</text>
<text x="336.1" y="325.1" text-anchor="middle" fill="#1a3a6b" font-size="9">+6</text>
<circle cx="287.4" cy="348.6" r="19" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
<text x="287.4" y="346.6" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0111</text>
<text x="287.4" y="357.6" text-anchor="middle" fill="#1a3a6b" font-size="9">+7</text>
<circle cx="230.0" cy="360.0" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="230.0" y="358.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1000</text>
<text x="230.0" y="369.0" text-anchor="middle" fill="#b23b3b" font-size="9">-8 / 8</text>
<circle cx="172.6" cy="348.6" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="172.6" y="346.6" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1001</text>
<text x="172.6" y="357.6" text-anchor="middle" fill="#b23b3b" font-size="9">-7</text>
<circle cx="123.9" cy="316.1" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="123.9" y="314.1" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1010</text>
<text x="123.9" y="325.1" text-anchor="middle" fill="#b23b3b" font-size="9">-6</text>
<circle cx="91.4" cy="267.4" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="91.4" y="265.4" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1011</text>
<text x="91.4" y="276.4" text-anchor="middle" fill="#b23b3b" font-size="9">-5</text>
<circle cx="80.0" cy="210.0" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="80.0" y="208.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1100</text>
<text x="80.0" y="219.0" text-anchor="middle" fill="#b23b3b" font-size="9">-4</text>
<circle cx="91.4" cy="152.6" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="91.4" y="150.6" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1101</text>
<text x="91.4" y="161.6" text-anchor="middle" fill="#b23b3b" font-size="9">-3</text>
<circle cx="123.9" cy="103.9" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="123.9" y="101.9" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1110</text>
<text x="123.9" y="112.9" text-anchor="middle" fill="#b23b3b" font-size="9">-2</text>
<circle cx="172.6" cy="71.4" r="19" fill="#fdecec" stroke="#b23b3b" stroke-width="1.3"/>
<text x="172.6" y="69.4" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">1111</text>
<text x="172.6" y="80.4" text-anchor="middle" fill="#b23b3b" font-size="9">-1</text>
<text x="230" y="200" text-anchor="middle" fill="#8a1f1f" font-size="11">Jump from +7 to -8</text>
<text x="230" y="218" text-anchor="middle" fill="#3a5a8c" font-size="11">(unsigned 7 to 8)</text>
<text x="230" y="240" text-anchor="middle" fill="#2e7d32" font-size="11">-1 + 1 = 0 wraps around by itself</text>
</svg>

If you count `1111` (−1) up by one, you land back at `0000` (0) – the carry
"falls out the back". That is why `(−1) + 1 = 0` works all by itself, with no
special handling. This very circular property is what makes two's complement so
hardware-friendly.

## G2.7 Adding in Hardware: the Half Adder

Now we build the adder the ALU uses – from the bottom up. When you add two
single bits there are four cases. `0+1=1`, but `1+1=10` (binary two) – this
produces a **carry**. The circuit that adds two bits is called a
**half adder**:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 460 180" font-family="DejaVu Sans, Arial" font-size="13">
  <text x="16" y="50" fill="#10233f" font-weight="bold">A</text>
  <text x="16" y="140" fill="#10233f" font-weight="bold">B</text>
  <line x1="30" y1="45" x2="210" y2="45" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="150" y1="45" x2="150" y2="120" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="150" y1="120" x2="210" y2="120" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="150" cy="45" r="3" fill="#3a5a8c"/>
  <line x1="30" y1="135" x2="210" y2="135" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="135" x2="110" y2="65" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="65" x2="210" y2="65" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="110" cy="135" r="3" fill="#3a5a8c"/>
  <rect x="210" y="30" width="72" height="56" rx="5" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.6"/>
  <text x="246" y="64" text-anchor="middle" font-size="17" fill="#10233f">=1</text>
  <rect x="210" y="104" width="72" height="56" rx="5" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.6"/>
  <text x="246" y="138" text-anchor="middle" font-size="17" fill="#10233f">&amp;</text>
  <line x1="282" y1="58" x2="345" y2="58" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="282" y1="132" x2="345" y2="132" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="350" y="54" fill="#1a3a6b" font-weight="bold">S</text>
  <text x="350" y="67" fill="#3a5a8c" font-size="10">Sum = A XOR B</text>
  <text x="350" y="128" fill="#1a3a6b" font-weight="bold">C</text>
  <text x="350" y="141" fill="#3a5a8c" font-size="10">Carry = A AND B</text>
  <text x="246" y="20" text-anchor="middle" fill="#3a5a8c" font-size="10">XOR</text>
  <text x="246" y="176" text-anchor="middle" fill="#3a5a8c" font-size="10">AND</text>
</svg>

| A | B | C (carry) | S (sum) |
|:-:|:-:|:-:|:-:|
| 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 |
| 1 | 0 | 0 | 1 |
| 1 | 1 | **1** | 0 |

The **sum** is `A XOR B` (1 if exactly one input is set), the **carry** is
`A AND B` (1 only for 1+1). It is called "half" because it *cannot* accept a carry from
the previous position – for more than one bit that is not enough.

## G2.8 The Full Adder

To add multi-digit numbers, each position must also process the carry from the
*previous* position. That is what the **full adder** does, with
three inputs: `A`, `B`, and the incoming carry `Cin`.

📐 **Full adder built from two half adders:**

```
          ┌──────────────┐        ┌──────────────┐
   A ─────┤              │  s1    │              │
          │  Halb-       ├────────┤  Halb-       ├──── S  (Summe)
   B ─────┤  addierer 1  │        │  addierer 2  │
          │          c1  │   Cin ─┤          c2  │
          └──────────┬───┘        └──────────┬───┘
                     │                       │
                     │     ┌─────────┐       │
                     └─────┤   OR    ├───────┴──────── Cout  (Übertrag raus)
                           └─────────┘
```

The **truth table** (all eight cases):

| Cin | A | B | Cout | S | = A+B+Cin |
|:-:|:-:|:-:|:-:|:-:|:-:|
| 0 | 0 | 0 | 0 | 0 | 0 |
| 0 | 0 | 1 | 0 | 1 | 1 |
| 0 | 1 | 0 | 0 | 1 | 1 |
| 0 | 1 | 1 | 1 | 0 | 2 |
| 1 | 0 | 0 | 0 | 1 | 1 |
| 1 | 0 | 1 | 1 | 0 | 2 |
| 1 | 1 | 0 | 1 | 0 | 2 |
| 1 | 1 | 1 | 1 | 1 | 3 |

Expressed in logic:

```
   S    = A XOR B XOR Cin
   Cout = (A AND B) OR (Cin AND (A XOR B))
```

💡 **Connection to the FPGA.** A full adder like this fits effortlessly into LUTs (see
[Chapter 2](02-fpga-grundlagen.md)): `S` is a function of 3 inputs, `Cout`
likewise – both are functions of ≤ 4 inputs, so one LUT4 each. That is why
FPGAs can build adders so efficiently; many even have hard-wired
carry chains for the purpose.

## G2.9 The Ripple-Carry Adder

You build a 32-bit adder by connecting **32 full adders** in series. The carry of each position becomes the `Cin` of the
next higher position – the carry "ripples" from right to left. Hence the name **ripple-carry adder**.

📐 **4-bit ripple-carry (the principle scales to 32 bits):**

```
     A3 B3      A2 B2      A1 B1      A0 B0
      │  │       │  │       │  │       │  │
    ┌─┴──┴─┐   ┌─┴──┴─┐   ┌─┴──┴─┐   ┌─┴──┴─┐
 ┌──┤ FA 3 │◄──┤ FA 2 │◄──┤ FA 1 │◄──┤ FA 0 │◄── Cin (meist 0)
 │  └──┬───┘c3 └──┬───┘c2 └──┬───┘c1 └──┬───┘
 ▼     │          │          │          │
Cout   S3         S2         S1         S0
```

Let us compute `5 + 6` in 4 bits (`0101 + 0110`):

```
   Übertrag:   0 1 1 0
        A  :     0 1 0 1   (5)
        B  :     0 1 1 0   (6)
             + ─────────
        S  :     1 0 1 1   (11)  ✓   Cout = 0
```

⚠️ **The price of rippling.** The topmost full adder can only compute once the
carry from the very bottom has *arrived* at it. At 32 bits that means a long chain
in series – a **long critical path** that drags down `fmax` (see
[Chapter 2](02-fpga-grundlagen.md), the section on clock frequency). Faster
adders (carry-lookahead, carry-select) compute the carries ahead of time, in
parallel. Our simple core leaves that optimization to the synthesis tool and uses the
FPGA's carry chains; we do not have to do it by hand.

## G2.10 Carry and Overflow – a Subtle, Important Difference

After an addition, two different "too big" conditions can arise – and
which one *counts* depends on whether you interpret the bits as unsigned or signed.

- **Carry-out** (`Cout`): the carry that falls out of the **top bit**. It
  signals an overflow of the **unsigned** interpretation.
- **Overflow** (in the narrower sense): the result no longer fits in the
  **signed** range – two operands of the same sign yield one of the
  wrong sign. Detection: overflow occurs exactly when the **carry into the
  top bit** and the **carry out of the top bit** *differ*.

> Rule of thumb: **carry** is the overflow for *unsigned*, **overflow** the one for
> *signed*. The same addition may show one and not the other.

📐 **Four examples in 8 bits** (unsigned range 0…255, signed −128…+127):

| Calculation (bits) | Result bits | Carry? | Overflow? | unsigned | signed |
|-----------------|---------------|:------:|:---------:|----------|--------|
| `0111 1111 + 0000 0001`<br>(127 + 1) | `1000 0000` | no | **yes** | 127+1 = 128 ✓ | +127+1 = **−128** ✗ |
| `1111 1111 + 0000 0001`<br>(255 + 1 / −1 + 1) | `0000 0000` | **yes** | no | 255+1 = **0** ✗ | −1+1 = 0 ✓ |
| `0100 0000 + 0100 0000`<br>(64 + 64) | `1000 0000` | no | **yes** | 64+64 = 128 ✓ | +64+64 = **−128** ✗ |
| `1000 0000 + 1000 0000`<br>(128+128 / −128+−128) | `0000 0000` | **yes** | **yes** | 128+128 = **0** ✗ | −128+−128 = **0** ✗ |

💡 **What does RISC-V do with this?** Interestingly, **nothing automatic** – RV32
has *no* carry or overflow flags (unlike x86 or ARM). Addition simply computes
modulo 2³². If you want to check for overflow, you do it with a compare instruction in
software (for instance: is the sum smaller than one of the addends? → unsigned overflow). That
keeps the hardware lean and is a deliberate RISC decision – details on the
instruction list in [Chapter 6](06-riscv-isa.md).

## G2.11 Shifting: Logical and Arithmetic

**Shifting** moves all bits by `k` positions. It is dirt cheap in
hardware (just wiring) and at the same time a fast multiplication/division by
powers of two.

- **Shift left (SLL):** all bits to the left, fill with 0 on the right. Each
  position to the left = **times 2**.
- **Logical shift right (SRL):** to the right, fill with **0** on the left. For
  *unsigned* = **divide by 2 (rounded down)**.
- **Arithmetic shift right (SRA):** to the right, fill on the left with the **sign
  bit**. That preserves the sign → for *signed* = divide by 2.

```
   Ausgangswert:        1011 0100

   SLL 1 (<<1, mal 2):  0110 1000   (links 0 rein, oberstes Bit fällt raus)

   SRL 1 (>>1 logisch): 0101 1010   (links 0 rein)
                        └ als unsigned: 180 → 90  ✓

   SRA 1 (>>1 arithm.): 1101 1010   (links die 1 = Vorzeichen rein)
                        └ als signed:  −76 → −38  ✓
```

⚠️ **Pitfall.** For negative numbers **only SRA** gives the correct "divided by
two". If you accidentally shift logically (SRL), you turn −76 into a huge positive
number. RISC-V has the two instructions separate (`srl` and `sra`) for exactly this reason.

## G2.12 Multiplying and Dividing – the Basic Idea

Addition and shifting suffice for the basic arithmetic operations. Multiplication is at its core
**shifting and adding**, just as you do it by hand in decimal – only with base 2,
where each "partial product" is either 0 or the shifted multiplicand:

```
      1101   (13)
    × 1011   (11)
    ──────
      1101   ← 1·1101, um 0 geschoben
     1101    ← 1·1101, um 1 geschoben
    0000     ← 0·1101, um 2 geschoben (entfällt)
   1101      ← 1·1101, um 3 geschoben
   ─────────
  10001111   (143 = 13·11)  ✓
```

**Division** works the other way round: repeated **shifting and subtracting** (long
division in base 2), position by position from the highest bit downward – an
iterative method that needs one step per result bit.

🔧 **Relevance to our core (M extension, [Chapter 8](08-m-extension.md)).** Here
the paths diverge in hardware:

| Operation | Method | Cost in our core |
|-----------|-----------|------------------------|
| **Multiplication** (`mul`) | fixed DSP multiplier (`MULT36X36`) | **1 cycle** |
| **Division** (`div`, `rem`) | iterative, bit by bit | **~32 cycles** |

Multiplication lands on a ready-made **DSP block** of the FPGA (see
[Chapter 2](02-fpga-grundlagen.md)) and is therefore done in one cycle. Division,
on the other hand, runs through a small state machine that shifts and
subtracts 32 times – hence the ~32 cycles. This is the classic trade-off: division is
rarer, so it may be slow and small instead of occupying expensive hardware.

## G2.13 Byte Order: Little-Endian

A 32-bit word has four bytes. When you place it into byte-addressed
memory, the question arises: does the **least significant** byte go to the lowest
address, or the most significant one? Two conventions:

- **Little-endian:** least significant byte (LSB) **first** (at the lowest
  address). Used by **RISC-V, x86, ARM** (usually).
- **Big-endian:** most significant byte first.

📐 **The word `0x12345678` in memory starting at address A:**

```
   Wort:  0x 12 34 56 78
             MSB      LSB

   Little-Endian (RISC-V, x86):       Big-Endian:
   Adresse A+0 : 78  ◄ LSB zuerst     Adresse A+0 : 12  ◄ MSB zuerst
   Adresse A+1 : 56                   Adresse A+1 : 34
   Adresse A+2 : 34                   Adresse A+2 : 56
   Adresse A+3 : 12                   Adresse A+3 : 78
```

💡 **Why "endian"?** The name alludes to Swift's *Gulliver's Travels*, where people
quarrel over which end to crack an egg – a convention with no "right"
or "wrong", but one that must be *consistent*. Our core is **little-endian**
throughout; the load/store path and `mem_wstrb` from
[Chapter 5](05-prozessor-grundlagen.md) arrange the bytes accordingly.

⚠️ **Network byte order.** The Internet is historically **big-endian**
("network byte order"). When our little-endian RISC-V sends a 16-bit port number
or an IP address over the network, the bytes must be **swapped** – this is exactly what
the functions `htons`/`htonl` do in the Ethernet part (see
[Chapter E4](E4-ethernet-tcpip.md) and [Chapter E5](E5-socket-programmierung.md)).
If you forget it, you send `0x5000` instead of `0x0050` (port 80) and wonder
why no connection is established.

## G2.14 Summary

- Numbers are **positional systems**: decimal (base 10), **binary** (base 2, the
  real hardware) and **hex** (base 16, a compact pair of glasses for binary – 1 hex digit =
  4 bits).
- Bits bundle into **nibble (4)**, **byte (8)** and our **word (32 bits =
  RV32)**; an `n`-bit value has 2ⁿ patterns.
- **Two's complement** gives the top bit a negative place value: one zero,
  sign readable from the MSB, and – the clincher – **subtraction = addition of the
  negative**, negated by "invert and +1".
- Addition is built from **half and full adders**; 32 of them make the
  **ripple-carry adder** – simple, but with a long critical path.
- **Carry** reports unsigned overflow, **overflow** the signed overflow; RV32 has
  *no* flags and checks in software when needed.
- **Shifting** multiplies/divides by powers of two – for signed only
  arithmetically (SRA). **Mul** costs 1 cycle in our core (DSP), **div** ~32 cycles
  (iterative).
- Our core is **little-endian** (LSB first) – a swap is needed for the network
  (big-endian).

That lays the arithmetic foundation beneath the ALU. How these operations look as
concrete **instructions** and how they are encoded is determined by the RISC-V architecture
– the topic of [Chapter 6](06-riscv-isa.md).

---

*Back to [Chapter 5 – How a Processor Works](05-prozessor-grundlagen.md)
· on to [Chapter 6 – The RISC-V Architecture in Detail](06-riscv-isa.md).*
