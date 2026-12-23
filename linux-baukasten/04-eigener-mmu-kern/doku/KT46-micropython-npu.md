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

> 🦣 **Die Lehre dieses Anhangs.** Ein Beschleuniger ist nur so nützlich wie sein Zugang.
> Mit einem 60-Zeilen-C-Modul wird aus der NPU ein Python-Objekt – man tippt `npu.cell(...)`
> und bekommt dieselbe bit-genaue TFLite-Zahl wie aus dem C-Kernel, nur interaktiv. Genau
> dieser kurze Weg vom Experiment zur Hardware macht den Unterschied beim Lernen: Erst
> begreift man eine Schicht im REPL, dann gießt man sie in C.
