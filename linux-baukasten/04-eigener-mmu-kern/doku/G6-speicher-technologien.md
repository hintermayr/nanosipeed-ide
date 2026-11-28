# G6 – Speicher: SRAM, DRAM, Flash & ROM

In [G4](G4-flipflops-fsm.md) haben wir gesehen, wie aus einer Rückkopplung ein
Gedächtnis wird: Das Flipflop speichert ein Bit, `n` Flipflops bilden ein
Register. Das ist eine wunderbare, schnelle Form von Speicher – aber auch eine
**teure**. Jedes Bit kostet mehrere Transistoren und belegt Chipfläche. Niemand
baut 8 MB Hauptspeicher aus Flipflops; das wäre ein Chip von der Größe einer
Pizza.

Deshalb gibt es **viele** Speichertechnologien, jede mit einem anderen
Kompromiss aus *Geschwindigkeit*, *Dichte*, *Kosten* und der Frage, ob der Inhalt
den Stromausfall überlebt. Dieses Kapitel ist die **physikalische und
technologische Grundlage**: Es erklärt, *woraus* ein Bit jeweils gemacht ist –
sechs Transistoren, ein Kondensator, ein eingesperrtes Elektron – und *warum* das
die Eigenschaften bestimmt. Wie unser selbst gebauter **SDRAM-Controller** das
DRAM dann *bedient*, steht nicht hier, sondern in [Kapitel 13](13-sdram.md) bzw.
[K6](K6-sdram.md); G6 liefert das Fundament darunter.

> **Merksatz:** Es gibt keinen „besten" Speicher. Es gibt nur den jeweils
> passendsten Kompromiss. Ein Computer schichtet deshalb mehrere Technologien
> übereinander – jede dort, wo ihr Kompromiss am besten passt.

## G6.1 Warum verschiedene Speicher? Die Speicherhierarchie

Ein Prozessor hätte am liebsten einen Speicher, der **riesig**, **blitzschnell**,
**billig** und **nichtflüchtig** ist – also gigabytegroß, in einem Takt
erreichbar, für Centbeträge und auch nach dem Ausschalten noch da. Diesen
Speicher gibt es nicht. Jede Technologie kann höchstens drei dieser vier Wünsche
erfüllen, nie alle vier.

Die Lösung der Rechnerarchitektur heißt **Speicherhierarchie**: Man ordnet
mehrere Speicher in Schichten an – oben wenig, aber sauschnell; unten viel, aber
langsam. Jede Schicht puffert die darunterliegende.

📐 **Diagramm – die Speicherpyramide:**

```
                        ▲ schneller, teurer, kleiner
                        │
              ┌─────────────────────┐
             /   Register (DFFs)     \      ~32 Wörter, 1 Takt,  flüchtig
            /    im Prozessor selbst  \     → unsere x0..x31 (G4)
           ├───────────────────────────┤
          /   SRAM / Block-RAM (BSRAM)  \   KB-Bereich, 1 Takt,  flüchtig
         /    on-chip im FPGA            \  → unser Boot-RAM (Kap. 14)
        ├─────────────────────────────────┤
       /    DRAM / SDRAM                   \ MB..GB, viele Takte, flüchtig
      /     Hauptspeicher                   \→ unser 8-MB-SDRAM (Kap. 13)
     ├───────────────────────────────────────┤
    /    Flash / SSD / SD-Karte               \ GB..TB, langsam, NICHTflüchtig
   /     Massenspeicher                        \→ Bitstream & Firmware im
  └─────────────────────────────────────────────┘  SPI-Flash des Boards
                        │
                        ▼ größer, billiger, langsamer (und unten: bleibt erhalten)
```

