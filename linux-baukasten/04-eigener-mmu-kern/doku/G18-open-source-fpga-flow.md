# G18 – Der Open-Source-FPGA-Flow: yosys, nextpnr, apicula

In [Kapitel 4](04-toolchain.md) haben wir die Werkzeuge *benannt* und gezeigt, mit
welchen Befehlen man sie bedient. Dieses Grundlagen-Kapitel geht eine Ebene tiefer:
Es erklärt, **wie** ein offener FPGA-Build-Flow eigentlich arbeitet, **warum** er für
Gowin-Chips überhaupt in dieser Form existiert, und **was** dabei im Inneren
geschieht, wenn aus unseren `.v`-Dateien am Ende eine `.fs`-Bitstream-Datei wird.

Wer Kapitel 4 kennt, kann die Befehle hier überspringen – das Neue ist das
*Verständnis*: Was heißt „Synthese" konkret? Was tut „Place & Route" wirklich? Und
wieso musste ein Teil dieser Kette durch **Reverse Engineering** erst entdeckt werden,
bevor es ihn geben konnte?

## G18.1 Was ist ein FPGA-Build-Flow überhaupt?

Ein FPGA ist, anders als ein fertiger Mikrocontroller, zunächst **leer**: ein Feld
aus Zehntausenden winzigen Logikbausteinen (Lookup-Tabellen, Flipflops, Speicher-
blöcken), die noch nicht miteinander verbunden sind. Unser Verilog beschreibt
*Verhalten* – „wenn `clk` steigt und `enable` gesetzt ist, zähle `count` um eins
hoch". Das FPGA versteht aber kein Verilog. Es versteht nur: *Welche LUT rechnet
welche Funktion, welches Flipflop speichert welchen Wert, welcher Draht verbindet
was mit wem.*

Die Aufgabe des Build-Flows ist exakt diese Übersetzung – vom *Was* (Verhalten) zum
*Wie* (konkrete Zellen und Drähte). Sie zerfällt in vier große Stufen:

| Stufe | Eingang | Ausgang | Werkzeug (Gowin) |
|-------|---------|---------|------------------|
| **1. Synthese** | Verilog `.v` | generische Gatter-Netzliste | yosys |
| **2. Technologie-Mapping** | generische Gatter | Gowin-Zellen (LUT4, DFF …) | yosys (`synth_gowin`) |
| **3. Place & Route** | Zell-Netzliste + Pins | platzierte, verdrahtete Zellen | nextpnr-himbaechel |
| **4. Bitstream** | platziertes Design | `.fs`-Konfigurationsdatei | gowin_pack (apicula) |

💡 **Die Analogie zum Software-Compiler.** Der FPGA-Flow entspricht erstaunlich genau
einem C-Compiler: Synthese ≈ Parsen und Erzeugen eines Zwischencodes, Technologie-
Mapping ≈ Auswahl der konkreten Maschinenbefehle, Place & Route ≈ Registerzuweisung
und Speicher-Layout, Bitstream ≈ das fertige Binärprogramm. Der Unterschied: Der
„Prozessor", auf dem das Ergebnis läuft, ist nicht fest – wir *bauen ihn mit*.

So sieht die Pipeline als Fließbild aus:

```mermaid
graph TD
  subgraph "Stufe 1+2: yosys"
    A["Verilog *.v<br/>(Verhalten)"] --> B["RTL-Synthese<br/>generische Logik"]
    B --> C["Technologie-Mapping<br/>auf Gowin-Zellen"]
  end
  subgraph "Stufe 3: nextpnr-himbaechel"
    C --> D["Placement<br/>welche Zelle wohin"]
    D --> E["Routing<br/>Drähte legen"]
    E --> F["Timing-Analyse<br/>fmax ermitteln"]
  end
  subgraph "Stufe 4: apicula"
    F --> G["gowin_pack<br/>Bits setzen"]
    G --> H[".fs Bitstream"]
  end
  CST[".cst Pins +<br/>Timing-Ziel"] --> D
```

Jede Stufe hat eine klar umrissene Aufgabe – und genau diese Trennung macht den
offenen Flow so gut nachvollziehbar: Man kann nach jeder Stufe hineinschauen.

## G18.2 Stufe 1+2 – yosys: von RTL zur Zell-Netzliste

