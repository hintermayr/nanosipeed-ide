# G2 – Zahlensysteme und Rechnen in Hardware

[Kapitel 5](05-prozessor-grundlagen.md) hat gezeigt, *dass* in der CPU eine **ALU**
(das Rechenwerk) sitzt und mit zwei Zahlen rechnet. Dieses Grundlagen-Kapitel
schaut eine Ebene tiefer: *Wie* sieht eine Zahl in Hardware überhaupt aus, und wie
baut man aus simplen Gattern einen Addierer, der genau das tut, was die ALU in
Kapitel 5 als `a + b` hinschrieb? Wer Zweierkomplement und Volladdierer im Schlaf
kann, darf zu [Kapitel 6](06-riscv-isa.md) springen.

## G2.1 Warum überhaupt Binär?

Eine LUT kennt nur 0 und 1, ein DFF speichert genau ein Bit (siehe
[Kapitel 2](02-fpga-grundlagen.md)). Die Hardware kann physikalisch nur **zwei
Zustände** sauber unterscheiden: Spannung da (`1`) oder nicht (`0`). Alles, was ein
Computer tut – Zahlen, Buchstaben, Bilder, dieser Text – ist am Ende eine Folge
solcher Nullen und Einsen.

Der Mensch rechnet dezimal (Basis 10), weil er zehn Finger hat. Der Rechner rechnet
binär (Basis 2), weil er zwei Spannungspegel hat. Beides sind
**Stellenwertsysteme**: Der *Wert* einer Ziffer hängt von ihrer *Stelle* ab.

💡 **Kernidee – Stellenwert.** Im Dezimalsystem steht jede Stelle für eine Potenz
von 10, im Binärsystem für eine Potenz von 2. Die Zahl ist die Summe aus
(Ziffer × Stellenwert). Mehr Geheimnis steckt nicht dahinter.

```
   Dezimal 2025:                     Binär 1011:
   Stelle   3   2   1   0            Stelle   3   2   1   0
   Wert    10³ 10² 10¹ 10⁰           Wert     2³  2²  2¹  2⁰
         =1000=100=10 =1                   = 8   4   2   1
   Ziffer   2   0   2   5            Ziffer   1   0   1   1
         2·1000 + 0·100 + 2·10 + 5·1       1·8 + 0·4 + 1·2 + 1·1
         = 2025                            = 11  (dezimal)
```

## G2.2 Dezimal, Binär, Hexadezimal

Drei Systeme begleiten uns durch das ganze Buch:

| System | Basis | Ziffern | Wofür wir es nutzen |
|--------|-------|---------|---------------------|
| **Dezimal** | 10 | 0–9 | normales Rechnen, Zählen, Erklärtexte |
| **Binär** | 2 | 0, 1 | die echte Hardware-Ebene (Bits, Register) |
| **Hexadezimal** | 16 | 0–9, A–F | kompakte Schreibweise für Binär (Adressen, Befehle) |

**Hexadezimal** (kurz *Hex*) ist nur eine *bequemere Brille* für Binär. Weil
16 = 2⁴, steht **genau eine Hex-Ziffer für genau vier Bit** (ein Nibble, siehe
G2.3). Statt `1011 0101` schreibt man `B5` – kürzer und weniger fehleranfällig.

Damit man dem Rechner nicht raten muss, markiert man das System:

- Binär: Präfix `0b`, z. B. `0b1011`
- Hexadezimal: Präfix `0x`, z. B. `0xB5`
- Dezimal: ohne Präfix, z. B. `181`

📐 **Umrechnungstabelle 0–16 (die man im Kopf haben sollte):**

| Dezimal | Binär | Hex | Dezimal | Binär | Hex |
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

Beachte den Sprung bei 16: Wie im Dezimalsystem bei 10 ein Übertrag in die nächste
Stelle wandert (`9` → `10`), tut Hex das bei 16 (`F` → `10`) und Binär bei 2
(`1` → `10`).

## G2.3 Umrechnen – an Beispielen

**Binär → Dezimal:** Stellenwerte der 1-Bits aufaddieren.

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

**Dezimal → Binär:** fortgesetzt durch 2 teilen, Reste von unten nach oben lesen.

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

