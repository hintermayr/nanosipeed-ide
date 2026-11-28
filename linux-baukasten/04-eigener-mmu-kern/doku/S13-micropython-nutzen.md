# S13 – MicroPython nutzen: REPL, eigene Skripte, Grenzen

In [S6](S6-micropython.md) hast du MicroPython gebaut und aufs Board gebracht, in
[K10](K10-code-micropython.md) den ganzen Port Zeile für Zeile durchgesehen. Jetzt
geht es ums **Benutzen**: Du sitzt vor dem `>>>`-Prompt deines selbst gebauten
RISC-V und tippst Python. Dieses Kapitel zeigt den realen Ablauf – flashen, laden,
Terminal auf, loslegen –, welche Eingaben laut Projekt sauber durchlaufen, wie du
eigene kleine Skripte einfügst, und – ehrlich – wo die heutige Grenze liegt.

⚠️ **Vorweg der ehrliche Rahmen.** Am Board läuft der REPL: Das Banner kommt, der
Prompt kommt, einfache Ausdrücke rechnen korrekt. Aber **viele Auswertungen
scheitern noch** – das ist ein offener Debug-Punkt (K10.10, [C2](C2-fehlerkatalog-erweitert.md)).
Dieses Kapitel verspricht dir also keine runde Python-Maschine, sondern zeigt dir
genau, was du heute wirklich machen kannst und wo Schluss ist.

## S13.1 Was ist eine REPL?

**REPL** steht für **R**ead–**E**val–**P**rint–**L**oop: Der Interpreter *liest*
eine Zeile, die du tippst, *wertet* sie aus, *druckt* das Ergebnis und wartet dann
auf die nächste – endlos. Das ist der interaktive Python-Prompt, den du vielleicht
vom PC kennst (`python3` ohne Dateiname). Genau das läuft jetzt auf deinem eigenen
Prozessor, nur dass die „Konsole" kein Terminalfenster des Betriebssystems ist,
sondern unsere **serielle Schnittstelle (UART)** mit 115200 Baud.

Technisch ist das die Endlosschleife aus `main.c` (K10.7):

```c
for (;;) {
    pyexec_friendly_repl();   // liest Zeile, kompiliert, führt aus, gibt aus
}
```

Jedes Zeichen, das du tippst, geht über den UART zum Board und landet via
`mp_hal_stdin_rx_chr()` im Interpreter; jede Ausgabe – der Prompt `>>>`, das Echo
deiner Eingabe, das Ergebnis – kommt über `mp_hal_stdout_tx_strn()` zurück auf
deinen Bildschirm (die beiden Funktionen aus [K10.3](K10-code-micropython.md)). Es
gibt kein Betriebssystem dazwischen: MicroPython spricht die drei UART-Register
`0x02000008/0C/14` direkt per Polling an.

```mermaid
graph LR
    KBD[Deine Tastatur] -->|UART 115200| RX[mp_hal_stdin_rx_chr]
    RX --> REPL[pyexec_friendly_repl]
    REPL --> LEX[Lexer -> Compiler -> Bytecode]
    LEX --> VM[VM führt aus]
    VM --> TX[mp_hal_stdout_tx_strn]
    TX -->|UART 115200| SCR[Dein Bildschirm]
    REPL -.->|wartet auf nächste Zeile| RX
```

Der Loop ist der Kern: Lesen, Auswerten, Drucken, von vorn. Deshalb kannst du
Zwischenergebnisse direkt sehen und Schritt für Schritt ausprobieren – genau das
macht einen REPL zum besten Werkzeug zum Lernen und Herumprobieren.

## S13.2 Der praktische Ablauf – vom kalten Board zum Prompt

Vier Schritte bringen dich an den `>>>`-Prompt. Alle vier hast du als Bausteine
schon gesehen; hier die Reihenfolge am Stück.

### Schritt 1 – MicroPython-Bitstream aufs FPGA

Du brauchst den **Loader-Bitstream** `mp_board.fs` auf dem FPGA. Der enthält
unseren SoC (RISC-V-Kern, UART, SDRAM-Controller) plus den kleinen M-Mode-Loader
`boot_mp.c` als BRAM-Firmware. Gebaut wird er mit:

