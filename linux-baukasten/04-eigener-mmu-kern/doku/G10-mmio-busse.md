# G10 – Memory-mapped I/O und Busprotokolle

Dieses Grundlagen-Kapitel beantwortet eine Frage, die bisher nur beiläufig fiel:
*Wie spricht eine CPU überhaupt mit der Außenwelt?* Die CPU rechnet, holt Befehle,
beschreibt Register – aber eine LED leuchtet davon nicht, und ein Zeichen erscheint
nicht von selbst auf der seriellen Leitung. Dazwischen liegt ein Mechanismus, der so
schlicht ist, dass man ihn leicht übersieht: **Memory-mapped I/O** und das kleine
**Busprotokoll**, über das jeder Zugriff läuft.

G10 ist die **Konzept-Ebene**. Es erklärt die Idee, die Begriffe und das Warum. Den
*echten Verilog-Code* unseres SoC – welches `is_*`-Signal feuert, wie `mem_rdata`
und `mem_ready` entstehen, wie die SDRAM-Adapter-FSM aussieht – zeigen
[Kapitel 14](14-soc-top.md) (Überblick) und [Vertiefung V7](V7-soc-bus-detail.md)
(Takt für Takt). Wer nach diesem Kapitel „aber wie steht das wirklich da?" fragt,
schlägt dort nach. Hier geht es um das Modell dahinter.

## G10.1 Das Problem: die CPU kennt nur Speicher

Eine CPU kann im Grunde erstaunlich wenig. Sie kann rechnen, vergleichen, springen –
und sie kann **aus dem Speicher lesen** und **in den Speicher schreiben**. Ein
RISC-V-Kern hat dafür genau zwei Befehlsfamilien, die den Prozessor verlassen:
`lw`/`lh`/`lb` (laden) und `sw`/`sh`/`sb` (speichern). Das ist die *gesamte*
Außenschnittstelle der Recheneinheit.

Nun will man aber nicht nur mit RAM reden, sondern mit **Peripherie**: einer UART,
einem Timer, LEDs, später einem Interrupt-Controller. Diese Geräte sind kein
Speicher. Wie bringt man eine CPU, die nur `lw`/`sw` kennt, dazu, ein Gerät
anzusteuern?

Es gibt historisch zwei Antworten darauf.

## G10.2 Zwei Wege: Port-mapped vs. Memory-mapped I/O

**Port-mapped I/O (PMIO).** Manche Architekturen – klassisch die x86-Welt – geben der
CPU einen *zweiten*, getrennten Adressraum nur für Geräte, mit *eigenen* Befehlen.
Auf x86 heißen sie `IN` und `OUT`. Ein Port wie `0x3F8` (die klassische serielle
Schnittstelle COM1) liegt **nicht** im Speicheradressraum; er ist über eine separate
Steuerleitung (`M/IO#`) als „I/O" markiert. Speicher und Geräte haben also zwei
völlig getrennte Welten mit zwei getrennten Befehlssätzen.

**Memory-mapped I/O (MMIO).** Der andere Weg verzichtet auf den zweiten Adressraum
komplett. Geräte-Register bekommen einfach **Adressen im normalen Speicheradressraum**.
Will die CPU ein Byte senden, schreibt sie es mit einem ganz normalen `sw` an die
Adresse, unter der das UART-Senderegister verdrahtet ist. Es gibt keine
Spezialbefehle – ein Geräte-Zugriff *sieht aus wie* ein Speicherzugriff und ist für
die CPU ununterscheidbar davon.

| | Port-mapped I/O | Memory-mapped I/O |
|---|---|---|
| Adressraum | eigener I/O-Raum, getrennt | derselbe wie RAM |
| Befehle | spezielle (`IN`/`OUT`) | normale Lade-/Speicherbefehle |
| Zusatz-Signal | ja (`M/IO#` o. ä.) | nein |
| Zeiger in C möglich? | nein (braucht Inline-Asm) | ja – ein Zeiger genügt |
| typisch für | x86 (Alt-Lasten) | ARM, RISC-V, fast alles Moderne |

