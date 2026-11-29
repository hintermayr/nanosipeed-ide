# G1 – Vom Transistor zum Logikgatter

Dieses Buch verspricht einen Bogen: vom **Transistor** bis zum **Linux**. Bevor
wir im nächsten Kapitel in das FPGA einsteigen – in LUTs, Flipflops und
Bitstreams – müssen wir eine Stufe tiefer ansetzen. Denn ein FPGA *tut so, als
ob* es aus Gattern bestünde; echte Chips bestehen wirklich aus Gattern, und
Gatter bestehen aus **Transistoren**. Das ist der eigentliche Anfang.

Dieses Kapitel ist reines Fundament-Wissen. Wer Digitaltechnik auf
Transistorebene kennt, darf getrost zum [FPGA-Kapitel](02-fpga-grundlagen.md)
springen. Allen anderen zeigt es, worauf alles Folgende physikalisch steht: Wie
aus einem spannungsgesteuerten Schalter ein Rechenbaustein wird – und warum am
Ende Millionen solcher Schalter einen Computer ergeben.

## G1.1 Die Ausgangsfrage: Wie „rechnet" Materie?

Ein Computer kennt nur zwei Werte: **0** und **1**. Alles – Zahlen, Buchstaben,
Bilder, der Linux-Kernel – ist am Ende eine lange Reihe dieser beiden Zustände.
Die naheliegende Frage lautet: Wie bringt man ein Stück Silizium dazu, mit 0 und
1 zu *rechnen*?

Die Antwort ist überraschend schlicht. Man braucht genau zwei Zutaten:

1. eine Möglichkeit, die Werte 0 und 1 **physikalisch darzustellen**, und
2. ein Bauteil, das aus Eingangswerten **neue Werte berechnet**.

Für (1) nimmt man **Spannung**: „keine Spannung" (nahe 0 Volt) heißt logisch 0,
„volle Spannung" (z. B. 3,3 Volt) heißt logisch 1. Für (2) braucht man einen
**steuerbaren Schalter** – ein Bauteil, das elektrischen Strom durchlässt oder
sperrt, je nachdem, welche Spannung man *an ein Steuer-Beinchen* legt. Dieser
Schalter ist der **Transistor**. Er ist der kleinste gemeinsame Nenner fast
aller Elektronik seit den 1960er-Jahren.

💡 **Hintergrund – warum ausgerechnet zwei Werte?** Man *könnte* auch mit zehn
Spannungsstufen rechnen (so wie wir im Dezimalsystem zehn Ziffern nutzen). Aber
zwei Werte sind robust: Zwischen „fast aus" und „fast an" liegt ein breiter
Graben, in dem nichts verwechselt werden kann. Rauschen, Temperatur,
Fertigungstoleranzen – all das verträgt ein System, das nur „deutlich unten" und
„deutlich oben" unterscheiden muss. Darauf kommen wir in [G1.9](#g19-pegel-rauschabstand-und-fan-out) zurück.

## G1.2 Der Transistor als Schalter: der MOSFET

Der für Digitaltechnik wichtigste Transistortyp ist der **MOSFET**
(Metall-Oxid-Halbleiter-Feldeffekttransistor). Der sperrige Name beschreibt
seinen Aufbau; für uns zählt das Verhalten: Es ist ein **spannungsgesteuerter
Schalter** mit drei Anschlüssen.

| Anschluss | Name | Rolle |
|-----------|------|-------|
| **G** | Gate (Tor) | der **Steuereingang** – hier entscheidet die Spannung, ob der Schalter leitet |
| **D** | Drain (Senke) | ein Ende der Schaltstrecke |
| **S** | Source (Quelle) | das andere Ende der Schaltstrecke |