```bash
cd 04-eigener-mmu-kern/
./build_mp_board.sh                       # erzeugt mp_board.fs
openFPGALoader -b tangnano20k mp_board.fs
```

`openFPGALoader` ohne weitere Option lädt **flüchtig** ins FPGA (nach dem nächsten
Stromausfall weg) – zum Ausprobieren genau richtig. Willst du den Bitstream
**dauerhaft ins Flash brennen**, damit das Board ihn beim Einschalten von selbst
lädt, ist das der Weg aus [S11](S11-flash-brennen.md) (dort `-f` bzw. der
Flash-Modus). Für MicroPython reicht der flüchtige Weg meist – du lädst die
Firmware ohnehin jedes Mal frisch nach.

### Schritt 2 – `firmware.bin` per SENDPY laden

Nach dem Flashen meldet sich der Loader über den UART:

```
NanoSipeed MicroPython-Loader bereit.
SENDPY
```

Das Wort **`SENDPY`** ist das verabredete Signal: *Der Loader ist bereit, schick
jetzt die Firmware.* Das übernimmt das Host-Skript – es wartet auf `SENDPY`,
schickt dann `firmware.bin` und schaltet danach in den interaktiven REPL:

```bash
python3 python/upload_mp.py               # Port/Datei-Vorgaben siehe unten
```

Ohne Argumente nimmt `upload_mp.py` den Port `/dev/ttyUSB1` und die Datei
`micropython/ports/nanosipeed/build/firmware.bin` (beides überschreibbar:
`./upload_mp.py /dev/ttyUSB0 pfad/zu/firmware.bin`). Das Protokoll ist bewusst
primitiv (K10.8): erst **4 Bytes Länge** little-endian
(`struct.pack("<I", len(app))`), dann die rohen Firmware-Bytes in 4-KB-Blöcken.
Der Transfer der ~470 KB dauert bei 115200 Baud rund **40 Sekunden**; du siehst
einen mitlaufenden Zähler:

```
[host] firmware.bin = 480312 B  Port=/dev/ttyUSB1
[host] lausche kurz, sende dann firmware.bin ...
...SENDPY
[host] 480312/480312 B
[host] gesendet. REPL (Strg-C zum Beenden):
```

⚠️ Während des Transfers sendet der Loader **absichtlich nichts zurück** – kein
Echo, keine Quittung. Grund: Unser UART hat **kein FIFO**; ein gleichzeitig
gesendetes Byte würde den Empfang eines ankommenden Bytes stören (K10.8). Also:
stumm empfangen, dann springen.

### Schritt 3 – der Sprung und das Banner

Hat der Loader alle Bytes, meldet er `Geladen. Starte MicroPython...` und springt
nach `0x80000000`. Dort läuft `_start` (K10.4): Stack setzen, `.bss` nullen,
`main()`. MicroPython initialisiert Heap und VM und druckt sein Banner:

```
MicroPython auf dem EIGENEN RISC-V (RV32IMA)
Board: NanoSipeed RV32IMA with eigener-riscv
Type "help()" for more information.
>>>
```

Steht der `>>>`-Prompt, hat Python die Kontrolle. Die Namen im Banner
(`NanoSipeed RV32IMA`, `eigener-riscv`) kommen aus `mpconfigport.h`
(`MICROPY_HW_BOARD_NAME` / `MICROPY_HW_MCU_NAME`, K10.6) und tauchen auch in
`sys.implementation` wieder auf.

### Schritt 4 – Terminal und Tippen

`upload_mp.py` schaltet nach dem Senden selbst in einen Mini-Terminal-Modus
(Tastatur → Board, Board → Bildschirm), du brauchst also kein zweites Programm.
Falls du doch ein eigenes Terminal nimmst (z. B. `picocom`, `screen`, `minicom`),
dann **immer mit 115200 Baud, 8N1, ohne Hardware-Handshake**:

```bash
picocom -b 115200 /dev/ttyUSB1
# oder:  screen /dev/ttyUSB1 115200
```

Wichtig: Schließe nicht gleichzeitig zwei Programme an denselben `/dev/ttyUSB*` an
– nur eins darf den Port offen haben.

