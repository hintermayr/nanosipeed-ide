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
[K6](K6-code-sdram32.md); G6 liefert das Fundament darunter.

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 360" font-family="DejaVu Sans, Arial" font-size="12">
  <polygon points="230.0,30.0 222.0,46.0 238.0,46.0" fill="#b23b3b"/>
  <text x="230.0" y="22.0" text-anchor="middle" fill="#b23b3b" font-size="12">schneller &#183; teurer &#183; kleiner</text>
  <polygon points="230.0,48.0 190.0,104.0 270.0,104.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="190.0,106.0 270.0,106.0 312.0,162.0 148.0,162.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="148.0,164.0 312.0,164.0 354.0,220.0 106.0,220.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <polygon points="106.0,222.0 354.0,222.0 398.0,282.0 62.0,282.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="230.0" y="92.0" text-anchor="middle" fill="#10233f" font-size="12">Register (DFFs)</text>
  <text x="230.0" y="140.0" text-anchor="middle" fill="#10233f" font-size="12">SRAM / Block-RAM</text>
  <text x="230.0" y="196.0" text-anchor="middle" fill="#10233f" font-size="12">DRAM / SDRAM</text>
  <text x="230.0" y="256.0" text-anchor="middle" fill="#10233f" font-size="12">Flash / SSD / SD-Karte</text>
  <polygon points="230.0,300.0 222.0,284.0 238.0,284.0" fill="#2e7d32"/>
  <text x="230.0" y="320.0" text-anchor="middle" fill="#2e7d32" font-size="12">größer &#183; billiger &#183; langsamer &#183; bleibt erhalten</text>
  <line x1="252.0" y1="76.0" x2="430.0" y2="76.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="252.0" cy="76.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="72.0" text-anchor="start" fill="#10233f" font-size="12">~32 Wörter, 1 Takt, flüchtig</text>
  <text x="436.0" y="88.0" text-anchor="start" fill="#10233f" font-size="11">x0..x31 (G4), im Prozessor</text>
  <line x1="293.0" y1="134.0" x2="430.0" y2="134.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="293.0" cy="134.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="130.0" text-anchor="start" fill="#10233f" font-size="12">KB-Bereich, 1 Takt, flüchtig</text>
  <text x="436.0" y="146.0" text-anchor="start" fill="#10233f" font-size="11">Boot-RAM im FPGA (Kap. 14)</text>
  <line x1="335.0" y1="192.0" x2="430.0" y2="192.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="335.0" cy="192.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="188.0" text-anchor="start" fill="#10233f" font-size="12">MB..GB, viele Takte, flüchtig</text>
  <text x="436.0" y="204.0" text-anchor="start" fill="#10233f" font-size="11">8-MB-SDRAM (Kap. 13)</text>
  <line x1="378.0" y1="252.0" x2="430.0" y2="252.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="378.0" cy="252.0" r="3" fill="#3a5a8c"/>
  <text x="436.0" y="248.0" text-anchor="start" fill="#10233f" font-size="12">GB..TB, langsam, NICHTflüchtig</text>
  <text x="436.0" y="264.0" text-anchor="start" fill="#2e7d32" font-size="11">Bitstream &amp; Firmware, SPI-Flash</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 330" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="90.0" y1="40.0" x2="560.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="320.0" y="28.0" text-anchor="middle" fill="#10233f" font-size="12">Wortleitung (WL) &#8211; aktiviert den Zugriff</text>
  <line x1="200.0" y1="58.0" x2="200.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="200.0" cy="40.0" r="3" fill="#3a5a8c"/>
  <line x1="440.0" y1="58.0" x2="440.0" y2="40.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="440.0" cy="40.0" r="3" fill="#3a5a8c"/>
  <rect x="172.0" y="58.0" width="56.0" height="34.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="200.0" y="80.0" text-anchor="middle" fill="#10233f" font-size="12">M5</text>
  <rect x="412.0" y="58.0" width="56.0" height="34.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="80.0" text-anchor="middle" fill="#10233f" font-size="12">M6</text>
  <line x1="200.0" y1="92.0" x2="200.0" y2="150.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="440.0" y1="92.0" x2="440.0" y2="150.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="214.0" y="110.0" text-anchor="start" fill="#b23b3b" font-size="12" font-family="DejaVu Sans Mono,monospace">Q</text>
  <text x="454.0" y="110.0" text-anchor="start" fill="#b23b3b" font-size="12" font-family="DejaVu Sans Mono,monospace">Q&#772;</text>
  <rect x="150.0" y="150.0" width="120.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="210.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Inverter A</text>
  <text x="210.0" y="191.0" text-anchor="middle" fill="#10233f" font-size="10">(2 Transistoren)</text>
  <rect x="370.0" y="150.0" width="120.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="430.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Inverter B</text>
  <text x="430.0" y="191.0" text-anchor="middle" fill="#10233f" font-size="10">(2 Transistoren)</text>
  <path d="M210,206 L210,248 L440,248 L440,206" fill="none" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210.0" y1="230.0" x2="210.0" y2="207.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="210.0,207.0 213.8,214.0 206.2,214.0" fill="#3a5a8c"/>
  <line x1="440.0" y1="230.0" x2="440.0" y2="207.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="440.0,207.0 443.8,214.0 436.2,214.0" fill="#3a5a8c"/>
  <text x="325.0" y="243.0" text-anchor="middle" fill="#3a5a8c" font-size="10">Rückkopplung</text>
  <text x="320.0" y="272.0" text-anchor="middle" fill="#10233f" font-size="11">Die Inverter stützen einander: Q und Q&#772; bleiben stabil (kein Refresh)</text>
  <line x1="90.0" y1="58.0" x2="90.0" y2="300.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="172.0" y1="75.0" x2="90.0" y2="75.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="90.0" cy="75.0" r="3" fill="#3a5a8c"/>
  <text x="90.0" y="316.0" text-anchor="middle" fill="#10233f" font-size="10">Bitleitung BL</text>
  <line x1="560.0" y1="58.0" x2="560.0" y2="300.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="468.0" y1="75.0" x2="560.0" y2="75.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="560.0" cy="75.0" r="3" fill="#3a5a8c"/>
  <text x="560.0" y="316.0" text-anchor="middle" fill="#10233f" font-size="10">Bitleitung Q&#772;L (/BL)</text>
