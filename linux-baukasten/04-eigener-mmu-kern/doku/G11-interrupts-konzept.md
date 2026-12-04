# G11 – Interrupts und Ausnahmen: das Konzept

In [G5](G5-pipelining-timing.md) und [Kapitel 5](05-prozessor-grundlagen.md) haben
wir gesehen, dass eine CPU unermüdlich die Schleife **Fetch – Decode – Execute**
abarbeitet. Diese Schleife ist blind nach außen: Sie holt Befehl um Befehl und kennt
nur das, was im Programm steht. Doch die Welt um den Prozessor herum ist voller
Ereignisse, die *irgendwann* passieren – eine Taste wird gedrückt, ein Byte trifft an
der seriellen Schnittstelle ein, eine Millisekunde ist vergangen, ein Rechenfehler
tritt auf. Die zentrale Frage dieses Kapitels lautet:

> **Wie erfährt eine CPU, die stur ihr Programm abarbeitet, dass draußen etwas
> passiert ist?**

Es gibt genau zwei Antworten – **ständig nachsehen** (Polling) oder **sich
unterbrechen lassen** (Interrupt). Dieses Kapitel erklärt beide, den Unterschied
zwischen einer **Ausnahme** (synchron) und einem **Interrupt** (asynchron), was beim
Unterbrechen konzeptionell geschieht, und warum man dafür einen eigenen
Hardwarebaustein – den **Interrupt-Controller** – braucht.

Wie immer bleiben wir beim Konzept und verweisen für die Hardware-Details nach unten:
Den echten Trap-Pfad unseres Kerns Takt für Takt zeigt [V5](V5-trap-irq-detail.md),
die beiden Interrupt-Bausteine CLINT und PLIC erklären [Kapitel 12](12-clint-plic.md)
(Theorie) und [K5](K5-code-clint-plic.md) (Code). G11 ist die Landkarte dazu.

---

## G11.1 Das Grundproblem: Polling gegen Interrupt

Nehmen wir ein konkretes Beispiel: Die CPU wartet darauf, dass über die serielle
Schnittstelle (UART) ein Byte eintrifft. Die Hardware hat dafür ein Statusbit –
nennen wir es `rx_valid` – das auf 1 geht, sobald ein Byte bereitliegt. Wie bekommt
die CPU dieses Byte?

**Weg 1 – Polling (aktives Warten).** Die CPU fragt in einer Schleife immer wieder
nach: „Ist schon was da? Nein. Ist schon was da? Nein. Ist schon was da? Ja!" Erst
dann liest sie das Byte.

```
   warte:
       lw   t0, (status)      // Statusregister lesen
       andi t0, t0, RX_VALID  // das 'Byte da?'-Bit herausmaskieren
       beqz t0, warte         // noch nichts -> nochmal nachsehen
       ... Byte abholen ...
```

**Weg 2 – Interrupt (passives Warten).** Die CPU macht etwas anderes (oder schläft)
und lässt sich von der Hardware **anstupsen**, sobald das Byte da ist. Erst dann
springt sie kurz in eine Behandlungsroutine, holt das Byte ab und macht weiter, wo
sie unterbrochen wurde.

📐 **Diagramm – die zwei Wege im Vergleich:**

```mermaid
flowchart TD
    subgraph P["Polling – die CPU fragt selbst"]
        P1["Hauptprogramm"] --> P2{"Byte da?"}
        P2 -- "nein" --> P2
        P2 -- "ja" --> P3["Byte abholen"]
        P3 --> P1
    end
    subgraph I["Interrupt – die Hardware meldet sich"]
        I1["Hauptprogramm<br/>laeuft ungestoert"] --> I2["... rechnet weiter ..."]
        I2 --> I1
        HW["UART: Byte da!"] -. "unterbricht" .-> ISR["Handler:<br/>Byte abholen"]
        ISR -. "kehrt zurueck" .-> I2
    end
```

Der Unterschied ist fundamental: Beim **Polling** bestimmt die **CPU**, *wann*
nachgesehen wird; beim **Interrupt** bestimmt das **Ereignis**, wann die CPU
reagiert.

