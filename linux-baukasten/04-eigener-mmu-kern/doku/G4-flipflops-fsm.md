# G4 – Flipflops, Register und Zustandsautomaten

Im Grundlagen-Kapitel [G3](G3-boolesche-logik.md) haben wir Logik gebaut,
die **kein Gedächtnis** hat: Gatter, Multiplexer, Addierer. Ihr Ausgang hängt
*nur* davon ab, was gerade an den Eingängen liegt. Lege dieselben Eingänge an,
und du bekommst dasselbe Ergebnis – jedes Mal, sofort. Das ist **kombinatorische
Logik**.

Damit allein kann man keinen Computer bauen. Ein Computer muss sich etwas
**merken**: wo im Programm er gerade ist, welchen Wert ein Register hält, in
welchem Schritt eines langwierigen Zugriffs der Speicher-Controller steckt. Er
braucht **Zustand**. Dieses Kapitel zeigt, wie aus Logik ein Gedächtnis wird –
vom einzelnen rückgekoppelten Gatter bis zum vollständigen **Zustandsautomaten
(FSM)**, dem Grundmuster, nach dem *fast jeder* Baustein dieses Projekts gebaut
ist.

> **Merksatz:** Kombinatorik beantwortet „Was ist jetzt?". Sequentielle Logik
> beantwortet „Was war vorher?". Erst das Gedächtnis macht aus einer Schaltung
> eine Maschine.

## G4.1 Warum Speicher? Die Rückkopplung

Der entscheidende Trick heißt **Rückkopplung** (feedback): Man führt den Ausgang
einer Schaltung wieder auf ihren Eigang zurück. Dadurch hängt der neue Wert vom
*alten* Wert ab – die Schaltung „erinnert" sich.

Das einfachste Beispiel sind zwei über Kreuz verschaltete NICHT-ODER-Gatter
(NOR). Jedes Gatter treibt den Eingang des anderen:

```
        ┌──────────────┐
   S ──▶│              │
        │   NOR  (A)   ├──┬──▶ Q
     ┌─▶│              │  │
     │  └──────────────┘  │
     │                    │
     │  ┌──────────────┐  │
     └──┤              │◀─┘
        │   NOR  (B)   │
   R ──▶│              ├─────▶ Q̄  (invertiertes Q)
        └──────────────┘
```

Solange sich die beiden Gatter gegenseitig „stützen", bleibt der Ausgang `Q`
stabil – auch wenn man die Eingänge wieder loslässt. Die Schaltung **speichert
ein Bit**. Genau diese Rückkopplung unterscheidet sequentielle von
kombinatorischer Logik.

💡 **Hintergrund – wo ist hier der Speicher physisch?** Kein Kondensator, keine
magnetische Scheibe. Das Bit „lebt" einzig in der laufenden Rückkopplung: zwei
Transistorgruppen, die einander ihren Zustand bestätigen. Nimmt man die Spannung
weg, ist die Erinnerung sofort verloren. Deshalb ist dieser Speicher **flüchtig**
(volatil) – wie das ganze SRAM/BSRAM im FPGA aus [G2](02-fpga-grundlagen.md).

## G4.2 Das SR-Latch: das erste Gedächtnis

Die Schaltung aus G4.1 heißt **SR-Latch** (set/reset). Sie hat zwei Eingänge
und merkt sich ein Bit:

| S (Set) | R (Reset) | Q (danach) | Bedeutung                       |
|---------|-----------|------------|---------------------------------|
| 0       | 0         | Q (alt)    | **Halten** – Wert bleibt stehen |
| 1       | 0         | 1          | **Setzen** – Q wird 1           |
| 0       | 1         | 0          | **Rücksetzen** – Q wird 0       |
| 1       | 1         | –          | **verboten** (beide 0, instabil)|

Die erste Zeile ist das Entscheidende: Bei `S=R=0` **hält** das Latch seinen
alten Wert. Das ist das Gedächtnis. Mit `S` setzt man es auf 1, mit `R` auf 0.

⚠️ **Der verbotene Zustand.** Treibt man `S=1` *und* `R=1`, werden beide
Ausgänge 0 – das widerspricht der Idee „`Q` und `Q̄` sind entgegengesetzt".
Schlimmer: Lässt man beide gleichzeitig wieder los, „rennen" die Gatter um die
Wette, und welcher Wert sich einstellt, ist **zufällig**. Dieses Wettrennen
(race condition) ist der Urahn aller Timing-Probleme in der Digitaltechnik – und
der Grund, warum wir gleich zum getakteten Flipflop übergehen.

## G4.3 Das D-Latch: pegelgesteuert

