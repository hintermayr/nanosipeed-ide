# T7 – NPU Studio: die eigene IDE

Die sechs Stationen aus [T6](T6-modell-aufs-board.md) – trainieren, quantisieren, Parameter
ziehen, bauen, flashen, debuggen – lassen sich einzeln auf der Kommandozeile erledigen. Aber
bequemer ist eine kleine Werkbank, die alles an einem Ort bündelt: **NPU Studio**, eine
Desktop-IDE in Python/Tkinter, die genau diesen Band-4-Workflow abbildet.

## T7.1 – Sechs Tabs für den ganzen Weg

```mermaid
flowchart LR
  subgraph IDE["NPU Studio (Tkinter)"]
    M["① Modell<br/>.tflite lesen / Mini-CNN trainieren<br/>→ Parameter → C-Header"]
    F["② Flashen & Deploy<br/>openFPGALoader (SRAM/Flash)<br/>Seriell→SD (sdput.py)"]
    P["③ MicroPython-IDE<br/>Editor + Highlighting + Syntax-Checker<br/>Bare-Metal ODER Linux-NPU"]
    K["④ Konsole<br/>serielles Terminal (pyserial)"]
    N["⑤ NPU-Info<br/>Registerkarte + live geparste [NPU]/logits=/argmax="]
    H["⑥ Hilfe<br/>Kurzanleitung + Fehlersuche"]
  end
  M --> F --> P --> K --> N --> H
```

| Tab | Was er tut | Entspricht in [T6](T6-modell-aufs-board.md) |
|---|---|---|
| **Modell** | `.tflite` einlesen *oder* Mini-CNN trainieren, Quant-Parameter extrahieren, C-Header exportieren | Stationen ①–③ |
| **Flashen & Deploy** | Bitstream ins SRAM/Flash; Firmware/Kernel/DTB per Seriell→SD | Stationen ⑤–⑥ |
| **MicroPython-IDE** | Python-Editor mit Highlighting + Syntax-Checker, Projektverwaltung; zwei Modi: **Bare-Metal** (MicroPython *statt* Linux) und **Linux-NPU** (MicroPython *unter* Linux, NPU via `/dev/mem`) | [KT46](KT46-micropython-npu.md) + der Linux-Weg aus T7.10 |
| **Konsole** | serielles Terminal zum Board | Debugging |
| **NPU-Info** | Registerkarte als Referenz + Live-Mitschnitt der `[NPU]`-Zeilen | der Monitor aus T6.8 |
| **Hilfe** | Kurzanleitung für beide Modi, Flash-Sicherheit, Fehlersuche – direkt in der IDE | — (T7.11) |

## T7.2 – `quantize.py`: das Rechen-Herz (ohne GUI nutzbar)

Der wichtigste Teil der IDE ist gar keine GUI, sondern ein importierbares, pures NumPy-Modul.
`quantize.py` enthält die **bit-genaue** TFLite/gemmlowp-Requantisierung aus
[T2](T2-tflite-int8-quantisierung.md) – dieselben `srdhm`/`rdbpot`/`mbqm`/`quantize_multiplier`,
die auch `npu_requant.v` ([T4](T4-npu-hardware.md)) und die Co-Sim-Generatoren
([T5](T5-npu-treiber-cosim.md)) verwenden. Es läuft auch ohne Fenster:

```bash
python3 quantize.py model.tflite npu_model.h      # CLI, kein TensorFlow nötig zum Rechnen
```

Der erzeugte Header legt pro Schicht ab:

```c
// npu_model.h  (generiert)
static const int32_t L0_M0;              static const int8_t  L0_SHIFT;
static const int32_t L0_OUTZP;
static const int8_t  L0_W[OUT][LEN/4];   // 4er-gepackte INT8 wie npu_pack4
static const int32_t L0_BIAS[OUT];
// ... L1, L2 ...
```

Der Board-Code aus [T6](T6-modell-aufs-board.md) ruft damit `npu_cell()`/`npu_run_batch()`
aus `npu.h` auf. `im2col` und die Schichtschleife bleiben beim RISC-V-Kern – die NPU rechnet
je Aufruf **ein** Punktprodukt. Dass dieses Modul ohne GUI und ohne TensorFlow läuft, ist
Absicht: Die Quant-Mathematik ist testbar und wiederverwendbar, nicht in einer GUI vergraben.

## T7.3 – Anmutiges Degradieren: läuft überall ein bisschen

Eine IDE, die nur mit perfekt installierter Umgebung startet, ist nutzlos. NPU Studio braucht
**zwingend nur `tkinter`** (Python-Standardbibliothek). Alles andere ist optional und wird,
wenn es fehlt, sauber abgeschaltet – die Statuszeile unten zeigt, was da ist:

| Funktion | braucht | ohne … |
|---|---|---|
| `.tflite` lesen / Mini-CNN trainieren | `tensorflow` / `tflite-runtime` | Tab zeigt „kein Backend"; Quant-Rechnung läuft trotzdem (NumPy) |
| Konsole / Seriell→SD-Deploy | `pyserial` | Terminal deaktiviert |
| Bitstream flashen | `openFPGALoader` im Pfad | Pfadfeld anpassen |

So kann man auf einem nackten Python die Quant-Parameter rechnen und Header exportieren, auch
wenn weder TensorFlow noch ein Board da ist. Genau diese Robustheit macht aus einem
Bastel-Skript ein Werkzeug.

**Auf allen drei Systemen.** Weil der ganze Unterbau (Tkinter, `pyserial`, Subprozesse)
plattformübergreifend ist, läuft NPU Studio ebenso unter **Windows** und **macOS** wie unter
Linux. Die IDE kapselt die drei einzigen Unterschiede selbst: den Pfad zu `openFPGALoader`
(unter Windows `openFPGALoader.exe` aus dem `PATH` oder `C:\oss-cad-suite\bin`), den
Namen des seriellen Ports (Windows `COM3/COM4…`, macOS `/dev/tty.usbserial-…`, Linux
`/dev/ttyUSB1`) und die Schriftfamilien. Das Board meldet zwei Ports; der zweite ist die
UART-Konsole – die Voreinstellung tippt ihn automatisch, und mit **⟳** lässt sich jederzeit
aus der Liste wählen. Einzige Windows-Fußangel ist die hohe Konsolen-Baudrate (1 777 778):
sie braucht einen USB-Seriell-Treiber, der krumme Raten zulässt (Hersteller-Treiber statt des
generischen CDC-Treibers). Der Hilfe-Tab fasst das unter „Windows / macOS" zusammen.

## T7.4 – Wie die GUI intern funktioniert (Thread-Sicherheit)

Ein Detail, das jede ernsthafte Desktop-GUI betrifft und das NPU Studio sauber löst:
**Tkinter ist nicht thread-sicher.** Der serielle Leser läuft aber in einem eigenen Thread,
und `openFPGALoader`/Builds laufen als Subprozesse. Wer aus einem fremden Thread direkt ein
Widget anfasst, bekommt Abstürze.

Die Lösung ist eine **einzige Queue-Pumpe**:

```mermaid
flowchart LR
  SER["Seriell-Leser-Thread"] -->|put| Q["ui_q (Queue)"]
  SUB["Subprozess-Ausgabe"] -->|put| Q
  Q -->|_pump alle 50 ms| MAIN["Main-Thread<br/>schreibt in Widgets"]
  MAIN -->|"[NPU]/logits=/argmax="| LIVE["NPU-Info spiegelt live"]
```

Fremde Threads legen Nachrichten nur in die Queue; ein `_pump`, das sich alle 50 ms selbst
neu plant, leert sie **im Main-Thread** in die richtigen Widgets. Konsolenzeilen, die auf
`[NPU]`, `logits=`, `argmax=` oder `[PROF]` passen, werden zusätzlich in den NPU-Info-Tab
gespiegelt. So bleibt die Oberfläche flüssig und absturzfrei.

## T7.5 – Der NPU-Info-Tab trifft die Monitor-Firmware

Der Tab *NPU-Info* ist die Live-Verbindung zum Board. Er zeigt die Registerkarte aus
[T4](T4-npu-hardware.md) als Referenz und schickt auf Knopfdruck die Monitor-Kommandos aus
[T6](T6-modell-aufs-board.md) (`npu?`, `npu!`) über die Konsole. Die Antworten der
Monitor-Firmware `npu_mon.c` (`[NPU] …`-Zeilen) landen geparst im Fenster:

```
> npu?
[NPU] STATUS=0x0  NCHUNK=1  CFG=0x0
[NPU] ACC=0  RESULT=0  M0=0  BIAS=0  OUT_ZP=0  RQSHIFT=0  NBATCH=1
> npu!
[NPU] ACC=10  RESULT=10  -> PASS
```

> Wichtig: Dieser kleine Board-Top (`soc_npu_board`) taktet mit 27 MHz, also **Konsole auf
> 115200 Baud** stellen. Ohne die Monitor-Firmware zeigt der Tab nur die ohnehin
> ausgegebenen Zeilen (z. B. `logits=`/`argmax=` einer Inferenz-Firmware).

## T7.6 – Ehrlicher Stand

- Quant-Mathematik, Header-Export und Treiber sind **simulativ bit-genau** bewiesen
  (MLP/Conv/voll-CNN-Co-Sim, [T5](T5-npu-treiber-cosim.md)).