## G11.2 Vor- und Nachteile – und die Latenz

Beide Wege haben ihre Berechtigung. Die Wahl hängt davon ab, wie häufig und wie
dringend das Ereignis ist.

| Kriterium | Polling | Interrupt |
|-----------|---------|-----------|
| CPU-Last bei seltenem Ereignis | hoch (dreht Leerschleifen) | niedrig (CPU ist frei) |
| Reaktionszeit (Latenz) | gut, *wenn* oft gepollt wird | gut und gleichmäßig |
| Programmkomplexität | niedrig (einfache Schleife) | höher (Handler, Kontext retten) |
| Mehrere Quellen gleichzeitig | mühsam (jede einzeln abfragen) | sauber (Controller priorisiert) |
| Stromverbrauch | hoch (CPU immer aktiv) | niedrig (CPU kann schlafen) |
| Vorhersagbarkeit (Echtzeit) | sehr gut (determiniert) | gut, aber mit Sprung-Overhead |

💡 **Die Latenz-Betrachtung.** Latenz ist die Zeit zwischen „Ereignis tritt ein" und
„CPU reagiert darauf". Beim Polling hängt sie davon ab, *wie oft* gefragt wird: Pollt
die CPU nur alle 10 ms, kann ein Byte bis zu 10 ms liegen bleiben – und in der
Zwischenzeit vielleicht vom nächsten Byte überschrieben werden. Pollt sie dagegen in
einer engen Schleife, ist die Latenz winzig, aber die CPU tut **nichts anderes** mehr
– sie verbrennt 100 % Rechenzeit mit Warten. Der Interrupt löst dieses Dilemma: Die
Latenz ist kurz *und* die CPU bleibt frei, weil die Hardware das „Nachsehen"
übernimmt.

⚠️ **Polling ist nicht grundsätzlich schlecht.** Für sehr häufige, sehr schnelle
Ereignisse (z. B. ein eng getakteter Datenstrom) kann Polling sogar *schneller* sein
als ein Interrupt – denn jeder Interrupt kostet seinerseits Zeit: Zustand retten,
springen, zurückkehren (G11.4). Diesen festen Aufwand nennt man **Interrupt-Overhead**.
Die Faustregel: *selten und dringend → Interrupt; ständig und schnell → Polling.*

🔧 **In unserem Projekt** nutzen wir **beides**. Die SBI-Konsole holt UART-Bytes
überwiegend per Polling ab (einfach und völlig ausreichend für eine Textkonsole),
während der **Timer** zwingend als Interrupt läuft – nur so kann das Betriebssystem
einem Nutzerprogramm die CPU wieder entreißen (G11.7). Der PLIC-Pfad für UART-RX als
*echter* externer Interrupt ist in der Hardware vorhanden und verifiziert, wird im
Normalbetrieb aber kaum gebraucht ([Kapitel 12](12-clint-plic.md)).

## G11.3 Ausnahme (synchron) gegen Interrupt (asynchron)

Beide – Ausnahme und Interrupt – führen zu demselben Mechanismus: Die CPU verlässt
ihr Programm und springt in eine Behandlungsroutine. RISC-V fasst beide unter dem
Oberbegriff **Trap** zusammen. Der Unterschied liegt im **Auslöser**:

- **Ausnahme (Exception) – synchron.** Sie wird vom **gerade ausgeführten Befehl
  selbst** verursacht. Derselbe Befehl, an derselben Stelle, löst sie reproduzierbar
  immer wieder aus. Sie ist Teil des Programmablaufs – nur eben ein unerwarteter.
- **Interrupt – asynchron.** Er kommt von **außen** und hat mit dem gerade laufenden
  Befehl nichts zu tun. Er kann (fast) jederzeit eintreffen; wann genau, ist aus
  Sicht des Programms zufällig.

Das Wortpaar **synchron / asynchron** meint genau das: synchron = „im Takt mit dem
Programm", vom Befehl ausgelöst; asynchron = „unabhängig vom Programm", von der Welt
ausgelöst.