💡 **Hintergrund – warum RISC-V rein memory-mapped ist.** RISC-V hat **keine**
I/O-Befehle. Es gibt kein `IN`, kein `OUT`, kein I/O-Adressraum-Bit. Das ist eine
bewusste Designentscheidung im Geist von RISC (Reduced Instruction Set): Je weniger
Spezialfälle die CPU kennen muss, desto kleiner und schneller wird sie. Jeder
Geräte-Zugriff läuft über dieselbe Lade-/Speicher-Logik wie ein RAM-Zugriff. Das
vereinfacht die Hardware (ein Datenpfad statt zwei) **und** die Software (ein
`volatile`-Zeiger statt Inline-Assembler). Genau das haben wir in
[Kapitel 15](15-bare-metal.md) ausgenutzt: `UART_TX` ist dort nichts weiter als ein
Zeiger auf eine Adresse.

## G10.3 Der Adressraum: wo RAM aufhört und Geräte anfangen

Wenn Geräte und RAM sich *einen* Adressraum teilen, muss jemand festlegen, welcher
Adressbereich zu was gehört. Diese Festlegung heißt **Speicherkarte** (memory map).
Sie ist ein Vertrag zwischen Hardware und Software: Die Hardware verdrahtet jedes
Gerät auf einen Adressbereich, und die Software greift genau dort zu.

📐 **Diagramm – der 32-Bit-Adressraum unseres SoC (schematisch):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 375" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="105" y="24" width="350" height="58" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="48" text-anchor="middle" fill="#10233f">SDRAM-Hauptspeicher</text>
  <text x="280" y="66" text-anchor="middle" fill="#10233f" font-size="11">(8 MiB, Tang Nano 20K)</text>

  <rect x="105" y="82" width="350" height="28" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="100" text-anchor="middle" fill="#10233f">...... Luecke ......</text>

  <rect x="105" y="110" width="350" height="32" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="130" text-anchor="middle" fill="#10233f">PLIC (ext. Interrupts)</text>

  <rect x="105" y="142" width="350" height="32" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="162" text-anchor="middle" fill="#10233f">CLINT (Timer, Software-IRQ)</text>

  <rect x="105" y="174" width="350" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="190" text-anchor="middle" fill="#10233f">UART RX (empfangen)</text>

  <rect x="105" y="198" width="350" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="214" text-anchor="middle" fill="#10233f">UART STAT (Status)</text>

  <rect x="105" y="222" width="350" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="238" text-anchor="middle" fill="#10233f">UART TX (senden)</text>

  <rect x="105" y="246" width="350" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="262" text-anchor="middle" fill="#10233f">GPIO / LEDs</text>

  <rect x="105" y="270" width="350" height="28" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="288" text-anchor="middle" fill="#10233f">...... Luecke ......</text>

  <rect x="105" y="298" width="350" height="50" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="327" text-anchor="middle" fill="#10233f">Boot-RAM (BRAM, 128 KiB)</text>

  <text x="95" y="28" text-anchor="end" fill="#3a5a8c" font-size="11">0xFFFF_FFFF</text>
  <text x="95" y="86" text-anchor="end" fill="#3a5a8c" font-size="11">0x8000_0000</text>
  <text x="95" y="114" text-anchor="end" fill="#3a5a8c" font-size="11">0x0C00_0000</text>
  <text x="95" y="146" text-anchor="end" fill="#3a5a8c" font-size="11">0x0201_0000</text>
  <text x="95" y="178" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0014</text>
  <text x="95" y="202" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_000C</text>
  <text x="95" y="226" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0008</text>
  <text x="95" y="250" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0000</text>
  <text x="95" y="302" text-anchor="end" fill="#3a5a8c" font-size="11">0x0002_0000</text>
  <text x="95" y="352" text-anchor="end" fill="#3a5a8c" font-size="11">0x0000_0000</text>

  <text x="465" y="50" fill="#2e7d32" font-size="11">hier laeuft spaeter Linux</text>
  <text x="465" y="90" fill="#b23b3b" font-size="11">mem_addr[31] == 1</text>
  <text x="465" y="214" fill="#10233f" font-size="11">Geraete-Register</text>
  <text x="465" y="306" fill="#b23b3b" font-size="11">mem_addr &lt; BRAM_WORDS*4</text>
  <text x="465" y="327" fill="#2e7d32" font-size="11">Firmware startet hier</text>
  <text x="465" y="352" fill="#2e7d32" font-size="11">CPU startet bei 0</text>