Das entscheidende Muster: **Je weiter oben, desto schneller und teurer pro Bit;
je weiter unten, desto größer und billiger.** Die obersten drei Schichten sind
**flüchtig** (volatil) – ihr Inhalt verschwindet beim Abschalten. Erst ganz unten,
beim Flash, wird der Speicher **nichtflüchtig** (nonvolatil): Er behält seinen
Inhalt auch ohne Strom. Deshalb liegt das *Programm* dauerhaft im Flash und wird
beim Start in schnellere, flüchtige Schichten kopiert.

💡 **Hintergrund – warum funktioniert die Pyramide überhaupt?** Weil Programme
**lokal** zugreifen: Sie arbeiten eine Weile auf denselben paar Daten (zeitliche
Lokalität) und auf benachbarten Adressen (räumliche Lokalität). Dadurch landen
die „heißen" Daten in den schnellen oberen Schichten und die kalten in den
langsamen unteren – und *im Mittel* fühlt sich der Speicher fast so schnell an wie
seine Spitze, obwohl er fast so groß ist wie seine Basis. Ohne Lokalität würde die
ganze Idee nicht tragen.

## G6.2 Die große Trennlinie: flüchtig vs. nichtflüchtig

Bevor wir in die einzelnen Technologien gehen, die wichtigste Einteilung von
allen – sie entscheidet, *wofür* ein Speicher taugt:

| Eigenschaft        | **flüchtig** (volatil)        | **nichtflüchtig** (nonvolatil) |
|--------------------|-------------------------------|--------------------------------|
| Inhalt ohne Strom  | **weg**                       | **bleibt erhalten**            |
| Wie gespeichert    | laufende Spannung / Ladung    | dauerhafter Materialzustand    |
| Typische Vertreter | SRAM, DRAM, Register          | Flash, EEPROM, ROM, Festplatte |
| Typische Nutzung   | Arbeitsspeicher, Caches       | Programm, Daten, Konfiguration |
| Geschwindigkeit    | schnell                       | eher langsam (v. a. Schreiben) |

Der Grund für die Trennung ist **physikalisch**. Flüchtiger Speicher hält sein Bit
in einem *aktiven* Zustand – einer Rückkopplung, die Strom braucht (SRAM), oder
einer Ladung, die ständig nachgefüllt werden muss (DRAM). Zieh den Strom, und der
Zustand kollabiert. Nichtflüchtiger Speicher dagegen verändert ein *Material*
dauerhaft – sperrt z. B. Elektronen hinter eine Isolierschicht (Flash). Das
bleibt, bis man es aktiv wieder ändert.

⚠️ **Verbreiteter Irrtum.** „RAM" (Random Access Memory) bedeutet nur **wahlfrei
zugreifbar** – man kann jede Adresse direkt ansteuern, ohne sich wie bei einem
Band durchzuspulen. Es bedeutet **nicht** „flüchtig". Auch ein ROM ist technisch
wahlfrei zugreifbar. Dass SRAM und DRAM flüchtig sind, liegt an ihrer *Zelle*,
nicht am „RAM" im Namen. Umgekehrt heißt „ROM" (Read-Only Memory) historisch
„nur-lesbar", aber moderne „ROMs" wie Flash lassen sich durchaus beschreiben – nur
eben langsam und begrenzt oft.

## G6.3 SRAM: das 6-Transistor-Bit

**SRAM** (Static RAM, statisches RAM) ist die direkte Weiterentwicklung des
Latches aus [G4](G4-flipflops-fsm.md). Jedes Bit ist eine kleine, sich selbst
stützende Rückkopplung aus **zwei über Kreuz geschalteten Invertern** – genau das
Prinzip des SR-Latches, nur in seiner kompaktesten, für Speicher optimierten Form.
Dazu kommen zwei **Zugriffstransistoren**, die die Zelle mit den Datenleitungen
verbinden. Macht in Summe **sechs Transistoren** pro Bit (6T-Zelle).

📐 **Diagramm – die 6T-SRAM-Zelle:**

