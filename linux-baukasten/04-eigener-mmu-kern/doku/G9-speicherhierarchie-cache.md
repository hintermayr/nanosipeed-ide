# G9 – Speicherhierarchie und Caches

In [G5](G5-pipelining-timing.md) haben wir gesehen, dass eine CPU pro Takt nur so
viel Arbeit erledigen kann, wie die Kombinatorik zwischen zwei Taktflanken schafft.
Doch selbst die schnellste Pipeline steht still, wenn der nächste Befehl oder das
nächste Datenwort noch nicht da ist. Damit sind wir beim vielleicht wichtigsten
Engpass jedes modernen Rechners: **Der Prozessor ist schnell, der Speicher ist
langsam.** Dieses Kapitel erklärt, warum das so ist, mit welchem Trick echte
Prozessoren das Problem entschärfen (**Caches** und die **Speicherhierarchie**) –
und warum unser eigener Kern diesen Trick bewusst *nicht* benutzt.

Wie immer bleiben wir ehrlich: Unser RISC-V hat **(noch) keinen Cache**. Jeder
Befehl und jedes Datenwort geht direkt zum BRAM oder SDRAM. Das ist langsamer, aber
einfach und gut verifizierbar – und genau an diesem realen Faktum lässt sich zeigen,
*wozu* Caches überhaupt da sind.

## G9.1 Das Grundproblem: die Memory Wall

Prozessoren sind über Jahrzehnte viel schneller geworden – Taktraten stiegen, und
Pipelines erledigen mehrere Befehle gleichzeitig. Der Hauptspeicher (DRAM) wurde
zwar *größer*, aber kaum **schneller**: Die Zeit vom „Ich will dieses Wort" bis zum
„Hier ist es" (die **Latenz**) sank nur träge. Die Schere zwischen CPU-Tempo und
Speicher-Latenz klafft seit den 1980er-Jahren immer weiter auseinander. Man nennt
diesen Effekt die **Memory Wall** – die „Speichermauer", gegen die der Prozessor
rennt.

Das Kernproblem ist nicht die Bandbreite (wie *viele* Bytes pro Sekunde fließen),
sondern die **Latenz** (wie *lange* das erste Byte braucht). Ein moderner Kern
könnte in der Wartezeit auf *ein* DRAM-Wort hunderte Befehle ausführen – wenn er nur
etwas zu tun hätte.

📐 **Diagramm – die Schere (schematisch):**

```
   Leistung
   (log)
     │                                   CPU-Tempo ──►
     │                              ╱
     │                         ╱
     │                    ╱
     │               ╱                 ← die Lücke = "Memory Wall"
     │          ╱
     │     ╱          ____________________  DRAM-Latenz (fast flach)
     │___╱_______▁▁▁▁▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔
     └──────────────────────────────────────►  Jahr
```

Um die Größenordnungen zu begreifen, hilft ein Vergleich der **Zugriffszeiten**. Die
folgende Tabelle gibt typische Werte eines Desktop-Prozessors (nicht unseres Kerns –
dazu später). „Takte" meint: So viele CPU-Takte wartet der Prozessor im Mittel.

| Ebene | Typische Latenz | ≈ CPU-Takte | Menschlicher Maßstab* |
|-------|-----------------|-------------|------------------------|
| **Register** | < 1 ns | 0–1 | „jetzt sofort" (1 s) |
| **L1-Cache** | ~1 ns | ~3–4 | ein paar Sekunden |
| **L2-Cache** | ~4 ns | ~10–15 | eine halbe Minute |
| **L3-Cache** | ~15 ns | ~40–75 | ein paar Minuten |
| **DRAM (Hauptspeicher)** | ~60–100 ns | ~200–400 | **mehrere Stunden** |
| **SSD/Flash** | ~50–100 µs | ~100 000+ | **Wochen bis Monate** |
| **Festplatte (HDD)** | ~5–10 ms | ~10 Mio. | **Jahre** |

\* *Der „menschliche Maßstab" rechnet einen Register-Zugriff auf 1 Sekunde hoch,
damit die Verhältnisse fühlbar werden.* Die Botschaft: Zwischen Register und DRAM
liegen rund **zwei bis drei Zehnerpotenzen**, zwischen DRAM und Festplatte noch
einmal vier bis fünf. Ein einziger Hauptspeicherzugriff kostet so viel Zeit wie
*hunderte* Rechenschritte.

