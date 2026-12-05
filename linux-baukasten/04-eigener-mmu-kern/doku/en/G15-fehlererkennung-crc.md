# G15 – Error Detection: Parity, Checksums and CRC

In [Chapter E1](E1-can-canopen.md) every CAN frame protects its data with a
**CRC-15**, in [Chapter K8](K8-code-sd-fat.md) SD commands carry a **CRC7** and
every data block read carries two **CRC bytes**, and in [Chapter E4](E4-ethernet-tcpip.md)
every Ethernet frame ends with a **CRC-32** (the FCS). The same motive everywhere:
a few check bits are appended to the payload so that the receiver can tell whether
something went wrong along the way. This foundations chapter explains *why* you need
that and *how* parity, simple checksums and the cyclic redundancy check
(CRC) work – with a small CRC example worked through step by step
and the shift register that generates the CRC in hardware.

## G15.1 Why Error Detection at All?

In hardware a bit is just a voltage level (see
[Chapter G2](G2-zahlensysteme.md)). On the way from sender to receiver this
level can be corrupted – a `1` becomes a `0` or vice versa. There are many
causes:

| Medium | Typical cause of error |
|--------|------------------------|
| **Wire / bus** (CAN, SPI) | crosstalk, ground offset, reflections, spikes |
| **Radio / wire over long distances** | electromagnetic interference, weak signal |
| **Memory** (RAM, flash, SD card) | cosmic radiation, aging, weak cells |
| **Connector / contact** | loose contact, corrosion |

💡 **Key idea.** A single bit says nothing about its own correctness –
a `0` looks the same whether it is "genuine" or flipped. That is why you send
**redundant** extra bits along, computed from the payload. If the
calculation no longer matches at the receiver, an error was involved.

An important distinction up front (details in G15.9):

- **Error *detection*** only says: "Something is wrong here." The receiver discards
  the message or requests it again. Parity, checksum and CRC belong here.
- **Error *correction*** can additionally *repair* the error, without asking back. That
  costs more redundancy (keyword ECC/Hamming, G15.9).

This chapter revolves almost entirely around **detection** – exactly what CAN, SD and
Ethernet do: defective frames are detected and thrown away, and the higher layer
takes care of the retransmission.

## G15.2 Parity – a Single Check Bit

The simplest safeguard is the **parity bit**. You append *one* additional bit to a group of
data bits and choose it so that the total number of ones
has a certain property:

- **Even parity:** the number of ones *including* the check bit is **even**.
- **Odd parity:** the number of ones including the check bit is **odd**.

📐 **Example – even parity for the byte `1011 0100`:**

```
   Datenbits:  1 0 1 1 0 1 0 0
   Anzahl Einsen im Datenteil: 4  (1+1+1+1) → schon gerade
   → Paritätsbit P = 0, damit die Summe gerade BLEIBT

   Gesendet (9 Bit):  1011 0100 | 0
                      └ Daten ─┘ └ P
```

Another case in which the check bit has to work:

```
   Datenbits:  1 0 1 1 0 1 0 1   (Anzahl Einsen = 5, ungerade)
   gerade Parität → P = 1   (macht die Summe 6 = gerade)
   ungerade Parität → P = 0  (lässt die Summe 5 = ungerade)
```

💡 **Computationally** the parity bit is simply the **XOR of all data bits**: XOR yields
`1` exactly when the number of ones is odd. For even parity,
`P = b₀ ⊕ b₁ ⊕ … ⊕ b₇`, for odd parity the same inverted. That is dirt cheap
in hardware – a tree of XOR gates (see [Chapter G3](G3-boolesche-logik.md)).

**Check at the receiver:** it counts the ones over data *and* check bit. With even
parity the sum must be even – if it is not, there was an error.

```
   Gesendet:    1011 0100 0   (gerade Parität, 4 Einsen → ok)
   Bit kippt:   1011 0110 0   (ein Bit von 0→1)
   Empfänger zählt 5 Einsen → UNGERADE → Fehler erkannt! ✓
```

