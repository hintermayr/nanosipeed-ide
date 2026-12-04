# G5 – Takt, Timing und Pipelining

In [G4](G4-flipflop-setup-hold.md) haben wir gesehen, dass ein Flipflop seinen
Eingang nur dann korrekt übernimmt, wenn der Wert **vor** der Taktflanke lange
genug stabil anliegt (Setup-Zeit) und **danach** noch kurz stehen bleibt
(Hold-Zeit). Aus dieser kleinen Regel folgt etwas Großes: Ein digitales Design
kann **nicht beliebig schnell** getaktet werden. Dieses Kapitel erklärt, warum,
und führt von dort zum wichtigsten Trick des Prozessorbaus – dem **Pipelining**.

Wir bleiben dabei ehrlich: Unser eigener RISC-V-Kern ist **mehrzyklig**, *nicht*
gepipelined. Er erreicht nur eine bescheidene maximale Taktfrequenz, und wir
takten das Tang Nano 20K bewusst mit sicheren 27 MHz. Genau an diesem realen
Projekt-Faktum lässt sich hervorragend zeigen, *warum* man überhaupt pipelinen
würde – und warum wir es (noch) nicht tun.

## G5.1 Der Takt: Periode und Frequenz

Ein synchrones Design marschiert im Takt eines **Taktsignals** (clock). Das ist
ein Rechtecksignal, das unablässig zwischen 0 und 1 wechselt. Bei jeder
**steigenden Flanke** (0 → 1) übernehmen alle Flipflops gleichzeitig ihren neuen
Wert. Zwischen zwei Flanken rechnet die Kombinatorik.

```
   Takt    ▁▁▔▔▔▔▁▁▁▁▔▔▔▔▁▁▁▁▔▔▔▔▁▁
             ↑       ↑       ↑
           Flanke  Flanke  Flanke     ← hier übernehmen alle Flipflops
           |───── T ──────|
              Periode
```

Zwei Zahlen beschreiben den Takt:

| Größe | Symbol | Bedeutung | Beispiel |
|-------|--------|-----------|----------|
| **Periode** | T | Dauer eines vollen Taktzyklus | 37 ns |
| **Frequenz** | f | Takte pro Sekunde, `f = 1/T` | 27 MHz |

Die beiden sind nur **zwei Sichten auf dieselbe Sache**: `f = 1 / T`. Ein
schnellerer Takt bedeutet eine kürzere Periode – und damit **weniger Zeit** für
die Kombinatorik zwischen zwei Flanken.

💡 **Hintergrund – die Umrechnung im Kopf.** 1 MHz entspricht einer Periode von
1000 ns (1 µs). Also: 27 MHz → `1000/27 ≈ 37 ns`; 100 MHz → 10 ns; 1 GHz → 1 ns.
Je höher die Frequenz, desto brutaler das Zeitbudget. Bei 27 MHz haben wir 37 ns
pro Takt – gemütlich. Ein moderner PC-Prozessor mit 4 GHz hat nur 0,25 ns. In
dieser Winzigkeit müssen Signale durch Logik **und** über Leitungen laufen.

## G5.2 Warum ein Design eine maximale Taktfrequenz hat

Die zentrale Frage lautet: Wie schnell *darf* ich mein Design takten? Die Antwort
steckt in der Setup-Regel aus [G4](G4-flipflop-setup-hold.md). Betrachten wir die
einfachste Timing-Einheit der Welt: zwei Flipflops mit etwas Logik dazwischen.

📐 **Diagramm – die Grund-Timing-Zelle (Register → Logik → Register):**

```mermaid
flowchart LR
    CLK["clk"] -.-> FFA
    CLK -.-> FFB
    FFA["FF A · Quelle"] -->|"t_cq"| L["Kombinatorik · ALU · Addierer · t_logic"]
    L -->|"Leitung t_wire"| FFB["FF B · Ziel"]
```

