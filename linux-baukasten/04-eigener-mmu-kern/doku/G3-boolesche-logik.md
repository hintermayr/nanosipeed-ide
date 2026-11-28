# G3 – Boolesche Algebra und Schaltnetze

In [Kapitel 2](02-fpga-grundlagen.md) haben wir gesehen, dass eine LUT4 *jede*
logische Funktion von vier Eingängen realisiert – als 16-Bit-Tabelle. Aber *welche*
Funktion soll da hinein? Und warum reichen zwei, drei einfache Grundgatter aus, um
einen ganzen Prozessor zu bauen? Dieses Kapitel liefert die **Theorie unter dem
Verilog**: die boolesche Algebra und die Schaltnetze (kombinatorische Logik), die
daraus entstehen. [Kapitel 3](03-verilog-crashkurs.md) hat gezeigt, *wie* man das in
Verilog hinschreibt – hier verstehen wir, *was* dabei eigentlich beschrieben wird.

> **Merksatz:** Ein Schaltnetz hat **kein Gedächtnis**. Sein Ausgang hängt nur von
> den *aktuellen* Eingängen ab – nicht von der Vergangenheit. Alles, was sich etwas
> merkt (Register, Zähler), kommt erst mit dem Takt in [Kapitel G4](G4-flipflops-fsm.md).

## G3.1 Zwei Werte, drei Verknüpfungen

Digitale Logik kennt nur **zwei Werte**: 0 und 1 (falsch und wahr, Low und High).
Das ist die ganze Grundlage – aus diesen zwei Werten und drei Verknüpfungen entsteht
alles Weitere. Die drei Grundverknüpfungen der **booleschen Algebra** (nach George
Boole, 1854):

| Name  | Symbol (Math.) | Verilog | Umgangssprache                         |
|-------|----------------|---------|----------------------------------------|
| NICHT | ¬A, Ā          | `~a`    | „nicht A" – dreht den Wert um          |
| UND   | A · B, A ∧ B   | `a & b` | „A und B" – nur 1, wenn **beide** 1    |
| ODER  | A + B, A ∨ B   | `a \| b`| „A oder B" – 1, wenn **mindestens** eins 1 |

⚠️ **Verwechslungsgefahr.** In der booleschen Algebra ist `+` das **ODER** und `·`
das **UND** – nicht die Rechenarithmetik! `1 + 1 = 1` (ODER), nicht 2. Das `+` für
echte Addition (mit Übertrag) kommt erst beim Addierer in G3.8. Wir schreiben hier
meist UND/ODER/NICHT aus, um Verwechslungen zu vermeiden.

Die vollständige Definition steckt in den **Wahrheitstabellen** – sie listen für
*jede* Eingangskombination den Ausgang auf:

```
   NICHT        UND            ODER
   A │ Ā      A B │ A·B      A B │ A+B
   ──┼──      ────┼────      ────┼────
   0 │ 1      0 0 │  0       0 0 │  0
   1 │ 0      0 1 │  0       0 1 │  1
              1 0 │  0       1 0 │  1
              1 1 │  1       1 1 │  1
```

Aus diesen drei Grundgattern leiten sich die im Chip allgegenwärtigen **NAND**,
**NOR** und vor allem **XOR** (Exklusiv-Oder) ab:

| A | B | NAND (¬(A·B)) | NOR (¬(A+B)) | XOR (A⊕B) | XNOR |
|---|---|:-------------:|:------------:|:---------:|:----:|
| 0 | 0 |       1       |      1       |     0     |  1   |
| 0 | 1 |       1       |      0       |     1     |  0   |
| 1 | 0 |       1       |      0       |     1     |  0   |
| 1 | 1 |       0       |      0       |     0     |  1   |

