# G16 – Rechnerarchitektur: Von-Neumann, Harvard und der Befehlszyklus

Wir haben in [Kapitel 5](05-prozessor-grundlagen.md) gesehen, *wie* eine CPU
Befehle abarbeitet, und in [Kapitel 7](07-rv32i-kern.md), *wie* unser Kern das
konkret in Zustände gießt. Dieses Grundlagen-Kapitel tritt einen Schritt zurück
und ordnet das große Bild ein: **Welche Grundbauweisen von Rechnern gibt es?**
Woher stammt der Begriff „Von-Neumann-Rechner", warum reden alle vom
„Flaschenhals", und wo steht unser kleiner SoC in diesem Schema?

G16 wiederholt Kapitel 5 und 7 nicht, sondern sortiert die Begriffe ein und
verweist zum Nachlesen. Wer die FSM-Details sucht, ist in Kapitel 7 richtig; wer
den Speicherbus im Detail will, in [V7/14](#) (Bus & SoC-Verschaltung).

## G16.1 Zwei Grundideen: ein Speicher oder zwei?

Jeder digitale Rechner muss zwei Dinge aufbewahren: das **Programm** (die Liste
der Befehle) und die **Daten** (die Zahlen, mit denen gerechnet wird). Die
entscheidende Architekturfrage lautet: Legt man beides in **denselben** Speicher
oder in **zwei getrennte**?

- **Von-Neumann-Architektur:** Befehle und Daten liegen im **gemeinsamen**
  Speicher und teilen sich **einen** Bus zur CPU. Benannt nach John von Neumann,
  der 1945 im „First Draft of a Report on the EDVAC" das Konzept des
  gespeicherten Programms (*stored program*) beschrieb. Die zündende Idee:
  **Befehle sind auch nur Zahlen im Speicher.** Damit kann ein Programm wie
  Daten geladen, kopiert – und im Prinzip sogar verändert – werden.
- **Harvard-Architektur:** Befehle und Daten liegen in **getrennten** Speichern
  mit **getrennten** Bussen. Der Name stammt vom Harvard Mark I, einem frühen
  Relais-Rechner, der sein Programm von Lochstreifen las und Daten separat
  hielt.

💡 **Hintergrund – die stored-program-Idee.** Vor von Neumann wurden Maschinen
oft neu „verdrahtet", um ein anderes Programm auszuführen (ENIAC: Kabel
umstecken). Die Einsicht, das Programm als Zahlen *im selben Speicher* abzulegen,
machte den Rechner erst zur universellen, frei programmierbaren Maschine. Fast
jeder Computer, den wir heute benutzen, ist ein Von-Neumann-Rechner.

## G16.2 Das Von-Neumann-Blockbild

Von Neumann beschrieb die Maschine als Zusammenspiel weniger Komponenten. In
heutiger Sprache:

| Komponente | Deutsch | Aufgabe |
|------------|---------|---------|
| ALU (Arithmetic Logic Unit) | Rechenwerk | rechnet (addieren, UND, schieben …) |
| Control Unit | Steuerwerk | dirigiert den Ablauf (die FSM) |
| Register / Akkumulator | Register | schneller Zwischenspeicher in der CPU |
| Memory | Speicher | hält Befehle **und** Daten gemeinsam |
| Input / Output | Ein-/Ausgabe | Verbindung zur Außenwelt (UART, GPIO …) |