Bei der Taktflanke schiebt Flipflop A seinen neuen Wert hinaus. Dieser Wert muss
*vor der nächsten Flanke* am Eingang von Flipflop B stabil anliegen – und zwar
schon um die Setup-Zeit `t_setup` **früher**. Addieren wir alle Verzögerungen auf
dem Weg, muss gelten:

```
   T  ≥  t_cq  +  t_logic  +  t_wire  +  t_setup
   │       │        │           │          │
   │       │        │           │          └─ Setup-Reserve am Ziel-FF (G4)
   │       │        │           └──────────── Leitungslaufzeit
   │       │        └──────────────────────── Verzögerung durch die Logik
   │       └───────────────────────────────── Clock-to-Q des Quell-FF
   └───────────────────────────────────────── verfügbare Taktperiode
```

Daraus folgt direkt die **maximale Taktfrequenz**:

```
   T_min  =  t_cq + t_logic + t_wire + t_setup
   f_max  =  1 / T_min
```

⚠️ **Die harte Grenze.** Wird der Takt **schneller** als `f_max`, reicht die Zeit
nicht mehr, bis der Wert am Ziel-Flipflop stabil ist. Das Flipflop tastet dann
einen Wert ab, der noch „in Bewegung" ist – es verletzt die Setup-Zeit. Die Folge
ist entweder ein schlicht **falscher** Wert oder, noch tückischer,
**Metastabilität**: Der Ausgang pendelt unentschieden zwischen 0 und 1. Das ist
kein theoretisches Risiko – es ist *der* Grund, warum man ein Design nicht einfach
„höher drehen" darf. Timing-Fehler äußern sich als sporadische, unreproduzierbare
Abstürze.

💡 **Hintergrund – was macht der Synthese-Werkzeugflow?** Nach Place & Route
analysiert das Werkzeug (bei uns `nextpnr`) **jeden einzelnen** dieser Pfade und
rechnet seine Verzögerung aus den FPGA-Daten aus (Laufzeit durch LUTs, durch die
Verdrahtungsmatrix, Leitungslängen). Es meldet am Ende die errechnete `f_max`.
Diese Zahl ist eine **Garantie des Werkzeugs**: „So schnell darf, so langsam muss."

## G5.3 Der kritische Pfad bestimmt f_max

Ein echtes Design hat nicht *einen* Pfad zwischen Flipflops, sondern **Tausende**.
Jeder hat seine eigene Verzögerung. Für die maximale Taktfrequenz zählt aber nur
**einer**: der **langsamste**. Er heißt der **kritische Pfad** (critical path).

Die Logik ist simpel und unerbittlich: Alle Flipflops teilen sich *denselben*
Takt. Die Periode muss also für den **langsamsten** Pfad reichen – sonst kippt
genau dieser eine. Der schnellste Pfad bringt nichts; die Kette ist so schwach wie
ihr schwächstes Glied.

```
   Pfad 1:  FF ─[kurze Logik]────────────── FF    12 ns   ✓ locker
   Pfad 2:  FF ─[mittlere Logik]─────────── FF    19 ns   ✓
   Pfad 3:  FF ─[LANGE Logik-Kette]──────── FF    26 ns   ← KRITISCHER PFAD
   Pfad 4:  FF ─[kurze Logik]────────────── FF     9 ns   ✓
                                              │
            T_min = 26 ns  →  f_max = 1/26 ns ≈ 38 MHz
```

Dasselbe als Graph: Zwischen den Quell- und den Ziel-Flipflops liegen viele
parallele Pfade. Für den Takt zählt allein der **längste** – er zieht die ganze
Schaltung herunter, so wie das langsamste Glied das Tempo einer Kette bestimmt.

```mermaid
flowchart LR
    FFQ["Quell-Flipflops"] --> P1["Pfad 1 · kurze Logik · 12 ns"]
    FFQ --> P2["Pfad 2 · mittlere Logik · 19 ns"]
    FFQ --> P3["Pfad 3 · lange Kette · 26 ns · KRITISCH"]
    FFQ --> P4["Pfad 4 · kurze Logik · 9 ns"]
    P1 --> FFZ["Ziel-Flipflops"]
    P2 --> FFZ
    P3 --> FFZ
    P4 --> FFZ
    FFZ --> FMAX["T_min gleich 26 ns · f_max rund 38 MHz"]
```