Das rohe SR-Latch ist unhandlich (zwei Eingänge, verbotener Zustand). Praktischer
ist das **D-Latch**: Es hat einen Dateneingang `D` und einen **Freigabe-Eingang**
`EN` (enable).

- Solange `EN = 1`, ist das Latch **durchsichtig** (transparent): `Q` folgt `D`
  unmittelbar, wie ein Draht.
- Sobald `EN = 0`, **friert** das Latch den letzten Wert ein und hält ihn.

```
   D ──┬──────────────▶│ S-Zweig ┐
       │               │          │  SR-
   EN ─┼──────────────▶│          ├─ Latch ──▶ Q
       │  ┌──────┐     │          │
       └─▶│ NICHT├────▶│ R-Zweig ┘
          └──────┘
```

Weil `D` den Weg auf `S` und (invertiert) auf `R` steuert, ist der verbotene
Zustand ausgeschlossen. Das D-Latch heißt **pegelgesteuert** (level-triggered):
Es reagiert, *solange* der Pegel `EN` hoch ist – nicht auf einen Moment, sondern
auf eine ganze Zeitspanne.

Genau das ist das Problem. „Durchsichtig für eine ganze Weile" bedeutet: Zappelt
`D` während `EN=1`, zappelt `Q` mit. Für ein geordnetes Design wollen wir
stattdessen einen **exakten, scharfen Augenblick**, in dem der Wert übernommen
wird. Dieser Wunsch führt direkt zum Flipflop.

## G4.4 Das D-Flipflop: flankengesteuert – der Grundbaustein

Das **D-Flipflop (DFF)** übernimmt den Wert von `D` nicht während eines Pegels,
sondern **im Moment einer Taktflanke** – üblicherweise der **steigenden Flanke**
(rising edge), dem Übergang des Taktsignals von 0 auf 1.

```
      Takt  __┌──┐    ┌──┐    ┌──┐
      clk  ___│  └────┘  └────┘  └──
              ▲        ▲        ▲
              │        │        │
          steigende Flanken: NUR hier wird D übernommen
```

Zwischen den Flanken ist der Ausgang `Q` **vollständig taub**: Egal was `D`
macht, `Q` ändert sich nicht. Erst wenn die nächste steigende Flanke kommt, wird
der dann anliegende `D`-Wert übernommen und bis zur übernächsten Flanke gehalten.

| Eingang | Bei steigender Flanke | Zwischen den Flanken |
|---------|-----------------------|----------------------|
| D       | wird nach Q übernommen| wird ignoriert       |
| Q       | = D (von der Flanke)  | hält den Wert        |

Der Unterschied Latch ↔ Flipflop ist der Kern dieses Kapitels:

| Eigenschaft        | D-Latch (pegelgesteuert)        | D-Flipflop (flankengesteuert)   |
|--------------------|---------------------------------|---------------------------------|
| Reagiert auf       | **Pegel** von EN (ganze Dauer)  | **Flanke** von clk (ein Moment) |
| Transparent        | ja, solange EN=1                | nie – nur an der Flanke         |
| Verhalten von Q    | folgt D, solange offen          | ändert sich nur zur Flanke      |
| Nutzung heute      | selten, Sonderfälle             | **Standard** in jedem Design    |

💡 **Hintergrund – wie macht man aus Latches ein Flipflop?** Man schaltet zwei
D-Latches hintereinander (Master-Slave), die mit *entgegengesetzten* Taktpegeln
freigegeben werden. Das Master-Latch übernimmt, während der Takt tief ist; im
Moment des Taktwechsels gibt es den Wert an das Slave-Latch weiter, das ihn dann
hält. Das Ergebnis: Übernahme in genau einem scharfen Augenblick – der steigenden
Flanke. Du musst diese Konstruktion nicht selbst bauen; die Toolchain erzeugt
DFFs aus deinem Verilog. Aber es erklärt, *warum* „Flanke" und nicht „Pegel".

📐 **Diagramm – das Master-Slave-D-Flipflop.** Zwei D-Latches hintereinander, mit
entgegengesetzten Taktpegeln freigegeben: Während der Takt tief ist, nimmt das
Master-Latch den Wert auf; im Moment der steigenden Flanke reicht es ihn an das
Slave-Latch weiter, das ihn bis zur nächsten Flanke hält. Das Resultat ist die
gewünschte **flankengenaue** Übernahme.

```mermaid
flowchart LR
    D["Eingang D"] --> M["Master-Latch · nimmt auf bei Takt tief"]
    M --> S["Slave-Latch · gibt aus bei Takt hoch"]
    S --> Q["Ausgang Q · flankengenau gehalten"]
    CLK["clk"] -.->|"Takt tief · Master transparent"| M
    CLK -.->|"steigende Flanke · Übergabe an Slave"| S
```