💡 **Warum ist schneller Speicher nicht einfach überall?** Weil schnell, groß und
billig **nicht gleichzeitig** zu haben sind. Ein schnelles SRAM-Bit (wie im Cache)
braucht 6 Transistoren und viel Chipfläche; ein DRAM-Bit nur 1 Transistor + 1
Kondensator (siehe [Kapitel 13](13-sdram.md)). Deshalb ist SRAM schnell aber klein
und teuer, DRAM langsam aber groß und günstig. Man *muss* mischen – und genau daraus
entsteht die Speicherhierarchie.

## G9.2 Warum Caches funktionieren: Lokalität

Wenn der Hauptspeicher so langsam ist, warum läuft dann überhaupt etwas flott? Weil
Programme sich **nicht zufällig** durch den Speicher bewegen. Sie zeigen zwei
regelhafte Muster, zusammen **Lokalität** (locality) genannt:

- **Zeitliche Lokalität** (temporal locality): Was gerade benutzt wurde, wird mit
  hoher Wahrscheinlichkeit **bald wieder** benutzt. Beispiel: die Zählvariable einer
  Schleife, die Rücksprungadresse, eine oft gerufene Funktion.
- **Räumliche Lokalität** (spatial locality): Was in der Nähe eines gerade benutzten
  Datums liegt, wird bald **auch** benutzt. Beispiel: das nächste Array-Element, der
  nächste Befehl (Programme laufen meist geradeaus), Felder einer Struktur.

📐 **Diagramm – beide Lokalitäten an einer Schleife:**

```
   for (i = 0; i < N; i++)        Zugriffe auf  summe  und  a[i]:
       summe += a[i];

   summe:   ●───●───●───●───●     ← immer dieselbe Adresse  (ZEITLICH)
   a[]:     ●─► ●─► ●─► ●─► ●     ← Nachbaradressen, der Reihe nach (RÄUMLICH)
            a0  a1  a2  a3  a4
```

Lokalität ist der ganze Grund, warum ein **kleiner, schneller** Speicher (der Cache)
den Großteil der Zugriffe abfangen kann, obwohl er nur einen winzigen Bruchteil des
Hauptspeichers fasst. Man hält schlicht die **zuletzt und am häufigsten** benutzten
Daten nah an der CPU. Weil Programme lokal sind, trifft dieser kleine Vorrat erstaun-
lich oft – echte Programme erreichen oft **über 90 %** Treffer im L1-Cache.

⚠️ **Lokalität ist eine Tendenz, keine Garantie.** Programme mit schlechtem Zugriffs-
muster (z. B. riesige Hash-Tabellen, zufällige Zeigerjagd durch den ganzen Speicher)
haben *wenig* Lokalität. Für sie bringt der Cache fast nichts, und man spürt die volle
DRAM-Latenz. Gute Programmierer *strukturieren* Daten bewusst lokal (z. B. Arrays
statt verketteter Listen), um dem Cache entgegenzukommen.

## G9.3 Cache-Grundlagen: Line, Hit und Miss

Ein **Cache** ist ein kleiner, schneller Zwischenspeicher (meist SRAM auf dem CPU-
Chip), der Kopien von Daten aus dem langsamen Hauptspeicher hält. Die CPU fragt
*immer zuerst* den Cache. Zwei Fälle:

- **Cache-Hit** (Treffer): Das gesuchte Wort ist im Cache → schnelle Antwort.
- **Cache-Miss** (Fehlzugriff): Es ist *nicht* da → der Cache muss es erst aus dem
  Hauptspeicher holen (langsam) und legt es dabei für nächste Mal ab.

Der Cache speichert **nicht einzelne Bytes**, sondern immer gleich einen ganzen
Block benachbarter Bytes: eine **Cache-Line** (Cache-Zeile), typisch **32 oder 64
Byte**. Das nutzt direkt die *räumliche* Lokalität: Holt die CPU ein Wort, kommen
dessen Nachbarn automatisch mit – und sind beim nächsten Zugriff schon da.