</svg>

Das Besondere an einer Speicherkarte: Das meiste ist **Lücke**. Von 4 GiB
Adressraum (32 Bit) sind nur ein paar Kilobyte RAM und eine Handvoll
Geräte-Register tatsächlich belegt. Adressen in den Lücken führen ins Leere – der
Adressdekoder lässt dort keinen Slave antworten (in unserem SoC liefert der Bus dann
einfach `0`, siehe [V7.3](V7-soc-bus-detail.md)).

Die **realen Adressen** unseres Projekts – sie sind in
[V7.2](V7-soc-bus-detail.md) direkt aus dem Verilog abgeleitet und gelten
unverändert auch für die Firmware:

| Adresse (Byte) | Gerät / Register | Zugriff |
|---|---|---|
| `0x0000_0000` .. `0x0001_FFFF` | Boot-RAM (BRAM, 128 KiB) | lesen + schreiben |
| `0x0200_0000` | GPIO / LEDs | schreiben |
| `0x0200_0008` | UART senden (TX) | schreiben |
| `0x0200_000C` | UART-Status (tx_busy, rx_has) | lesen |
| `0x0200_0014` | UART empfangen (RX) | lesen |
| `0x0201_0000` .. `0x0201_FFFF` | CLINT (mtime, mtimecmp, msip) | lesen + schreiben |
| `0x0C00_0000` .. `0x0CFF_FFFF` | PLIC (externe Interrupts) | lesen + schreiben |
| `0x8000_0000` .. | SDRAM-Hauptspeicher | lesen + schreiben |

> Die vollständige, maßgebliche Speicherkarte mit allen Dekodier-Regeln steht in
> **Anhang B** sowie in [Kapitel 1](01-einleitung.md). Dieses Kapitel zeigt nur den
> Ausschnitt, der für das Verständnis von MMIO nötig ist. Wenn hier und dort eine
> Zahl voneinander abweicht, gilt Anhang B.

💡 **Hintergrund – warum der Hauptspeicher so hoch liegt (`0x8000_0000`).** Das ist
RISC-V-Konvention. Das niedrige Ende des Adressraums bleibt für Boot-ROM und
Geräte-Register reserviert; der große, zusammenhängende Hauptspeicher wird nach
*oben* gelegt. Der Vorteil ist zugleich ein Hardware-Trick: Unser Adressdekoder
erkennt „ist das eine SDRAM-Adresse?" an einem **einzigen Bit** – `mem_addr[31]`.
Alles ab `0x8000_0000` hat dieses oberste Bit gesetzt. Billiger kann eine
Bereichsprüfung in Hardware nicht sein (siehe [V7.2](V7-soc-bus-detail.md)).

## G10.4 `volatile`: der Compiler muss die Geräte sehen

Memory-mapped I/O hat einen Haken, der in C regelmäßig zu rätselhaften Fehlern führt.
Für den Compiler sieht ein Geräte-Register aus wie *gewöhnlicher Speicher* – und
genau das ist das Problem. Ein optimierender Compiler nimmt sich bei normalem
Speicher große Freiheiten:

- Er **wiederholte Lesevorgänge entfernen**: Hat er eine Adresse einmal gelesen und
  der Wert „kann sich ja nicht geändert haben", liest er beim nächsten Mal den alten
  Wert aus einem CPU-Register statt neu vom Bus.
- Er **Schreibvorgänge zusammenfassen oder streichen**: Schreibt man zweimal
  hintereinander an dieselbe Adresse, ohne dazwischen zu lesen, hält er das erste
  Schreiben für überflüssig und lässt es weg.
- Er **Zugriffe umordnen**, wenn es die Daten erlauben.

Bei RAM sind all das korrekte, nützliche Optimierungen. Bei einem **Geräte-Register**
sind sie fatal, denn dort hat jeder Zugriff eine *Nebenwirkung* oder einen Wert, der
sich *von außen* ändert: Das Statusbit der UART wird von der Hardware gesetzt, nicht
vom Programm. Das Schreiben ins Senderegister stößt das Aussenden an – auch wenn
derselbe Wert schon drinstand.

