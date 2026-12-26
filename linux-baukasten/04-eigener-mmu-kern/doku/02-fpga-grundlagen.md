# Kapitel 2 – Wie ein FPGA funktioniert

Bevor wir einen Prozessor *in* einem FPGA bauen, müssen wir verstehen, was ein
FPGA überhaupt ist und wie es Logik „wird". Dieses Kapitel ist reines
Hintergrund-Know-how – wer FPGAs kennt, darf springen.

## 2.1 Der Unterschied: Prozessor vs. FPGA

Ein normaler **Prozessor** (CPU) ist feste Hardware: Seine Schaltung steht fest,
und er führt *Software* aus – eine Folge von Befehlen, die im Speicher liegen. Du
änderst das Verhalten, indem du andere Software lädst.

Ein **FPGA** ist anders: Es ist *konfigurierbare Hardware*. Du änderst nicht die
Software, sondern die **Schaltung selbst**. Ein FPGA ist ein Meer aus winzigen,
programmierbaren Logikbausteinen und programmierbaren Verbindungen dazwischen.
Lädst du eine Konfiguration (den **Bitstream**), verschaltet sich das FPGA so, wie
dein Design es vorgibt – es *wird* zu der Schaltung, die du beschrieben hast.

```
   Prozessor:                      FPGA:
   ┌────────────┐                  ┌────────────────────────┐
   │ feste      │  ◄── Software    │ konfigurierbare Zellen │ ◄── Bitstream
   │ Schaltung  │      (Befehle)   │ + Verbindungen         │     (die Schaltung
   └────────────┘                  └────────────────────────┘      selbst)
   Verhalten = welche              Verhalten = wie die Zellen
   Befehle man lädt                verschaltet sind
```

💡 **Hintergrund – das Beste aus beiden Welten.** Wir nutzen das FPGA, um eine
CPU *zu bauen*, auf der dann wieder Software läuft. Das FPGA ist also die
„Fabrik", die unseren Prozessor herstellt; der Prozessor führt danach Programme
aus. Das FPGA selbst verschwindet gedanklich – übrig bleibt „unser Chip".

## 2.2 Die Grundzelle: Look-Up-Table (LUT)

Das Herz jedes FPGA ist die **LUT** (Look-Up-Table, Nachschlagetabelle). Sie kann
**jede beliebige logische Funktion** einer kleinen Zahl von Eingängen
realisieren. Beim GW2AR sind es **LUT4**: vier Eingänge, ein Ausgang.

Eine LUT4 ist im Grunde ein winziger Speicher mit 2⁴ = **16 Bit**. Die vier
Eingänge bilden eine 4-Bit-Adresse; der adressierte Bit-Wert ist der Ausgang.

### Wie eine LUT innen aussieht

Eine LUT ist **kein** Rechenwerk, das die Funktion „ausrechnet". Sie ist ein
**Multiplexer**, der aus einer Tabelle gespeicherter Bits eines auswählt. Zwei Teile
stecken darin:

1. **16 Konfigurationszellen** (kleine SRAM-Zellen). Sie halten die 16 Bit der
   Wahrheitstabelle. Gefüllt werden sie **einmalig beim Laden des Bitstreams** – danach
   stehen sie fest, bis das FPGA neu konfiguriert wird.
2. Ein **16-zu-1-Multiplexer**. Die vier Eingänge `A B C D` bilden zusammen eine 4-Bit-
   **Auswahladresse**; der Multiplexer reicht genau die *eine* adressierte Zelle an den
   Ausgang `Y` durch.

📐 **Zeichnung – LUT4 als Multiplexer:**

```mermaid
flowchart LR
    CFG["16 SRAM-Konfigurationszellen · halten die Wahrheitstabelle · beim Bitstream-Laden gefuellt"]
    MUX["16-zu-1 Multiplexer · reicht genau EINE Zelle durch"]
    Y["Ausgang Y"]
    CFG -->|16 gespeicherte Bits| MUX
    A["Eingang A"] -->|Auswahl Bit 0| MUX
    B["Eingang B"] -->|Auswahl Bit 1| MUX
    C["Eingang C"] -->|Auswahl Bit 2| MUX
    D["Eingang D"] -->|Auswahl Bit 3| MUX
    MUX --> Y
```

