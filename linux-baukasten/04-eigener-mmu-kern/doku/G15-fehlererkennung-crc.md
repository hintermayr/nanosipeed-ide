# G15 – Fehlererkennung: Parität, Prüfsummen und CRC

In [Kapitel E1](E1-can-canopen.md) sichert jeder CAN-Frame seine Daten mit einer
**CRC-15**, in [Kapitel K8](K8-code-sd-fat.md) tragen SD-Kommandos eine **CRC7** und
jeder gelesene Datenblock zwei **CRC-Bytes**, und in [Kapitel E4](E4-ethernet-tcpip.md)
endet jeder Ethernet-Rahmen mit einer **CRC-32** (dem FCS). Überall dasselbe Motiv:
an die Nutzdaten werden ein paar Prüfbits angehängt, damit der Empfänger merkt, ob
unterwegs etwas kaputtgegangen ist. Dieses Grundlagen-Kapitel erklärt, *warum* man
das braucht und *wie* Parität, einfache Prüfsummen und die zyklische Redundanzprüfung
(CRC) funktionieren – mit einem kleinen, Schritt für Schritt durchgerechneten
CRC-Beispiel und dem Schieberegister, das die CRC in Hardware erzeugt.

## G15.1 Warum überhaupt Fehlererkennung?

Ein Bit ist in der Hardware nur ein Spannungspegel (siehe
[Kapitel G2](G2-zahlensysteme.md)). Auf dem Weg vom Sender zum Empfänger kann dieser
Pegel verfälscht werden – aus einer `1` wird eine `0` oder umgekehrt. Ursachen gibt es
viele:

| Medium | Typische Fehlerursache |
|--------|------------------------|
| **Leitung / Bus** (CAN, SPI) | Übersprechen, Masseversatz, Reflexionen, Störspitzen |
| **Funk / Draht über lange Strecke** | elektromagnetische Einstreuung, schwaches Signal |
| **Speicher** (RAM, Flash, SD-Karte) | kosmische Strahlung, Alterung, schwache Zellen |
| **Stecker / Kontakt** | Wackelkontakt, Korrosion |

💡 **Kernidee.** Ein einzelnes Bit sagt nichts über seine eigene Richtigkeit aus –
eine `0` sieht genauso aus, egal ob sie „echt" oder umgekippt ist. Darum schickt man
**redundante** Zusatzbits mit, die aus den Nutzdaten berechnet werden. Passt die
Rechnung beim Empfänger nicht mehr, war ein Fehler im Spiel.

Wichtig ist die Abgrenzung vorweg (Details in G15.9):

- **Fehler*erkennung*** sagt nur: „Hier stimmt etwas nicht." Der Empfänger verwirft
  die Nachricht oder fordert sie neu an. Parität, Prüfsumme und CRC gehören hierher.
- **Fehler*korrektur*** kann den Fehler zusätzlich *reparieren*, ohne Nachfrage. Das
  kostet mehr Redundanz (Stichwort ECC/Hamming, G15.9).

Dieses Kapitel dreht sich fast ganz um **Erkennung** – genau das, was CAN, SD und
Ethernet tun: defekte Rahmen werden erkannt und weggeworfen, die höhere Schicht
sorgt für die Wiederholung.

## G15.2 Parität – ein einziges Prüfbit

Die einfachste Sicherung ist das **Paritätsbit**. Man hängt an eine Gruppe von
Datenbits *ein* zusätzliches Bit an und wählt es so, dass die Gesamtzahl der Einsen
eine bestimmte Eigenschaft hat:

- **Gerade Parität** (even): die Zahl der Einsen *inklusive* Prüfbit ist **gerade**.
- **Ungerade Parität** (odd): die Zahl der Einsen inklusive Prüfbit ist **ungerade**.

📐 **Beispiel – gerade Parität für das Byte `1011 0100`:**

