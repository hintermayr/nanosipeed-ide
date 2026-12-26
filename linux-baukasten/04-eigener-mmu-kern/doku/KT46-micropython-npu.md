# KT46 – MicroPython spricht mit der NPU

Bisher haben wir die NPU aus C angesteuert – über den Treiber `npu.h` und die
TFLite-Offload-Kernel. Dieser Anhang zeigt die bequemste Art, mit dem Beschleuniger zu
*spielen*: ein winziges **MicroPython** läuft bare-metal auf demselben RV32IMA-Kern, und ein
eingebautes C-Modul `npu` macht die Hardware in drei Zeilen Python erreichbar:

```python
>>> import npu
>>> npu.acc([1, 2, 3, 4], [1, 1, 1, 1])
10
```

Kein Compiler, kein Flashen zwischen zwei Experimenten – einfach im REPL tippen und die DSP-MACs
rechnen lassen.

## KT46.1 – Das Gesamtbild

MicroPython ist hier **kein Linux-Programm**, sondern eine eigenständige Firmware, die im SDRAM
läuft und die REPL über die UART bereitstellt. Das `npu`-Modul greift – weil alles bare-metal
ist – direkt auf die MMIO-Register der NPU zu, genau wie der C-Treiber.

```mermaid
flowchart TB
  subgraph Host["PC"]
    REPL["Terminal / upload_mp.py<br/>(UART 115200)"]
  end
  subgraph FPGA["Tang Nano 20K – RV32IMA-SoC"]
    MP["MicroPython-Firmware (SDRAM)<br/>REPL + Modul npu"]
    MOD["C-Modul modnpu.c<br/>MMIO poke/peek"]
    NPU["NPU @ 0x0200E000<br/>MAC + gemmlowp-Requant"]
    DSP["4x DSP (MULT9X9)"]
    MP --> MOD --> NPU --> DSP
  end
  REPL <-->|"UART"| MP
```

Wichtig: Es ist **derselbe** SoC-Baustein wie beim Linux-Aufbau, nur mit dem MicroPython-Loader
statt des Linux-Kernels. Die NPU hängt additiv an `0x0200E000` – exakt die Registerkarte aus
[T4](T4-npu-hardware.md) und [KT45](KT45-npu-hardwaretests.md).

Es gibt genau **zwei** Wege, ein Python-Programm an die NPU zu bringen. Beide enden am selben
`npu`-Modul; sie unterscheiden sich nur darin, was unter MicroPython läuft und wie das Skript
dort ankommt:

```mermaid
flowchart TB
  PY["Dein .py-Programm"]
  PY --> A["Weg 1: Bare-Metal<br/>REPL-Firmware im SDRAM"]
  PY --> B["Weg 2: Linux<br/>MicroPython als Userspace-Programm"]
  A -->|"abtippen / upload_mp.py"| MOD
  B -->|"NPU Studio: rx-Download, dann run"| MOD
  MOD["Modul npu"] --> NPU["NPU @ 0x0200E000"]
```

Weg 1 ist der schnellste zum Ausprobieren (KT46.2), Weg 2 fügt sich in ein echtes
Linux-System ein und wird komfortabel aus der IDE bedient ([T7.10](T7-npu-studio-ide.md)).

## KT46.2 – Die Python-API

Das Modul `npu` bietet vier Funktionen. Ein- und Ausgaben sind ganzzahlig (der SoC hat keine
FPU – INT8/INT32 ist ohnehin die Welt der quantisierten Netze):

| Aufruf | Rückgabe | Bedeutung |
|---|---|---|
| `npu.acc(a, w)` | INT32 | Roh-Akkumulator Σ a·w (vor Requantisierung) |
| `npu.dot(a, w, shift=0, relu=0)` | INT8 | einfacher Shift-Pfad: `sat8(ReLU?(acc >> shift))` |
| `npu.cell(a, w, m0, shift, bias=0, zp=0)` | INT8 | voller gemmlowp-/TFLite-Requant-Pfad |
| `npu.selftest()` | bool | A=[1,2,3,4]·W=[1,1,1,1] → 10 → `True` |