Der „16-zu-1-Multiplexer" ist in Wirklichkeit ein **Baum aus kleinen 2-zu-1-Multiplexern**.
Jeder 2-zu-1-Mux wählt per einem Bit zwischen zwei Eingängen. Für 4 Eingänge braucht man
4 Ebenen (8+4+2+1 = 15 solcher Mini-Muxe). Am Beispiel einer **LUT2** (2 Eingänge, 4
Zellen, 3 Muxe) sieht man das Prinzip:

```mermaid
flowchart LR
    c0["Zelle 00"] --> m0["2:1"]
    c1["Zelle 01"] --> m0
    c2["Zelle 10"] --> m1["2:1"]
    c3["Zelle 11"] --> m1
    A2["Eingang A"] -->|waehlt in Ebene 1| m0
    A2 -->|waehlt in Ebene 1| m1
    m0 --> m2["2:1"]
    m1 --> m2
    B2["Eingang B"] -->|waehlt in Ebene 2| m2
    m2 --> Y2["Ausgang Y"]
```

### Wie man sie „programmiert"

Willst du ein **UND-Gatter** `Y = A AND B`? Du füllst die 16 Zellen so, dass nur die
Adresse mit A=1 **und** B=1 eine 1 enthält, alle anderen 0. Willst du ein **XOR**
`Y = A XOR B`? Dann setzt du die Zellen für „genau einer von beiden 1" auf 1:

| D C B A (Adresse) | Zelle | für `A XOR B` |
|---|---|---|
| 0000 | 0 | 0 |
| 0001 | 1 | **1** (A=1, B=0) |
| 0010 | 2 | **1** (A=0, B=1) |
| 0011 | 3 | 0 (A=1, B=1) |
| … | … | Rest hängt nur von A,B ab (C,D egal) |

`Y = (A AND B) OR (NOT C)`? Auch das ist nur eine andere 16-Bit-Füllung. **Jede**
Funktion von bis zu 4 Eingängen passt in genau eine LUT4 – man ändert nie die
Verdrahtung, nur den Tabelleninhalt.

### Drei wichtige Folgerungen

- **Konstante Verzögerung.** Weil die LUT immer denselben Mux-Baum durchläuft, ist ihre
  Laufzeit **unabhängig von der Funktion**: ein XOR ist genauso schnell wie ein simples
  UND. Nur die *Anzahl hintereinander* geschalteter LUTs bestimmt die Timing-Tiefe (→
  Abschnitt 2.4, fmax).