```
   Datenbits:  1 0 1 1 0 1 0 0
   Anzahl Einsen im Datenteil: 4  (1+1+1+1) → schon gerade
   → Paritätsbit P = 0, damit die Summe gerade BLEIBT

   Gesendet (9 Bit):  1011 0100 | 0
                      └ Daten ─┘ └ P
```

Noch ein Fall, bei dem das Prüfbit arbeiten muss:

```
   Datenbits:  1 0 1 1 0 1 0 1   (Anzahl Einsen = 5, ungerade)
   gerade Parität → P = 1   (macht die Summe 6 = gerade)
   ungerade Parität → P = 0  (lässt die Summe 5 = ungerade)
```

💡 **Rechnerisch** ist das Paritätsbit einfach das **XOR aller Datenbits**: XOR liefert
genau dann `1`, wenn die Anzahl der Einsen ungerade ist. Für gerade Parität ist
`P = b₀ ⊕ b₁ ⊕ … ⊕ b₇`, für ungerade Parität dasselbe invertiert. Das ist in Hardware
spottbillig – ein Baum aus XOR-Gattern (siehe [Kapitel G3](G3-boolesche-logik.md)).

**Prüfung beim Empfänger:** Er zählt die Einsen über Daten *und* Prüfbit. Bei gerader
Parität muss die Summe gerade sein – ist sie es nicht, war ein Fehler dabei.

```
   Gesendet:    1011 0100 0   (gerade Parität, 4 Einsen → ok)
   Bit kippt:   1011 0110 0   (ein Bit von 0→1)
   Empfänger zählt 5 Einsen → UNGERADE → Fehler erkannt! ✓
```

⚠️ **Die harte Grenze der Parität.** Parität erkennt **jede ungerade Zahl** von
Bitfehlern (1, 3, 5, …), aber **keine gerade Zahl** (2, 4, …). Kippen *zwei* Bits,
bleibt die Parität zufällig wieder richtig:

```
   Gesendet:    1011 0100 0   (4 Einsen, gerade)
   Zwei kippen: 1001 0110 0   (Bit3 1→0, Bit1 0→1) → immer noch 4 Einsen
   Empfänger: Parität ok → Fehler NICHT erkannt! ✗
```

Parität ist also eine **1-Bit-Fehler-Erkennung**. Sie ist trotzdem nützlich und
verbreitet (klassisch bei seriellen Schnittstellen, UART, altem RAM), weil sie fast
nichts kostet. Für Bündelfehler auf einem Bus reicht sie aber nicht – dafür braucht
es stärkere Verfahren.

## G15.3 Einfache Prüfsumme – mehr Bits, mehr Deckung

Die nächste Stufe ist die **additive Prüfsumme** (checksum). Idee: Man fasst die
Nachricht in Einheiten (z. B. Bytes) auf, **addiert sie alle auf** und schickt die
Summe (oft nur ihre unteren Bits) mit. Der Empfänger addiert erneut und vergleicht.

📐 **Beispiel – 8-Bit-Prüfsumme über vier Bytes:**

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

Der Empfänger addiert die vier Bytes wieder, nimmt das untere Byte und vergleicht mit
der mitgeschickten `0x14`. Eine Variante ist die **Komplement-Prüfsumme**: der Sender
schickt das Zweierkomplement der Summe, dann muss beim Empfänger Summe + Prüfsumme = 0
herauskommen (so arbeiten z. B. IP-, TCP- und UDP-Prüfsummen, nur 16-bit-weise).

Eine Prüfsumme deckt deutlich mehr ab als ein einzelnes Paritätsbit (8 statt 1 Prüfbit
im Beispiel), hat aber eine charakteristische Schwäche:

⚠️ **Additive Prüfsummen sind reihenfolge- und kompensationsblind.**
- Vertauscht man zwei Bytes, bleibt die Summe gleich – der Fehler wird **nicht**
  erkannt (`0x12 + 0x34` = `0x34 + 0x12`).