`a` und `w` sind Listen von Ganzzahlen (−128…127). Die Länge wird intern auf ein Vielfaches
von 4 mit Nullen aufgefüllt, weil die NPU vier INT8-Werte pro Wort packt.

> **Große Zahlen:** Der gemmlowp-Multiplikator `M0` liegt im Bereich [2³⁰, 2³¹) – z. B.
> `0x4000_0000`. Das ist größer als ein 31-Bit-Small-Int, deshalb aktiviert der Port
> `MICROPY_LONGINT_IMPL_MPZ` (beliebig große Ganzzahlen, ohne zusätzliche Bibliothek).
> Ohne diese Zeile meldet `npu.cell(...)` einen `OverflowError` beim Literal `0x40000000`.

### Beispiel 1 – Ein Neuron von Hand

```python
>>> import npu
>>> a = [10, 20, -30, 40]
>>> w = [1, -1, 1, -1]
>>> npu.acc(a, w)          # 10 - 20 - 30 - 40
-80
>>> npu.dot(a, w, 0, 1)    # mit ReLU: negativ -> 0
0
```

### Beispiel 2 – Skalierung über den Shift-Pfad

```python
>>> npu.acc([10, 10, 10, 10], [1, 1, 1, 1])   # = 40
40
>>> npu.dot([10, 10, 10, 10], [1, 1, 1, 1], 2) # 40 >> 2
10
```

### Beispiel 3 – Echte TFLite-Requantisierung

`npu.cell` benutzt den bit-genauen gemmlowp-Pfad (`M0`, Shift, Bias, Zero-Point). `M0 =
0x4000_0000` ist 2³⁰, also „× 0,5"; die Rechnung ist dieselbe wie in
[KT45](KT45-npu-hardwaretests.md) und [KT5](KT5-festkomma-arithmetik.md):

```python
>>> npu.cell([1, 2, 3, 4], [1, 1, 1, 1], 0x40000000, 0)       # 10 * 0.5
5
>>> npu.cell([1, 2, 3, 4], [1, 1, 1, 1], 0x40000000, 0, 0, 7) # + Zero-Point 7
12
```

### Beispiel 4 – Eine kleine Schicht in reinem Python

Weil die Orchestrierung in Python steht, lässt sich eine ganze Fully-Connected-Schicht
Neuron für Neuron auf der NPU rechnen – ideal zum Ausprobieren:

```python
import npu

def fc_layer(x, weights, m0, shift):
    # weights: Liste von Gewichtsvektoren (ein Vektor pro Ausgabe-Neuron)
    out = []
    for w in weights:
        out.append(npu.cell(x, w, m0, shift))   # Dot + TFLite-Requant in HW
    return out

x  = [12, -4, 7, 30]
W  = [[1, 0, 1, 0], [0, 1, 0, 1], [1, 1, 1, 1]]
print(fc_layer(x, W, 0x40000000, -1))
```

## KT46.3 – Wie das C-Modul die Hardware erreicht

Das Modul (`ports/nanosipeed/modnpu.c`) ist bewusst schlank. Der Kern ist das Packen der
Python-Liste in die Scratchpads und das Pollen des `done`-Bits:

```c
// 4 INT8 pro 32-Bit-Wort in die A/W-Scratchpads der NPU schreiben
for (unsigned i = 0; i < nch; i++) {
    uint32_t aw = 0, ww = 0;
    for (unsigned l = 0; l < 4; l++) {
        unsigned idx = i*4 + l;
        int av = (idx < alen) ? mp_obj_get_int(aitems[idx]) : 0;
        int wv = (idx < alen) ? mp_obj_get_int(witems[idx]) : 0;
        aw |= (uint32_t)(av & 0xFF) << (l*8);
        ww |= (uint32_t)(wv & 0xFF) << (l*8);
    }
    NPU_REG(NPU_A + i*4) = aw;
    NPU_REG(NPU_W + i*4) = ww;
}
NPU_REG(NPU_NCHUNK) = nch;
NPU_REG(NPU_CTRL)   = 1u;                       // start
while (!(NPU_REG(NPU_STATUS) & 0x2u)) { }       // auf done warten
```