- **LUT als Mini-Speicher.** Dieselben 16 Zellen kann man auch beschreibbar nutzen –
  dann ist die LUT ein winziges 16×1-Bit-RAM („distributed RAM"). In den Ressourcen-
  Reports taucht das als `RAM16SDP4` auf; unsere Registerfiles (32 Einträge je Kern)
  werden genau so gebaut.
- **Mehr als 4 Eingänge.** Funktionen mit 5–8 Eingängen entstehen, indem mehrere LUT4
  über zusätzliche Auswahl-Muxe kombiniert werden – deshalb stehen in den Reports neben
  `LUT4` auch `MUX2_LUT5/6/7/8`.

Große Funktionen (z. B. ein 32-Bit-Addierer) brauchen entsprechend **viele** LUTs,
die hintereinander geschaltet werden. Genau deshalb reden wir ständig von „wie
viele LUT4 braucht das Design" – es ist das Maß für die Logikmenge. Unser ganzer
Prozessor braucht ~6.667 LUT4 von 20.736 (der Dual-Core aus Kapitel MC entsprechend
~13.465), siehe die Ressourcen-Reports in den Kapiteln KS und MC.

## 2.3 Das Gedächtnis: Flipflop (DFF)

Eine LUT allein ist *kombinatorisch*: Ausgang folgt sofort den Eingängen, ohne
Gedächtnis. Ein Computer braucht aber **Zustand** – etwas, das sich Werte *merkt*
(Register, Programmzähler …). Dafür gibt es neben jeder LUT ein **Flipflop (DFF,
D-Flipflop)**.

Ein DFF speichert **ein Bit**. Es hat einen Dateneingang `D`, einen Ausgang `Q`
und einen **Takteingang** `clk`. Die Regel ist simpel und zentral:

> Bei jeder **steigenden Taktflanke** übernimmt das DFF den Wert von `D` nach `Q`.
> Zwischen den Flanken bleibt `Q` unverändert.

📐 **Diagramm – ein DFF über die Zeit:**

```
   clk   ▁▁▔▔▁▁▔▔▁▁▔▔▁▁▔▔   (steigende Flanken: ▁▔)
              ▲     ▲     ▲
   D     ──1──�╳──0──╳──1──    (D ändert sich irgendwann)
   Q     ──?──┗─1───┗─0───┗─1  (Q übernimmt D nur bei ▲, hält sonst)
```

Der Takt ist der „Herzschlag" des Chips. Bei uns schlägt er **27 Millionen Mal
pro Sekunde** (27 MHz). Jeder Herzschlag = ein Schritt der gesamten Logik. Alle
DFFs im Chip übernehmen *gleichzeitig* bei derselben Flanke – das macht die
Schaltung synchron und vorhersagbar.

💡 **Hintergrund – warum das so wichtig ist.** Rechnerarchitektur dreht sich im
Kern darum, *was in welchem Takt in welchem Register landet*. Ein Prozessor ist
nichts anderes als ein großer Haufen Register (DFFs) plus Logik (LUTs), die
bestimmt, welcher neue Wert bei der nächsten Flanke in jedes Register wandert.
Diese Sichtweise zieht sich durch das ganze Buch.

## 2.4 Takt und Timing: die „fmax"

Zwischen zwei Taktflanken muss ein Signal Zeit haben, durch die LUTs zu „fließen"
und sich am DFF-Eingang zu beruhigen. Je mehr LUTs hintereinander (längerer
„kritischer Pfad"), desto länger dauert das – und desto niedriger muss der Takt
sein, damit es sich ausgeht.

Die Werkzeuge berechnen die **maximale Taktfrequenz (fmax)**, bei der das Design
noch zuverlässig arbeitet. Unser mehrzykliger Kern schafft ~38 MHz; wir betreiben
ihn mit 27 MHz, also mit Sicherheitsabstand.

⚠️ **Falle (real getroffen).** Ein früher Versuch wollte den SoC mit 60 MHz
takten. fmax war aber nur 38 MHz – der Chip hätte mit 60 MHz **Fehler** produziert
(Signale, die die Flanke nicht schaffen). Lösung: zurück auf 27 MHz. Lektion:
*fmax immer gegen den Zieltakt prüfen.* Siehe [Kapitel 14](14-soc-top.md).

## 2.5 Spezialblöcke: BRAM und DSP

Reine LUT+DFF sind universell, aber ineffizient für zwei häufige Aufgaben:
**große Speicher** und **Multiplikation**. Darum haben FPGAs dafür fertige
Spezialblöcke.

- **BSRAM (Block-RAM):** Fertige Speicherblöcke von je ~2 KB (18 Kbit). Wer größere
  Speicher baut, sollte sie auf BSRAM abbilden – sonst werden sie aus LUTs
  „nachgebaut" (verteiltes RAM) und fressen enorm viele Zellen.

  ⚠️ **Falle (real).** Unser 16-KB-Boot-RAM wurde zunächst als **verteiltes
  LUT-RAM** abgebildet → das Design sprang auf 149 % Auslastung (passte nicht!).
  Der Trick, der die Werkzeuge zur BSRAM-Nutzung bewegt: Der Lese-Port muss in
  einem *eigenen* Always-Block stehen und **jeden Takt bedingungslos** lesen. Dann
  fielen es auf 27 % und 8 BSRAM-Blöcke. Details in [Kapitel 14](14-soc-top.md).

- **DSP-Blöcke:** Fertige Hardware-Multiplizierer. Unser Prozessor-Multiplizierer
  (M-Extension) landet auf einem solchen DSP-Block (`MULT36X36`), statt aus
  hunderten LUTs gebaut zu werden. Siehe [Kapitel 8](08-m-extension.md).

## 2.6 Verbindungen und I/O-Pins

Zwischen allen Zellen liegt ein Netz aus **programmierbaren Verbindungen**
(Routing). Die Werkzeuge entscheiden, welche Zelle mit welcher verbunden wird –
das ist der „Place & Route"-Schritt (Platzieren und Verdrahten).

Am Rand sitzen die **I/O-Blöcke (IOB)**, die mit den physischen Pins verbunden
sind: Takt-Eingang, UART, LEDs, und – besonders – die Datenleitungen zum SDRAM.
Manche Pins sind *bidirektional* (können senden und empfangen), z. B. die
SDRAM-Datenleitungen `IO_sdram_dq[31:0]`. Das FPGA realisiert das mit
**Tristate-Treibern** (ein Ausgang, der sich auch „abschalten" kann, damit die
Gegenseite treiben darf). In unserem Design erzeugt der SDRAM-Controller genau
32 solcher IOBUFs für den Datenbus.

## 2.7 Das eingebettete SDRAM des GW2AR – eine Besonderheit

Normalerweise sitzt SDRAM als separater Chip auf der Platine. Der GW2AR-18C hat
das **SDRAM-Die im selben Gehäuse** wie das FPGA (64 Mbit = 8 MB, organisiert als
2 M × 32 Bit, 4 Bänke). Seine Anschlüsse haben feste, „magische" Namen
(`O_sdram_clk`, `O_sdram_cke`, `IO_sdram_dq[31:0]` …). Im offenen Werkzeugfluss
verbindet die Toolchain sie **automatisch** mit dem Die – man muss sie *nicht* in
der Pin-Zuordnung (Constraints) angeben. Das ist bequem, aber man muss es wissen.
Mehr in [Kapitel 13](13-sdram.md).

## 2.8 Vom Design zum Bitstream: der grobe Ablauf

Wie wird aus „ich will einen Prozessor" eine FPGA-Konfiguration? In vier Schritten
(Details in [Kapitel 4](04-toolchain.md)):

```mermaid
graph LR
  A["Verilog<br/>(Beschreibung)"] -->|Synthese| B["Netzliste<br/>(LUTs/DFFs)"]
  B -->|Place & Route| C["platzierte,<br/>verdrahtete Logik"]
  C -->|Pack| D["Bitstream<br/>(.fs)"]
  D -->|Flashen| E[FPGA läuft]
```

1. **Synthese:** Die Verilog-Beschreibung wird in LUTs, DFFs, BRAM, DSP übersetzt.
2. **Place & Route:** Jede Zelle bekommt einen physischen Platz, die Verbindungen
   werden gelegt. Hier entstehen die Auslastungs- und fmax-Zahlen.
3. **Pack:** Das Ergebnis wird in die Bitstream-Datei (`.fs`) gepackt.
4. **Flashen:** Der Bitstream wird ins FPGA geladen (ins flüchtige SRAM oder
   dauerhaft ins SPI-Flash).

## 2.9 Zusammenfassung

- Ein FPGA ist konfigurierbare Hardware: ein Meer aus **LUTs** (Logik), **DFFs**
  (Gedächtnis) und programmierbaren **Verbindungen**.
- Eine **LUT4** realisiert jede Funktion von 4 Eingängen (16-Bit-Tabelle).
- Ein **DFF** speichert 1 Bit und übernimmt es bei jeder Taktflanke – der Takt ist
  der Herzschlag der Schaltung.
- **fmax** sagt, wie schnell der Takt maximal sein darf; wir bleiben darunter.
- **BSRAM** und **DSP** sind Spezialblöcke für Speicher und Multiplikation – sie
  richtig zu nutzen entscheidet über Passen/Nicht-Passen.
- Das 8-MB-**SDRAM** sitzt mit „magischen" Pins im selben Gehäuse.

Mit diesem Bild im Kopf können wir im nächsten Kapitel lernen, *wie* man Logik
beschreibt: in **Verilog**.

---

*Weiter mit [Kapitel 3 – Digitale Logik & Verilog-Crashkurs](03-verilog-crashkurs.md).*