Das Gegenmittel ist das Schlüsselwort **`volatile`**. Es sagt dem Compiler:
„Diese Speicherstelle kann sich außerhalb deiner Kontrolle ändern, und jeder Zugriff
darauf hat eine Bedeutung – optimiere *nichts* weg, fasse *nichts* zusammen, ordne
*nichts* um." Jeder `volatile`-Zugriff erzeugt im Maschinencode garantiert genau ein
`lw` bzw. `sw` – nicht mehr und nicht weniger.

🔧 **Beispiel – mit und ohne `volatile`:**

```c
// Register-Adressen als volatile-Zeiger (so wie in Kapitel 15)
#define UART_TX   (*(volatile unsigned*)0x02000008)
#define UART_STAT (*(volatile unsigned*)0x0200000C)

void putc(char c){
    while (UART_STAT & 1) { }     // warten, solange Sender busy (Bit0 = tx_busy)
    UART_TX = (unsigned char)c;   // Zeichen in das Senderegister schreiben
}
```

⚠️ **Falle – was ohne `volatile` passiert.** Ließe man das `volatile` in
`UART_STAT` weg, dürfte der Compiler die Warteschleife so übersetzen: „Lies
`UART_STAT` *einmal* vor der Schleife, dann prüfe immer denselben Wert." War das
Busy-Bit beim ersten Lesen 1, dreht sich die Schleife **für immer** – die CPU hängt,
obwohl die Hardware das Bit längst auf 0 gesetzt hat. Umgekehrt dürfte ohne
`volatile` am `UART_TX` ein zweimaliges `UART_TX = …` zu *einem* Schreiben
zusammengefasst werden, und ein Zeichen ginge verloren. Deshalb gilt: **Jedes
Hardware-Register wird in C immer über einen `volatile`-Zeiger angesprochen.** Das
ist keine Stil-, sondern eine Korrektheitsfrage.

💡 **Was `volatile` NICHT leistet.** `volatile` verhindert *Compiler*-Optimierung.
Es ist **kein** Speicherbarriere-Befehl für die Hardware und **kein** Ersatz für
`atomic`/Locks bei echter Nebenläufigkeit zwischen mehreren Kernen. Für die
Reihenfolge *zwischen* `volatile`-Zugriffen und *anderem* Speicher braucht man bei
großen Systemen zusätzlich Fence-Befehle (`fence`). In unserem Einkern-SoC genügt
`volatile`, weil die CPU ihre Buszugriffe ohnehin streng in Programmreihenfolge
abarbeitet (die CPU-FSM aus [V1](V1-datenpfad-detail.md)).

## G10.5 Der Bus: Leitungen, Master und Slaves

Wir haben jetzt eine Adresse und einen `volatile`-Zugriff. Aber *wie* kommt der
Zugriff physisch vom Prozessor zum Gerät? Über den **Bus** – den gemeinsamen
Verbindungsweg zwischen der CPU und allem, worauf sie zugreift.

Ein Bus besteht aus drei Gruppen von Leitungen:

- **Adressleitungen** tragen die Adresse des Zugriffs (bei uns 32 Bit:
  `mem_addr[31:0]`). Sie sagen „*wohin*".
- **Datenleitungen** tragen die eigentlichen Werte – in der einen Richtung die zu
  schreibenden Daten (`mem_wdata`), in der anderen die gelesenen (`mem_rdata`). Sie
  sagen „*was*".
- **Steuerleitungen** regeln den Ablauf: Wird gelesen oder geschrieben? Liegt gerade
  überhaupt ein Zugriff an? Ist er schon fertig? Bei uns sind das `mem_valid`
  (Anfrage liegt an), `mem_wstrb` (schreiben, welche Bytes) und `mem_ready`
  (Antwort fertig). Sie sagen „*wann*" und „*in welche Richtung*".

Am Bus gibt es zwei Rollen:

- Ein **Master** *beginnt* Zugriffe. Er legt Adresse und Richtung an. In unserem SoC
  ist das **einzig und allein die CPU**.
- Ein **Slave** *antwortet* auf Zugriffe, wenn er adressiert ist. Boot-RAM, UART,
  CLINT, PLIC und SDRAM sind Slaves.