🔧 **In Verilog** ist genau dieses D-Flipflop der getaktete Block
`always @(posedge clk)` aus [Kapitel 3](03-verilog-crashkurs.md): Jedes `reg`,
dem du dort mit `<=` zuweist, wird zu einem DFF. Der Satz „alle Register ändern
sich gleichzeitig bei der Flanke" ist nichts anderes als die Flankensteuerung
aller DFFs an *einem* gemeinsamen Takt.

So sieht ein einzelnes D-Flipflop in Verilog aus – der kleinste getaktete
Baustein überhaupt:

```verilog
// D-Flipflop mit synchronem Reset: der Grundbaustein allen Speichers.
module dff(
    input  wire clk,     // Takt - nur die steigende Flanke zaehlt
    input  wire rst,     // synchroner Reset (wirkt nur zur Flanke)
    input  wire d,       // Dateneingang
    output reg  q        // gespeicherter Wert
);
    // 'posedge clk' = genau der scharfe Moment der steigenden Flanke.
    always @(posedge clk) begin
        if (rst) q <= 1'b0;   // bei Reset: 0 uebernehmen
        else     q <= d;      // sonst: den anliegenden D-Wert einfrieren
    end
endmodule
```

Der Zuweisungspfeil `<=` (nichtblockierend) ist dabei kein Zufall: Er sagt „nimm
den Wert, der *vor* der Flanke anliegt". Genau deshalb können alle Flipflops
gleichzeitig ihre Nachbarn lesen und schreiben, ohne sich in die Quere zu kommen.

## G4.5 Das Register: n Flipflops nebeneinander

Ein einzelnes DFF speichert **ein** Bit. Legt man `n` davon nebeneinander und
schließt alle an **denselben Takt** an, bekommt man ein **Register** – einen
Speicher für ein `n`-Bit-Wort:

```
         clk ───┬──────┬──────┬──────┬───      (ein gemeinsamer Takt)
                │      │      │      │
   D[3] ──▶ ┌───┴──┐┌──┴───┐┌─┴────┐┌┴─────┐
   D[2] ──▶ │ DFF  ││ DFF  ││ DFF  ││ DFF  │
   D[1] ──▶ │  3   ││  2   ││  1   ││  0   │
   D[0] ──▶ └───┬──┘└──┬───┘└─┬────┘└┬─────┘
             Q[3]   Q[2]   Q[1]   Q[0]       → 4-Bit-Wort
```

Bei jeder steigenden Flanke übernehmen alle vier Flipflops gleichzeitig ihren
`D`-Wert. So entsteht aus Flipflops der Speicher, den wir überall brauchen:

- Die **32 Prozessor-Register** `x0`–`x31` sind 32 solcher 32-Bit-Register
  (siehe [Kapitel 5](05-prozessor-grundlagen.md), Abschnitt 5.2).
- Der **Programmzähler (PC)** ist ein einzelnes 32-Bit-Register.
- Jede **Pipeline-/Zwischenstufe** in einem Controller ist ein Register.

📐 **Diagramm – Register als Taktflanken-Schnappschuss:**

```
             │ vor Flanke │ FLANKE │ nach Flanke │
   D (Eingang)   0xABCD        ↑        0x1234     ← D darf sich ändern
   Q (gespeich.) 0x0000      0xABCD     0xABCD     ← Q = der Wert ZUR Flanke
                              └── hier übernommen, dann gehalten
```

Das Register ist damit die Hardware-Entsprechung einer Variablen: Es behält
seinen Wert, bis eine Taktflanke einen neuen hineinschreibt.

## G4.6 Takt, Setup- und Hold-Zeit: die Spielregeln

Ein Flipflop übernimmt `D` „zur Flanke" – aber ganz so punktgenau ist die Physik
nicht. Damit ein DFF einen *verlässlichen* Wert übernimmt, muss `D` ein kleines
Zeitfenster um die Flanke herum **stabil** anliegen:

- **Setup-Zeit (t_su):** `D` muss schon eine kurze Weile **vor** der Flanke
  feststehen.
- **Hold-Zeit (t_h):** `D` muss noch eine kurze Weile **nach** der Flanke
  stabil bleiben.

```
                         Taktflanke
                             ▼
   clk ────────────────┐ ┌───────────
                       └─┘
            ┌── t_su ──┐ ┌── t_h ──┐
   D   ─────┤  stabil  │ │ stabil  ├──────  ← in diesem Fenster NICHT ändern!
            └──────────┴─┴─────────┘
```