```mermaid
sequenceDiagram
    participant PC as PC (upload_mp.py)
    participant Boot as boot_mp.c (Loader)
    participant MP as MicroPython (SDRAM)
    Note over PC,Boot: Schritt 1: mp_board.fs ist geflasht
    Boot->>PC: "SENDPY"
    PC->>Boot: 4 Bytes Länge (LE)
    PC->>Boot: firmware.bin (~470 KB, 4-KB-Blöcke)
    Boot->>MP: Bytes nach 0x80000000, dann Sprung
    MP->>PC: Banner + ">>>"
    PC->>MP: du tippst Python (Zeichen für Zeichen)
    MP->>PC: Echo + Ergebnis
```

## S13.3 Erste Eingaben – was laut Projekt sauber durchläuft

Jetzt der schöne Teil: Python auf deinem Prozessor. Beginne klein. Diese Eingaben
sind **real belegt** – sie kommen aus `test_mp.py` und den Projektnotizen (S6/K10).

**Einfache Ausdrücke.** Der REPL druckt das Ergebnis eines Ausdrucks von selbst:

```python
>>> 6*7
42
>>> 2**32
4294967296
```

Die zweite Zeile ist interessant: `2**32` ist größer als eine 32-Bit-Zahl – und
MicroPython rechnet trotzdem richtig, weil es **Bignums** (ganze Zahlen beliebiger
Größe) beherrscht. Auf einem 32-Bit-Kern ohne FPU ist das keine
Selbstverständlichkeit; der Interpreter zerlegt große Zahlen selbst in mehrere
Wörter. `2**100` funktioniert nach demselben Prinzip.

**`print()` mit mehreren Argumenten** – genau eine der Testzeilen aus `test_mp.py`:

```python
>>> print('HALLO vom eigenen RISC-V', 6*7)
HALLO vom eigenen RISC-V 42
```

**Listen-Comprehension** – das Paradebeispiel aus [S6.5](S6-micropython.md):

```python
>>> x = [i*i for i in range(6)]
>>> print(x)
[0, 1, 4, 9, 16, 25]
```

Hier arbeiten Lexer, Compiler, VM und Garbage Collector zusammen: Der Ausdruck
wird zu Bytecode, die Schleife läuft, Objekte (die Liste, die Zahlen) landen im
2-MB-Heap. Dass dieses Beispiel sauber durchläuft, ist der Beleg, dass der Port im
Kern funktioniert.

**Das Implementation-Modul** – die dritte Testzeile:

```python
>>> import sys
>>> print(sys.implementation.name)
micropython
```

💡 **Lesart.** Diese Beispiele sind bewusst die *kleinen*. Sie zeigen, dass Read,
Eval, Print und Loop grundsätzlich greifen. Genau an der Schwelle zu *größeren*
Berechnungen beginnt der offene Punkt (S13.6) – deshalb hältst du dich zum
Ausprobieren am besten erst einmal an diese Größenordnung.

## S13.4 Eigene kurze Skripte eintippen und einfügen

Ein REPL ist mehr als ein Taschenrechner – du kannst mehrzeilige Konstrukte
eingeben. MicroPythons „friendly REPL" (`pyexec_friendly_repl`) erkennt, wenn eine
Zeile mit `:` endet, und bietet dir eine **Fortsetzungszeile** mit `...` an:

```python
>>> def quadrat(n):
...     return n * n
...
>>> quadrat(9)
81
```

Nach dem Funktionskopf tippst du den eingerückten Rumpf, dann eine **leere Zeile**
– die schließt den Block ab, und Python führt die Definition aus. Danach steht
`quadrat` als Name bereit. Genauso gehen Schleifen:

```python
>>> for i in range(3):
...     print('Zeile', i)
...
Zeile 0
Zeile 1
Zeile 2
```

**Skript „einfügen" statt tippen.** Weil die REPL schlicht Zeichen über den UART
liest, kannst du in deinem Terminal-Programm auch Text **hineinkopieren** – das
Board sieht keinen Unterschied zum Tippen. Zwei Haken dabei:

1. ⚠️ **Tempo.** Unser UART hat **kein RX-FIFO** (S6.6, K10.3). Der REPL *echot*
   jedes Zeichen zurück (TX dauert ~87 µs), und während dieses Echos kann ein
   ankommendes Zeichen verloren gehen. Beim Einfügen ganzer Blöcke „auf einen
   Schlag" gehen deshalb leicht Zeichen verloren und die Einrückung zerfällt.
   **Füge langsam / zeilenweise ein** oder tippe.
2. **Einrückung.** Python ist einrückungsempfindlich; ein verschlucktes Leerzeichen
   bricht den Block. Für mehrzeilige Blöcke hilft der **Paste-Modus** vieler
   MicroPython-REPLs: `Strg-E` schaltet ihn ein (Prompt wird `===`), dann fügst du
   den ganzen Block ein und beendest mit `Strg-D`. Der Interpreter führt ihn dann
   als Einheit aus, ohne die Zeile-für-Zeile-Logik.

💡 Für den Moment ist „kurz und langsam" die beste Strategie: kleine Funktionen,
kleine Schleifen, zeilenweise. Ein Dateisystem, von dem man ein `.py` per `import`
laden könnte, hat dieser minimale Port bewusst nicht (S13.5) – alle Skripte kommen
über den UART herein.

## S13.5 Grenzen des minimalen Ports

Unser Port ist bewusst **klein gehalten** (K10.6). Das heißt: Vieles aus „großem"
Python fehlt. Das ist keine Macke, sondern Design – aber du musst es kennen, sonst
wunderst du dich über Fehlermeldungen.

| Eingabe | Ergebnis | Warum |
|---------|----------|-------|
| `3.14`, `1/2` als Float | Fehler / nicht verfügbar | **Kein Float** – Kern hat keine FPU (`MICROPY_PY_BUILTINS_FLOAT = 0`) |
| `import math`, `import os` | `ImportError` | **Keine Standardbibliotheken** eingebaut |
| `import meins` (eigene Datei) | schlägt fehl | **Kein Dateisystem / kein externer Import** (`EXTERNAL_IMPORT = 0`) |
| sehr große Datenmengen | `MemoryError` möglich | **Heap begrenzt auf 2 MB** |

Im Einzelnen:

- ⚠️ **Kein Fließkomma.** `MICROPY_PY_BUILTINS_FLOAT` ist `0`, weil unser RV32IMA
  keine FPU hat (K10.6). Ganze Zahlen – auch riesige Bignums wie `2**100` – ja;
  `3.14` oder das Ergebnis von `1/2` nein. Für Ganzzahl-Division nimmst du `//`
  (`7 // 2` → `3`), das bleibt im Integer-Bereich.
- **Keine vollen Standardbibliotheken.** `math`, `os`, `random`, `json` & Co. sind
  nicht eingebaut. `import sys` geht (es ist Teil des Kerns und liefert z. B.
  `sys.implementation`), aber die großen Module fehlen. Der Grund: Wir starten vom
  `ROM_LEVEL_MINIMUM` und schalten nur Compiler, GC und REPL dazu.
- **Kein externer Import.** `MICROPY_ENABLE_EXTERNAL_IMPORT` ist `0`, es gibt kein
  Dateisystem. `import meinmodul` findet nichts – der Stub `mp_import_stat()` meldet
  grundsätzlich „existiert nicht" (K10.7). Deine Skripte tippst/fügst du also in den
  REPL ein, du lädst sie nicht aus Dateien.
- **Begrenzter Heap (2 MB).** Der Python-Heap ist ein statisches 2-MB-Array im
  SDRAM (`MICROPY_HEAP_SIZE`, K10.6/K10.7). Das ist viel für einen Mikrocontroller,
  aber nicht unbegrenzt: Baust du riesige Listen oder Strings auf, kommt irgendwann
  `MemoryError`. Für Experimente in Lehrbuch-Größe reicht es locker.

💡 **Das ist genug für einen echten Python-Rechner.** Variablen, Listen, Dicts,
`def`, `for`/`while`, `if`, Bignums, `print()`, `range()`, Comprehensions – der
ganze Kern der Sprache ist da. Was fehlt, ist die „Batterien inklusive"-Bibliothek
und Fließkomma. Für „Python *läuft* auf meinem eigenen Chip" ist das genau das
Richtige.