Rechenwerk und Steuerwerk zusammen bilden die eigentliche **CPU** (bei von
Neumann die „Central Arithmetic/Control Unit"). Der Clou und zugleich die
Schwachstelle: **ein einziger Bus** verbindet CPU und Speicher.

📐 **Diagramm – das klassische Von-Neumann-Blockbild:**

```mermaid
graph TB
  subgraph CPU
    SW["Steuerwerk<br/>(Control Unit / FSM)"]
    ALU["Rechenwerk<br/>(ALU)"]
    REG["Register<br/>(x0..x31, PC, IR)"]
  end
  MEM["Speicher<br/>Befehle + Daten<br/>(gemeinsam!)"]
  IO["Ein-/Ausgabe<br/>(UART, GPIO, ...)"]

  SW --- ALU
  SW --- REG
  ALU --- REG
  CPU <== "EIN Bus<br/>(Adresse/Daten)" ==> MEM
  CPU <== "Bus" ==> IO
```

Zum Vergleich die Harvard-Variante mit zwei getrennten Pfaden:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 230" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="150" y="22" text-anchor="middle" fill="#10233f" font-size="13">Harvard</text>
  <rect x="20" y="40" width="110" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="64" text-anchor="middle" fill="#10233f">Befehlsspeicher</text>
  <rect x="20" y="150" width="110" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="174" text-anchor="middle" fill="#10233f">Datenspeicher</text>
  <rect x="200" y="95" width="80" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="240" y="119" text-anchor="middle" fill="#10233f">CPU</text>
  <line x1="130" y1="60" x2="200" y2="105" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="130" y1="170" x2="200" y2="125" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="138" y="78" fill="#10233f" font-size="11">Befehlsbus</text>
  <text x="138" y="160" fill="#10233f" font-size="11">Datenbus</text>
  <text x="150" y="214" text-anchor="middle" fill="#2e7d32" font-size="11">zwei Busse &#8594; gleichzeitig</text>
  <line x1="330" y1="20" x2="330" y2="210" stroke="#dbe3f0" stroke-width="1.5"/>
  <text x="500" y="22" text-anchor="middle" fill="#10233f" font-size="13">Von Neumann</text>
  <rect x="460" y="40" width="80" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="64" text-anchor="middle" fill="#10233f">CPU</text>
  <rect x="420" y="150" width="160" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="167" text-anchor="middle" fill="#10233f">Speicher</text>
  <text x="500" y="182" text-anchor="middle" fill="#10233f" font-size="11">Code + Daten</text>
  <line x1="500" y1="80" x2="500" y2="150" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="508" y="118" fill="#10233f" font-size="11">EIN Bus</text>
  <text x="500" y="214" text-anchor="middle" fill="#b23b3b" font-size="11">ein Bus &#8594; nacheinander</text>
</svg>

## G16.3 Vor- und Nachteile – und der Flaschenhals

Beide Bauweisen haben ihre Berechtigung. Die Wahl ist ein Kompromiss:

| Aspekt | Von-Neumann | Harvard |
|--------|-------------|---------|
| Busse/Speicher | einer (gemeinsam) | zwei (getrennt) |
| Hardware-Aufwand | gering, einfach | höher (doppelte Pfade) |
| Flexibilität | hoch (Code = Daten) | geringer (Trennung starr) |
| Durchsatz | Befehl & Daten nacheinander | gleichzeitig möglich |
| typisch für | PCs, Server, viele SoCs | DSPs, viele Mikrocontroller (AVR) |

⚠️ **Der Von-Neumann-Flaschenhals.** Weil Befehle und Daten sich **einen** Bus
teilen, kann die CPU nicht gleichzeitig den nächsten Befehl holen *und* ein
Datum laden. Sie muss sich abwechseln. Je schneller Prozessoren wurden, desto
mehr wurde dieser eine Bus zum limitierenden Faktor: Das Rechenwerk wartet auf
Speicher. Das ist der berühmte **Von-Neumann-Flaschenhals** (engl. *von Neumann
bottleneck*).

💡 **Hintergrund – wie man den Flaschenhals heute entschärft.** Moderne CPUs
sind nach außen Von-Neumann, nach innen aber trickreich: **getrennte Caches** für
Befehle (I-Cache) und Daten (D-Cache) bilden eine *modifizierte Harvard*-Struktur
dicht an der CPU, während der Hauptspeicher gemeinsam bleibt. So bekommt man die
Flexibilität von Von-Neumann und (meistens) den Durchsatz von Harvard. Unser
kleiner Kern hat solche Caches **nicht** – er lebt mit dem Flaschenhals, dazu
gleich mehr.

## G16.4 Unser SoC: ehrlich Von-Neumann-artig

🔧 **Projektbezug.** Unser RISC-V-SoC ist **Von-Neumann-artig**: Befehle und
Daten liegen im **gemeinsamen** Adressraum und werden über **einen** Speicherbus
geholt – den PicoRV32-Bus mit `mem_valid`/`mem_ready` (siehe
[Kapitel 5.4](05-prozessor-grundlagen.md) und die Bus-/SoC-Verschaltung in
[V7/14](#)). Derselbe Bus führt zum Boot-RAM, zum SDRAM und zu den Peripherie-
Registern. Es gibt **keinen** zweiten, getrennten Befehlsbus.

Ein kleines Detail macht das sichtbar: Unser Kern setzt bei einem Befehlsabruf
ein Signal `mem_instr = 1` (siehe [Kapitel 7.4](07-rv32i-kern.md)). Das ist aber
nur ein **Hinweis** („dieser Zugriff ist ein Befehl") über **denselben** Bus –
keine physisch getrennte Leitung. Die Trennung ist informativ, nicht baulich.

Konkret heißt das für uns:

- **Code und Daten im selben Speicher:** Das Programm (`firmware.hex`) landet im
  Adressraum, Stack und Variablen ebenso. Der PC zeigt auf Code-Adressen, Lade-/
  Speicherbefehle greifen auf Daten-Adressen – beides über denselben Bus.
- **Zugriffe nacheinander:** Pro Befehl erst **Fetch** (Befehl holen), bei Lade-/
  Speicherbefehlen später noch ein **Daten**zugriff – nie gleichzeitig. Genau der
  Von-Neumann-Flaschenhals, hier aber unkritisch: Unser mehrzykliger Kern ist
  ohnehin nicht auf maximalen Durchsatz getrimmt (siehe
  [Kapitel 5.5](05-prozessor-grundlagen.md)).
- **Flexibilität inklusive:** Weil Code auch nur Daten im Speicher ist, kann der
  Bootloader Programme laden wie Daten – genau das nutzen wir beim Flashen und
  Booten.

⚠️ **Ehrlich bleiben.** „Von-Neumann-artig" sagen wir bewusst: Es gibt keinen
I-Cache/D-Cache und keine echte Harvard-Trennung. Der Begriff „modifizierte
Harvard" trifft auf uns **nicht** zu – wir sind schlicht und schlank ein
gemeinsamer Bus für alles.

## G16.5 Die klassischen Komponenten im Detail

Ordnen wir die Bausteine aus G16.2 unseren Verilog-Teilen zu (Details jeweils im
genannten Kapitel):

- **Rechenwerk (ALU):** kombinatorisch, ein großer `case`
  (siehe [Kapitel 5.3](05-prozessor-grundlagen.md)). Bekommt zwei Operanden +
  Operation, liefert sofort das Ergebnis.
- **Steuerwerk (Control Unit):** bei uns die **FSM** mit den Zuständen
  `S_FETCH → S_FWAIT → S_EXEC (→ S_LWAIT/S_SWAIT)`
  (siehe [Kapitel 7.3](07-rv32i-kern.md)). Sie entscheidet, was in welchem Takt
  passiert.
- **Register:** 32 Register `x0..x31` à 32 Bit, `x0` fest 0
  (siehe [Kapitel 5.2](05-prozessor-grundlagen.md)), dazu Sonderregister wie PC
  und IR (G16.7).
- **Speicher:** gemeinsamer Adressraum (Boot-RAM, SDRAM …), angesprochen über den
  Bus mit `ready`-Handshake (siehe [Kapitel 5.4](05-prozessor-grundlagen.md)).
- **Ein-/Ausgabe:** UART, GPIO & Co. hängen als **memory-mapped** Register am
  selben Bus – aus Sicht der CPU „Speicheradressen", die etwas Besonderes tun.

💡 **Hintergrund – memory-mapped I/O.** In einer Von-Neumann-Welt braucht man
keine eigenen „I/O-Befehle": Man blendet die Peripherie-Register einfach in den
Adressraum ein. Ein `SW` auf die UART-Datenadresse sendet ein Zeichen; ein `LW`
auf ein GPIO-Register liest Eingänge. Für die CPU ist das ununterscheidbar von
normalem Speicher – nur der Adressdekoder im SoC leitet den Zugriff zur richtigen
Stelle.

## G16.6 Der Befehlszyklus: Fetch – Decode – Execute

Das Herz **jeder** Von-Neumann-CPU ist der immer gleiche **Befehlszyklus**
(engl. *instruction cycle*). Klassisch lehrbuchmäßig in fünf Phasen:

| Phase | Deutsch | Was passiert |
|-------|---------|--------------|
| **Fetch** | Holen | Befehl von Adresse PC holen, in IR legen |
| **Decode** | Entschlüsseln | Opcode/Operanden aus dem Befehlswort lesen |
| **Execute** | Ausführen | ALU rechnet, Bedingung/Sprung bestimmen |
| **Memory** | Speicherzugriff | nur bei Lade-/Speicherbefehlen: Daten laden/schreiben |
| **Writeback** | Zurückschreiben | Ergebnis in Zielregister `rd` ablegen |

Nicht jeder Befehl durchläuft alle fünf Phasen: Ein reiner Rechenbefehl braucht
kein **Memory**, ein Speicherbefehl kein **Writeback**. Die drei Kernphasen
**Fetch–Decode–Execute** hat aber jeder Befehl.

📐 **Diagramm – die Befehlszyklus-Schleife:**

```mermaid
graph LR
  F["FETCH<br/>Befehl @PC holen<br/>→ IR"] --> D["DECODE<br/>opcode, rs1/rs2,<br/>imm, funct3/7"]
  D --> E["EXECUTE<br/>ALU rechnet,<br/>Sprung prüfen"]
  E -->|"Lade/Speicher"| M["MEMORY<br/>Daten laden/<br/>schreiben"]
  E -->|"Rechenbefehl"| W["WRITEBACK<br/>Ergebnis → rd,<br/>PC setzen"]
  M --> W
  W --> F
```

## G16.7 Programmzähler und Befehlsregister

Zwei Spezialregister steuern den Zyklus:

- **Programmzähler (PC, Program Counter):** hält die Adresse des **nächsten**
  Befehls. Nach einem normalen Befehl: `PC = PC + 4` (RV32-Befehle sind 4 Byte
  lang). Der PC ist das Gedächtnis dafür, *wo im Programm wir gerade sind*.
- **Befehlsregister (IR, Instruction Register):** nimmt das im Fetch geholte
  32-Bit-Befehlswort auf. In unserem Kern heißt es `ir` und wird in `S_FWAIT`
  gefüllt (siehe [Kapitel 7.4](07-rv32i-kern.md)). Aus `ir` zieht Decode danach
  alle Felder.

**Wie ein Sprung den PC ändert.** Geradlinige Programme zählen den PC einfach um
4 hoch. Ein **Sprung** (jump) oder **bedingter Sprung** (branch) überschreibt den
PC stattdessen mit einem **Ziel**:

```
  normal:        PC ← PC + 4

  Branch (BEQ):  wenn Bedingung erfüllt:  PC ← PC + imm_b   (springen)
                 sonst:                   PC ← PC + 4        (weiter)

  Jump (JAL):    PC ← PC + imm_j          (immer springen)
```

Das ist in [Kapitel 7.7](07-rv32i-kern.md) als Verilog zu sehen. Der Mechanismus
ist einfach, aber mächtig: **Weil der PC ein beschreibbares Register ist, werden
Schleifen, Bedingungen und Funktionsaufrufe überhaupt erst möglich.** Ohne den
änderbaren PC gäbe es nur gerade Befehlsketten.

💡 **Hintergrund – der PC ist kein gewöhnliches Register.** In RISC-V gehört der
PC *nicht* zu den 32 `x`-Registern; er ist separat. Lesen kann man ihn indirekt
(z. B. legt `JAL` die Rücksprungadresse `PC+4` in ein Register), aber „normale"
Befehle rechnen nicht direkt mit ihm. Das hält die Architektur sauber.

## G16.8 Wie unser mehrzykliger Kern den Zyklus abbildet

Die Lehrbuch-Phasen Fetch/Decode/Execute/Memory/Writeback sind ein **Modell**.
In echter Hardware muss man entscheiden, *wie viele Takte* man dafür spendiert.
Hier kommt die Architekturwahl aus [Kapitel 5.5](05-prozessor-grundlagen.md) und
[V1/G5](#) ins Spiel:

- **Mehrzyklig (unser Kern):** Die Phasen werden auf **mehrere Takte = FSM-
  Zustände** verteilt. Ein Befehl ist erst fertig, wenn er alle nötigen Zustände
  durchlaufen hat. Einfach und korrekt, aber mehrere Takte je Befehl.
- **Pipeline (nicht bei uns):** Die Phasen laufen für verschiedene Befehle
  **überlappend** (Fließband). Schneller, aber deutlich komplexer – ein eigenes
  Projekt (siehe [Kapitel 21](21-debugging-ausblick.md)).

So fallen die Lehrbuch-Phasen auf unsere FSM-Zustände (vgl.
[Kapitel 7.3](07-rv32i-kern.md)):

| Lehrbuch-Phase | FSM-Zustand bei uns | Anmerkung |
|----------------|---------------------|-----------|
| Fetch | `S_FETCH` + `S_FWAIT` | anfordern, dann auf `mem_ready` warten |
| Decode | (in `S_EXEC`) | reine Bit-Auswahl, kombinatorisch |
| Execute | `S_EXEC` | ALU, Sprung, Adressrechnung |
| Memory | `S_LWAIT` / `S_SWAIT` | nur bei Lade-/Speicherbefehlen |
| Writeback | (in `S_EXEC` bzw. nach LWAIT) | `regs[rd] ← Ergebnis`, `PC` setzen |

📐 **Diagramm – Lehrbuch-Zyklus auf unsere FSM abgebildet:**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: FETCH (mem_valid, addr=PC)
    S_FWAIT --> S_EXEC: ir geladen (DECODE folgt)
    S_EXEC --> S_FETCH: Rechen-/Sprungbefehl<br/>(EXEC + WRITEBACK)
    S_EXEC --> S_LWAIT: Ladebefehl (MEMORY)
    S_EXEC --> S_SWAIT: Speicherbefehl (MEMORY)
    S_LWAIT --> S_FETCH: Daten da → WRITEBACK
    S_SWAIT --> S_FETCH: quittiert
```

⚠️ **Achtung – Decode hat bei uns keinen eigenen Takt.** Weil Dekodieren reine
kombinatorische Bit-Auswahl ist (siehe [Kapitel 7.5](07-rv32i-kern.md)), spendiert
unser Kern dafür **keinen** separaten Zustand – es geschieht „nebenbei" in
`S_EXEC`. Die klassische 5-Phasen-Darstellung ist ein didaktisches Modell, keine
Eins-zu-eins-Vorschrift für jede Hardware.

🔧 **Praxis – den Flaschenhals am eigenen Kern beobachten.** Man muss den
Von-Neumann-Flaschenhals nicht glauben, man kann ihn nachzählen. Ein reiner
Rechenbefehl (z. B. `ADDI`) durchläuft bei uns `S_FETCH → S_FWAIT → S_EXEC` –
plus die Wartetakte, die der Speicher im `ready`-Handshake einlegt. Ein
Ladebefehl (`LW`) hängt noch `S_LWAIT` dran und **einen zweiten Speicherzugriff**
über denselben Bus. Genau dieser zweite Zugriff ist der Flaschenhals in Aktion:
Erst Befehl holen, dann – über dieselbe Leitung – das Datum holen. Wer im
Simulations-Log (`vvp`) die Takte je Befehlstyp zählt, sieht Load/Store deutlich
teurer als Rechenbefehle. Bei einem Harvard-Kern mit getrenntem Datenbus ließe
sich der Datenzugriff teilweise mit dem nächsten Fetch überlappen – bei uns nicht.

## G16.8a Ein Umlauf Schritt für Schritt (Beispiel `LW`)

Zur Verankerung ein kompletter Durchlauf am Beispiel `LW x5, 0(x6)` („lade das
Wort an Adresse `x6+0` nach `x5`"):

| # | Phase | Zustand | Was geschieht |
|---|-------|---------|---------------|
| 1 | Fetch | `S_FETCH` | `mem_addr ← PC`, `mem_valid=1`, `mem_instr=1` |
| 2 | Fetch | `S_FWAIT` | warten auf `mem_ready`, dann `ir ← mem_rdata` |
| 3 | Decode/Exec | `S_EXEC` | Felder aus `ir` lesen; ALU rechnet Adresse `x6 + imm_i` |
| 4 | Memory | `S_LWAIT` | zweiter Buszugriff: Datum von berechneter Adresse holen |
| 5 | Writeback | (nach LWAIT) | `regs[5] ← geladenes Wort`, `PC ← PC + 4` |

Danach beginnt der Umlauf von vorn bei `S_FETCH` mit dem neuen PC. Man sieht
schön: **Fetch (#1/#2) und Memory (#4) sind zwei getrennte Zugriffe über
denselben Bus** – nacheinander, nie gleichzeitig. Das ist der Von-Neumann-Alltag
unseres Kerns in einem einzigen Befehl.

## G16.9 CISC vs. RISC – warum RISC-V so aussieht, wie es aussieht

Der Befehlszyklus erklärt auch eine ältere Grundsatzdebatte: **Wie komplex darf
ein einzelner Befehl sein?**

- **CISC (Complex Instruction Set Computer):** *viele*, teils sehr mächtige
  Befehle **unterschiedlicher Länge**. Ein einziger Befehl kann z. B. Speicher
  laden, rechnen und zurückschreiben. Typisch: x86. Vorteil: wenige Befehle pro
  Programm. Nachteil: aufwendiges Decode, Befehle verschieden lang und verschieden
  schnell.
- **RISC (Reduced Instruction Set Computer):** *wenige*, **einfache**,
  **gleich lange** Befehle. Speicher wird nur mit eigenen Lade-/Speicherbefehlen
  angefasst (**Load/Store-Architektur**), gerechnet wird nur zwischen Registern.
  Typisch: ARM, MIPS, RISC-V. Vorteil: einfaches, schnelles, regelmäßiges Decode.

| Merkmal | CISC | RISC / RISC-V |
|---------|------|---------------|
| Befehlsanzahl | groß | klein |
| Befehlslänge | variabel | fest (RV32I: 4 Byte) |
| Speicherzugriff | in vielen Befehlen | nur Load/Store |
| Decode | komplex | einfach, regelmäßig |
| Register | wenige | viele (RISC-V: 32) |

🔧 **Projektbezug.** Dass RV32I **gleich lange 32-Bit-Befehle** hat, ist genau
der Grund, warum unser Fetch so stumpf sein darf: `PC = PC + 4`, immer. Und dass
Decode reine Bit-Auswahl ist (`opcode = ir[6:0]` usw., siehe
[Kapitel 7.5](07-rv32i-kern.md)), verdanken wir dem regelmäßigen RISC-Format. Ein
CISC-Fetch müsste erst herausfinden, *wie lang* der Befehl überhaupt ist, bevor er
den nächsten holen kann. Die RISC-Philosophie ist das, was unseren schlanken Kern
erst praktikabel macht. Die Formate im Detail stehen in
[G7](#) bzw. [Kapitel 6](06-riscv-isa.md).

💡 **Hintergrund – die Grenze ist heute fließend.** Moderne x86-Prozessoren sind
außen CISC, zerlegen die komplexen Befehle intern aber in einfache RISC-artige
„Mikro-Operationen". Die reine Lehre weicht der Praxis. Für einen *selbst
gebauten* Kern aber bleibt RISC die klar einfachere Wahl – Einfachheit schlägt
hier alles.

## G16.10 Zusammenfassung

- **Von-Neumann** = ein gemeinsamer Speicher und **ein** Bus für Code *und* Daten
  (stored-program-Idee: Befehle sind auch nur Zahlen). **Harvard** = getrennte
  Speicher/Busse für Code und Daten.
- Der **Von-Neumann-Flaschenhals**: Weil ein Bus geteilt wird, kann die CPU
  Befehl und Datum nicht gleichzeitig holen. Moderne CPUs mildern das mit
  getrennten I-/D-Caches („modifizierte Harvard").
- **Unser SoC ist ehrlich Von-Neumann-artig:** gemeinsamer Adressraum, ein
  PicoRV32-Bus (`mem_valid/mem_ready`), kein Cache, keine echte Trennung – das
  `mem_instr`-Signal ist nur ein Hinweis (Verweis [V7/14](#),
  [Kapitel 5.4](05-prozessor-grundlagen.md)).
- Die klassischen Komponenten **ALU, Steuerwerk, Register, Speicher, E/A** finden
  sich eins zu eins in unserem Verilog wieder; Peripherie ist **memory-mapped**.
- Der **Befehlszyklus** Fetch–Decode–Execute(–Memory–Writeback) ist das Herz jeder
  CPU; **PC** merkt sich den nächsten Befehl, **IR** hält den aktuellen. Ein
  **Sprung** ändert den PC – so entstehen Schleifen und Funktionen.
- Unser **mehrzykliger** Kern verteilt die Phasen auf FSM-Zustände
  (`S_FETCH → S_FWAIT → S_EXEC → S_LWAIT/S_SWAIT`), Decode ohne eigenen Takt
  (Verweis [V1/G5](#), [Kapitel 7.3](07-rv32i-kern.md)).
- **RISC-V** ist RISC: wenige, einfache, **gleich lange** Befehle,
  Load/Store-Architektur. Das macht Fetch (`PC+4`) und Decode (Bit-Auswahl) erst
  so einfach (Verweis [G7](#)/[Kapitel 6](06-riscv-isa.md)).

Damit ist die große Landkarte gezeichnet: Wir wissen jetzt, *in welcher
Architektur-Familie* unser Kern steht und *warum* er so gebaut ist, wie er ist.
Die konkreten Bauschritte dazu stehen in den Code-Kapiteln.

---

*Querverweise: [Kapitel 5 – Wie ein Prozessor funktioniert](05-prozessor-grundlagen.md),
[Kapitel 6 – Die RISC-V-Architektur](06-riscv-isa.md),
[Kapitel 7 – RV32I-Basiskern](07-rv32i-kern.md).*