Verletzt man dieses Fenster – ändert sich `D` genau im kritischen Moment –,
gerät das Flipflop in einen unentschiedenen Schwebezustand.

⚠️ **Metastabilität.** Das ist genau jener Schwebezustand: Der Ausgang des DFF
pendelt für eine Weile zwischen 0 und 1, statt sich sofort zu entscheiden. Meist
„kippt" er nach kurzer Zeit auf einen gültigen Wert – aber auf welchen, ist nicht
vorhersagbar, und selten dauert es ungewöhnlich lange. In einer durchgetakteten
Schaltung mit eingehaltenen Setup/Hold-Zeiten passiert das **nie**. Gefährlich
wird es nur an den Rändern des Chips, wo **asynchrone** Signale hereinkommen
(ein Taster, ein Signal aus einer anderen Taktdomäne). Dort setzt man einen
**Synchronisierer** ein: zwei DFFs hintereinander, die dem Signal zwei Takte Zeit
geben, sich zu beruhigen, bevor der Rest der Schaltung es sieht.

💡 **Hintergrund – woher kommt die maximale Taktfrequenz?** Zwischen zwei
Registern liegt kombinatorische Logik (z. B. die ALU). Ein Signal braucht Zeit,
um da durchzulaufen (Gatter- und Leitungslaufzeiten). Diese längste Strecke heißt
**kritischer Pfad**. Der Takt darf erst dann die nächste Flanke bringen, wenn das
Signal den kritischen Pfad durchlaufen *und* noch die Setup-Zeit des Zielregisters
erfüllt hat. Kurz: **t_takt ≥ t_logik + t_setup**. Daraus ergibt sich die
maximale Taktfrequenz (bei uns 27 MHz) – nicht aus einer willkürlichen Wahl,
sondern aus der Physik des langsamsten Pfades. Die Toolchain rechnet das im
**Timing-Report** aus (siehe [Kapitel 4](04-toolchain.md)).

## G4.7 Synchrones Design: warum ein gemeinsamer Takt

Fast die gesamte heutige Digitaltechnik – und jeder Baustein dieses Projekts –
folgt dem Prinzip **synchrones Design**: Alle Flipflops hängen am **selben Takt**
und wechseln ihren Zustand **gemeinsam** an derselben Flanke.

Das klingt einschränkend, ist aber ein Befreiungsschlag:

| Ohne gemeinsamen Takt (asynchron) | Mit gemeinsamem Takt (synchron)      |
|-----------------------------------|--------------------------------------|
| Jeder Teil tickt für sich         | Alles im Gleichschritt               |
| Wettrennen zwischen Pfaden        | Keine Rennen: ein fester Moment      |
| Timing extrem schwer zu beweisen  | Timing = ein Setup/Hold-Check je Pfad|
| Kaum von Werkzeugen prüfbar       | Werkzeuge rechnen f_max automatisch  |

Der Gewinn: Man muss nur garantieren, dass **jeder** Pfad zwischen zwei Flipflops
innerhalb einer Taktperiode fertig wird. Dann „passt" das ganze Design
automatisch zusammen, egal wie komplex es ist. Deshalb hat unser SoC genau **einen
27-MHz-Takt**, der durch alles läuft (nur wenige Sonderfälle wie das SDRAM haben
eine eigene, abgeleitete Taktdomäne mit sauberem Übergang).

> **Merksatz:** Synchrones Design tauscht ein bisschen Geschwindigkeit gegen sehr
> viel Vorhersagbarkeit. Es ist der Grund, warum man große Chips überhaupt
> beherrschen kann.

## G4.8 Zwei klassische Register-Schaltungen: Zähler und Schieberegister

Bevor wir zur allgemeinen FSM kommen, zwei einfache, allgegenwärtige
Register-Schaltungen – beides sind sequentielle Bausteine aus Flipflops.

### Der Zähler

Ein **Zähler** ist ein Register, dessen neuer Wert der um 1 erhöhte alte Wert
ist. Rückkopplung in Reinform: `Q_neu = Q_alt + 1` an jeder Flanke.

```
   ┌──────────────────────────────┐
   │   Register (n DFFs)   Q ─────┼──┬──▶ Ausgang
   └──────────▲───────────────────┘  │
              │        ┌──────┐       │
              └────────┤  +1  │◀──────┘
                       └──────┘   (kombinatorischer Addierer)
```

Die blinkende LED aus [Kapitel 3](03-verilog-crashkurs.md) war genau das: ein
25-Bit-Zähler, dessen oberstes Bit man als LED herausführt. Zähler sind überall:
Taktteiler, Timeouts, Baudraten-Generatoren (siehe die UART in
[K5](05-prozessor-grundlagen.md) und den Timer).