</svg>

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
(M9b.1) bzw. [K6](K6-code-sdram32.md); hier merken wir uns nur: *Welche* SRAM-Form das
FPGA wählt, hängt empfindlich davon ab, wie man den Speicher beschreibt.

## G6.4 DRAM: das 1-Transistor-1-Kondensator-Bit

Wenn 6 Transistoren pro Bit zu teuer sind – wie wird Speicher dann *dicht*? Die
Antwort heißt **DRAM** (Dynamic RAM, dynamisches RAM). Es speichert jedes Bit als
**Ladung in einem winzigen Kondensator**, angesteuert über **einen einzigen
Transistor**. Das ist die **1T1C-Zelle** (one transistor, one capacitor) – der
dichteste Hauptspeicher, den die Technik kennt.

📐 **Diagramm – die 1T1C-DRAM-Zelle:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 300" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="70.0" y1="45.0" x2="380.0" y2="45.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="225.0" y="33.0" text-anchor="middle" fill="#10233f" font-size="12">Wortleitung (WL)</text>
  <rect x="200.0" y="65.0" width="70.0" height="46.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="235.0" y="86.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">T</text>
  <text x="235.0" y="101.0" text-anchor="middle" fill="#10233f" font-size="10">(Zugriff)</text>
  <line x1="235.0" y1="65.0" x2="235.0" y2="45.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="235.0" cy="45.0" r="3" fill="#3a5a8c"/>
  <line x1="90.0" y1="65.0" x2="90.0" y2="230.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="200.0" y1="88.0" x2="90.0" y2="88.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="90.0" cy="88.0" r="3" fill="#3a5a8c"/>
  <text x="90.0" y="246.0" text-anchor="middle" fill="#10233f" font-size="10">Bitleitung BL</text>
  <line x1="235.0" y1="111.0" x2="235.0" y2="140.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="210.0" y1="140.0" x2="260.0" y2="140.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="210.0" y1="152.0" x2="260.0" y2="152.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="235.0" y1="152.0" x2="235.0" y2="186.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="221.0" y1="186.0" x2="249.0" y2="186.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="226.0" y1="192.0" x2="244.0" y2="192.0" stroke="#1a3a6b" stroke-width="2"/>
  <line x1="230.0" y1="198.0" x2="240.0" y2="198.0" stroke="#1a3a6b" stroke-width="2"/>
  <text x="290.0" y="142.0" text-anchor="start" fill="#10233f" font-size="12">Kondensator C</text>
  <text x="290.0" y="158.0" text-anchor="start" fill="#10233f" font-size="10">speichert die Ladung = das Bit</text>
  <text x="235.0" y="262.0" text-anchor="middle" fill="#10233f" font-size="12">geladen = 1 &#183; leer = 0</text>
  <text x="235.0" y="282.0" text-anchor="middle" fill="#b23b3b" font-size="12">Ladung verrinnt langsam &#8594; Refresh nötig!</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 600 260" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="290.0" y="22.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Spaltenadresse (CAS) &#8594;</text>
  <text x="175.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">0</text>
  <text x="215.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">1</text>
  <text x="255.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">2</text>
  <text x="295.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">3</text>
  <text x="335.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">4</text>
  <text x="375.0" y="54.0" text-anchor="middle" fill="#3a5a8c" font-size="10">5</text>
  <rect x="150.0" y="60.0" width="260.0" height="128.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="146.0" y="82.0" text-anchor="end" fill="#10233f" font-size="10">Zeile 0</text>
  <circle cx="175.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="78.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="112.0" text-anchor="end" fill="#10233f" font-size="10">Zeile 1</text>
  <circle cx="175.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="108.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="142.0" text-anchor="end" fill="#10233f" font-size="10">Zeile 2</text>
  <circle cx="175.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <rect x="242.0" y="127.0" width="26.0" height="22.0" fill="#b23b3b" stroke="#7a1f1f" stroke-width="1"/>
  <circle cx="255.0" cy="138.0" r="3.5" fill="#ffffff"/>
  <circle cx="295.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="138.0" r="3" fill="#3a5a8c"/>
  <text x="146.0" y="172.0" text-anchor="end" fill="#10233f" font-size="10">Zeile 3</text>
  <circle cx="175.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="215.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="255.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="295.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="335.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <circle cx="375.0" cy="168.0" r="3" fill="#3a5a8c"/>
  <text x="70.0" y="84.0" text-anchor="start" fill="#3a5a8c" font-size="10">RAS</text>
  <line x1="92.0" y1="96.0" x2="140.0" y2="138.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="140.0,138.0 132.2,136.3 137.2,130.5" fill="#3a5a8c"/>
  <text x="470.0" y="78.0" text-anchor="start" fill="#10233f" font-size="10">= 1T1C-Zelle</text>
  <circle cx="455.0" cy="74.0" r="3" fill="#3a5a8c"/>
  <rect x="442.0" y="130.0" width="26.0" height="16.0" fill="#b23b3b" stroke="#7a1f1f" stroke-width="1"/>
  <text x="474.0" y="142.0" text-anchor="start" fill="#10233f" font-size="10">= adressiertes Bit</text>
  <text x="280.0" y="214.0" text-anchor="middle" fill="#10233f" font-size="11">Ablauf: 1. Zeile öffnen (RAS) &#8594; 2. Spalte lesen/schreiben (CAS) &#8594; 3. Precharge</text>
  <text x="280.0" y="236.0" text-anchor="middle" fill="#10233f" font-size="11">Mehrere solcher Gitter nebeneinander = Bänke (Bank 0..3)</text>