Registriert wird das Modul mit einer einzigen Zeile, die MicroPython beim Bauen einsammelt:

```c
MP_REGISTER_MODULE(MP_QSTR_npu, npu_user_cmodule);
```

Danach kennt der Interpreter `import npu` wie ein eingebautes Modul.

## KT46.4 – Bauen, flashen, loslegen

Drei Schritte, alle mit Werkzeugen aus dem Baukasten:

```mermaid
flowchart LR
  A["build-micropython.sh<br/>-> firmware.bin"] --> C
  B["build_mp_board.sh<br/>-> mp_board.fs (SoC + NPU)"] --> C
  C["openFPGALoader (SRAM)<br/>+ run_mp_npu_board.py"] --> D["REPL: import npu"]
```

1. **MicroPython bauen** (das `npu`-Modul ist über die `Makefile`-Zeile `SRC_C += modnpu.c`
   fest eingebaut):
   ```
   cd 04-eigener-mmu-kern/python && ./build-micropython.sh
   ```
2. **Den SoC-Bitstream bauen** – derselbe wie `soc_sdram_board`, aber mit additiv eingehängter
   NPU @0x0200E (drei Zeilen in `soc_linux_top32.v`: `is_npu`-Dekodierung, `npu_soc`-Instanz,
   Lese-Mux):
   ```
   cd 06_eigener_kern_doppelter_takt && ./build_mp_board.sh
   ```
3. **Flashen + hochladen + testen** – flüchtig ins SRAM (kein `-f`, dein permanentes Image
   bleibt erhalten):
   ```
   python3 run_mp_npu_board.py
   ```
   Das Skript flasht, lädt `firmware.bin` über den `boot_mp`-Loader ins SDRAM und fährt im
   REPL `npu.selftest()`, `npu.acc(...)`, `npu.dot(...)` und `npu.cell(...)` – und prüft die
   Ergebnisse gegen die erwarteten Werte.

## KT46.5 – Die Beispielsammlung: von der Schicht zum Klassifikator

NPU Studio bringt im Ordner `npu_studio/examples/` eine Reihe eigenständiger `.py`-Dateien
mit. Jede ist für sich lauffähig – entweder interaktiv im REPL (KT46.2) oder, viel bequemer,
per **Download** aus der IDE in das Linux-MicroPython auf dem Board (T7.10). Dieselbe
`npu`-API trägt beide Wege; der einzige Unterschied ist, wer das Skript startet.

| Datei | Thema | Kern-Aufruf |
|-------|-------|-------------|
| `01_npu_grundlagen.py` | Was die vier Funktionen tun | `acc`, `dot`, `cell`, `selftest` |
| `02_shift_relu.py` | Skalierung + ReLU über den Shift-Pfad | `dot(..., shift, relu)` |
| `03_tflite_requant.py` | Bit-genaue TFLite-Requantisierung | `cell(..., m0, shift, bias, zp)` |
| `04_fc_schicht.py` | Eine Fully-Connected-Schicht in Python | Schleife über `cell` |
| `05_relu_schicht.py` | Eine ReLU-Schicht als Zeilen-Schleife | `dot(..., relu=1)` |
| `06_zwei_schichten_mlp.py` | Zweischichtiges MLP, Schicht für Schicht | zwei `dot`-Schleifen |
| `07_argmax_klassifikation.py` | Klassifikationskopf mit argmax | `cell` + `argmax` |
| `08_matrix_vektor.py` | NPU als reines MAC-Werk | `acc` (roher INT32) |

