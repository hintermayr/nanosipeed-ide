# KT12 – Der Referenzgenerator `gen_cnn.py`

Die Co-Simulation ([T5](T5-npu-treiber-cosim.md)) vergleicht die Hardware gegen eine
**numpy-Referenz**. Diese Referenz – und die Testdaten für das Board-C-Programm – erzeugt ein
einziges Skript: `gen_cnn.py`. Es ist die „Quelle der Wahrheit" der ganzen CNN-Co-Simulation.
Dieser Anhang erklärt, wie es aufgebaut ist.

## KT12.1 – Was es erzeugt

`gen_cnn.py` rechnet ein komplettes winziges INT8-CNN – die Struktur echter MNIST-/Keyword-
Modelle, nur klein genug für eine schnelle Simulation:

```
Eingang 8×8×1
 → Conv1 2×2 ×4 (stride 1, valid) → ReLU → 7×7×4
 → MaxPool 2×2 (stride 2)                 → 3×3×4
 → Conv2 2×2 ×4 (stride 1, valid) → ReLU → 2×2×4
 → Flatten (16) → FC 16→4                 → 4 Logits
 → Argmax                                 → Klasse 0..3
```

Daraus schreibt es zwei Dateien:

- **`cnn_data.h`** – Eingang, Gewichte, Bias und Quant-Parameter aller Schichten (durchgängig
  im HWC-Layout: Höhe, Breite, Kanal). Das ist das „Modell" für das C-Programm.
- **`cnn_expected.txt`** – **ein** gepacktes Ergebniswort (hex): obere 4 Bit = Argmax-Klasse,
  untere 28 Bit = FNV-1a-32-Prüfsumme über **alle** INT8-Ausgaben **jeder** Schicht.

Die Prüfsumme über *alle* Zwischenausgaben ist der Clou: Stimmt sie, ist nicht nur das
Endergebnis richtig, sondern **jede einzelne Zahl** in jeder Schicht – ein viel strengerer
Test als nur die Klasse zu vergleichen.

## KT12.2 – Die Requant-Mathematik ist dieselbe wie in Hardware

`gen_cnn.py` enthält `srdhm`/`rdbpot`/`mbqm`/`requant` **bit-genau** wie `npu_requant.v`
([T4](T4-npu-hardware.md)) und `quantize.py` ([T7](T7-npu-studio-ide.md)) – mit expliziter
32-Bit-Wrap-Arithmetik, damit Python dasselbe Überlaufverhalten zeigt wie die Hardware:

```python
def wrap32(x):
    x &= 0xFFFFFFFF
    return x - (1 << 32) if (x & 0x80000000) else x

def srdhm(a, b):
    a = wrap32(a); b = wrap32(b)
    overflow = (a == b == -(1 << 31))
    ab = a * b
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    s = ab + nudge
    D = 1 << 31
    d = (s // D) if s >= 0 else -((-s) // D)   # Division ZUR NULL hin
    return (1 << 31) - 1 if overflow else wrap32(d)

def requant(acc, bias, m0, shift, zp):
    return max(-128, min(127, mbqm(wrap32(acc + bias), m0, shift) + zp))
```

Der Punkt: **Drei unabhängige Implementierungen** derselben Mathematik – Verilog, Python-im-
Generator, Python-in-der-IDE – müssen bit-gleich sein. Divergieren sie, liegt ein Fehler vor.
Das ist Redundanz als Qualitätssicherung.

## KT12.3 – Festes Netz oder Fuzzing

Ohne Argument erzeugt `gen_cnn.py` ein **festes** Netz (reproduzierbar, für den
Standard-Co-Sim-Lauf). Mit `SEED <n>` erzeugt es ein **zufälliges**, aber deterministisch
geseedetes Netz:

```bash
python3 -I gen_cnn.py              # festes Netz → cnn_data.h, cnn_expected.txt
python3 -I gen_cnn.py SEED 42      # Zufallsnetz Nr. 42 (run_cnn_fuzz.sh ruft das in Schleife)
```

`run_cnn_fuzz.sh` ruft es mit immer neuen Seeds und jagt jedes erzeugte Netz durch die
Hardware-Simulation – daher die „8/8 grün" aus [T5](T5-npu-treiber-cosim.md). Jeder Seed ist
ein anderes Netz mit anderen Gewichten, Eingaben und Quant-Parametern; wenn alle bestehen, ist
die Übereinstimmung kein Zufall.

## KT12.4 – Warum ein eigener Generator (und nicht gleich TFLite)?

TensorFlow ist in der Entwicklungsumgebung nicht installiert. `gen_cnn.py` erzeugt die
Quant-Parameter darum aus **synthetischen** Gewichten – aber mit **exakt** derselben Mathematik
(`quantize_multiplier`, per-tensor-Quant), die TFLite verwendet. Der Code-Pfad ab dem
C-Programm ([T6](T6-modell-aufs-board.md), Station ④) ist identisch; es wird nur die *Quelle*
der Zahlen getauscht (synthetisch statt `.tflite`). Darum nimmt die Co-Simulation den echten
Modell-Durchlauf bereits bit-genau vorweg – der einzige fehlende Schritt ist, die Zahlen aus
einem echten `.tflite` statt aus dem Zufallsgenerator zu ziehen.

## KT12.5 – Die FNV-1a-Prüfsumme

Warum FNV-1a und nicht einfach alle Zahlen vergleichen? Weil das C-Programm auf dem (Sim-)Board
nur **ein Wort** über die Konsole zurückgeben soll – kompakt und leicht zu parsen. FNV-1a ist
ein schneller, gut streuender Hash:

```c
uint32_t h = 2166136261u;                 // FNV-Offset
for (jede INT8-Ausgabe v jeder Schicht)
    h = (h ^ (uint8_t)v) * 16777619u;     // XOR, dann FNV-Prime
ergebnis = (argmax << 28) | (h & 0x0FFFFFFF);
```

Weicht **irgendeine** Zwischenzahl ab, kippt der Hash komplett – ein 1-Bit-Fehler in Schicht 1
fällt genauso auf wie ein falsches Endergebnis. Das macht die Prüfung scharf und billig
zugleich.

> 🦣 **Die Lehre dieses Anhangs.** Eine gute Referenz ist unbestechlich: `gen_cnn.py` rechnet
> dasselbe Netz mit derselben bit-genauen Mathematik wie die Hardware, prüft **jede**
> Zwischenzahl per Hash und lässt sich beliebig oft mit neuen Zufallsnetzen wiederholen. So wird
> aus „läuft bei mir" ein belastbares „bit-genau, hundertfach".
