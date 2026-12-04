# UE1 – Übungen, Aufgaben und Lösungen (Band 1)

Dieses Kapitel bündelt Band 1 („Vom Transistor zur CPU") zu **Übungsaufgaben mit
durchgerechneten Musterlösungen**. Es ist zum *Prüfen* gedacht: **Decke die Lösung
ab, rechne selbst, vergleiche.** Die Aufgaben sind grob nach Themen gruppiert und
innerhalb jeder Gruppe von **leicht → mittel → anspruchsvoll** sortiert. Jede Lösung
zeigt den **Rechenweg oder die Begründung**, nicht nur das Ergebnis – genau wie im
Rest des Buches.

> **So arbeitet man dieses Kapitel durch.** Nimm dir Papier. Lies nur den
> **Aufgabe**-Block, rechne selbst, und klappe erst dann den **Lösung**-Block
> darunter auf. Die 💡-Hinweise verweisen auf das Kapitel, in dem der Stoff steht.
> Alles hier stammt ausschließlich aus Band 1 – Band 2 und 3 brauchst du noch nicht.

---

## Gruppe A – Zahlensysteme

### UE1.1 – Umrechnen zwischen Dezimal, Binär und Hex *(leicht)*

**Aufgabe.** Rechne jeweils in die beiden anderen Systeme um:
1. `0b0110_1110` → dezimal und hexadezimal
2. `203` (dezimal) → binär und hex
3. `0xC4` → dezimal und binär

**Lösung.**

💡 Stellenwerte und die Vierergruppen-Regel stehen in
[G2](G2-zahlensysteme.md).

*(1) Binär → Dezimal:* gesetzte Bits und ihre Stellenwerte aufaddieren:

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

*Binär → Hex:* in Vierergruppen zerlegen: `0110 | 1110` → `6 | E` = **`0x6E`**.

*(2) Dezimal → Binär:* fortgesetzt durch 2 teilen, Reste von unten nach oben lesen:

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

→ `0b1100_1011`. In Vierergruppen: `1100 | 1011` = **`0xCB`**.

*(3)* `0xC4`: Hex-Ziffern einzeln in Nibbles: `C`→`1100`, `4`→`0100` →
`0b1100_0100`. Dezimal: `12·16 + 4 = 196`.

| Wert | binär | dezimal | hex |
|------|-------|--------:|-----|
| 1 | `0110 1110` | 110 | `0x6E` |
| 2 | `1100 1011` | 203 | `0xCB` |
| 3 | `1100 0100` | 196 | `0xC4` |

---

### UE1.2 – Zweierkomplement, Carry und Overflow *(mittel)*

**Aufgabe.**
1. Stelle `−19` als 8-Bit-Zweierkomplement dar (Rezept: invertieren, +1), gib Hex an
   und rechne zur Probe zurück.
2. Addiere die 8-Bit-Werte `0x50 + 0x40`. Gib das Ergebnis an und entscheide
   begründet: Entsteht ein **Carry**? Entsteht ein **Overflow** (bei vorzeichen­
   behafteter Deutung)?

**Lösung.**

💡 Dass das oberste Bit im Zweierkomplement den Stellenwert **−128** hat und warum
Carry ≠ Overflow ist, steht in [G2](G2-zahlensysteme.md).

*(1) −19:*

```
   +19        :  0001 0011
   invertieren:  1110 1100    (Einerkomplement)
   +1         :  1110 1101    = −19   →  0xED
```

**Probe** über die Stellenwerte (oberstes Bit = −128):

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

- **Carry (unsigned):** Es findet **kein** Übertrag *aus* Bit 7 heraus statt – das
  Ergebnis passt als `0x90` in 8 Bit. Also **Carry = 0**. Unsigned stimmt:
  `80 + 64 = 144 = 0x90` ✓.
- **Overflow (signed):** Hier liegt der Unterschied. Zwei **positive** Zahlen
  (Bit 7 = 0 bei beiden) ergeben ein Resultat mit **Bit 7 = 1**, also eine
  *negative* Zahl (`0x90 = −112` im Zweierkomplement). Zwei positive Summanden
  können aber nie negativ werden → **Overflow = 1**. Das korrekte Ergebnis 144
  passt nicht in den signierten 8-Bit-Bereich (−128…+127).

**Merksatz:** *Carry* = Übertrag aus dem höchsten Bit (interessiert die
unsigned-Rechnung). *Overflow* = Vorzeichen „kippt falsch" (interessiert die
signed-Rechnung). Die Hardware rechnet **dieselbe** Addition – nur die Deutung
unterscheidet sich.

---

### UE1.3 – Little-Endian und Schieben als Mal/Geteilt *(mittel)*

**Aufgabe.**
1. Der 32-Bit-Wert `0xDEAD_BEEF` wird ab Adresse `0x1000` im Speicher abgelegt.
   Unser Kern ist **Little-Endian**. Welches Byte steht an `0x1000`, `0x1001`,
   `0x1002`, `0x1003`?
2. Warum ist `x << 3` dasselbe wie `x · 8`, und `x >> 2` (logisch) dasselbe wie
   `x / 4` (abgerundet)? Zeige es an `x = 52`.

**Lösung.**

💡 Little-Endian und Schiebeoperationen: [G2](G2-zahlensysteme.md).

*(1)* Little-Endian heißt: **das niederwertigste Byte liegt an der kleinsten
Adresse.** `0xDEAD_BEEF` zerfällt in die Bytes `DE AD BE EF`, wobei `EF` das
niederwertigste ist:

| Adresse | Byte | Rolle |
|---------|------|-------|
| `0x1000` | `0xEF` | niederwertigstes Byte (Bits 7..0) |
| `0x1001` | `0xBE` | Bits 15..8 |
| `0x1002` | `0xAD` | Bits 23..16 |
| `0x1003` | `0xDE` | höchstwertigstes Byte (Bits 31..24) |

Liest man die Bytes in Adressreihenfolge, sieht es „verdreht" aus (`EF BE AD DE`) –
das ist der typische Little-Endian-Stolperstein beim Hexdump.

*(2)* Eine Stelle nach links schieben verdoppelt den Wert (wie im Dezimalsystem das
Anhängen einer 0 ver­zehn­facht). `<< 3` schiebt um 3 Stellen, also `· 2³ = · 8`.
`>> 2` schiebt um 2 Stellen nach rechts, also `· 2⁻² = / 4`, wobei herausfallende
Bits die Nachkommastellen „abschneiden" (Abrunden):

```
   52        = 0011 0100
   52 << 3   = 0011 0100 000   = 1 0100 0000 = 416   (= 52·8  ✓)
   52 >> 2   = 00 1101         = 0000 1101   = 13    (= 52/4  ✓, hier exakt)
```

Probe mit Rest: `50 >> 2` = `0011 0010 >> 2` = `0000 1100` = 12 = ⌊50/4⌋
(50/4 = 12,5 → abgeschnitten 12).

---

## Gruppe B – Digitale Logik

### UE1.4 – Wahrheitstabelle, Boolesche Vereinfachung, 2:1-MUX *(leicht)*

**Aufgabe.**
1. Stelle die Wahrheitstabelle von `y = (a AND b) OR (a AND NOT b)` auf und
   vereinfache den Ausdruck.
2. Ein **2:1-Multiplexer** gibt `d0` aus, wenn `s=0`, und `d1`, wenn `s=1`. Schreibe
   die boolesche Gleichung und die Wahrheitstabelle.

**Lösung.**

💡 Gatter, Wahrheitstabellen und boolesche Gesetze: [G3](G3-boolesche-logik.md).

*(1)* Tabelle:

| a | b | a·b | a·¬b | y = a·b + a·¬b |
|---|---|-----|------|----------------|
| 0 | 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 0 | 0 |
| 1 | 0 | 0 | 1 | 1 |
| 1 | 1 | 1 | 0 | 1 |

`y` ist **genau dann 1, wenn `a=1`** – unabhängig von `b`. Algebraisch:

```
   y = a·b + a·¬b = a·(b + ¬b) = a·1 = a
```

(Distributivgesetz ausklammern, dann `b + ¬b = 1`.) Das Gatter für `b` ist also
überflüssig – genau so spart der Synthesewerkzeug Logik ein.

*(2)* 2:1-MUX: „nimm `d1`, wenn `s`, sonst `d0`":

```
   y = (¬s AND d0) OR (s AND d1)
```

| s | d1 | d0 | y |
|---|----|----|---|
| 0 | x | 0 | 0 |
| 0 | x | 1 | 1 |
| 1 | 0 | x | 0 |
| 1 | 1 | x | 1 |