| | Ausnahme (Exception) | Interrupt |
|---|---|---|
| Auslöser | der laufende Befehl | ein äußeres Ereignis |
| Zeitpunkt | determiniert, reproduzierbar | zufällig, jederzeit |
| Verhältnis zum Befehl | *dieser* Befehl ist schuld | kein Befehl ist schuld |
| Beispiele | Division durch 0, illegaler Befehl, Seitenfehler, `ecall` | Timer abgelaufen, UART-Byte, Taste gedrückt |
| Wiederholbar? | ja – gleicher Befehl, gleicher Trap | nein – hängt vom Zeitpunkt ab |

📐 **Beispiele, nebeneinandergelegt:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 240" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="20" y="16" width="300" height="26" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="34" text-anchor="middle" fill="#10233f">SYNCHRON &#183; Ausnahme</text>

  <rect x="40" y="62" width="200" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="50" y="80" fill="#10233f" font-family="DejaVu Sans Mono, monospace">div t0, t1, zero</text>
  <line x1="240" y1="75" x2="250" y2="75" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="248,69 262,75 248,81" fill="#b23b3b"/>
  <text x="266" y="79" fill="#b23b3b" font-size="11">Trap genau hier</text>
  <text x="50" y="106" fill="#3a5a8c" font-size="11">Division durch 0</text>

  <rect x="40" y="124" width="200" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="50" y="142" fill="#10233f" font-family="DejaVu Sans Mono, monospace">.word 0xFFFFFFFF</text>
  <line x1="240" y1="137" x2="250" y2="137" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="248,131 262,137 248,143" fill="#b23b3b"/>
  <text x="266" y="141" fill="#b23b3b" font-size="11">Trap genau hier</text>
  <text x="50" y="168" fill="#3a5a8c" font-size="11">illegaler Befehl</text>

  <text x="40" y="202" fill="#10233f" font-size="11">Derselbe Befehl loest den Trap reproduzierbar aus.</text>

  <line x1="335" y1="16" x2="335" y2="214" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="4 3"/>

  <rect x="350" y="16" width="300" height="26" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="34" text-anchor="middle" fill="#10233f">ASYNCHRON &#183; Interrupt</text>

  <rect x="370" y="62" width="150" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="380" y="80" fill="#10233f" font-family="DejaVu Sans Mono, monospace">addi t0, t0, 1</text>
  <rect x="370" y="98" width="150" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="380" y="116" fill="#10233f" font-family="DejaVu Sans Mono, monospace">lw t1, (a0)</text>

  <polygon points="520,93 534,88 534,98" fill="#b23b3b"/>
  <line x1="534" y1="93" x2="630" y2="93" stroke="#b23b3b" stroke-width="1.6"/>
  <text x="536" y="82" fill="#b23b3b" font-size="11">Timer feuert &#8594; Trap</text>
  <text x="536" y="112" fill="#3a5a8c" font-size="11">dazwischen, egal wo</text>

  <text x="370" y="156" fill="#3a5a8c" font-size="11">[UART: Byte da] &#8594; Trap an der</text>
  <text x="370" y="172" fill="#3a5a8c" font-size="11">naechsten Befehlsgrenze</text>
  <text x="370" y="202" fill="#10233f" font-size="11">Kein Befehl ist schuld; kommt von aussen.</text>
</svg>

💡 **Ein Sonderfall: der absichtliche Trap.** Nicht jede Ausnahme ist ein Fehler.
Der Befehl `ecall` *will* einen Trap auslösen – er ist die kontrollierte Tür vom
Nutzerprogramm in den Kernel bzw. vom Kernel in die Firmware. Technisch ist `ecall`
eine synchrone Ausnahme, inhaltlich ein Dienstwunsch. Genau darüber bittet der
Linux-Kernel unsere SBI um Dienste ([Kapitel 16](16-sbi.md)).

⚠️ **Warum die Unterscheidung in der Hardware wichtig ist.** Unser Kern erkennt die
beiden an *verschiedenen Stellen* seiner Zustandsmaschine: Ausnahmen fallen im
Ausführungszustand an (*während* der Befehl läuft), Interrupts werden nur **an
Befehlsgrenzen** geprüft (*bevor* der nächste Befehl geholt wird). Das oberste Bit
des Ursachenregisters `mcause` sagt hinterher, welche Art es war. Den genauen Pfad
und die Codes zeigt [V5.2](V5-trap-irq-detail.md); hier genügt: *Ausnahme = der
Befehl, Interrupt = die Welt.*