Komplexere Systeme haben *mehrere* Master (z. B. CPU und ein DMA-Controller, die
beide den Speicher ansprechen). Dann braucht es einen **Arbiter**, der entscheidet,
wer zuerst darf. Unser Bus ist bewusst minimal: **genau ein Master**, kein Arbiter,
keine Bursts, keine Out-of-Order-Antworten (siehe [V7.1](V7-soc-bus-detail.md)). Ein
Master, viele Slaves, ein Handshake pro Zugriff – mehr nicht.

📐 **Diagramm – ein Master, viele Slaves, ein Dekoder:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 250" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="270" y="18" width="120" height="48" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="330" y="38" text-anchor="middle" fill="#10233f">CPU</text>
  <text x="330" y="55" text-anchor="middle" fill="#10233f" font-size="11">(rv32ima)</text>
  <text x="400" y="40" fill="#b23b3b" font-size="11">der einzige MASTER</text>

  <line x1="330" y1="66" x2="330" y2="92" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="340" y="84" fill="#3a5a8c" font-size="10">Adresse / Daten / Steuerung</text>

  <rect x="240" y="92" width="180" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="330" y="117" text-anchor="middle" fill="#10233f">Adressdekoder</text>
  <text x="430" y="117" fill="#10233f" font-size="11">wer ist gemeint?</text>

  <circle cx="330" cy="132" r="3" fill="#3a5a8c"/>
  <line x1="330" y1="132" x2="75" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="195" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="315" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="435" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="555" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>

  <rect x="30" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="221" text-anchor="middle" fill="#10233f">BRAM</text>
  <rect x="150" y="196" width="90" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="195" y="221" text-anchor="middle" fill="#10233f">UART</text>
  <rect x="270" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="315" y="221" text-anchor="middle" fill="#10233f">CLINT</text>
  <rect x="390" y="196" width="90" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="435" y="221" text-anchor="middle" fill="#10233f">PLIC</text>
  <rect x="510" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="555" y="221" text-anchor="middle" fill="#10233f">SDRAM</text>

  <text x="650" y="186" text-anchor="end" fill="#b23b3b" font-size="11">die SLAVES</text>
</svg>

Der **Adressdekoder** ist das Herz dieses Bildes: Er schaut auf die Adressleitungen
und schaltet den Zugriff zum passenden Slave durch. In Hardware ist das genau der
Satz `is_ram`, `is_sdram`, `is_clint`, … aus [V7.2](V7-soc-bus-detail.md) – jedes
Signal ein Vergleich auf einen Adressbereich der Speicherkarte aus G10.3.

## G10.6 Der Handshake: req/ready und Wartezyklen

Der Dekoder sagt *wer*. Aber woher weiß die CPU, *wann* der Slave fertig ist? Nicht
alle Slaves sind gleich schnell: Das Boot-RAM antwortet in einem Takt, das SDRAM
braucht viele (die Kommando-Choreografie aus [Kapitel 13](13-sdram.md)). Eine CPU,
die stur „nach genau 1 Takt ist das Datum da" annähme, würde beim langsamen SDRAM
Müll lesen.

Die Lösung ist ein **Handshake** (auf Deutsch: Quittungsbetrieb). Statt einer festen
Zeit vereinbaren beide Seiten ein *Signalpaar*:

- Der Master zieht **`mem_valid` = 1** und hält Adresse, Richtung und
  (beim Schreiben) Daten **stabil**: „Ich will jetzt diesen Zugriff."
- Der Slave antwortet, *wenn er so weit ist*, mit **`mem_ready` = 1** für genau einen
  Takt: „Fertig." Bei einem Lesezugriff liegt in genau diesem Takt auch `mem_rdata`
  gültig an.

Die Zeit *dazwischen* – von `valid` bis `ready` – sind **Wartezyklen** (wait states).
Der Master wartet einfach, so lange es dauert. Dadurch ist dem Protokoll völlig egal,
ob die Antwort nach *einem* Takt kommt (RAM) oder nach *zwanzig* (SDRAM): Dasselbe
`valid`/`ready`-Spiel funktioniert für beide. Genau das macht einen req/ready-Bus so
bequem – man kann schnelle und langsame Geräte an denselben Bus hängen, ohne die CPU
zu ändern.

📐 **Diagramm – ein Schreibzugriff (CPU schreibt ein Byte in die UART):**