- Kippt ein Bit in die eine Richtung und ein gleichwertiges Bit in die andere
  (`+1` hier, `−1` dort), heben sich die Fehler in der Summe auf.

Genau gegen diese typischen Übertragungsfehler – **Bündelfehler** (viele gekippte
Bits direkt hintereinander, z. B. ein Störpuls) und verschobene/kompensierende Fehler
– hilft die CRC, der eigentliche Star dieses Kapitels.

## G15.4 CRC – die Idee der Polynomdivision

**CRC** steht für *Cyclic Redundancy Check*, zyklische Redundanzprüfung. Statt zu
*addieren*, **dividiert** die CRC die Nachricht durch eine feste Zahl und nimmt den
**Rest** als Prüfwert. Die geniale Wendung: Man rechnet nicht mit gewöhnlichen Zahlen,
sondern **modulo 2, ohne Überträge** – und das ist nichts anderes als lauter XOR.

💡 **Kernidee – die Nachricht ist ein Polynom.** Jede Bitfolge wird als Polynom über
dem Körper GF(2) gelesen: Bit `i` ist der Koeffizient von `xⁱ`. `1011` steht also für
`x³ + x + 1`. Die CRC dividiert dieses Nachrichtenpolynom durch ein festes
**Generatorpolynom** `G(x)` und hängt den **Rest** `R(x)` an die Nachricht an. Das
ist der ganze Trick.

Warum modulo 2 so bequem ist: In GF(2) gilt `1 + 1 = 0` (kein Übertrag). Addition und
Subtraktion sind **beide dasselbe wie XOR**. Die ganze „Division" besteht damit nur
aus Vergleichen und XOR-Operationen – perfekt für Hardware aus Gattern.

Das **Generatorpolynom** ist der vereinbarte Divisor. Seine wichtigsten Eigenschaften:

- Ein Generator vom **Grad `n`** erzeugt eine **`n`-Bit-CRC** (z. B. Grad 15 → CRC-15).
- Das höchste und das niederwertigste Bit sind per Konstruktion `1`.
- Gute Generatorpolynome sind sorgfältig gewählt (nicht erfunden!), damit sie möglichst
  viele Fehlermuster erkennen – dazu G15.8.

## G15.5 Ein kleines CRC-Beispiel, Schritt für Schritt

Rechnen wir eine komplette CRC von Hand – klein genug zum Nachvollziehen.

**Vereinbarung:**
- Nachricht `M = 1101` (4 Bit, entspricht `x³ + x² + 1`)
- Generator `G = 1011` (Grad **3**, entspricht `x³ + x + 1`) → **3-Bit-CRC**

**Schritt 1 – Nullen anhängen.** Weil die CRC 3 Bit breit ist (Grad 3), hängt man an
die Nachricht **3 Nullen** an. Das entspricht „`M(x)` mit `x³` multiplizieren", schafft
also Platz für den Rest:

```
   M mit 3 angehängten Nullen:   1101 000
```

**Schritt 2 – Modulo-2-Division (lauter XOR).** Wir dividieren `1101000` durch `1011`.
Bei jedem Schritt: Steht ganz links eine `1`, XOR mit dem Generator; steht dort eine
`0`, XOR mit `000` (also nichts tun). Dann eine Stelle weiterrücken.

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

Sauber mitgeschrieben, Zeile für Zeile, sieht dieselbe Division so aus (jede Zeile ist
das XOR der vorigen mit dem passend ausgerichteten Generator):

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

**Schritt 3 – Rest = CRC.** Der Rest ist `R = 001`. Das sind die drei CRC-Prüfbits.

**Schritt 4 – Frame bilden.** Man ersetzt die angehängten Nullen durch den Rest:

```
   Gesendeter Frame:  1101 001
                      └ M ─┘└ R (CRC)
```

💡 **Warum ergibt das Sinn?** Durch das Anhängen des Rests wird der komplette Frame
**exakt durch `G` teilbar** (Rest 0). Das ist das Herz des Verfahrens.