### Das Schieberegister

Ein **Schieberegister** ist eine Kette von Flipflops, bei der jedes seinen Wert
an den Nachbarn weiterreicht. An jeder Flanke „wandert" das Bitmuster um eine
Stelle:

```
   seriell ──▶┌───┐──▶┌───┐──▶┌───┐──▶┌───┐──▶ seriell
     rein     │DFF│   │DFF│   │DFF│   │DFF│      raus
              └───┘   └───┘   └───┘   └───┘
               ▲       ▲       ▲       ▲
               └───────┴── clk ┴───────┘
```

Damit verwandelt man **seriell** (Bit für Bit über *eine* Leitung) in **parallel**
(ganzes Wort auf vielen Leitungen) und zurück. Das ist das Herz jeder seriellen
Schnittstelle: **SPI** schiebt ein Byte Bit für Bit über eine Leitung hinaus und
gleichzeitig eines herein. Unser SD-Karten- und W5500-Ethernet-Zugriff tut genau
das (siehe [K8](K8-spi-sd.md) und [K9](K9-ethernet-w5500.md)).

## G4.9 Der endliche Zustandsautomat (FSM)

Zähler und Schieberegister folgen einer **festen** Regel. Oft brauchen wir mehr:
eine Schaltung, die je nach Situation **unterschiedlich** weitermacht – erst
holen, dann rechnen, dann speichern; oder warten, bis ein Handshake kommt. Das
leistet der **endliche Zustandsautomat** (FSM, Finite State Machine).

Eine FSM besteht aus drei Teilen:

1. **Zustandsspeicher** – ein Register, das den aktuellen **Zustand** hält
   (z. B. `FETCH`, `EXEC`, `WAIT`). Das ist der sequentielle Teil (DFFs).
2. **Übergangsfunktion** – eine kombinatorische Logik, die aus *aktuellem
   Zustand* + *Eingängen* den **nächsten Zustand** berechnet.
3. **Ausgabefunktion** – eine kombinatorische Logik, die aus dem Zustand (und
   evtl. den Eingängen) die **Ausgangssignale** erzeugt (Steuersignale).

📐 **Diagramm – der Aufbau jeder FSM:**

```mermaid
flowchart LR
    E["Eingänge"] --> UE["Übergangsfunktion · kombinatorisch"]
    ZR["Zustandsregister · DFFs"] --> UE
    UE -->|"nächster Zustand"| ZR
    ZR --> AF["Ausgabefunktion · kombinatorisch"]
    AF --> A["Ausgänge"]
    CLK["clk"] -.->|"Flanke"| ZR
```

Man sieht die drei Teile und die zentrale Rückkopplung: Das Zustandsregister
speist die Übergangsfunktion, deren Ergebnis bei der nächsten Flanke zum neuen
Zustand wird. **Eine FSM ist nichts anderes als ein Register mit kluger
Rückkopplung** – genau das Muster aus G4.1, nur allgemein.

## G4.10 Moore vs. Mealy: zwei Arten, die Ausgabe zu bilden

Es gibt zwei Spielarten, je nachdem, *woraus* die Ausgangssignale gebildet
werden:

- **Moore-Automat:** Die Ausgabe hängt **nur vom Zustand** ab. Jeder Zustand hat
  seine feste Ausgabe. Die Ausgänge ändern sich nur, wenn der Zustand wechselt –
  also synchron zum Takt, schön „sauber".
- **Mealy-Automat:** Die Ausgabe hängt **vom Zustand *und* den Eingängen** ab.
  Dadurch kann die Ausgabe schon *innerhalb* eines Zustands auf eine
  Eingangsänderung reagieren – schneller, aber die Ausgänge können kurz zappeln
  (sie sind kombinatorisch an die Eingänge gekoppelt).

| Eigenschaft        | Moore                       | Mealy                          |
|--------------------|-----------------------------|--------------------------------|
| Ausgabe hängt ab von | nur Zustand               | Zustand **und** Eingänge       |
| Reaktion           | einen Takt später (synchron)| sofort (noch im selben Takt)   |
| Ausgänge           | glatt, flanken-sauber       | können „glitchen"              |
| Zahl der Zustände  | oft etwas mehr              | oft etwas weniger              |
| Gut für            | saubere Steuersignale       | schnelle Reaktion, Handshakes  |

📐 **Diagramm – wo die Ausgabe abgegriffen wird:**

```
   MOORE:   Eingänge ─▶[Übergang]─▶(Zustand)─▶[Ausgabe]─▶ Ausgänge
                                        └── nur der Zustand zählt

   MEALY:   Eingänge ─┬─▶[Übergang]─▶(Zustand)─┐
                      └──────────────────────▶[Ausgabe]─▶ Ausgänge
                                        Zustand UND Eingänge
```