**Yosys** (Yosys Open SYnthesis Suite) ist das Herzstück der Synthese. Sein Job in
zwei Worten: Verilog lesen, Zell-Netzliste schreiben. Dazwischen liegen aber viele
kleine Schritte, die der Sammelbefehl `synth_gowin` nacheinander abarbeitet.

### RTL-Synthese – das „Was" wird zu Logik

Zuerst liest yosys das Verilog ein und baut daraus eine **RTL-Darstellung** (Register
Transfer Level). „Register Transfer" heißt: Die Welt besteht aus Registern (Werten,
die bei der Taktflanke übernommen werden) und der *kombinatorischen Logik* dazwischen,
die den nächsten Wert ausrechnet. Ein `a + b` wird zu einem Addierer-Netz, ein
`case`-Block zu einem Multiplexer, ein `if (clk) q <= d;` zu einem Flipflop.

In diesem Schritt werden Design-Fehler sichtbar, die die Simulation nicht zeigt:
unabsichtlich erzeugte Latches, nicht getriebene Signale, Breiten-Fehlanpassungen.
Yosys meldet sie als Warnungen – man liest sie am besten, bevor man weitermacht.

### Technologie-Mapping – das „Wie" für genau diesen Chip

Die RTL-Logik ist noch *generisch*: ein abstrakter Addierer, ein abstraktes Register.
Jetzt kommt das **Technologie-Mapping**: yosys ersetzt jede generische Funktion durch
die konkreten Bausteine, die der Gowin GW2AR wirklich besitzt. Welche das sind, haben
wir in [H1](H1-hardware-fpga-detail.md) und [Kapitel 2](02-fpga-grundlagen.md) kennengelernt:

| Gowin-Zelle | Was sie tut | Entsteht aus … |
|-------------|-------------|----------------|
| **LUT4** | beliebige Logikfunktion mit bis zu 4 Eingängen | kombinatorischer Logik (`&`, `|`, `case`, `+` …) |
| **DFF** | 1-Bit-Register (D-Flipflop) | getakteten Zuweisungen (`q <= d`) |
| **BSRAM** | Block-RAM, 18 kbit pro Block | größeren `reg`-Arrays, `$readmemh` |
| **DSP / MULT** | fest verdrahteter Multiplizierer | `*`-Operationen (z. B. `MULT36X36`) |

💡 **Warum „LUT4"?** Eine Lookup-Tabelle mit 4 Eingängen ist einfach ein winziger
16-Bit-Speicher: Für jede der 16 Eingangskombinationen steht dort das Ergebnisbit.
*Jede* Logikfunktion von vier Variablen lässt sich so darstellen – die LUT ist der
universelle Baustein, aus dem alles andere zusammengesetzt wird. Komplexere Funktionen
(5, 6, … Eingänge) werden auf *mehrere* LUT4 verteilt, über Multiplexer verkettet.

Der Aufruf, wie in Kapitel 4 gezeigt:

```bash
yosys -p "read_verilog -sv *.v; synth_gowin -top soc_sdram_board -json out.json"
```

Am Ende gibt yosys eine **Zellstatistik** aus – die erste Stelle, an der man die
„Größe" seines Designs in Chip-Einheiten sieht. Für unseren vollen SoC z. B. tauchen
dort der Multiplizierer als `MULT36X36` und die 32 Tristate-Treiber `IOBUF` für den
SDRAM-Datenbus auf.

⚠️ **Wichtig zu verstehen:** Die Zellstatistik von yosys ist eine *Schätzung vor der
Optimierung durch nextpnr*. Die endgültigen Zahlen (siehe G18.3) können abweichen,
weil nextpnr Zellen noch zusammenlegt oder umverteilt. Die yosys-Zahl sagt „so viel
Logik ist da", die nextpnr-Zahl sagt „so viel Chip belegt es wirklich".

## G18.3 Stufe 3 – nextpnr-himbaechel: Platzieren und Verdrahten

Jetzt haben wir eine Netzliste aus Gowin-Zellen – aber sie „schwebt" noch im Raum.
**nextpnr** beantwortet zwei Fragen:

1. **Placement:** *Wo* auf dem Chip liegt jede einzelne Zelle? (Welche der 20 736
   physischen LUT-Plätze bekommt welche logische LUT?)