**Gegenprobe beim Empfänger.** Er dividiert den *ganzen* empfangenen Frame `1101001`
durch denselben Generator `1011`. Kommt Rest `000` heraus → alles in Ordnung.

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

Und wenn ein Bit kippt? Sagen wir, aus `1101001` wird `1111001` (Bit 4 umgekippt):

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

🔧 **Merksatz.** *Sender:* Nullen anhängen, durch `G` teilen, Rest anhängen. *Empfänger:*
alles durch `G` teilen, Rest muss 0 sein. Nur XOR – keine Überträge, keine
Multiplikation.

## G15.6 CRC in Hardware: das Schieberegister mit XOR-Rückführung

Die Division aus G15.5 muss man in Hardware **nicht** als Block umsetzen. Sie läuft
elegant **bitseriell** in einem rückgekoppelten Schieberegister – einem **LFSR**
(*Linear Feedback Shift Register*). Pro Takt wandert ein Nachrichtenbit hinein, am
Ende stehen die CRC-Bits in den Flipflops.

Prinzip (für unser Beispiel-Polynom `x³ + x + 1`, also 3 Flipflops): Das hereinkommende
Bit wird mit dem obersten Registerbit per XOR verknüpft. Dieses Rückführsignal wird an
genau den Stellen wieder eingespeist, an denen das Generatorpolynom eine `1` hat
(hier: bei `x` und `x⁰`).

📐 **CRC-LFSR für `x³ + x + 1` (Galois-Form, Nachrichtenbit MSB-first):**

```mermaid
flowchart LR
    IN([Daten-Bit]) --> FB{{XOR}}
    FB -->|Rückführung| X0
    FB -->|Rückführung| X1
    MSB -->|oberstes Bit| FB
    X0["FF c0"] --> P0((XOR)) --> X1["FF c1"]
    X1 --> X2["FF c2 = MSB"]
    X2 --> MSB
    FB --> P0
    style FB fill:#fdd
    style X0 fill:#ddf
    style X1 fill:#ddf
    style X2 fill:#ddf
```

Dasselbe als ASCII-Schaltbild (die ⊕ sitzen dort, wo das Polynom Terme hat):

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 160" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f">CRC-LFSR fuer x&#179; + x + 1 (Galois-Form, MSB zuerst)</text>
  <polyline points="370,95 410,95 410,45 95,45 95,83" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <polyline points="192,45 192,83" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M95,83 L91,74 L99,74 Z" fill="#3a5a8c"/>
  <path d="M192,83 L188,74 L196,74 Z" fill="#3a5a8c"/>
  <text x="252" y="40" fill="#b23b3b" font-size="11">Rueckfuehrung = Bit XOR c2 (MSB)</text>
  <line x1="20" y1="95" x2="82" y2="95" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="20" y="88" fill="#10233f" font-size="11">Daten (MSB)</text>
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

Pro Takt: `feedback = Datenbit XOR c2`; dann alle Flipflops um eins schieben und
`feedback` an den Tap-Stellen einspeisen. Nach dem letzten Datenbit (plus der
angehängten Nullen) stehen in `c0 c1 c2` genau die CRC-Bits.

🔧 **Genau so macht es unser CAN-Sender.** In [`can_tx.v`](../../../src/cores/can_tx.v)
steckt diese Rückführung in einer einzigen Funktion – hier für die **15-Bit-CRC**:

```verilog
function [14:0] crcnext;
    input [14:0] c;        // aktueller CRC-Zustand (15 Flipflops)
    input b;               // nächstes Frame-Bit
    reg x;
    begin
        x = b ^ c[14];                                   // Rückführung = Bit XOR MSB
        crcnext = ({c[13:0], 1'b0}) ^ (x ? 15'h4599 : 15'h0000);
    end                    //  ^ schieben           ^ Generator einspeisen, wenn x=1
endfunction
```