⚠️ **The hard limit of parity.** Parity detects **any odd number** of
bit errors (1, 3, 5, …), but **no even number** (2, 4, …). If *two* bits flip,
the parity happens to be right again:

```
   Gesendet:    1011 0100 0   (4 Einsen, gerade)
   Zwei kippen: 1001 0110 0   (Bit3 1→0, Bit1 0→1) → immer noch 4 Einsen
   Empfänger: Parität ok → Fehler NICHT erkannt! ✗
```

Parity is thus a **1-bit error detection**. It is nevertheless useful and
widespread (classically on serial interfaces, UART, old RAM) because it costs almost
nothing. For burst errors on a bus it is not enough, though – that calls for
stronger methods.

## G15.3 Simple Checksum – More Bits, More Coverage

The next level is the **additive checksum**. The idea: you treat the
message as units (e.g. bytes), **add them all up** and send the
sum (often just its lower bits) along. The receiver adds again and compares.

📐 **Example – 8-bit checksum over four bytes:**

```
   Byte 0:  0x12
   Byte 1:  0x34
   Byte 2:  0x56
   Byte 3:  0x78
   ───────────────
   Summe : 0x114   →  unteres Byte = 0x14   (Übertrag 0x1 fällt weg)
   Gesendet:  12 34 56 78 | 14
                          └ Prüfsumme (8 Bit)
```

The receiver adds the four bytes again, takes the lower byte and compares with
the `0x14` sent along. One variant is the **complement checksum**: the sender
sends the two's complement of the sum, so that at the receiver sum + checksum = 0
must come out (this is how IP, TCP and UDP checksums work, for example, only 16 bits at a time).

A checksum covers considerably more than a single parity bit (8 instead of 1 check bit
in the example), but has a characteristic weakness:

⚠️ **Additive checksums are blind to order and to compensation.**
- If you swap two bytes, the sum stays the same – the error is **not**
  detected (`0x12 + 0x34` = `0x34 + 0x12`).
- If one bit flips in one direction and an equivalent bit in the other
  (`+1` here, `−1` there), the errors cancel in the sum.

Against exactly these typical transmission errors – **burst errors** (many flipped
bits directly in a row, e.g. an interference pulse) and shifted/compensating errors
– the CRC helps, the real star of this chapter.

## G15.4 CRC – the Idea of Polynomial Division

**CRC** stands for *cyclic redundancy check*. Instead of
*adding*, the CRC **divides** the message by a fixed number and takes the
**remainder** as the check value. The brilliant twist: you do not compute with ordinary numbers,
but **modulo 2, without carries** – and that is nothing other than plain XOR.

💡 **Key idea – the message is a polynomial.** Every bit sequence is read as a polynomial over
the field GF(2): bit `i` is the coefficient of `xⁱ`. So `1011` stands for
`x³ + x + 1`. The CRC divides this message polynomial by a fixed
**generator polynomial** `G(x)` and appends the **remainder** `R(x)` to the message. That
is the whole trick.

Why modulo 2 is so convenient: in GF(2), `1 + 1 = 0` (no carry). Addition and
subtraction are **both the same as XOR**. The whole "division" thus consists only
of comparisons and XOR operations – perfect for hardware made of gates.

The **generator polynomial** is the agreed divisor. Its most important properties:

- A generator of **degree `n`** produces an **`n`-bit CRC** (e.g. degree 15 → CRC-15).
- The highest and the least significant bit are `1` by construction.
- Good generator polynomials are chosen carefully (not invented!) so that they detect as many
  error patterns as possible – more on that in G15.8.

## G15.5 A Small CRC Example, Step by Step

Let us compute a complete CRC by hand – small enough to follow.

**Agreement:**
- Message `M = 1101` (4 bits, corresponds to `x³ + x² + 1`)
- Generator `G = 1011` (degree **3**, corresponds to `x³ + x + 1`) → **3-bit CRC**

