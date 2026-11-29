# G12 – Virtueller Speicher: das Konzept

Bis hierher kannte unser Prozessor nur **eine Sorte Adresse**: Wenn ein Programm
das Datenwort an Adresse `0x8000_1000` lesen wollte, dann ging dieser Zugriff auch
genau an die Speicherzelle `0x8000_1000` im echten RAM. Adresse = Ort. Das ist
einfach, ehrlich – und für ein Betriebssystem wie Linux völlig untragbar.

Dieses Kapitel erklärt, *warum* ein moderner Rechner zwischen dem, was ein Programm
für seine Adresse hält, und dem, wo das Byte wirklich liegt, eine Übersetzungs­schicht
einzieht: den **virtuellen Speicher**. Wir bleiben hier auf der **Konzept-Ebene** –
es geht um die Motivation und die großen Ideen. *Wie* unser Kern das konkret in
Hardware umsetzt (das Übersetzungsschema **Sv32**, der Page-Table-Walker, die
PTE-Bits), steht im [Kapitel 11](11-mmu-sv32.md); eine komplette Beispiel­übersetzung
mit echten Hex-Zahlen rechnet [Vertiefung V2](V2-mmu-walk-beispiel.md) durch, und
der zugehörige Verilog-Code wird in [K4](K4-code-mmu.md) seziert. Dieses Kapitel baut
das *Fundament*, auf dem jene drei stehen.

Wie immer bleiben wir ehrlich: Unser RISC-V hat eine echte, funktionierende MMU –
aber eine bewusst vereinfachte (kein TLB). Gerade daran lässt sich zeigen, was das
Konzept im Kern ausmacht und was reine Optimierung ist.

## G12.1 Das Grundproblem: Adressen sind knapp und gefährlich

Stellen wir uns ein Betriebssystem vor, das mehrere Programme gleichzeitig laufen
lässt – einen Webserver, einen Texteditor, die Shell. Alle wurden von einem Compiler
und Linker übersetzt ([G8](G8-compiler-linker.md)), und jeder Linker musste
entscheiden, *an welche Adresse* der Code und die Daten gelegt werden. Ohne weitere
Vorkehrungen entstehen sofort drei handfeste Probleme:

| Problem | Konkret | Folge ohne Lösung |
|---------|---------|-------------------|
| **Kollision** | Zwei Programme wollen beide ab `0x1_0000` liegen | Nur eines passt; der Linker müsste *jedes* Programm an eine andere feste Adresse legen |
| **Kein Schutz** | Programm A kennt die Adresse von Programm B | A kann B (oder den Kernel) überschreiben – absichtlich oder durch einen Bug |
| **Zersplitterung** | Freier RAM liegt in vielen kleinen Löchern verstreut | Ein großes, zusammenhängendes Programm passt nicht, obwohl insgesamt genug frei ist |

Alle drei verschwinden mit einer einzigen Idee: **Entkopple die Adresse, die das
Programm sieht, von dem Ort, an dem das Byte wirklich liegt.** Das Programm rechnet
mit *virtuellen* Adressen; die Hardware übersetzt sie beim Zugriff in *physische*.

💡 **Kerngedanke.** Virtueller Speicher ist eine **Indirektion** – eine
Übersetzungs­schicht. Genau wie ein Zeiger in C nicht der Wert ist, sondern auf ihn
zeigt, ist eine virtuelle Adresse nicht der Speicherort, sondern eine Angabe,
die erst *nachgeschlagen* wird. Fast jedes schwierige Problem der Informatik lässt
sich mit einer zusätzlichen Indirektion lösen – dies ist eines der schönsten
Beispiele dafür.

## G12.2 Die drei Motive im Detail

Die Fachliteratur nennt drei Gründe für virtuellen Speicher. Sie überlappen, aber
es lohnt sich, sie getrennt zu betrachten – jeder löst eines der Probleme aus G12.1.

### Motiv 1 – Isolation (Schutz)

Jeder Prozess bekommt seinen **eigenen** Satz Übersetzungen. Was in der Abbildung
von Prozess A nicht vorkommt, kann A schlicht **nicht adressieren** – es gibt für ihn
keinen Weg, dorthin zu zeigen. Der Kernel und die anderen Prozesse sind damit
unsichtbar und unantastbar. Ein Programmierfehler in A (ein wild gewordener Zeiger)
kann B nicht mehr korrumpieren; er trifft nur A selbst, und das OS fängt den Fehler
sauber ab (siehe G12.7, *Page Fault*).