Das ist Zeile für Zeile das LFSR von oben, nur 15 Bit breit: `c[14]` ist das oberste
Bit, `{c[13:0],1'b0}` schiebt um eins nach links, und `15'h4599` ist das
Generatorpolynom (dazu gleich). Pro gesendetem Logik-Bit wird `crcnext` einmal
aufgerufen – die CRC entsteht *nebenbei*, während der Frame schon rausgeht.

## G15.7 Sender und Empfänger – der komplette Prüfablauf

So greifen Sender- und Empfängerseite ineinander:

```mermaid
flowchart TD
    subgraph Sender
        A[Nutzdaten M] --> B[n Nullen anhaengen]
        B --> C[durch G teilen - LFSR]
        C --> D[Rest R = CRC]
        A --> E[Frame = M + R senden]
        D --> E
    end
    E -->|Uebertragung, evtl. Bitfehler| F
    subgraph Empfaenger
        F[Frame empfangen] --> G[ganzen Frame durch G teilen]
        G --> H{Rest == 0 ?}
        H -->|ja| I[akzeptieren: wahrscheinlich fehlerfrei]
        H -->|nein| J[verwerfen / neu anfordern]
    end
    style I fill:#dfd
    style J fill:#fdd
```

Als nüchterne Tabelle:

| Seite | Schritt | Operation |
|-------|---------|-----------|
| Sender | 1 | `n` Nullen an `M` anhängen (`n` = CRC-Breite) |
| Sender | 2 | durch `G` teilen (LFSR), Rest `R` merken |
| Sender | 3 | Frame `= M` + `R` auf den Bus geben |
| Empfänger | 4 | kompletten Frame durch `G` teilen |
| Empfänger | 5 | Rest `== 0`? → ok, sonst Fehler → verwerfen |

💡 **Zwei Lesarten derselben Prüfung.** Der Empfänger kann (a) über die *ganze* Nachricht
inklusive CRC rechnen und auf Rest 0 prüfen (wie oben), oder (b) die CRC über die
Nutzdaten **selbst neu berechnen** und mit der empfangenen CRC vergleichen. Beides ist
äquivalent. Unser CAN-Core nutzt Variante (b): `can_rx.v` rechnet die CRC-15 beim
Empfang mit und vergleicht sie mit dem CRC-Feld im Frame (`RX_STAT: CRC ok?` in der
Registertabelle aus [E1](E1-can-canopen.md)).

⚠️ **CRC ist kein Schutz vor Manipulation.** Die CRC erkennt *zufällige* Fehler sehr
gut, ist aber **keine kryptografische** Sicherung. Wer die Daten absichtlich ändert,
kann die passende CRC einfach mitberechnen. Gegen Angreifer braucht man Signaturen/MACs
– ein ganz anderes Thema.

## G15.8 Warum CRC? Burst-Fehler und die Projekt-Praxis

Was macht die CRC so beliebt für Busse und Netze? Sie ist **stark gegen genau die
Fehler, die real auftreten**, und dabei billig in Hardware. Ein gut gewähltes
Generatorpolynom vom Grad `n` garantiert u. a.:

- **alle 1-Bit-Fehler** werden erkannt,
- **alle ungeraden** Anzahlen von Bitfehlern (wenn `G` den Faktor `x+1` enthält),
- **alle 2-Bit-Fehler** innerhalb einer sehr großen Reichweite,
- **jeder Bündelfehler** (zusammenhängender Störblock) der Länge **≤ `n`** – zu 100 %.
  Längere Bündel entgehen ihr nur mit winziger Wahrscheinlichkeit (grob `2⁻ⁿ`).

Diese **Burst-Fehler-Stärke** ist der Punkt: Störungen auf Leitungen und Funk treffen
meist *mehrere benachbarte* Bits auf einmal (ein Spannungspuls dauert eben eine Weile).
Genau solche Bündel fängt die CRC zuverlässig – während eine simple Parität bei zwei
Fehlern schon blind wird (G15.2) und eine additive Prüfsumme sich kompensierende
Fehler durchrutschen lässt (G15.3).