📐 **Diagramm – der Kerngedanke:**

```
   CPU  ──"will Adresse A"──►  ┌──────── CACHE ────────┐
                              │  schnell, klein (SRAM) │
                              │  hält ganze Cache-Lines│
                              └───────────┬────────────┘
                              Hit? ────────┤
                           ja │            │ nein (Miss)
                 ◄─ Daten ────┘            ▼
                                   ┌─── HAUPTSPEICHER ───┐
                                   │   langsam, groß     │
                                   │   (DRAM)            │
                                   └─────────────────────┘
                              Line laden ◄──┘  (und im Cache ablegen)
```

Der **Nutzen** eines Caches ist die *mittlere* Zugriffszeit. Mit Trefferquote `h`
(Anteil Hits), Hit-Zeit `t_hit` und Miss-Strafe `t_miss` gilt grob:

```
   mittlere Zugriffszeit  ≈  t_hit  +  (1 − h) × t_miss
```

Schon `h = 0,95` macht aus 200 langsamen Takten im Mittel nur noch wenige – *wenn*
die Trefferquote hoch ist. Deshalb dreht sich beim Cache-Design alles um ein Ziel:
die **Miss-Rate klein halten**.

## G9.4 Wohin kommt eine Line? Direct-mapped vs. assoziativ

Der Cache fasst viel weniger Lines als der Hauptspeicher Blöcke hat. Also muss eine
Regel festlegen: *An welchen Platz im Cache darf ein bestimmter Speicherblock?* Hier
gibt es drei Grundformen.

**Direct-mapped (direkt abgebildet).** Jeder Speicherblock hat **genau einen**
erlaubten Platz im Cache, bestimmt durch einen Teil seiner Adresse (den **Index**).
Einfach und schnell, aber unflexibel: Zwei oft benutzte Blöcke, die zufällig auf
denselben Index fallen, verdrängen sich dauernd (ein **Konflikt-Miss**).

**Voll-assoziativ.** Jeder Block darf an **jeden** Platz. Keine Konflikte, aber teuer:
Man muss *alle* Lines gleichzeitig vergleichen. In der Praxis nur für sehr kleine
Caches (z. B. TLBs) üblich.

**Mengen-assoziativ (set-associative).** Der Kompromiss und der Normalfall: Der Cache
ist in **Sätze (Sets)** geteilt; ein Block darf an einen *bestimmten Satz*, dort aber
an jede der `n` Lines (**`n`-fach assoziativ**, z. B. 4-fach). Wenige Vergleicher,
kaum Konflikte.

Für das Nachschlagen zerlegt die Hardware die Adresse in **drei Felder**:

| Feld | Zweck |
|------|-------|
| **Tag** | obere Adressbits – identifiziert, *welcher* Block gerade in der Line liegt |
| **Index** | mittlere Bits – wählt die Line (direct-mapped) bzw. den Satz |
| **Offset** | untere Bits – wählt das Byte *innerhalb* der Cache-Line |

📐 **Diagramm – Adresszerlegung (direct-mapped, Beispiel 32-Byte-Lines):**

```
        31                  10 9        5 4        0
       ┌──────────────────────┬──────────┬──────────┐
       │        Tag           │  Index   │  Offset  │
       └──────────────────────┴──────────┴──────────┘
          "welcher Block?"      "welche     "welches Byte
                                 Line?"       in der Line?"
```

### Ein kleines Beispiel (direct-mapped)

Nehmen wir einen Mini-Cache mit **4 Lines** zu je **16 Byte** (Offset = 4 Bit,
Index = 2 Bit). Die Line-Nummer eines Blocks ist `(Adresse / 16) mod 4`. Wir greifen
nacheinander auf diese Adressen zu:

| Zugriff | Adresse | Block (`Adr/16`) | Line (`mod 4`) | Ergebnis |
|---------|---------|------------------|----------------|----------|
| 1 | `0x0000` | 0 | 0 | **Miss** (Cache leer) → Line 0 ← Block 0 |
| 2 | `0x0004` | 0 | 0 | **Hit** (gleiche Line, nur anderes Byte) |
| 3 | `0x0040` | 4 | 0 | **Miss** (Block 4 will auch Line 0) → verdrängt Block 0 |
| 4 | `0x0000` | 0 | 0 | **Miss** (Block 0 wurde gerade verdrängt!) |
| 5 | `0x0010` | 1 | 1 | **Miss** → Line 1 ← Block 1 |