**Step 1 – append zeros.** Because the CRC is 3 bits wide (degree 3), you append
**3 zeros** to the message. That corresponds to "multiply `M(x)` by `x³`", thus
creating room for the remainder:

```
   M mit 3 angehängten Nullen:   1101 000
```

**Step 2 – modulo-2 division (plain XOR).** We divide `1101000` by `1011`.
At each step: if there is a `1` at the far left, XOR with the generator; if there is a
`0`, XOR with `000` (i.e. do nothing). Then move on one position.

```
     1101000   ÷ 1011
     1011          ← Generator, oberstes Bit steht über der führenden 1
     ────
     0110000       XOR-Ergebnis (1101 ⊕ 1011 = 0110), nächste Stelle holen
      1011         ← führende 1 → wieder XOR mit Generator
      ────
      0011100      (0110 ⊕ 1011 = 1101 ... Stellen nachziehen)
       1011        ← führende 1 → XOR
       ────
       0001010
         1011      ← führende 1 → XOR
         ────
         0000001   ← Rest, nur noch 3 Bit „breit": Division fertig
```

Written down cleanly, line by line, the same division looks like this (each line is
the XOR of the previous one with the appropriately aligned generator):

```
   1101000        Dividend (Nachricht + 3 Nullen)
   1011·····      G ausgerichtet an Bit 6
   ───────
   0110000
    1011····      G ausgerichtet an Bit 5
    ──────
   0011100
     1011···      G ausgerichtet an Bit 4
     ─────
   0001010
      1011··      G ausgerichtet an Bit 3
      ────
   0000001        ← Rest R = 001   (Grad < 3 → Stopp)
```

**Step 3 – remainder = CRC.** The remainder is `R = 001`. Those are the three CRC check bits.

**Step 4 – form the frame.** You replace the appended zeros with the remainder:

```
   Gesendeter Frame:  1101 001
                      └ M ─┘└ R (CRC)
```

💡 **Why does this make sense?** By appending the remainder the complete frame becomes
**exactly divisible by `G`** (remainder 0). That is the heart of the method.

**Cross-check at the receiver.** It divides the *whole* received frame `1101001`
by the same generator `1011`. If remainder `000` comes out → all is well.

```
   1101001
   1011···
   ───────
   0110001
    1011··
    ─────
   0001011
      1011
      ────
   0000000   ← Rest 0  →  Frame fehlerfrei ✓
```

And if a bit flips? Say `1101001` becomes `1111001` (bit 4 flipped):

```
   1111001
   1011···
   ───────
   0100101
     1011·
     ────
   0001011 ... weiter ...
   → Rest ≠ 000  →  Fehler erkannt! ✓
```

🔧 **Rule of thumb.** *Sender:* append zeros, divide by `G`, append the remainder. *Receiver:*
divide everything by `G`, the remainder must be 0. Only XOR – no carries, no
multiplication.

## G15.6 CRC in Hardware: the Shift Register with XOR Feedback

You do **not** have to implement the division from G15.5 in hardware as a block. It runs
elegantly **bit-serially** in a feedback shift register – an **LFSR**
(*linear feedback shift register*). Each clock one message bit moves in, and at the
end the CRC bits sit in the flip-flops.

Principle (for our example polynomial `x³ + x + 1`, i.e. 3 flip-flops): the incoming
bit is combined with the top register bit via XOR. This feedback signal is fed back in at
exactly those positions where the generator polynomial has a `1`
(here: at `x` and `x⁰`).

📐 **CRC LFSR for `x³ + x + 1` (Galois form, message bit MSB-first):**

```mermaid
flowchart LR
    IN([data bit]) --> FB{{XOR}}
    FB -->|feedback| X0
    FB -->|feedback| X1
    MSB -->|top bit| FB
    X0["FF c0"] --> P0((XOR)) --> X1["FF c1"]
    X1 --> X2["FF c2 = MSB"]
    X2 --> MSB
    FB --> P0
    style FB fill:#fdd
    style X0 fill:#ddf
    style X1 fill:#ddf
    style X2 fill:#ddf
```