⚠️ **Warum das keine Nettigkeit, sondern Pflicht ist.** Ohne Isolation gibt es keine
Sicherheitsgrenze zwischen Programmen. Jeder Prozess könnte Passwörter aus dem
Speicher eines anderen lesen oder den Kernel manipulieren. Mehrbenutzer- und
Mehrprozess-Betrieb – das Wesen von Linux – ist ohne diese Grenze nicht denkbar.

### Motiv 2 – Abstraktion (eigener, zusammenhängender Adressraum)

Jeder Prozess sieht einen **eigenen, großen, zusammenhängenden** Adressraum, der bei
0 beginnt und (bei 32 Bit) bis `0xFFFF_FFFF` reicht – so, als gehörte ihm die ganze
Maschine allein. Der Compiler und Linker können deshalb *jedes* Programm an dieselbe
feste virtuelle Adresse legen; das Kollisionsproblem aus G12.1 verschwindet, denn
die virtuelle `0x1_0000` von A und die virtuelle `0x1_0000` von B zeigen auf
**verschiedene** physische Seiten.

Der physische RAM darf dabei beliebig zerstückelt sein. Die Abbildung näht die
verstreuten physischen Seiten zu einem glatten virtuellen Band zusammen – der Prozess
merkt von den Löchern nichts.

### Motiv 3 – Verwaltung (Paging, mehr „Speicher" als physisch da)

Weil ohnehin jeder Zugriff durch die Übersetzungs­schicht läuft, kann das OS einzelne
virtuelle Seiten als „gerade nicht im RAM" markieren. Greift der Prozess darauf zu,
meldet die Hardware einen **Seitenfehler**, und das OS holt die Seite von der
Platte/SSD nach (**Paging** / Swapping). So kann die Summe aller virtuellen
Adressräume **größer** sein als der physische RAM – selten genutzte Seiten liegen
ausgelagert. Dasselbe Prinzip erlaubt es, eine Datei direkt in den Adressraum
einzublenden (`mmap`) oder Seiten zwischen Prozessen zu **teilen** (shared memory,
eine gemeinsam genutzte Bibliothek nur einmal im RAM).

📐 **Merksatz.** *Isolation* schützt Prozesse **voreinander**, *Abstraktion* gibt
jedem die **Illusion**, allein zu sein, *Verwaltung* lässt das OS den physischen RAM
hinter dieser Illusion **frei einteilen**.

## G12.3 Virtuelle und physische Adresse – die MMU als Übersetzer

Die beiden Adressarten sauber auseinanderzuhalten, ist der halbe Weg zum Verständnis:

| Begriff | Wer benutzt sie | Was sie bezeichnet |
|---------|-----------------|--------------------|
| **Virtuelle Adresse (VA)** | das laufende Programm, der Compiler, der Linker | eine Adresse *im Adressraum des Prozesses* – eine Abstraktion |
| **Physische Adresse (PA)** | der Speicherbus, das BRAM/SDRAM | der *echte* Ort einer Speicherzelle auf dem Chip/Board |

Zwischen beiden sitzt die **MMU** (Memory Management Unit) – eine Hardware-Einheit
im Prozessor, die bei **jedem** Speicherzugriff die virtuelle Adresse in eine
physische übersetzt, *bevor* sie auf den Speicherbus geht.

```mermaid
graph LR
  CPU["CPU / Programm<br/>rechnet mit VA"] -->|"virtuelle Adresse<br/>z. B. 0x4000_1234"| MMU["MMU<br/>(Übersetzer)"]
  SATP["satp-Register<br/>zeigt auf die<br/>Seitentabellen"] -.steuert.-> MMU
  MMU -->|"physische Adresse<br/>z. B. 0x0013_7234"| RAM["physischer Speicher<br/>BRAM / SDRAM"]
  MMU -.->|"keine gültige<br/>Übersetzung"| FAULT["Seitenfehler<br/>→ Betriebssystem"]
```

