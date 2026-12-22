# T7 – NPU Studio: die eigene IDE

Die sechs Stationen aus [T6](T6-modell-aufs-board.md) – trainieren, quantisieren, Parameter
ziehen, bauen, flashen, debuggen – lassen sich einzeln auf der Kommandozeile erledigen. Aber
bequemer ist eine kleine Werkbank, die alles an einem Ort bündelt: **NPU Studio**, eine
Desktop-IDE in Python/Tkinter, die genau diesen Band-4-Workflow abbildet.

## T7.1 – Vier Tabs für den ganzen Weg

```mermaid
flowchart LR
  subgraph IDE["NPU Studio (Tkinter)"]
    M["① Modell<br/>.tflite lesen / Mini-CNN trainieren<br/>→ Parameter → C-Header"]
    F["② Flashen & Deploy<br/>openFPGALoader (SRAM/Flash)<br/>Seriell→SD (sdput.py)"]
    K["③ Konsole<br/>serielles Terminal (pyserial)"]
    N["④ NPU-Info<br/>Registerkarte + live geparste [NPU]/logits=/argmax="]
  end
  M --> F --> K --> N
```

| Tab | Was er tut | Entspricht in [T6](T6-modell-aufs-board.md) |
|---|---|---|
| **Modell** | `.tflite` einlesen *oder* Mini-CNN trainieren, Quant-Parameter extrahieren, C-Header exportieren | Stationen ①–③ |
| **Flashen & Deploy** | Bitstream ins SRAM/Flash; Firmware/Kernel/DTB per Seriell→SD | Stationen ⑤–⑥ |
| **Konsole** | serielles Terminal zum Board | Debugging |
| **NPU-Info** | Registerkarte als Referenz + Live-Mitschnitt der `[NPU]`-Zeilen | der Monitor aus T6.8 |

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
  MAIN -->|[NPU]/logits=/argmax=| LIVE["NPU-Info spiegelt live"]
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
- Ein **echtes trainiertes `.tflite`** und der **Lauf auf der Hardware** stehen noch aus
  (TensorFlow ist in der Entwicklungsumgebung nicht installiert).
- **Flächen-Haken:** NPU + Forwarding-Pipeline-Kern passen nicht zusammen auf den GW2AR-18.
  Für einen Board-Build mit NPU den Interlock-Kern nehmen oder den SoC verschlanken (siehe
  [T4](T4-npu-hardware.md), T4.6).

Die beiden Dateien der IDE:

- `npu_studio.py` – die Tkinter-IDE (vier Tabs, Thread-sichere Queue-Pumpe).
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

> 🦣 **Die Lehre dieses Kapitels.** Eine gute Werkbank versteckt die Mathematik nicht, sondern
> macht sie zugänglich: `quantize.py` rechnet bit-genau und ist ohne GUI importierbar; die
> IDE degradiert anmutig, wenn TensorFlow, pyserial oder das Board fehlen; und eine einzige
> Queue-Pumpe hält die Oberfläche thread-sicher. So wird aus einer Sammlung von Skripten ein
> Werkzeug, mit dem man den ganzen Weg aus [T6](T6-modell-aufs-board.md) tatsächlich geht.