```
            Wortleitung (WL) ───────┬──────────────┬───────
                                    │ (Zugriff)    │ (Zugriff)
                                 ┌──┴──┐         ┌──┴──┐
                                 │ M5  │         │ M6  │
                                 └──┬──┘         └──┬──┘
                                    │               │
          ┌─────────────────────────┼───────────────┼───────┐
          │                         │               │       │
          │    ┌───────┐          ╔═╧═╗           ╔═╧═╗      │
          │    │Inv. A │─────────▶║ Q ║           ║ Q̄ ║◀──── │
          │    │(2 Trans)         ╚═╤═╝           ╚═╤═╝      │
          │    └───▲───┘            │               │        │
          │        │   ┌───────┐    │               │        │
          │        └───┤Inv. B │◀───┘               │        │
          │            │(2 Trans)◀───────────────────┘        │
          │            └───────┘   zwei Inverter stützen      │
          └────────────────────────── einander: Q und Q̄ ─────┘
                                       bleiben stabil
        Bitleitung BL ─────────────────┘      └───── Bitleitung BL̄
```

Solange Strom anliegt, halten sich die beiden Inverter gegenseitig: Ist `Q`=1,
treibt Inverter A `Q̄`=0, und Inverter B treibt `Q`=1 zurück. Das Bit steht „von
selbst" stabil – daher *statisch*. Kein Refresh nötig (anders als DRAM, G6.4).

So greift man zu: Zum **Lesen/Schreiben** aktiviert man die **Wortleitung** (WL);
die Zugriffstransistoren M5/M6 verbinden die Zelle mit den beiden **Bitleitungen**.
Beim Lesen „spürt" ein Leseverstärker, welche Bitleitung die Zelle leicht
herunterzieht; beim Schreiben treibt man die Bitleitungen kräftig und kippt die
Rückkopplung in den gewünschten Zustand.

Die Eigenschaften folgen direkt aus dem Aufbau:

| Eigenschaft     | SRAM                                                      |
|-----------------|----------------------------------------------------------|
| Geschwindigkeit | **sehr schnell** (ein Takt, kein Umweg über Zeilen)      |
| Dichte          | **gering** (6 Transistoren je Bit → viel Fläche)         |
| Kosten pro Bit  | **hoch**                                                 |
| Flüchtig?       | **ja** – ohne Strom kollabiert die Rückkopplung          |
| Refresh?        | **nein** (daher „statisch")                              |
| Typische Nutzung| Caches, Register-Files, On-Chip-RAM, FPGA-Block-RAM      |

### SRAM im FPGA: BSRAM und verteiltes LUT-RAM

Unser FPGA hat kein externes SRAM – aber es hat **SRAM eingebaut**, in zwei
Formen (vgl. [Kapitel 2](02-fpga-grundlagen.md), Abschnitt 2.5):

- **BSRAM (Block-RAM):** Fertige, dedizierte SRAM-Blöcke von je ~2 KB (18 Kbit),
  über den Chip verteilt. Hier legen wir größere On-Chip-Speicher ab. **Unser
  Boot-RAM ist genau so ein BSRAM** – das kleine, schnelle RAM, aus dem die CPU
  nach dem Reset ihre ersten Befehle holt (Details in [Kapitel 14](14-soc-top.md),
  Abschnitt M9b.1).

- **Verteiltes LUT-RAM:** Man kann auch die LUTs selbst (die ja im Kern kleine
  16-Bit-Speicher sind, G2) als winzige RAM-Zellen zweckentfremden. Das ist
  praktisch für sehr kleine Speicher, aber **teuer**: Jedes Bit frisst Logikzellen.

⚠️ **Die BSRAM-Inferenz-Falle (real getroffen).** Beschreibt man im Verilog einen
Speicher „ungünstig", bildet die Toolchain ihn aus Versehen als *verteiltes
LUT-RAM* ab statt als BSRAM – und das Design explodiert in der Auslastung (bei uns
sprang das Boot-RAM auf 149 % und passte nicht mehr). Der Trick, der die Werkzeuge
zum BSRAM bewegt, und die ganze Geschichte stehen in [Kapitel 14](14-soc-top.md)
(M9b.1) bzw. [K6](K6-sdram.md); hier merken wir uns nur: *Welche* SRAM-Form das
FPGA wählt, hängt empfindlich davon ab, wie man den Speicher beschreibt.

## G6.4 DRAM: das 1-Transistor-1-Kondensator-Bit

Wenn 6 Transistoren pro Bit zu teuer sind – wie wird Speicher dann *dicht*? Die
Antwort heißt **DRAM** (Dynamic RAM, dynamisches RAM). Es speichert jedes Bit als
**Ladung in einem winzigen Kondensator**, angesteuert über **einen einzigen
Transistor**. Das ist die **1T1C-Zelle** (one transistor, one capacitor) – der
dichteste Hauptspeicher, den die Technik kennt.

📐 **Diagramm – die 1T1C-DRAM-Zelle:**

```
        Wortleitung (WL) ────────────┐
                                      │
                                   ┌──┴──┐
                                   │  T  │   ein einziger
                                   │     │   Zugriffs-Transistor
                                   └──┬──┘
                                      │
        Bitleitung (BL) ──────────────┤
                                      │
                                    ──┴──
                                    ─────   Kondensator C
                                    ──┬──   (speichert die Ladung
                                      │      = das Bit)
                                     ─┴─ Masse

        geladen  = logisch 1          leer = logisch 0
        (nur: die Ladung verrinnt langsam → Refresh nötig!)
```

Zum **Lesen** aktiviert man die Wortleitung, der Transistor öffnet, und die winzige
Ladung des Kondensators verschiebt leicht das Potenzial der Bitleitung; ein
empfindlicher Leseverstärker entscheidet daraus 0 oder 1. Zum **Schreiben** treibt
man die Bitleitung und lädt (oder entlädt) den Kondensator über den offenen
Transistor.

Zwei Konsequenzen ergeben sich zwangsläufig aus diesem sparsamen Aufbau:

1. **Refresh.** Ein realer Kondensator ist nicht perfekt – seine Ladung
   **verrinnt** über Leckströme in Millisekunden. Darum muss jede Zelle tausende
   Male pro Sekunde **aufgefrischt** werden: ausgelesen und sofort frisch
   zurückgeschrieben. Genau dieser ständige Auffrischbedarf macht DRAM *dynamisch*
   (im Gegensatz zum *statischen* SRAM, das sich selbst hält).
2. **Zerstörendes Lesen.** Das Auslesen entlädt den Kondensator teilweise; die
   Zelle muss nach jedem Lesen ohnehin neu geschrieben werden. Der Leseverstärker
   erledigt das gleich mit.

### Zeilen, Spalten, Bänke, RAS/CAS

Um aus Milliarden solcher Zellen eine bezahlbare Adressierung zu bauen, ordnet man
sie in einem **Gitter aus Zeilen (Rows) und Spalten (Columns)**, mehrere Gitter
nebeneinander als **Bänke (Banks)**. Der Zugriff läuft **zweistufig**, und genau
daher kommen die klassischen Signalnamen:

- **RAS** (Row Address Strobe): Zuerst wählt man mit der **Zeilenadresse** eine
  ganze Zeile aus und lädt sie in einen Zwischenpuffer (den Zeilenverstärker) –
  man „öffnet" die Zeile.
- **CAS** (Column Address Strobe): Dann wählt man mit der **Spaltenadresse** die
  gewünschte Zelle innerhalb der offenen Zeile zum Lesen/Schreiben aus.

📐 **Diagramm – Zeilen/Spalten-Organisation:**

```
                 Spaltenadresse (CAS) ──┐
                           0  1  2  3 ...│
                        ┌──────────────────┐
     Zeilen-   Zeile 0 →│ ·  ·  ·  ·  ·  · │
     adresse   Zeile 1 →│ ·  ·  ·  ·  ·  · │   jede · = eine 1T1C-Zelle
     (RAS)     Zeile 2 →│ ·  · [▓] ·  ·  · │   (▓ = adressiertes Bit)
               Zeile 3 →│ ·  ·  ·  ·  ·  · │
                 ...    │  ...             │
                        └──────────────────┘
          Ablauf: 1. Zeile öffnen (RAS)  →  2. Spalte lesen/schreiben (CAS)
                  3. Zeile wieder schließen (Precharge)
          Mehrere solcher Gitter nebeneinander = Bänke (Bank 0..3)
```

Dieses zweistufige Schema ist der Grund, warum DRAM-Zugriffe **mehrere Takte**
brauchen und warum der Controller so viel Choreografie treiben muss. Es ist der
Preis für die enorme Dichte.

### SDR-SDRAM: synchron getaktet

Modernes DRAM ist **SDRAM** (Synchronous DRAM): Alle Kommandos (Zeile öffnen,
Spalte lesen, auffrischen, schließen) laufen **taktsynchron** – im Gleichschritt
mit einem Taktsignal, genau im Sinne des synchronen Designs aus [G4](G4-flipflops-fsm.md),
Abschnitt G4.7. „SDR" (Single Data Rate) heißt: ein Datenwort pro Takt (im
Gegensatz zu DDR, das bei steigender *und* fallender Flanke überträgt).