💡 **In der Praxis** mischt man beides frei. Unser Prozessor, der
SDRAM-Controller und die SPI-Logik sind im Kern **Moore-artig** (die
Steuersignale hängen am Zustand), nutzen aber an den Handshake-Stellen
Mealy-artige Übergänge (der *nächste* Zustand hängt von `mem_ready`,
`spi_done` usw. ab). Man muss die beiden Begriffe nicht dogmatisch trennen –
wichtig ist, zu verstehen, *woher* ein Ausgangssignal seinen Wert bekommt.

## G4.11 Ein durchgerechnetes Beispiel: die Ampel-FSM

Nichts erklärt eine FSM besser als ein vollständiges kleines Beispiel. Wir bauen
eine **Fußgänger-Ampel** mit vier Zuständen. Sie ist ein **Moore-Automat**: Jeder
Zustand bestimmt direkt die Lampen.

**Die Zustände und ihre Ausgabe (Moore – Ausgabe hängt nur vom Zustand ab):**

| Zustand   | Rot | Gelb | Grün | Bedeutung                 | Dauer     |
|-----------|-----|------|------|---------------------------|-----------|
| `ROT`     | 1   | 0    | 0    | Autos halten              | lang      |
| `ROTGELB` | 1   | 1    | 0    | „gleich grün"             | kurz      |
| `GRUEN`   | 0   | 0    | 1    | Autos fahren              | lang      |
| `GELB`    | 0   | 1    | 0    | „gleich rot"              | kurz      |

Die Übergänge steuert ein **Timer** (ein Zähler aus G4.8): Läuft die Zeit des
Zustands ab, meldet er `t_abgelaufen = 1`, und die FSM geht in den nächsten
Zustand. Zusätzlich gibt es einen **Anforderungsknopf** `anf` (ein Fußgänger
drückt): Er darf den Wechsel von `GRUEN` erst erlauben, wenn jemand warten will –
das macht einen Übergang **Mealy-artig** (er hängt vom Eingang `anf` ab).

📐 **Diagramm – die Ampel als Zustandsautomat:**

```mermaid
flowchart LR
    START(["Start"]) --> ROT["ROT · rot gleich 1"]
    ROT -->|"t_abgelaufen"| ROTGELB["ROT und GELB · rot gleich 1 · gelb gleich 1"]
    ROTGELB -->|"t_abgelaufen"| GRUEN["GRÜN · gruen gleich 1"]
    GRUEN -->|"t_abgelaufen und anf"| GELB["GELB · gelb gleich 1"]
    GELB -->|"t_abgelaufen"| ROT
```

**Die Zustandsübergangstabelle** – sie listet für jede Kombination aus aktuellem
Zustand und Eingängen den Folgezustand auf. Das ist die vollständige, formale
Beschreibung der Übergangsfunktion:

| Aktueller Zustand | `t_abgelaufen` | `anf` | Nächster Zustand |
|-------------------|----------------|-------|------------------|
| `ROT`             | 0              | –     | `ROT`  (warten)  |
| `ROT`             | 1              | –     | `ROTGELB`        |
| `ROTGELB`         | 0              | –     | `ROTGELB`        |
| `ROTGELB`         | 1              | –     | `GRUEN`          |
| `GRUEN`           | 0              | –     | `GRUEN`          |
| `GRUEN`           | 1              | 0     | `GRUEN` (niemand wartet) |
| `GRUEN`           | 1              | 1     | `GELB`           |
| `GELB`            | 0              | –     | `GELB`           |
| `GELB`            | 1              | –     | `ROT`            |

So liest man die Tabelle: „Wenn ich im Zustand `ROT` bin und der Timer ist noch
nicht abgelaufen (`t_abgelaufen=0`), bleibe ich in `ROT`." Jede Zeile ist ein
Pfeil im Diagramm. Zusammen beschreiben sie das Verhalten der Ampel **lückenlos**
– es gibt keinen Fall, der offen bleibt. Genau diese Vollständigkeit ist der Wert
einer Übergangstabelle: Sie zwingt dich, *jede* Situation zu bedenken.

🔧 **Als Verilog** wäre das exakt das `case`-Schema aus
[Kapitel 3](03-verilog-crashkurs.md), Abschnitt 3.7: ein `reg [1:0] state` für
die vier Zustände, ein `always @(posedge clk)` mit `case (state)`, und in jedem
Zweig die Zuweisung des Folgezustands nach obiger Tabelle. Die Lampen `rot`,
`gelb`, `gruen` kämen aus einem kombinatorischen `always @*`, das nur vom
`state` abhängt (Moore). Mehr Zustände, mehr Eingänge – das Muster bleibt
identisch.