## G11.4 Was beim Trap geschieht – der Ablauf im Konzept

Egal ob Ausnahme oder Interrupt – sobald die CPU einen Trap annimmt, läuft immer
dieselbe Grundchoreografie ab. Sie muss gewährleisten, dass das unterbrochene
Programm hinterher **nahtlos weiterlaufen** kann, als wäre nichts geschehen. Das ist
der Kern der ganzen Sache: Ein Interrupt darf das Hauptprogramm nicht beschädigen.

Vier Schritte:

1. **Wo war ich? – Rücksprungziel merken.** Die CPU speichert die Adresse, an der sie
   unterbrochen wurde (in RISC-V: in `mepc` bzw. `sepc`), damit sie später genau dort
   wieder aufsetzen kann.
2. **Warum bin ich hier? – Ursache festhalten.** Sie notiert den Grund (in `mcause`):
   Timer? Illegaler Befehl? So weiß die Behandlungsroutine, was zu tun ist.
3. **Ab in den Handler.** Die CPU springt an eine vorab festgelegte Adresse – die
   **Trap-Vektor-Adresse** (`mtvec`/`stvec`). Dort liegt die **ISR** (Interrupt
   Service Routine), die Behandlungsroutine. Weitere Interrupts werden dabei zunächst
   gesperrt, damit der Handler in Ruhe starten kann.
4. **Bearbeiten und zurückkehren.** Der Handler rettet zuerst die Register, die er
   benutzen wird (den **Kontext**), erledigt seine Arbeit, stellt den Kontext wieder
   her und kehrt mit einem speziellen Befehl (`mret`/`sret`) zum gemerkten
   Rücksprungziel zurück. Das Hauptprogramm läuft weiter, als sei nichts gewesen.

📐 **Diagramm – der ISR-Ablauf:**

```mermaid
sequenceDiagram
    participant MP as Hauptprogramm
    participant HW as CPU-Hardware
    participant ISR as Handler (ISR)
    MP->>MP: fuehrt Befehl N aus
    Note over HW: Ereignis trifft ein (Timer/UART/...)
    HW->>HW: 1. Ruecksprung merken (mepc <- PC)
    HW->>HW: 2. Ursache sichern (mcause)
    HW->>HW: 3. Interrupts sperren, priv hoch
    HW->>ISR: Sprung nach mtvec/stvec
    ISR->>ISR: Kontext retten (Register sichern)
    ISR->>ISR: Ereignis bearbeiten
    ISR->>ISR: Kontext wiederherstellen
    ISR->>HW: mret / sret
    HW->>MP: zurueck zu Befehl N (aus mepc)
    MP->>MP: laeuft nahtlos weiter
```

💡 **Der Unterschied zwischen Ausnahme und Interrupt beim Rücksprungziel.** Bei einem
Interrupt wurde der unterbrochene Befehl noch *gar nicht* ausgeführt – das
Rücksprungziel ist genau dieser Befehl, er wird nachgeholt. Bei einem `ecall` dagegen
ist der auslösende Befehl *fertig*; würde man genau dorthin zurückspringen, löste er
sofort denselben Trap erneut aus – eine Endlosschleife. Deshalb muss der Handler das
Rücksprungziel beim `ecall` um einen Befehl weiterschieben. Dieses feine, aber
entscheidende Detail – „asynchron vor den Befehl, synchron hinter den Befehl" – ist in
[V5.6/V5.7](V5-trap-irq-detail.md) Takt für Takt belegt.

🔧 **Kontext retten – wer macht das?** Die *Hardware* sichert nur das Nötigste (PC,
Ursache, Status). Alle Arbeitsregister, die der Handler anfasst, muss die *Software*
sichern. In unseren Tests übernimmt das bequem das GCC-Attribut
`interrupt("machine")`: Der Compiler fügt am Anfang automatisch das Retten der
benutzten Register ein und am Ende das `mret` ([Kapitel 12.7](12-clint-plic.md)).