Die Beispiele 05–08 bauen aufeinander auf: erst eine Schicht, dann ein ganzes Netz, dann
der Entscheidungskopf, und schließlich die NPU als nackter Rechenbaustein. Alle vier
Ausgaben unten sind **real auf dem Board gelaufen** (Linux-MicroPython, NPU über `/dev/mem`).

### Beispiel 5 – Eine ReLU-Schicht

Eine Schicht ist nichts weiter als „pro Neuron ein Punktprodukt". `npu.dot(x, w, shift, relu)`
erledigt Dot-Produkt, Rechts-Shift und ReLU in einem Hardware-Aufruf; die Schleife darüber
ist reines Python:

```python
def layer(x, gewichte, shift=0, relu=0):
    return [npu.dot(x, w, shift, relu) for w in gewichte]

x  = [10, -20, 30, -5]
W  = [[1, 1, 0, 0], [1, 1, 1, 1], [-1, 0, 0, 0]]
print("Eingang:", x)
print("ReLU   :", layer(x, W, 0, 1))
```

```
Eingang: [10, -20, 30, -5]
ReLU   : [15, 65, 0]
```

Das dritte Neuron rechnet `-10`, ReLU klemmt es auf `0` – genau das, was eine versteckte
Schicht tun soll.

### Beispiel 6 – Ein zweischichtiges MLP

Ein echtes Netz ist nur dieselbe Schleife, zweimal gestapelt. Die versteckte Schicht nutzt
ReLU und einen Rechts-Shift, die Ausgabeschicht liefert rohe Logits:

```python
h = layer([8, 8, 8, 8], W1, 2, 1)   # 4 -> 3, ReLU, >>2
y = layer(h, W2, 0, 0)              # 3 -> 2, reine Logits
print("hidden:", h)
print("logits:", y)
```

```
hidden: [8, 4, 0]
logits: [12, 4]
```

Der Datenfluss ist genau der eines gelernten Netzes – nur dass hier jede Multiply-Accumulate
in der Hardware passiert:

```mermaid
flowchart LR
  X["Eingang<br/>4 Werte"] --> H["versteckt<br/>3 Neuronen · ReLU · >>2"]
  H --> Y["Ausgabe<br/>2 Logits"]
  H -.->|npu.dot| HW["NPU"]
  Y -.->|npu.dot| HW
```

### Beispiel 7 – Der Klassifikationskopf (argmax)

So endet jedes Klassifikationsnetz: pro Klasse eine `cell` (Dot-Produkt + bit-genaue
Requantisierung), dann wählt `argmax` die wahrscheinlichste Klasse:

```python
logits = [npu.cell(x, w, M_ONE, -1) for w in W]   # ~ acc * 1.0, dann >>1
print("logits:", logits)
print("Klasse:", argmax(logits))
```

```
logits: [20, 40, 10]
Klasse: 1
```

### Beispiel 8 – Die NPU als MAC-Werk

`npu.acc` liefert den **vollen INT32-Akkumulator** ohne Requantisierung – ideal, um die NPU
als reinen Rechenbaustein zu zeigen. Eine Matrix-Vektor-Multiplikation ist dann eine
Zeile-mal-Vektor-Schleife, exakt auch mit negativen Werten:

```python
def matvec(A, x):
    return [npu.acc(zeile, x) for zeile in A]

print("A . x =", matvec(A, x))
print("neg   =", npu.acc([-5, 10, -3, 2], [2, 1, 1, 1]))
```

```
A . x = [10, 2, 4]
neg   = -1
```