```mermaid
sequenceDiagram
    participant CPU as CPU (Master)
    participant Bus as Adressdekoder
    participant UART as UART (Slave)
    CPU->>Bus: mem_valid=1, mem_addr=0x02000008,<br/>mem_wdata='H', mem_wstrb=0b0001
    Note over Bus: Dekoder: is_utx feuert<br/>(Adresse == 0x02000008)
    Bus->>UART: Schreib-Freigabe + Datenbyte
    Note over UART: Byte ins Senderegister<br/>übernehmen, Aussenden anstoßen
    UART-->>CPU: mem_ready=1 (1 Takt)
    Note over CPU: Quittung erhalten →<br/>mem_valid auf 0, nächster Befehl
```

📐 **Diagramm – ein Lesezugriff mit Wartezyklen (CPU liest ein Wort aus SDRAM):**

```mermaid
sequenceDiagram
    participant CPU as CPU (Master)
    participant Bus as Adressdekoder
    participant SD as SDRAM (Slave, langsam)
    CPU->>Bus: mem_valid=1, mem_addr=0x80000040,<br/>mem_wstrb=0 (Lesen)
    Note over Bus: Dekoder: is_sdram feuert<br/>(mem_addr[31] == 1)
    Bus->>SD: Lese-Anfrage
    Note over SD: Wartezyklus 1 ...
    Note over SD: Wartezyklus 2 ...
    Note over SD: Wartezyklus 3 (Daten bereit)
    SD-->>CPU: mem_ready=1, mem_rdata=Datum (1 Takt)
    Note over CPU: Datum übernehmen →<br/>mem_valid auf 0
```

Der Unterschied zwischen beiden Diagrammen ist **nur die Zahl der Wartezyklen** –
das Protokoll ist identisch. Beim UART kommt `ready` quasi sofort; beim SDRAM erst
nach mehreren Takten. Die CPU macht in beiden Fällen dasselbe: `valid` halten, auf
`ready` warten, dann weiter.

> Wie dieser Handshake in unserem SoC **real** verdrahtet ist – wie `sc_ready` für
> die Einzeltakt-Slaves entsteht und wie die Vier-Zustands-FSM
> (`A_IDLE → A_REQ → A_RESP → A_LOW`) die vielen SDRAM-Wartezyklen auf genau einen
> `mem_ready`-Takt übersetzt – steht Takt für Takt in
> [V7.3 und V7.4](V7-soc-bus-detail.md). G10 bleibt beim Prinzip.

💡 **Hintergrund – warum der Master stabil halten muss.** Während der Wartezyklen
darf die CPU Adresse und Daten **nicht** ändern. Der Slave liest sie ja erst, wenn er
so weit ist. Zöge die CPU `mem_addr` schon weg, bevor `ready` kam, griffe der Slave
ins Leere. Deshalb der eiserne Vertrag: *valid und alles drumherum bleibt stehen, bis
ready kam.* Erst die eine `ready`-Quittung löst den Master.

## G10.7 Byte-Enables: nicht immer will man ein ganzes Wort schreiben

Unser Datenbus ist **32 Bit** breit – ein Zugriff bewegt also vier Bytes auf einmal.
Aber oft will man gar kein ganzes Wort schreiben, sondern nur ein einzelnes Byte (ein
`sb` in C, z. B. ein Zeichen) oder ein Halbwort (`sh`). Wie sagt man dem Bus „schreib
*nur* Byte 0, lass die anderen drei in Ruhe"?