## S13.6 ⚠️ Die ehrliche Grenze: der REPL läuft – noch nicht zuverlässig

Jetzt der Punkt, den kein Lehrbuch verschweigen darf. Am **echten Board** ist der
Stand (K10.10, [C2](C2-fehlerkatalog-erweitert.md)) dieser:

- **Was funktioniert:** Flashen, `SENDPY`, Transfer der ~470 KB in ~40 s, der
  Sprung ins SDRAM, das **Banner erscheint sauber**, der `>>>`-Prompt kommt – und
  **einfache Ausdrücke, etwa Listen-Literale, werden korrekt ausgewertet**. Der
  Port ist also grundsätzlich lauffähig: Compiler, VM und UART-I/O greifen
  zusammen.
- **Was noch scheitert:** **Viele Auswertungen brechen ab.** Nach den ersten,
  einfachen Eingaben liefern komplexere Ausdrücke keine oder falsche Ergebnisse,
  oder der REPL hängt.

Die Ursache ist **noch nicht abschließend geklärt.** Zwei plausible, beide offene
Richtungen (beide aus K10.10, hier bewusst unverändert wiedergegeben – nicht „schon
gelöst"):

1. **SDRAM-Zuverlässigkeit unter Last.** Interpreter *und* 2-MB-Heap liegen im
   SDRAM. Sobald VM und GC viel über den Bus arbeiten (timing-kritische
   Refresh-/Burst-Zugriffe), könnte ein einzelnes verfälschtes Wort reichen, um
   Bytecode oder einen Heap-Zeiger zu beschädigen. Dass das Banner (wenig
   SDRAM-Last) sauber kommt und erst die Rechenlast das Problem bringt, passt dazu.
2. **Ein Kern-Edge-Case.** Ein selten getroffener Pfad im RV32IMA-Kern (ein
   bestimmtes `A`-Atomic, ein Shift-/Multiply-Randfall, ein CSR-Zugriff), den die VM
   intensiver nutzt als unsere bisherigen Tests.

```mermaid
graph TD
    START[Eingabe am Prompt] --> SIMPLE{einfacher Ausdruck?}
    SIMPLE -->|ja: Banner, Listen-Literal| OK[läuft korrekt ✓]
    SIMPLE -->|nein: Rechenlast, GC aktiv| RISK[offener Punkt]
    RISK --> R1[Verdacht 1: SDRAM unter Last]
    RISK --> R2[Verdacht 2: RV32IMA Edge-Case]
    R1 -.->|Debug| T1[SDRAM-Stresstest in M-Mode]
    R2 -.->|Debug| T2[Bytecode in Simulation gegen Board]
```

💡 **Was das für dich heißt.** Erwarte heute keinen voll stabilen Python-Rechner.
Du kannst das Banner sehen, den Prompt erreichen und die kleinen Beispiele aus
S13.3 fahren – das ist real und schon beeindruckend (Python auf *deinem* Silizium).
Darüber hinaus bist du im Debug-Gebiet. Die **nächsten Schritte** stehen als
Fahrplan in K10.10: SDRAM-Stresstest in M-Mode (Richtung 1), denselben Bytecode in
der Simulation gegen das Board laufen lassen (Richtung 2). Erst wenn eine Spur
belegt ist, lohnt der Fix.

⚠️ **Separat davon** bleibt die **fehlende UART-Pufferung** (S6.6, K10.3): ohne
RX-FIFO gehen bei schneller Eingabe Zeichen verloren. Das ist ein zweites, eigenes
Thema (ein kleiner 16-Byte-RX-FIFO im SoC) – es betrifft das *Tippen/Einfügen*,
nicht die *Auswertung*. Beim Beurteilen, ob ein Ausdruck „scheitert", immer erst
prüfen: War die Eingabe überhaupt vollständig angekommen? Langsam tippen schließt
diese Fehlerquelle aus.

## S13.7 Ausblick: GPIO und Peripherie aus Python

Reizvoll wäre es, aus Python direkt **Hardware** anzusprechen – eine LED schalten,
einen Pin lesen, PWM/SPI/I2C ansteuern. Das ist mit MicroPython möglich, aber es
ist **noch nicht gebaut** – hier als *Konzept*, nicht als fertige Funktion.

Der Weg führt über ein **eigenes C-Modul im Port**. MicroPython erlaubt es, eigene
Built-in-Module in C zu schreiben, die man dann aus Python importiert. Ein solches
Modul – nennen wir es `machine` – würde intern genau das tun, was `uart_core.c`
heute für die Konsole tut: memory-mapped Register unseres SoC lesen/schreiben,
nur eben die GPIO-/PWM-/SPI-Register statt der UART-Register. In Python sähe das
dann etwa so aus (Wunschbild, nicht real):

```python
# KONZEPT – so könnte es einmal aussehen, noch nicht implementiert:
import machine
led = machine.Pin(5, machine.Pin.OUT)
led.value(1)        # LED an
```

Dafür wären nötig: die Peripherie-Cores im SoC (teils vorhanden, vgl. die
Grafik-/SD-/Peripherie-Kapitel), ein C-Modul im Port (`modmachine.c` o. ä.), seine
Registrierung in `mpconfigport.h`, und – sinnvollerweise – erst der stabile REPL
aus S13.6, damit man die neue Funktion überhaupt zuverlässig testen kann. Die Idee
ist in [K10](K10-code-micropython.md) (bzw. S6.7) als Erweiterungspfad angerissen:
Peripherien wie PWM/SPI/I2C als `machine`-Module anbinden, und – via SD-Core – ein
FAT-Dateisystem für `import` und `open()`/`write()`.

💡 **Reihenfolge.** Erst Zuverlässigkeit (S13.6), dann Komfort (RX-FIFO fürs
Tippen), dann neue Fähigkeiten (GPIO-Modul, Dateisystem). Ein Peripherie-Modul auf
einem noch wackligen REPL zu debuggen, würde zwei offene Baustellen vermischen.

## S13.8 Zusammenfassung

- Ein **REPL** ist der interaktive Lies-Werte-aus-Drucke-Schleife-Prompt; bei uns
  läuft er über den **UART @115200** direkt auf dem eigenen RISC-V (kein OS).
- **Ablauf:** `mp_board.fs` flashen (`build_mp_board.sh` / `openFPGALoader`,
  dauerhaft via [S11](S11-flash-brennen.md)) → auf `SENDPY` warten →
  `upload_mp.py` schickt `firmware.bin` (~470 KB, ~40 s) → Banner und `>>>`.
- **Belegte Beispiele:** `6*7`, `2**32`, `print('HALLO vom eigenen RISC-V', 6*7)`,
  `[i*i for i in range(6)]` → `[0, 1, 4, 9, 16, 25]`, `sys.implementation.name`.
- **Eigene Skripte:** mehrzeilig mit `...`-Fortsetzung, leere Zeile schließt den
  Block; Einfügen geht, aber **langsam** (kein RX-FIFO) oder im Paste-Modus.
- **Grenzen:** kein Float (keine FPU), keine vollen Standardbibliotheken, kein
  externer Import / kein Dateisystem, Heap auf **2 MB** begrenzt.
- ⚠️ **Ehrlicher Stand:** Banner und einfache Ausdrücke laufen am Board, **viele
  Auswertungen scheitern noch** – offener Debug-Punkt zwischen SDRAM-Zuverlässigkeit
  unter Last und einem Kern-Edge-Case (K10.10, [C2](C2-fehlerkatalog-erweitert.md)).
- **Ausblick:** GPIO/Peripherie aus Python über ein eigenes C-Modul (`machine`) im
  Port – als Konzept skizziert, noch nicht gebaut.

---

*Siehe auch [S6 – MicroPython bauen und aufspielen](S6-micropython.md) (bauen,
aufspielen, RX-FIFO, SD-Karten-Idee) und [K10 – MicroPython auf dem eigenen RISC-V
(Code-Durchgang)](K10-code-micropython.md) (der ganze Port Zeile für Zeile, der
Loader, der Build, der ehrliche Debug-Punkt).*