The same as a circuit diagram (the ⊕ sit where the polynomial has terms):

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 160" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f">CRC LFSR for x&#179; + x + 1 (Galois form, MSB first)</text>
  <polyline points="370,95 410,95 410,45 95,45 95,83" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <polyline points="192,45 192,83" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M95,83 L91,74 L99,74 Z" fill="#3a5a8c"/>
  <path d="M192,83 L188,74 L196,74 Z" fill="#3a5a8c"/>
  <text x="252" y="40" fill="#b23b3b" font-size="11">feedback = bit XOR c2 (MSB)</text>
  <line x1="20" y1="95" x2="82" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="20" y="88" fill="#10233f" font-size="11">Data (MSB)</text>
  <circle cx="95" cy="95" r="13" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="95" y="100" text-anchor="middle" fill="#10233f">+</text>
  <line x1="108" y1="95" x2="120" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <rect x="120" y="80" width="50" height="30" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="145" y="100" text-anchor="middle" fill="#10233f">c0</text>
  <line x1="170" y1="95" x2="179" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <circle cx="192" cy="95" r="13" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="192" y="100" text-anchor="middle" fill="#10233f">+</text>
  <line x1="205" y1="95" x2="220" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <rect x="220" y="80" width="50" height="30" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="245" y="100" text-anchor="middle" fill="#10233f">c1</text>
  <line x1="270" y1="95" x2="320" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <rect x="320" y="80" width="50" height="30" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="345" y="100" text-anchor="middle" fill="#10233f">c2</text>
  <g fill="#10233f" text-anchor="middle" font-size="11">
    <text x="145" y="130">Term x&#8304;</text>
    <text x="192" y="130">Term x&#185;</text>
    <text x="345" y="130">= MSB</text>
  </g>
</svg>

Per clock: `feedback = data bit XOR c2`; then shift all flip-flops by one and
feed `feedback` in at the tap positions. After the last data bit (plus the
appended zeros), `c0 c1 c2` contain exactly the CRC bits.

🔧 **This is exactly how our CAN transmitter does it.** In [`can_tx.v`](../../../src/cores/can_tx.v)
this feedback sits in a single function – here for the **15-bit CRC**:

```verilog
function [14:0] crcnext;
    input [14:0] c;        // current CRC state (15 flip-flops)
    input b;               // next frame bit
    reg x;
    begin
        x = b ^ c[14];                                   // feedback = bit XOR MSB
        crcnext = ({c[13:0], 1'b0}) ^ (x ? 15'h4599 : 15'h0000);
    end                    //  ^ shift              ^ feed in generator if x=1
endfunction
```

This is, line by line, the LFSR from above, just 15 bits wide: `c[14]` is the top
bit, `{c[13:0],1'b0}` shifts left by one, and `15'h4599` is the
generator polynomial (more on that in a moment). For every logic bit sent, `crcnext` is called once
– the CRC arises *on the side* while the frame is already going out.

## G15.7 Sender and Receiver – the Complete Check Procedure

This is how the sender and receiver sides mesh:

```mermaid
flowchart TD
    subgraph Sender
        A[payload M] --> B[append n zeros]
        B --> C[divide by G - LFSR]
        C --> D[remainder R = CRC]
        A --> E[send frame = M + R]
        D --> E
    end
    E -->|transmission, possibly bit errors| F
    subgraph Receiver
        F[receive frame] --> G[divide whole frame by G]
        G --> H{remainder == 0 ?}
        H -->|yes| I[accept: probably error-free]
        H -->|no| J[discard / request again]
    end
    style I fill:#dfd
    style J fill:#fdd
```

As a plain table:

| Side | Step | Operation |
|-------|---------|-----------|
| Sender | 1 | append `n` zeros to `M` (`n` = CRC width) |
| Sender | 2 | divide by `G` (LFSR), keep the remainder `R` |
| Sender | 3 | put frame `= M` + `R` on the bus |
| Receiver | 4 | divide the complete frame by `G` |
| Receiver | 5 | remainder `== 0`? → ok, otherwise error → discard |

💡 **Two readings of the same check.** The receiver can (a) compute over the *whole* message
including the CRC and check for remainder 0 (as above), or (b) **recompute** the CRC over the
payload **itself** and compare it with the received CRC. Both are
equivalent. Our CAN core uses variant (b): `can_rx.v` computes the CRC-15 while
receiving and compares it with the CRC field in the frame (`RX_STAT: CRC ok?` in the
register table from [E1](E1-can-canopen.md)).

⚠️ **CRC is no protection against tampering.** The CRC detects *random* errors very
well, but is **not a cryptographic** safeguard. Whoever changes the data deliberately
can simply compute the matching CRC as well. Against attackers you need signatures/MACs
– a completely different topic.

## G15.8 Why CRC? Burst Errors and Project Practice

What makes the CRC so popular for buses and networks? It is **strong against exactly the
errors that occur in reality**, and cheap in hardware at that. A well-chosen
generator polynomial of degree `n` guarantees, among other things:

- **all 1-bit errors** are detected,
- **all odd** numbers of bit errors (if `G` contains the factor `x+1`),
- **all 2-bit errors** within a very large range,
- **every burst error** (contiguous block of interference) of length **≤ `n`** – 100 %.
  Longer bursts escape it only with tiny probability (roughly `2⁻ⁿ`).

This **burst-error strength** is the point: interference on wires and radio
usually hits *several neighboring* bits at once (a voltage pulse lasts a while, after all).
The CRC reliably catches exactly such bursts – while simple parity already goes blind with two
errors (G15.2) and an additive checksum lets compensating
errors slip through (G15.3).

**In our project** CRC appears in three prominent places – each time with an
appropriately sized polynomial:

| Use | CRC width | Generator polynomial | Reference |
|---------|-----------:|------------------|---------|
| **CAN frame** | 15 bits | `0x4599` = `x¹⁵+x¹⁴+x¹⁰+x⁸+x⁷+x⁴+x³+1` | [E1](E1-can-canopen.md), `can_tx.v` |
| **SD command** (SPI) | 7 bits | CRC7, `x⁷+x³+1` | [K8](K8-code-sd-fat.md) |
| **SD data block** | 16 bits | CRC-CCITT, `x¹⁶+x¹²+x⁵+1` | [K8](K8-code-sd-fat.md) |
| **Ethernet FCS** | 32 bits | CRC-32, `0x04C11DB7` | [E4](E4-ethernet-tcpip.md) |

A few project details:

- 🔧 **CAN (CRC-15).** The value `0x4599` from `can_tx.v` is exactly the standardized
  CAN CRC-15 polynomial. 15 check bits protect a short frame (max. 8 data bytes) very
  well; every burst error up to 15 bits is guaranteed to be seen. See `crcnext` in
  G15.6.
- 🔧 **SD card (CRC7 + CRC16).** In SPI mode only the reset command **CMD0**
  and the voltage check **CMD8** need a valid **CRC7** – hence the hard-coded
  bytes `0x95` (CMD0) and `0x87` (CMD8) in [K8](K8-code-sd-fat.md); after that command CRC checking
  is off and `0xFF` suffices as a dummy. Every **512-byte block** read, on the other hand,
  always carries **2 CRC bytes** (CRC16) at the end – our driver reads them, but does not necessarily
  check them in SPI mode and discards them.
- 🔧 **Ethernet (CRC-32).** Every frame ends with the 4-byte **FCS**, a CRC-32 over
  the entire frame (see the frame layout in [E4](E4-ethernet-tcpip.md)). The
  network card discards defective frames based on the FCS before they even reach the
  software. 32 check bits for up to 1500 payload bytes – plenty of reserve against
  long bursts.