**Unser Board** hat genau so ein Single-Data-Rate-SDRAM: **8 MB, 32 Bit breit,
4 Bänke** – und die Besonderheit, dass der SDRAM-Die **im selben Gehäuse** wie das
FPGA sitzt (der GW2AR-18C vereint FPGA- und SDRAM-Die in einem Package, vgl.
[Kapitel 2](02-fpga-grundlagen.md), Abschnitt 2.7). Wie unser selbst gebauter
**32-Bit-Controller** die oben beschriebenen RAS/CAS/Refresh-Kommandos erzeugt,
die Init-Sequenz fährt und das Timing einhält, ist der gesamte Inhalt von
[Kapitel 13](13-sdram.md) bzw. [K6](K6-sdram.md) – G6 erklärt nur, *warum* das
DRAM diese Behandlung überhaupt verlangt.

| Eigenschaft     | DRAM / SDRAM                                               |
|-----------------|-----------------------------------------------------------|
| Geschwindigkeit | mittel (mehrzyklig: Zeile öffnen, dann Spalte)            |
| Dichte          | **sehr hoch** (1 Transistor + 1 Kondensator je Bit)       |
| Kosten pro Bit  | **niedrig**                                               |
| Flüchtig?       | **ja**                                                    |
| Refresh?        | **ja** – zwingend, sonst Datenverlust                     |
| Typische Nutzung| **Hauptspeicher** (unsere 8 MB)                           |

💡 **Hintergrund – SRAM vs. DRAM in einem Satz.** SRAM hält sein Bit in einer
*laufenden Rückkopplung* (schnell, groß, teuer, kein Refresh); DRAM hält es in
einer *verrinnenden Ladung* (dicht, billig, aber langsamer und refreshbedürftig).
Genau dieser Gegensatz ist der Grund, warum ein Rechner **beides** einsetzt: wenig
schnelles SRAM obenauf, viel billiges DRAM als Hauptspeicher.

## G6.5 Flash & EEPROM: das eingesperrte Elektron

Alle bisherigen Speicher sind **flüchtig**: Ziehst du den Strom, ist alles weg.
Woher kommt also das *Programm*, das nach dem Einschalten läuft? Aus
**nichtflüchtigem** Speicher – heute fast immer **Flash**.