📐 **Formel – vom kritischen Pfad zur Frequenz:**

```
   f_max  =  1 / T_kritisch
          =  1 / ( t_cq + t_logic,max + t_wire + t_setup )
                            ▲
                            └── die längste kombinatorische Kette im Design
```

🔧 **Praxis – den kritischen Pfad finden.** Der Timing-Report von `nextpnr`
nennt den kritischen Pfad Zelle für Zelle. So liest man ihn:

```bash
# im Build-Log nach der Timing-Zusammenfassung suchen:
nextpnr-himbaechel ... 2>&1 | grep -A2 "Max frequency"
# Beispiel-Ausgabe (gekürzt):
#   Info: Max frequency for clock '$glbnet$clk': 38.xx MHz (PASS at 27.00 MHz)
```

Die Zeile sagt zweierlei: Das Design **schafft** rechnerisch rund 38 MHz, und bei
den geforderten 27 MHz besteht es das Timing (`PASS`) mit Reserve.

💡 **Hintergrund – warum unser kritischer Pfad so lang ist.** In einem mehrzyklen
Kern passiert in einem einzigen Zustand (`S_EXEC`, siehe
[Kapitel 7](07-rv32i-kern.md)) ziemlich viel *kombinatorisch* hintereinander:
Immediate zusammensetzen, Operanden aus der Registerdatei lesen, durch die ALU
rechnen, Vergleich für Sprünge auswerten, nächsten PC bestimmen. Diese ganze Kette
hängt – unzerteilt – zwischen zwei Taktflanken. Je mehr man in *einen* Takt packt,
desto länger der kritische Pfad, desto niedriger `f_max`.

## G5.4 Durchsatz vs. Latenz

Zwei Begriffe werden gern verwechselt, bedeuten aber Verschiedenes:

| Begriff | Frage | Einheit |
|---------|-------|---------|
| **Latenz** | Wie lange dauert es, bis *ein* Befehl fertig ist? | Takte (oder ns) |
| **Durchsatz** | Wie viele Befehle werden *pro Zeit* fertig? | Befehle/Takt, MIPS |

Die Analogie: Eine Autofabrik. Die **Latenz** ist die Zeit, die *ein* Auto vom
ersten bis zum letzten Montageschritt braucht (sagen wir 8 Stunden). Der
**Durchsatz** ist, wie viele Autos *pro Stunde* das Band verlassen. Beides hängt
*nicht* zwangsläufig zusammen: Ein Fließband kann jedes Auto 8 Stunden lang bauen
und trotzdem alle 5 Minuten eines fertigstellen – weil **viele gleichzeitig** auf
dem Band sind.

Genau dieser Unterschied ist der Schlüssel zum Pipelining: Pipelining senkt die
Latenz eines einzelnen Befehls **nicht** (eher erhöht es sie leicht), aber es
steigert den **Durchsatz** dramatisch.

## G5.5 Drei Ausführungsmodelle eines Prozessors

Dieselbe Fetch-Decode-Execute-Schleife ([Kapitel 5](05-prozessor-grundlagen.md))
lässt sich auf drei grundsätzlich verschiedene Weisen in Hardware gießen. Jede ist
ein anderer Kompromiss zwischen `f_max`, Takten-pro-Befehl und Komplexität.

### Single-Cycle – ein Befehl, ein Takt

Der ganze Befehl – holen, dekodieren, rechnen, Speicher, zurückschreiben – läuft
in **einem einzigen** Takt ab, rein kombinatorisch, zwischen zwei Flanken.

```
   Befehl 1:  [ F D E M W ]
   Befehl 2:              [ F D E M W ]
   Befehl 3:                          [ F D E M W ]
              |─── 1 Takt ───|
```