## G11.5 Warum ein Interrupt-Controller? Viele Quellen ordnen

Ein einzelnes Ereignis könnte man noch mit einer einzelnen Leitung in die CPU führen.
Doch ein echtes System hat *viele* Interrupt-Quellen: Timer, UART, Netzwerk, Tastatur,
Festplatte … Hier entstehen drei Probleme, die eine CPU allein nicht sauber löst:

- **Bündelung:** Die CPU hat nur wenige Interrupt-Eingänge, aber es gibt dutzende
  Quellen. Jemand muss sie zusammenfassen.
- **Priorität:** Was, wenn zwei Quellen *gleichzeitig* melden? Es braucht eine
  Rangfolge – ein Netzwerkpaket ist dringender als ein langsamer Konsolendruck.
- **Maskierung:** Manchmal will man bestimmte Quellen vorübergehend **stummschalten**
  (engl. *mask*), ohne sie ganz abzuschalten – etwa während einer heiklen Operation.

Genau dafür gibt es den **Interrupt-Controller**: einen kleinen Hardwarebaustein, der
*zwischen* den Quellen und der CPU sitzt, alle Meldungen sammelt, nach Priorität und
Freigabe filtert und der CPU am Ende *einen* aufbereiteten Interrupt präsentiert.

📐 **Diagramm – der Controller als Trichter:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 200" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="65" y="14" text-anchor="middle" fill="#10233f" font-size="11">Quellen</text>
  <text x="325" y="14" text-anchor="middle" fill="#10233f" font-size="11">Interrupt-Controller</text>
  <text x="580" y="14" text-anchor="middle" fill="#10233f" font-size="11">CPU</text>

  <rect x="20" y="24" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="40" text-anchor="middle" fill="#10233f" font-size="11">Timer</text>
  <rect x="20" y="54" width="90" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="70" text-anchor="middle" fill="#10233f" font-size="11">UART-RX</text>
  <rect x="20" y="84" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="100" text-anchor="middle" fill="#10233f" font-size="11">Netzwerk</text>
  <rect x="20" y="114" width="90" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="130" text-anchor="middle" fill="#10233f" font-size="11">SPI</text>
  <rect x="20" y="144" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="160" text-anchor="middle" fill="#10233f" font-size="11">Taste</text>

  <line x1="110" y1="36" x2="225" y2="96" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="66" x2="225" y2="100" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="96" x2="225" y2="104" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="126" x2="225" y2="108" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="156" x2="225" y2="112" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="225" cy="104" r="3" fill="#3a5a8c"/>

  <rect x="230" y="56" width="190" height="96" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="325" y="80" text-anchor="middle" fill="#10233f">Freigabe (enable)</text>
  <text x="325" y="100" text-anchor="middle" fill="#10233f">Prioritaet</text>
  <text x="325" y="120" text-anchor="middle" fill="#10233f">Schwelle / Maske</text>
  <text x="325" y="142" text-anchor="middle" fill="#3a5a8c" font-size="10">sammeln &#183; filtern &#183; ordnen</text>

  <line x1="420" y1="104" x2="516" y2="104" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="516,99 528,104 516,109" fill="#3a5a8c"/>
  <text x="470" y="96" text-anchor="middle" fill="#3a5a8c" font-size="10">eine Leitung</text>

  <rect x="530" y="82" width="100" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="580" y="108" text-anchor="middle" fill="#10233f">Trap</text>
</svg>

In der RISC-V-Welt – und damit in unserem Projekt – ist diese Aufgabe auf **zwei**
Bausteine verteilt:

| Baustein | voller Name | zuständig für | Quellen |
|----------|-------------|---------------|---------|
| **CLINT** | Core-Local Interruptor | Timer + Software-Interrupt | `mtime`/`mtimecmp`, `msip` |
| **PLIC**  | Platform-Level Interrupt Controller | externe Geräte | UART-RX, (später) Netzwerk, SPI … |

