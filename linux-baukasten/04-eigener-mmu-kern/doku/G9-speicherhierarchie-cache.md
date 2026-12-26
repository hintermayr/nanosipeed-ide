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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 310" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="70.0" y1="270.0" x2="70.0" y2="34.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="70.0,34.0 73.8,41.0 66.2,41.0" fill="#3a5a8c"/>
  <line x1="70.0" y1="270.0" x2="624.0" y2="270.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="624.0,270.0 617.0,273.8 617.0,266.2" fill="#3a5a8c"/>
  <text x="74.0" y="30.0" text-anchor="start" fill="#10233f" font-size="11">Leistung (log)</text>
  <text x="618.0" y="290.0" text-anchor="end" fill="#10233f" font-size="11">Jahr &#8594;</text>
  <polyline points="90,262 200,244 320,206 430,146 520,92 600,52" fill="none" stroke="#b23b3b" stroke-width="2.2"/>
  <text x="596.0" y="44.0" text-anchor="end" fill="#b23b3b" font-size="11">CPU-Tempo</text>
  <polyline points="90,252 250,242 430,230 600,220" fill="none" stroke="#3a5a8c" stroke-width="2.2"/>
  <text x="596.0" y="236.0" text-anchor="end" fill="#3a5a8c" font-size="11">DRAM-Latenz (fast flach)</text>
  <line x1="520.0" y1="96.0" x2="520.0" y2="214.0" stroke="#2e7d32" stroke-width="1.6" stroke-dasharray="5,4"/>
  <line x1="520.0" y1="150.0" x2="520.0" y2="98.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="520.0,98.0 523.8,105.0 516.2,105.0" fill="#2e7d32"/>
  <line x1="520.0" y1="160.0" x2="520.0" y2="212.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="520.0,212.0 516.2,205.0 523.8,205.0" fill="#2e7d32"/>
  <text x="512.0" y="150.0" text-anchor="end" fill="#2e7d32" font-size="11">die Lücke = &#8222;Memory Wall&#8220;</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 205" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="30.0" y="26.0" width="250.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="42.0" y="48.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">for (i = 0 &#8230; N-1)</text>
  <text x="42.0" y="68.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">    summe += a[i];</text>
  <text x="320.0" y="42.0" text-anchor="start" fill="#10233f" font-size="11">Zugriffe auf summe und a[i]:</text>
  <text x="40.0" y="112.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">summe:</text>
  <line x1="150.0" y1="108.0" x2="350.0" y2="108.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="150.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="200.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="250.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="300.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="350.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <text x="366.0" y="112.0" text-anchor="start" fill="#b23b3b" font-size="10">immer dieselbe Adresse (ZEITLICH)</text>
  <text x="40.0" y="162.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">a[]:</text>
  <line x1="156.0" y1="158.0" x2="184.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="184.0,158.0 177.0,161.8 177.0,154.2" fill="#2e7d32"/>
  <circle cx="150.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="206.0" y1="158.0" x2="234.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="234.0,158.0 227.0,161.8 227.0,154.2" fill="#2e7d32"/>
  <circle cx="200.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="256.0" y1="158.0" x2="284.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="284.0,158.0 277.0,161.8 277.0,154.2" fill="#2e7d32"/>
  <circle cx="250.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="306.0" y1="158.0" x2="334.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="334.0,158.0 327.0,161.8 327.0,154.2" fill="#2e7d32"/>
  <circle cx="300.0" cy="158.0" r="4" fill="#2e7d32"/>
  <circle cx="350.0" cy="158.0" r="4" fill="#2e7d32"/>
  <text x="150.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a0</text>
  <text x="200.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a1</text>
  <text x="250.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a2</text>
  <text x="300.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a3</text>
  <text x="350.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a4</text>
  <text x="366.0" y="162.0" text-anchor="start" fill="#2e7d32" font-size="10">Nachbaradressen, der Reihe nach (RÄUMLICH)</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 320" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="40.0" y="130.0" width="90.0" height="50.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="85.0" y="160.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CPU</text>
  <rect x="250.0" y="70.0" width="240.0" height="110.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="370.0" y="96.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CACHE</text>
  <text x="370.0" y="116.0" text-anchor="middle" fill="#10233f" font-size="10">schnell, klein (SRAM)</text>
  <text x="370.0" y="134.0" text-anchor="middle" fill="#10233f" font-size="10">hält ganze Cache-Lines</text>
  <line x1="130.0" y1="148.0" x2="250.0" y2="120.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="250.0,120.0 244.0,125.3 242.3,117.9" fill="#3a5a8c"/>
  <text x="190.0" y="112.0" text-anchor="middle" fill="#10233f" font-size="9">will Adresse A</text>
  <line x1="250.0" y1="150.0" x2="130.0" y2="166.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="130.0,166.0 136.5,161.3 137.5,168.9" fill="#2e7d32"/>
  <text x="190.0" y="182.0" text-anchor="middle" fill="#2e7d32" font-size="9">Hit: schnell zurück</text>
  <rect x="250.0" y="250.0" width="240.0" height="56.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="370.0" y="275.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">HAUPTSPEICHER</text>
  <text x="370.0" y="293.0" text-anchor="middle" fill="#10233f" font-size="10">langsam, groß (DRAM)</text>
  <line x1="340.0" y1="180.0" x2="340.0" y2="250.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="340.0,250.0 336.2,243.0 343.8,243.0" fill="#b23b3b"/>
  <text x="348.0" y="218.0" text-anchor="start" fill="#b23b3b" font-size="9">Miss: Line holen</text>
  <line x1="410.0" y1="250.0" x2="410.0" y2="180.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="410.0,180.0 413.8,187.0 406.2,187.0" fill="#3a5a8c"/>
  <text x="418.0" y="218.0" text-anchor="start" fill="#10233f" font-size="9">Line ablegen</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 140" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="70.0" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">31</text>
  <text x="406.9" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">10|9</text>
  <text x="483.4" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">5|4</text>
  <text x="560.0" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">0</text>
  <rect x="70.0" y="50.0" width="336.9" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="238.4" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Tag</text>
  <text x="238.4" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">obere Bits: welcher Block?</text>
  <rect x="406.9" y="50.0" width="76.6" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="445.2" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Index</text>
  <text x="445.2" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">mittlere: welche Line / welcher Satz?</text>
  <rect x="483.4" y="50.0" width="76.6" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="521.7" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Offset</text>
  <text x="521.7" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">untere: welches Byte in der Line?</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 456" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="240.0" y="20.0" width="200.0" height="38.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="43.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CPU-Adresse</text>
  <line x1="340.0" y1="58.0" x2="340.0" y2="76.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,76.0 336.2,69.0 343.8,69.0" fill="#3a5a8c"/>
  <rect x="220.0" y="78.0" width="240.0" height="38.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="101.0" text-anchor="middle" fill="#10233f" font-size="12">in Tag / Index / Offset zerlegen</text>
  <line x1="340.0" y1="116.0" x2="340.0" y2="134.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,134.0 336.2,127.0 343.8,127.0" fill="#3a5a8c"/>
  <rect x="200.0" y="136.0" width="280.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="158.0" text-anchor="middle" fill="#10233f" font-size="12">Line[Index] auslesen:</text>
  <text x="340.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="10">Valid-Bit, gespeicherter Tag, Daten</text>
  <line x1="340.0" y1="184.0" x2="340.0" y2="206.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,206.0 336.2,199.0 343.8,199.0" fill="#3a5a8c"/>
  <polygon points="340.0,206.0 470.0,252.0 340.0,298.0 210.0,252.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="248.0" text-anchor="middle" fill="#10233f" font-size="11">Valid = 1 UND</text>
  <text x="340.0" y="264.0" text-anchor="middle" fill="#10233f" font-size="11">Tag stimmt?</text>
  <line x1="210.0" y1="252.0" x2="120.0" y2="320.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="120.0,320.0 123.3,312.7 127.9,318.8" fill="#2e7d32"/>
  <text x="150.0" y="290.0" text-anchor="middle" fill="#2e7d32" font-size="10">ja = HIT</text>
  <line x1="470.0" y1="252.0" x2="540.0" y2="320.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="540.0,320.0 532.3,317.9 537.6,312.4" fill="#b23b3b"/>
  <text x="520.0" y="290.0" text-anchor="middle" fill="#b23b3b" font-size="10">nein = MISS</text>
  <rect x="30.0" y="322.0" width="200.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="130.0" y="344.0" text-anchor="middle" fill="#10233f" font-size="12">Byte per Offset</text>
  <text x="130.0" y="360.0" text-anchor="middle" fill="#10233f" font-size="10">auswählen &#8594; an CPU</text>
  <rect x="430.0" y="322.0" width="220.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="344.0" text-anchor="middle" fill="#10233f" font-size="12">ganze Line aus</text>
  <text x="540.0" y="360.0" text-anchor="middle" fill="#10233f" font-size="10">Hauptspeicher holen</text>
  <line x1="540.0" y1="370.0" x2="540.0" y2="392.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="540.0,392.0 536.2,385.0 543.8,385.0" fill="#3a5a8c"/>
  <rect x="430.0" y="394.0" width="220.0" height="46.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="415.0" text-anchor="middle" fill="#10233f" font-size="12">Line speichern:</text>
  <text x="540.0" y="431.0" text-anchor="middle" fill="#10233f" font-size="10">Daten, Tag, Valid=1</text>
  <path d="M430,417 L250,417 L250,360 L230,352" fill="none" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="248.0" y1="356.0" x2="230.0" y2="348.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="230.0,348.0 238.0,347.3 234.9,354.4" fill="#3a5a8c"/>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="40.0" y="48.0" text-anchor="start" fill="#1a3a6b" font-size="12" font-weight="bold">WRITE-THROUGH</text>
  <rect x="40.0" y="58.0" width="70.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">CPU</text>
  <line x1="110.0" y1="78.0" x2="158.0" y2="78.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="158.0,78.0 151.0,81.8 151.0,74.2" fill="#3a5a8c"/>
  <rect x="160.0" y="58.0" width="90.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="205.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">Cache</text>
  <line x1="250.0" y1="78.0" x2="298.0" y2="78.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="298.0,78.0 291.0,81.8 291.0,74.2" fill="#3a5a8c"/>
  <rect x="300.0" y="58.0" width="150.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="375.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">Hauptspeicher</text>
  <text x="466.0" y="82.0" text-anchor="start" fill="#3a5a8c" font-size="10">jedes Mal beides sofort</text>
  <text x="40.0" y="148.0" text-anchor="start" fill="#1a3a6b" font-size="12" font-weight="bold">WRITE-BACK</text>
  <rect x="40.0" y="158.0" width="70.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75.0" y="183.0" text-anchor="middle" fill="#10233f" font-size="12">CPU</text>
  <line x1="110.0" y1="178.0" x2="158.0" y2="178.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="158.0,178.0 151.0,181.8 151.0,174.2" fill="#3a5a8c"/>
  <rect x="160.0" y="158.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#b23b3b" stroke-width="1.8"/>
  <text x="220.0" y="183.0" text-anchor="middle" fill="#b23b3b" font-size="12">Cache (dirty)</text>
  <line x1="280.0" y1="178.0" x2="338.0" y2="178.0" stroke="#3a5a8c" stroke-width="1.6" stroke-dasharray="5,4"/>
  <polygon points="338.0,178.0 331.0,181.8 331.0,174.2" fill="#3a5a8c"/>
  <rect x="340.0" y="158.0" width="150.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="415.0" y="183.0" text-anchor="middle" fill="#10233f" font-size="12">Hauptspeicher</text>
  <text x="310.0" y="215.0" text-anchor="middle" fill="#b23b3b" font-size="9">erst beim Verdrängen</text>
  <text x="506.0" y="182.0" text-anchor="start" fill="#3a5a8c" font-size="10">wenig Bus-Verkehr</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="340.0" y="28.0" text-anchor="middle" fill="#10233f" font-size="11">Satz (4 Lines), geordnet nach letzter Nutzung</text>
  <text x="120.0" y="52.0" text-anchor="start" fill="#3a5a8c" font-size="10">zuletzt benutzt</text>
  <text x="620.0" y="52.0" text-anchor="end" fill="#3a5a8c" font-size="10">am längsten ungenutzt</text>
  <line x1="90.0" y1="60.0" x2="630.0" y2="60.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="630.0,60.0 623.0,63.8 623.0,56.2" fill="#3a5a8c"/>
  <rect x="110.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="160.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">C</text>
  <rect x="250.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="300.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">A</text>
  <rect x="390.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">D</text>
  <rect x="530.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#b23b3b" stroke-width="1.8"/>
  <text x="580.0" y="102.0" text-anchor="middle" fill="#b23b3b" font-size="12" font-weight="bold">B</text>
  <text x="580.0" y="138.0" text-anchor="end" fill="#b23b3b" font-size="10">bei Bedarf: diese raus (LRU)</text>
  <line x1="580.0" y1="134.0" x2="580.0" y2="120.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="580.0,120.0 583.8,127.0 576.2,127.0" fill="#b23b3b"/>
  <text x="340.0" y="170.0" text-anchor="middle" fill="#10233f" font-size="11">Nach Zugriff auf B rutscht B ganz nach vorn:</text>
  <rect x="110.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#2e7d32" stroke-width="1.8"/>
  <text x="160.0" y="210.0" text-anchor="middle" fill="#2e7d32" font-size="12" font-weight="bold">B</text>
  <rect x="250.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="300.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">C</text>
  <rect x="390.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">A</text>
  <rect x="530.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="580.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">D</text>