- ✅ Einfach zu verstehen, 1 Befehl pro Takt (CPI = 1).
- ❌ Der kritische Pfad ist **die gesamte Befehlsausführung** – gigantisch lang.
  Die Taktfrequenz muss sich nach dem langsamsten Befehl richten (meist `LW`:
  Adresse rechnen *und* Speicher lesen in einem Takt). → **sehr niedrige `f_max`**.

### Multi-Cycle – ein Befehl, mehrere Takte

Der Befehl wird in **mehrere Zustände** zerlegt (FETCH, FWAIT, EXEC, …), und jeder
Zustand ist ein eigener Takt. Genau **so arbeitet unser Kern**.

```
   Befehl 1:  [F][W][E]
   Befehl 2:           [F][W][E]
   Befehl 3:                    [F][W][E]
              je Kästchen = 1 Takt; Befehle NACHEINANDER
```

- ✅ Der kritische Pfad pro Takt ist **viel kürzer** (nur ein Teilschritt) →
  **höhere `f_max`** als Single-Cycle. Teurer Hardware (ALU, Busport) wird über
  mehrere Zustände **wiederverwendet** → wenig LUTs.
- ❌ Jeder Befehl braucht *mehrere* Takte (bei uns ~3 bis ~5, siehe
  [Vertiefung V1](V1-datenpfad-detail.md)) → CPI deutlich > 1, geringerer
  Durchsatz. Zu jedem Zeitpunkt ist **nur ein** Befehl „in Arbeit".

### Pipeline – viele Befehle überlappend

Die Teilschritte laufen weiter in getrennten Takten, aber **verschiedene Befehle**
belegen gleichzeitig verschiedene Stufen. Wie ein Fließband.

```
   Befehl 1:  [F][D][E][M][W]
   Befehl 2:     [F][D][E][M][W]
   Befehl 3:        [F][D][E][M][W]
   Befehl 4:           [F][D][E][M][W]
              im eingeschwungenen Zustand: 1 Befehl FERTIG pro Takt
```

- ✅ Kurzer kritischer Pfad pro Stufe → **hohe `f_max`** – *und* im Idealfall
  **1 Befehl pro Takt** (CPI → 1). Bester Durchsatz der drei.
- ❌ Deutlich **komplexer**: Pipeline-Register zwischen den Stufen, und vor allem
  **Hazards** (G5.7), die extra Logik brauchen.

📐 **Vergleichstabelle der drei Modelle:**

| Modell | Takte/Befehl | kritischer Pfad | `f_max` | Durchsatz | Komplexität |
|--------|-------------|-----------------|---------|-----------|-------------|
| Single-Cycle | 1 | sehr lang (ganzer Befehl) | niedrig | mittel | niedrig |
| **Multi-Cycle (wir)** | mehrere (~3–5) | kurz (ein Schritt) | höher | **niedrig** | niedrig |
| Pipeline | 1 (eingeschwungen) | kurz (eine Stufe) | hoch | **hoch** | hoch |

## G5.6 Ehrlicher Projektbezug: unser Kern ist mehrzyklig

Jetzt die Wahrheit über unseren eigenen Prozessor, ohne Schönfärberei:

**Unser RISC-V-Kern ist mehrzyklig – nicht gepipelined.** Jeder Befehl durchläuft
nacheinander die FSM-Zustände aus [Kapitel 7](07-rv32i-kern.md), und zu jedem
Zeitpunkt ist genau *ein* Befehl in Bearbeitung. Daraus folgen zwei Zahlen, die
real aus dem Build kommen:

| Faktum | Wert | Woher |
|--------|------|-------|
| erreichbare `f_max` | **~38 MHz** | Timing-Report von `nextpnr` |
| gewählter Board-Takt | **27 MHz** | bewusst gesetzt, mit Reserve |

⚠️ **Warum nur ~38 MHz?** Weil in unserem `S_EXEC`-Zustand eine *lange*
kombinatorische Kette steckt (Immediate + Registerlesen + ALU + Sprunglogik +
nächster PC, siehe G5.3). Dieser eine Zustand ist unser kritischer Pfad. Er zieht
`f_max` auf etwa 38 MHz herunter. Das ist keine Schwäche des FPGAs, sondern eine
Eigenschaft *unseres* Designs: Wir haben die Arbeit nicht fein genug auf kurze
Takte verteilt.