Zugriff 2 zeigt die **räumliche** Lokalität (Nachbarbyte gratis dabei). Die Zugriffe
3 und 4 zeigen den **Konflikt-Miss**: Block 0 und Block 4 konkurrieren um dieselbe
Line, obwohl der Rest des Caches leer ist. Ein 2-fach assoziativer Cache derselben
Größe hätte beide behalten können – das ist der ganze Punkt der Assoziativität.

## G9.5 Der Lookup-Ablauf Schritt für Schritt

So läuft ein Zugriff im direct-mapped Cache intern ab:

📐 **Diagramm – Cache-Lookup (direct-mapped):**

```mermaid
graph TD
    A["CPU-Adresse"] --> B["in Tag / Index / Offset zerlegen"]
    B --> C["Line[Index] auslesen:<br/>Valid-Bit, gespeicherter Tag, Daten"]
    C --> D{"Valid = 1<br/>UND<br/>Tag stimmt?"}
    D -->|"ja = HIT"| E["Byte per Offset<br/>auswählen → an CPU"]
    D -->|"nein = MISS"| F["ganze Line aus<br/>Hauptspeicher holen"]
    F --> G["Line speichern:<br/>Daten, Tag, Valid=1"]
    G --> E
```

Zu jeder Line gehören also nicht nur die Daten, sondern auch **Verwaltungsbits**:

- ein **Valid-Bit** (enthält diese Line überhaupt gültige Daten? – nach dem Reset:
  alles ungültig),
- der gespeicherte **Tag** (zu welchem Speicherblock gehören die Daten?),
- bei Write-Back (siehe G9.6) zusätzlich ein **Dirty-Bit**.

Ein Hit heißt: `Valid = 1` **und** gespeicherter Tag = Tag der Adresse. Sonst Miss.

## G9.6 Schreiben: Write-Through vs. Write-Back

Bisher ging es ums Lesen. Beim **Schreiben** entsteht eine neue Frage: Die CPU ändert
ein Wort im Cache – wann landet die Änderung im Hauptspeicher? Zwei Strategien:

| Strategie | Was passiert beim Schreiben | Eigenschaften |
|-----------|------------------------------|---------------|
| **Write-Through** | Cache **und** Hauptspeicher werden *sofort* beschrieben | einfach, Speicher immer aktuell; aber viel Bus-Verkehr |
| **Write-Back** | Nur der Cache wird geschrieben, die Line als **dirty** markiert; der Hauptspeicher wird erst beim **Verdrängen** der Line nachgezogen | wenig Bus-Verkehr (mehrere Schreibzugriffe auf dieselbe Line kosten nur einmal); aber komplexer, Speicher zeitweise *veraltet* |

📐 **Diagramm – der Unterschied:**

```
   WRITE-THROUGH:   CPU ─► [Cache] ─────► [Hauptspeicher]   (jedes Mal beides)

   WRITE-BACK:      CPU ─► [Cache (dirty)]   ...   Hauptspeicher wartet
                                   └──► [Hauptspeicher]  erst beim Verdrängen
```

Write-Back ist in modernen CPUs der Normalfall (wegen des geringeren Verkehrs). Dazu
gehört das **Dirty-Bit** pro Line: Es merkt sich, ob die Line *verändert* wurde. Nur
eine dirty Line muss beim Verdrängen zurückgeschrieben werden; eine saubere Line darf
man einfach überschreiben.

⚠️ **Cache-Kohärenz – das Folgeproblem.** Sobald es *mehrere* Caches gibt (mehrere
CPU-Kerne) oder andere Schreiber am Speicher (DMA, Peripherie), können Kopien
desselben Datums **auseinanderlaufen**: Kern A hat den neuen Wert in seinem Cache,
Kern B sieht noch den alten im Speicher. Das zu verhindern (**Cache-Kohärenz**) ist
eines der schwierigsten Themen der Rechnerarchitektur – und ein starkes Argument
*gegen* voreilige Caches in einem Lernprojekt.