**In unserem Projekt** taucht CRC an drei prominenten Stellen auf – jedes Mal mit einem
passend dimensionierten Polynom:

| Einsatz | CRC-Breite | Generatorpolynom | Verweis |
|---------|-----------:|------------------|---------|
| **CAN-Frame** | 15 Bit | `0x4599` = `x¹⁵+x¹⁴+x¹⁰+x⁸+x⁷+x⁴+x³+1` | [E1](E1-can-canopen.md), `can_tx.v` |
| **SD-Kommando** (SPI) | 7 Bit | CRC7, `x⁷+x³+1` | [K8](K8-code-sd-fat.md) |
| **SD-Datenblock** | 16 Bit | CRC-CCITT, `x¹⁶+x¹²+x⁵+1` | [K8](K8-code-sd-fat.md) |
| **Ethernet-FCS** | 32 Bit | CRC-32, `0x04C11DB7` | [E4](E4-ethernet-tcpip.md) |

Ein paar Projektdetails dazu:

- 🔧 **CAN (CRC-15).** Der Wert `0x4599` aus `can_tx.v` ist exakt das standardisierte
  CAN-CRC-15-Polynom. 15 Prüfbits sichern einen kurzen Frame (max. 8 Datenbytes) sehr
  gut ab; jeder Bündelfehler bis 15 Bit wird garantiert gesehen. Siehe `crcnext` in
  G15.6.
- 🔧 **SD-Karte (CRC7 + CRC16).** Im SPI-Modus braucht nur das Reset-Kommando **CMD0**
  und die Spannungsprüfung **CMD8** eine gültige **CRC7** – darum die hartkodierten
  Bytes `0x95` (CMD0) und `0x87` (CMD8) in [K8](K8-code-sd-fat.md); danach ist die
  Kommando-CRC-Prüfung aus und `0xFF` genügt als Dummy. Jeder gelesene **512-Byte-Block**
  trägt dagegen immer **2 CRC-Bytes** (CRC16) am Ende – unser Treiber liest sie, prüft
  sie im SPI-Modus aber nicht zwingend und verwirft sie.
- 🔧 **Ethernet (CRC-32).** Jeder Rahmen endet mit dem 4-Byte-**FCS**, einer CRC-32 über
  den gesamten Rahmen (siehe das Rahmen-Layout in [E4](E4-ethernet-tcpip.md)). Die
  Netzwerkkarte verwirft defekte Rahmen anhand des FCS, bevor sie überhaupt bei der
  Software ankommen. 32 Prüfbits für bis zu 1500 Nutzbytes – reichlich Reserve gegen
  lange Bündel.

💡 **Die Breite passt zur Nachrichtenlänge.** Kurze Kommandos → 7 Bit, kurze Frames →
15 Bit, lange Pakete → 32 Bit. Mehr CRC-Bits kosten etwas Bandbreite, erhöhen aber die
Erkennungssicherheit. Die Standards wählen bewusst aus – nichts davon ist willkürlich.

## G15.9 Erkennen ist nicht Korrigieren: ECC und Hamming (Ausblick)

Alle bisherigen Verfahren **erkennen** nur. Der Empfänger weiß dann: „kaputt" – und
fordert neu an (bei einem Bus/Netz leicht) oder verwirft. Manchmal geht
Neu-Anfordern aber nicht: Im **DRAM** (siehe [Kapitel G6](G6-speicher-technologien.md),
[Kapitel 13](13-sdram.md)) oder im Flash gibt es keinen „Sender", den man fragen könnte
– das gekippte Bit *ist* die einzige Kopie. Hier will man **korrigieren**.