💡 **Hintergrund – warum NAND „universell" ist.** Mit *nur* NAND-Gattern kann man
jede denkbare Logik bauen (NAND ist ein „vollständiges" Gatter). Reale Chips nutzen
das aus; unser FPGA geht einen Schritt weiter und füllt gleich eine ganze LUT4 mit
der fertigen Tabelle (siehe [Kapitel 2](02-fpga-grundlagen.md)). **XOR** ist der
Star unter den abgeleiteten Gattern: Es ist genau dann 1, wenn die Eingänge
*verschieden* sind – das Herz jedes Addierers und jeder Prüfsumme.

## G3.2 Die Gesetze: Rechnen mit 0 und 1

Boolesche Ausdrücke kann man – wie in der Schulalgebra – **umformen**. Das ist
nicht akademischer Luxus: Jede Umformung, die einen Ausdruck *kürzer* macht,
spart später **Gatter** (und damit LUTs, Fläche, Verzögerung). Die wichtigsten
Gesetze:

| Gesetz           | UND-Form                      | ODER-Form                     |
|------------------|-------------------------------|-------------------------------|
| Neutralelement   | A · 1 = A                     | A + 0 = A                     |
| Dominanz         | A · 0 = 0                     | A + 1 = 1                     |
| Idempotenz       | A · A = A                     | A + A = A                     |
| Komplement       | A · Ā = 0                     | A + Ā = 1                     |
| Kommutativ       | A · B = B · A                 | A + B = B + A                 |
| Assoziativ       | (A·B)·C = A·(B·C)             | (A+B)+C = A+(B+C)             |
| Distributiv      | A·(B+C) = A·B + A·C           | A+(B·C) = (A+B)·(A+C)         |
| Absorption       | A · (A+B) = A                 | A + (A·B) = A                 |
| Doppelte Negation| ¬(¬A) = A                     | —                             |

📐 **Beispiel – Absorption spart ein Gatter.** Der Ausdruck `A + (A·B)` sieht nach
zwei Gattern aus (ein UND, ein ODER). Aber:

```
   A + (A·B) = A·1 + A·B      (Neutralelement: A = A·1)
             = A·(1 + B)      (Distributiv, A ausklammern)
             = A·1            (Dominanz: 1 + B = 1)
             = A              (Neutralelement)
```

Das ganze `(A·B)` ist überflüssig – `B` spielt keine Rolle. Zwei Gatter werden zu
*null* Gattern. Genau solche Vereinfachungen macht der Synthese-Schritt der
Toolchain automatisch, und genau deshalb lohnt es sich, den Mechanismus zu kennen.

## G3.3 De Morgan – das wichtigste Werkzeug

Zwei Gesetze verdienen eigene Aufmerksamkeit, weil man sie *ständig* braucht: die
**Gesetze von De Morgan**. Sie verbinden UND und ODER über die Negation:

> **De Morgan:**
> ¬(A · B) = Ā + B̄    („nicht (A und B)" = „nicht A oder nicht B")
> ¬(A + B) = Ā · B̄    („nicht (A oder B)" = „nicht A und nicht B")

In Worten: Man darf eine Negation „nach innen ziehen", wenn man dabei **jedes
UND zu ODER macht (und umgekehrt)** und jeden Term einzeln negiert. Probe per
Wahrheitstabelle für die erste Form:

| A | B | A·B | ¬(A·B) | Ā | B̄ | Ā + B̄ |
|---|---|:---:|:------:|:-:|:-:|:-----:|
| 0 | 0 |  0  |   1    | 1 | 1 |   1   |
| 0 | 1 |  0  |   1    | 1 | 0 |   1   |
| 1 | 0 |  0  |   1    | 0 | 1 |   1   |
| 1 | 1 |  1  |   0    | 0 | 0 |   0   |

Die Spalten `¬(A·B)` und `Ā + B̄` sind **identisch** – die Regel stimmt.

💡 **Warum das so nützlich ist.** De Morgan erlaubt, eine Schaltung aus einer
Gatterart in eine andere umzubauen. Hat ein Chip nur NAND-Gatter billig verfügbar,
übersetzt man alle UND/ODER nach NAND. In unserem RISC-V-Kern taucht De Morgan
versteckt überall auf: Jedes „ist *nicht* alles Null?" (für den Vergleich auf
Ungleichheit) ist ein negiertes UND über alle Bits.

## G3.4 Von der Wahrheitstabelle zum Ausdruck: die DNF

Bis hierhin sind wir von einem fertigen Ausdruck ausgegangen. In der Praxis ist es
umgekehrt: Man *weiß*, was die Schaltung tun soll (die Wahrheitstabelle), und sucht
den Ausdruck. Das geht **immer** und **mechanisch** über die **disjunktive
Normalform (DNF)**, auch „Summe von Produkten" (SOP).

