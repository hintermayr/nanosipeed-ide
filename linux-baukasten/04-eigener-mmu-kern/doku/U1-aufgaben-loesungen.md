# U1 – Aufgaben mit Lösungsbeispielen

Dieses Abschlusskapitel bündelt das ganze Buch zu **Übungsaufgaben mit
durchgerechneten Musterlösungen**. Es ist zum *Prüfen* gedacht: Decke die Lösung
ab, rechne selbst, vergleiche. Die Aufgaben sind grob nach Buchteilen gruppiert und
innerhalb jeder Gruppe von **leicht → mittel → anspruchsvoll** sortiert. Jede Lösung
zeigt den **Rechenweg oder die Begründung**, nicht nur das Ergebnis – genau wie im
Rest des Buches.

> **So liest man dieses Kapitel.** Nimm dir Papier. Lies nur den **Aufgabe**-Block,
> rechne, und klappe erst dann den **Lösung**-Block darunter auf. Die 💡-Hinweise
> verweisen auf das Kapitel, in dem der Stoff steht.

---

## U1.1 – Zahlensysteme umrechnen *(leicht)*

**Aufgabe.** Rechne um – jeweils in beide anderen Systeme:
1. `0b1011_0101` → dezimal und hexadezimal
2. `181` (dezimal) → binär
3. `0x2F` → dezimal und binär

**Lösung.**