💡 **Warum takten wir dann mit sicheren 27 MHz statt mit 38?** Aus drei Gründen:

1. **Reserve.** 38 MHz ist die rechnerische Obergrenze *unter idealen
   Annahmen*. Temperatur, Fertigungsstreuung und Versorgungsspannung fressen
   Marge. Wer direkt am Limit taktet, baut sich sporadische Setup-Fehler ein
   (G5.2). 27 MHz lässt rund 30 % Luft.
2. **Sauberer Teiler.** 27 MHz ist eine bequeme Frequenz, aus der sich UART-
   Baudraten und andere Takte glatt ableiten lassen.
3. **Es reicht.** Für unseren Zweck (Mini-Kernel, später Linux-Boot) ist nicht die
   Taktfrequenz der Engpass, sondern die **Takte pro Befehl**. Mehr dazu gleich.

🔧 **Die eigentliche Bremse sind die Takte pro Befehl, nicht die MHz.** Rechnen
wir es durch ([Vertiefung V1](V1-datenpfad-detail.md)): Bei 27 MHz und ~3–5 Takten
je Befehl schafft der Kern grob **5–9 Millionen Befehle pro Sekunde**. Eine
Pipeline würde das Richtung „1 Befehl pro Takt" treiben – also grob **27 Millionen
Befehle pro Sekunde** bei *gleicher* Taktfrequenz. Das ist der Faktor 3–5, den
Pipelining hier bringen würde. Genau deshalb lohnt es sich, das Prinzip zu
verstehen – auch wenn wir es (noch) nicht umsetzen.

## G5.7 Das Pipelining-Prinzip: das Fließband

Die Idee stammt direkt vom Fließband: Statt jeden Befehl von Anfang bis Ende
durchzuziehen und *dann* den nächsten zu beginnen, zerlegt man die Arbeit in
**Stufen** und lässt an jeder Stufe gleichzeitig einen *anderen* Befehl arbeiten.
Zwischen den Stufen sitzen **Pipeline-Register** (Flipflops), die das
Zwischenergebnis jeweils einen Takt weiterreichen.

Die klassische Lehrbuch-Pipeline hat **fünf Stufen**:

| Kürzel | Stufe | Aufgabe |
|--------|-------|---------|
| **IF** | Instruction Fetch | Befehl aus dem Speicher holen (@PC) |
| **ID** | Instruction Decode | dekodieren + Register lesen |
| **EX** | Execute | ALU rechnen / Sprungbedingung / Adresse |
| **MEM** | Memory | Datenspeicher lesen/schreiben (`LW`/`SW`) |
| **WB** | Write Back | Ergebnis ins Zielregister zurückschreiben |

📐 **Diagramm – der Datenpfad mit Pipeline-Registern.** Zwischen je zwei Stufen
sitzt ein Flipflop-Register, das die Zwischenergebnisse genau einen Takt
weiterreicht. Dadurch wird der lange kombinatorische Pfad in fünf kurze Stücke
zerschnitten – und genau diese Zerstückelung ist es, die `f_max` anhebt.

```mermaid
flowchart LR
    IF["IF · Befehl holen"] --> R1["Pipeline-Register"]
    R1 --> ID["ID · dekodieren plus Register lesen"]
    ID --> R2["Pipeline-Register"]
    R2 --> EX["EX · ALU rechnen"]
    EX --> R3["Pipeline-Register"]
    R3 --> MEM["MEM · Speicher lesen oder schreiben"]
    MEM --> R4["Pipeline-Register"]
    R4 --> WB["WB · Ergebnis zurückschreiben"]
    CLK["clk"] -.->|"treibt alle Pipeline-Register"| R1
```

📐 **Diagramm – Pipeline-Belegung über die Takte:**