## G9.7 Ersetzungsstrategie: Wen wirft man raus? (LRU)

Bei assoziativen Caches passen mehrere Blöcke in denselben Satz. Ist der Satz voll
und ein neuer Block kommt, muss **eine** vorhandene Line weichen. *Welche?* Darüber
entscheidet die **Ersetzungsstrategie** (replacement policy):

- **LRU (Least Recently Used):** Wirf die Line raus, die am **längsten nicht** benutzt
  wurde. Ruht auf der zeitlichen Lokalität: Was lange ungenutzt war, wird vermutlich
  auch künftig nicht gebraucht. In der Praxis die beste einfache Wahl – aber exaktes
  LRU ist bei hoher Assoziativität aufwendig, daher nutzt Hardware oft **Pseudo-LRU**
  (eine billige Näherung).
- **FIFO:** Wirf die am längsten *anwesende* Line raus (unabhängig von Nutzung).
  Einfacher, aber schlechter.
- **Random:** Wirf eine zufällige Line raus. Überraschend brauchbar und fast gratis.

💡 **Bei direct-mapped gibt es keine Wahl.** Jeder Block hat nur *einen* erlaubten
Platz – ist er belegt, wird dieser eine verdrängt, fertig. Eine Ersetzungsstrategie
braucht man erst ab 2-fach Assoziativität, wo es mehrere Kandidaten gibt.

📐 **Diagramm – LRU in einem 4-fach-Satz:**

```
   Satz (4 Lines), geordnet nach letzter Nutzung:

   zuletzt benutzt  ──────────────────►  am längsten ungenutzt
      [ C ]      [ A ]      [ D ]      [ B ]
                                         ▲
                                         └─ bei Bedarf: DIESE fliegt raus (LRU)

   Nach Zugriff auf B rutscht B ganz nach vorn:
      [ B ]      [ C ]      [ A ]      [ D ]
```

## G9.8 Die Speicherhierarchie als Ganzes

Ein einziger Cache ist bereits mehr als nichts – aber echte Systeme stapeln **mehrere
Ebenen**. Das Prinzip ist immer dasselbe und wunderbar einfach:

> **Jede Ebene ist ein Cache für die Ebene darunter.**

Von der CPU nach außen wird jede Ebene *größer* und *langsamer*. L1 fängt die meisten
Zugriffe ab; was L1 verfehlt, versucht L2; dann L3; erst dann der Hauptspeicher; und
die Festplatte ist am Ende ein (sehr langsamer) „Cache" für alles, inklusive des
ausgelagerten Teils des Hauptspeichers.

📐 **Diagramm – die Hierarchie-Pyramide (mit Größenordnungen):**

```
                     ▲ schneller, kleiner, teurer / Bit
                    ╱ ╲
                   ╱Reg╲        32 Register     < 1 ns      (im Rechenwerk)
                  ╱─────╲
                 ╱  L1   ╲      ~32–64 KB       ~1 ns       (pro Kern)
                ╱─────────╲
               ╱    L2     ╲    ~256 KB–1 MB    ~4 ns       (pro Kern)
              ╱─────────────╲
             ╱      L3       ╲  ~8–32 MB        ~15 ns      (geteilt)
            ╱─────────────────╲
           ╱   Hauptspeicher   ╲ ~8–64 GB       ~80 ns      (DRAM)
          ╱─────────────────────╲
         ╱    SSD / Festplatte    ╲ ~TB          ~50 µs–10 ms
        ╱───────────────────────────╲
                     ▼ langsamer, größer, billiger / Bit
```

💡 **Die Hierarchie ist eine Illusionsmaschine.** Für den Programmierer *sieht* es
aus, als gäbe es einen einzigen, riesigen Speicher, der fast so schnell ist wie der
L1-Cache. In Wahrheit arbeiten die Ebenen im Hintergrund zusammen, um den langsamen,
großen Speicher *meistens* so schnell erscheinen zu lassen wie den kleinen. Diese
„schnell und groß zugleich"-Illusion ist eine der wichtigsten Ideen der ganzen
Rechnerarchitektur.