Das Rezept hat drei Schritte:

1. Nimm jede Zeile der Wahrheitstabelle, in der der Ausgang **1** ist.
2. Bilde für jede solche Zeile ein **UND** über alle Eingänge – jeden Eingang
   negiert, wenn er in dieser Zeile 0 ist (ein solches Voll-UND heißt **Minterm**).
3. Verbinde alle diese Minterme mit **ODER**.

📐 **Beispiel – die XOR-Funktion aus der Tabelle gewinnen.** XOR ist 1 in den
Zeilen `01` und `10`:

```
   A B │ Y        Zeile A=0,B=1 →  Minterm  Ā·B
   ────┼──        Zeile A=1,B=0 →  Minterm  A·B̄
   0 0 │ 0
   0 1 │ 1  ◄── Minterm Ā·B      DNF:  Y = (Ā·B) + (A·B̄)
   1 0 │ 1  ◄── Minterm A·B̄
   1 1 │ 0
```

Das ist die bekannte Definition von XOR: „A und B verschieden". Der Weg dahin war
aber rein mechanisch – man braucht keine Eingebung, nur die Tabelle. **Jede**
Wahrheitstabelle lässt sich so in einen Ausdruck übersetzen, und damit in eine
Schaltung aus UND-, ODER- und NICHT-Gattern.

⚠️ **Haken.** Die DNF ist korrekt, aber oft **nicht minimal**. Bei einer Funktion
mit acht 1-Zeilen hätte man acht Minterme à mehreren Gattern – viel zu viel. Darum
folgt jetzt die Vereinfachung.

## G3.5 Minimieren mit dem Karnaugh-Veitch-Diagramm

Man *könnte* mit den Gesetzen aus G3.2 so lange umformen, bis es minimal ist – aber
das ist fehleranfällig. Das **Karnaugh-Veitch-Diagramm (KV- oder K-Diagramm)** macht
die Minimierung *sichtbar*. Idee: Man ordnet die Wahrheitstabelle so in ein Gitter,
dass **benachbarte Felder sich in genau einem Bit unterscheiden**. Benachbarte
1-Felder darf man dann zu größeren Blöcken zusammenfassen – und jeder zusammengefasste
Block spart eine Variable.

Der Trick steckt in der **Gray-Code-Reihenfolge** der Spalten/Zeilen: nicht
`00, 01, 10, 11`, sondern `00, 01, 11, 10`. So ändert sich von Nachbar zu Nachbar
immer nur ein Bit.

📐 **Durchgerechnetes Beispiel.** Gesucht ist die Minimalform von

```
   Y = (Ā·B̄·C) + (Ā·B·C) + (A·B̄·C) + (A·B·C)
```

Das sind vier Minterme – der naive Aufbau bräuchte vier UND-Gatter mit je drei
Eingängen plus ein ODER. Wir tragen die 1-en in ein K-Diagramm für drei Variablen
ein (Spalten = A,B im Gray-Code, Zeilen = C):

```
             A B
          00   01   11   10
        ┌────┬────┬────┬────┐
   C=0  │ 0  │ 0  │ 0  │ 0  │
        ├────┼────┼────┼────┤
   C=1  │ 1  │ 1  │ 1  │ 1  │   ◄── ganze untere Zeile ist 1
        └────┴────┴────┴────┘
```

Alle vier 1-en liegen in **einer Zeile**: der Zeile `C=1`. In dieser Zeile sind
**A und B in allen Kombinationen vertreten** – sie spielen also keine Rolle. Was
übrig bleibt, ist allein die Bedingung der Zeile:

```
   Y = C
```

Aus vier Mintermen (rund 13 Gatter-Eingänge) wird ein **einziger Draht**. Die Probe:
In der Ausgangsformel ist `Y` immer dann 1, wenn `C=1` ist – egal was A und B tun.
Genau das sagt `Y = C`.

💡 **Die Fass-Regel.** Ein Block im K-Diagramm darf nur **Rechtecke der Größe
1, 2, 4, 8 …** (Zweierpotenzen) umfassen, und er darf über die Ränder „umlaufen"
(das Diagramm ist wie ein Torus). Jede **Verdopplung** der Blockgröße **eliminiert
eine Variable**. Ziel: die 1-en mit **möglichst wenigen, möglichst großen** Blöcken
überdecken.