Entscheidend: Die Übersetzung passiert **in Hardware** und **bei jedem Zugriff** –
transparent für das Programm. Das Programm „weiß" nicht einmal, dass es virtuelle
Adressen benutzt; es rechnet einfach mit Adressen, und die MMU biegt sie im
Hintergrund auf die physischen Orte um. Welches **Register** der MMU sagt, *wo* die
Übersetzungstabellen stehen (`satp`) und wann überhaupt übersetzt wird, ist Sache der
Umsetzung – siehe [Kapitel 11](11-mmu-sv32.md).

## G12.4 Warum Seiten? Blöcke statt einzelner Bytes

Könnte man nicht einfach für jede virtuelle Adresse einzeln vermerken, wo ihr Byte
liegt? Theoretisch ja – praktisch wäre die Übersetzungstabelle dann **genauso groß
wie der Speicher selbst** (ein Eintrag pro Byte). Das ist offensichtlich unsinnig.

Die Lösung: Man übersetzt nicht Bytes, sondern **Seiten (Pages)** – gleich große
Blöcke, typischerweise **4 KB**. Nur die obere Hälfte der Adresse (die **Seitennummer**)
wird übersetzt; die untere Hälfte (der **Offset** innerhalb der Seite) bleibt
unverändert.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 620 220" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="310" y="24" text-anchor="middle" fill="#10233f">virtuelle Adresse (32 Bit)</text>

  <rect x="60" y="34" width="330" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="225" y="54" text-anchor="middle" fill="#10233f">Seitennummer</text>
  <text x="225" y="70" text-anchor="middle" fill="#b23b3b" font-size="10">wird UEBERSETZT</text>

  <rect x="390" y="34" width="170" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="475" y="54" text-anchor="middle" fill="#10233f">Offset</text>
  <text x="475" y="70" text-anchor="middle" fill="#2e7d32" font-size="10">bleibt gleich</text>

  <line x1="225" y1="78" x2="225" y2="146" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="220,146 230,146 225,156" fill="#b23b3b"/>
  <text x="235" y="116" fill="#b23b3b" font-size="10">Tabelle</text>
  <line x1="475" y1="78" x2="475" y2="146" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="470,146 480,146 475,156" fill="#2e7d32"/>
  <text x="485" y="116" fill="#2e7d32" font-size="10">1:1</text>

  <rect x="60" y="156" width="330" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="225" y="182" text-anchor="middle" fill="#10233f">physische Seitennummer</text>
  <rect x="390" y="156" width="170" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="475" y="182" text-anchor="middle" fill="#10233f">Offset</text>

  <text x="310" y="214" text-anchor="middle" fill="#10233f">physische Adresse</text>
</svg>

Bei einer 4-KB-Seite ist der Offset 12 Bit breit (2¹² = 4096). Alles, was innerhalb
derselben Seite liegt, teilt sich **eine** Übersetzung. Das hat zwei große Vorteile:

- **Die Tabelle schrumpft dramatisch.** Statt eines Eintrags pro Byte genügt einer
  pro 4096 Byte – ein Faktor 4096 weniger Verwaltung.
- **Lokalität wird belohnt.** Programme greifen meist auf benachbarte Adressen zu
  ([G9](G9-speicherhierarchie-cache.md)). Liegen diese in derselben Seite, teilen sie
  sich die Übersetzung – das macht spätere Beschleunigung (TLB, G12.8) erst wirksam.

🔧 **Die Seitengröße ist ein Kompromiss.** Große Seiten (z. B. 4-MB-Megapages) sparen
Tabelleneinträge und Übersetzungsaufwand, verschwenden aber Speicher, wenn ein
Prozess nur ein paar Bytes braucht (interne Fragmentierung). Kleine Seiten sind
feinkörnig, kosten aber mehr Tabellenplatz. Sv32 bietet deshalb **beide**: 4-KB-Seiten
für den Normalfall und 4-MB-Megapages für große, zusammenhängende Bereiche wie den
Kernel selbst ([Kapitel 11](11-mmu-sv32.md)).

## G12.5 Seitentabellen – die Abbildung VA → PA