## G9.9 Ehrlicher Projektbezug: Unser Kern hat (noch) keinen Cache

Jetzt die Wahrheit über unseren eigenen RISC-V: **Er hat keinen Cache – weder für
Befehle noch für Daten.** Jeder einzelne Befehlsabruf (Fetch) und jeder Lade-/
Speicherzugriff (Load/Store) geht **direkt** an den Speicher – an das On-Chip-BRAM
oder, für den großen Adressbereich, an das SDRAM über unseren eigenen Controller
([Kapitel 13](13-sdram.md)).

```
   ┌──── Echte CPU (mit Caches) ────┐      ┌──── Unser Kern ────┐
   │                                │      │                    │
   │  Kern ─► L1 ─► L2 ─► DRAM      │      │  Kern ──────► BRAM │
   │          (meist Hit, schnell)  │      │          / SDRAM   │
   │                                │      │   jeder Zugriff voll│
   └────────────────────────────────┘      └────────────────────┘
```

Das hat klare **Konsequenzen** – ehrlich benannt:

| Aspekt | Ohne Cache (unser Kern) |
|--------|--------------------------|
| **Bauaufwand** | gering – kein Tag-Speicher, keine Ersetzung, kein Dirty-/Valid-Buchführung |
| **Verifikation** | einfach – jeder Zugriff ist *direkt* nachvollziehbar, kein verborgener Cache-Zustand |
| **Kohärenz** | kein Problem – es gibt nur eine einzige Sicht auf den Speicher |
| **Geschwindigkeit** | langsamer – jeder Befehl zahlt die volle Speicherlatenz, besonders beim SDRAM |

Bei **27 MHz** Takt und dem Lernziel dieses Projekts ist das **völlig in Ordnung**.
Der Zweck ist, einen *verständlichen, korrekten* Prozessor zu bauen, nicht einen
schnellen. Ein Cache würde den Kern deutlich komplizierter machen (eigener Speicher,
eigene FSM, Kohärenz-Überlegungen, neue Fehlerquellen) – Aufwand, der dem Lernziel
nicht dient. Dieselbe Haltung wie bei „mehrzyklig statt Pipeline" aus [G5](G5-pipelining-timing.md):
**Einfachheit und Korrektheit vor Geschwindigkeit.**

🔧 **Reale Projektnotiz – kein I-Cache, also kein `fence.i` nötig.** Es gibt in
RISC-V den Befehl `fence.i` (aus der Erweiterung **Zifencei**). Er sorgt dafür, dass
frisch *geschriebener* Code auch wirklich ausgeführt wird – nötig genau dann, wenn
ein **Instruction-Cache** eine *alte* Kopie des Codes hält, nachdem der Datenpfad den
Speicher schon geändert hat (klassisch beim Nachladen oder Selbstmodifizieren von
Code). Weil unser Kern **keinen I-Cache** hat, kann diese Abweichung gar nicht
entstehen: Der nächste Fetch liest *immer* den aktuellen Speicherinhalt. Darum
braucht unsere SBI-Firmware **kein `fence.i`/Zifencei** – ein konkretes Beispiel
dafür, wie das Weglassen des Caches das System *vereinfacht*, nicht nur verlangsamt.

📐 **Ausblick – wo ein Cache ansetzen würde:**

```
   Heute:   Fetch ──────────────────────────► SDRAM   (voll, jeder Befehl)

   Mit I-Cache (mögliche Erweiterung):
            Fetch ─► [ I-Cache ] ─(Miss)─► SDRAM
                      meist Hit ↑
                      (Schleifen laufen aus dem schnellen Cache)
```

Der naheliegendste erste Schritt wäre ein kleiner **Instruction-Cache (I-Cache)**.
Gerade Schleifen – wo dieselben wenigen Befehle tausendfach aus dem SDRAM geholt
werden – würden massiv profitieren, weil die *zeitliche* Lokalität von Code sehr hoch
ist. Das bliebe ein eigenständiges, nicht kleines Teilprojekt (inklusive `fence.i`,
sobald Code sich ändern kann) und ist als mögliche Erweiterung im Ausblick
[Kapitel 21](21-debugging-ausblick.md) notiert. Stand heute: bewusst nicht gebaut.