Der Trick von Flash (und seinem älteren Verwandten EEPROM) ist das **Floating
Gate** („schwebendes Tor"). Ein Flash-Transistor hat zusätzlich zum normalen
Steuertor ein zweites, **vollständig von Isolator umschlossenes** Tor. Bringt man
dort Elektronen hinein, sitzen sie in der Falle: Der Isolator lässt sie nicht
wieder heraus – **auch nicht ohne Strom**. Die eingesperrte Ladung verschiebt die
Schaltschwelle des Transistors messbar, und *das* ist das gespeicherte Bit.

📐 **Diagramm – die Floating-Gate-Zelle:**

```
            Steuertor (Control Gate) ──────────┐
                     ═══════════════════════════╪═══   ← Steuerspannung
                     ░░░░░░░░ Isolator ░░░░░░░░░│
                     ┌───────────────────────┐  │
                     │  FLOATING GATE  ● ● ●  │  │  ← eingesperrte Elektronen
                     │  (rundum isoliert)     │  │     = gespeichertes Bit,
                     └───────────────────────┘  │       bleibt OHNE Strom!
                     ░░░░░░░░ Isolator ░░░░░░░░░│
            ═════════╗                 ╔════════╪═══
             Source  ║   Kanal         ║  Drain
            ─────────╨─────────────────╨────────────
                 ● = Ladung drin  → Bit „programmiert" (z. B. 0)
                 (leer)           → Bit „gelöscht"     (z. B. 1)
```

- **Schreiben (Programmieren):** Mit erhöhter Spannung „schießt" man Elektronen
  durch den Isolator aufs Floating Gate (Tunneleffekt / Hot-Electron-Injection).
- **Löschen:** Mit umgekehrter Spannung zieht man sie wieder heraus. Flash löscht
  dabei immer **blockweise** (ganze Sektoren auf einmal) – daher der Name „Flash"
  („blitzartiges" Löschen eines ganzen Blocks).
- **Lesen:** Man misst nur die Schaltschwelle – schnell und schonend.

⚠️ **Begrenzte Lösch-/Schreibzyklen.** Jedes Durchtunneln des Isolators
beschädigt ihn ein kleines bisschen. Nach typischerweise **10.000 bis 100.000**
Lösch-/Schreibzyklen „verschleißt" eine Zelle und hält ihr Bit nicht mehr sicher.
Deshalb nutzen SSDs und SD-Karten **Wear Leveling** (sie verteilen Schreibzugriffe
gleichmäßig über alle Zellen). **Lesen** dagegen nutzt sich praktisch nicht ab.
Für Programmcode, der selten geschrieben, aber oft gelesen wird, ist das ideal.

### NOR- vs. NAND-Flash

Flash gibt es in zwei Bauformen, je nachdem, *wie* die Zellen verschaltet sind:

| Eigenschaft       | **NOR-Flash**                   | **NAND-Flash**                  |
|-------------------|---------------------------------|---------------------------------|
| Zugriff           | wahlfrei, byteweise lesbar      | nur seiten-/blockweise          |
| Lesegeschwindigk. | schnell, direkt ausführbar      | langsamer, erst in Puffer laden |
| Dichte / Kosten   | geringer / teurer               | **sehr hoch / sehr billig**     |
| „eXecute in place"| **ja** (Code direkt ausführbar) | nein (erst in RAM kopieren)     |
| Typische Nutzung  | Firmware, Boot-ROM, Bitstreams  | SSDs, SD-Karten, USB-Sticks     |

Grob: **NOR** ist der schnelle, wahlfrei lesbare, teurere Code-Speicher; **NAND**
ist der dichte, billige Massenspeicher, der nur in größeren Häppchen (Seiten)
gelesen und geschrieben wird.

### Flash in unserem Projekt: das SPI-Flash des Boards

Hier schließt sich der Kreis zum Projekt. Unser FPGA-Konfiguration – der
**Bitstream** (`.fs`), also „die Schaltung selbst" aus [Kapitel 2](02-fpga-grundlagen.md) –
ist flüchtig: Lädt man ihn nur ins FPGA, ist er nach dem Ausschalten weg. Damit
das Board **ohne PC** von allein startet, schreibt man den Bitstream **dauerhaft
ins SPI-Flash** des Boards:

🔧 **Praxis – flüchtig vs. dauerhaft flashen:**

```bash
openFPGALoader        design.fs     # nur ins FPGA-SRAM  → weg nach Reset
openFPGALoader -f     design.fs     # ins SPI-Flash      → bleibt, autostart
```

Beim Einschalten lädt das FPGA seinen Bitstream **selbsttätig aus diesem
SPI-Flash** (ein kleiner NOR-Flash-Chip, über eine serielle SPI-Leitung
angebunden – daher die serielle Schnittstelle aus [G4](G4-flipflops-fsm.md),
Abschnitt G4.8). Dort liegt bei uns auch die **Firmware** für die CPU. Das
SPI-Flash ist damit die nichtflüchtige Basis der Pyramide aus G6.1: Es überlebt den
Stromausfall und liefert nach dem Einschalten alles, was die flüchtigen Schichten
(BSRAM, SDRAM) dann aufnehmen.

## G6.6 ROM und Maskenrom – der Vollständigkeit halber

Historisch am Anfang stand das **ROM** (Read-Only Memory): Speicher, dessen Inhalt
**fest** ist und nur gelesen wird. Die reinste Form ist das **Maskenrom**: Die
Bits werden schon bei der Chipfertigung durch die Belichtungs-**Maske** fest
„verdrahtet" – vorhanden/nicht-vorhandene Verbindungen kodieren 0 und 1. Das ist
extrem billig in Massen und nichtflüchtig, aber **nach der Fertigung
unveränderlich**. Man nutzt es für Dinge, die sich nie ändern (fest verdrahtete
Boot-Codes in Großserien, Zeichensätze).

Dazwischen gab es historisch eine ganze Treppe: **PROM** (einmalig vom Nutzer
programmierbar), **EPROM** (per UV-Licht löschbar – die Chips mit dem kleinen
Fensterchen) und **EEPROM** (elektrisch löschbar, byteweise). Flash ist im Grunde
der Enkel des EEPROM: elektrisch löschbar, aber nur blockweise – dafür viel
dichter und billiger.

💡 **Hintergrund – „ROM" ist heute meist Flash.** Wenn in modernen Systemen von
„Boot-ROM" oder „Firmware-ROM" die Rede ist, steckt physisch fast immer ein
**Flash** dahinter – es *verhält* sich nur ROM-artig (wird im Normalbetrieb nur
gelesen). Echtes Maskenrom findet man nur noch in sehr hohen Stückzahlen. Der
Begriff „ROM" beschreibt heute also eher die *Rolle* (nur-lesender,
nichtflüchtiger Programmspeicher) als die *Technologie*.

## G6.7 Die große Vergleichstabelle

Alle Technologien dieses Kapitels nebeneinander – das ist die Landkarte, auf die
sich der Rest des Buches bezieht:

| Technologie | Zelle (Bit)              | flüchtig? | Geschw. | Dichte | Kosten/Bit | Typische Nutzung                     |
|-------------|--------------------------|-----------|---------|--------|------------|--------------------------------------|
| **Register**| Flipflop (viele Trans.)  | ja        | höchste | sehr gering | sehr hoch | CPU-Register `x0..x31` (G4)       |
| **SRAM**    | 6 Transistoren (6T)      | ja        | sehr hoch | gering | hoch     | Cache, **BSRAM-Boot-RAM** (Kap. 14)  |
| **DRAM/SDRAM**| 1 Trans. + 1 Kondensator | ja      | mittel  | sehr hoch | niedrig | **Hauptspeicher** 8 MB (Kap. 13)     |
| **NOR-Flash** | Floating-Gate-Trans.   | **nein**  | mittel (lesen) | mittel | mittel | **Bitstream & Firmware** (SPI-Flash) |
| **NAND-Flash**| Floating-Gate-Trans.   | **nein**  | langsam | sehr hoch | sehr niedrig | SSD, **SD-Karte**, USB-Stick    |
| **EEPROM**  | Floating-Gate (byteweise)| **nein**  | langsam | gering | hoch       | kleine Konfigurationen, Kalibrierung |
| **Maskenrom**| feste Verdrahtung       | **nein**  | schnell | hoch   | sehr niedrig* | unveränderlicher Code (Großserie) |

\* Maskenrom ist nur in sehr hohen Stückzahlen billig; die feste Fertigungsmaske
lohnt sich erst ab großen Mengen.

Lies die Tabelle von oben nach unten als Reise durch die Pyramide aus G6.1: Oben
teuer/schnell/flüchtig, unten billig/langsam/nichtflüchtig. Jede Zeile hat ihren
festen Platz im System – und fast alle tauchen in unserem Projekt tatsächlich auf.

## G6.8 Zusammenfassung

- Es gibt **keinen** idealen Speicher (riesig + schnell + billig + nichtflüchtig
  zugleich). Darum schichtet man Technologien in einer **Speicherhierarchie**:
  oben schnell/teuer/klein (Register, SRAM), unten groß/billig/langsam (DRAM,
  Flash). Sie trägt, weil Programme **lokal** zugreifen.
- Die große Trennlinie ist **flüchtig** (SRAM, DRAM – Inhalt weg ohne Strom) vs.
  **nichtflüchtig** (Flash, ROM – Inhalt bleibt). „RAM" heißt *wahlfrei
  zugreifbar*, nicht *flüchtig*.
- **SRAM** = **6-Transistor-Zelle** (zwei über Kreuz geschaltete Inverter): sehr
  schnell, aber groß und teuer; **kein Refresh**. Im FPGA als **BSRAM** (unser
  **Boot-RAM**, Kap. 14) und als verteiltes LUT-RAM – Achtung **BSRAM-Inferenz-
  Falle** ([Kapitel 14](14-soc-top.md) / [K6](K6-sdram.md)).
- **DRAM** = **1-Transistor-1-Kondensator-Zelle**: extrem dicht und billig, aber
  **refreshbedürftig** (Ladung verrinnt) und mehrzyklig (**Zeilen/Spalten/Bänke**,
  **RAS/CAS**). **SDRAM** macht das taktsynchron. Unser **32-Bit-SDRAM** (8 MB,
  eingebetteter GW2AR-Die) wird in [Kapitel 13](13-sdram.md) / [K6](K6-sdram.md)
  behandelt – G6 liefert nur die Physik darunter.
- **Flash/EEPROM** sind **nichtflüchtig** dank **Floating Gate** (eingesperrte
  Elektronen). **NOR** (schnell, wahlfrei, Code) vs. **NAND** (dicht, billig,
  Massenspeicher). Begrenzte **Lösch-/Schreibzyklen**. Unser **Bitstream & die
  Firmware** liegen im **SPI-Flash** des Boards (`openFPGALoader -f`).
- **ROM/Maskenrom** sind der historische, fest verdrahtete Nur-Lese-Speicher; was
  man heute „ROM" nennt, ist meist ein ROM-artig genutztes **Flash**.

Damit kennen wir *woraus* Speicher gemacht ist. Wie man viele solcher Zellen zu
einem adressierbaren **Speicherwort** zusammenfasst und über einen **Bus**
anspricht, hat [G5](G5-speicher-busse.md) gezeigt; wie unser Controller das
konkrete SDRAM bedient, folgt in [Kapitel 13](13-sdram.md).

---

*Weiter mit [K1 – Überblick über den Code-Durchgang](K1-ueberblick.md).*