- Der **Lauf auf echter Hardware** ist erreicht: MicroPython spricht die NPU sowohl
  bare-metal als auch **unter dem eigenen Linux-Kern** (via `/dev/mem`) an – ein per IDE
  heruntergeladenes Python-Programm rechnet auf dem Board (siehe T7.10, Demo).
- Ein **echtes trainiertes `.tflite`** aus TensorFlow/Keras steht noch aus (TensorFlow ist
  in der Entwicklungsumgebung nicht installiert); die Trainings- und PTQ-Kette ist in reinem
  NumPy aber bereits durchlaufen ([T5](T5-npu-treiber-cosim.md)).
- **Flächen-Haken:** NPU + Forwarding-Pipeline-Kern passen nicht zusammen auf den GW2AR-18.
  Der Linux-SoC mit NPU (`sd_linux_npu.fs`) nimmt darum den Interlock-Kern, lässt den
  Co-Prozessor weg und pipelined die Requantisierung (siehe [T4](T4-npu-hardware.md), T4.6
  und T7.10).

Die beiden Dateien der IDE:

- `npu_studio.py` – die Tkinter-IDE (sechs Tabs, Thread-sichere Queue-Pumpe).
- `quantize.py` – `.tflite` → NPU-Parameter → C-Header, bit-genau; auch als CLI.

## T7.7 – Eine Sitzung in NPU Studio (Tab für Tab)

Wie fühlt sich der Arbeitsablauf aus [T6](T6-modell-aufs-board.md) in der IDE an? Eine typische
Sitzung:

**Tab *Modell*.** Entweder „`.tflite` öffnen" (ein fertig quantisiertes Modell) oder
„Mini-CNN trainieren" (nur mit TensorFlow-Backend). Die IDE zeigt die Schichten, die
extrahierten Quant-Parameter (`M0`, `shift`, `OUT_ZP`, `BIAS`) je Schicht und bietet
„Header exportieren" → schreibt `npu_model.h`.

```
Modell: mnist_cnn_int8.tflite
 L0 Conv  M0=1319413953  shift=-9  zp=-128   W: 4×[9 Wörter]
 L1 Conv  M0=1486032011  shift=-8  zp=-128   W: 8×[9 Wörter]
 L2 Dense M0=1072694128  shift=-7  zp= 10    W: 10×[98 Wörter]
 [Header exportieren]  → npu_model.h (342 Zeilen)
```

**Tab *Flashen & Deploy*.** Pfad zu `openFPGALoader` setzen, `.fs` wählen, „SRAM" oder „Flash".
Darunter der Seriell→SD-Bereich (`sdput.py`): Datei wählen, Ziel (`IMAGE`/`BOARD.DTB`),
„senden".

**Tab *Konsole*.** Port (`/dev/ttyUSB0`) und Baudrate (115200) wählen, verbinden. Ein normales
Terminal – Eingaben gehen ans Board, Ausgaben erscheinen.

**Tab *NPU-Info*.** Die Registerkarte als Referenz, Knöpfe für `npu?`/`npu!`, und darunter der
Live-Mitschnitt: Jede `[NPU]`-, `logits=`- oder `argmax=`-Zeile aus der Konsole erscheint hier
geparst – man sieht die NPU „denken".

## T7.8 – Warum Python/Tkinter (und nicht ein Web-Frontend)?

Eine bewusste Entscheidung: Tkinter ist in **jeder** Python-Installation dabei, braucht keinen
Browser, keinen Server, keine `npm`-Abhängigkeiten. Für ein Hardware-Werkzeug, das ohnehin
`pyserial` und Subprozesse (`openFPGALoader`) nutzt, ist „alles in einem Python-Prozess" am
robustesten – man startet `python3 npu_studio.py` und es läuft, auch offline, auch auf einem
Raspberry Pi am Board. Die Quant-Mathematik (`quantize.py`) ist davon getrennt und pur NumPy,
also auch ohne GUI test- und skriptbar. Trennung von Rechnen und Oberfläche – dieselbe
Disziplin wie HW/SW-Trennung im Rest des Projekts.

## T7.9 – Die MicroPython-IDE: schreiben, prüfen, aufs Board

Der fünfte Tab ist eine kleine Programmier-IDE für genau den Weg aus
[KT46](KT46-micropython-npu.md): Python-Code schreiben, der auf dem bare-metal
MicroPython der NPU zuruft – und das ganz ohne Kommandozeile. Drei Teile:

```mermaid
flowchart LR
  subgraph T["MicroPython-IDE-Tab"]
    E["Editor<br/>Highlighting + Syntax-Checker"]
    L["Projektliste (.py)<br/>+ Beispiele"]
    R["Terminal (REPL)<br/>serieller Mitschnitt"]
  end
  L -->|Datei anklicken| E
  E -->|▶ Ausführen| R
```