*(1) Binär → Dezimal:* Stellenwerte der gesetzten Bits aufaddieren (siehe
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

*Binär → Hex:* in Vierergruppen zerlegen: `1011 | 0101` → `B | 5` = **`0xB5`**.

*(2) Dezimal → Binär:* fortgesetzt durch 2 teilen, Reste von unten nach oben lesen:

```
   181 : 2 = 90 R 1   ▲
    90 : 2 = 45 R 0   │  lesen von unten:
    45 : 2 = 22 R 1   │  1011 0101
    22 : 2 = 11 R 0   │
    11 : 2 =  5 R 1   │
     5 : 2 =  2 R 1   │
     2 : 2 =  1 R 0   │
     1 : 2 =  0 R 1   │
```

→ `0b1011_0101` (Probe: identisch zu Aufgabe 1 ✓).

*(3)* `0x2F`: Hex-Ziffern einzeln in Nibbles: `2`→`0010`, `F`→`1111` → `0b0010_1111`.
Dezimal: `2·16 + 15 = 47`.

| Wert | binär | dezimal | hex |
|------|-------|--------:|-----|
| a | `1011 0101` | 181 | `0xB5` |
| b | `1011 0101` | 181 | `0xB5` |
| c | `0010 1111` | 47 | `0x2F` |

---

## U1.2 – Zweierkomplement: −5 als 8-Bit-Wert *(leicht)*

**Aufgabe.** Stelle `−5` als 8-Bit-Zweierkomplement dar (Rezept: invertieren, +1).
Gib das Ergebnis in Hex an und beweise durch Rückrechnung, dass es wirklich `−5` ist.

**Lösung.**

```
   +5         :  0000 0101
   invertieren:  1111 1010    (jedes Bit kippen = Einerkomplement)
   +1         :  1111 1011    = −5   →  0xFB
```

**Probe** über die Stellenwerte – im Zweierkomplement hat das oberste Bit den
Stellenwert **−128** (siehe [G2.6](G2-zahlensysteme.md)):

```
   1111 1011
   └ −128 +64 +32 +16 +8 +0 +2 +1
     = −128 + 123 = −5   ✓
```

💡 **Zur Kontrolle das Muster für −1:** invertieren von `0000 0001` → `1111 1110`,
+1 → `1111 1111` = `0xFF`. Im Zweierkomplement ist **−1 immer „alle Bits 1"**,
unabhängig von der Wortbreite.

---

## U1.3 – 8-Bit-Addition mit Carry- und Overflow-Erkennung *(mittel)*

**Aufgabe.** Addiere in 8 Bit und gib jeweils **Carry-out** (unsigned-Überlauf)
und **Overflow** (signed-Überlauf) an. Deute das Ergebnis einmal unsigned und einmal
signed:
1. `100 + 50`
2. `200 + 100`

**Lösung.** Merksatz ([G2.10](G2-zahlensysteme.md)): **Carry** meldet den Überlauf
der *unsigned*-Deutung (Übertrag fällt aus Bit 7 heraus); **Overflow** meldet den
*signed*-Überlauf und entsteht genau dann, wenn der Übertrag **in** das oberste Bit
und der Übertrag **aus** dem obersten Bit *verschieden* sind.

*(1) 100 + 50:*

```
   100 = 0110 0100
    50 = 0011 0010
       + ─────────
         1001 0110   = 0x96
```

- Carry-out = **0** (kein Übertrag aus Bit 7). Unsigned: `100+50 = 150`, passt in
  0…255 → **korrekt**, kein Carry.
- Overflow: Übertrag **in** Bit 7 = 1 (aus Bit 6: `1+0+Übertrag`), Übertrag **aus**
  Bit 7 = 0 → **verschieden → Overflow = 1**. Signed: beide Summanden positiv
  (MSB 0), Ergebnis `1001 0110` hat MSB 1 = **−106** → sichtbar falsch (`+100+50`
  kann nie negativ sein).

*(2) 200 + 100:*

```
   200 = 1100 1000
   100 = 0110 0100
       + ─────────
       1 0010 1100   = Carry 1, Byte 0x2C
```

- Carry-out = **1**. Unsigned: `200+100 = 300`, passt **nicht** in 0…255; das Byte
  zeigt `0x2C = 44 = 300 − 256` → **unsigned-Überlauf**.
- Overflow: signed gelesen ist `200 = −56` und `100 = +100`; Summe `44` liegt im
  Bereich −128…+127 → **kein** signed-Overflow (Übertrag in und aus Bit 7 sind beide 1,
  also *gleich*).

| Rechnung | Byte-Ergebnis | Carry | Overflow | unsigned | signed |
|----------|---------------|:-----:|:--------:|----------|--------|
| 100 + 50 | `1001 0110` | 0 | **1** | 150 ✓ | −106 ✗ |
| 200 + 100 | `0010 1100` | **1** | 0 | 44 ✗ (=300−256) | 44 ✓ |

💡 Dieselbe Addition kann das eine melden und das andere nicht – darum trennt
RV32 die Fälle und hat *gar keine* Flags, sondern prüft bei Bedarf in Software.

---

## U1.4 – De Morgan anwenden *(leicht)*

**Aufgabe.** Forme nach De Morgan um und vereinfache die C-Bedingung so, dass **kein
äußeres `!`** mehr steht:

```c
if ( !(x > 0 && y < 10) ) { ... }
```

**Lösung.** De Morgan ([G3](G3-boolesche-logik.md)):
`¬(A ∧ B) = ¬A ∨ ¬B` und `¬(A ∨ B) = ¬A ∧ ¬B`. Das `!` wird nach innen gezogen,
dabei **kippt** `∧ ↔ ∨` und **jede Teilaussage wird negiert**:

```
   ¬( (x>0) ∧ (y<10) )
 = ¬(x>0) ∨ ¬(y<10)
 = (x<=0) ∨ (y>=10)
```

Die negierten Vergleiche: `¬(x>0)` ist `x<=0`, `¬(y<10)` ist `y>=10`. Also:

```c
if ( x <= 0 || y >= 10 ) { ... }
```

💡 **Gegenprobe mit einer Ecke:** `x=5, y=20`. Original: `!(wahr && falsch)=!(falsch)=wahr`.
Umgeformt: `(5<=0) || (20>=10) = falsch || wahr = wahr` ✓. Beide liefern dasselbe –
das muss für *alle* Kombinationen gelten, sonst war die Umformung falsch.

---

## U1.5 – Eine Wahrheitstabelle minimieren *(mittel)*

**Aufgabe.** Gegeben die Funktion `F(A,B,C)`, die genau dann `1` ist, wenn
**mindestens zwei** der drei Eingänge `1` sind (die *Mehrheitsfunktion*). Stelle die
Wahrheitstabelle auf und minimiere `F` zu einem möglichst kurzen Booleschen Ausdruck.

**Lösung.** Wahrheitstabelle (`1`, sobald ≥ 2 Einsen):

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

Die vier Einsen als Minterme: `F = A'BC + AB'C + ABC' + ABC`.

Minimierung durch **Zusammenfassen benachbarter Terme** (jeweils fällt eine Variable
weg, weil sie in `0`- und `1`-Form vorkommt):

```
   ABC' + ABC = AB         (C fällt weg)
   AB'C + ABC = AC         (B fällt weg)
   A'BC + ABC = BC         (A fällt weg)
```

`ABC` darf man mehrfach verwenden (idempotent: `X + X = X`). Ergebnis:

```
   F = AB + AC + BC
```

💡 Das ist die bekannte **Mehrheits- (Carry-)Logik**: Genau das `Cout` des
Volladdierers aus [G2.8](G2-zahlensysteme.md) ist `Cout = AB + Cin·A + Cin·B` –
dieselbe Struktur. Von 4 Termen mit je 3 Variablen auf 3 Terme mit je 2 Variablen –
weniger Gatter, kürzerer Pfad.

---

## U1.6 – NAND-only-Umbau *(mittel)*

**Aufgabe.** NAND ist ein **universelles Gatter**: Aus NAND allein lässt sich jede
Logik bauen. Zeige, wie man **NOT, AND und OR** nur mit NAND-Gattern realisiert.

**Lösung.** Ausgangspunkt: `A NAND B = ¬(A ∧ B)`.

**NOT** – beide Eingänge zusammenlegen:

```
   NOT A = A NAND A = ¬(A ∧ A) = ¬A        (1 Gatter)
```

**AND** – NAND negiert bereits; also das Ergebnis noch einmal negieren:

```
   A AND B = ¬(A NAND B) = (A NAND B) NAND (A NAND B)   (2 Gatter)
```

**OR** – über De Morgan: `A ∨ B = ¬(¬A ∧ ¬B)`. Die beiden `¬` sind je ein NAND,
das äußere `¬(… ∧ …)` ist das NAND selbst:

```
   A OR B = (A NAND A) NAND (B NAND B)                  (3 Gatter)
            └─ ¬A ─┘        └─ ¬B ─┘
          = ¬(¬A ∧ ¬B) = A ∨ B
```

📐 **OR aus drei NANDs:**

```
   A ─┬─[NAND]── ¬A ─┐
      └──┘            ├─[NAND]── A OR B
   B ─┬─[NAND]── ¬B ─┘
      └──┘
```

💡 Genau deshalb kann ein FPGA mit nur einem einzigen Zelltyp (der LUT, siehe
[Kapitel 2](02-fpga-grundlagen.md)) *jede* Funktion bilden – Universalität auf
Gatterebene. Zur Booleschen Algebra dahinter: [G3](G3-boolesche-logik.md).

---

## U1.7 – Ein kleines FSM entwerfen *(mittel)*

**Aufgabe.** Entwirf einen **Moore-Automaten**, der auf einem seriellen Eingang `x`
(ein Bit pro Takt) die Bitfolge **`101`** erkennt und im Treffer-Takt `y=1` ausgibt.
Überlappungen zählen (`10101` enthält zwei Treffer). Gib die **Zustandstabelle** und
ein Zustandsdiagramm an.

**Lösung.** Vier Zustände, benannt nach dem bisher passenden Präfix:

| Zustand | Bedeutung (gesehen) | x=0 → | x=1 → | Ausgang y |
|---------|---------------------|-------|-------|:---------:|
| **S0** | nichts / Reset | S0 | S1 | 0 |
| **S1** | `…1` | S2 | S1 | 0 |
| **S2** | `…10` | S0 | **S3** | 0 |
| **S3** | `…101` (Treffer!) | S2 | S1 | **1** |

Begründung der kniffligen Kanten:
- In **S1** bei erneutem `1`: das alte `1` ist verbraucht, das neue `1` ist jetzt
  das Präfix → bleibe in S1.
- In **S3** (gerade `101` erkannt) zählt die **Überlappung**: das letzte `1` kann der
  Anfang des nächsten `101` sein. Bei `1` → S1, bei `0` → S2 (`…10`).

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

💡 **Durchlauf `1 0 1 0 1`:** S0→S1→S2→**S3 (y=1)**→S2→**S3 (y=1)**. Zwei Treffer,
überlappend – wie gefordert. Zur Theorie der Zustandsautomaten und ihrer Umsetzung in
Flipflops: [G4](G4-flipflops-fsm.md). Unser SDRAM-Controller und der UART sind
genau solche FSMs ([Kapitel 13](13-sdram.md), [K11](K11-code-uart.md)).

---

## U1.8 – Setup-Zeit und fmax aus Gatterlaufzeiten *(anspruchsvoll)*

**Aufgabe.** Ein Register-zu-Register-Pfad hat folgende Zeiten:

| Größe | Symbol | Wert |
|-------|--------|------|
| Clock-to-Q des Quell-Flipflops | t_cq | 0,5 ns |
| kombinatorische Logik (4 Gatter à 1,2 ns) | t_logic | 4,8 ns |
| Verdrahtung (Routing) | t_route | 0,8 ns |
| Setup-Zeit des Ziel-Flipflops | t_su | 0,3 ns |

Berechne die **minimale Taktperiode** und die **maximale Taktfrequenz** `fmax`.
Wie viel Luft (Slack) bleibt bei unseren **27 MHz**?

**Lösung.** Damit die Daten am Ziel-FF **rechtzeitig vor** der nächsten Taktflanke
stabil anliegen, muss die Taktperiode alle Verzögerungen entlang des Pfades fassen
(siehe [G5](G5-pipelining-timing.md)):

```
   T_min = t_cq + t_logic + t_route + t_su
         = 0,5 + 4,8 + 0,8 + 0,3   ns
         = 6,4 ns
```

Daraus die maximale Frequenz:

```
   fmax = 1 / T_min = 1 / 6,4 ns = 156,25 MHz
```

Bei **27 MHz** ist die Taktperiode `1 / 27 MHz = 37,0 ns`. Benötigt werden nur
6,4 ns, also bleibt ein **Slack** von `37,0 − 6,4 = 30,6 ns` – sehr komfortabel.

⚠️ **Falle.** Das längste solche Pfad-Paar im ganzen Design bestimmt `fmax` – der
**kritische Pfad**. Kämen 20 statt 4 Gatter in Reihe (`t_logic = 24 ns`), wäre
`T_min = 25,6 ns` → `fmax ≈ 39 MHz`; 27 MHz ginge noch, 50 MHz nicht mehr. Deshalb
mag die Hardware kurze Logikketten (vgl. den langen Ripple-Carry-Pfad in
[G2.9](G2-zahlensysteme.md)).

---

## U1.9 – Einen `addi`-Befehl von Hand kodieren *(mittel)*

**Aufgabe.** Kodiere `addi x5, x6, 10` zum 32-Bit-Maschinenwort (Hex). Nutze das
I-Format aus [Kapitel 6](06-riscv-isa.md).

**Lösung.** Felder sammeln:
- `opcode` (OP-IMM) = `0010011`
- `funct3` (ADDI) = `000`
- `rd = x5` = `00101`
- `rs1 = x6` = `00110`
- `imm = 10` = 12-Bit-Konstante `0000 0000 1010`

I-Format-Layout: `imm[11:0] | rs1 | funct3 | rd | opcode`

```
   imm[11:0]      rs1    f3   rd     opcode
   000000001010   00110  000  00101  0010011
```

Zusammengeschoben zu 32 Bit und in Nibbles gruppiert:

```
   0000 0000 1010 0011 0000 0010 1001 0011
     0    0    A    3    0    2    9    3
```

→ **`0x00A30293`**

💡 **Gegenprobe-Technik:** Beim Dekodieren liefert `ir[11:7]` das `rd`. Aus `0x00A30293`
ist `ir[11:7] = 00101 = x5` ✓ und `ir[19:15] = 00110 = x6` ✓. Das Zerlegen per
Bit-Auswahl ist genau das *Decode* unseres Kerns ([K1](K1-code-rv32i.md)).

---

## U1.10 – Einen `lw`-Befehl kodieren *(mittel)*

**Aufgabe.** Kodiere `lw x15, 8(x2)` (lade ein Wort von Adresse `x2 + 8` nach `x15`).
`lw` ist ebenfalls I-Format, aber mit `opcode = 0000011` und `funct3 = 010`.

**Lösung.**
- `opcode` (LOAD) = `0000011`
- `funct3` (LW) = `010`
- `rd = x15` = `01111`
- `rs1 = x2` = `00010`
- `imm = 8` = `0000 0000 1000`

```
   imm[11:0]      rs1    f3   rd     opcode
   000000001000   00010  010  01111  0000011
```

In Nibbles:

```
   0000 0000 1000 0001 0010 0111 1000 0011
     0    0    8    1    2    7    8    3
```

→ **`0x00812783`**

💡 Beim Store (`sw`, S-Format) ist der Immediate auf zwei Felder *aufgeteilt*
(`imm[11:5]` und `imm[4:0]`), weil die Registerfelder `rs1`/`rs2` an fester Stelle
bleiben sollen – siehe das Formatbild in [6.4](06-riscv-isa.md).

---

## U1.11 – Einen `beq`-Sprung kodieren *(anspruchsvoll)*

**Aufgabe.** Kodiere `beq a0, a1, 16` – ein bedingter Sprung um **+16 Byte** vorwärts,
falls `a0 == a1`. Das B-Format verteilt den Immediate besonders trickreich.

**Lösung.** `a0 = x10 = 01010`, `a1 = x11 = 01011`, `opcode (BRANCH) = 1100011`,
`funct3 (BEQ) = 000`. Der Sprung-Offset ist immer **gerade** (Bit 0 implizit 0); der
Immediate kodiert `imm[12:1]`.

`16` = `0b1_0000`, also `imm[4] = 1`, alle anderen Bits 0. Die B-Format-Felder:

| Feld | Bits im Befehl | Wert |
|------|----------------|------|
| `imm[12]` | Bit 31 | 0 |
| `imm[10:5]` | Bits 30–25 | 000000 |
| `rs2 = a1` | Bits 24–20 | 01011 |
| `rs1 = a0` | Bits 19–15 | 01010 |
| `funct3` | Bits 14–12 | 000 |
| `imm[4:1]` | Bits 11–8 | 1000 |
| `imm[11]` | Bit 7 | 0 |
| `opcode` | Bits 6–0 | 1100011 |

Zusammengesetzt und in Nibbles:

```
   0000 0000 1011 0101 0000 1000 0110 0011
     0    0    B    5    0    8    6    3
```

→ **`0x00B50863`**

💡 **Probe durch Rück-Dekodieren:** `imm[12]=0, imm[11]=0, imm[10:5]=000000,
imm[4:1]=1000` → `imm[12:1] = 0b000000001000` → ·2 (Bit 0 = 0) = **16** ✓. Die
verdrehte Bit-Verteilung spart Hardware: `rs1`/`rs2` liegen bei *allen* Formaten an
derselben Stelle, der Decoder muss sie nie suchen ([6.4](06-riscv-isa.md)).

---

## U1.12 – Assembler lesen + Register-ABI *(mittel)*

**Aufgabe.** Was tut dieses Schnipsel, und wie oft wird der Rumpf durchlaufen?

```asm
        addi t0, zero, 10     # (1)
loop:
        addi t0, t0, -1       # (2)
        bne  t0, zero, loop   # (3)
```

Beantworte zusätzlich: (a) In welchem Register liegt die **Rücksprungadresse** nach
einem `jal`? (b) Welches Register ist der **Stapelzeiger**? (c) Ist `t0`
*caller-saved* oder *callee-saved*?

**Lösung.** Ablauf:
- `(1)` lädt `t0 = 0 + 10 = 10` (`zero` ist das feste Null-Register `x0`).
- `(2)` zieht in jeder Runde `1` ab.
- `(3)` springt zurück nach `loop`, **solange `t0 ≠ 0`**.

`t0` läuft `10 → 9 → … → 1 → 0`. Beim Wert `0` ist `bne` *nicht* erfüllt, die Schleife
bricht ab. Der Rumpf (`(2)`+`(3)`) wird also **10-mal** durchlaufen. Es ist eine
simple **Zählschleife** `for (i=10; i!=0; i--)`.

ABI-Antworten ([6.3](06-riscv-isa.md)):

| Frage | Register | Bemerkung |
|-------|----------|-----------|
| (a) Rücksprungadresse | `ra = x1` | `jal` legt die Adresse des Folgebefehls dort ab |
| (b) Stapelzeiger | `sp = x2` | zeigt auf die Stapelspitze |
| (c) `t0 = x5` | **caller-saved** (temporär) | wer `t0` über einen Aufruf hinweg braucht, muss es selbst sichern |

💡 Die ABI ist reine *Software-Konvention*, aber sie taucht überall auf – z. B. beim
Sprung in den Linux-Kernel, wo in `a0` die Hart-ID und in `a1` der Device-Tree-Zeiger
stehen ([Kapitel 17](17-boot-chain.md)).

---

## U1.13 – Eine virtuelle Adresse mit Sv32 übersetzen *(anspruchsvoll)*

**Aufgabe.** Übersetze die virtuelle Adresse **`0x0080_3ABC`** nach physisch. Gegeben:
- `satp` zeigt auf die Wurzel-Seitentabelle bei physisch **`0x0020_0000`**,
- der Wurzel-Eintrag (Level 1) für diese Adresse ist ein **Zeiger** auf die nächste
  Tabelle bei physisch `0x0020_1000` (kein Blatt),
- der Blatt-Eintrag (Level 0) bildet auf die physische Seite **`0x0005_6000`** ab
  (`V,R,W` gesetzt).

Teile zuerst in VPN[1] / VPN[0] / Offset auf und gehe den Walk Schritt für Schritt
(vgl. [V2](V2-mmu-walk-beispiel.md), [Kapitel 11](11-mmu-sv32.md)).

**Lösung.** Sv32 zerlegt die 32-Bit-Adresse in **10 + 10 + 12 Bit**:

```
   0x0080_3ABC = 0000 0000 1000 0000 0011 1010 1011 1100
                 └──── VPN[1] ───┘└──── VPN[0] ──┘└ Offset ┘
```

```
   VPN[1] = VA >> 22            = 0x00803ABC >> 22        = 2
   VPN[0] = (VA >> 12) & 0x3FF  = 0x803 & 0x3FF           = 3
   Offset = VA & 0xFFF                                    = 0xABC
```

**Schritt 1 – Level-1-Eintrag lesen** (Index = VPN[1]):

```
   Adresse = Wurzelbasis + VPN[1]·4 = 0x0020_0000 + 2·4 = 0x0020_0008
```

Dort steht ein **Zeiger-PTE** (R=W=X=0) → nächste Tabelle bei `0x0020_1000`.

**Schritt 2 – Level-0-Eintrag lesen** (Index = VPN[0]):

```
   Adresse = 0x0020_1000 + VPN[0]·4 = 0x0020_1000 + 3·4 = 0x0020_100C
```

Dort steht ein **Blatt-PTE** (R/W gesetzt) → physische Seite `0x0005_6000`.

**Schritt 3 – Seite mit dem unveränderten Offset kombinieren:**

```
   physische Adresse = physische Seite | Offset
                     = 0x0005_6000 | 0xABC
                     = 0x0005_6ABC
```

**Ergebnis:** `0x0080_3ABC` (virtuell) → **`0x0005_6ABC`** (physisch).

💡 **4 KB vs. 4 MB.** Der **Offset bleibt immer gleich** – er wird nie übersetzt.
Hier war das Level-1-PTE ein *Zeiger*, also zwei Stufen → **4-KB-Seite** (12 Offset-Bit).
Wäre das Level-1-PTE selbst ein **Blatt** gewesen, würde es eine **4-MB-Megapage**
abbilden: Dann bilden VPN[0] *und* der 12-Bit-Offset zusammen einen 22-Bit-Offset
(2²² = 4 MB) – ein Walk mit nur **einer** Stufe. Megapages sparen Seitentabellen und
TLB-Einträge für große zusammenhängende Bereiche.

---

## U1.14 – Lineare Adresse in Bank / Row / Column zerlegen *(mittel)*

**Aufgabe.** Für diese Aufgabe gelte folgende (angenommene) SDRAM-Geometrie –
passend zu unseren **8 MB** ([Kapitel 13](13-sdram.md)):

| Größe | Bits | Anzahl |
|-------|-----:|-------:|
| Byte-Offset im Wort | 2 | 4 Byte |
| Column (Spalte) | 8 | 256 |
| Row (Zeile) | 11 | 2048 |
| Bank | 2 | 4 |

(Summe `2+8+11+2 = 23 Bit = 2²³ = 8 MB` ✓.) Das Adress-Layout von unten nach oben:
`[ Bank(2) | Row(11) | Column(8) | Byte(2) ]`. Zerlege die **lineare Byte-Adresse
`0x5A_1234`** in Bank, Row, Column und Byte-Offset.

**Lösung.** Erst die Adresse in Binär, dann die Felder nach dem Layout herausschneiden:

```
   0x5A1234 = 0101 1010 0001 0010 0011 0100   (23 nutzbare Bits)
              └Bk┘└───── Row ────┘└─Col──┘└B┘
```

Feldweise (per Schieben/Maskieren):

```
   Byte   = A        & 0x3           = 0b00                = 0
   Column = (A >> 2) & 0xFF          = 0b1000_1101 = 0x8D  = 141
   Row    = (A >> 10)& 0x7FF         = 0b110_1000_0100     = 1668  (0x684)
   Bank   = (A >> 21)& 0x3           = 0b10                = 2
```

**Ergebnis:** Bank **2**, Row **1668** (`0x684`), Column **141** (`0x8D`),
Byte-Offset **0**.

**Probe** (Felder wieder zusammensetzen):

```
   Bank·2²¹ + Row·2¹⁰ + Column·2² + Byte
 = 2·2097152 + 1668·1024 + 141·4 + 0
 = 4194304 + 1708032 + 564
 = 5902900 = 0x5A1234   ✓
```

💡 Der Controller muss für diesen Zugriff erst die **Row** mit `ACTIVE` öffnen, dann
die **Column** mit `READ`/`WRITE` ansprechen und (bei Closed-Page) mit `PRECHARGE`
schließen – die Kommando-Choreografie aus [13.3](13-sdram.md).

---

## U1.15 – Warum braucht DRAM einen Refresh? *(leicht)*

**Aufgabe.** Erkläre in wenigen Sätzen, **warum** ein DRAM (und damit unser SDRAM)
periodisch aufgefrischt werden muss und was ohne Refresh passiert. Warum hat SRAM
dieses Problem nicht?

**Lösung.** Ein DRAM speichert jedes Bit als **Ladung in einem winzigen Kondensator**
([G6](G6-speicher-technologien.md)). Kondensatoren sind nicht ideal: Über
Leckströme **entlädt sich die Ladung** nach einigen Millisekunden. Ohne Gegenmaßnahme
„verblasst" eine gespeicherte `1` zur `0` – die Daten **zerfallen**.

Der **Refresh** liest periodisch jede Zeile aus und schreibt sie sofort mit voller
Ladung zurück (das Öffnen einer Zeile mit `ACTIVE` lädt die Leseverstärker und
*frischt die ganze Zeile auf*). Unser Controller fährt dafür eine FSM, die in festen
Abständen alle Zeilen durchgeht ([13.5](13-sdram.md)).

**SRAM** dagegen speichert jedes Bit in einem **rückgekoppelten Latch** (sechs
Transistoren), das seinen Zustand aktiv hält, solange Strom anliegt – **kein Zerfall,
kein Refresh**. Der Preis: SRAM braucht deutlich mehr Fläche pro Bit, darum ist DRAM
der Massenspeicher und SRAM nur der (kleine, schnelle) Cache.

💡 „Dynamic" vs. „Static" RAM steckt genau in diesem Unterschied: *dynamisch* =
muss ständig aufgefrischt werden, *statisch* = hält von selbst.

---

## U1.16 – Den UART-Baud-Teiler berechnen *(leicht)*

**Aufgabe.** Unser System läuft mit **27 MHz**, die Konsole mit **115200 Baud, 8N1**.
Berechne den **Baudraten-Teiler** `DIVISOR`. Wie groß ist der relative Fehler, und
warum ist er unkritisch?

**Lösung.** Der Teiler sagt, wie viele Systemtakte **eine Bitzeit** dauern
([K11](K11-code-uart.md)):

```
   DIVISOR = Systemtakt / Baudrate
           = 27_000_000 / 115_200
           = 234,375
           → gerundet 234
```

Der **relative Fehler** der ganzzahligen Rundung:

```
   tatsächliche Baudrate = 27_000_000 / 234 = 115_384,6 Baud
   Fehler = (115384,6 − 115200) / 115200 ≈ +0,16 %
```

Das ist **unkritisch**: UART tastet jedes Bit in seiner *Mitte* ab, und über einen
8N1-Frame (10 Bit) summiert sich der Versatz auf nur ~1,6 % einer Bitzeit – weit unter
der kritischen halben Bitzeit. Erst Fehler jenseits von ~2–3 % je Bit kippen die
Abtastung ins Nachbarbit.

💡 Darum steht im Code `UART_DIV = 234, // 27 MHz / 115200`. Derselbe Teiler gilt für
Sender *und* Empfänger – beide müssen sich auf 234 einigen, sonst „zerfasert" der Frame.

---

## U1.17 – Ein PWM-Tastverhältnis einstellen *(mittel)*

**Aufgabe.** Ein PWM-Zähler läuft mit **27 MHz** und zählt von `0` bis `PERIOD−1`,
dann von vorn. Der Ausgang ist `1`, solange `Zähler < COMPARE`.
(a) Wähle `PERIOD` für eine **PWM-Frequenz von 1 kHz**.
(b) Welchen `COMPARE`-Wert braucht ein **Tastverhältnis von 40 %**?
(c) Wie fein ist die kleinstmögliche Duty-Stufe?

**Lösung.** Ein kompletter PWM-Zyklus dauert `PERIOD` Takte, die PWM-Frequenz ist
also `f_pwm = f_clk / PERIOD` ([E2](E2-pwm-spi-i2c-i2s.md)).

*(a)* Nach `PERIOD` umgestellt:

```
   PERIOD = f_clk / f_pwm = 27_000_000 / 1_000 = 27_000
```

*(b)* Das Tastverhältnis ist der Bruchteil der Periode, in dem der Ausgang `1` ist:

```
   Duty = COMPARE / PERIOD
   40 % → COMPARE = 0,40 · 27_000 = 10_800
```

Also: Ausgang `1` für die ersten 10 800 Takte, `0` für die restlichen 16 200 – pro
1-ms-Periode.

*(c)* Die **feinste Stufe** ist ein einzelner Zählschritt:

```
   ΔDuty = 1 / PERIOD = 1 / 27_000 ≈ 0,0037 % = 37 ppm
```

💡 **Zielkonflikt.** Mehr `PERIOD` (größerer Zähler) = feinere Auflösung, aber
niedrigere PWM-Frequenz – oder man braucht einen schnelleren Takt. 1 kHz bei 27 MHz
gibt hier bereits ~14,7 Bit Auflösung, mehr als genug z. B. für eine LED-Helligkeit.

---

## U1.18 – Ein W5500-Kontrollbyte bilden *(mittel)*

**Aufgabe.** Jeder W5500-SPI-Zugriff beginnt mit 2 Adressbytes und einem
**Kontrollbyte** im Format `BSB(5) | RW(1) | OM(2)`, also
`byte = (BSB << 3) | (RW << 2) | OM` ([E4](E4-ethernet-tcpip.md)). Bilde das
Kontrollbyte für einen **Schreibzugriff auf ein Socket-0-Register** im
*Variable-Length*-Modus. Bilde zusätzlich das Byte für einen **Lesezugriff auf ein
Common-Register**.

**Lösung.** Felder bestimmen:
- **BSB** (Block Select): Socket-0-**Register** = `1`. Common-Register = `0`.
- **RW**: Schreiben = `1`, Lesen = `0`.
- **OM** (Operation Mode): Variable Data Length = `00`.

*Schreibzugriff Socket-0-Register* (BSB=1, RW=1, OM=00):

```
   byte = (1 << 3) | (1 << 2) | 0
        = 0b00001_000 | 0b00000_100 | 0b00
        = 0b0000_1100
        = 0x0C
```

*Lesezugriff Common-Register* (BSB=0, RW=0, OM=00):

```
   byte = (0 << 3) | (0 << 2) | 0 = 0x00
```

| Zugriff | BSB | RW | OM | Kontrollbyte |
|---------|:---:|:--:|:--:|:------------:|
| Socket-0-Register schreiben | 1 | 1 | 00 | **`0x0C`** |
| Common-Register lesen | 0 | 0 | 00 | **`0x00`** |

💡 **Bitlage prüfen:** `0x0C = 0000 1100`. Bits [7:3] = `00001` = BSB 1 ✓, Bit [2] =
`1` = Schreiben ✓, Bits [1:0] = `00` = Variable-Length ✓. Genau das erzeugt im Code
`(bsb<<3)|(1<<2)` beim Schreiben. Im Variable-Length-Modus zählt die interne Adresse
pro Byte automatisch hoch – darum lässt sich ein ganzer TX-Puffer in *einem* Rahmen
füllen.

---

## U1.19 – Die HTTP-Content-Length bestimmen *(leicht)*

**Aufgabe.** Unser Mini-Webserver ([E4](E4-ethernet-tcpip.md)) sendet als Antwortrumpf
exakt die Zeichenkette

```
   <html><body>Hallo!</body></html>
```

Bestimme den korrekten Wert für den Header `Content-Length`. Warum zählt man **Bytes**
und nicht Zeichen?

**Lösung.** `Content-Length` ist die **Anzahl der Byte im Nachrichtenrumpf**. Bei
reinem ASCII ist ein Zeichen = ein Byte, also einfach abzählen:

```
   <html>   =  6
   <body>   =  6
   Hallo!   =  6
   </body>  =  7
   </html>  =  7
            ─────
             32
```

→ `Content-Length: 32`. Der vollständige Header-Block (jede Zeile mit `\r\n`
abgeschlossen, dann eine Leerzeile):

```http
HTTP/1.1 200 OK
Content-Type: text/html
Content-Length: 32

<html><body>Hallo!</body></html>
```

💡 **Byte, nicht Zeichen.** Der Browser weiß nach den 32 Byträumen genau, dass die
Antwort fertig ist, und muss nicht auf das Schließen der Verbindung warten. Bei
UTF-8-Inhalten belegen Umlaute **2 Byte** (`ä` = `0xC3 0xA4`) – dann weicht die
Zeichenzahl von der Byte-Zahl ab, und nur die **Byte-Zahl** ist korrekt. Ein zu
kleiner Wert schneidet die Seite ab, ein zu großer lässt den Browser „hängen".

---

## U1.20 – Die Kernel-Config-Kausalkette begründen *(anspruchsvoll)*

**Aufgabe.** Beim Kernel-Bau ([Kapitel 19](19-kernel-bauen.md)) setzen wir drei
Schalter **auf `n`**:

```
   # CONFIG_RISCV_ISA_C is not set
   # CONFIG_EFI is not set
   # CONFIG_STRICT_KERNEL_RWX is not set
```

Begründe für jeden **einzeln** die Kausalkette: *Warum* muss er aus – und warum
reicht es nicht, nur den ersten zu setzen?

**Lösung.** Die drei hängen zusammen; die Reihenfolge der Begründung ist wichtig.

**(1) `RISCV_ISA_C = n` – weil unser Kern kein „C" kann.** Unser Decoder liest
**nur 32-Bit-Befehle** ([6.9](06-riscv-isa.md)). Die Compressed-Erweiterung erzeugt
gemischte 16-/32-Bit-Befehle. Ein compressed Befehl im Kernel-Code → **„illegal
instruction"**-Trap → Absturz. Also muss der Kernel **ohne C** übersetzt werden.

**(2) `EFI = n` – sonst kommt C durch die Hintertür zurück.** Hier die fiese Falle:
`CONFIG_RISCV_ISA_C` lässt sich zunächst gar nicht abschalten – es springt immer
wieder auf „an". Grund: `CONFIG_EFI` (standardmäßig an) enthält intern ein
`select RISCV_ISA_C` und **erzwingt** C. Erst wenn **EFI aus** ist, bleibt C aus.
UEFI brauchen wir auf unserem nackten SoC ohnehin nicht (kein Firmware-Bootmanager).

```
   EFI=y  ──select──►  RISCV_ISA_C=y  (erzwungen!)
   EFI=n  ─────────►  RISCV_ISA_C darf n sein
```

→ **Kausalkette:** `C aus` *verlangt* `EFI aus`. Nur Schalter (1) zu setzen genügt
nicht, solange (2) noch `y` ist – es überstimmt (1) still.

**(3) `STRICT_KERNEL_RWX = n` – gegen das Padding, wegen 8 MB RAM.**
`STRICT_KERNEL_RWX` richtet separate, je **page-/sektions-ausgerichtete** Bereiche
für Code (ausführbar, nur-lesbar) und Daten ein. Diese Ausrichtung **polstert** das
Image mit Lücken auf – das Kernel-Image wächst von **~5 MB auf ~21 MB**. Auf unseren
**8 MB SDRAM** passt das schlicht nicht. Ohne den Schalter liegen die Abschnitte dicht
→ ~5 MB, passt. Wir tauschen also einen Sicherheits-Härtungsmechanismus gegen
knappen Speicher – eine bewusste Projekt-Entscheidung.

💡 **Merksatz:** (1) *weil unsere ISA kein C hat*, (2) *weil EFI C erzwingt*,
(3) *weil 8 MB kein 21-MB-Padding dulden*. Alle drei sind nötig; (1) ohne (2) ist
wirkungslos.

---

## U1.21 – Warum zwei Toolchains? *(mittel)*

**Aufgabe.** Das Projekt baut den **Linux-Kernel** mit `riscv64-linux-gnu-gcc`, aber
`/init` und die Bare-Metal-Firmware mit `riscv-none-elf-gcc` (bzw.
`riscv64-unknown-elf-`). Warum **zwei** Toolchains statt einer? Was ist der technische
Auslöser?

**Lösung.** Die beiden Toolchains unterscheiden sich im **Ziel-Umfeld**:

| Toolchain | ABI/Umfeld | wofür |
|-----------|------------|-------|
| `riscv64-linux-gnu-` (**Linux**) | glibc, dynamisches Linken, **vDSO** | Linux-Kernel, Userspace mit Libc |
| `riscv-none-elf-` (**bare-metal**) | nackt, kein OS, statisch | SBI-Firmware, Bare-Metal-Code |

Der konkrete **Auslöser** war die **vDSO** ([19.8](19-kernel-bauen.md)): Der Kernel
enthält ein kleines „virtual dynamic shared object" – eine winzige *Shared Library*,
die der Kernel in jeden Prozess einblendet. Deren Bau braucht die **Shared-Library-
Mechanik** (dynamische Symbole, PIC-Linken), die **nur die Linux-Toolchain**
mitbringt. Die Bare-Metal-Toolchain kennt kein dynamisches Linken und **bricht ab**.

Umgekehrt braucht `/init` (bzw. die M-Mode-Firmware) *kein* Linux-Umfeld und läuft
bewusst **bare-metal** – dafür ist die schlanke `riscv-none-elf`-Toolchain die
richtige. Darum die Aufteilung:

```
   Kernel (+ vDSO)   →  Linux-Toolchain  (riscv64-linux-gnu-)
   /init, SBI        →  Bare-Metal-Toolchain (riscv-none-elf-)
```

💡 **Gemeinsamkeit nicht vergessen:** *Beide* müssen **ohne `C`** übersetzen (siehe
U1.20), sonst trifft unser Kern wieder „illegal instruction". Die zwei Toolchains sind
also nicht beliebig, sondern jede für ihr Umfeld – mit derselben ISA-Einschränkung.

---

## U1.22 – Verständnisfrage: Warum braucht Linux eine MMU? *(offen)*

**Aufgabe.** Begründe, *warum* ein vollwertiges Linux eine **MMU** (bei uns Sv32,
[Kapitel 11](11-mmu-sv32.md)) voraussetzt. Nenne mindestens drei Gründe.

**Musterantwort.** Die MMU übersetzt **virtuelle** in **physische** Adressen und prüft
dabei Zugriffsrechte. Linux verlässt sich darauf gleich mehrfach:

1. **Speicherschutz / Isolation.** Jeder Prozess bekommt seinen *eigenen* virtuellen
   Adressraum. Prozess A kann die physischen Seiten von Prozess B gar nicht
   *adressieren* – ein Absturz oder Angriff bleibt lokal. Ohne MMU läge alles im
   selben Adressraum; ein Programmfehler könnte Kernel oder Nachbarn überschreiben.

2. **Trennung User ↔ Kernel.** Die Rechte-Bits im PTE (U/S, R/W/X) erzwingen, dass
   U-Mode-Code keine Kernel-Seiten lesen/schreiben/ausführen kann. Das ist die
   Hardware-Grundlage der Privileg-Ebenen ([6.8](06-riscv-isa.md)).

3. **Flexible Speicherverwaltung.** Virtuelle Adressen müssen nicht zusammenhängend
   physisch liegen. Das erlaubt **Demand Paging**, `fork` mit Copy-on-Write,
   `mmap`, Shared Libraries an fester virtueller Adresse trotz unterschiedlicher
   physischer Lage – alles Dinge, die der Linux-VM-Code als gegeben voraussetzt.

💡 Genau deshalb war die **Sv32-MMU ein Pflicht-Meilenstein** (M5), bevor Linux
überhaupt booten konnte. Kleine Systeme ohne MMU laufen nur mit „No-MMU"-Linux
(µClinux) und starken Einschränkungen – unser Kern geht den vollen Weg.

---

## U1.23 – Verständnisfrage: Polling vs. Interrupt *(offen)*

**Aufgabe.** Erkläre den Unterschied zwischen **Polling** und **Interrupt** am
Beispiel des UART-Empfangs. Wann ist welches Verfahren angebracht?

**Musterantwort.**

- **Polling:** Die CPU **fragt aktiv und wiederholt** ein Statusbit ab („ist schon ein
  Byte da?") und wartet in einer Schleife, bis es gesetzt ist:

  ```c
  while (!(uart_status & RX_READY)) { /* nichts tun, nur warten */ }
  byte = uart_data;
  ```

  Einfach, aber die CPU **verbrennt Takte mit Warten** (Busy-Wait) und kann in der Zeit
  nichts anderes tun.

- **Interrupt:** Die Peripherie **meldet sich selbst**, sobald ein Byte da ist. Die CPU
  arbeitet derweil an anderem; beim Ereignis **unterbricht** die Hardware über
  PLIC/CLINT ([Kapitel 12](12-clint-plic.md)) den laufenden Code, springt in einen
  Handler, holt das Byte und kehrt zurück.

**Abwägung:**

| Kriterium | Polling | Interrupt |
|-----------|---------|-----------|
| CPU-Last beim Warten | hoch (Busy-Wait) | ~0 (CPU macht anderes) |
| Latenz | sofort, *wenn* gepollt wird | kurz, deterministisch |
| Komplexität | minimal | Handler, CSRs, Freigaben nötig |
| Gut für | kurze, enge Sequenzen; früher Bring-up | nebenläufige Systeme, mehrere Quellen |

💡 **Faustregel.** Zum **Bring-up** und bei ganz engen, kurzen Wartezeiten ist Polling
völlig ok (unser erster UART lief so). Sobald mehrere Geräte nebenläufig bedient
werden oder die CPU sinnvoll parallel arbeiten soll, führt an **Interrupts** kein Weg
vorbei – deshalb bauen wir CLINT (Timer-IRQ) und PLIC (externe IRQs) überhaupt.

---

## U1.24 – Verständnisfrage: Warum ist Division teurer als Multiplikation? *(offen)*

**Aufgabe.** In unserem Kern kostet `mul` **1 Takt**, `div` aber **~32 Takte**
([G2.12](G2-zahlensysteme.md), [Kapitel 8](08-m-extension.md)). Erkläre den
grundlegenden Grund für diesen Unterschied.

**Musterantwort.** Der Unterschied liegt in der **Natur der Algorithmen** und dem,
was sich parallel in Hardware gießen lässt:

- **Multiplikation = Schieben + Addieren, aber *parallel*.** Alle Teilprodukte
  (verschobener Multiplikand je gesetztem Bit) lassen sich **gleichzeitig** bilden und
  in einem Baum von Addierern zusammenfassen. Das FPGA hat dafür sogar fertige
  **DSP-Blöcke** (`MULT36X36`), die das in **einem Takt** erledigen. Multiplikation
  ist von Natur aus *gut parallelisierbar*.

- **Division = Schieben + Subtrahieren, aber *seriell*.** Bei der schriftlichen
  Division zur Basis 2 hängt **jedes Ergebnis-Bit vom vorigen Schritt ab**: Man
  subtrahiert, schaut aufs Vorzeichen, entscheidet das nächste Bit, schiebt weiter.
  Diese **Datenabhängigkeit** verbietet das Parallelisieren – man braucht grob **ein
  Bit pro Takt**, bei 32 Bit also ~32 Takte. Unser Kern nutzt dafür eine kleine FSM.

```
   Multiplikation: alle Teilprodukte gleichzeitig → Addierbaum → 1 Takt
   Division:       Bit → Bit → Bit → … (jedes hängt vom vorigen) → ~32 Takte
```

💡 **Der bewusste Kompromiss.** Division ist **seltener** als Multiplikation, darum
lohnt sich keine teure, große Parallel-Hardware dafür. Lieber klein und langsam
(iterativ) als groß und schnell – genau die Entwurfsentscheidung hinter der
M-Extension. Wer Division ganz vermeiden kann (z. B. durch Schieben bei
Zweierpotenzen, [G2.11](G2-zahlensysteme.md)), spart die 32 Takte komplett.

---

## Schnell-Lösungsschlüssel

Zum Abhaken nach dem Selbstrechnen:

| # | Thema | Kernergebnis |
|---|-------|--------------|
| U1.1 | Zahlensysteme | `0xB5=181`, `181=0b1011_0101`, `0x2F=47` |
| U1.2 | Zweierkomplement | `−5 = 1111 1011 = 0xFB` |
| U1.3 | Addition/Flags | 100+50: Overflow; 200+100: Carry |
| U1.4 | De Morgan | `x<=0 || y>=10` |
| U1.5 | Minimierung | `F = AB + AC + BC` |
| U1.6 | NAND-only | NOT=1, AND=2, OR=3 NANDs |
| U1.7 | FSM „101" | 4 Zustände, y=1 in S3 |
| U1.8 | fmax | `T=6,4 ns → 156,25 MHz` |
| U1.9 | `addi x5,x6,10` | `0x00A30293` |
| U1.10 | `lw x15,8(x2)` | `0x00812783` |
| U1.11 | `beq a0,a1,16` | `0x00B50863` |
| U1.12 | Assembler/ABI | 10 Durchläufe; `ra=x1`,`sp=x2`, `t0` caller-saved |
| U1.13 | Sv32-Walk | `0x0080_3ABC → 0x0005_6ABC` |
| U1.14 | SDRAM-Zerlegung | Bank 2, Row 1668, Col 141, Byte 0 |
| U1.15 | Refresh | Kondensator-Leckstrom |
| U1.16 | UART-Teiler | `DIVISOR = 234` (+0,16 %) |
| U1.17 | PWM | `PERIOD=27000`, `COMPARE=10800` |
| U1.18 | W5500-Kontrollbyte | `0x0C` (Socket-0-Reg schreiben) |
| U1.19 | Content-Length | `32` |
| U1.20 | Kernel-Config | C aus ⟵ EFI aus; RWX aus wegen 8 MB |
| U1.21 | Zwei Toolchains | vDSO braucht Shared-Library-Mechanik |
| U1.22 | MMU & Linux | Isolation, U/S-Schutz, flexible VM |
| U1.23 | Polling/Interrupt | Busy-Wait vs. selbstmeldend |
| U1.24 | Div vs. Mul | parallel (1 Takt) vs. seriell (~32 Takte) |

---

*Damit schließt der Übungsteil. Wer alle 24 Aufgaben ohne Spickzettel rechnen kann,
hat den roten Faden des Buches – vom Transistor über das Zweierkomplement, den
RISC-V-Befehl und die Sv32-MMU bis zum Linux-Build – wirklich in der Hand. Zurück zum
[Inhaltsverzeichnis](00-index.md).*