(„x" = egal). Wenn `s=0`, zählt nur `d0`; wenn `s=1`, nur `d1`. Der MUX ist der
Grundbaustein jedes Datenpfads: Er wählt, *welche* Quelle gerade auf eine Leitung
geschaltet wird (z. B. welcher Operand in die ALU geht).

---

### UE1.5 – Vom Halbaddierer zum Volladdierer *(mittel)*

**Aufgabe.** Ein **Halbaddierer** addiert zwei Bits `a`, `b` und liefert Summe `s`
und Übertrag `c`. Ein **Volladdierer** addiert zusätzlich einen Eingangsübertrag
`cin`.
1. Gib die Gleichungen des Halbaddierers an.
2. Baue aus **zwei Halbaddierern** einen Volladdierer und gib die Gleichungen für
   `s` und `cout` an. Prüfe an `a=1, b=1, cin=1`.

**Lösung.**

💡 XOR als „Summe ohne Übertrag", die Addiererkette: [G3](G3-boolesche-logik.md),
Hardware-Addition in [G2](G2-zahlensysteme.md).

*(1) Halbaddierer:*

```
   s = a XOR b      (Summenbit)
   c = a AND b      (Übertrag)
```

| a | b | c | s |
|---|---|---|---|
| 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 |
| 1 | 0 | 0 | 1 |
| 1 | 1 | 1 | 0 |

*(2) Volladdierer aus zwei Halbaddierern:* Erst `a+b`, dann das Zwischenergebnis
`+ cin`:

```
   HA1:  s1   = a XOR b        c1 = a AND b
   HA2:  s    = s1 XOR cin     c2 = s1 AND cin
   cout = c1 OR c2
```

Also:

```
   s    = a XOR b XOR cin
   cout = (a AND b) OR ((a XOR b) AND cin)
```

**Probe** `a=1, b=1, cin=1` (soll `1 + 1 + 1 = 3 = binär 11`, also `s=1, cout=1`):

```
   s1   = 1 XOR 1       = 0
   c1   = 1 AND 1       = 1
   s    = 0 XOR 1       = 1        ✓
   c2   = 0 AND 1       = 0
   cout = 1 OR 0        = 1        ✓   → Ergebnis 11 = 3 ✓
```

Reiht man `n` Volladdierer aneinander (jedes `cout` ins nächste `cin`), entsteht ein
**Ripple-Carry-Addierer** für `n`-Bit-Zahlen – genau der Addierer in unserer ALU.

---

## Gruppe C – Flipflops und Zustandsmaschinen

### UE1.6 – D-Flipflop, Setup- und Hold-Zeit *(leicht)*

**Aufgabe.**
1. Was übernimmt ein **D-Flipflop** wann?
2. Ein FF hat `t_setup = 2 ns` und `t_hold = 1 ns`. Der Takt steigt zum Zeitpunkt
   `t = 100 ns`. In welchem Zeitfenster muss das Datensignal `D` **stabil** sein?
3. Was passiert, wenn `D` zu nah an der Taktflanke wechselt?

**Lösung.**

💡 Flankensteuerung, Setup/Hold und Metastabilität: [G4](G4-flipflops-fsm.md) und
[G17](G17-digitale-signale.md).

*(1)* Ein D-Flipflop übernimmt den Wert am `D`-Eingang **genau zur aktiven
Taktflanke** (bei uns die steigende Flanke) an den Ausgang `Q`. Zwischen den Flanken
*hält* es seinen Wert fest – es ist das 1-Bit-Gedächtnis der Hardware.

*(2)* `D` muss ein Fenster um die Flanke herum ruhig halten:

```
                      Taktflanke bei t = 100 ns
                              │
     ──── stabil ───►│◄── setup ──►│◄── hold ──►│◄─── darf wieder wechseln
                     98 ns        100 ns       101 ns
```

- **Setup:** `D` muss **2 ns vorher** stehen → ab `t = 98 ns`.
- **Hold:** `D` muss **1 ns nachher** stehen bleiben → bis `t = 101 ns`.
- Stabil-Fenster: **98 ns … 101 ns**.

*(3)* Wechselt `D` innerhalb dieses Fensters, verletzt man Setup oder Hold. Der
Ausgang kann dann in einen undefinierten Zwischenzustand geraten
(**Metastabilität**) und erst nach unbestimmter Zeit „kippen". In Synchron­designs
fängt man asynchrone Signale deshalb mit einem **Zwei-FF-Synchronisierer** ab
([G17](G17-digitale-signale.md)).

---

### UE1.7 – Eine kleine FSM entwerfen: der „101"-Erkenner *(anspruchsvoll)*

**Aufgabe.** Entwirf eine **Moore-Zustandsmaschine**, die einen seriellen Bitstrom
(1 Bit pro Takt) liest und ihren Ausgang `treffer = 1` für einen Takt setzt,
sobald die Bitfolge **`1 0 1`** erkannt wurde (überlappend erlaubt). Gib
Zustandsdiagramm, Übergangstabelle und einen getakteten Verilog-Rumpf an. Spiele den
Eingang `1 1 0 1 0 1` durch.

**Lösung.**

💡 Moore- vs. Mealy-Automat, FSM in Verilog: [G4](G4-flipflops-fsm.md).

**Zustände** (merken „wie weit passt das Muster schon?"):

| Zustand | Bedeutung |
|---------|-----------|
| `S0` | noch nichts passend |
| `S1` | gerade eine `1` gesehen (Anfang von „101") |
| `S10` | „10" gesehen |
| `S101` | „101" vollständig → `treffer=1` |

**Übergangstabelle** (nächster Zustand je nach Eingangsbit):

| Zustand | bei `0` | bei `1` | `treffer` |
|---------|---------|---------|-----------|
| `S0` | `S0` | `S1` | 0 |
| `S1` | `S10` | `S1` | 0 |
| `S10` | `S0` | `S101` | 0 |
| `S101` | `S10` | `S1` | 1 |

Die Überlappung steckt in den Pfeilen aus `S101`: Nach einem Treffer ist die letzte
`1` schon wieder der mögliche Anfang des nächsten Musters, deshalb geht es bei `1`
nach `S1` und bei `0` nach `S10` (die „...101**0**" endet auf „10").

```
         1          0          1
   S0 ──────► S1 ──────► S10 ──────► S101  (treffer=1)
    ▲ \0       \1         \0  ◄──┐0    │1
    └──┘      (bleibt S1)  └► S0 │      ▼
                                └──────S1
```

**Verilog-Rumpf** (Moore: Ausgang hängt nur vom Zustand ab):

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
    assign treffer = (z == S101);   // Moore: nur vom Zustand abhängig
endmodule
```

**Durchspielen** des Stroms `1 1 0 1 0 1` (Start in `S0`):

| Takt | bit | Zustand vorher | Zustand nachher | treffer (nachher) |
|------|-----|----------------|-----------------|-------------------|
| 1 | 1 | S0 | S1 | 0 |
| 2 | 1 | S1 | S1 | 0 |
| 3 | 0 | S1 | S10 | 0 |
| 4 | 1 | S10 | **S101** | **1** |
| 5 | 0 | S101 | S10 | 0 |
| 6 | 1 | S10 | **S101** | **1** |

Zwei Treffer: bei „1**101**" (Takt 4) und überlappend bei „101**01**" (Takt 6). ✓

---

## Gruppe D – FPGA-Grundlagen

### UE1.8 – Eine LUT4 füllen *(mittel)*

**Aufgabe.** Eine **LUT4** im GW2AR hat 4 Eingänge (`a,b,c,d`) und ist nichts
anderes als eine Tabelle mit 16 gespeicherten Ergebnisbits (das „INIT-Wort").
Realisiere die Funktion `y = (a AND b) OR (c AND NOT d)`.
Welchen 16-Bit-INIT-Wert bekommt die LUT, wenn der Tabellenindex
`i = d·8 + c·4 + b·2 + a` ist (`a` = niederwertigstes Bit)?

**Lösung.**

💡 Dass eine LUT eine frei befüllbare Wahrheitstabelle *ist*, steht in
[Kapitel 2](02-fpga-grundlagen.md); die Zelle im GW2AR in
[H1](H1-hardware-fpga-detail.md).

Für jede der 16 Eingangskombinationen `y` ausrechnen. Das INIT-Wort ist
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

Das INIT-Wort liest man von **Index 15 (MSB) bis Index 0 (LSB)**:

```
   i:    15 14 13 12 11 10  9  8  7  6  5  4  3  2  1  0
   y:     1  0  0  0  1  0  0  0  1  1  1  1  1  0  0  0
         └──── 1000 ──┘└── 1000 ─┘└── 1111 ─┘└── 1000 ─┘
             = 8          = 8        = F        = 8
```

→ **INIT = `0b1000_1000_1111_1000` = `0x88F8`**.

Genau dieses 16-Bit-Wort schreibt der Bitstream in die eine LUT4-Zelle. „Programmie­
ren" eines FPGAs heißt an der Basis: solche Tabellen (und die Verdrahtung dazwischen)
mit Bits füllen.

---

### UE1.9 – fmax, kritischer Pfad, BRAM vs. DSP *(mittel)*

**Aufgabe.**
1. Das Board läuft mit **27 MHz**. Wie lang ist eine Taktperiode (in ns)?
2. Ein Design meldet einen **kritischen Pfad von 26 ns**. Wie hoch ist `fmax`?
   Besteht das Timing bei 27 MHz?
3. Ein (hypothetischer) Umbau treibt den kritischen Pfad auf **40 ns**. Was ist nun
   `fmax`, und was bedeutet das fürs Board?
4. Du brauchst (a) eine 32×32-Bit-Multiplikation in einem Takt, (b) einen 4-KB-
   Programmspeicher. Welche FPGA-Ressource nimmst du je – **BRAM** oder **DSP**?

**Lösung.**

💡 Periode, kritischer Pfad und `fmax` (mit der echten nextpnr-Zeile): [G5](G5-pipelining-timing.md);
BRAM/DSP-Blöcke des GW2AR: [H1](H1-hardware-fpga-detail.md), Multiplizierer im DSP:
[Kapitel 8](08-m-extension.md).

*(1)* `T = 1 / f = 1 / 27·10⁶ Hz ≈ 37 ns`. (Merkhilfe: `1000 ns / 27 ≈ 37 ns`.)

*(2)* `fmax = 1 / t_krit = 1 / 26 ns ≈ 38,5 MHz`. Da `fmax (≈38 MHz) > 27 MHz`
(Zieltakt), **besteht** das Timing mit Reserve – genau diese Aussage liefert die
nextpnr-Zeile `Max frequency ... (PASS at 27.00 MHz)`.

*(3)* `fmax = 1 / 40 ns = 25 MHz`. Jetzt ist `fmax (25 MHz) < 27 MHz` → das Timing
**scheitert**. Der Bitstream ließe sich zwar noch bauen und aufs Board laden, der
Chip arbeitet bei 27 MHz dann aber **unzuverlässig** (Setup-Verletzungen,
sporadische Fehler). Abhilfe: langsamer takten, den Pfad in zwei Takte aufteilen
(pipelinen) oder die Logik vereinfachen.

*(4)*
- **(a) Multiplikation** → **DSP-Block** (`MULT36X36`). Er rechnet ein 32×32-Produkt
  in einem Takt; in Verilog genügt `a * b`.
- **(b) 4-KB-Speicher** → **BRAM** (Block-RAM). DSP-Blöcke sind Rechenwerke, keine
  Speicher; große Logik-LUT-Register wären Verschwendung. BRAM ist der dedizierte
  getaktete Speicherblock – daraus bauen wir unseren Boot-RAM.

---

## Gruppe E – Verilog

### UE1.10 – Kombinatorisch vs. getaktet, Blocking vs. Non-Blocking *(mittel)*

**Aufgabe.**
1. Was beschreibt `always @(*)`, was `always @(posedge clk)`?
2. Zwei getaktete Blöcke sollen `a` und `b` *tauschen*. Welcher der folgenden tut
   das korrekt – und warum der andere nicht?

```verilog
// Variante 1                        // Variante 2
always @(posedge clk) begin          always @(posedge clk) begin
    a = b;                               a <= b;
    b = a;                               b <= a;
end                                  end
```
3. Faustregel, wann man `=` und wann `<=` nimmt?

**Lösung.**

💡 Die beiden `always`-Formen und die Zuweisungsarten: [Kapitel 3](03-verilog-crashkurs.md).

*(1)*
- `always @(*)` beschreibt **kombinatorische** Logik: Der Block wird „neu
  ausgewertet", sobald sich irgendein Eingang ändert. Er wird zu reinem Gatternetz
  (keine Flipflops). Typisch: Dekoder, ALU-Rechenwerk.
- `always @(posedge clk)` beschreibt **getaktete** Logik: Zuweisungen werden erst
  **zur steigenden Taktflanke** wirksam. Jedes so beschriebene Register wird ein
  Flipflop.

*(2)* **Variante 2 (`<=`) tauscht korrekt.** `<=` ist *non-blocking*: Erst werden
**alle rechten Seiten gleichzeitig** mit den *alten* Werten gelesen, dann alle
linken geschrieben. Also `a` bekommt das alte `b` und `b` das alte `a` → Tausch ✓.

**Variante 1 (`=`) tauscht nicht.** `=` ist *blocking*: Die Zeilen laufen
nacheinander ab. Nach `a = b` enthält `a` bereits den `b`-Wert; `b = a` schreibt
diesen gerade kopierten Wert zurück → **beide Register werden gleich** (`b`), der
alte `a`-Wert ist verloren.

```
   Start:  a=3, b=7
   Var.1:  a = b → a=7 ;  b = a → b=7     ⇒ a=7, b=7   ✗
   Var.2:  a<=b, b<=a (gleichzeitig, alte Werte) ⇒ a=7, b=3  ✓
```

*(3)* **Faustregel:** In `always @(posedge clk)` (getaktet) **immer `<=`**; in
`always @(*)` (kombinatorisch) **immer `=`**. Mischen führt zu den häufigsten
Simulations-/Synthese-Diskrepanzen überhaupt.

---

## Gruppe F – RISC-V-ISA und Befehlskodierung

### UE1.11 – Befehlsformate und ABI-Registernamen *(leicht)*

**Aufgabe.**
1. Ordne zu, welches Format welche Befehlsart kodiert: R, I, S, B, U, J.
2. Welche ABI-Namen tragen `x0`, `x1`, `x2`, `x10`? Wofür stehen sie?

**Lösung.**

💡 Die sechs Formate und die ABI-Namen: [Kapitel 6](06-riscv-isa.md), Übersicht in
[A](A-befehlsreferenz.md).

*(1)*

| Format | Kodiert typischerweise | Beispiele |
|--------|------------------------|-----------|
| **R** | Register-Register-Rechnen | `add`, `sub`, `and`, `mul` |
| **I** | Rechnen mit Immediate, Laden, `jalr` | `addi`, `lw`, `jalr` |
| **S** | Speichern (Store) | `sw`, `sb` |
| **B** | bedingte Sprünge (Branch) | `beq`, `bne`, `blt` |
| **U** | 20-Bit-Oberwert | `lui`, `auipc` |
| **J** | unbedingter weiter Sprung | `jal` |

*(2)*

| Register | ABI-Name | Bedeutung |
|----------|----------|-----------|
| `x0` | `zero` | fest verdrahtet 0 (Schreiben verpufft) |
| `x1` | `ra` | *return address* (Rücksprungadresse, von `jal`/`jalr` gesetzt) |
| `x2` | `sp` | *stack pointer* |
| `x10` | `a0` | erstes Argument / erster Rückgabewert |

`x0` ist der Trick, mit dem viele Pseudobefehle funktionieren: `mv rd, rs` ist in
Wahrheit `addi rd, rs, 0`, und `nop` ist `addi x0, x0, 0`.

---

### UE1.12 – `addi` von Hand kodieren *(mittel)* — HANDKODIEREN

**Aufgabe.** Kodiere `addi x5, x6, 10` zu einem 32-Bit-Hexwort. Baue die Felder des
I-Formats einzeln auf.

**Lösung.**

💡 Das I-Format und die Feldgrenzen: [Kapitel 6](06-riscv-isa.md), vollständige
Encodings in [BR](BR-befehlsliste-vollstaendig.md).

**I-Format:**

```
   31                20 19   15 14 12 11   7 6      0
  ┌────────────────────┬───────┬─────┬──────┬────────┐
  │   imm[11:0]         │ rs1   │ f3  │  rd  │ opcode │
  └────────────────────┴───────┴─────┴──────┴────────┘
```

Felder für `addi x5, x6, 10`:

| Feld | Wert | binär |
|------|------|-------|
| `imm[11:0]` = 10 | 10 | `0000 0000 1010` (12 Bit) |
| `rs1` = x6 | 6 | `00110` (5 Bit) |
| `funct3` (ADDI) | 0 | `000` (3 Bit) |
| `rd` = x5 | 5 | `00101` (5 Bit) |
| `opcode` (OP-IMM) | `0x13` | `0010011` (7 Bit) |

Aneinanderreihen (von Bit 31 nach 0):

```
   000000001010 00110 000 00101 0010011
   └─ imm ────┘ └rs1┘ └f3┘└ rd┘ └opcode┘
```

In Vierergruppen von links:

```
   0000 0000 1010 0011 0000 0010 1001 0011
     0    0    A    3    0    2    9    3
```

→ **`addi x5, x6, 10` = `0x00A30293`**.

Probe der Felder: `0x...0293` endet auf `0010011` ✓ (OP-IMM), `funct3=000` ✓,
`imm`-Feld `0x00A = 10` ✓.

---

### UE1.13 – `add` und `sw` von Hand kodieren *(mittel)* — HANDKODIEREN

**Aufgabe.** Kodiere
1. `add x1, x2, x3` (R-Format) und
2. `sw x11, 12(x2)` (S-Format)
jeweils zu 32-Bit-Hex.

**Lösung.**

💡 R- und S-Format, die zerstückelte Store-Immediate: [Kapitel 6](06-riscv-isa.md),
[BR](BR-befehlsliste-vollstaendig.md).

*(1) `add x1, x2, x3` – R-Format:*

```
   31      25 24  20 19  15 14 12 11  7 6     0
  ┌──────────┬──────┬──────┬─────┬─────┬───────┐
  │ funct7   │ rs2  │ rs1  │ f3  │ rd  │opcode │
  └──────────┴──────┴──────┴─────┴─────┴───────┘
```

| Feld | Wert | binär |
|------|------|-------|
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

→ **`add x1, x2, x3` = `0x003100B3`**. (Hinweis: `sub` wäre identisch, aber mit
`funct7 = 0100000` → `0x403100B3`.)

*(2) `sw x11, 12(x2)` – S-Format:* Hier wird die **Immediate zerstückelt** –
`imm[11:5]` oben, `imm[4:0]` unten. `imm = 12 = 0000 0000 1100`, also
`imm[11:5] = 0000000`, `imm[4:0] = 01100`.

```
   31      25 24  20 19  15 14 12 11   7 6     0
  ┌──────────┬──────┬──────┬─────┬──────┬───────┐
  │imm[11:5] │ rs2  │ rs1  │ f3  │imm4:0│opcode │
  └──────────┴──────┴──────┴─────┴──────┴───────┘
```

| Feld | Wert | binär |
|------|------|-------|
| `imm[11:5]` | 0 | `0000000` |
| `rs2` = x11 (Quelle) | 11 | `01011` |
| `rs1` = x2 (Basis) | 2 | `00010` |
| `funct3` (SW) | 2 | `010` |
| `imm[4:0]` = 12 | 12 | `01100` |
| `opcode` (STORE) | `0x23` | `0100011` |

```
   0000000 01011 00010 010 01100 0100011
   → 0000 0000 1011 0001 0010 0110 0010 0011
     = 0x00B12623
```

→ **`sw x11, 12(x2)` = `0x00B12623`**. Merke: Bei `sw` ist `rs2` die *gespeicherte*
Quelle und `rs1` die *Basisadresse* – kein `rd`, deshalb die geteilte Immediate.

---

### UE1.14 – `beq` mit negativem Offset kodieren *(anspruchsvoll)* — HANDKODIEREN

**Aufgabe.** Eine Schleife springt rückwärts. An Adresse `0x0000_0020` steht
`beq x5, x6, LABEL`, und `LABEL` liegt bei `0x0000_0018`. Kodiere den Befehl zu
32-Bit-Hex. Achte auf das B-Format und sein verschachteltes Immediate.

**Lösung.**

💡 Das B-Format kodiert `imm[12|10:5]` und `imm[4:1|11]` getrennt, und das Bit
`imm[0]` ist immer 0 (Sprungziele sind 2-Byte-ausgerichtet): [Kapitel 6](06-riscv-isa.md),
[BR](BR-befehlsliste-vollstaendig.md).

**Schritt 1 – Offset berechnen.** Branches sind **PC-relativ**:

```
   offset = Ziel − aktueller PC = 0x18 − 0x20 = −8
```

**Schritt 2 – −8 als 13-Bit-Zweierkomplement** (das B-Immediate reicht von Bit 12
bis Bit 1, Bit 0 ist implizit 0):

```
   +8  (13 Bit): 0 0000 0000 1000
   −8          : 1 1111 1111 1000
                 └ Bit12          └ Bit0 (=0)
```

Felder herausziehen: `imm[12]=1`, `imm[11]=1`, `imm[10:5]=111111`,
`imm[4:1]=1100`.

**Schritt 3 – ins B-Format einsetzen:**

```
   31  30     25 24  20 19  15 14 12 11    8   7    6     0
  ┌───┬─────────┬──────┬──────┬─────┬────────┬─────┬───────┐
  │b12│imm[10:5]│ rs2  │ rs1  │ f3  │imm[4:1]│b11  │opcode │
  └───┴─────────┴──────┴──────┴─────┴────────┴─────┴───────┘
```

| Feld | Wert | binär |
|------|------|-------|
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

**Gegenprobe (Vorwärtssprung).** Wäre das Ziel `+16` entfernt (`offset = +16`), dann
`imm = 0 0000 0001 0000`: `imm[12]=0, imm[11]=0, imm[10:5]=000000, imm[4:1]=1000`
→ `0x00628863`. Man sieht: Das obere Byte `0x00` vs. `0xFE` trägt das Vorzeichen des
Sprungs – genau dafür ist das oberste Immediate-Bit da.

---

## Gruppe G – Der eigene Kern

### UE1.15 – Mehrzyklen-FSM: wie viele Takte? *(mittel)*

**Aufgabe.** Unser Kern ist **mehrzyklig** mit der FSM
`S_FETCH → S_FWAIT → S_EXEC → (S_LWAIT / S_SWAIT) → S_FETCH`.
1. Wie viele Takte braucht grob ein `add`, ein `lw`?
2. Die M-Extension: wie viele Takte kostet `mul`, wie viele `div`? Warum der
   Unterschied?
3. Was macht `amoswap.w` bzw. das Paar `lr.w`/`sc.w` im Datenpfad besonders?

**Lösung.**

💡 Die FSM und ihre Zustände: [Kapitel 7](07-rv32i-kern.md); Multiplizierer/Dividierer:
[Kapitel 8](08-m-extension.md); Atomics: [Kapitel 9](09-a-extension.md).

*(1)*
- **`add`:** durchläuft `FETCH → FWAIT → EXEC` → zurück zu FETCH. Das sind
  **3 Zustände**, also grob **3 Takte** (plus etwaige Speicher-Wartetakte beim
  Holen).
- **`lw`:** zusätzlich `S_LWAIT`, um auf die Daten zu warten:
  `FETCH → FWAIT → EXEC → LWAIT` → **4 Takte** (mehr, falls der Speicher langsam
  quittiert, z. B. SDRAM).

Kernaussage: Weil es nur *einen* Satz Hardware gibt, schaltet die FSM ihn Takt für
Takt um – nicht jeder Befehl ist gleich schnell.

*(2)*
- **`mul`:** **1 Takt** im Rechenwerk. Die Synthese bildet `x_rs1 * x_rs2` auf einen
  **DSP-Block** (`MULT36X36`) ab, der das 64-Bit-Produkt in einem Takt liefert.
- **`div`:** **~32 Takte**. Es gibt keinen Divisions-DSP; der Kern rechnet
  iterativ (restoring division) im Zustand `S_DIV` – **ein Takt pro Ergebnisbit**,
  also 32 für ein 32-Bit-Resultat.
- **Warum:** Multiplizieren lässt sich mit viel paralleler Hardware (dem DSP) in
  einem Rutsch erledigen; Division ist von Natur aus seriell (jede Stelle hängt vom
  Rest der vorigen ab), wie die schriftliche Division auf Papier.

*(3)* `amoswap.w` ist eine **unteilbare** Lese-Ändere-Schreibe-Folge: Der Kern
durchläuft dafür eigene Zustände (`S_AMO_LD` lädt das alte Wort, `S_AMO_ST` schreibt
das neue zurück), ohne dass dazwischen ein anderer Zugriff den Bus bekommt. Bei
`lr.w`/`sc.w` merkt sich der Kern eine **Reservierung** auf die geladene Adresse;
`sc.w` schreibt nur, wenn die Reservierung noch gilt (Erfolg → 0, Misserfolg → 1,
ohne zu schreiben). Beides ist die Hardware-Basis für Locks – wichtig, sobald mehr
als ein Hart um Speicher konkurriert.

---

### UE1.16 – Traps, CLINT-Timer und SoC-Adressdekodierung *(mittel)*

**Aufgabe.**
1. Welcher `mcause`-Code steht nach (a) `ecall` aus U-Mode, (b) `ecall` aus S-Mode,
   (c) einem illegalen Befehl, (d) einem Maschinen-Timer-Interrupt?
2. Der `mtime`-Zähler läuft mit **27 MHz** (+1 pro Takt). Auf welchen Wert musst du
   `mtimecmp` setzen, damit der Timer in genau **1 ms** bzw. **in 10 ms** feuert
   (ausgehend von `mtime = T`)?
3. Die CPU legt die Adresse `0x8020_503C` an. Welcher SoC-Baustein antwortet – und
   warum? Und `0x0200_0008`?

**Lösung.**

💡 `mcause`-Codes und der Trap-Ablauf: [Kapitel 10](10-privilegien-csr-traps.md);
CLINT `mtime`/`mtimecmp`: [Kapitel 12](12-clint-plic.md); die Bus-Fabric und
Adresskarte: [Kapitel 14](14-soc-top.md).

*(1)* Das oberste Bit von `mcause` trennt **Interrupt (1)** von **Ausnahme (0)**:

| Ereignis | mcause |
|----------|--------|
| (a) `ecall` aus U-Mode | `8` |
| (b) `ecall` aus S-Mode | `9` (das ist der Draht zur SBI) |
| (c) illegaler Befehl | `2` |
| (d) Maschinen-Timer-Interrupt | `0x8000_0007` (Bit 31 = Interrupt, Code 7 = Timer) |

*(2)* 27 MHz → **27000 Takte = 1 ms** (27·10⁶ / 1000). Also:

```
   1 ms : mtimecmp = T + 27000      (= T + 0x6978)
   10 ms: mtimecmp = T + 270000     (= T + 0x41EB0)
```

⚠️ Nach dem Schreiben muss `mtime` erst *über* `mtimecmp` steigen; vergisst man die
Rechnung und setzt einen zu kleinen Wert (`≤ mtime`), feuert der Timer sofort wieder
– die klassische Dauerzündung ([Kapitel 12](12-clint-plic.md)).

*(3)* Die Bus-Fabric dekodiert nach oberen Adressbits:
- `0x8020_503C`: **Bit 31 = 1** → der Zugriff geht an den **SDRAM** (über den
  Adapter). (Es ist genau die physische Adresse aus UE1.17 unten.)
- `0x0200_0008`: exakte Treffer­adresse des **UART** (Senderegister). Boot-RAM
  läge bei `0x0000_00xx` (`< BRAM_BYTES`), CLINT bei `0x0200_4000`/`0x0200_BFF8`.

---

### UE1.17 – Sv32-Seitenlauf von Hand *(anspruchsvoll)* — DURCHRECHNEN

**Aufgabe.** Übersetze die virtuelle Adresse **`0x0100_703C`** (S-Mode,
Lese-/Schreibzugriff) nach physisch. Gegeben:
- `satp` zeigt auf die Wurzeltabelle bei physisch **`0x8000_0000`**, Modus Sv32.
- Der Wurzeleintrag für diese Adresse ist ein **Zeiger** auf eine zweite Tabelle bei
  physisch **`0x8000_1000`**.
- Der Blatt-Eintrag bildet auf die physische Seite **`0x8020_5000`** ab (Rechte
  V R W A D).

Rechne Schritt für Schritt: Felder zerlegen, beide PTE-Adressen bestimmen, PTEs
bilden, physische Adresse zusammensetzen.

**Lösung.**

💡 Sv32 zerlegt die Adresse in VPN[1] | VPN[0] | Offset; der Walker liest zwei Mal
eine PTE: [Kapitel 11](11-mmu-sv32.md), vollständig durchgerechnet in
[V2](V2-mmu-walk-beispiel.md).

**Schritt 0 – Adresse zerlegen** (Offset 12 Bit, VPN[0] und VPN[1] je 10 Bit):

```
   0x0100703C = 0000 0001 0000 0000 0111 0000 0011 1100
                └──── VPN[1] ───┘└──── VPN[0] ──┘└─ Offset ─┘
                   Bits 31..22      Bits 21..12    Bits 11..0
```

- **VPN[1]** = `0x0100703C >> 22` = **4**
- **VPN[0]** = `(0x0100703C >> 12) & 0x3FF` = `0x1007 & 0x3FF` = **7**
- **Offset** = `0x0100703C & 0xFFF` = **`0x03C`** (bleibt unverändert!)

**Schritt 1 – Wurzeltabelle aus `satp`.** Basis = `0x8000_0000`. (`satp` hätte
den Wert `(1<<31) | (0x80000000 >> 12) = 0x8008_0000`.)

**Schritt 2 – Ebene-1-Eintrag lesen** (Index VPN[1]=4, je Eintrag 4 Byte):

```
   Adresse = Wurzelbasis + VPN[1]·4 = 0x8000_0000 + 4·4
           = 0x8000_0000 + 0x10 = 0x8000_0010
```

Dort steht der **Zeiger** auf die 2. Tabelle (`0x8000_1000`):

```
   PTE1 = (0x80001000 >> 12) << 10 | V
        = 0x80001 << 10 | 1 = 0x2000_0401
```

Prüfung: V=1 ✓, R=W=X=0 → **Zeiger**, nicht Blatt. Nächste Tabelle:
`(0x20000401 >> 10) << 12 = 0x8000_1000` ✓.

**Schritt 3 – Ebene-2-Eintrag lesen** (Index VPN[0]=7):

```
   Adresse = 0x8000_1000 + VPN[0]·4 = 0x8000_1000 + 7·4
           = 0x8000_1000 + 0x1C = 0x8000_101C
```

Dort das **Blatt** auf Seite `0x8020_5000` mit Rechten V|R|W|A|D
(`1|2|4|64|128 = 0xC7`):

```
   PTE2 = (0x80205000 >> 12) << 10 | 0xC7
        = 0x80205 << 10 | 0xC7 = 0x2008_14C7
```

Prüfung: V=1 ✓, R/W gesetzt → **Blatt**, Rechte passen für Lesen/Schreiben in
S-Mode ✓, A=1 → kein Rückschreiben nötig. Physische Seite:
`(0x200814C7 >> 10) << 12 = 0x8020_5000`.

**Schritt 4 – physische Adresse zusammensetzen** (Seite + unveränderter Offset):

```
   PA = 0x8020_5000 | 0x03C = 0x8020_503C
```

**Ergebnis:** `0x0100_703C` (virtuell) → **`0x8020_503C`** (physisch).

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

(Diese physische Adresse landet, da Bit 31 = 1, in UE1.16 beim **SDRAM**.)

---

## Gruppe H – Multicore und Simulation

### UE1.18 – CPI/MIPS abschätzen, und warum „grün in iverilog" nicht „läuft am Board" heißt *(anspruchsvoll)*

**Aufgabe.**
1. Unser Kern braucht im Schnitt **5 Takte pro Befehl** (CPI = 5) und läuft mit
   **27 MHz**. Wie viele Befehle pro Sekunde (grob, in MIPS) schafft ein Hart?
2. Ein **Dual-Core** (zwei identische Harts) teilt sich denselben Speicherbus.
   Verdoppelt sich die Rechenleistung wirklich? Begründe.
3. Ein Testbench läuft in **iverilog** fehlerfrei durch (Wellenform „grün"), aber auf
   dem Board **hängt** das Design. Nenne drei typische Ursachen.

**Lösung.**

💡 Mehrzyklen und CPI: [Kapitel 7](07-rv32i-kern.md), [G5](G5-pipelining-timing.md);
der Dual-Core: [MC](MC-multicore-variante.md); Simulieren vs. reale Hardware:
[G17](G17-digitale-signale.md), [Kapitel 14](14-soc-top.md).

*(1)* Befehle pro Sekunde = Takt / CPI:

```
   IPS = 27·10⁶ Hz / 5 = 5,4·10⁶  ≈ 5,4 MIPS
```

Ein einzelner Hart schafft also grob **5,4 Millionen Befehle pro Sekunde**. (Zum
Vergleich: Eine Pipeline mit CPI ≈ 1 wäre bei gleichem Takt rund 5× schneller –
dafür aber mit kürzerem kritischem Pfad erkauft, siehe [G5](G5-pipelining-timing.md).)

*(2)* **Nein, nicht ganz das Doppelte.** Zwei Harts könnten rechnerisch 2× so viele
Befehle ausführen, aber sie **teilen sich einen Speicherbus**. Will Core A gerade
laden, während Core B auch zugreifen muss, wartet einer – die Fabric serialisiert
die Zugriffe. Reale Beschleunigung < 2×, abhängig davon, wie oft beide gleichzeitig
auf den Bus wollen (Speicher-Contention). Deshalb sind Atomics
([Kapitel 9](09-a-extension.md)) und eine faire Bus-Arbitrierung nötig, sobald zwei
Harts dieselben Daten anfassen.

*(3)* „Grün in der Simulation, tot am Board" hat fast immer eine der folgenden
Ursachen – die Simulation kennt die *Physik* nicht:

| Ursache | Warum iverilog es nicht sieht |
|---------|-------------------------------|
| **Timing verletzt** (`fmax < 27 MHz`) | iverilog simuliert *funktional*, ohne Gatterlaufzeiten – ein zu langer kritischer Pfad fällt erst am echten Chip auf ([G5](G5-pipelining-timing.md)). |
| **Takt/Reset real anders** (PLL nicht eingerastet, Reset asynchron losgelassen) | In der Simulation ist der Takt ideal und der Reset synchron; am Board brauchst du einen sauberen Reset-Synchronisierer ([G17](G17-digitale-signale.md)). |
| **Metastabilität an asynchronen Eingängen** (Taster, UART-RX) | Simuliert sind alle Wechsel „flankensauber"; real muss man über zwei FFs synchronisieren, sonst kippt ein FF unkontrolliert ([G17](G17-digitale-signale.md)). |

Weitere Klassiker: ein Speichermodell in der Testbench, das schneller/idealer
quittiert als der echte SDRAM, oder Pin-Zuweisungen (Constraints), die nur am Board
existieren. **Merksatz:** Die Simulation beweist die *Logik*, nicht die *Elektronik*
– beides muss stimmen.

---

*Ende der Übungen zu Band 1. Wer alle 18 Aufgaben ohne Blick auf die Lösung
durchrechnen kann, hat den Weg vom Transistor zur fertigen CPU wirklich verstanden.*