🔧 **Die ganze Ampel als Verilog.** Hier sieht man die drei FSM-Teile aus G4.9
sauber getrennt: ein `reg` als **Zustandsregister**, ein getakteter `case` als
**Übergangsfunktion** und ein kombinatorischer `always @*` als
**Ausgabefunktion**:

```verilog
module ampel(
    input  wire clk,
    input  wire t_abgelaufen,   // Timer meldet: Zustandszeit vorbei
    input  wire anf,            // Fussgaenger-Anforderung
    output reg  rot, gelb, gruen
);
    // Zustandskodierung - 2 Bit reichen fuer 4 Zustaende
    localparam ROT = 2'd0, ROTGELB = 2'd1, GRUEN = 2'd2, GELB = 2'd3;
    reg [1:0] state = ROT;      // das Zustandsregister (DFFs)

    // 1) Uebergangsfunktion: sequentiell, getaktet -> naechster Zustand
    always @(posedge clk) begin
        case (state)
            ROT:     if (t_abgelaufen)        state <= ROTGELB;
            ROTGELB: if (t_abgelaufen)        state <= GRUEN;
            GRUEN:   if (t_abgelaufen && anf) state <= GELB;  // Mealy-artige Bedingung
            GELB:    if (t_abgelaufen)        state <= ROT;
        endcase
    end

    // 2) Ausgabefunktion: rein kombinatorisch, haengt NUR am Zustand -> Moore
    always @* begin
        rot   = (state == ROT) || (state == ROTGELB);
        gelb  = (state == ROTGELB) || (state == GELB);
        gruen = (state == GRUEN);
    end
endmodule
```

Vergleiche Zeile für Zeile mit der Zustandsübergangstabelle oben: Jeder
`case`-Zweig ist eine Tabellenzeile, jeder Pfeil im Diagramm eine `state <=`
-Zuweisung. Genau diese mechanische Entsprechung macht FSMs so verlässlich –
man kann das Verhalten aus der Tabelle direkt ablesen.

## G4.12 Ein zweites Beispiel: ein Handshake-Protokoll

Ampeln sind anschaulich, aber unsere Hardware spricht vor allem **Protokolle**.
Erinnere dich an den `ready`-Handshake des Speicherbusses aus
[Kapitel 5](05-prozessor-grundlagen.md), Abschnitt 5.4. Auch die **Master-Seite**
eines solchen Zugriffs ist eine kleine FSM:

```mermaid
flowchart LR
    START(["Start"]) --> IDLE["IDLE · valid gleich 0"]
    IDLE -->|"Zugriff gewünscht"| REQ["REQUEST · valid gleich 1"]
    REQ -->|"ready gleich 0 · warten"| REQ
    REQ -->|"ready gleich 1"| DONE["ÜBERNEHMEN · Daten lesen"]
    DONE -->|"fertig"| IDLE
```

Der spannende Übergang ist `REQ --> REQ` bei `ready=0`: Die FSM **wartet auf sich
selbst**, bleibt im selben Zustand, solange der Speicher noch nicht `ready`
meldet. Das ist exakt der Mechanismus, mit dem die CPU auf langsamen Speicher
wartet. Und so sehen die Signale zeitlich aus:

```
   Takt       1     2     3     4     5
   Zustand  IDLE   REQ   REQ   DONE  IDLE
   valid    __┌──────────────┐________
             _│              │        
   ready    ___________┌─────┐________    ← Speicher antwortet erst in Takt 4
             __________│     │        
   rdata    ──────────⟨ gültig ⟩──────    ← übernehmen, wenn ready=1
```

In Takt 2 setzt die FSM `valid=1` und wartet. Der Speicher braucht bis Takt 4,
dann meldet er `ready=1`, die FSM liest `rdata` und geht über `DONE` zurück nach
`IDLE`. Dieselbe FSM funktioniert mit 1-Takt-RAM und mit vielzyklischem SDRAM –
sie **wartet einfach so lange, wie nötig**. Das ist die Stärke der
Zustandsmaschine: Ablauf und Zeit sauber getrennt.

## G4.13 Der rote Faden: alles ist eine FSM

Jetzt der Zusammenhang, der dieses ganze Buch trägt. Wenn du die FSM verstanden
hast, verstehst du die **Architektur jedes einzelnen Bausteins** dieses Projekts.
Sie sind alle nach demselben Muster gebaut: Zustandsregister + Übergangstabelle +
Ausgabe.