**Binär ↔ Hex:** von rechts in **Vierergruppen** zerlegen und je Gruppe die
Hex-Ziffer aus der Tabelle in G2.2 nehmen – das ist das eigentliche Argument für
Hex:

```
   0b 1011 0100
      ▼    ▼
      B    4      →  0xB4   (und 0xB4 = 180 dezimal, siehe oben)
```

🔧 **Praxis.** Genau deshalb geben Werkzeuge Adressen und Befehle in Hex aus. Eine
32-Bit-Adresse wie `0x8000_0000` wäre binär `1000 0000 0000 0000 0000 0000 0000
0000` – unleserlich. Der Unterstrich (`0x8000_0000`) ist nur eine optische
Tausender-Trennung und in Verilog und C erlaubt.

## G2.4 Bits, Nibbles, Bytes, Wörter

Bits bündelt man zu festen Gruppen. Die Begriffe ziehen sich durch das ganze Buch:

| Begriff | Bits | Fasst | Wertebereich (vorzeichenlos) |
|---------|-----:|-------|------------------------------|
| **Bit** | 1 | 0 oder 1 | 0 … 1 |
| **Nibble** | 4 | 1 Hex-Ziffer | 0 … 15 |
| **Byte** | 8 | 2 Hex-Ziffern | 0 … 255 |
| **Halbwort** | 16 | 4 Hex-Ziffern | 0 … 65 535 |
| **Wort (RV32)** | 32 | 8 Hex-Ziffern | 0 … 4 294 967 295 |

Allgemein hat ein `n`-Bit-Wert **2ⁿ** mögliche Muster, also den vorzeichenlosen
Bereich **0 … 2ⁿ−1**. Ein Byte: 2⁸ = 256 Muster → 0 … 255.

💡 **Was ist „ein Wort"?** Das ist pro Architektur definiert. Unser Kern ist ein
**RV32** – ein 32-Bit-RISC-V. Darum ist unser Wort **32 Bit** breit: Register,
ALU, PC, Adressen, der Datenbus – alles 32 Bit (siehe die Registerdatei
`reg [31:0] regs [0:31]` in [Kapitel 5](05-prozessor-grundlagen.md)). Wenn in
diesem Buch „das Wort" steht, sind 32 Bit gemeint.

📐 **Ein 32-Bit-Wort und seine Bit-Nummerierung:**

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
  <text x="25" y="108" fill="#b23b3b" font-size="11">Bit 31 = MSB (hoechstwertig)</text>
  <text x="633" y="108" text-anchor="end" fill="#2e7d32" font-size="11">Bit 0 = LSB (niederwertigst) &#183; Wert von Bit i = 2 hoch i</text>
</svg>

Das **LSB** (least significant bit, Bit 0) hat den kleinsten Stellenwert (2⁰=1),
das **MSB** (most significant bit, Bit 31) den größten (2³¹). Diese Richtung – wer
„hoch" und wer „niedrig" ist – wird gleich bei Vorzeichen und bei Little-Endian
wichtig.

## G2.5 Vorzeichenlos vs. vorzeichenbehaftet

Bis jetzt waren alle Zahlen **vorzeichenlos** (unsigned): nur Beträge ≥ 0. Für
negative Zahlen braucht man eine Deutung des Bitmusters. Die naheliegende Idee –
ein eigenes Vorzeichen-Bit und der Rest als Betrag – hat zwei Haken:

- Es gäbe **+0 und −0** (zwei Muster für null).
- Addieren und Subtrahieren bräuchten Sonderfälle je nach Vorzeichen – teure
  Extra-Hardware.

Darum nutzt praktisch jede moderne CPU, auch RISC-V, ein anderes Verfahren: das
**Zweierkomplement**.

## G2.6 Das Zweierkomplement – der geniale Trick

Im Zweierkomplement bekommt das **oberste Bit einen negativen Stellenwert**. Bei
8 Bit ist das Bit 7 also nicht `+128`, sondern **`−128`**:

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

Dasselbe Muster `1011 0100` ist also **180 unsigned**, aber **−76 signed**. Das
Bitmuster ändert sich nicht – nur seine *Deutung*.

Daraus ergibt sich für `n` Bit der **signed-Bereich**:

| Breite | unsigned | signed (Zweierkomplement) |
|-------|----------|---------------------------|
| 8 Bit | 0 … 255 | −128 … +127 |
| 16 Bit | 0 … 65 535 | −32 768 … +32 767 |
| **32 Bit (RV32)** | 0 … 4 294 967 295 | **−2 147 483 648 … +2 147 483 647** |
| `n` Bit | 0 … 2ⁿ−1 | −2ⁿ⁻¹ … +2ⁿ⁻¹−1 |

Es gibt genau **eine** Null (`0000 0000`), und ein negativer Wert mehr als positive
(weil die Null den „positiven" Platz 0 belegt). Das MSB ist bequem zugleich das
**Vorzeichenbit**: MSB=1 heißt negativ, MSB=0 heißt ≥ 0.

### Negieren: invertieren und +1

Das Vorzeichen dreht man mit einem einfachen Rezept: **alle Bits invertieren, dann
1 addieren** (das Einerkomplement plus eins).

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

💡 **Warum das genial ist – Subtraktion = Addition.** `a − b` ist dasselbe wie
`a + (−b)`. Und `−b` ist „invertieren und +1". Die Hardware braucht deshalb **gar
kein eigenes Subtraktionswerk**: Sie nimmt denselben Addierer, invertiert `b` und
schiebt beim niedrigsten Bit eine 1 als Eingangs-Übertrag hinein. Ein Rechenwerk
für Addition *und* Subtraktion – genau das meinte der `case`-Block der ALU in
[Kapitel 5](05-prozessor-grundlagen.md) mit `ADD` und `SUB`.

📐 **Der Zahlenkreis (4 Bit) – warum „über null hinaus" automatisch stimmt:**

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
<text x="230" y="200" text-anchor="middle" fill="#8a1f1f" font-size="11">Sprung +7 nach -8</text>
<text x="230" y="218" text-anchor="middle" fill="#3a5a8c" font-size="11">(unsigned 7 nach 8)</text>
<text x="230" y="240" text-anchor="middle" fill="#2e7d32" font-size="11">-1 + 1 = 0 laeuft von selbst rund</text>
</svg>

Zählt man `1111` (−1) um eins hoch, landet man wieder bei `0000` (0) – der Übertrag
„fällt hinten raus". Deshalb funktioniert `(−1) + 1 = 0` ganz von selbst, ohne
Sonderbehandlung. Genau diese Kreis-Eigenschaft macht das Zweierkomplement so
hardwarefreundlich.

## G2.7 Addieren in Hardware: der Halbaddierer

Jetzt bauen wir den Addierer, den die ALU benutzt – von unten. Addiert man zwei
einzelne Bits, gibt es vier Fälle. `0+1=1`, aber `1+1=10` (binär zwei) – da
entsteht ein **Übertrag** (carry). Die Schaltung, die zwei Bits addiert, heißt
**Halbaddierer** (half adder):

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
  <text x="350" y="67" fill="#3a5a8c" font-size="10">Summe = A XOR B</text>
  <text x="350" y="128" fill="#1a3a6b" font-weight="bold">C</text>
  <text x="350" y="141" fill="#3a5a8c" font-size="10">Uebertrag = A AND B</text>
  <text x="246" y="20" text-anchor="middle" fill="#3a5a8c" font-size="10">XOR</text>
  <text x="246" y="176" text-anchor="middle" fill="#3a5a8c" font-size="10">AND</text>
</svg>

| A | B | C (Übertrag) | S (Summe) |
|:-:|:-:|:-:|:-:|
| 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 |
| 1 | 0 | 0 | 1 |
| 1 | 1 | **1** | 0 |

Die **Summe** ist `A XOR B` (1, wenn genau eines gesetzt ist), der **Übertrag** ist
`A AND B` (1 nur bei 1+1). „Halb" heißt es, weil es *keinen* Übertrag von der
vorigen Stelle entgegennehmen kann – für mehr als ein Bit reicht das nicht.

## G2.8 Der Volladdierer

Um mehrstellige Zahlen zu addieren, muss jede Stelle auch den Übertrag der
*vorigen* Stelle verarbeiten. Das leistet der **Volladdierer** (full adder) mit
drei Eingängen: `A`, `B` und den hereinkommenden Übertrag `Cin`.

📐 **Volladdierer aus zwei Halbaddierern:**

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

Die **Wahrheitstabelle** (alle acht Fälle):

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

In Logik ausgedrückt:

```
   S    = A XOR B XOR Cin
   Cout = (A AND B) OR (Cin AND (A XOR B))
```

💡 **Bezug zum FPGA.** Genau so ein Volladdierer passt mühelos in LUTs (siehe
[Kapitel 2](02-fpga-grundlagen.md)): `S` ist eine Funktion von 3 Eingängen, `Cout`
ebenso – beides sind Funktionen ≤ 4 Eingänge, also je eine LUT4. Deshalb können
FPGAs Addierer so effizient bauen; viele haben dafür sogar fest verdrahtete
Übertrags-Ketten (*carry chains*).

## G2.9 Der Ripple-Carry-Addierer

Einen 32-Bit-Addierer baut man, indem man **32 Volladdierer** hintereinander
schaltet. Der Übertrag jeder Stelle wird zum `Cin` der nächsthöheren Stelle – der
Übertrag „rieselt" (ripples) von rechts nach links. Darum **Ripple-Carry-Addierer**.

📐 **4-Bit-Ripple-Carry (das Prinzip skaliert auf 32 Bit):**

```
     A3 B3      A2 B2      A1 B1      A0 B0
      │  │       │  │       │  │       │  │
    ┌─┴──┴─┐   ┌─┴──┴─┐   ┌─┴──┴─┐   ┌─┴──┴─┐
 ┌──┤ FA 3 │◄──┤ FA 2 │◄──┤ FA 1 │◄──┤ FA 0 │◄── Cin (meist 0)
 │  └──┬───┘c3 └──┬───┘c2 └──┬───┘c1 └──┬───┘
 ▼     │          │          │          │
Cout   S3         S2         S1         S0
```

Rechnen wir `5 + 6` in 4 Bit (`0101 + 0110`):

```
   Übertrag:   0 1 1 0
        A  :     0 1 0 1   (5)
        B  :     0 1 1 0   (6)
             + ─────────
        S  :     1 0 1 1   (11)  ✓   Cout = 0
```

⚠️ **Der Preis des Rieselns.** Der oberste Volladdierer kann erst rechnen, wenn der
Übertrag von ganz unten bei ihm *angekommen* ist. Bei 32 Bit heißt das eine lange
Kette hintereinander – ein **langer kritischer Pfad**, der die `fmax` drückt (siehe
[Kapitel 2](02-fpga-grundlagen.md), Abschnitt zur Taktfrequenz). Schnellere
Addierer (Carry-Lookahead, Carry-Select) berechnen die Überträge vorausschauend
parallel. Unser einfacher Kern lässt die Synthese das optimieren und nutzt die
Carry-Ketten des FPGA; wir müssen es nicht von Hand tun.

## G2.10 Carry und Overflow – ein feiner, wichtiger Unterschied

Nach einer Addition können zwei verschiedene „Zu groß"-Meldungen entstehen – und
welche *zählt*, hängt davon ab, ob man die Bits unsigned oder signed deutet.

- **Carry-out** (`Cout`): Der Übertrag, der aus dem **obersten Bit** herausfällt. Er
  signalisiert einen Überlauf der **vorzeichenlosen** (unsigned) Deutung.
- **Overflow** (Überlauf im engeren Sinn): Das Ergebnis passt nicht mehr in den
  **vorzeichenbehafteten** (signed) Bereich – zwei gleiche Vorzeichen ergeben ein
  falsches. Erkennung: Overflow tritt genau dann auf, wenn der **Übertrag in das
  oberste Bit** und der **Übertrag aus dem obersten Bit** *verschieden* sind.

> Merksatz: **Carry** ist der Überlauf für *unsigned*, **Overflow** der für
> *signed*. Dieselbe Addition kann das eine zeigen und das andere nicht.

📐 **Vier Beispiele in 8 Bit** (unsigned-Bereich 0…255, signed −128…+127):

| Rechnung (Bits) | Ergebnis-Bits | Carry? | Overflow? | unsigned | signed |
|-----------------|---------------|:------:|:---------:|----------|--------|
| `0111 1111 + 0000 0001`<br>(127 + 1) | `1000 0000` | nein | **ja** | 127+1 = 128 ✓ | +127+1 = **−128** ✗ |
| `1111 1111 + 0000 0001`<br>(255 + 1 / −1 + 1) | `0000 0000` | **ja** | nein | 255+1 = **0** ✗ | −1+1 = 0 ✓ |
| `0100 0000 + 0100 0000`<br>(64 + 64) | `1000 0000` | nein | **ja** | 64+64 = 128 ✓ | +64+64 = **−128** ✗ |
| `1000 0000 + 1000 0000`<br>(128+128 / −128+−128) | `0000 0000` | **ja** | **ja** | 128+128 = **0** ✗ | −128+−128 = **0** ✗ |

💡 **Was macht RISC-V damit?** Interessanterweise **nichts Automatisches** – RV32
hat *keine* Carry- oder Overflow-Flags (anders als x86 oder ARM). Addition rechnet
einfach modulo 2³². Wer Überlauf prüfen will, tut es mit einem Vergleichsbefehl in
Software (etwa: ist die Summe kleiner als ein Summand? → unsigned-Überlauf). Das
hält die Hardware schlank und ist eine bewusste RISC-Entscheidung – Details zur
Befehlsliste in [Kapitel 6](06-riscv-isa.md).

## G2.11 Schieben: logisch und arithmetisch

**Schieben** (shift) verschiebt alle Bits um `k` Stellen. Es ist spottbillig in
Hardware (nur Verdrahtung) und zugleich eine schnelle Multiplikation/Division mit
Zweierpotenzen.

- **Links schieben (SLL):** alle Bits nach links, rechts mit 0 auffüllen. Jede
  Stelle nach links = **mal 2**.
- **Logisch rechts schieben (SRL):** nach rechts, links mit **0** auffüllen. Für
  *unsigned* = **durch 2 (abgerundet)**.
- **Arithmetisch rechts schieben (SRA):** nach rechts, links mit dem **Vorzeichen-
  bit** auffüllen. Das erhält das Vorzeichen → für *signed* = durch 2.

```
   Ausgangswert:        1011 0100

   SLL 1 (<<1, mal 2):  0110 1000   (links 0 rein, oberstes Bit fällt raus)

   SRL 1 (>>1 logisch): 0101 1010   (links 0 rein)
                        └ als unsigned: 180 → 90  ✓

   SRA 1 (>>1 arithm.): 1101 1010   (links die 1 = Vorzeichen rein)
                        └ als signed:  −76 → −38  ✓
```

⚠️ **Falle.** Bei negativen Zahlen liefert **nur SRA** das korrekte „geteilt durch
zwei". Wer versehentlich logisch schiebt (SRL), macht aus −76 eine riesige positive
Zahl. RISC-V hat beide Befehle getrennt (`srl` und `sra`) genau aus diesem Grund.

## G2.12 Multiplizieren und Dividieren – die Grundidee

Addieren und Schieben genügen für die Grundrechenarten. Multiplikation ist im Kern
**Schieben und Addieren**, so wie man es per Hand im Dezimalen tut – nur mit Basis 2,
wo jede „Teilrechnung" entweder 0 oder der verschobene Multiplikand ist:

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

**Division** geht umgekehrt: wiederholtes **Schieben und Subtrahieren** (schriftliche
Division zur Basis 2), Stelle für Stelle vom höchsten Bit abwärts – ein
iteratives Verfahren, das pro Ergebnis-Bit einen Schritt braucht.

🔧 **Bezug zu unserem Kern (M-Extension, [Kapitel 8](08-m-extension.md)).** Hier
trennen sich die Wege in der Hardware:

| Operation | Verfahren | Kosten in unserem Kern |
|-----------|-----------|------------------------|
| **Multiplikation** (`mul`) | fester DSP-Multiplizierer (`MULT36X36`) | **1 Takt** |
| **Division** (`div`, `rem`) | iterativ, Bit für Bit | **~32 Takte** |

Die Multiplikation landet auf einem fertigen **DSP-Block** des FPGA (siehe
[Kapitel 2](02-fpga-grundlagen.md)) und ist deshalb in einem Takt fertig. Die
Division dagegen läuft über eine kleine Zustandsmaschine, die 32 Mal schiebt und
subtrahiert – daher die ~32 Takte. Das ist der klassische Kompromiss: Division ist
seltener, darum darf sie langsam und klein sein, statt teure Hardware zu belegen.

## G2.13 Byte-Reihenfolge: Little-Endian

Ein 32-Bit-Wort hat vier Bytes. Legt man es in einen byteweise adressierten
Speicher, stellt sich die Frage: Kommt das **niederwertigste** Byte an die kleinste
Adresse oder das höchstwertige? Zwei Konventionen:

- **Little-Endian:** niederwertigstes Byte (LSB) **zuerst** (an die kleinste
  Adresse). Genutzt von **RISC-V, x86, ARM** (üblich).
- **Big-Endian:** höchstwertiges Byte zuerst.

📐 **Das Wort `0x12345678` ab Adresse A im Speicher:**

```
   Wort:  0x 12 34 56 78
             MSB      LSB

   Little-Endian (RISC-V, x86):       Big-Endian:
   Adresse A+0 : 78  ◄ LSB zuerst     Adresse A+0 : 12  ◄ MSB zuerst
   Adresse A+1 : 56                   Adresse A+1 : 34
   Adresse A+2 : 34                   Adresse A+2 : 56
   Adresse A+3 : 12                   Adresse A+3 : 78
```

💡 **Warum „endian"?** Der Name spielt auf Swifts *Gullivers Reisen* an, wo man sich
streitet, an welchem Ende man ein Ei aufschlägt – eine Konvention ohne „richtig"
oder „falsch", die aber *einheitlich* sein muss. Unser Kern ist durchgehend
**Little-Endian**; der Lade-/Speicher-Pfad und `mem_wstrb` aus
[Kapitel 5](05-prozessor-grundlagen.md) ordnen die Bytes entsprechend.

⚠️ **Netzwerk-Byte-Reihenfolge.** Das Internet ist historisch **Big-Endian**
(„network byte order"). Schickt unser Little-Endian-RISC-V eine 16-Bit-Portnummer
oder eine IP-Adresse übers Netz, müssen die Bytes **gedreht** werden – genau das tun
die Funktionen `htons`/`htonl` im Ethernet-Teil (siehe
[Kapitel E4](E4-ethernet-tcpip.md) und [Kapitel E5](E5-socket-programmierung.md)).
Wer das vergisst, verschickt `0x5000` statt `0x0050` (Port 80) und wundert sich,
warum keine Verbindung zustande kommt.

## G2.14 Zusammenfassung

- Zahlen sind **Stellenwertsysteme**: Dezimal (Basis 10), **Binär** (Basis 2, die
  echte Hardware) und **Hex** (Basis 16, kompakte Brille für Binär – 1 Hex-Ziffer =
  4 Bit).
- Bits bündeln sich zu **Nibble (4)**, **Byte (8)** und unserem **Wort (32 Bit =
  RV32)**; ein `n`-Bit-Wert hat 2ⁿ Muster.
- **Zweierkomplement** gibt dem obersten Bit negativen Stellenwert: eine Null,
  Vorzeichen ablesbar am MSB, und – der Clou – **Subtraktion = Addition des
  Negativen**, negiert durch „invertieren und +1".
- Addiert wird aus **Halb-** und **Volladdierern**; 32 davon ergeben den
  **Ripple-Carry-Addierer** – einfach, aber mit langem kritischem Pfad.
- **Carry** meldet unsigned-Überlauf, **Overflow** den signed-Überlauf; RV32 hat
  *keine* Flags und prüft bei Bedarf in Software.
- **Schieben** multipliziert/dividiert mit Zweierpotenzen – bei signed nur
  arithmetisch (SRA). **Mul** kostet in unserem Kern 1 Takt (DSP), **Div** ~32 Takte
  (iterativ).
- Unser Kern ist **Little-Endian** (LSB zuerst) – Umkehr nötig fürs Netz
  (Big-Endian).

Damit ist die Rechen-Grundlage unter der ALU gelegt. Wie diese Operationen als
konkrete **Befehle** aussehen und wie man sie kodiert, legt die RISC-V-Architektur
fest – das Thema von [Kapitel 6](06-riscv-isa.md).

---

*Zurück zu [Kapitel 5 – Wie ein Prozessor funktioniert](05-prozessor-grundlagen.md)
· weiter mit [Kapitel 6 – Die RISC-V-Architektur im Detail](06-riscv-isa.md).*