2. **Routing:** *Wie* werden die Zellen verdrahtet? Das FPGA hat ein festes Netz aus
   Drähten und Schaltern; nextpnr sucht für jedes Signal einen Weg durch dieses Netz.

Die Gowin-Variante heißt **nextpnr-himbaechel** – „Himbächel" ist der Name des
generischen Backends in nextpnr, das unter anderem Gowin bedient. Der Aufruf braucht
drei Angaben:

```bash
nextpnr-himbaechel --json out.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=board.cst
```

| Angabe | Bedeutung |
|--------|-----------|
| `--device GW2AR-LV18QN88C8/I7` | das **exakte** Chip-Modell auf dem Tang Nano 20K (Typ, Package QN88, Speed-Grade) |
| `--vopt family=GW2A-18C` | die **Chip-Familie** – legt fest, welche Zellen/Routing-Ressourcen es gibt |
| `--vopt cst=board.cst` | die **Constraints** – welcher Port an welchen physischen Pin (siehe G18.6) |

### Place & Route ist ein Such- und Optimierungsproblem

💡 **Warum das nicht trivial ist.** Jede Zelle *irgendwohin* zu legen wäre leicht.
Aber nextpnr soll sie so legen, dass (a) alles verdrahtbar bleibt und (b) die Signale
*schnell genug* ankommen. Zwei Zellen, die eng zusammenarbeiten, gehören nahe
beieinander – sonst wird der Draht lang und das Signal langsam. Das ist ein riesiges
Optimierungsproblem; nextpnr löst es mit einem Platzier-Algorithmus (Simulated
Annealing) und einem Routing-Algorithmus, die iterativ verbessern.

### Timing-getrieben: der fmax-Report

nextpnr arbeitet **timing-getrieben**: Es kennt die Laufzeiten der Chip-Ressourcen
und rechnet aus, wie schnell das Design höchstens getaktet werden darf. Das Ergebnis
ist die **fmax** – die maximale Taktfrequenz. Die Grundlagen dazu (kritischer Pfad,
Setup-Zeit) stehen in [G5](G5-pipelining-timing.md).

Am Ende meldet nextpnr Auslastung und Timing, etwa:

```
Info: Device utilisation:
Info:           VCC:     1/    1   100%
Info:          LUT4:  5986/20736    28%
Info:           DFF:  3xxx/20736    ..%
Info:         BSRAM:     8/   46    17%
Info:          rPLL:     1/    2    50%
...
Info: Max frequency for clock 'clk27$...': 38.xx MHz (PASS at 27.00 MHz)
```

So liest man das:

- **Auslastung < 100 %** → das Design *passt* physisch auf den Chip.
- **fmax ≥ Zieltakt** → das Timing ist *erfüllt*, der Takt läuft stabil.

Steht hinter der fmax `(PASS at 27.00 MHz)`, ist alles gut: Der Chip schafft mehr als
der geforderte 27-MHz-Takt. Stünde dort `FAIL`, müsste man das Design entschärfen
(Pipeline-Stufe einfügen, Takt senken, Pfad kürzen).

## G18.4 Stufe 4 – apicula: wie das Bitstream-Format offengelegt wurde

Hier liegt der eigentlich spannende Teil der Geschichte. Die ersten drei Stufen
(yosys, nextpnr) sind *rechnen* – sie könnten im Prinzip für jeden Chip gleich
arbeiten. Die vierte Stufe aber muss das **ganz konkrete, geheime Bitmuster** kennen,
das genau dieser Gowin-Chip als Konfiguration erwartet. Und genau dieses Muster hat
der Hersteller **nie veröffentlicht**.

### Das Problem: ein proprietäres, undokumentiertes Format

Eine `.fs`-Datei ist am Ende nichts als eine lange Folge von Bits, die ins FPGA
geschoben werden und dort jeden Schalter, jede LUT-Tabelle, jede Routing-Verbindung
setzen. *Welches* Bit *welchen* Schalter steuert, ist Hersteller-Wissen. Die offizielle
Gowin-IDE weiß es – aber sie ist proprietär und gibt es nicht preis. Ohne dieses
Wissen kann **kein** offenes Werkzeug je einen gültigen Bitstream schreiben, egal wie
gut Synthese und Place & Route sind. Die Kette bricht am letzten Glied.

### Die Lösung: Project Apicula und Reverse Engineering