Das Entscheidende: Zwischen Gate und dem Rest liegt eine **hauchdünne
Isolierschicht** (das „Oxid"). Das Gate ist also elektrisch *nicht* mit der
Schaltstrecke verbunden – es steuert rein über sein **elektrisches Feld** (daher
„Feldeffekt"). Deshalb fließt am Gate im Ruhezustand **praktisch kein Strom**.
Diese Eigenschaft ist der Grund, warum moderne Chips überhaupt mit vertretbarem
Stromverbrauch arbeiten – merke sie dir, sie taucht gleich wieder auf.

📐 **Diagramm – der MOSFET als Schalter:**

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

Dasselbe Verhalten noch einmal als Entscheidungsfluss – so denkt man einen
MOSFET bei jeder Analyse durch: Erst schaut man auf die Gate-Spannung, dann
ergibt sich der Zustand der Schaltstrecke.

```mermaid
flowchart LR
    GIN["Gate-Spannung U_GS anlegen"] --> CMP{"U_GS über der Schwelle V_th?"}
    CMP -->|"ja · deutlich darüber"| ON["Kanal leitet · Drain mit Source verbunden"]
    CMP -->|"nein · deutlich darunter"| OFF["Kanal sperrt · Drain von Source getrennt"]
    ON --> USE["Schalter geschlossen"]
    OFF --> USE2["Schalter offen"]
```

Beachte, dass das Gate selbst in beiden Fällen **keinen** nennenswerten Strom
zieht – es wirkt rein über sein elektrisches Feld auf den darunterliegenden
Kanal. Man kann sich das Gate wie die Platte eines winzigen Kondensators
vorstellen: Lädt man sie auf, bildet sich im Halbleiter darunter ein leitfähiger
Kanal; entlädt man sie, verschwindet der Kanal wieder. Weil das Aufladen dieses
„Gate-Kondensators" Zeit kostet, schaltet kein realer Transistor unendlich
schnell – ein Gedanke, der in [G1.8](#g18-gatterlaufzeit-logik-braucht-zeit)
direkt zur Gatterlaufzeit führt.

### Die Schwellspannung

Ein MOSFET schaltet nicht bei jeder Spannung, sondern erst, wenn die
Gate-Spannung eine bestimmte **Schwelle** überschreitet – die **Schwellspannung**
(engl. *threshold voltage*, Symbol $V_\text{th}$). Darunter: Schalter offen.
Darüber: Schalter zu. Die Schwelle liegt je nach Technologie bei einigen Zehntel
bis etwa einem Volt.

> **Kernidee:** Ein MOSFET ist kein lineares Bauteil, das man „halb" aufdreht –
> in der Digitaltechnik betreiben wir ihn als **Ja/Nein-Schalter**. Entweder die
> Gate-Spannung ist deutlich unter der Schwelle (sperrt), oder deutlich darüber
> (leitet). Das Dazwischen meiden wir.

### Zwei Geschmacksrichtungen: NMOS und PMOS

MOSFETs gibt es in zwei komplementären Bauarten, die sich genau *gegensätzlich*
verhalten. Das ist kein Zufall, sondern der Schlüssel zum nächsten Abschnitt.

| Typ | leitet, wenn Gate … | sperrt, wenn Gate … | „verbindet gut nach" |
|-----|---------------------|---------------------|----------------------|
| **NMOS** | **hoch** (1) | niedrig (0) | 0 (Masse / GND) |
| **PMOS** | **niedrig** (0) | hoch (1) | 1 (Versorgung / VDD) |

Man kann sich das als Paar merken: Der NMOS schaltet „bei 1 ein", der PMOS „bei
0 ein". Der NMOS zieht einen Ausgang sauber auf **0** herunter, der PMOS zieht
ihn sauber auf **1** hoch. Beide zusammen – einer für die 0, einer für die 1 –
ergeben die geniale Schaltung, die praktisch jeden Chip der Welt antreibt:
**CMOS**.

## G1.3 Das CMOS-Prinzip: Pull-up und Pull-down

**CMOS** steht für *Complementary MOS* – „komplementäres MOS". Die Idee: Für
jeden Logikausgang baut man **zwei Netzwerke** aus Transistoren, die einander
ergänzen:

- ein **Pull-up-Netz** aus **PMOS**-Transistoren, das den Ausgang bei Bedarf
  nach **oben** (auf 1, VDD) zieht, und
- ein **Pull-down-Netz** aus **NMOS**-Transistoren, das den Ausgang bei Bedarf
  nach **unten** (auf 0, GND) zieht.

Die beiden Netze sind so gebaut, dass **immer genau eines** von beiden leitet –
nie beide gleichzeitig, nie keines. Der Ausgang ist dadurch jederzeit **fest
mit 0 oder mit 1 verbunden** und wird nie „im Nebel" gelassen.

📐 **Diagramm – das CMOS-Grundprinzip:**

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

### Warum CMOS so wenig Strom zieht

Hier liegt der eigentliche Geniestreich. Schauen wir, wann Strom *von VDD nach
GND* fließt – denn nur dann wird Leistung verbraucht (Wärme).

- Ist der Ausgang **stabil 0**: Pull-down leitet, Pull-up sperrt. Es gibt also
  **keinen durchgehenden Pfad** von VDD nach GND. → fast kein Strom.
- Ist der Ausgang **stabil 1**: Pull-up leitet, Pull-down sperrt. Wieder **kein
  durchgehender Pfad**. → fast kein Strom.

In **beiden Ruhezuständen** ist die Kette von oben nach unten unterbrochen. Und
weil das Gate (siehe [G1.2](#g12-der-transistor-als-schalter-der-mosfet)) isoliert
ist, fließt auch in die Steuereingänge kaum Strom. Ein CMOS-Gatter, das *nichts
tut*, verbraucht daher **nahezu null** Leistung. Strom fließt fast nur im
**Moment des Umschaltens** – ein kurzer Puls, während beide Netze für Sekunden-
bruchteile gleichzeitig ein wenig leiten und die Lasten umgeladen werden.

💡 **Hintergrund – warum das ganze Rechenzentren rettet.** Hätte man Gatter aus
reinen Widerständen gebaut (die ältere „NMOS-Logik" tat das teilweise), flösse im
Zustand „Ausgang 0" dauernd Strom durch den Pull-up-Widerstand. Bei Millionen
Gattern wäre das ein Hitzetod. CMOS verbraucht Energie im Wesentlichen nur
*proportional zur Schaltaktivität* – genau deshalb skaliert es auf die Milliarden
Transistoren moderner Chips. Dass dein Handy nicht glüht, ist eine direkte Folge
dieses Prinzips.

⚠️ **Falle – der „Kurzschlussstrom".** Während des Umschaltens gibt es einen
winzigen Augenblick, in dem *beide* Netze zugleich ein bisschen leiten und ein
kleiner Querstrom von VDD nach GND fließt (engl. *shoot-through*). Das ist
normal und unvermeidbar, aber es ist der Grund, warum schnelleres Takten mehr
Strom und mehr Wärme bedeutet: mehr Schaltvorgänge pro Sekunde = mehr dieser
kleinen Pulse. Der „Herzschlag" aus dem [FPGA-Kapitel](02-fpga-grundlagen.md)
hat also einen Preis.

## G1.4 Das erste Gatter: der CMOS-Inverter (NOT)

Das einfachste Gatter überhaupt ist der **Inverter** (NOT-Gatter). Seine Aufgabe:
Er macht aus 0 eine 1 und aus 1 eine 0. Mehr nicht – und doch ist er die perfekte
Illustration des CMOS-Prinzips, denn er braucht **genau zwei Transistoren**: einen
PMOS oben, einen NMOS unten, beide mit *demselben* Eingang am Gate.

📐 **Diagramm – der CMOS-Inverter (Schaltbild):**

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
  <!-- Mitte: Ausgang Y -->
  <line x1="210" y1="104" x2="210" y2="156" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210" y1="130" x2="330" y2="130" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="210" cy="130" r="3.2" fill="#3a5a8c"/>
  <text x="335" y="126" fill="#1a3a6b" font-weight="bold">Y</text>
  <text x="335" y="139" fill="#3a5a8c" font-size="10">Ausgang = NICHT A</text>
  <!-- GND -->
  <line x1="210" y1="200" x2="210" y2="244" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="190" y1="244" x2="230" y2="244" stroke="#1a3a6b" stroke-width="2"/>
  <text x="235" y="248" fill="#2e7d32" font-weight="bold">GND = 0</text>
  <!-- Eingang A an beide Gates -->
  <text x="18" y="134" fill="#10233f" font-weight="bold">A</text>
  <line x1="30" y1="130" x2="60" y2="130" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="60" y1="82" x2="60" y2="178" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="60" y1="82" x2="168" y2="82" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="162" cy="82" r="5" fill="#fff" stroke="#1a3a6b" stroke-width="1.4"/>
  <line x1="60" y1="178" x2="175" y2="178" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="60" cy="130" r="3.2" fill="#3a5a8c"/>
  <!-- Hinweise -->
  <text x="260" y="84" fill="#3a5a8c" font-size="10">leitet bei A = 0 (Kreis am Gate)</text>
  <text x="260" y="180" fill="#3a5a8c" font-size="10">leitet bei A = 1</text>
</svg>

Spielen wir beide Fälle durch – genau so denkt man CMOS-Schaltungen immer durch:

- **A = 0** (niedrig): Der PMOS leitet (PMOS schaltet bei 0 ein), der NMOS
  sperrt. Y wird über den PMOS mit VDD verbunden → **Y = 1**.
- **A = 1** (hoch): Der PMOS sperrt, der NMOS leitet (NMOS schaltet bei 1 ein).
  Y wird über den NMOS mit GND verbunden → **Y = 0**.

Das ist exakt die NOT-Funktion. Und siehe da: In beiden Ruhezuständen leitet
immer nur einer der beiden Transistoren – kein Pfad von VDD nach GND, kein
Dauerstrom. Der Inverter ist das CMOS-Prinzip in seiner reinsten Form.

**Wahrheitstabelle NOT:**

| A | Y = ¬A |
|---|--------|
| 0 | 1 |
| 1 | 0 |

## G1.5 NAND und NOR auf Transistorebene

Ein Inverter kann nur umdrehen. Für echtes Rechnen brauchen wir Gatter mit
**mehreren Eingängen**, die Werte *verknüpfen*. Die zwei wichtigsten Bausteine,
die direkt und sparsam in CMOS fallen, sind **NAND** und **NOR**. Sie sind in
CMOS sogar *natürlicher* als AND und OR – ein wichtiger Punkt, der gleich erklärt
wird.

Die Bauregel für CMOS ist immer dieselbe und wunderbar systematisch:

> - **Transistoren in Reihe** (hintereinander) leiten nur, wenn **alle** leiten
>   → logisches **UND** der Schaltbedingungen.
> - **Transistoren parallel** (nebeneinander) leiten, wenn **mindestens einer**
>   leitet → logisches **ODER** der Schaltbedingungen.
>
> Das Pull-down-Netz (NMOS) und das Pull-up-Netz (PMOS) werden dabei immer
> **gegensätzlich** verdrahtet: ist das eine in Reihe, ist das andere parallel.

### NAND (A UND B, dann negiert)

Für ein **NAND** soll der Ausgang nur dann 0 werden, wenn **beide** Eingänge 1
sind. Also: Das Pull-down-Netz (das auf 0 zieht) muss nur dann leiten, wenn A=1
**und** B=1 → zwei NMOS **in Reihe**. Das Pull-up-Netz ist das Gegenstück → zwei
PMOS **parallel**.

📐 **Diagramm – CMOS-NAND (2 Eingänge, 4 Transistoren):**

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

- Ist **A=1 und B=1**: beide NMOS leiten, die Reihe schließt → Y wird auf 0
  gezogen. Beide PMOS sperren.
- Sonst (irgendein Eingang 0): die NMOS-Reihe ist unterbrochen, aber mindestens
  ein PMOS leitet → Y wird auf 1 gezogen.

**Wahrheitstabelle NAND:**

| A | B | Y = ¬(A·B) |
|---|---|------------|
| 0 | 0 | 1 |
| 0 | 1 | 1 |
| 1 | 0 | 1 |
| 1 | 1 | 0 |

Auf der Gatter-Ebene – also eine Abstraktionsstufe über den vier Transistoren –
schrumpft dieselbe Schaltung zu einem einzigen Symbol zusammen. Genau so werden
wir ab [G1.6](#g16-die-grundgatter-im-überblick) weiterzeichnen:

```mermaid
flowchart LR
    A["Eingang A"] --> N["NAND-Gatter"]
    B["Eingang B"] --> N
    N --> Y["Ausgang Y gleich nicht A und B"]
```

### NOR (A ODER B, dann negiert)

Für ein **NOR** soll der Ausgang nur dann 1 sein, wenn **beide** Eingänge 0 sind.
Umgekehrt gebaut: Pull-down (NMOS) **parallel**, Pull-up (PMOS) **in Reihe**.

**Wahrheitstabelle NOR:**

| A | B | Y = ¬(A+B) |
|---|---|------------|
| 0 | 0 | 1 |
| 0 | 1 | 0 |
| 1 | 0 | 0 |
| 1 | 1 | 0 |

💡 **Hintergrund – warum NAND/NOR und nicht AND/OR?** In CMOS kommt die
Negation „gratis" – das Pull-up/Pull-down-Paar *invertiert* von Natur aus (wie
schon beim Inverter). Ein reines AND müsste man als NAND **plus** nachgeschaltetem
Inverter bauen, also mit **mehr** Transistoren (6 statt 4). NAND und NOR sind
daher die *billigeren, schnelleren* Grundbausteine. Echte Chips bestehen deshalb
zu großen Teilen aus NAND- und NOR-Gattern, nicht aus AND/OR.

### Warum NAND (und NOR) „universell" sind

Ein verblüffender Satz der Digitaltechnik lautet: **Mit NAND-Gattern allein kann
man jede denkbare logische Funktion bauen.** Dasselbe gilt für NOR. Man nennt sie
deshalb **funktional vollständig** oder *universelle Gatter*.

Der Beweis ist konstruktiv – man zeigt einfach, dass sich die drei Grundoperationen
NOT, AND und OR aus NAND zusammensetzen lassen, und damit (da jede Logikfunktion
aus NOT/AND/OR bestehbar ist) **alles**:

| Gewünscht | aus NAND gebaut | Idee |
|-----------|-----------------|------|
| **NOT A** | `NAND(A, A)` | beide Eingänge gleich → invertiert |
| **AND A,B** | `NOT(NAND(A,B))` | NAND, dann mit einem NAND-als-NOT umkehren |
| **OR A,B** | `NAND(NOT A, NOT B)` | De Morgan: ¬(¬A · ¬B) = A + B |

So sieht das **AND aus zwei NAND** als Gatter-Netz aus: ein NAND verknüpft die
Eingänge, das zweite (mit zusammengelegten Eingängen) dreht das Ergebnis wieder
um. Der kleine Umweg über zwei Gatter ist genau der „Preis", von dem der
nächste Kasten spricht.

```mermaid
flowchart LR
    A["A"] --> N1["NAND 1"]
    B["B"] --> N1
    N1 --> N2["NAND 2 verschaltet als Inverter"]
    N2 --> Y["Y gleich A und B"]
```

Und hier ein erstes echtes **Gatter-Netz** – mehrere Gatter, die zusammen eine
zusammengesetzte Funktion bilden, hier `Y = (A und B) oder C`. Jedes Kästchen
ist eines der Symbole aus [G1.6](#g16-die-grundgatter-im-überblick); der Ausgang
des einen wird zum Eingang des nächsten. Genau aus solchen Netzen bestehen alle
größeren Blöcke des Buches.

```mermaid
flowchart LR
    A["A"] --> AND["AND-Gatter"]
    B["B"] --> AND
    AND --> OR["OR-Gatter"]
    C["C"] --> OR
    OR --> Y["Ausgang Y"]
```

💡 **Hintergrund – die praktische Tragweite.** Weil ein einziger Gattertyp
genügt, kann ein Chiphersteller eine Fertigung auf *ein* hochoptimiertes
NAND-Grundelement trimmen und daraus alles aufbauen. Und es erklärt, warum wir im
nächsten Kapitel so leicht mit der **LUT** jede Funktion „nachfüllen" können: Die
Universalität steckt schon in der untersten Ebene. Behalte den Begriff „universell"
im Kopf – die LUT ist nichts anderes als *universell auf die Spitze getrieben*.

## G1.6 Die Grundgatter im Überblick

Für den Rest des Buches arbeiten wir nicht mehr mit einzelnen Transistoren,
sondern mit **Gattern** als Bausteinen. Jedes hat ein genormtes **Symbol** und
eine **Wahrheitstabelle**. Hier die sechs, die man kennen muss.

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

(Der kleine **Kreis** `o` am Ausgang bedeutet immer „negiert" – deshalb tragen
NOT, NAND und NOR ihn, AND/OR/XOR nicht.)

**Die große Wahrheitstabelle – alle Zwei-Eingang-Gatter nebeneinander:**

| A | B | AND | OR | NAND | NOR | XOR | XNOR |
|---|---|-----|----|------|-----|-----|------|
| 0 | 0 | 0 | 0 | 1 | 1 | 0 | 1 |
| 0 | 1 | 0 | 1 | 1 | 0 | 1 | 0 |
| 1 | 0 | 0 | 1 | 1 | 0 | 1 | 0 |
| 1 | 1 | 1 | 1 | 0 | 0 | 0 | 1 |

So liest man sie in Worten:

- **AND** – „beide": 1 nur, wenn A und B beide 1 sind.
- **OR** – „mindestens eines": 1, sobald irgendein Eingang 1 ist.
- **NAND / NOR** – die negierten Fassungen (Kreis am Ausgang), die CMOS-Favoriten.
- **XOR** – „genau eines, nicht beide" (exklusives Oder): 1, wenn sich die
  Eingänge *unterscheiden*. Das ist das Herz jeder **Addition** (0+1=1, aber
  1+1=0 mit Übertrag) – deshalb begegnet uns XOR später in jedem Addierwerk der CPU.
- **XNOR** – die Negation von XOR: 1, wenn beide Eingänge *gleich* sind
  („Gleichheits-Prüfer").

⚠️ **Falle – XOR ist kein Grundgatter.** XOR sieht elementar aus, ist aber
intern aus mehreren NAND/NOR zusammengesetzt (typisch aus vier NAND). Es ist also
„teurer" als AND oder OR. In einem FPGA spielt das keine Rolle (dort ist jede
4-Eingang-Funktion gleich teuer – eine LUT), aber auf echter Transistorebene
sollte man wissen: XOR kostet mehr Silizium als man meint.

## G1.7 Ein kleines Rechenbeispiel: der Halbaddierer

Damit die Gatter nicht abstrakt bleiben, bauen wir das kleinste sinnvolle
Rechenwerk: einen **Halbaddierer**, der zwei einzelne Bits addiert. Zwei Bits
addiert ergibt eine **Summe** (das untere Bit) und einen **Übertrag** (*carry*,
das obere Bit) – genau wie 1+1 im Dezimalen „0, übertrag 1" ist.

Die Erkenntnis: Die Summe ist ein **XOR**, der Übertrag ein **AND**.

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

Dasselbe als sauberer Gatter-Graph – zwei Eingänge, zwei Gatter, zwei Ausgänge.
Man sieht sofort, dass `A` und `B` beide **sowohl** ins XOR **als auch** ins AND
laufen (die Leitungen verzweigen sich, ein sogenannter *Fan-out* von zwei):

```mermaid
flowchart LR
    A["Eingang A"] --> X["XOR-Gatter"]
    B["Eingang B"] --> X
    A --> U["AND-Gatter"]
    B --> U
    X --> S["Summe S · unteres Bit"]
    U --> C["Übertrag C · oberes Bit"]
```

**Wahrheitstabelle Halbaddierer:**

| A | B | Übertrag C (AND) | Summe S (XOR) | als Zahl: A+B |
|---|---|------------------|---------------|---------------|
| 0 | 0 | 0 | 0 | 0 |
| 0 | 1 | 0 | 1 | 1 |
| 1 | 0 | 0 | 1 | 1 |
| 1 | 1 | 1 | 0 | 2 (= „10" binär) |

🔧 **Praxis – von hier zur CPU.** Schaltet man solche Addierer zu je einem pro
Bit hintereinander (und reicht den Übertrag weiter – dann heißt es
*Volladdierer*), erhält man einen **32-Bit-Addierer**: genau das Rechenwerk, das
unser RISC-V für jedes `add` benutzt. Der Weg vom XOR-Gatter zum
Prozessor-Addierwerk ist also kurz und geradlinig. Das Addierwerk unseres Kerns
(die „ALU") ist im Grunde ein großes Feld aus genau diesen Volladdierern – nur
dass es im FPGA aus LUTs *nachgebaut* statt aus Transistoren *geätzt* ist.

🔧 **Derselbe Halbaddierer in Verilog.** Was wir eben als Gatter-Graph gezeichnet
haben, schreibt man in Verilog als zwei Zuweisungen. Die Toolchain erkennt daraus
selbständig „ein XOR und ein AND" und bildet sie auf LUTs ab – man beschreibt
also *Verhalten*, nicht einzelne Transistoren:

```verilog
// Halbaddierer: addiert zwei einzelne Bits a und b.
// Ergebnis: summe (unteres Bit) und carry (Uebertrag, oberes Bit).
module halbaddierer(
    input  wire a,       // erster  Summand (1 Bit)
    input  wire b,       // zweiter Summand (1 Bit)
    output wire summe,   // Summenbit  = a XOR b
    output wire carry    // Uebertrag  = a UND b
);
    assign summe = a ^ b;   // '^' ist XOR: 1, wenn a und b verschieden sind
    assign carry = a & b;   // '&' ist UND: 1 nur, wenn a=1 UND b=1
endmodule
```

Beide `assign` beschreiben **reine Kombinatorik** – es gibt keinen Takt, kein
Gedächtnis. Lege `a` und `b` an, und nach der Gatterlaufzeit stehen `summe` und
`carry` fest. Genau diese „sofortige" Reaktion ist das Thema der nächsten beiden
Abschnitte: Sie ist nämlich doch nicht ganz sofort.

## G1.8 Gatterlaufzeit: Logik braucht Zeit

Bisher taten wir, als wäre ein Gatter sofort fertig. In Wahrheit braucht ein
Signal **Zeit**, um durch ein Gatter zu „fließen". Diese **Gatterlaufzeit**
(engl. *propagation delay*) entsteht, weil die Transistoren beim Umschalten die
winzigen **Kapazitäten** am Ausgang umladen müssen – jede Leitung, jedes
nachfolgende Gate wirkt wie ein kleiner Kondensator, der erst „vollgetankt"
werden will. Das dauert einige Pico- bis Nanosekunden.

📐 **Diagramm – Verzögerung an einem Inverter:**

```
   Eingang A   ▁▁▁▁▔▔▔▔▔▔▔▔▔▔    (springt zum Zeitpunkt t auf 1)
                   │
                   │◄─ t_pd ─►│     (Gatterlaufzeit)
                   │          │
   Ausgang Y   ▔▔▔▔▔▔▔▔▔▁▁▁▁▁▁    (reagiert erst VERZÖGERT, fällt auf 0)
                              ▲
                         erst hier steht Y fest
```

Hintereinandergeschaltete Gatter **addieren** ihre Laufzeiten. Eine Kette aus
zehn Gattern ist rund zehnmal so langsam wie eines. Die längste solche Kette in
einer Schaltung heißt **kritischer Pfad**, und sie bestimmt, wie schnell man die
Schaltung takten darf.

💡 **Hintergrund – hier schließt sich der Kreis zum FPGA.** Genau diese
Gatterlaufzeiten sind der physikalische Grund für die **fmax** aus dem
[FPGA-Kapitel](02-fpga-grundlagen.md): Zwischen zwei Taktflanken muss das Signal
Zeit haben, durch alle Gatter (bzw. LUTs) des kritischen Pfades zu laufen und sich
zu beruhigen. Je länger die Kette, desto niedriger der maximale Takt. Dass unser
Kern „nur" 38 MHz schafft, ist eine direkte Folge davon, wie viele Gatterlaufzeiten
sich in seinem längsten Pfad aufsummieren.

## G1.9 Pegel, Rauschabstand und Fan-out

Zum Abschluss drei Begriffe, die erklären, warum Digitallogik in der *analogen,
unordentlichen* echten Welt überhaupt zuverlässig funktioniert.

### Pegel – 0 und 1 sind Spannungsbänder, keine Punkte

Eine logische 1 ist nicht „exakt 3,3 Volt", sondern „**irgendwo im oberen Band**".
Jede Logikfamilie definiert vier Schwellen:

| Symbol | Bedeutung | grob (bei 3,3-V-Logik) |
|--------|-----------|------------------------|
| $V_\text{OH}$ | Ausgang sendet 1 *mindestens* mit … | ~3,0 V |
| $V_\text{IH}$ | Eingang erkennt 1 *ab* … | ~2,0 V |
| $V_\text{IL}$ | Eingang erkennt 0 *bis* … | ~0,8 V |
| $V_\text{OL}$ | Ausgang sendet 0 *höchstens* mit … | ~0,4 V |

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

### Rauschabstand – der Sicherheitspuffer

Beachte: Ein Ausgang *sendet* eine 1 mit mindestens 3,0 V, ein Eingang *akzeptiert*
sie aber schon ab 2,0 V. Dazwischen liegt rund **1 Volt Luft**. Diese Reserve
heißt **Rauschabstand** (*noise margin*). Sie bedeutet: Selbst wenn auf dem Weg
vom Sender zum Empfänger bis zu ~1 V Störung draufkommt (Übersprechen,
Einstreuung, Spannungsabfall), wird die 1 noch korrekt als 1 gelesen.

> **Das ist die eigentliche Antwort auf G1.1:** Warum rechnet man binär? Weil der
> breite verbotene Bereich und der Rauschabstand das System **selbstkorrigierend**
> machen. Ein leicht verrauschtes Signal, das noch im richtigen Band liegt, wird
> vom nächsten Gatter wieder auf einen *sauberen* Pegel „aufgefrischt". Fehler
> pflanzen sich nicht fort – sie werden Stufe für Stufe ausgebügelt. Mit zehn
> Spannungsstufen wäre das unmöglich.

### Fan-out – wie viele Lasten ein Ausgang treibt

Ein Gatterausgang kann nicht beliebig viele nachfolgende Eingänge speisen. Jeder
angehängte Eingang ist eine kleine kapazitive Last; je mehr, desto länger dauert
das Umladen – die [Gatterlaufzeit](#g18-gatterlaufzeit-logik-braucht-zeit) steigt,
und irgendwann werden die Pegel unsauber. Die Zahl der Eingänge, die ein Ausgang
*noch sicher* treiben kann, heißt **Fan-out**.

⚠️ **Falle – ein überlasteter Ausgang.** Hängt man zu viele Gatter an einen
Ausgang, wird die Flanke so träge, dass die Pegel-Schwellen zu spät erreicht
werden – die Schaltung wird langsamer oder liefert sogar falsche Werte. Abhilfe:
ein **Treiber/Puffer** (im Grunde zwei Inverter hintereinander), der das Signal
„verstärkt". In der FPGA-Welt übernimmt das die Toolchain beim *Place & Route*
automatisch; auf echter Platine muss der Entwickler es bedenken.

## G1.10 Die Hierarchie: vom Transistor zum Linux

Fassen wir den Bogen dieses Kapitels zusammen – und spannen ihn gleich über das
ganze Buch. Alles, was folgt, steht auf genau dieser Leiter:

```mermaid
flowchart TB
    T["Transistor MOSFET · ein spannungsgesteuerter Schalter"] --> P["CMOS-Paar · PMOS pull-up plus NMOS pull-down"]
    P --> G["Logikgatter · NOT · NAND · NOR · AND · OR · XOR"]
    G --> F["Funktionsblöcke · Addierer · Multiplexer · Register"]
    F --> C["Prozessor CPU · unser RISC-V-Kern"]
    C --> S["Betriebssystem · Linux bootet"]
```

Und so verhält sich das zum **FPGA**, dem Thema des nächsten Kapitels:

```mermaid
flowchart LR
    subgraph Echter_Chip["Echter Chip · ASIC"]
        A1["Transistoren"] --> A2["feste Gatter"] --> A3["feste Schaltung"]
    end
    subgraph FPGA["FPGA · Tang Nano 20K"]
        B1["Transistoren"] --> B2["LUTs plus Flipflops"] --> B3["konfigurierbare Schaltung"]
    end
    A3 -.->|"gleiches Verhalten · anderer Weg"| B3
```

Der Unterschied ist fundamental und doch klein:

- Im **echten Chip** (ASIC) sind die Transistoren *fest zu Gattern verätzt*, und
  die Gatter sind *fest verdrahtet*. Die Schaltung steht für immer.
- Im **FPGA** sind die Transistoren zu einer **LUT** (Nachschlagetabelle)
  gruppiert, die *jede* Gatterfunktion nachstellen kann, und die Verbindungen
  sind *programmierbar*. Die Schaltung entsteht erst beim Laden des Bitstreams.

💡 **Hintergrund – die zentrale Pointe des Buchtitels.** Ein FPGA baut Gatter
nicht aus *weniger*, sondern aus *mehr* Transistoren nach: Eine LUT4 ist ein
16-Bit-Speicher plus Auswahl-Logik – also dutzende Transistoren, um die Funktion
nachzuahmen, die ein festes Gatter mit vier Transistoren erledigt. Man „bezahlt"
also mit Transistoren für **Flexibilität**. Genau dieser Handel erlaubt es uns,
ohne eigene Chipfabrik einen ganzen Prozessor zu bauen – und am Ende Linux darauf
zu starten. Das nächste Kapitel zeigt, wie die LUT das im Detail macht.

## G1.11 Zusammenfassung

- Logik beginnt mit **zwei Spannungspegeln** (0 und 1) und einem
  **spannungsgesteuerten Schalter**, dem **MOSFET**.
- Ein MOSFET leitet erst oberhalb seiner **Schwellspannung**; **NMOS** schaltet
  bei 1 ein (zieht nach 0), **PMOS** bei 0 ein (zieht nach 1) – sie sind
  komplementär.
- **CMOS** kombiniert ein **PMOS-Pull-up** und ein **NMOS-Pull-down** so, dass
  der Ausgang immer fest auf 0 oder 1 liegt und im Ruhezustand **fast kein Strom**
  fließt – der Grund, warum Chips mit Milliarden Transistoren nicht verglühen.
- Der **Inverter** (NOT) ist CMOS in Reinform: zwei Transistoren. **NAND** und
  **NOR** fallen in CMOS *natürlicher* als AND/OR und sind **universell** – aus
  ihnen allein lässt sich jede Logik bauen.
- Die **sechs Grundgatter** NOT/AND/OR/NAND/NOR/XOR mit ihren Wahrheitstabellen
  sind die Bausteine, mit denen der Rest des Buches arbeitet; **XOR** ist das Herz
  jeder Addition.
- **Gatterlaufzeit**, **Fan-out**, **Pegel** und **Rauschabstand** erklären,
  warum Digitallogik schnell, aber nicht unendlich schnell ist – und warum sie in
  der realen, verrauschten Welt trotzdem zuverlässig funktioniert.
- Millionen dieser Gatter ergeben einen Prozessor. Im **FPGA** werden sie als
  **LUTs** *nachgebaut* – und darauf läuft am Ende dieses Buches ein echtes
  **Linux**.

---

*Weiter mit [Kapitel 2 – Wie ein FPGA funktioniert](02-fpga-grundlagen.md).*