⚠️ **Wann man das von Hand macht.** Bis vier Variablen ist das K-Diagramm Gold wert
– zum Verstehen *und* zum Nachrechnen. Darüber hinaus übernimmt der Synthese-Schritt
der Toolchain (siehe [Kapitel 4](04-toolchain.md)) die Minimierung mit Algorithmen
(Quine-McCluskey, Espresso) für Dutzende Variablen. Das Prinzip bleibt dasselbe:
*weniger Terme → weniger Gatter → kleiner und schneller.*

## G3.6 Die kombinatorischen Grundbausteine

Aus UND/ODER/NICHT setzt man ein kleines Sortiment **Standard-Schaltnetze** zusammen,
die in jedem Prozessor wiederkehren. Wer diese vier kennt, erkennt sie überall im
Kern wieder.

### Der Multiplexer (MUX) – der Umschalter

Ein **Multiplexer** wählt aus mehreren Dateneingängen **einen** aus und legt ihn auf
den Ausgang. Welchen, bestimmen die **Steuerleitungen** (Select). Der einfachste ist
der **2-auf-1-MUX**: zwei Dateneingänge `D0, D1`, ein Select `S`, ein Ausgang `Y`.

```
   Funktion:  S = 0 → Y = D0        Boolescher Ausdruck:
              S = 1 → Y = D1        Y = (S̄ · D0) + (S · D1)

   S │ D1 D0 │ Y            D0 ──►┐
   ──┼───────┼──                  │  2:1   ├──► Y
   0 │  x  0 │ 0            D1 ──►┘  MUX
   0 │  x  1 │ 1                   ▲
   1 │  0  x │ 0                   │
   1 │  1  x │ 1                   S
```

📐 **MUX-Baum – aus kleinen wird groß.** Einen **4-auf-1-MUX** (zwei Select-Bits)
baut man aus drei 2:1-MUX. Die Select-Bits arbeiten in Stufen: `S0` wählt innerhalb
der Paare, `S1` zwischen den Ergebnissen.

```mermaid
graph LR
  D0["D0"] --> M0["2:1 MUX"]
  D1["D1"] --> M0
  D2["D2"] --> M1["2:1 MUX"]
  D3["D3"] --> M1
  M0 --> M2["2:1 MUX"]
  M1 --> M2
  M2 --> Y["Y"]
  S0(["S0"]) -.Stufe 1.-> M0
  S0 -.Stufe 1.-> M1
  S1(["S1"]) -.Stufe 2.-> M2
```

💡 **Der MUX ist das Herz der LUT.** Erinnerst du dich an die LUT4 aus
[Kapitel 2](02-fpga-grundlagen.md)? Eine LUT *ist* im Grunde ein großer Multiplexer:
Die 16 gespeicherten Bits sind die „Dateneingänge", die vier Logik-Eingänge sind die
„Select"-Leitungen, die eines der 16 Bits auf den Ausgang schalten. Ein 16:1-MUX mit
festen Dateneingängen = eine LUT4. Deshalb ist der MUX *der* fundamentale Baustein
des FPGA.

### Der Demultiplexer und der Decoder

Der **Demultiplexer (DEMUX)** ist der MUX rückwärts: *ein* Eingang wird auf *einen von
vielen* Ausgängen durchgeschaltet; die übrigen Ausgänge bleiben 0. Der nahe Verwandte,
der **Decoder**, hat gar keinen Dateneingang – er macht aus einer n-Bit-Zahl genau
*eine* aktive Leitung von 2ⁿ. Ein **2-auf-4-Decoder**:

```
   Eingang │ Ausgänge           Y0 = Ā·B̄     (nur bei 00)
   A1 A0   │ Y3 Y2 Y1 Y0        Y1 = Ā·B      (nur bei 01)
   ────────┼─────────────       Y2 = A·B̄     (nur bei 10)
    0  0   │  0  0  0  1        Y3 = A·B      (nur bei 11)
    0  1   │  0  0  1  0
    1  0   │  0  1  0  0    „Wähle Zeile Nummer AB aus."
    1  1   │  1  0  0  0
```