**ECC** (*Error-Correcting Code*) hängt so viele clever verteilte Prüfbits an, dass der
Empfänger nicht nur merkt, *dass* ein Bit falsch ist, sondern auch *welches* – und es
zurückkippt. Der Klassiker ist der **Hamming-Code**:

```
   Hamming(7,4): 4 Datenbits + 3 Paritätsbits = 7 Bit
   Jedes Paritätsbit sichert eine bestimmte ÜBERLAPPENDE Gruppe von Bits ab.
   Die 3 Prüfergebnisse bilden zusammen das "Syndrom":
     Syndrom 000 → kein Fehler
     Syndrom ≠ 0 → zeigt als Binärzahl die NUMMER des gekippten Bits
                   → dieses eine Bit zurückkippen = korrigiert ✓
```

Eine typische Steigerung ist **SECDED** (*Single Error Correct, Double Error Detect*):
korrigiert 1 Bit, erkennt 2 Bit – genau das, was ECC-RAM in Servern macht.

| Verfahren | 1-Bit-Fehler | 2-Bit-Fehler | Bündelfehler | Kann korrigieren? |
|-----------|:------------:|:------------:|:------------:|:-----------------:|
| **Parität** | erkennt | — | — | nein |
| **Prüfsumme** | erkennt (meist) | teils | teils | nein |
| **CRC-`n`** | erkennt | erkennt | ≤ `n` garantiert | nein |
| **Hamming(7,4)** | **korrigiert** | — | — | ja (1 Bit) |
| **SECDED** | **korrigiert** | erkennt | — | ja (1 Bit) |

⚠️ **Es gibt kein „umsonst".** Korrektur kostet mehr Redundanz und mehr Rechnung als
reine Erkennung. Darum die Arbeitsteilung in der Praxis: **CRC** auf Bussen/Netzen
(billig, erkennt viel, Neu-Senden ist einfach) und **ECC** dort, wo man nicht neu
anfordern kann (Speicher). Unser Projekt nutzt CRC flächendeckend (CAN, SD, Ethernet);
ECC wäre der nächste Schritt für robusten Speicher – ein Ausblick, kein eigenes Kapitel.

## G15.10 Zusammenfassung

- Bits können auf **Leitung, Funk und in Speicher** kippen. Gegen diese Fehler hängt
  man **redundante Prüfbits** an, die aus den Nutzdaten berechnet werden.
- **Parität** (ein XOR-Bit) erkennt jede *ungerade* Zahl von Bitfehlern, aber **keine
  geraden** – also praktisch eine 1-Bit-Sicherung. Billig, aber schwach.
- Die **additive Prüfsumme** deckt mehr ab, ist aber blind für vertauschte und
  **sich kompensierende** Fehler.
- **CRC** liest die Nachricht als Polynom und nimmt den **Rest der Modulo-2-Division**
  (lauter XOR) durch ein festes **Generatorpolynom** als Prüfwert. Durchgerechnet:
  `M=1101`, `G=1011` → CRC `001`, Frame `1101001`; der Empfänger teilt wieder durch `G`
  und erwartet Rest 0.
- In Hardware ist das ein **LFSR** (Schieberegister mit XOR-Rückführung) – im Projekt
  die Funktion `crcnext` in `can_tx.v`.
- CRC ist stark gegen **Bündelfehler** (≤ Polynomgrad garantiert) und darum der
  Standard für Busse/Netze: **CAN CRC-15** (`0x4599`), **SD CRC7/CRC16**, **Ethernet
  CRC-32** (FCS).
- **Erkennung ≠ Korrektur:** CRC/Parität sagen nur „kaputt"; **ECC/Hamming** reparieren
  einzelne Bits – nötig im Speicher, wo man nicht neu anfordern kann.

---

*Dieses Grundlagen-Kapitel vertieft die CRC aus [E1 – CAN & CANopen](E1-can-canopen.md),
[K8 – SD-Karte & FAT](K8-code-sd-fat.md) und [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md).*
