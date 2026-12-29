# KT27 – Number Systems and Bit Tricks

This appendix is the small foundation under everything: binary, hexadecimal, two's complement and
the bit operations that come up constantly in hardware and driver. Whoever is solid here reads
`npu_pack4`, the requantization shifts and the Verilog listings effortlessly.

## KT27.1 – Binary, decimal, hexadecimal

The same number, three notations:

```
dezimal 173  =  binär 1010_1101  =  hex 0xAD
                       │ │  │ │        └ jede Hex-Ziffer = 4 Bit (ein "Nibble")
                       128+32+8+4+1 = 173
```

**Hex is binary in compact form:** one hex digit holds exactly 4 bits, two hex digits a byte.
That is why you write registers and masks in hex (`0x0200E000`, `0x2u`) – it mirrors the bits
directly.

## KT27.2 – Two's complement (negative numbers)

Negative integers: top bit = sign, `−x = (~x)+1`.

```
 8-Bit:   5 = 0000_0101
         −5 = 1111_1011 = 0xFB     (kippen: 1111_1010, +1: 1111_1011)
Wertebereich INT8: −128 … +127  (nicht symmetrisch: eine Null, ein −128 extra)
```

The clever part: addition works **identically** for positive and negative numbers, with no
special handling – `5 + (−5) = 0000_0101 + 1111_1011 = 1_0000_0000`, the carry bit falls
away, leaving 0. That is why hardware uses two's complement throughout.

## KT27.3 – The bit operations

```
a & b   UND       (Maskieren: welche Bits behalten)
a | b   ODER      (Bits setzen)
a ^ b   XOR       (Bits kippen; a^a = 0)
~a      NICHT     (alle Bits kippen)
a << n  links     (×2ⁿ)
a >> n  rechts    (÷2ⁿ; arithmetisch bei signed = Vorzeichen auffüllen)
```

**Masking** pulls out parts: `(x >> 8) & 0xFF` = the second byte of `x`. **Setting**:
`x | (1<<3)` sets bit 3. **Testing**: `x & (1<<1)` is ≠0 if bit 1 is set – exactly what
the NPU poll `STATUS & 0x2u` does (bit 1 = done).

## KT27.4 – `npu_pack4` decoded

Now the packing of four INT8 into a 32-bit word reads itself:

```c
uint32_t w = ((uint32_t)(uint8_t)p[0])        // Lane 0 → Bits [7:0]
           | ((uint32_t)(uint8_t)p[1] << 8)   // Lane 1 → Bits [15:8]
           | ((uint32_t)(uint8_t)p[2] << 16)  // Lane 2 → Bits [23:16]
           | ((uint32_t)(uint8_t)p[3] << 24); // Lane 3 → Bits [31:24]
```

Each byte is **shifted** to its position (`<<`) and joined together with **OR** (`|`).
The `(uint8_t)` before the up-cast prevents sign extension (`−5` should become
`0xFB`, not `0xFFFFFFFB`). The hardware expects exactly this order
(`a_data[i*8 +: 8]`, [T4](T4-npu-hardware.md)) – a byte-order mistake here makes every
dot product wrong ([KT16](KT16-fehlersuche-bitgenau.md)).

## KT27.5 – Shifts in requantization

The requantization chain ([T2](T2-tflite-int8-quantisierung.md)) is full of shifts:

- `acc << left_shift` – multiply by `2^left` (when `M ≥ 1`).
- `(ab + nudge) >> 31` – take the upper 32 bits of a 63-bit product.
- `srdhm >> right_shift` – rounded division by `2^right`.

All three are pure bit shifts – in hardware a few wires, no arithmetic unit. That is
the deeper reason why fixed-point ([KT5](KT5-festkomma-arithmetik.md)) is so cheap: dividing
and multiplying by a power of two are shifting, not computing.

## KT27.6 – Useful bit tricks

```
x & (x-1)        löscht das niederwertigste gesetzte Bit
x & -x           isoliert das niederwertigste gesetzte Bit
(x >> k) & 1     Bit k abfragen
x | (1<<k)       Bit k setzen;   x & ~(1<<k) löschen;   x ^ (1<<k) kippen
x & 0xFF         unterstes Byte;  (x>>24)&0xFF oberstes
```

Such tricks make driver and hardware code short – and in Verilog they are often directly wires.

> 🦣 **The lesson of this appendix.** Hex is binary in compact form, two's complement makes
> signed addition automatic, and `&|^~<<>>` are the basic vocabulary of driver and
> hardware. With this, `npu_pack4` and the requantization shifts are no longer a riddle, but plain
> bit-shuffling – cheap in software, almost free in logic.