```mermaid
flowchart TB
  subgraph T5["Takt 5"]
    direction LR
    A5["Bef1: WB"] --- B5["Bef2: MEM"] --- C5["Bef3: EX"] --- D5["Bef4: ID"] --- E5["Bef5: IF"]
  end
  subgraph T4["Takt 4"]
    direction LR
    A4["Bef1: MEM"] --- B4["Bef2: EX"] --- C4["Bef3: ID"] --- D4["Bef4: IF"]
  end
  subgraph T3["Takt 3"]
    direction LR
    A3["Bef1: EX"] --- B3["Bef2: ID"] --- C3["Bef3: IF"]
  end
  subgraph T2["Takt 2"]
    direction LR
    A2["Bef1: ID"] --- B2["Bef2: IF"]
  end
  subgraph T1["Takt 1"]
    direction LR
    A1["Bef1: IF"]
  end
  T1 --> T2 --> T3 --> T4 --> T5
```

Dieselbe Belegung als klassisches Pipeline-Diagramm (Zeit nach rechts, jede Zeile
ein Befehl):

```
             Takt →   1    2    3    4    5    6    7    8    9
   Befehl 1          IF │ ID │ EX │MEM │ WB │
   Befehl 2               IF │ ID │ EX │MEM │ WB │
   Befehl 3                    IF │ ID │ EX │MEM │ WB │
   Befehl 4                         IF │ ID │ EX │MEM │ WB │
   Befehl 5                              IF │ ID │ EX │MEM │ WB │
                                         ↑
                            ab Takt 5: jeden Takt wird einer FERTIG
```

Man sieht beide Kennzahlen aus G5.4 auf einen Blick:

- **Latenz** eines einzelnen Befehls: 5 Takte (er muss alle Stufen durchlaufen).
- **Durchsatz** im eingeschwungenen Zustand: **1 Befehl pro Takt** – weil fünf
  Befehle gleichzeitig auf dem Band sind.

🔧 **So sieht ein Pipeline-Register in Verilog aus.** Es ist nur ein getaktetes
Register (G4.5), das die Signale der einen Stufe an die nächste durchreicht –
mit zwei Zusatzschaltern `stall` und `flush`, die wir in G5.8 für die Hazards
brauchen:

```verilog
// Pipeline-Register zwischen IF und ID: reicht PC und Befehl einen Takt weiter.
module if_id_reg(
    input  wire        clk,
    input  wire        stall,    // 1 = anhalten (Blase): alten Wert halten
    input  wire        flush,    // 1 = verwerfen (nach falschem Sprung)
    input  wire [31:0] if_pc,    // PC aus der IF-Stufe
    input  wire [31:0] if_instr, // geholter Befehl
    output reg  [31:0] id_pc,    // an die ID-Stufe weitergereicht
    output reg  [31:0] id_instr
);
    always @(posedge clk) begin
        if (flush)        id_instr <= 32'h0000_0013; // NOP einschleusen (addi x0,x0,0)
        else if (stall)   id_instr <= id_instr;      // alles stehen lassen (Blase)
        else begin
            id_instr <= if_instr;                    // Normalfall: eine Stufe weiter
            id_pc    <= if_pc;
        end
    end
endmodule
```

Vier solcher Register (IF/ID, ID/EX, EX/MEM, MEM/WB) trennen die fünf Stufen. Sie
sind der ganze „Mehraufwand an Speicher", den Pipelining kostet – und der Grund,
warum fünf Befehle gleichzeitig unterwegs sein können, ohne sich zu überschreiben.

💡 **Warum steigt dadurch auch `f_max`?** Jede Stufe macht nur noch *ein Fünftel*
der Arbeit. Der kritische Pfad ist jetzt die längste *einzelne* Stufe statt die
ganze Befehlsausführung. Kürzerer Pfad → kürzere mögliche Periode → höhere
Taktfrequenz. Pipelining verbessert also **beide** Hebel zugleich: Durchsatz
*und* `f_max`.

## G5.8 Der Preis: Pipeline-Hazards