**Syntax-Highlighting.** Der Editor färbt den Code zeilenweise und entprellt (250 ms
nach der letzten Taste), damit das Tippen flüssig bleibt. Strings und Kommentare
haben Vorrang – ein `def` *innerhalb* eines Strings wird also nicht als Schlüsselwort
eingefärbt:

| Farbe | Kategorie |
|---|---|
| lila | Schlüsselwörter (`import`, `for`, `def`, `return`, …) |
| grün | Zeichenketten |
| grau | Kommentare |
| orange | Zahlen (auch `0x…`-Hex, z. B. `M0 = 0x40000000`) |
| blau | Builtins (`print`, `range`, `len`, …) |
| gelb | Dekoratoren (`@…`) |

**Syntax-Checker.** Vor dem Senden prüft die IDE den Code mit dem CPython-Parser
(`compile(code, …, "exec")`). MicroPython teilt dieselbe Grammatik, also werden echte
Syntaxfehler zuverlässig erkannt – **bevor** halbfertiger Code das Board verwirrt. Eine
Statuszeile unter dem Editor zeigt `✓ Syntax OK` (grün) oder `✗ Syntaxfehler Zeile N: …`
(rot) und hinterlegt die Fehlerzeile. Das läuft automatisch beim Tippen und beim Laden
einer Datei, zusätzlich auf Knopfdruck „Prüfen". „▶ Ausführen" prüft zuerst und fragt bei
einem Fehler nach, statt kaputten Code zu schicken.

**Ein-Klick-Deploy.** Der eigentliche Knackpunkt ist, MicroPython überhaupt aufs Board
zu bekommen. `mp_board.fs` ist nur ein **Loader**: nach dem Reset meldet er sich mit
`SENDPY` und wartet auf die MicroPython-Firmware. Der Knopf **„MicroPython laden"** macht
die ganze Kette automatisch:

```mermaid
sequenceDiagram
  participant IDE as NPU Studio
  participant FPGA as Tang Nano 20K
  participant MP as MicroPython (SDRAM)
  IDE->>FPGA: openFPGALoader mp_board.fs (SRAM, flüchtig)
  FPGA-->>IDE: "SENDPY" (boot_mp-Loader wartet)
  IDE->>FPGA: [Länge u32][firmware.bin, 4-KiB-Blöcke]
  FPGA->>MP: ins SDRAM kopieren, dorthin springen
  MP-->>IDE: MicroPython-Banner + >>>
  Note over IDE,MP: Port bleibt verbunden → „Ausführen" geht sofort
```

Zwei Fallen, die der Tab bewusst umschifft:

- **Richtiger Port.** MicroPython spricht über **`/dev/ttyUSB1` @ 115200**. `/dev/ttyUSB0`
  ist der **JTAG-Kanal** des FT2232 und lässt sich nicht als UART öffnen – der Versuch
  endet in „Could not configure port: Input/output error". Die IDE hat darum eigene
  Port/Baud-Felder, vorbelegt auf ttyUSB1/115200.
- **Gedrosseltes Senden.** Der Empfangs-FIFO des Boards ist nur **16 Byte** tief. Ein
  ungebremster Block-Paste bei 115200 liefe über und verstümmelte den Code. „Ausführen"
  schickt den Editor-Inhalt darum im MicroPython-Paste-Modus (`Ctrl-E`/`Ctrl-D`) in
  **8-Byte-Häppchen** mit kurzen Pausen, in einem eigenen Thread.