</svg>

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
[Kapitel 13](13-sdram.md) bzw. [K6](K6-code-sdram32.md) – G6 erklärt nur, *warum* das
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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 620 260" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="280.0" y1="32.0" x2="280.0" y2="50.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="290.0" y="42.0" text-anchor="start" fill="#b23b3b" font-size="10">Steuerspannung</text>
  <rect x="160.0" y="50.0" width="240.0" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280.0" y="67.0" text-anchor="middle" fill="#10233f" font-size="12">Steuertor (Control Gate)</text>
  <rect x="160.0" y="80.0" width="240.0" height="16.0" fill="#e6e6ee" stroke="#9aa3b5" stroke-width="1"/>
  <text x="280.0" y="92.0" text-anchor="middle" fill="#555" font-size="10">Isolator</text>
  <rect x="180.0" y="100.0" width="200.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280.0" y="114.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">FLOATING GATE</text>
  <circle cx="250.0" cy="126.0" r="4" fill="#2e7d32"/>
  <circle cx="280.0" cy="126.0" r="4" fill="#2e7d32"/>
  <circle cx="310.0" cy="126.0" r="4" fill="#2e7d32"/>
  <rect x="160.0" y="140.0" width="240.0" height="16.0" fill="#e6e6ee" stroke="#9aa3b5" stroke-width="1"/>
  <text x="280.0" y="152.0" text-anchor="middle" fill="#555" font-size="10">Isolator</text>
  <rect x="160.0" y="160.0" width="240.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="200.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Source</text>
  <text x="280.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Kanal</text>
  <text x="360.0" y="184.0" text-anchor="middle" fill="#10233f" font-size="11">Drain</text>
  <line x1="380.0" y1="118.0" x2="432.0" y2="118.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="432.0" cy="118.0" r="3" fill="#3a5a8c"/>
  <text x="438.0" y="114.0" text-anchor="start" fill="#2e7d32" font-size="12">eingesperrte Elektronen</text>
  <text x="438.0" y="130.0" text-anchor="start" fill="#10233f" font-size="10">= gespeichertes Bit,</text>
  <text x="438.0" y="144.0" text-anchor="start" fill="#2e7d32" font-size="10">bleibt OHNE Strom!</text>
  <text x="280.0" y="225.0" text-anchor="middle" fill="#10233f" font-size="11">Ladung drin &#8594; programmiert (0) &#183; leer &#8594; gelöscht (1)</text>