Das Fließband hat einen Haken: Die Befehle auf dem Band sind nicht unabhängig. Es
gibt Situationen, in denen ein Befehl **nicht einfach weiterlaufen darf** – sonst
rechnet er mit falschen Daten oder am falschen Ort. Diese Situationen heißen
**Hazards**. Es gibt drei Arten.

### 1. Daten-Hazard

Ein Befehl braucht ein Ergebnis, das ein **vorheriger** Befehl noch gar nicht
zurückgeschrieben hat.

```
   Befehl 1:  ADD x5, x1, x2     IF │ ID │ EX │MEM │ WB │   ← x5 erst in WB fertig
   Befehl 2:  SUB x6, x5, x3          IF │ ID │ EX │ ...
                                           ↑
                      Befehl 2 will x5 in seiner ID/EX-Phase lesen –
                      aber da steht das neue x5 noch gar nicht drin!
```

**Lösungen:**
- **Forwarding (Bypassing):** Das Ergebnis wird direkt vom Ausgang der EX-Stufe
  „über das Band gereicht", bevor es in WB landet – eine kleine Abkürzung, die den
  frischen Wert vorzeitig weitergibt. Löst die meisten Daten-Hazards *ohne*
  Zeitverlust.
- **Stall (Blase):** Geht es nicht per Forwarding (klassisch: ein `LW`, dessen
  Wert erst nach MEM da ist), muss der nachfolgende Befehl **warten**. Man schiebt
  eine „Blase" (ein Leertakt) ein.

### 2. Struktur-Hazard

Zwei Befehle wollen im **selben Takt dieselbe Hardware** – etwa IF (Befehl holen)
und MEM (Datum laden) gleichzeitig denselben Speicherport.

**Lösung:** Hardware doppeln (getrennte Befehls- und Daten-Speicher, eine
**Harvard-Struktur**), damit beide Stufen gleichzeitig zugreifen können.

### 3. Steuer-Hazard (Control Hazard)

Ein **Sprung** (`BEQ`, `JAL`) entscheidet erst in der EX-Stufe, *wohin* es
weitergeht. Bis dahin hat die Pipeline aber schon die *folgenden* (womöglich
falschen) Befehle geholt und dekodiert.

```
   BEQ x5,x6,ziel   IF │ ID │ EX │ ...        ← erst hier steht fest: Sprung oder nicht?
   (nächster?)           IF │ ID │ ...        ← schon geholt – aber richtig?
   (übernächster?)            IF │ ...        ← schon geholt – aber richtig?
                                  ↑
                   stimmt die Richtung nicht, müssen diese Befehle verworfen werden
```

**Lösungen:**
- **Stall:** Nach jedem Sprung anhalten, bis das Ziel feststeht (einfach, kostet
  jedes Mal Takte).
- **Branch Prediction (Sprungvorhersage):** Die Hardware **rät**, ob und wohin
  gesprungen wird, und holt schon mal auf Verdacht. Rät sie richtig (bei Schleifen
  fast immer), kostet der Sprung nichts; rät sie falsch, werden die falsch
  geholten Befehle verworfen (Pipeline-Flush) und es kostet ein paar Takte. Moderne
  Prozessoren treiben hier enormen Aufwand – korrekte Vorhersage ist einer der
  größten Leistungshebel überhaupt.

⚠️ **Die Kernlektion.** All diese Zusatzlogik – Forwarding-Pfade,
Stall-Steuerung, Sprungvorhersage, Flush-Mechanismus – gibt es im mehrzyklen Kern
schlicht **nicht**, und sie muss auch nicht existieren: Weil immer nur *ein*
Befehl in Arbeit ist, kann es gar keine Überlappung und damit keinen Hazard geben.
Diese Einfachheit ist der eigentliche Grund, warum ein mehrzykliger Kern so viel
leichter *korrekt* zu bauen ist.

## G5.9 Warum wir (noch) nicht pipelinen

Jetzt lässt sich die Projektentscheidung sauber begründen. Pipelining brächte uns
den Faktor 3–5 beim Durchsatz (G5.6) – das ist viel. Der Preis dafür ist aber die
gesamte Hazard-Maschinerie aus G5.8. Die Abwägung:

| Pro Pipeline | Contra Pipeline (bei uns) |
|--------------|---------------------------|
| ~1 Befehl/Takt statt ~3–5 | Forwarding-Logik nötig |
| höhere `f_max` möglich | Hazard-Erkennung + Stalls nötig |
| „richtige" CPU-Architektur | Sprungvorhersage/Flush nötig |
| | **massiv schwerer korrekt zu kriegen** |
| | differenzieller Test gegen PicoRV32 deutlich kniffliger |

💡 **Die Projekt-Entscheidung.** Unser Leitprinzip ist *Einfachheit und
Korrektheit vor Geschwindigkeit* ([Kapitel 7](07-rv32i-kern.md)). Bei 27 MHz ist
die Taktfrequenz ohnehin nicht der Flaschenhals; und selbst der Faktor 3–5 würde
den Linux-Boot zwar beschleunigen, aber nicht grundsätzlich verändern. Dem steht
ein **Vielfaches an Entwurfs- und Verifikationsaufwand** gegenüber – plus das sehr
reale Risiko subtiler Hazard-Fehler, die genau die Art von sporadischen Bugs
erzeugen, die am schwersten zu finden sind. Für ein Lehr- und Bastelprojekt, dessen
Wert im **Verstehen und im nachweisbar korrekten** Ergebnis liegt, ist der
mehrzyklige Kern die richtige Wahl.

🔧 **Ausblick.** Eine Pipeline wäre ein eigenes, großes Projekt für sich – ein
reizvolles noch dazu, gerade weil der mehrzyklige Kern eine saubere, verifizierte
Referenz liefert, gegen die man eine gepipelte Variante differenziell testen
könnte. Mehr dazu im [Ausblick, Kapitel 21](21-debugging-ausblick.md).

## G5.10 Zusammenfassung

- Der **Takt** hat Periode `T` und Frequenz `f = 1/T`. Ein schnellerer Takt lässt
  der Kombinatorik **weniger Zeit** zwischen zwei Flanken.
- Aus der **Setup-Regel** ([G4](G4-flipflop-setup-hold.md)) folgt die
  Grenze `T_min = t_cq + t_logic + t_wire + t_setup`, also `f_max = 1/T_min`.
  Schneller takten heißt Setup verletzen → falsche Werte / Metastabilität.
- Der **kritische Pfad** (die längste kombinatorische Kette zwischen zwei
  Flipflops) bestimmt `f_max` ganz allein – die Kette ist so schwach wie ihr
  schwächstes Glied.
- **Latenz** (Zeit für *einen* Befehl) und **Durchsatz** (Befehle *pro Zeit*) sind
  verschiedene Dinge; Pipelining steigert den Durchsatz, nicht die Latenz.
- Drei Modelle: **Single-Cycle** (niedrige `f_max`), **Multi-Cycle** (unser Kern:
  kurzer Pfad, aber mehrere Takte/Befehl), **Pipeline** (hohe `f_max` *und* ~1
  Befehl/Takt, dafür komplex).
- **Projekt-Faktum:** Unser Kern ist **mehrzyklig**, erreicht **~38 MHz** `f_max`
  und wird mit **sicheren 27 MHz** getaktet (Reserve, sauberer Teiler, reicht aus).
- **Pipelining** = Fließband mit fünf Stufen (**IF/ID/EX/MEM/WB**) und
  Pipeline-Registern; der Preis sind **Hazards** (Daten-, Struktur-, Steuer-),
  bekämpft mit **Forwarding, Stalls, Branch Prediction**.
- Wir pipelinen (noch) **nicht**: Bei 27 MHz überwiegt der enorme Komplexitäts-
  und Verifikationsaufwand den Nutzen – Einfachheit und Korrektheit gehen vor
  ([Ausblick, Kapitel 21](21-debugging-ausblick.md)).

---

*Weiter mit [Kapitel 2 – Wie ein FPGA funktioniert](02-fpga-grundlagen.md).*