💡 **Wozu im Prozessor?** Der **Adressdecoder** des SoC ist genau so ein Baustein:
Die oberen Adressbits bestimmen, *welches* Gerät (RAM, UART, Timer …) angesprochen
wird – eine aktive „Chip-Select"-Leitung pro Gerät. Und im Prozessorkern wählt ein
Decoder aus dem Opcode-Feld das richtige Steuersignal. Siehe die Bus-Brücke in
[Kapitel 14](14-soc-top.md).

### Der Encoder

Der **Encoder** ist der Decoder rückwärts: Aus 2ⁿ Eingangsleitungen (von denen eine
aktiv ist) macht er die n-Bit-Nummer der aktiven Leitung. Ein **Prioritäts-Encoder**
regelt den Fall, dass *mehrere* Leitungen zugleich aktiv sind, indem er die mit der
höchsten Priorität nimmt – das braucht man bei **Interrupt-Controllern** („welcher
Interrupt zuerst?").

### Der Komparator

Ein **Komparator** vergleicht zwei Zahlen und meldet `gleich`, `kleiner` oder
`größer`. Das **Gleichheits-Bit** ist besonders elegant: Zwei Bits sind gleich, wenn
ihr **XNOR** 1 ist; zwei Zahlen sind gleich, wenn *alle* Bitpaare gleich sind – also
ein **UND über alle XNORs**:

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

Der „kleiner/größer"-Vergleich ist aufwendiger – er wird meist über eine **Subtraktion**
gelöst (A − B) und schaut aufs Vorzeichen. Das führt uns direkt zur ALU.

## G3.7 Der Addierer – Rechnen aus Gattern

Bevor die ALU kommt, braucht sie ihr Kernstück: den **Addierer**. Eine Binäraddition
pro Stelle liefert eine Summe *und* einen Übertrag (Carry). Der Baustein dafür ist
der **Volladdierer (Full Adder)**: drei Eingänge (`A`, `B`, Übertrag-Herein `Cin`),
zwei Ausgänge (Summe `S`, Übertrag-Hinaus `Cout`).

```
   A B Cin │ Cout S          Summe:  S    = A ⊕ B ⊕ Cin
   ────────┼────────         Carry:  Cout = (A·B) + (Cin·(A⊕B))
    0 0  0 │  0   0
    0 0  1 │  0   1       Die Summe ist ein dreifaches XOR,
    0 1  0 │  0   1       der Übertrag ein "mindestens zwei
    0 1  1 │  1   0       der drei Eingänge sind 1".
    1 0  0 │  0   1
    1 0  1 │  1   0
    1 1  0 │  1   0
    1 1  1 │  1   1
```

Einen **n-Bit-Addierer** baut man, indem man n Volladdierer aneinanderkettet: Das
`Cout` einer Stelle wird zum `Cin` der nächsten (**Ripple-Carry**, „durchrieselnder
Übertrag"):

```
   A3 B3   A2 B2   A1 B1   A0 B0
    │ │     │ │     │ │     │ │
   ┌▼─▼┐   ┌▼─▼┐   ┌▼─▼┐   ┌▼─▼┐
   │FA │◄──│FA │◄──│FA │◄──│FA │◄── Cin=0
   └─┬─┘Cout└─┬─┘   └─┬─┘   └─┬─┘
    S3       S2      S1      S0
```

⚠️ **Der Preis des Durchrieselns.** Das oberste Summenbit kann erst stehen, wenn der
Übertrag durch *alle* Stufen gelaufen ist – der „kritische Pfad" (siehe fmax in
[Kapitel 2](02-fpga-grundlagen.md)) wächst mit der Bitbreite. Schnellere Varianten
(Carry-Lookahead) berechnen die Überträge parallel. Im FPGA gibt es dafür sogar
dedizierte **Carry-Ketten** in der Hardware.

💡 **Subtraktion gratis.** `A − B` ist `A + (¬B) + 1` (Zweierkomplement). Man braucht
*keinen* eigenen Subtrahierer: Man invertiert `B` und setzt `Cin = 1`. Ein einziges
Steuerbit schaltet den Addierer zwischen `+` und `−` um – und genau dieses Steuerbit
liefert der Komparator sein Vorzeichen für „kleiner/größer".

## G3.8 Die ALU – alle Rechenwerke unter einem MUX

Jetzt fügt sich alles zusammen. Die **ALU (Arithmetisch-Logische Einheit)** ist das
Rechenzentrum des Prozessors. Sie bekommt zwei Operanden (`A`, `B`) und einen
**Funktionscode** und liefert ein Ergebnis. Der Clou: Sie berechnet **alle möglichen
Operationen gleichzeitig** (Schaltnetze sind ja parallel!) und lässt am Ende einen
**Multiplexer** das gewünschte Ergebnis auswählen.

📐 **Blockbild einer einfachen ALU:**

```mermaid
graph TD
  A["Operand A"] --> ADD["Addierer/Subtr.<br/>A+B / A-B"]
  B["Operand B"] --> ADD
  A --> ANDG["UND<br/>A & B"]
  B --> ANDG
  A --> ORG["ODER<br/>A | B"]
  B --> ORG
  A --> XORG["XOR<br/>A ^ B"]
  B --> XORG
  A --> SLT["Vergleich<br/>A < B ?"]
  B --> SLT
  ADD --> M["Ergebnis-<br/>MUX"]
  ANDG --> M
  ORG --> M
  XORG --> M
  SLT --> M
  FUNC(["ALU-Funktion<br/>(Select)"]) -.-> M
  M --> R["Ergebnis Y"]
```

So liest sich das Bild: Links liegen die **Rechenwerke** (ein Addierer/Subtrahierer
aus G3.7, die Logikgatter aus G3.1, der Vergleicher aus G3.6). Alle rechnen *immer* –
auch die, deren Ergebnis gerade keiner braucht. Der **Ergebnis-MUX** rechts (das
Herzstück aus G3.6) schaltet, gesteuert vom Funktionscode, genau *ein* Ergebnis
durch. Die „Verschwendung" (alle rechnen) ist gewollt: Schaltnetze kosten nichts
extra, wenn ihr Ausgang ignoriert wird, und so entfällt jede Wartezeit.

| Funktionscode | gewählte Operation | genutzter Baustein        |
|:-------------:|--------------------|---------------------------|
| 000           | A + B              | Addierer (Cin=0)          |
| 001           | A − B              | Addierer (¬B, Cin=1)      |
| 010           | A UND B            | UND-Gatterreihe           |
| 011           | A ODER B           | ODER-Gatterreihe          |
| 100           | A XOR B            | XOR-Gatterreihe           |
| 101           | A < B (gesetzt=1)  | Subtraktion → Vorzeichen  |

💡 **Bezug zu unserem Kern.** Genau diese Struktur steckt in der ALU unseres
RISC-V-Prozessors ([Kapitel 7](07-alu-und-register.md)): ein breiter Addierer, ein
paar Logikgatter, Schiebelogik – und ein großer Ergebnis-MUX, den das dekodierte
Befehlsfeld (`funct3`/`funct7` aus dem Opcode) steuert. Die RISC-V-Instruktionen
`ADD`, `SUB`, `AND`, `OR`, `XOR`, `SLT` sind nichts anderes als verschiedene
Select-Werte an diesem einen MUX. Eine ALU ist **reines Schaltnetz** – kein Takt,
kein Register; das Ergebnis steht, sobald die Signale durchgelaufen sind.

## G3.9 Glitches und Hazards – wenn reine Logik „zuckt"

Ein Schaltnetz ist nicht *augenblicklich*. Jedes Gatter hat eine kleine
**Laufzeit** (Gatterverzögerung). Laufen zwei Wege zum selben Ausgang
*unterschiedlich lang*, kann der Ausgang kurz einen **falschen Zwischenwert**
zeigen, bevor er sich beruhigt – ein **Glitch** (auch **Hazard**).

📐 **Beispiel.** Betrachte `Y = (A · B) + (Ā · C)` und den Fall, dass B=1, C=1
sind und A von 1 nach 0 wechselt. Mathematisch bleibt Y die ganze Zeit 1. Aber:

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

Für einen kurzen Moment ist der eine Pfad schon 0, der andere noch nicht 1 – Y
zuckt auf 0, obwohl es 1 bleiben sollte.

⚠️ **Warum das (meistens) egal ist – und wann nicht.** In reiner Kombinatorik, deren
Ausgang erst bei der nächsten Taktflanke in ein Register übernommen wird, sind
Glitches **harmlos**: Bis zur Flanke hat sich alles beruhigt (dafür ist der
Sicherheitsabstand zur fmax da, siehe [Kapitel 2](02-fpga-grundlagen.md)). **Gefährlich**
werden Glitches nur, wenn ein kombinatorisches Signal direkt etwas *Taktendes* oder
*Asynchrones* ansteuert – z. B. einen Takteingang oder ein asynchrones Reset. Darum
die eiserne Regel der synchronen Digitaltechnik: **Nur den sauberen Takt an Takteingänge,
Logik-Ausgänge gehen nur in Register-Dateneingänge.**

## G3.10 Übergang: warum es ohne Takt nicht geht

Mit Schaltnetzen allein kann man rechnen, vergleichen, auswählen – aber nichts
**merken**. Ein Schaltnetz kennt keine Vergangenheit; schaltet man den Strom der
Eingänge um, ist der alte Zustand weg. Ein Computer braucht aber Gedächtnis: einen
Programmzähler, der weiß, *wo* er ist; Register, die Zwischenergebnisse halten; einen
Zustandsautomaten, der weiß, *in welchem Schritt* er steckt.

Dieses Gedächtnis kommt durch **Rückkopplung plus Takt**: Man führt den Ausgang eines
Schaltnetzes über ein **Flipflop** (DFF, [Kapitel 2](02-fpga-grundlagen.md)) auf den
Eingang zurück. Das DFF „friert" den Wert bei jeder Taktflanke ein und macht so aus
dem gedächtnislosen Schaltnetz eine Schaltung mit **Zustand** – ein **Schaltwerk**.

```
   ┌──────────────────────────────────┐
   │                                  │
   ▼                                  │
  [Schaltnetz] ──► [DFF] ──► Ausgang ─┘
   (G3, dieses       ▲        (zurückgekoppelt)
    Kapitel)         │
                    clk  ◄── der Herzschlag (G4)
```

Damit sind wir am Ende der reinen Logik. Wir haben die zwei Hälften der Digitaltechnik
beisammen:

- **Schaltnetze** (dieses Kapitel) – rechnen, gedächtnislos, Ausgang = f(Eingänge).
- **Schaltwerke** (nächstes Kapitel) – merken sich etwas, getaktet, Ausgang = f(Eingänge, Zustand).

## G3.11 Zusammenfassung

- Boolesche Algebra kennt **zwei Werte** (0/1) und drei Verknüpfungen: **UND, ODER,
  NICHT**; daraus leiten sich NAND, NOR, **XOR** ab.
- **Gesetze** (Kommutativ, Distributiv, Absorption, **De Morgan**) erlauben, Ausdrücke
  umzuformen – jede Kürzung spart Gatter.
- Jede **Wahrheitstabelle** wird mechanisch zur **DNF** (Summe von Produkten); das
  **Karnaugh-Diagramm** minimiert sie sichtbar (benachbarte 1-en zusammenfassen).
- Die **Grundbausteine** – **MUX**, DEMUX, Decoder/Encoder, Komparator – kehren im
  ganzen Kern wieder. Der **MUX ist das Herz der LUT** ([Kap. 2](02-fpga-grundlagen.md)).
- Ein **Addierer** aus Volladdierern plus Logik plus Ergebnis-**MUX** ergibt die
  **ALU** – reines Schaltnetz, das Rechenzentrum unseres Kerns ([Kap. 7](07-alu-und-register.md)).
- **Glitches** sind kurze Falschwerte durch ungleiche Laufzeiten – harmlos vor einem
  Register, gefährlich an Takteingängen.
- Schaltnetze haben **kein Gedächtnis**. Zustand entsteht erst durch **Takt + Flipflop**
  – das Thema des nächsten Kapitels.

Damit kennen wir die Theorie, die [Kapitel 3](03-verilog-crashkurs.md) in Verilog
gegossen hat (`&`, `|`, `~`, `assign`, `always @*` sind genau diese Schaltnetze).
Jetzt fehlt noch das Gedächtnis.

---

*Weiter mit [Kapitel G4 – Getaktete Logik: Flipflops, Register und Automaten](G4-flipflops-fsm.md).*