</svg>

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
  Falle** ([Kapitel 14](14-soc-top.md) / [K6](K6-code-sdram32.md)).
- **DRAM** = **1-Transistor-1-Kondensator-Zelle**: extrem dicht und billig, aber
  **refreshbedürftig** (Ladung verrinnt) und mehrzyklig (**Zeilen/Spalten/Bänke**,
  **RAS/CAS**). **SDRAM** macht das taktsynchron. Unser **32-Bit-SDRAM** (8 MB,
  eingebetteter GW2AR-Die) wird in [Kapitel 13](13-sdram.md) / [K6](K6-code-sdram32.md)
  behandelt – G6 liefert nur die Physik darunter.
- **Flash/EEPROM** sind **nichtflüchtig** dank **Floating Gate** (eingesperrte
  Elektronen). **NOR** (schnell, wahlfrei, Code) vs. **NAND** (dicht, billig,
  Massenspeicher). Begrenzte **Lösch-/Schreibzyklen**. Unser **Bitstream & die
  Firmware** liegen im **SPI-Flash** des Boards (`openFPGALoader -f`).
- **ROM/Maskenrom** sind der historische, fest verdrahtete Nur-Lese-Speicher; was
  man heute „ROM" nennt, ist meist ein ROM-artig genutztes **Flash**.

Damit kennen wir *woraus* Speicher gemacht ist. Wie man viele solcher Zellen zu
einem adressierbaren **Speicherwort** zusammenfasst und über einen **Bus**
anspricht, haben wir in den Grundlagen gesehen; wie unser Controller das
konkrete SDRAM bedient, folgt in [Kapitel 13](13-sdram.md).

---

*Weiter mit [G7 – Maschinensprache, Assembler und das ELF-Format](G7-assembler-elf.md).*