Mitgeliefert sind vier Beispiele (Knopf „Beispiele"): NPU-Grundlagen (`selftest`/`acc`),
Shift+ReLU+Sättigung, gemmlowp-Requant (`cell` mit `M0`/Shift/Bias/Zero-Point) und eine
ganze FC-Schicht in Python. Der komplette Weg – Bitstream laden, Firmware hochladen,
Beispiel ausführen – wurde **auf echter Hardware** durchlaufen (`selftest: True`,
`acc: 10`, `cell ×0.5: 5`).

> Hinweis: Das ist **bare-metal** MicroPython – es läuft *statt* Linux auf dem RISC-V,
> nicht *unter* Linux. Den zweiten Weg – MicroPython als Userspace-Programm **unter** dem
> eigenen Linux-Kern, mit `/dev/mem`-Zugriff auf die NPU – schaltet derselbe Tab per
> Moduswahl frei; er ist das Thema von T7.10.

## T7.10 – Linux-NPU-Modus: MicroPython UNTER Linux programmieren

Oben im IDE-Tab sitzt ein **Modus**-Wähler. Steht er auf *Bare-Metal*, gilt alles aus T7.9.
Steht er auf *Linux-NPU*, programmiert die IDE einen ganz anderen Prozessor: den **eigenen
Linux-SoC mit NPU** (Bitstream `sd_linux_npu.fs`). MicroPython ist dort kein Firmware-Blob,
sondern ein **Userspace-Programm im Kernel-Image**, das die NPU über `/dev/mem` anspricht –
genau die Kette aus [KT46](KT46-micropython-npu.md), jetzt unter echtem Linux.

Dieser Bitstream ist die passzahme Variante aus [T4](T4-npu-hardware.md) (T4.6): Interlock-Kern
statt Forwarding-Pipeline, **kein** Co-Prozessor, **gepipelinete** Requantisierung – nur so
passen Kern *und* NPU gemeinsam auf den GW2AR-18. Der Kern taktet mit 48 MHz, die Konsole
läuft darum mit **48 MHz/27 = 1 777 778 Baud** (nicht 115200 wie bare-metal).

Die „Screenshot"-Abbildung zeigt den Tab im Linux-NPU-Modus – Werkzeugleiste, Moduswähler,
Editor mit eingefärbtem Demo-Code und das Terminal mit der echten Board-Ausgabe:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 540" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="900" height="540" fill="#ececec" stroke="#b7b7b7"/>
  <!-- Tableiste -->
  <g font-size="12" fill="#333">
    <rect x="0" y="0" width="900" height="26" fill="#dcdcdc"/>
    <rect x="236" y="2" width="128" height="24" fill="#f6f6f6" stroke="#b7b7b7"/>
    <text x="70" y="17" text-anchor="middle">Modell</text>
    <text x="175" y="17" text-anchor="middle">Flashen &amp; Deploy</text>
    <text x="300" y="17" text-anchor="middle" font-weight="bold">MicroPython-IDE</text>
    <text x="410" y="17" text-anchor="middle">Konsole</text>
    <text x="505" y="17" text-anchor="middle">NPU-Info</text>
    <text x="575" y="17" text-anchor="middle">Hilfe</text>
  </g>
  <!-- Werkzeugleiste 1 -->
  <g font-size="11" fill="#222">
    <rect x="0" y="26" width="900" height="30" fill="#ececec"/>
    <g>
      <rect x="8" y="32" width="56" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="36" y="45" text-anchor="middle">Projekt…</text>
      <rect x="68" y="32" width="58" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="97" y="45" text-anchor="middle">Beispiele</text>
      <rect x="130" y="32" width="34" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="147" y="45" text-anchor="middle">Neu</text>
      <rect x="168" y="32" width="64" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="200" y="45" text-anchor="middle">Speichern</text>
      <rect x="250" y="32" width="48" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="274" y="45" text-anchor="middle">Prüfen</text>
      <rect x="302" y="32" width="96" height="18" rx="3" fill="#cdebcd" stroke="#6ab06a"/><text x="350" y="45" text-anchor="middle">▶ Ausführen (F5)</text>
      <rect x="402" y="32" width="88" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="446" y="45" text-anchor="middle">NPU-Demo</text>
      <rect x="836" y="32" width="56" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="864" y="45" text-anchor="middle">? Hilfe</text>
    </g>
  </g>
  <!-- Werkzeugleiste 2: Verbindung -->
  <g font-size="11" fill="#222">
    <rect x="0" y="56" width="900" height="28" fill="#ececec"/>
    <text x="10" y="74">Modus:</text>
    <rect x="52" y="60" width="92" height="18" rx="3" fill="#fff" stroke="#888"/><text x="60" y="73">Linux-NPU ▾</text>
    <text x="156" y="74">Port:</text>
    <rect x="190" y="60" width="96" height="18" fill="#fff" stroke="#888"/><text x="196" y="73">/dev/ttyUSB1</text>
    <text x="296" y="74">Baud:</text>
    <rect x="332" y="60" width="60" height="18" fill="#fff" stroke="#888"/><text x="338" y="73">1777778</text>
    <rect x="400" y="60" width="66" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="433" y="73" text-anchor="middle">Verbinden</text>
    <rect x="472" y="60" width="108" height="18" rx="3" fill="#dde8ff" stroke="#7b94c8"/><text x="526" y="73" text-anchor="middle">NPU-Linux flashen</text>
    <rect x="586" y="60" width="92" height="18" rx="3" fill="#f6f6f6" stroke="#aaa"/><text x="632" y="73" text-anchor="middle">Anmelden (root)</text>
  </g>
  <!-- Projektliste -->
  <g font-size="11">
    <rect x="6" y="90" width="150" height="444" fill="#fafafa" stroke="#b7b7b7"/>
    <text x="14" y="106" fill="#555">Projekt (.py)</text>
    <rect x="12" y="116" width="138" height="16" fill="#cfe0ff"/><text x="18" y="128" fill="#123">npu_linux_demo.py</text>
    <text x="18" y="146" fill="#333">matmul.py</text>
    <text x="18" y="162" fill="#333">relu_test.py</text>
  </g>
  <!-- Editor (dunkel) -->
  <g font-size="11.5" font-family="DejaVu Sans Mono, monospace">
    <rect x="160" y="90" width="734" height="286" fill="#1d1f21" stroke="#555"/>
    <text x="168" y="108"><tspan fill="#7f848e"># NPU unter Linux – läuft als /prog.py</tspan></text>
    <text x="168" y="126"><tspan fill="#c678dd">import</tspan><tspan fill="#e6e6e6"> npu</tspan></text>
    <text x="168" y="144"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'selftest='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.selftest()))</tspan></text>
    <text x="168" y="162"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'dot='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.dot([</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">2</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">3</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">4</tspan><tspan fill="#e6e6e6">],[</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">],</tspan><tspan fill="#d19a66">0</tspan><tspan fill="#e6e6e6">)))</tspan></text>
    <text x="168" y="180"><tspan fill="#61afef">print</tspan><tspan fill="#e6e6e6">(</tspan><tspan fill="#98c379">'cell='</tspan><tspan fill="#e6e6e6"> + </tspan><tspan fill="#61afef">str</tspan><tspan fill="#e6e6e6">(npu.cell([</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">8</tspan><tspan fill="#e6e6e6">],[</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">1</tspan><tspan fill="#e6e6e6">],</tspan><tspan fill="#d19a66">0x40000000</tspan><tspan fill="#e6e6e6">,</tspan><tspan fill="#d19a66">0</tspan><tspan fill="#e6e6e6">)))</tspan></text>
    <rect x="160" y="358" width="734" height="18" fill="#111"/><text x="168" y="371" fill="#98c379">✓ Syntax OK</text>
  </g>
  <!-- Terminal -->
  <g font-size="11" font-family="DejaVu Sans Mono, monospace">
    <rect x="160" y="380" width="734" height="154" fill="#111" stroke="#555"/>
    <text x="168" y="396" fill="#9bd">Terminal (REPL / serieller Strom)</text>
    <text x="168" y="414" fill="#bbb">[Upload /prog.py: OK, 358 B]</text>
    <text x="168" y="430" fill="#bbb">[run /micropython /prog.py]</text>
    <text x="168" y="448" fill="#8ad">  MicroPython UNTER LINUX auf dem eigenen RV32IMA</text>
    <text x="168" y="464" fill="#8ad">  [npu] /dev/mem @0x0200E000 gemappt -&gt; import npu</text>
    <text x="168" y="482" fill="#d8d8d8">selftest=True</text>
    <text x="168" y="498" fill="#d8d8d8">dot=10</text>
    <text x="168" y="514" fill="#d8d8d8">cell=16</text>
    <text x="168" y="530" fill="#d8d8d8">DEMO-OK</text>
  </g>
</svg>

**Der Ablauf in vier Schritten.**

1. **NPU-Linux flashen** – lädt `sd_linux_npu.fs` *flüchtig* ins SRAM (ohne `-f`, nichts wird
   dauerhaft überschrieben). Die SD-Karte muss ein passendes `IMAGE` und `BOARD.DTB` tragen –
   aufgespielt per Tab *Flashen & Deploy* bzw. `sdput.py` (siehe [KT26](KT26-serielle-konsole-deploy.md)).
2. **Verbinden** – öffnet die Konsole mit 1 777 778 Baud; Bootlog und `nanosipeed login:`
   erscheinen im Terminal.
3. **Anmelden (root)** – schickt `root` / `mammut` (oder selbst im Terminal tippen).
4. **▶ Ausführen (F5)** – lädt den Editor-Inhalt aufs Board und startet ihn.

**Wie der Download funktioniert.** „Ausführen" tippt den Code nicht in einen REPL (wie
bare-metal), sondern überträgt ihn als **Datei** `/prog.py` und startet ihn **nicht-interaktiv**:

```mermaid
sequenceDiagram
  participant IDE as NPU Studio
  participant NSH as nsh (/init, Linux)
  participant MP as /micropython (Userspace)
  IDE->>NSH: rx /prog.py
  NSH-->>IDE: NSH-RX-READY
  IDE->>NSH: [Größe+CRC][Blöcke 4 KiB + CRC], je Block ACK
  NSH-->>IDE: NSH-RX-OK (Datei geschrieben + sync, tty-Nachlauf abgesaugt)
  IDE->>NSH: run /micropython /prog.py
  NSH->>MP: clone + execve(/micropython, /prog.py)
  MP->>MP: Datei lesen, ausführen, NPU via /dev/mem
  MP-->>IDE: Ausgabe (print) → Terminal
```

Dazu kam eine kleine Firmware-Erweiterung: `main_linux.c` erkennt am führenden `/` im
Argument einen **Dateipfad**, liest die Datei mit einem rohen `openat`/`read`-Helfer
(`lx_read_file` in `linux_io.c`) in einen Puffer und führt sie mit `exec_str()` aus. Ein
Argument ohne `/` (z. B. `run /micropython t`) startet weiterhin den eingebauten Selbsttest.
Der Upload selbst nutzt das `rx`-Builtin von `nsh` – dasselbe blockweise, CRC-gesicherte
Protokoll, mit dem auch ein neues Kernel-`IMAGE` ohne Kartenumstecken aufs Board kommt
([KT26](KT26-serielle-konsole-deploy.md)).

> **Die Tücke mit der Konsole – und wo sie hingehört.** Während `rx` liest die Firmware die
> UART direkt per MMIO; schaltet sie danach wieder auf den normalen Kernel-Pfad, spielt der
> tty eine **Kopie der empfangenen Bytes nach**. Käme sofort `run`, landete diese Kopie als
> „Tastatureingabe" in der `nsh`-Zeilenbearbeitung – der Editor-Code erschiene als lauter
> `nicht gefunden`-Fehler. Der erste, host-seitige Reflex war, den Port nach dem Upload kurz zu
> schließen und neu zu öffnen; das war fragil (reines Timing). Der **richtige** Fix sitzt in der
> Firmware: `cmd_rx` in `nsh.c` **saugt den Nachlauf selbst ab** – nach dem Capture-Aus liest es
> `fd0` roh und nicht-blockierend leer (VMIN=0/VTIME=0,2 s, fertig nach ~0,6 s Stille), bevor es
> den Prompt zurückgibt. Damit kommt gar keine Kopie mehr bei der Zeilenbearbeitung an,
> `rx`+`run` laufen in **einer** Sitzung sauber, und die IDE bleibt einfach. Eine lehrreiche
> Erinnerung: Wo ein Problem entsteht, gehört auch sein Fix hin – nicht ans andere Ende der
> Leitung.

**Demo (echte Board-Ausgabe).** Mit dem Code aus der Abbildung – ein Dreizeiler, der
`npu.selftest()`, ein Punktprodukt und eine gemmlowp-Zelle rechnet:

```
[Upload /prog.py: OK, 358 B]
[run /micropython /prog.py]
=====================================================
  MicroPython UNTER LINUX auf dem eigenen RV32IMA
  REPL ueber stdin/stdout, NPU via /dev/mem-mmap
=====================================================
  [npu] /dev/mem @0x0200E000 gemappt -> import npu
selftest=True
dot=10          # 1+2+3+4, Shift 0
cell=16         # 32 × 0.5  (M0 = 0x40000000)
DEMO-OK
```

Die Werte stimmen mit der Hand-Rechnung und mit der Co-Sim aus [T5](T5-npu-treiber-cosim.md)
überein – die NPU rechnet unter Linux bit-genau dasselbe wie in der Simulation. Ein zweites,
ganz anderes Programm (`summe=24`, `npu_dot=24`, `npu_cell=16`) lief über denselben Weg: Der
Download ist nicht auf ein fest eingebautes Beispiel beschränkt, sondern führt **beliebigen**
Editor-Code aus.

## T7.11 – Die eingebaute Hilfe

Ein Werkzeug, das man ohne Handbuch bedienen kann, ist mehr wert. Der sechste Tab **Hilfe**
(oder der Knopf „? Hilfe" oben rechts im IDE-Tab) fasst alles Nötige zusammen – die zwei
Modi, der Vier-Schritte-Ablauf für Linux-NPU, SRAM gegen Flash, die Registerkarte und ein
kurzer Fehlersuch-Abschnitt. Alles offline, direkt im Fenster:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 900 470" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="900" height="470" fill="#ececec" stroke="#b7b7b7"/>
  <rect x="0" y="0" width="900" height="26" fill="#dcdcdc"/>
  <g font-size="12" fill="#333">
    <text x="70" y="17" text-anchor="middle">Modell</text>
    <text x="175" y="17" text-anchor="middle">Flashen &amp; Deploy</text>
    <text x="300" y="17" text-anchor="middle">MicroPython-IDE</text>
    <text x="410" y="17" text-anchor="middle">Konsole</text>
    <text x="505" y="17" text-anchor="middle">NPU-Info</text>
    <rect x="548" y="2" width="56" height="24" fill="#f6f6f6" stroke="#b7b7b7"/>
    <text x="576" y="17" text-anchor="middle" font-weight="bold">Hilfe</text>
  </g>
  <rect x="10" y="34" width="880" height="428" fill="#fbfbfb" stroke="#ccc"/>
  <g font-family="DejaVu Sans, Arial">
    <text x="26" y="62" font-size="19" font-weight="bold" fill="#0a3d62">NPU Studio – Hilfe</text>
    <text x="26" y="84" font-size="12" fill="#333">Eine kleine IDE für den INT8-NPU auf dem Tang Nano 20K. Fünf Arbeitsbereiche plus diese Hilfe.</text>
    <text x="26" y="112" font-size="14" font-weight="bold" fill="#0a7a50">Die zwei Betriebsarten der MicroPython-IDE</text>
    <text x="26" y="132" font-size="12" fill="#222">• Bare-Metal – MicroPython läuft direkt auf dem RV32-Kern (mp_board.fs), /dev/ttyUSB1 @ 115200.</text>
    <text x="26" y="150" font-size="12" fill="#222">• Linux-NPU – eigener Linux-Kern mit NPU (sd_linux_npu.fs); MicroPython als Userspace-Programm,</text>
    <text x="38" y="166" font-size="12" fill="#222">NPU über /dev/mem, Konsole 1777778 Baud, Code als /prog.py + run /micropython /prog.py.</text>
    <text x="26" y="194" font-size="14" font-weight="bold" fill="#0a7a50">Linux-NPU in 4 Schritten</text>
    <text x="26" y="214" font-size="12" fill="#222">1. NPU-Linux flashen (SRAM, kein -f).  2. Verbinden (1777778 Baud).</text>
    <text x="26" y="230" font-size="12" fill="#222">3. Anmelden (root/mammut).  4. ▶ Ausführen – lädt /prog.py und startet es.</text>
    <text x="26" y="258" font-size="14" font-weight="bold" fill="#0a7a50">Flashen: SRAM vs. Flash</text>
    <text x="26" y="278" font-size="12" fill="#222">„In SRAM laden" ist flüchtig (ideal zum Ausprobieren).</text>
    <text x="26" y="294" font-size="12" fill="#b02020" font-weight="bold">„In Flash brennen (-f)" ist dauerhaft – nur bewusst nutzen.</text>
    <text x="26" y="322" font-size="14" font-weight="bold" fill="#0a7a50">Wenn etwas klemmt</text>
    <text x="26" y="342" font-size="12" fill="#222">• „Could not configure port" auf ttyUSB0: das ist JTAG – nimm ttyUSB1.</text>
    <text x="26" y="358" font-size="12" fill="#222">• openFPGALoader „no device": läuft noch ein Terminal? Erst „Trennen", dann flashen.</text>
    <text x="26" y="374" font-size="12" fill="#222">• Kein Shell-Prompt nach Login: Board frisch gebootet? Reset abwarten, erneut „Anmelden".</text>
    <text x="26" y="390" font-size="12" fill="#222">• Upload bricht mit NAK ab: Baud 1777778? Richtiger Bitstream (sd_linux_npu.fs)?</text>
    <text x="26" y="406" font-size="12" fill="#222">• pyserial fehlt: pip install pyserial.</text>
  </g>
</svg>

Der Hilfetext liegt als Methode `_build_help` in `npu_studio.py` – reiner Tkinter-Text mit
ein paar Farb-Tags, kein externes Format. Damit bleibt die IDE in **einer** Datei, ohne
Abhängigkeit zu einem Hilfe-Browser oder einer Markdown-Engine. Dieselbe Disziplin wie beim
Rest: so wenig bewegliche Teile wie möglich.

> 🦣 **Die Lehre dieses Kapitels.** Eine gute Werkbank versteckt die Mathematik nicht, sondern
> macht sie zugänglich: `quantize.py` rechnet bit-genau und ist ohne GUI importierbar; die
> IDE degradiert anmutig, wenn TensorFlow, pyserial oder das Board fehlen; und eine einzige
> Queue-Pumpe hält die Oberfläche thread-sicher. Derselbe Tab erreicht den NPU zweimal – als
> bare-metal-Firmware *und* als Python-Programm unter Linux –, der Download fährt um die
> Tücken einer seriellen Leitung herum, und eine eingebaute Hilfe macht das Ganze ohne
> Handbuch bedienbar. So wird aus einer Sammlung von Skripten ein Werkzeug, mit dem man den
> ganzen Weg aus [T6](T6-modell-aufs-board.md) tatsächlich geht – bis der NPU unter Linux rechnet.