Der **CLINT** ist für die *kernlokalen* Interrupts da (Timer und der von der CPU
selbst ausgelöste Software-Interrupt); der **PLIC** priorisiert und bündelt die
*externen* Gerätequellen und reicht die wichtigste als eine einzige Leitung weiter.
Wie beide intern aufgebaut sind, zeigen [Kapitel 12](12-clint-plic.md) und
[K5](K5-code-clint-plic.md) – hier reicht: Timer kommt vom CLINT, Geräte kommen vom
PLIC.

## G11.6 Die vier Begriffe: Priorität, Maskierung, Verschachtelung, Latenz

Rund um Interrupts kreisen immer dieselben vier Konzepte. Wer sie einmal sauber
auseinanderhält, versteht jedes Interrupt-System.

**Priorität.** Stehen mehrere Interrupts gleichzeitig an, muss eine Rangfolge
entscheiden, welcher zuerst drankommt. RISC-V legt für die kernlokalen Interrupts eine
feste Reihenfolge fest (grob: extern vor Software vor Timer, Machine vor Supervisor);
der PLIC vergibt zusätzlich eine *einstellbare* Priorität pro Gerätequelle. So kann
ein wichtiges Gerät ein unwichtiges überholen.

**Maskierung (Freigabe).** Nicht jeder Interrupt soll immer durchkommen. Mit
**Freigabebits** (`mie`) schaltet man einzelne Quellen scharf oder stumm; ein
**globaler Schalter** (`mstatus.MIE`) sperrt *alle* Interrupts auf einen Schlag. Das
braucht man z. B., wenn der Code gerade an gemeinsamen Daten arbeitet (siehe unten).

**Verschachtelung (nested interrupts).** Darf ein *dringenderer* Interrupt einen
gerade laufenden Handler selbst wieder unterbrechen? Wenn ja, spricht man von
**verschachtelten** Interrupts. Das verkürzt die Reaktionszeit für wichtige
Ereignisse, macht die Handler aber komplizierter (jeder muss unterbrechbar sein). Beim
Trap-Eintritt sperrt die Hardware zunächst alle Interrupts; ein Handler, der
Verschachtelung *will*, gibt sie bewusst wieder frei.

> ⚠️ **In unserem Kern:** Nach dem Trap-Eintritt steht `mstatus.MIE` auf 0 – weitere
> Interrupts sind erst einmal **gesperrt**. Unsere Handler sind kurz und geben die
> Interrupts *nicht* wieder frei; sie laufen also **nicht verschachtelt**. Das ist für
> ein überschaubares System die sichere, einfache Wahl. Die Hardware-Sicht auf das
> Sperren (`MPIE <- MIE`, `MIE <- 0`) steht in [V5.5](V5-trap-irq-detail.md).

**Interrupt-Latenz.** Die Zeit vom Eintreffen des Ereignisses bis zum ersten
nützlichen Befehl im Handler. Sie setzt sich zusammen aus: *(a)* evtl. Warten, bis der
aktuelle Befehl fertig ist (unser Kern nimmt Interrupts nur an Befehlsgrenzen an),
*(b)* dem Hardware-Eintritt (Sichern, Springen) und *(c)* dem Kontextretten in der
ISR. Wer niedrige Latenz braucht, hält Handler kurz und sperrt Interrupts selten.

| Begriff | Frage, die er beantwortet | Stellschraube |
|---------|---------------------------|---------------|
| Priorität | Wer zuerst, wenn mehrere? | feste Rangfolge + PLIC-`priority` |
| Maskierung | Welche Quellen sind scharf? | `mie` (einzeln), `mstatus.MIE` (global) |
| Verschachtelung | Darf ein Handler unterbrochen werden? | Interrupts im Handler wieder freigeben? |
| Latenz | Wie schnell reagiert die CPU? | Handler kurz halten, selten maskieren |

## G11.7 Das Problem der gemeinsamen Daten