## G9.10 Cache ≠ MMU: zwei getrennte Dinge

Ein verbreiteter Denkfehler: Cache und **MMU** (Memory Management Unit) in einen Topf
zu werfen, weil beide „irgendwas mit Adressen und Speicher" tun. Sie lösen aber
**völlig verschiedene Probleme**:

| | **MMU** | **Cache** |
|--|---------|-----------|
| **Aufgabe** | Adressen **übersetzen** (virtuell → physisch) | Zugriffe **beschleunigen** |
| **Motiv** | Schutz & Isolation (jeder Prozess ein eigener Adressraum) | Latenz verstecken (Memory Wall) |
| **Wirkung aufs Ergebnis** | ändert *welche* physische Adresse getroffen wird | ändert nur *wie schnell* – das Datum ist dasselbe |
| **Lässt man es weg…** | …gibt es keinen virtuellen Speicher/Schutz | …läuft alles korrekt, nur langsamer |

Man kann beides **unabhängig** haben: eine MMU ohne Cache (unser Fall – wir *haben*
eine Sv32-MMU, siehe [Kapitel 11](11-mmu-sv32.md) und den Code-Durchgang
[K4](K4-code-mmu.md), aber *keinen* Cache) oder einen Cache ohne MMU. Dass eine CPU
beides besitzt, heißt nicht, dass es dasselbe ist.

💡 **Wie greifen sie zusammen?** In großen CPUs stehen MMU und Cache *hintereinander*
im Zugriffspfad: Erst übersetzt die MMU die virtuelle in eine physische Adresse (und
nutzt dafür ihren *eigenen* kleinen Cache, den **TLB** – Translation Lookaside Buffer),
dann schaut der Datencache mit dieser Adresse nach. Zwei getrennte Beschleuniger, die
nacheinander arbeiten: der TLB beschleunigt das *Übersetzen*, der Cache das *Holen*.

## G9.11 Zusammenfassung

- Die **Memory Wall**: CPUs wurden viel schneller, die DRAM-**Latenz** kaum. Ein
  Hauptspeicherzugriff kostet hunderte CPU-Takte – schneller Speicher ist nur klein
  und teuer zu haben.
- **Lokalität** (zeitlich + räumlich) ist der Grund, warum ein kleiner schneller
  Speicher viele Zugriffe abfangen kann – echte Programme treffen oft > 90 %.
- Ein **Cache** hält **Cache-Lines** (32/64 Byte) nah an der CPU: **Hit** = schnell,
  **Miss** = aus dem Hauptspeicher nachladen. Adresse = **Tag / Index / Offset**.
- Platzierung: **direct-mapped** (einfach, Konflikte) ↔ **assoziativ** (flexibel,
  teurer). Schreiben: **Write-Through** ↔ **Write-Back** (+ Dirty-Bit). Verdrängen:
  **LRU** & Co.
- Die **Speicherhierarchie** (Register → L1 → L2 → L3 → DRAM → Disk) folgt einem
  Prinzip: *jede Ebene cached die darunter* – und erzeugt die Illusion „schnell und
  groß zugleich".
- **Ehrlicher Projektbezug:** Unser Kern hat **keinen Cache** – jeder Befehl/
  Datenzugriff geht direkt zu BRAM/SDRAM. Das ist langsamer, aber einfach zu bauen
  und zu verifizieren; bei 27 MHz und diesem Lernziel völlig in Ordnung. Weil es
  keinen I-Cache gibt, braucht die SBI-Firmware **kein `fence.i`/Zifencei**. Ein
  I-Cache wäre eine mögliche Erweiterung ([Kapitel 21](21-debugging-ausblick.md)).
- **Cache ≠ MMU:** Die MMU *übersetzt* Adressen (Schutz), der Cache *beschleunigt*
  (Latenz) – getrennte Dinge (siehe [K4](K4-code-mmu.md)).

---

*Weiter mit [Kapitel 21 – Debugging und Ausblick](21-debugging-ausblick.md) für die
möglichen Erweiterungen – oder zurück zum Code-Durchgang der MMU in
[K4](K4-code-mmu.md).*