**Screenshot: die vier Beispiele in der NPU-Studio-Konsole.** Genau diese Ausgabe erscheint,
wenn man die Dateien nacheinander im Linux-NPU-Modus mit **▶ Ausführen** auf das Board schickt
(jedes Mal: Upload nach `/prog.py`, dann `run /micropython /prog.py`). Die Zahlen sind **real
vom Board**, bit-genau wie die Co-Simulation:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 860 470" font-family="DejaVu Sans, Arial">
  <rect x="0" y="0" width="860" height="470" fill="#ececec" stroke="#b7b7b7"/>
  <!-- Fenstertitel -->
  <rect x="0" y="0" width="860" height="24" fill="#dcdcdc"/>
  <text x="12" y="16" font-size="12" fill="#333" font-weight="bold">NPU Studio – Konsole</text>
  <text x="200" y="16" font-size="11" fill="#666">Linux-NPU · /dev/ttyUSB1 @ 1 777 778 Baud</text>
  <!-- Terminal -->
  <g font-size="12" font-family="DejaVu Sans Mono, monospace">
    <rect x="8" y="30" width="844" height="432" fill="#111" stroke="#555"/>
    <text x="18" y="50"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 05_relu_schicht</tspan></text>
    <text x="18" y="68" fill="#7f848e">MicroPython UNTER LINUX auf dem eigenen RV32IMA</text>
    <text x="18" y="86"><tspan fill="#bbb">Eingang: </tspan><tspan fill="#e6e6e6">[10, -20, 30, -5]</tspan></text>
    <text x="18" y="104"><tspan fill="#bbb">ReLU   : </tspan><tspan fill="#98c379">[15, 65, 0]</tspan></text>

    <text x="18" y="132"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 06_zwei_schichten_mlp</tspan></text>
    <text x="18" y="150"><tspan fill="#bbb">hidden: </tspan><tspan fill="#98c379">[8, 4, 0]</tspan></text>
    <text x="18" y="168"><tspan fill="#bbb">logits: </tspan><tspan fill="#98c379">[12, 4]</tspan></text>

    <text x="18" y="196"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 07_argmax_klassifikation</tspan></text>
    <text x="18" y="214"><tspan fill="#bbb">logits: </tspan><tspan fill="#98c379">[20, 40, 10]</tspan></text>
    <text x="18" y="232"><tspan fill="#bbb">Klasse: </tspan><tspan fill="#d19a66">1</tspan></text>

    <text x="18" y="260"><tspan fill="#9bd">nanosipeed:/# </tspan><tspan fill="#e6e6e6">run /micropython /prog.py</tspan><tspan fill="#555">   # 08_matrix_vektor</tspan></text>
    <text x="18" y="278"><tspan fill="#bbb">A . x = </tspan><tspan fill="#98c379">[10, 2, 4]</tspan></text>
    <text x="18" y="296"><tspan fill="#bbb">neg   = </tspan><tspan fill="#d19a66">-1</tspan></text>

    <text x="18" y="330" fill="#9bd">nanosipeed:/# </text>
    <rect x="128" y="320" width="8" height="14" fill="#98c379"/>

    <text x="18" y="400" fill="#5a6b4a">— alle Werte bit-genau wie die NumPy/TFLite-Referenz —</text>
    <text x="18" y="440" fill="#555">NPU @ 0x0200E000 · INT8-MAC + gemmlowp-Requant · Kern 48 MHz</text>
  </g>
</svg>

> **Download statt Abtippen.** In NPU Studio lädt man eine dieser Dateien, schaltet auf
> **Linux-NPU**, klickt **Anmelden** und dann **Ausführen** – die IDE schiebt die Datei per
> `rx` auf das Board und startet sie unter MicroPython (T7.10). Die Ausgaben oben erscheinen
> dann live in der seriellen Konsole.

> 🦣 **Die Lehre dieses Anhangs.** Ein Beschleuniger ist nur so nützlich wie sein Zugang.
> Mit einem 60-Zeilen-C-Modul wird aus der NPU ein Python-Objekt – man tippt `npu.cell(...)`
> und bekommt dieselbe bit-genaue TFLite-Zahl wie aus dem C-Kernel, nur interaktiv. Genau
> dieser kurze Weg vom Experiment zur Hardware macht den Unterschied beim Lernen: Erst
> begreift man eine Schicht im REPL, dann gießt man sie in C.