Interrupts bringen eine subtile Gefahr mit: Ein Handler kann **mitten in** eine
Operation des Hauptprogramms hineinplatzen. Teilen sich beide eine Variable, kann das
Chaos geben. Das klassische Beispiel ist ein Zähler, den beide erhöhen – „erhöhen" ist
in RISC-V *kein* einzelner Befehl, sondern drei (laden, +1, zurückschreiben). Feuert
der Interrupt genau zwischen „laden" und „zurückschreiben", arbeitet der Handler mit
einem veralteten Wert, und eine Erhöhung geht verloren. Solche Abschnitte, die „am
Stück" laufen müssen, heißen **kritische Abschnitte**.

Es gibt zwei Werkzeuge dagegen:

- **Interrupts kurz sperren.** Für den kritischen Abschnitt setzt man `mstatus.MIE`
  auf 0 – dann kann kein Interrupt dazwischenfunken. Nur für ganz kurze Abschnitte
  geeignet, denn solange steigt die Latenz aller anderen Interrupts.
- **Atomare Befehle / Spinlocks.** Die A-Extension von RISC-V bietet Befehle, die
  „laden–ändern–zurückschreiben" **in einem unteilbaren Schritt** erledigen oder ein
  **Spinlock** bauen, das mehrere Beteiligte koordiniert. Das ist der skalierbare Weg,
  besonders bei mehreren Kernen.

💡 Dieses Thema hat sein eigenes Kapitel: Das *Warum* und die Befehle stehen in
[V6 – Atomare Befehle](V6-atomics-detail.md); wie ein Linux-Kernel-Modul solche
Nebenläufigkeit in der Praxis absichert, streift [S7](S7-kernel-modul.md). Hier genügt
die Einsicht: *Interrupts machen Nebenläufigkeit real – und Nebenläufigkeit braucht
Schutz.*

## G11.8 Bezug Projekt: Timer und externe IRQ in unserem Kern

Fügen wir die Konzepte zu dem zusammen, was unser RISC-V tatsächlich tut. Drei
Interrupt-Leitungen gehen in den Kern – alle drei haben wir in diesem Buch gebaut und
verifiziert:

| Leitung | Quelle | `mip`-Bit | Zweck bei uns |
|---------|--------|-----------|---------------|
| `irq_timer` | CLINT (`mtime ≥ mtimecmp`) | 7 (MTIP) | Herzschlag des Betriebssystems |
| `irq_soft`  | CLINT (`msip`) | 3 (MSIP) | von der CPU selbst ausgelöst (z. B. Kern-zu-Kern) |
| `irq_ext`   | PLIC (externe Quelle) | 11 (MEIP) | Geräte, bei uns UART-RX (`src` Bit 1) |

🔧 **Der Timer als Herzschlag.** Der wichtigste Interrupt ist der **Timer**. Ohne ihn
könnte ein Nutzerprogramm die CPU für immer belegen – das Betriebssystem bekäme sie
nie zurück. Der CLINT feuert, sobald sein frei laufender Zähler `mtime` den von
Software gesetzten Vergleichswert `mtimecmp` erreicht. Der Handler setzt `mtimecmp`
einfach um ein Intervall weiter – und schon kommt der nächste Tick nach genau dieser
Zeit. Das ist das „periodischer Tick"-Muster, mit dem jedes Betriebssystem zwischen
Prozessen umschaltet (**Scheduling**). Die Hardware-Details dazu: [Kapitel
12.2](12-clint-plic.md) und [K5.4](K5-code-clint-plic.md).

💡 **Wie Linux getaktet wird – über den Supervisor-Timer-Interrupt.** Hier wird es
interessant: Der Linux-Kernel läuft in **S-Mode** und möchte seinen Timer-Tick
*direkt* bekommen. Den *Maschinen*-Timer (CLINT) darf aber nur **M-Mode** stellen.
Die Lösung ist das Zusammenspiel von Hardware und unserer SBI-Firmware:

1. Der Kernel bittet per `ecall` (SBI-Aufruf) um einen Timer zu einem bestimmten
   Zeitpunkt.
2. Die M-Mode-Firmware stellt den CLINT (`mtimecmp`) und reicht den eintreffenden
   Maschinen-Timer-Interrupt per **Delegation** als **Supervisor-Timer-Interrupt**
   (`STIP`, `mcause` 0x8000_0005) an S-Mode weiter.
