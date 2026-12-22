# KT27 – Zahlensysteme und Bit-Tricks

Dieser Anhang ist das kleine Fundament unter allem: Binär, Hexadezimal, Zweierkomplement und
die Bit-Operationen, die in Hardware und Treiber ständig vorkommen. Wer hier sicher ist, liest
`npu_pack4`, die Requant-Shifts und die Verilog-Listings mühelos.

## KT27.1 – Binär, Dezimal, Hexadezimal

Dieselbe Zahl, drei Schreibweisen:

```
dezimal 173  =  binär 1010_1101  =  hex 0xAD
                       │ │  │ │        └ jede Hex-Ziffer = 4 Bit (ein "Nibble")
                       128+32+8+4+1 = 173
```

**Hex ist Binär in kompakt:** Eine Hex-Ziffer fasst genau 4 Bit, zwei Hex-Ziffern ein Byte.
Darum schreibt man Register und Masken in Hex (`0x0200E000`, `0x2u`) – es spiegelt die Bits
direkt wider.

## KT27.2 – Zweierkomplement (negative Zahlen)

Negative Ganzzahlen: oberstes Bit = Vorzeichen, `−x = (~x)+1`.

```
 8-Bit:   5 = 0000_0101
         −5 = 1111_1011 = 0xFB     (kippen: 1111_1010, +1: 1111_1011)
Wertebereich INT8: −128 … +127  (nicht symmetrisch: eine Null, ein −128 extra)
```

Der Clou: Addition funktioniert für positive und negative Zahlen **identisch**, ohne
Sonderbehandlung – `5 + (−5) = 0000_0101 + 1111_1011 = 1_0000_0000`, das Übertragsbit fällt
weg, es bleibt 0. Darum nutzt Hardware durchweg Zweierkomplement.

## KT27.3 – Die Bit-Operationen

```
a & b   UND       (Maskieren: welche Bits behalten)
a | b   ODER      (Bits setzen)
a ^ b   XOR       (Bits kippen; a^a = 0)
~a      NICHT     (alle Bits kippen)
a << n  links     (×2ⁿ)
a >> n  rechts    (÷2ⁿ; arithmetisch bei signed = Vorzeichen auffüllen)
```

**Maskieren** holt Teile heraus: `(x >> 8) & 0xFF` = das zweite Byte von `x`. **Setzen**:
`x | (1<<3)` setzt Bit 3. **Testen**: `x & (1<<1)` ist ≠0, wenn Bit 1 gesetzt – genau das macht
der NPU-Poll `STATUS & 0x2u` (Bit 1 = done).

## KT27.4 – `npu_pack4` entschlüsselt

Jetzt liest sich das Packen von vier INT8 in ein 32-Bit-Wort von selbst:

```c
uint32_t w = ((uint32_t)(uint8_t)p[0])        // Lane 0 → Bits [7:0]
           | ((uint32_t)(uint8_t)p[1] << 8)   // Lane 1 → Bits [15:8]
           | ((uint32_t)(uint8_t)p[2] << 16)  // Lane 2 → Bits [23:16]
           | ((uint32_t)(uint8_t)p[3] << 24); // Lane 3 → Bits [31:24]
```

Jedes Byte wird an seine Position **geschoben** (`<<`) und per **ODER** (`|`)
zusammengefügt. Das `(uint8_t)` vor dem Hochcasten verhindert Vorzeichenerweiterung (`−5` soll
`0xFB` werden, nicht `0xFFFFFFFB`). Genau diese Reihenfolge erwartet die Hardware
(`a_data[i*8 +: 8]`, [T4](T4-npu-hardware.md)) – ein Byte-Order-Fehler hier macht jedes
Punktprodukt falsch ([KT16](KT16-fehlersuche-bitgenau.md)).

## KT27.5 – Shifts in der Requantisierung

Die Requant-Kette ([T2](T2-tflite-int8-quantisierung.md)) ist voller Shifts:

- `acc << left_shift` – multiplizieren mit `2^left` (bei `M ≥ 1`).
- `(ab + nudge) >> 31` – die oberen 32 Bit eines 63-Bit-Produkts nehmen.
- `srdhm >> right_shift` – gerundete Division durch `2^right`.

Alle drei sind reine Bit-Verschiebungen – in Hardware ein paar Drähte, kein Rechenwerk. Das ist
der tiefere Grund, warum Festkomma ([KT5](KT5-festkomma-arithmetik.md)) so billig ist: Teilen
und Mal-Zweierpotenz sind Schieben, nicht Rechnen.

## KT27.6 – Nützliche Bit-Tricks

```
x & (x-1)        löscht das niederwertigste gesetzte Bit
x & -x           isoliert das niederwertigste gesetzte Bit
(x >> k) & 1     Bit k abfragen
x | (1<<k)       Bit k setzen;   x & ~(1<<k) löschen;   x ^ (1<<k) kippen
x & 0xFF         unterstes Byte;  (x>>24)&0xFF oberstes
```

Solche Tricks machen Treiber- und Hardware-Code kurz – und sind in Verilog oft direkt Drähte.

> 🦣 **Die Lehre dieses Anhangs.** Hex ist Binär in kompakt, Zweierkomplement macht
> Vorzeichen-Addition automatisch, und `&|^~<<>>` sind das Grundvokabular von Treiber und
> Hardware. `npu_pack4` und die Requant-Shifts sind damit kein Rätsel mehr, sondern offenkundige
> Bit-Schieberei – billig in Software, fast geschenkt in Logik.