**Project Apicula** (von Pepijn de Vos und Mitwirkenden) hat dieses Format durch
**Reverse Engineering** rekonstruiert. Die Methode ist im Kern einfach und geduldig:

```mermaid
graph TD
  A["Winziges Testdesign<br/>(z. B. 1 LUT, 1 Draht)"] --> B["Mit Gowin-IDE<br/>zu .fs bauen"]
  B --> C["Bits der .fs<br/>beobachten/notieren"]
  C --> D["Design minimal ändern<br/>(anderer Pin, andere Funktion)"]
  D --> B
  C --> E["Welche Bits kippten?<br/>→ Bedeutung zuordnen"]
  E --> F["Chip-Datenbank:<br/>Bit ↔ Ressource"]
  F --> G["gowin_pack kann<br/>jetzt selbst packen"]
```

Man baut also systematisch **tausende** winzige Varianten, lässt sie von der
*offiziellen* Gowin-IDE zu `.fs` übersetzen und beobachtet, welche Bits sich jeweils
ändern. Daraus entsteht Stück für Stück eine **Datenbank**: „Dieses Bit schaltet jene
Routing-Verbindung, jene 16 Bits sind die Wahrheitstabelle dieser LUT." Ist die
Datenbank vollständig genug, kann ein eigenes Werkzeug den Weg umkehren und aus dem
platzierten Design die Bits selbst setzen – ohne die Hersteller-IDE.

Dieses Werkzeug ist **`gowin_pack`**:

```bash
gowin_pack -d GW2A-18C -o design.fs pnr.json
```

Es liest das platzierte, verdrahtete Design (`pnr.json` von nextpnr), schlägt in der
apicula-Chip-Datenbank jede Ressource nach und schreibt die passende `.fs`.

💡 **Warum das legal und sinnvoll ist.** Reverse Engineering eines Dateiformats zur
*Interoperabilität* – damit die eigene Hardware mit freier Software nutzbar wird – ist
ein etabliertes, anerkanntes Vorgehen (dieselbe Idee steckt hinter Projekten wie
Project IceStorm für Lattice-FPGAs, dem Vorbild). Es wird **nichts** aus der Gowin-IDE
kopiert; es wird nur beobachtet, wie sie sich verhält, und daraus ein eigenes,
unabhängiges Werkzeug gebaut.

⚠️ **Falle (real).** `gowin_pack` prüft dabei auch die PLL-Parameter: Der interne VCO
der rPLL muss zwischen **500 und 1250 MHz** liegen. Bei falschem Teiler bricht es ab –
ein echter Stolperstein beim SDRAM-Takt ([Kapitel 13/14](13-sdram.md)).

## G18.5 Der Datenfluss im Überblick – .v → .json → .fs

Jede Stufe reicht eine Datei an die nächste weiter. Wer den Flow von Hand bedient
oder debuggt, sollte diese Zwischendateien kennen – sie sind die Prüfpunkte:

```mermaid
graph LR
  V["*.v<br/>Verilog-Quelle"] -->|yosys<br/>synth_gowin| J["out.json<br/>Zell-Netzliste"]
  CST["board.cst<br/>Pins+Timing"] -.-> N
  J -->|nextpnr-<br/>himbaechel| N["pnr.json<br/>platziert+verdrahtet"]
  N -->|gowin_pack| FS["design.fs<br/>Bitstream"]
  FS -->|openFPGALoader| HW["FPGA<br/>läuft"]
```

| Datei | Von | Enthält | Lesbar? |
|-------|-----|---------|---------|
| `*.v` | uns | Verhalten (Verilog) | ja, Text |
| `out.json` | yosys | Gowin-Zellen + Verbindungen | ja, JSON (groß) |
| `pnr.json` | nextpnr | dieselben Zellen, jetzt *platziert* | ja, JSON |
| `design.fs` | gowin_pack | reines Konfigurations-Bitmuster | nein, binär/hex |

💡 **Debuggen über die Zwischendateien.** Weil `out.json` und `pnr.json` offenes JSON
sind, kann man an jeder Stelle nachsehen, *was* das Werkzeug verstanden hat. „Fehlt
eine Zelle, die ich erwartet habe?" → in `out.json` schauen (dann liegt der Fehler in
der Synthese). „Ist ein Pin falsch platziert?" → in `pnr.json` schauen. Diese
Transparenz ist der große praktische Vorteil des offenen Flows (siehe G18.7).