</svg>

## G9.8 Die Speicherhierarchie als Ganzes

Ein einziger Cache ist bereits mehr als nichts – aber echte Systeme stapeln **mehrere
Ebenen**. Das Prinzip ist immer dasselbe und wunderbar einfach:

> **Jede Ebene ist ein Cache für die Ebene darunter.**

Von der CPU nach außen wird jede Ebene *größer* und *langsamer*. L1 fängt die meisten
Zugriffe ab; was L1 verfehlt, versucht L2; dann L3; erst dann der Hauptspeicher; und
die Festplatte ist am Ende ein (sehr langsamer) „Cache" für alles, inklusive des
ausgelagerten Teils des Hauptspeichers.

📐 **Diagramm – die Hierarchie-Pyramide (mit Größenordnungen):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 376" font-family="DejaVu Sans, Arial" font-size="12">
  <polygon points="250.0,30.0 242.0,46.0 258.0,46.0" fill="#b23b3b"/>
  <text x="250.0" y="22.0" text-anchor="middle" fill="#b23b3b" font-size="12">schneller, kleiner, teurer / Bit</text>
  <polygon points="250.0,48.0 218.0,87.0 282.0,87.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="72.0" text-anchor="middle" fill="#10233f" font-size="11">Register</text>
  <line x1="270.0" y1="68.0" x2="455.0" y2="68.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="270.0" cy="68.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="72.0" text-anchor="start" fill="#10233f" font-size="10">32 Register  &#183;  unter 1 ns  &#183;  (im Rechenwerk)</text>
  <polygon points="218.0,89.0 282.0,89.0 313.0,133.0 187.0,133.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="114.0" text-anchor="middle" fill="#10233f" font-size="11">L1</text>
  <line x1="298.0" y1="110.0" x2="455.0" y2="110.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="298.0" cy="110.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="114.0" text-anchor="start" fill="#10233f" font-size="10">~32&#8211;64 KB  &#183;  ~1 ns  &#183;  (pro Kern)</text>
  <polygon points="187.0,135.0 313.0,135.0 345.0,180.0 155.0,180.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="160.0" text-anchor="middle" fill="#10233f" font-size="11">L2</text>
  <line x1="329.0" y1="156.0" x2="455.0" y2="156.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="329.0" cy="156.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="160.0" text-anchor="start" fill="#10233f" font-size="10">~256 KB&#8211;1 MB  &#183;  ~4 ns  &#183;  (pro Kern)</text>
  <polygon points="155.0,182.0 345.0,182.0 377.0,227.0 123.0,227.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="206.0" text-anchor="middle" fill="#10233f" font-size="11">L3</text>
  <line x1="361.0" y1="202.0" x2="455.0" y2="202.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="361.0" cy="202.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="206.0" text-anchor="start" fill="#10233f" font-size="10">~8&#8211;32 MB  &#183;  ~15 ns  &#183;  (geteilt)</text>
  <polygon points="123.0,229.0 377.0,229.0 408.0,273.0 92.0,273.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="253.0" text-anchor="middle" fill="#10233f" font-size="11">Hauptspeicher</text>
  <line x1="393.0" y1="249.0" x2="455.0" y2="249.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="393.0" cy="249.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="253.0" text-anchor="start" fill="#10233f" font-size="10">~8&#8211;64 GB  &#183;  ~80 ns  &#183;  (DRAM)</text>
  <polygon points="92.0,275.0 408.0,275.0 440.0,320.0 60.0,320.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="300.0" text-anchor="middle" fill="#10233f" font-size="11">SSD / Festplatte</text>
  <line x1="424.0" y1="296.0" x2="455.0" y2="296.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="424.0" cy="296.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="300.0" text-anchor="start" fill="#10233f" font-size="10">~TB  &#183;  ~50 µs&#8211;10 ms</text>
  <polygon points="250.0,338.0 242.0,322.0 258.0,322.0" fill="#2e7d32"/>
  <text x="250.0" y="356.0" text-anchor="middle" fill="#2e7d32" font-size="12">langsamer, größer, billiger / Bit</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="30.0" y="40.0" width="300.0" height="170.0" fill="none" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="180.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Echte CPU (mit Caches)</text>
  <rect x="45.0" y="110.0" width="60.0" height="36.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="75.0" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">Kern</text>
  <rect x="120.0" y="110.0" width="45.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="142.5" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">L1</text>
  <line x1="105.0" y1="128.0" x2="120.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="120.0,128.0 113.0,131.8 113.0,124.2" fill="#3a5a8c"/>
  <rect x="185.0" y="110.0" width="45.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="207.5" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">L2</text>
  <line x1="165.0" y1="128.0" x2="185.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="185.0,128.0 178.0,131.8 178.0,124.2" fill="#3a5a8c"/>
  <rect x="250.0" y="110.0" width="70.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="285.0" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">DRAM</text>
  <line x1="230.0" y1="128.0" x2="250.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="250.0,128.0 243.0,131.8 243.0,124.2" fill="#3a5a8c"/>
  <text x="180.0" y="172.0" text-anchor="middle" fill="#2e7d32" font-size="10">meist Hit, schnell</text>
  <rect x="350.0" y="40.0" width="300.0" height="170.0" fill="none" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Unser Kern</text>
  <rect x="378.0" y="112.0" width="70.0" height="36.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="413.0" y="135.0" text-anchor="middle" fill="#10233f" font-size="11">Kern</text>
  <line x1="448.0" y1="130.0" x2="518.0" y2="130.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="518.0,130.0 511.0,133.8 511.0,126.2" fill="#3a5a8c"/>
  <rect x="520.0" y="106.0" width="110.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="575.0" y="126.0" text-anchor="middle" fill="#10233f" font-size="11">BRAM / SDRAM</text>
  <text x="575.0" y="144.0" text-anchor="middle" fill="#10233f" font-size="9">(kein Cache)</text>
  <text x="500.0" y="180.0" text-anchor="middle" fill="#b23b3b" font-size="10">jeder Zugriff zahlt die volle Latenz</text>