3. Für den Kernel sieht es aus wie sein eigener, ganz normaler Timer – obwohl darunter
   unsere SBI die Arbeit macht. Er kehrt mit `sret` selbst zurück, ohne weiteren Umweg
   über die Firmware.

So wird aus unserem schlichten Zähler der **Scheduler-Takt von Linux**. Den
Delegations-Mechanismus und warum gerade der Timer delegiert wird, zeigen
[Kapitel 12.6](12-clint-plic.md), [16 – SBI](16-sbi.md) und – Takt für Takt –
[V5.8](V5-trap-irq-detail.md).

🔧 **Der externe Pfad (PLIC → UART).** Die einzige belegte PLIC-Quelle ist bei uns der
UART-Empfang: Sobald ein Byte anliegt, setzt der PLIC `irq_ext` und die CPU kann es per
Interrupt abholen (statt zu pollen). Die übrigen sechs PLIC-Quellen sind reserviert –
dort ließen sich später Ethernet oder SPI anschließen. Dieser Pfad ist gebaut und im
Selbsttest `test_m6.c` **verifiziert** (3/3: Timer, Software, extern), wird im
Normalbetrieb der SBI-Konsole aber selten genutzt ([Kapitel 12.7](12-clint-plic.md)).

## G11.9 Zusammenfassung

- Eine CPU erfährt von äußeren Ereignissen auf zwei Arten: **Polling** (die CPU fragt
  selbst nach) oder **Interrupt** (die Hardware stupst die CPU an). Faustregel:
  *selten und dringend → Interrupt; ständig und schnell → Polling.*
- Polling kostet CPU-Zeit und Strom; der Interrupt hält die CPU frei, kostet aber
  festen **Overhead** pro Ereignis. Die **Latenz** entscheidet in beiden Fällen über
  die Reaktionsgüte.
- **Ausnahme (synchron)** kommt vom laufenden Befehl (Division durch 0, illegaler
  Befehl, `ecall`); **Interrupt (asynchron)** kommt von außen (Timer, UART). RISC-V
  fasst beide als **Trap** zusammen; das oberste `mcause`-Bit unterscheidet sie.
- Beim Trap läuft immer dieselbe Choreografie: **Rücksprung merken → Ursache sichern →
  in den Handler (ISR) springen → bearbeiten → zurückkehren** – so, dass das
  Hauptprogramm nahtlos weiterläuft. Der echte Pfad steht in [V5](V5-trap-irq-detail.md).
- Der **Interrupt-Controller** bündelt viele Quellen, **priorisiert** und
  **maskiert** sie. In RISC-V: **CLINT** (Timer + Software) und **PLIC** (externe
  Geräte) – siehe [Kapitel 12](12-clint-plic.md) / [K5](K5-code-clint-plic.md).
- Die vier Kernbegriffe: **Priorität** (wer zuerst), **Maskierung** (wer scharf),
  **Verschachtelung** (Handler unterbrechbar?), **Latenz** (wie schnell). Unsere
  Handler laufen bewusst **nicht verschachtelt**.
- Interrupts schaffen **Nebenläufigkeit** und damit das Problem **gemeinsamer Daten** –
  gelöst durch kurzes Sperren oder **atomare Befehle/Spinlocks** ([V6](V6-atomics-detail.md)).
- In unserem Kern: `irq_timer` (CLINT, Bit 7), `irq_soft` (CLINT, Bit 3), `irq_ext`
  (PLIC/UART, Bit 11), alle verifiziert. **Linux** wird über den delegierten
  **Supervisor-Timer-Interrupt** getaktet, den unsere SBI bereitstellt
  ([16](16-sbi.md)).

---

*Das Prinzip der Privilegien, CSRs und Traps vertieft [Kapitel 10](10-privilegien-csr-traps.md);
den Trap-Pfad Takt für Takt zeigt [V5](V5-trap-irq-detail.md); die beiden
Interrupt-Bausteine erklären [Kapitel 12](12-clint-plic.md) (Theorie) und
[K5](K5-code-clint-plic.md) (Code).*