Dafür gibt es die **Byte-Enables** – bei uns die vier Bits `mem_wstrb[3:0]`
(write strobe, „Schreib-Strobe"). Jedes Bit gehört zu einem Byte des 32-Bit-Wortes:

| `mem_wstrb` | bedeutet |
|---|---|
| `0b0000` | **Lesezugriff** (kein Byte wird geschrieben) |
| `0b0001` | nur Byte 0 schreiben (Bits 7:0) |
| `0b0011` | Bytes 0 und 1 schreiben (Halbwort, Bits 15:0) |
| `0b1111` | alle vier Bytes schreiben (ganzes Wort) |

So trägt eine *einzige* Leitungsgruppe zwei Informationen: Ist `mem_wstrb == 0`, ist
es ein **Lesezugriff**; ist irgendein Bit gesetzt, ist es ein **Schreibzugriff**, und
die gesetzten Bits sagen *welche Bytes*. Der Slave schreibt dann nur die markierten
Byte-Spuren und lässt die übrigen unberührt.

💡 **Hintergrund – byte-genaues Schreiben bis in die Hardware.** Das Schöne an
`wstrb` ist, dass die Maske *den ganzen Weg* durchreist. In unserem Boot-RAM
schreiben vier `if (mem_wstrb[i])`-Zweige nur die freigegebenen Byte-Spuren
([V7.5, Falle 1](V7-soc-bus-detail.md)). Und beim 32-Bit-SDRAM reicht der Adapter
`mem_wstrb` unverändert bis zu den **DQM**-Leitungen (Data Mask) des Speicherchips
durch – das Gerät selbst maskiert dann die Bytes
([V7.4.1](V7-soc-bus-detail.md)). Ein `sb` in C wird so zu einem einzigen
byte-maskierten Buszugriff, ohne dass irgendwo ein Wort gelesen, ein Byte
hineinkopiert und das Wort zurückgeschrieben werden muss.

⚠️ **Falle – Alignment.** Byte-Enables lösen nur das *Welche-Bytes*-Problem, nicht
das *Ausrichtungs*-Problem. Ein 32-Bit-Wort erwartet man an einer durch 4 teilbaren
Adresse, ein Halbwort an einer geraden. Ein **unausgerichteter** (misaligned) Zugriff
– etwa ein ganzes Wort ab Adresse `0x…1` – passt nicht sauber in *ein* Byte-Lane-Muster
und müsste in zwei Buszugriffe zerlegt werden. Einfache Kerne wie unserer
unterstützen das gar nicht erst: Der Compiler richtet Daten von sich aus korrekt aus,
und solange man normale C-Typen benutzt, tritt das Problem nicht auf. Wer aber Zeiger
„von Hand" auf krumme Adressen setzt, riskiert falsche Daten oder einen Trap. Die
untersten zwei Adressbits sind bei einem Wortzugriff die **Byte-Position im Wort** –
unser SDRAM-Adapter wirft sie darum weg und rechnet `word_addr = mem_addr >> 2`
([V7.4.1](V7-soc-bus-detail.md)).

## G10.8 Memory-mapped ist nicht gleich „direkt verdrahtet"

Ein verbreitetes Missverständnis: Weil ein UART-Register unter einer Adresse liegt,
sei das Gerät „direkt an den Bus gelötet". Für die **CPU** stimmt das Bild – sie
sieht nur eine Adresse. Aber hinter dieser Adresse steckt oft ein **Controller**, der
intern ein ganz anderes, *serielles* Busprotokoll fährt.

Das ist der Unterschied zwischen dem **internen** memory-mapped Bus (CPU ↔
Controller, parallel, breit, schnell, der `mem_*`-Handshake dieses Kapitels) und den
**externen, seriellen Geräte-Bussen**, mit denen ein Controller die Außenwelt
anspricht:

| | memory-mapped (intern) | SPI / I²C (extern) |
|---|---|---|
| Bitbreite | parallel (32 Bit) | **seriell** (1 Bit zur Zeit) |
| Leitungen | Adresse + Daten + Steuerung | 2–4 Drähte (Takt + Daten) |
| wer spricht | CPU ↔ Controller | Controller ↔ Chip (Flash, Sensor, …) |
| Zweck | Register ansprechen | Daten über wenige Pins schaufeln |

Die beiden Welten hängen *hintereinander*: Die CPU schreibt **memory-mapped** ein
Byte in ein Register des SPI-Controllers; der Controller schiebt dieses Byte dann
Bit für Bit **seriell** über die SPI-Leitungen zum Flash-Chip hinaus. Aus Sicht der
CPU war es ein ganz normaler `sw`. Erst der Controller übersetzt das in das
serielle Geschehen auf den Pins. **Memory-mapped I/O ist das *Fenster* auf das
Gerät; SPI/I²C ist, *wie* das Gerät dahinter nach außen redet.**

> Wie solche seriellen Controller konkret funktionieren – SPI-Flash, I²C-Peripherie,
> das Bit-für-Bit-Schieben und das Timing – behandeln die Code-Durchgänge
> [K7](K7-spi.md), [K8](K8-i2c.md), [K9](K9-spi-flash.md) und
> [K11](K11-peripherie.md). G10 hält nur das Konzept fest: Hinter einer
> memory-mapped Adresse kann ein ganzer serieller Bus stecken.

## G10.9 Das große Bild: vom `sw` bis zur Leitung

Fügen wir alles zusammen. Was passiert, wenn in unserer Firmware die eine Zeile
`UART_TX = 'H';` steht?

1. Der Compiler erzeugt daraus ein **`sw`** auf die Adresse `0x0200_0008`, mit
   `wstrb = 0b0001` (nur Byte 0). Weil `UART_TX` **`volatile`** ist, bleibt dieses
   `sw` garantiert stehen und wird nicht wegoptimiert (G10.4).
2. Die CPU, der einzige **Master**, legt Adresse, Datenbyte und `mem_valid = 1` an
   den **Bus** (G10.5).
3. Der **Adressdekoder** vergleicht die Adresse mit der **Speicherkarte** und stellt
   fest: Das ist die UART (G10.3). Er schaltet den Zugriff zum UART-Slave.
4. Die UART übernimmt das Byte und meldet mit **`mem_ready = 1`** die Quittung des
   **Handshakes** (G10.6).
5. Die CPU sieht `ready`, nimmt `valid` zurück und macht mit dem nächsten Befehl
   weiter.
6. *Im Inneren* der UART beginnt jetzt – unabhängig von der CPU – das **serielle**
   Hinausschieben des Bytes über den TX-Pin (G10.8).

Sechs Schritte, und kein einziger Spezial-I/O-Befehl war beteiligt. Das ist die ganze
Eleganz von memory-mapped I/O: Ein Gerät ansprechen ist *buchstäblich* dasselbe wie
in den Speicher schreiben – ein `sw` genügt, der Rest ist Verdrahtung.

## G10.10 Zusammenfassung

- Eine CPU kennt nach außen nur **Laden und Speichern**. Peripherie spricht man
  entweder über einen eigenen I/O-Raum an (**port-mapped**, z. B. x86 `IN`/`OUT`)
  oder, indem man Geräte-Register einfach **Adressen im Speicherraum** gibt
  (**memory-mapped**).
- **RISC-V ist rein memory-mapped**: keine I/O-Befehle, jeder Geräte-Zugriff ist ein
  normaler `lw`/`sw`. Das vereinfacht Hardware *und* Software.
- Die **Speicherkarte** legt fest, welcher Adressbereich RAM und welcher ein Gerät
  ist. In unserem SoC: UART ab `0x0200_0008`, CLINT `0x0201_xxxx`, PLIC `0x0C…`,
  SDRAM ab `0x8000_0000` (reale Werte; maßgeblich ist **Anhang B** / Kapitel 1).
- Geräte-Register werden in C **immer `volatile`** angesprochen, sonst optimiert der
  Compiler Zugriffe weg oder ordnet sie um – eine Korrektheits-, keine Stilfrage.
- Ein **Bus** hat Adress-, Daten- und Steuerleitungen, einen **Master** (die CPU)
  und mehrere **Slaves**. Ein **req/ready-Handshake** (`mem_valid` → `mem_ready`)
  erlaubt beliebig viele **Wartezyklen**, sodass schnelle und langsame Geräte am
  selben Bus hängen.
- **Byte-Enables** (`mem_wstrb`) erlauben byte-genaues Schreiben; `wstrb == 0`
  bedeutet Lesen. **Alignment** sorgt dafür, dass Zugriffe in die Byte-Lanes passen.
- Memory-mapped (intern, parallel) und **SPI/I²C** (extern, seriell) sind zwei
  Ebenen: Hinter einer memory-mapped Adresse steckt oft ein Controller, der nach
  außen einen seriellen Bus fährt.

Den **echten Code** zu all dem – Adressdekodierung, `mem_rdata`/`mem_ready`-Fabric,
die SDRAM-Adapter-FSM und die realen Fallen – zeigen [Kapitel 14](14-soc-top.md) und
[Vertiefung V7](V7-soc-bus-detail.md). Die seriellen Controller dahinter stehen in
den Code-Durchgängen [K7](K7-spi.md)–[K9](K9-spi-flash.md) und
[K11](K11-peripherie.md).

---

*Weiter mit dem nächsten Grundlagen-Kapitel.*