💡 **The width matches the message length.** Short commands → 7 bits, short frames →
15 bits, long packets → 32 bits. More CRC bits cost a little bandwidth, but increase the
detection reliability. The standards choose deliberately – none of this is arbitrary.

## G15.9 Detecting Is Not Correcting: ECC and Hamming (Outlook)

All the methods so far only **detect**. The receiver then knows: "broken" – and
requests again (easy for a bus/network) or discards. Sometimes, however,
requesting again is not possible: in **DRAM** (see [Chapter G6](G6-speicher-technologien.md),
[Chapter 13](13-sdram.md)) or in flash there is no "sender" you could ask
– the flipped bit *is* the only copy. Here you want to **correct**.

**ECC** (*error-correcting code*) appends so many cleverly distributed check bits that the
receiver notices not only *that* a bit is wrong, but also *which* one – and
flips it back. The classic is the **Hamming code**:

```
   Hamming(7,4): 4 Datenbits + 3 Paritätsbits = 7 Bit
   Jedes Paritätsbit sichert eine bestimmte ÜBERLAPPENDE Gruppe von Bits ab.
   Die 3 Prüfergebnisse bilden zusammen das "Syndrom":
     Syndrom 000 → kein Fehler
     Syndrom ≠ 0 → zeigt als Binärzahl die NUMMER des gekippten Bits
                   → dieses eine Bit zurückkippen = korrigiert ✓
```

A typical enhancement is **SECDED** (*single error correct, double error detect*):
corrects 1 bit, detects 2 bits – exactly what ECC RAM in servers does.

| Method | 1-bit error | 2-bit error | Burst error | Can correct? |
|-----------|:------------:|:------------:|:------------:|:-----------------:|
| **Parity** | detects | — | — | no |
| **Checksum** | detects (mostly) | partly | partly | no |
| **CRC-`n`** | detects | detects | ≤ `n` guaranteed | no |
| **Hamming(7,4)** | **corrects** | — | — | yes (1 bit) |
| **SECDED** | **corrects** | detects | — | yes (1 bit) |

⚠️ **There is no free lunch.** Correction costs more redundancy and more computation than
pure detection. Hence the division of labor in practice: **CRC** on buses/networks
(cheap, detects a lot, resending is easy) and **ECC** where you cannot request
again (memory). Our project uses CRC across the board (CAN, SD, Ethernet);
ECC would be the next step for robust memory – an outlook, not a chapter of its own.

## G15.10 Summary

- Bits can flip on **wire, radio and in memory**. Against these errors you append
  **redundant check bits** computed from the payload.
- **Parity** (one XOR bit) detects any *odd* number of bit errors, but **no
  even ones** – so practically a 1-bit safeguard. Cheap, but weak.
- The **additive checksum** covers more, but is blind to swapped and
  **compensating** errors.
- **CRC** reads the message as a polynomial and takes the **remainder of the modulo-2 division**
  (plain XOR) by a fixed **generator polynomial** as the check value. Worked through:
  `M=1101`, `G=1011` → CRC `001`, frame `1101001`; the receiver divides by `G` again
  and expects remainder 0.
- In hardware that is an **LFSR** (shift register with XOR feedback) – in the project
  the function `crcnext` in `can_tx.v`.
- CRC is strong against **burst errors** (≤ polynomial degree guaranteed) and therefore the
  standard for buses/networks: **CAN CRC-15** (`0x4599`), **SD CRC7/CRC16**, **Ethernet
  CRC-32** (FCS).
- **Detection ≠ correction:** CRC/parity only say "broken"; **ECC/Hamming** repair
  single bits – needed in memory, where you cannot request again.

---

*This foundations chapter deepens the CRC from [E1 – CAN & CANopen](E1-can-canopen.md),
[K8 – SD Card & FAT](K8-code-sd-fat.md) and [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md).*