</svg>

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

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="40.0" y="36.0" text-anchor="start" fill="#10233f" font-size="12" font-weight="bold">Heute:</text>
  <rect x="60.0" y="44.0" width="90.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="105.0" y="69.0" text-anchor="middle" fill="#10233f" font-size="12">Fetch</text>
  <line x1="150.0" y1="64.0" x2="418.0" y2="64.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="418.0,64.0 411.0,67.8 411.0,60.2" fill="#b23b3b"/>
  <text x="284.0" y="54.0" text-anchor="middle" fill="#b23b3b" font-size="10">voll &#8211; jeder Befehl</text>
  <rect x="420.0" y="44.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="480.0" y="69.0" text-anchor="middle" fill="#10233f" font-size="12">SDRAM</text>
  <text x="40.0" y="128.0" text-anchor="start" fill="#10233f" font-size="12" font-weight="bold">Mit I-Cache:</text>
  <rect x="60.0" y="136.0" width="90.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="105.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">Fetch</text>
  <line x1="150.0" y1="156.0" x2="228.0" y2="156.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="228.0,156.0 221.0,159.8 221.0,152.2" fill="#3a5a8c"/>
  <rect x="230.0" y="136.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="290.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">I-Cache</text>
  <text x="290.0" y="126.0" text-anchor="middle" fill="#2e7d32" font-size="10">meist Hit (Schleifen)</text>
  <line x1="350.0" y1="156.0" x2="478.0" y2="156.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="478.0,156.0 471.0,159.8 471.0,152.2" fill="#b23b3b"/>
  <text x="414.0" y="146.0" text-anchor="middle" fill="#b23b3b" font-size="10">Miss</text>
  <rect x="480.0" y="136.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">SDRAM</text>
</svg>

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