## G18.6 Constraints: was nextpnr noch braucht

Place & Route muss wissen, an welchen *physischen Pin* ein Verilog-Port kommt – sonst
wüsste nextpnr nicht, wo die LED oder der UART-Draht den Chip verlassen. Das steht in
der **Constraints-Datei** (`.cst`), die Kapitel 4 und [S4](S4-bitstream-board.md)
im Detail behandeln. Kurz zur Einordnung in den Flow:

```
IO_LOC "clk27" 4;                        // Takt-Eingang an Pin 4
IO_PORT "clk27" IO_TYPE=LVCMOS33;
IO_LOC "uart_tx_pin" 69;                 // UART-Sendepin
IO_LOC "led[0]" 15;                      // erste LED
```

⚠️ **Zwei reale Fallen** (beide schon erwähnt, hier im Kontext des Flows):

- **Semikolon-Pflicht:** Jede `.cst`-Zeile *braucht* ein Semikolon, sonst wird sie
  stillschweigend ignoriert – und der Pin landet irgendwo.
- **Magische SDRAM-Pins:** Das eingebettete SDRAM des GW2AR steht **nicht** in der
  `.cst`. Seine Pins sind fest verdrahtet („magisch") und werden vom Flow automatisch
  behandelt ([Kapitel 2](02-fpga-grundlagen.md), [13](13-sdram.md)).

## G18.7 Flashen: openFPGALoader schließt den Flow ab

Der Bitstream `.fs` ist eine Datei – er muss noch ins FPGA. Das erledigt
**openFPGALoader** (Details in [S4](S4-bitstream-board.md) und [S11](S11-flash-brennen.md)):

```bash
openFPGALoader -b tangnano20k design.fs       # ins SRAM (flüchtig, schnell)
openFPGALoader -b tangnano20k -f design.fs    # ins SPI-Flash (dauerhaft)
```

| Ziel | Flag | Eigenschaft |
|------|------|-------------|
| **SRAM** | (ohne) | nach dem Ausschalten weg – ideal zum Ausprobieren |
| **SPI-Flash** | `-f` | bleibt erhalten – der Chip „ist" dann dieser Prozessor |

Damit ist die Kette geschlossen: Aus Verhalten (`.v`) ist über Zell-Netzliste
(`.json`) und Bitstream (`.fs`) ein laufender Prozessor auf Silizium geworden.

## G18.8 Offener Flow vs. Hersteller-IDE (Gowin EDA)

Für Gowin-Chips gibt es zwei Wege: die offizielle **Gowin EDA** (proprietär) und den
offenen Flow (yosys/nextpnr/apicula). Beide erzeugen gültige `.fs`-Dateien. Wann
wählt man was?

| Eigenschaft | Offener Flow | Gowin EDA (Hersteller) |
|-------------|--------------|------------------------|
| **Transparenz** | voll – jede Zwischenstufe lesbar (JSON) | Blackbox |
| **Skriptbarkeit** | ideal – reine Kommandozeile, Makefiles, CI | GUI-zentriert |
| **Kosten / Lizenz** | frei, offen | Lizenz-/Registrierungspflicht |
| **Plattform** | Linux/Mac/Windows, keine Bindung | an Hersteller-Pakete gebunden |
| **Nachvollziehbarkeit** | man versteht jeden Schritt | „es kommt halt raus" |
| **Allerneueste Chip-Features** | ggf. später/unvollständig (abhängig von apicula) | sofort, vollständig |
| **Spezial-IP (Hard-IP, Vendor-Blöcke)** | teils nicht abgedeckt | voll unterstützt |

💡 **Fazit für dieses Projekt.** Der offene Flow gewinnt klar – aus *didaktischen*
Gründen (man kann wirklich hineinschauen und so ein Buch wie dieses schreiben) und aus
*praktischen* (ein `build_board.sh` statt Klickwege, reproduzierbar, versionierbar).
Der einzige echte Nachteil – fehlende allerneueste Spezialfeatures – trifft uns nicht:
Unser SoC benutzt LUT4, DFF, BSRAM, einen Multiplizierer und eine rPLL. Das sind
Brot-und-Butter-Ressourcen, die apicula vollständig beherrscht.

## G18.9 Reale Projekterfahrung: der ganze SoC baut durch

Das Entscheidende: Dieser offene Flow ist für uns kein theoretischer Idealfall,
sondern **tägliche Praxis**. Der *komplette* eigene RISC-V-SoC – Prozessor mit MMU,
CLINT, UART, LEDs, SDRAM-Controller, Multiplizierer – geht fehlerfrei durch yosys →
nextpnr-himbaechel → gowin_pack und läuft danach auf dem Board.

Die realen Zahlen aus dem nextpnr-Report für den vollen SoC:

| Ressource | Verbrauch | Bedeutung |
|-----------|-----------|-----------|
| **LUT4** | ~28 % von 20 736 | reichlich Luft für Erweiterungen |
| **BSRAM** | 8 von 46 | Boot-BRAM + Caches, viel Reserve |
| **rPLL** | 1 (von 2) | erzeugt den SDRAM-Takt aus 27 MHz |
| **fmax** | ~38 MHz | > 27 MHz Zieltakt → Timing erfüllt |

Dazu die drei Besonderheiten, die man im Flow kennen muss (alle real getroffen):

- 🔧 Die **SDRAM-Pins** stehen **nicht** in der `.cst` – sie sind magisch und werden
  automatisch verdrahtet.
- ⚠️ nextpnr darf **nicht** mit `--vopt ioreg_in_iob` laufen, sonst liefern alle
  SDRAM-Lesezugriffe 0 (bekannter Fehler, [Kapitel 4](04-toolchain.md)).
- ⚠️ `gowin_pack` erzwingt den **rPLL-VCO** zwischen 500 und 1250 MHz – ein falscher
  Teiler bricht den Bitstream-Bau ab ([Kapitel 13](13-sdram.md)).

💡 **Was diese Zahlen beweisen.** 28 % LUT-Auslastung und 38 MHz fmax bei 27 MHz Ziel
heißen: Der offene Flow holt aus dem Gowin-Chip genug heraus, um einen vollwertigen
RISC-V-Prozessor mit Speicheranbindung stabil zu betreiben – und lässt dabei so viel
Chip frei, dass weitere Peripherie (CAN, SPI, zusätzliche Kerne) Platz hätte. Der
Beweis, dass yosys/nextpnr/apicula für ernsthafte Designs taugen, steht nicht in einem
Datenblatt, sondern blinkt auf unserem Board.

## G18.10 Zusammenfassung

- Ein **FPGA-Build-Flow** übersetzt *Verhalten* (Verilog) in *konkrete Zellen und
  Drähte* – in vier Stufen: **Synthese → Technologie-Mapping → Place & Route →
  Bitstream**.
- **yosys** (`synth_gowin`) macht Stufe 1+2: RTL-Synthese und Mapping auf die echten
  Gowin-Zellen **LUT4, DFF, BSRAM, DSP** ([H1](H1-hardware-fpga-detail.md),
  [Kapitel 2](02-fpga-grundlagen.md)).
- **nextpnr-himbaechel** platziert und verdrahtet, **timing-getrieben**: liefert
  Auslastung und **fmax** ([G5](G5-pipelining-timing.md)). Es braucht `--device`,
  `family` und die `.cst`.
- **apicula** (gowin_pack) ist das Glied, das es nur gibt, weil Freiwillige das
  **proprietäre Gowin-Bitstream-Format durch Reverse Engineering** offengelegt haben –
  ohne diese Datenbank könnte kein offenes Werkzeug eine gültige `.fs` schreiben.
- **openFPGALoader** flasht ins SRAM (flüchtig) oder SPI-Flash (dauerhaft)
  ([S4](S4-bitstream-board.md), [S11](S11-flash-brennen.md)).
- **Offener Flow vs. Gowin EDA:** Transparenz und Skriptbarkeit gegen ggf. fehlende
  Spezial-Features – für dieses Projekt gewinnt der offene Flow klar.
- **Real bewiesen:** Der ganze SoC baut fehlerfrei durch (~28 % LUT4, BSRAM 8/46,
  1 rPLL, fmax ~38 MHz), mit den bekannten Fallen (magische SDRAM-Pins, kein
  `ioreg_in_iob`, VCO-Grenzen).

---

*Weiter mit [Kapitel 2 – Wie ein FPGA funktioniert](02-fpga-grundlagen.md).*