| Baustein                 | Kapitel | Zustände (vereinfacht)                         |
|--------------------------|---------|------------------------------------------------|
| Prozessor-Kern (CPU)     | [K4](K4-prozessor.md) | `FETCH → DECODE → EXEC → MEM → WB`  |
| SDRAM-Controller         | [K6](K6-code-sdram32.md)     | `INIT → IDLE → ACTIVE → READ/WRITE → PRECHARGE` |
| SPI / SD-Karte           | [K8](K8-spi-sd.md)    | `IDLE → CMD → SHIFT(8×) → RESP → DONE`     |
| Ethernet (W5500)         | [K9](K9-ethernet-w5500.md) | `IDLE → OPCODE → ADDR → DATA → DONE`  |

Schau sie dir nebeneinander an: Vier völlig verschiedene Aufgaben – Befehle
ausführen, DRAM auffrischen, ein Byte seriell schieben, ein Ethernet-Register
lesen – und doch **dasselbe Skelett**. Jeder hat ein Zustandsregister, eine
Handvoll Zustände, Übergänge, die oft auf ein `ready`/`done`-Signal warten, und
Ausgangssignale, die vom Zustand abhängen.

> **Merksatz:** Es gibt in diesem Projekt keinen einzigen großen „Trick". Es gibt
> nur immer wieder dasselbe Prinzip – ein Register, das sich an seinem eigenen
> Ausgang entlanghangelt – in immer neuem Gewand. Wer *eine* FSM liest, liest
> *alle*.

💡 **Hintergrund – warum ist das so universell?** Jede Aufgabe, die aus
**Schritten in einer Reihenfolge** besteht und dabei auf Ereignisse **warten**
muss, ist im Kern eine FSM. Das trifft auf praktisch jede Hardware-Steuerung zu.
Software löst solche Abläufe mit einer Schleife und Variablen; Hardware löst sie
mit einem Zustandsregister und einer Übergangstabelle. Es ist dasselbe Denken,
nur einmal in der Zeit (Software) und einmal im Raum aus Gattern (Hardware).

## G4.14 Zusammenfassung

- **Rückkopplung** – den Ausgang auf den Eingang zurückführen – erzeugt
  **Gedächtnis**. Das ist der Schritt von kombinatorischer zu **sequentieller**
  Logik.
- Das **SR-Latch** speichert ein Bit, hat aber einen verbotenen Zustand; das
  **D-Latch** ist **pegelgesteuert** (transparent, solange `EN=1`).
- Das **D-Flipflop** ist **flankengesteuert**: Es übernimmt `D` nur in einem
  scharfen Augenblick – der **steigenden Taktflanke**. Das ist der **Grundbaustein**
  allen Speichers.
- `n` Flipflops am gemeinsamen Takt bilden ein **Register** (ein `n`-Bit-Wort):
  PC, die 32 CPU-Register, jede Zwischenstufe.
- **Setup-/Hold-Zeit** sind die Spielregeln ums Taktfenster; ihre Verletzung
  führt zu **Metastabilität**. Der **kritische Pfad** legt die maximale
  Taktfrequenz fest.
- **Synchrones Design** (ein gemeinsamer Takt für alles) tauscht etwas Tempo
  gegen sehr viel **Vorhersagbarkeit** – deshalb ist es Standard.
- **Zähler** und **Schieberegister** sind die einfachsten sequentiellen
  Bausteine (Taktteiler, serielle Schnittstellen).
- Ein **endlicher Zustandsautomat (FSM)** = Zustandsregister + Übergangsfunktion
  + Ausgabefunktion. **Moore** (Ausgabe nur aus Zustand) vs. **Mealy** (auch aus
  Eingängen).
- Eine **Zustandsübergangstabelle** beschreibt das Verhalten lückenlos – jede
  Zeile ist ein Pfeil im Zustandsdiagramm.
- **Der rote Faden:** Prozessor, SDRAM-Controller, SPI/SD und W5500
  ([K4](K4-prozessor.md), [K6](K6-code-sdram32.md), [K8](K8-spi-sd.md),
  [K9](K9-ethernet-w5500.md)) sind **alle** FSMs. Wer FSMs versteht, versteht die
  ganze Hardware dieses Buches.

Damit ist der Werkzeugkasten der Digitaltechnik vollständig: Aus [G3](G3-boolesche-logik.md)
die rechnende Logik, aus G4 das Gedächtnis und die Ablaufsteuerung. Alles, was
in den Code-Durchgang-Kapiteln folgt, ist eine Komposition aus genau diesen
beiden Zutaten.

---

*Weiter mit [G5 – Vom Logikgatter zum Speicherwort: RAM, ROM und Busse](G5-speicher-busse.md).*