Die Zuordnung „virtuelle Seite → physische Seite + Rechte" steht in einer Datenstruktur
im RAM: der **Seitentabelle (Page Table)**. Man kann sie sich zunächst als großes
Nachschlagewerk vorstellen:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="90" y="100" text-anchor="middle" fill="#10233f" font-size="11">virtuelle</text>
  <text x="90" y="116" text-anchor="middle" fill="#10233f" font-size="11">Seitennummer</text>
  <line x1="150" y1="108" x2="196" y2="108" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="196,103 208,108 196,113" fill="#3a5a8c"/>

  <text x="340" y="22" text-anchor="middle" fill="#10233f" font-size="11">Seitentabelle</text>
  <rect x="210" y="30" width="260" height="150" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="210" y1="60" x2="470" y2="60" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="90" x2="470" y2="90" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="120" x2="470" y2="120" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="150" x2="470" y2="150" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="260" y1="30" x2="260" y2="180" stroke="#3a5a8c" stroke-width="1"/>
  <text x="235" y="50" text-anchor="middle" fill="#10233f">#0</text>
  <text x="365" y="50" text-anchor="middle" fill="#10233f">phys #42, RW</text>
  <text x="235" y="80" text-anchor="middle" fill="#10233f">#1</text>
  <text x="365" y="80" text-anchor="middle" fill="#b23b3b">(ungueltig)</text>
  <text x="235" y="110" text-anchor="middle" fill="#10233f">#2</text>
  <text x="365" y="110" text-anchor="middle" fill="#10233f">phys #7, R-X</text>
  <text x="235" y="140" text-anchor="middle" fill="#10233f">...</text>
  <text x="365" y="140" text-anchor="middle" fill="#10233f">...</text>
  <text x="235" y="170" text-anchor="middle" fill="#10233f">#N</text>
  <text x="365" y="170" text-anchor="middle" fill="#10233f">phys #99, RW-</text>

  <line x1="470" y1="44" x2="540" y2="44" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="540,39 552,44 540,49" fill="#2e7d32"/>
  <text x="556" y="48" fill="#2e7d32" font-size="11">phys. Seite</text>
  <line x1="470" y1="80" x2="540" y2="80" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="540,75 552,80 540,85" fill="#b23b3b"/>
  <text x="556" y="84" fill="#b23b3b" font-size="11">Seitenfehler</text>
</svg>

Jeder Prozess hat seine **eigene** Seitentabelle. Beim Prozesswechsel lädt das OS
einfach einen anderen Tabellenzeiger – und schon sieht die CPU einen komplett anderen
Adressraum. Das ist der technische Kern von *Isolation* und *Abstraktion*.

### Warum nicht eine einzige flache Riesentabelle?

Eine naive, flache Tabelle hätte **einen Eintrag pro virtueller Seite** – bei 32 Bit
Adressraum und 4-KB-Seiten sind das 2²⁰ = **gut eine Million Einträge pro Prozess**,
jeder 4 Byte groß: **4 MB Tabelle für jeden Prozess**, selbst wenn er nur ein paar
Kilobyte benutzt. Das ist Verschwendung, denn die allermeisten virtuellen Seiten sind
bei jedem realen Prozess gar nicht belegt.

Die Lösung ist eine **mehrstufige (hierarchische)** Tabelle: ein Baum aus kleinen
Tabellen. Die oberste Stufe hat nur wenige Einträge; nur wo wirklich Seiten belegt
sind, wird eine Tabelle der nächsten Stufe angelegt. Riesige leere Löcher im
Adressraum kosten dann **gar keinen** Tabellenplatz – der entsprechende Zeiger in der
oberen Stufe steht einfach auf „ungültig".

```mermaid
graph TD
  subgraph "flach (naiv)"
    FLAT["EINE Tabelle mit<br/>~1 Million Einträgen<br/>= 4 MB pro Prozess<br/>meist leer"]
  end
  subgraph "mehrstufig (Sv32)"
    ROOT["Wurzeltabelle<br/>1024 Einträge"]
    ROOT -->|belegt| T1["2. Tabelle<br/>1024 Einträge"]
    ROOT -->|belegt| T2["2. Tabelle<br/>1024 Einträge"]
    ROOT -.->|leer / ungültig:<br/>kostet nichts| X["(keine Tabelle)"]
    T1 --> P1["phys. Seiten"]
    T2 --> P2["phys. Seiten"]
  end
```

Genau so arbeitet unser Kern: **Sv32** ist eine **zweistufige** Tabelle mit je 1024
Einträgen pro Stufe, 4-KB-Seiten und 4-MB-Megapages. Den Weg durch diese zwei Stufen
nennt man den **Page-Table-Walk**; wie die Hardware ihn Schritt für Schritt abläuft,
zeigt [Kapitel 11](11-mmu-sv32.md), die vollständige Durchrechnung mit Hex-Zahlen
steht in [Vertiefung V2](V2-mmu-walk-beispiel.md), und den Verilog-Walker seziert
[K4](K4-code-mmu.md). Hier genügt die Idee: **Baum statt flacher Liste, damit leere
Adressräume nichts kosten.**

## G12.6 Schutzbits – wer darf was mit einer Seite?

Eine Übersetzung sagt nicht nur *wohin* eine virtuelle Seite zeigt, sondern auch, was
mit ihr **erlaubt** ist. Jeder Tabelleneintrag trägt dafür **Rechte-Bits**. Konzeptuell
sind das zwei Gruppen:

| Gruppe | Bits | Frage, die sie beantworten |
|--------|------|-----------------------------|
| **Zugriffsart** | R / W / X | Darf die Seite **gelesen**, **geschrieben**, **ausgeführt** werden? |
| **Privileg** | U (User) / S (Supervisor) | Darf der **unprivilegierte** User-Mode zugreifen – oder nur der Kernel? |

Damit lassen sich die Sicherheitsregeln eines modernen Systems direkt in die
Übersetzung einbauen:

- **Code** wird als `R-X` abgebildet: les- und ausführbar, aber **nicht**
  beschreibbar. Ein Programm kann so seinen eigenen Code nicht versehentlich (oder
  durch einen Angriff) überschreiben.
- **Daten/Stack** werden als `RW-` abgebildet: les- und schreibbar, aber **nicht**
  ausführbar. Daten, die ein Angreifer einschleust, lassen sich so nicht als Code
  starten (W^X – „Write XOR Execute").
- **Kernel-Seiten** haben kein `U`-Bit: ein User-Prozess kann sie nicht anfassen,
  obwohl sie in *seinem* virtuellen Adressraum existieren.

💡 **Dasselbe physische Byte, verschiedene Rechte.** Weil die Rechte in der
*Abbildung* stehen, kann dieselbe physische Seite in Prozess A schreibbar und in
Prozess B nur lesbar sein. Das ist die Grundlage von Tricks wie **Copy-on-Write**
(siehe G12.9): Nach einem `fork` teilen sich Eltern und Kind dieselben physischen
Seiten *lesend*; erst wer schreiben will, bekommt eine eigene Kopie.

Die konkreten PTE-Flags unseres Kerns (V/R/W/X/U/A/D) und wie die Hardware sie prüft,
stehen in [Kapitel 11](11-mmu-sv32.md).

## G12.7 Der Seitenfehler (Page Fault) – wenn die Übersetzung scheitert

Was passiert, wenn die MMU für eine virtuelle Adresse **keine gültige** Übersetzung
findet – oder die gefundene Übersetzung die angeforderte Zugriffsart **verbietet**?
Dann kann die Hardware den Zugriff nicht ausführen. Sie bricht ihn ab und löst eine
**Ausnahme** aus: den **Seitenfehler (Page Fault)**. Das ist eine spezielle Form des
Traps ([Kapitel 10](10-privilegien-csr-traps.md)): Die CPU springt ins Betriebssystem
und übergibt ihm die Fehladresse und den Grund.

```mermaid
graph TD
  ACC["Programm greift auf<br/>virtuelle Adresse zu"] --> MMU{"MMU übersetzt:<br/>Eintrag gültig?<br/>Rechte passen?"}
  MMU -->|ja| OK["Zugriff läuft durch<br/>→ physische Adresse"]
  MMU -->|nein| PF["Seitenfehler (Trap)<br/>→ ab ins Betriebssystem"]
  PF --> OS{"OS entscheidet:<br/>was ist der Grund?"}
  OS -->|"legitim: Seite war<br/>nur ausgelagert"| LOAD["Seite von Platte holen,<br/>Tabelle ergänzen,<br/>Zugriff WIEDERHOLEN"]
  OS -->|"legitim: Copy-on-Write"| COW["eigene Kopie anlegen,<br/>auf RW umstellen,<br/>Zugriff WIEDERHOLEN"]
  OS -->|"illegal: echter<br/>Zugriffsfehler"| KILL["Prozess beenden<br/>(Segmentation Fault)"]
```

Der Clou: Ein Seitenfehler ist **nicht** zwangsläufig ein Fehler im wörtlichen Sinn.
Er ist ein **Hilferuf an das OS**, der ganz unterschiedliche Ursachen haben kann:

- **Seite ausgelagert.** Die Seite existiert, liegt aber gerade auf der Platte. Das
  OS lädt sie nach, trägt sie in die Tabelle ein und lässt den Zugriff *wiederholen* –
  das Programm merkt nur eine kleine Verzögerung. (Das ist *Verwaltung* / Paging aus
  G12.2.)
- **Copy-on-Write / Lazy Allocation.** Das OS hatte die Seite absichtlich noch nicht
  echt angelegt und holt das jetzt „in letzter Sekunde" nach.
- **Echter Zugriffsfehler.** Das Programm zeigt auf eine Adresse, die ihm nicht
  gehört, oder will auf eine nur-lesbare Seite schreiben (der klassische
  **Null-Pointer** oder ein verirrter Zeiger). Dann gibt es keine legitime Reaktion –
  das OS beendet den Prozess (unter Linux: *Segmentation Fault*, Signal `SIGSEGV`).

⚠️ **Genau hier wird aus „Hardware schützt" ein nützliches System.** Die MMU erkennt
die Verletzung, aber *was dann geschieht*, entscheidet allein die Software im OS.
Der Seitenfehler ist die **Schnittstelle**, an der Hardware und Betriebssystem
zusammenarbeiten. Ohne ihn gäbe es kein Paging, kein `mmap`, kein Copy-on-Write – und
keinen sauberen Segfault statt eines stillen Datensalats. Welche Fehlercodes und
CSRs unser Kern dabei setzt (`scause` 12/13/15, `stval`), steht in
[Kapitel 11](11-mmu-sv32.md).

## G12.8 Der TLB – Beschleuniger für die Übersetzung (den wir weglassen)

Die Übersetzung hat einen Preis: Um eine einzige virtuelle Adresse aufzulösen, muss
die MMU die Tabellen im RAM ablaufen – bei Sv32 bedeutet das **zwei zusätzliche
Speicherlesezugriffe** (Wurzeltabelle, dann zweite Tabelle), *bevor* der eigentliche
Zugriff überhaupt stattfindet. Aus einem `lw` werden so drei Speicherzugriffe. Das
ist teuer, besonders ohne Cache ([G9](G9-speicherhierarchie-cache.md)).

Echte Prozessoren lösen das mit einem **TLB** (Translation Lookaside Buffer) – einem
kleinen, sehr schnellen Zwischenspeicher **im Prozessor**, der die zuletzt benutzten
Übersetzungen merkt:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="70" y="52" text-anchor="middle" fill="#10233f" font-size="11">virtuelle</text>
  <text x="70" y="68" text-anchor="middle" fill="#10233f" font-size="11">Seite</text>
  <line x1="120" y1="60" x2="166" y2="60" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="166,55 178,60 166,65" fill="#3a5a8c"/>

  <text x="300" y="22" text-anchor="middle" fill="#10233f" font-size="11">TLB (im Prozessor)</text>
  <rect x="180" y="30" width="240" height="64" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="180" y1="62" x2="420" y2="62" stroke="#3a5a8c" stroke-width="1"/>
  <text x="300" y="51" text-anchor="middle" fill="#10233f">virt #42 &#8594; phys #99 (RW)</text>
  <text x="300" y="83" text-anchor="middle" fill="#10233f">virt #7 &#8594; phys #13 (R-X)</text>

  <line x1="420" y1="51" x2="470" y2="51" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="470,46 482,51 470,56" fill="#2e7d32"/>
  <text x="486" y="48" fill="#2e7d32" font-size="10">Treffer:</text>
  <text x="486" y="62" fill="#2e7d32" font-size="10">fertig in 1 Takt</text>

  <line x1="300" y1="94" x2="300" y2="134" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="295,134 305,134 300,144" fill="#b23b3b"/>
  <text x="310" y="118" fill="#b23b3b" font-size="10">kein Treffer (Miss)</text>

  <rect x="170" y="144" width="300" height="46" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="320" y="164" text-anchor="middle" fill="#10233f" font-size="11">voller Page-Table-Walk im RAM</text>
  <text x="320" y="181" text-anchor="middle" fill="#10233f" font-size="11">(2 Extra-Zugriffe) &#8594; Ergebnis in den TLB</text>
</svg>

Weil Programme wegen der **Lokalität** ([G9](G9-speicherhierarchie-cache.md)) immer
wieder auf dieselben Seiten zugreifen, ist der TLB fast immer ein Treffer – der teure
Walk entfällt dann komplett. Der TLB ist damit zum Übersetzen das, was der Cache zum
Datenzugriff ist.

🔧 **Projektnotiz (real): Unser Kern hat KEINEN TLB.** Jede übersetzte Adresse läuft
bei uns als **voller Page-Table-Walk** durch den RAM – jedes Mal neu, ohne
Zwischenspeicher. Das ist spürbar langsamer, aber:

- Es ist **einfacher** und leichter zu verifizieren – ein TLB müsste bei jeder
  Änderung der Seitentabellen korrekt geleert werden (`sfence.vma`), eine klassische
  Fehlerquelle.
- Es ist **funktional vollständig korrekt**: Jeder Zugriff liefert die richtige
  physische Adresse, nur eben langsamer.
- Für unser **Lernziel** und die bescheidenen **27 MHz** unseres FPGA-Kerns ist das
  völlig in Ordnung. Wir wollen zeigen, *dass* und *wie* virtueller Speicher
  funktioniert – nicht einen Rekord aufstellen.

Ein TLB wäre die naheliegendste spätere Optimierung – der größte einzelne Hebel, um
etwa den Linux-Boot zu beschleunigen. Er ist bewusst im Ausblick geparkt
([Kapitel 21](21-debugging-ausblick.md)), nicht vergessen.

## G12.9 Warum Linux zwingend eine MMU braucht

Manche kleinen Betriebssysteme (und unser Mini-Kernel aus [K12](K12-code-minikernel.md))
laufen ganz ohne virtuellen Speicher – direkt auf physischen Adressen. Das geht, solange
man nur **eine** Aufgabe oder vollständig vertrauenswürdigen Code fährt. Ein
ausgewachsenes **Linux** dagegen ist auf die MMU *angewiesen* – drei seiner
Grundmechanismen sind ohne sie nicht umsetzbar:

| Linux-Mechanismus | Braucht von der MMU | Ohne MMU |
|-------------------|---------------------|----------|
| **Prozessisolation** | getrennte Adressräume + Schutzbits | ein Bug in einem Programm reißt das ganze System um |
| **`fork()`** | pro Prozess eigene Tabellen, Copy-on-Write | kein billiges Duplizieren eines Prozesses möglich |
| **`mmap()`** | Seiten bei Zugriff einlagern (Demand Paging) | keine datei- oder bedarfsgesteuerte Einblendung |

- **Prozessisolation** ist die Basis des Mehrbenutzer-Systems (G12.2, Motiv 1).
  Ohne die durch Seitentabellen erzwungene Trennung gäbe es keine Grenze zwischen
  Prozessen und keine Sicherheit.
- **`fork()`** erzeugt einen neuen Prozess als Kopie des alten. Dank **Copy-on-Write**
  (G12.6) wird dabei zunächst nichts kopiert – Eltern und Kind teilen die physischen
  Seiten lesend, und erst beim ersten Schreibzugriff legt ein Seitenfehler (G12.7)
  eine private Kopie an. Ohne MMU und Rechtebits ist dieser Trick unmöglich.
- **`mmap()`** blendet Dateien oder frischen Speicher in den Adressraum ein, ohne sie
  sofort zu laden – die Seiten kommen erst, wenn wirklich zugegriffen wird (Demand
  Paging, G12.2 Motiv 3). Das ganze Konzept lebt vom Seitenfehler als Auslöser.

Deshalb verlangt die RISC-V-Spezifikation für einen Linux-fähigen Kern ein
Übersetzungsschema wie **Sv32**, und deshalb war die MMU (Meilenstein M5) der
technische Höhepunkt unseres Prozessors. Welche **weiteren** Bausteine Linux über die
MMU hinaus fordert – privilegierte Modi, Timer, Interrupts –, behandelt
[Kapitel 18 – Linux-Anforderungen](18-linux-anforderungen.md) in Teil IV.

## G12.10 Zwei Prozesse, ein RAM – das große Bild

Fügen wir alles zusammen. Zwei Prozesse laufen gleichzeitig. Beide benutzen *dieselbe*
virtuelle Adresse `0x1_0000` – und beide meinen damit etwas völlig Verschiedenes, denn
jeder hat seine eigene Seitentabelle. Die MMU biegt ihre Zugriffe auf verschiedene
physische Seiten um. Nur eine einzige Seite (eine gemeinsame Bibliothek) teilen sie
sich physisch – und selbst dort mit nur-lesenden Rechten.

```mermaid
graph TD
  subgraph "Prozess A (eigener Adressraum)"
    VA1["VA 0x01_0000 (Code)"]
    VA2["VA 0x40_0000 (Daten)"]
    VA3["VA 0x70_0000 (libc)"]
  end
  subgraph "Prozess B (eigener Adressraum)"
    VB1["VA 0x01_0000 (Code)"]
    VB2["VA 0x40_0000 (Daten)"]
    VB3["VA 0x70_0000 (libc)"]
  end
  MMU["MMU + je eigene<br/>Seitentabelle pro Prozess"]
  VA1 --> MMU
  VA2 --> MMU
  VA3 --> MMU
  VB1 --> MMU
  VB2 --> MMU
  VB3 --> MMU
  subgraph "physischer RAM (EINER, gemeinsam)"
    PA1["phys. Seite #12<br/>A-Code"]
    PA2["phys. Seite #55<br/>A-Daten"]
    PB1["phys. Seite #30<br/>B-Code"]
    PB2["phys. Seite #71<br/>B-Daten"]
    SHARED["phys. Seite #99<br/>libc (geteilt, R-X)"]
  end
  MMU -->|A| PA1
  MMU -->|A| PA2
  MMU -->|B| PB1
  MMU -->|B| PB2
  MMU -->|A liest| SHARED
  MMU -->|B liest| SHARED
```

An diesem Bild lassen sich alle Kernaussagen des Kapitels ablesen:

- **Gleiche VA, verschiedene PA** (A und B mit `0x01_0000`) → *Abstraktion*: jeder
  glaubt, allein zu sein.
- **A kann B nicht adressieren**, weil A-s Tabelle keinen Eintrag auf B-s Seiten hat
  → *Isolation*.
- **Eine physische Seite, von beiden genutzt** (die `libc`) → *Verwaltung*: der RAM
  wird effizient geteilt, und zwar nur-lesend, damit keiner den anderen stört.

## G12.11 Zusammenfassung

- **Virtueller Speicher** trennt die Adresse, die ein Programm sieht (**virtuell**),
  vom echten Speicherort (**physisch**). Dazwischen übersetzt die **MMU** – bei jedem
  Zugriff, in Hardware.
- Drei Motive: **Isolation** (Prozesse voreinander schützen), **Abstraktion** (jeder
  Prozess sieht einen eigenen, zusammenhängenden Adressraum), **Verwaltung** (Paging,
  Teilen, mehr „Speicher" als physisch da).
- Übersetzt wird in **Seiten** (Blöcke, bei uns 4 KB), nicht in Bytes – sonst wäre die
  Tabelle so groß wie der Speicher. **Seitentabellen** bilden virtuelle auf physische
  Seiten ab; sie sind **mehrstufig** (ein Baum), damit leere Adressräume nichts kosten.
- **Schutzbits** (R/W/X, User/Supervisor) regeln, wer was mit einer Seite darf. Passt
  etwas nicht, gibt es einen **Seitenfehler (Page Fault)** – ein Trap, auf den das OS
  reagiert: Seite nachladen, Copy-on-Write auflösen oder den Prozess beenden.
- Ein **TLB** würde Übersetzungen cachen; unser Kern hat **keinen** – jeder Zugriff ist
  ein voller Walk. Für Lernziel und 27 MHz in Ordnung, als Optimierung notiert.
- **Linux braucht die MMU zwingend** – für Prozessisolation, `fork` (Copy-on-Write)
  und `mmap`. Deshalb war sie der technische Höhepunkt unseres Kerns.
- Die **Umsetzung** steht nebenan: Übersetzungsschema und Walker in
  [Kapitel 11](11-mmu-sv32.md), eine vollständige Beispielübersetzung in
  [Vertiefung V2](V2-mmu-walk-beispiel.md), der Verilog-Code in [K4](K4-code-mmu.md).

---

*Dieses Kapitel liefert die Konzept-Ebene; für die Hardware-Umsetzung weiter mit
[Kapitel 11 – Die Sv32-MMU](11-mmu-sv32.md).*
