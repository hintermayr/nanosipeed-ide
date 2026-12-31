# S16 – Der INT8-NPU-Beschleuniger: Architektur und der Weg vom TensorFlow-Modell aufs Board

Dieses Kapitel beantwortet zwei Fragen, die nach dem Pipeline-Kern ([S15](S15-pipeline-kern-fmax.md))
oft kommen: **Wie sieht der SoC mit dem NPU jetzt aus?** und **wie bringe ich ein
TensorFlow-Modell darauf zum Laufen?** Beides mit ehrlichen Statusmarken – denn ein Teil
des Weges ist simulativ bit-genau bewiesen, ein anderer wartet noch auf das Board.

> ⚠️ **Ehrliche Reichweite zuerst.** „NPU" heißt hier *nicht* neuronale CPU. Es ist ein
> kleiner **INT8-MMIO-Beschleuniger**, der **ein Punktprodukt** (= eine Conv- oder
> Fully-Connected-Ausgabezelle) auf den FPGA-DSP-Blöcken rechnet und das Ergebnis
> TFLite-korrekt requantisiert. Die *Schicht* (viele Zellen, `im2col`, Pooling, Argmax)
> orchestriert der RISC-V-Kern. Der Beschleuniger nimmt dem Kern die Multiplizier-Akkumulier-
> Arbeit ab, nicht die Ablaufsteuerung.

## S16.1 – Wo der NPU im SoC sitzt

Der NPU ist ein ganz normales MMIO-Peripheriemodul – dasselbe Haus-Muster wie UART, PLIC
oder der 1-Wire-Master. Er hängt am **einen** valid/ready-Bus des Kerns und belegt die
Adressseite **`0x0200_E000`**. Für die CPU ist er damit nur ein weiterer Satz Register.

```mermaid
flowchart TB
  subgraph CPUD["CPU-Taktdomäne (rPLL, 43,875 MHz · Board)"]
    CPU["RISC-V-Kern<br/>RV32IMA + Zicsr + Sv32-MMU<br/>(Pipeline + Bus-Adapter)"]
    DEC["Adress-Dekoder<br/>ein valid/ready-Port"]
    CPU <-->|mem_addr / rdata / wstrb| DEC
    DEC -->|addr &lt; BRAM| BRAM["Block-RAM<br/>SBI + Boot-Firmware"]
    subgraph MMIO["MMIO-Peripherie @ 0x0200_xxxx / 0x0201 / 0x0C"]
      CLINT["CLINT 0x0201<br/>Timer/Soft-IRQ"]
      PLIC["PLIC 0x0C<br/>externe IRQ"]
      UART["UART 0x02000 / UART2 0x02001"]
      SD["SD-Karte 0x02004"]
      HDMI["HDMI-Konsole + PS/2 0x02008"]
      COP["Co-Prozessor 0x02009"]
      MISC["WS2812/1-Wire/Quad/IR 0x0200A–D"]
      NPU["★ INT8-NPU 0x0200E"]
    end
    DEC --> MMIO
    DEC -->|"addr[31]=1"| L1["L1-Cache<br/>write-through + invalidate"]
  end
  L1 -->|CDC-Brücke| SDRAMD
  subgraph SDRAMD["SDRAM-Taktdomäne (36 MHz)"]
    SDRAM["8 MB SDRAM<br/>Linux-RAM @ 0x8000_0000"]
  end
```

Der NPU teilt sich also mit allem anderen genau **einen** Speicherbus – kein eigener
DMA-Kanal, kein eigener SDRAM-Port. Das ist Absicht (einfach, und der Flaschenhals liegt
ohnehin woanders, s. S16.4), hat aber eine Folge für die Fläche, auf die wir in S16.5
ehrlich eingehen müssen.

## S16.2 – Was im NPU steckt (Datenpfad)

Innen besteht der NPU aus vier Teilen: einem **Registerfile** (die MMIO-Sicht), zwei
kleinen **Scratchpads** für Aktivierungen `A` und Gewichte `W`, der **MAC-Einheit** auf
den DSP-Blöcken und der **Requantisierungs-Einheit**, die den breiten INT32-Akkumulator
TFLite-korrekt zurück auf INT8 bringt.

```mermaid
flowchart LR
  subgraph REGS["MMIO-Register (Basis 0x0200E000)"]
    CTRL["CTRL 0x00 start"]
    STAT["STATUS 0x04 busy/done"]
    NCH["NCHUNK 0x08 Länge/4"]
    NB["NBATCH 0x30 Zellen/Start"]
    QP["M0 0x20 · RQSHIFT 0x2C<br/>BIAS 0x24 · OUT_ZP 0x28"]
  end
  subgraph SP["Scratchpads (je 4 INT8/Wort)"]
    A["A-Pad 0x100<br/>Aktivierungs-Patch"]
    W["W-Pad 0x200<br/>Gewichte"]
  end
  MAC["MAC-Einheit (DSP)<br/>1×MULT36×36 + 4×MULT9×9<br/>→ INT32-Akkumulator"]
  RQ["Requant (gemmlowp)<br/>(acc+bias)·M0, round,<br/>&gt;&gt;shift, +out_zp, sat INT8"]
  R["R-Pad 0x300<br/>INT8-Batch-Ergebnisse"]
  A --> MAC
  W --> MAC
  NCH --> MAC
  CTRL --> MAC
  MAC --> RQ
  QP --> RQ
  RQ --> R
  RQ --> STAT
  NB -.steuert Schleife.-> MAC
```

**Ein Aufruf** (`npu_dot`/`npu_cell` in `npu.h`): Der Kern schreibt die vier-gepackten
INT8-Werte in `A` und `W`, setzt `NCHUNK` (Vektorlänge/4), die Quant-Parameter und startet
über `CTRL`. Der NPU akkumuliert `A·W` als INT32, requantisiert und meldet `done` in
`STATUS`; der Kern liest das INT8-Ergebnis (roher Shift-Pfad über `RESULT 0x10`, voller
TFLite-Pfad über `RESULT_RQ 0x1C`) und den rohen Akku (`ACC 0x14`). Im **Batch-Modus**
(`NBATCH>1`) läuft eine HW-Schleife über mehrere A-Patches gegen dasselbe `W` und legt die
Ergebnisse in `R` ab – ein Start, ein Poll für eine ganze Filterspur.

Die Requantisierung ist exakt die TFLite-/gemmlowp-Kette
`MultiplyByQuantizedMultiplier`: `SaturatingRoundingDoublingHighMul(acc+bias, M0)` gefolgt
von `RoundingDivideByPOT(>>shift)`, plus Output-Zero-Point und Sättigung auf `[-128,127]`.
Sie ist gegen die Python-/numpy-Referenz **bit-genau** (87/87-Vektoren, Fuzz grün) – das
ist der Grund, warum ein echtes TFLite-Modell überhaupt ohne Abweichung durchlaufen kann.

## S16.3 – Der Weg vom TensorFlow-Modell aufs Board

Das ist die eigentliche Frage. Der Weg hat sechs Stationen; die Stationen 1–3 passieren am
PC (einmalig pro Modell), 4–6 auf dem Board.

```mermaid
flowchart TB
  T1["① TensorFlow/Keras<br/>Modell trainieren (float32)"]
  T2["② TFLite full-integer PTQ<br/>representative_dataset → model.tflite<br/>(INT8-Gewichte + scale/zero_point je Tensor)"]
  T3["③ Quant-Parameter extrahieren<br/>pro Schicht: M0,shift aus M=(S_in·S_w)/S_out;<br/>BIAS int32; OUT_ZP; Gewichte 4-gepackt"]
  T4["④ RISC-V-Orchestrierung schreiben<br/>im2col + Schleife über Ausgabezellen,<br/>npu_cell()/npu_run_batch() aus npu.h"]
  T5["⑤ Bauen<br/>riscv-none-elf-gcc -march=rv32im …<br/>→ Firmware (BRAM) oder Linux-Binary"]
  T6["⑥ Aufs Board<br/>bare-metal @0x0200E000 ODER<br/>Linux: mmap(/dev/mem)"]
  T1 --> T2 --> T3 --> T4 --> T5 --> T6
  T3 -. "heute: gen_cnn.py erzeugt dieselben<br/>Parameter aus synthetischen Gewichten" .-> T4
```

**① Trainieren.** Ganz normales Keras-Modell, float32. Für den NPU eignen sich die
Schichten, die auf ein INT8-Punktprodukt hinauslaufen: `Conv2D`, `DepthwiseConv2D`,
`Dense`. Pooling, ReLU und Argmax macht der Kern.

**② INT8-Quantisierung (TFLite).** Post-Training-Quantisierung mit vollem Integer-Pfad:

```python
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep_data          # ~100 echte Eingaben
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8
conv.inference_output_type = tf.int8
open("model.tflite","wb").write(conv.convert())
```

Danach trägt jeder Tensor `(scale S, zero_point Z)`. Das `representative_dataset` bestimmt
die Aktivierungs-Skalen – es muss echte, repräsentative Eingaben liefern, sonst sättigt das
Modell auf dem Board.

**③ Parameter extrahieren** – die Brücke zur NPU-Registerkarte. Pro Conv/FC-Schicht:

- realer Multiplikator `M = (S_in · S_w) / S_out`, zerlegt in `M0` (int32 in `[2^30,2^31)`)
  und `shift` – genau TFLites `QuantizeMultiplier`. `M0` → Register `M0 (0x20)`,
  `shift` → `RQSHIFT (0x2C)`.
- INT32-Bias der Schicht: `BIAS = round(bias_float / (S_in · S_w))` → `BIAS (0x24)`.
- Output-Zero-Point `Z_out` → `OUT_ZP (0x28)`.
- Gewichte als INT8, je vier zu einem Wort gepackt (Lane 0 = Bits [7:0]) fürs `W`-Pad.

> Genau diese Extraktion macht `gen_cnn.py`/`gen_mlp.py`/`gen_conv.py` heute schon – nur aus
> **synthetischen** Gewichten statt aus einem echten `.tflite`. Der Code-Pfad ab Station ④
> ist identisch; es wird lediglich die Quelle der Zahlen ausgetauscht. Das ist der Grund,
> warum die Co-Simulation den echten Modell-Durchlauf bereits bit-genau vorwegnimmt.

**④ Orchestrierung auf dem Kern.** Für jede Ausgabezelle ein `A`-Patch (bei Conv per
`im2col` aus der Feature-Map geschnitten) gegen die Filtergewichte `W`:

```c
#include "npu.h"
// eine Conv-Ausgabespur (ein Filter über alle Patches) im Batch:
npu_load_w(base, w_filter, len);                 // W einmal laden
npu_set_quant(base, m0, shift, bias, out_zp);    // Quant-Parameter der Schicht
npu_run_batch(base, patches, n_patches, len, out);  // ein Start, n Ergebnisse
// ReLU: entweder CFG-Bit (0x0C bit8) oder im Treiber gegen OUT_ZP klemmen
```

Das ist exakt das Muster aus `cnn_test.c` (Conv→ReLU→MaxPool→Conv→ReLU→FC→Argmax).

**⑤ Bauen.** Variabel×variabel-Multiplikation braucht `rv32im` (die `__mulsi3`-Lehre aus
Band 3): `riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding …`. Vergiss die
`gp`-Initialisierung im Startup nicht (sonst lesen `.sdata`-Arrays Müll – die teuer
gelernte Lektion des Projekts).

**⑥ Aufs Board.** Zwei Wege:

- **Bare-metal:** `NPU_BASE = 0x0200E000` direkt; Firmware ins BRAM (Konsolen-Deploy oder
  SD), wie jede andere Boot-Firmware.
- **Unter Linux:** die Peripherie per `mmap` sichtbar machen und `npu.h` mit dem gemappten
  Zeiger füttern:

```c
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

(Sauberer wäre ein kleines Kernel-Treibermodul mit `ioremap` – aber `/dev/mem` genügt zum
Hochbringen.)

## S16.4 – Was dabei bewiesen ist – und was nicht

Ehrlichkeit statt Hochglanz:

| Station | Status |
|---|---|
| NPU-HW im SoC (MAC, Requant, Batch) | simulativ verifiziert, Synthese 0 Fehler |
| Requant bit-genau gegen TFLite/numpy | ✅ 87/87 + Fuzz |
| End-zu-Ende-Co-Sim MLP/Conv/voll-CNN | ✅ bit-genau durch den echten Kern |
| `npu.h`-Treiber | korrekt-per-Konstruktion aus der Registerkarte |
| **Lauf auf echter Hardware** | ✅ auf echter Hardware gelaufen (NPU aus MicroPython unter Linux, bit-genau wie Co-Sim; Beispiele 05–08 via NPU Studio, siehe [T7.10](T7-npu-studio-ide.md) / [KT46.5](KT46-micropython-npu.md)) |
| **echtes trainiertes `.tflite` (Dense)** | ✅ echtes TensorFlow-`.tflite` bit-genau durch den Kern (5/5, `gen_tflm_real.py`, siehe S16.5) |
| **echtes trainiertes `.tflite` (CNN)** | ✅ echtes TensorFlow-CNN-`.tflite` (Conv/MaxPool/Conv/FC) bit-genau durch den Kern (5/5, `gen_tflm_cnn_real.py`, siehe S16.5) |

Die ganze Werkzeugkette **vom `.tflite` bis zum INT8-Ergebnis** ist damit lückenlos
nachgewiesen: in Simulation bit-genau, am Board bestätigt – **und** mit von echtem
TensorFlow/Keras exportierten `.tflite`-Modellen abgeschlossen, sowohl für ein **Dense**-Netz
als auch für ein ganzes **CNN** (S16.5). Es bleibt keine externe Zutat mehr offen.

## S16.5 – Die letzte Zutat: ein echtes TensorFlow-`.tflite`

Bis hierher lief die Quantisierung über eine eigene NumPy-PTQ-Kette (bit-genau gegen die
TFLite-Integer-Regeln). Der ehrliche Rest war: *ein tatsächlich von TensorFlow exportiertes
`.tflite` durch denselben NPU-Offload-Pfad schicken.* Genau das schließt dieser Abschnitt.

**TensorFlow installieren (nur CPU, isoliert).** TensorFlow hat eigene Python-Versions-Grenzen
und lässt sich nicht ins systemverwaltete Python drücken. Darum ein eigenes `venv` mit einer
unterstützten Python-Version (hier 3.13); `tensorflow-cpu` genügt – kein GPU-/CUDA-Ballast.
Zum *Erzeugen* eines `.tflite` braucht man das **volle** TensorFlow (Keras + `TFLiteConverter`);
`tflite-runtime`/`ai-edge-litert` (die neue „LiteRT") können Modelle nur ausführen.

```bash
python3.13 -m venv ~/tf-venv
~/tf-venv/bin/python -m pip install --upgrade pip
~/tf-venv/bin/python -m pip install tensorflow-cpu
~/tf-venv/bin/python -c "import tensorflow as tf; print(tf.__version__, hasattr(tf.lite,'TFLiteConverter'))"
```

**Der Weg vom `.tflite` zur bit-genauen Kern-Ausführung** (`gen_tflm_real.py`):

```mermaid
flowchart LR
  K["Keras-Netz<br/>16 → 8 ReLU → 4"] -->|"kurz trainieren"| T["TFLiteConverter<br/>Full-Integer INT8"]
  T -->|"model_real.tflite"| P["Parameter ziehen<br/>Gewichte · Skalen · Zero-Points"]
  P -->|"M = s_in·s_w/s_out → M0,shift"| H["tflm_data.h<br/>(gleiches Format)"]
  H -->|"npu_tflm.h → npu.h"| C["echter Pipeline-Kern<br/>+ NPU im Sim-SoC"]
  T -.->|"TFLite-Interpreter"| G["Gegenprobe<br/>bit-genau"]
  C --> G
```

`gen_tflm_real.py` trainiert ein winziges Keras-Netz, quantisiert es per
`TFLiteConverter` voll auf INT8, zieht aus dem `.tflite` die Gewichte, Bias, Skalen und
Zero-Points, rechnet pro Kanal den effektiven Multiplikator `M = s_in·s_w/s_out` in
`(M0, shift)` um (dieselbe `frexp`-Konvention wie gemmlowp) und schreibt **exakt** das
`tflm_data.h`-Format aus S16.3. Eine **Gegenprobe** stellt sicher, dass die eigene
Integer-Referenz Bit für Bit mit dem echten TFLite-Interpreter übereinstimmt – erst dann
geht es weiter.

Dann fährt `run_tflm_real_cosim.sh` dasselbe `.tflite` über `npu_fully_connected_int8()`
(`npu_tflm.h`) durch den **echten Pipeline-Kern** im Sim-SoC und prüft die gepackte Ausgabe
bit-genau:

```
== 4/4  Simulation ==
---- TFLite-Micro-Offload-Co-Sim: INT8-FC 16 -> 8 ReLU -> 4 auf Kern+NPU ----
  ok    con_last = 0x05351db7  (input_offset-Faltung + per-channel Requant bit-genau)
==> ALLE TESTS BESTANDEN
```

Und `run_tflm_real_fuzz.sh` wiederholt das mit mehreren frisch trainierten Modellen:

```
== Echte-.tflite-Fuzz: 5 TensorFlow-Modelle durch Kern+NPU ==
  seed  1  OK
  seed  2  OK
  seed  3  OK
  seed  4  OK
  seed  5  OK
==> ALLE 5 ECHTEN .tflite-MODELLE BESTANDEN
```

**Und nicht nur ein Dense-Netz: ein ganzes CNN.** `gen_tflm_cnn_real.py` trainiert mit
TensorFlow dasselbe winzige Faltungsnetz wie der Capstone aus
[T5](T5-npu-treiber-cosim.md) – `8×8×1 → Conv 2×2×4 +ReLU → MaxPool 2×2 → Conv 2×2×4 +ReLU → FC 16→4` –,
quantisiert es per `TFLiteConverter` voll auf INT8 und zieht aus dem `.tflite` die
**Per-Channel**-Parameter beider Faltungen und der FC-Schicht. Danach läuft das Netz Operator
für Operator über den NPU-Offload (`npu_conv_per_channel_int8()` + `npu_fully_connected_int8()`,
MaxPool/ReLU/Flatten/Argmax auf der CPU) durch den **echten Kern** – wieder mit einer
Gegenprobe gegen den TFLite-Interpreter über *alle* Schichten:

```
== 4/4  Simulation ==
---- P4b-Capstone: INT8-CNN ueber TFLM-Offload-Operatoren auf Kern+NPU ----
  ok    con_last = 0x155d5cf1  (Conv/ReLU/Pool/Conv/ReLU/FC/Argmax bit-genau)
==> ALLE TESTS BESTANDEN
```

```
== Echte-CNN-.tflite-Fuzz: 5 TensorFlow-CNNs durch Kern+NPU ==
  seed  1  OK
  seed  2  OK
  seed  3  OK
  seed  4  OK
  seed  5  OK
==> ALLE 5 ECHTEN CNN-.tflite-MODELLE BESTANDEN
```

(Der genaue `con_last`-Wert hängt vom – zufällig initialisierten – Training ab; entscheidend
ist, dass Kern-Ausgabe und TFLite-Interpreter Bit für Bit übereinstimmen, `run_tflm_cnn_real_cosim.sh`
bzw. `run_tflm_cnn_real_fuzz.sh`.)

Damit ist die Kette **lückenlos**: TensorFlow → `.tflite` → INT8-Parameter → NPU-Offload →
echter RISC-V-Kern, bit-genau gegen den TFLite-Interpreter. Der NPU ist ein bit-exakter
Ersatz für den MAC-lastigen Teil eines echten TFLite-Micro-Kernels – nicht nur in der
eigenen Rechnung, sondern gegen das Original-Framework.

### Auf dem Board nachschauen: die Monitor-Firmware

Damit man den NPU auf echter Hardware anfassen kann, gibt es eine winzige Monitor-Firmware
`npu_mon.c` (ein serieller Kommando-Interpreter) auf einem minimalen Board-Top
`soc_npu_board` (Kern + UART + CLINT/PLIC + NPU, Bitstream via `build_npu_mon.sh`). Über
die Konsole (115200 Baud) versteht sie zwei Kommandos:

- `npu?` – liest die NPU-Register aus und gibt sie als parsebare `[NPU] …`-Zeilen aus
  (STATUS, NCHUNK, CFG, ACC, RESULT, M0, BIAS, OUT_ZP, RQSHIFT, NBATCH);
- `npu!` – rechnet ein bekanntes Punktprodukt `A=[1,2,3,4]·W=[1,1,1,1]` und erwartet
  `acc=10, RESULT=10` – ein Ein-Zeilen-Beweis, dass der MMIO-Pfad zum DSP-MAC auf dem
  Silizium wirklich funktioniert.

Die IDE **NPU Studio** (`kern_mit_neuraler_CPU/npu_studio/`) schickt genau diese Kommandos
aus ihrem „NPU-Info"-Tab und spiegelt die `[NPU]`-Antworten live – so wird aus „der NPU
ist im Bitstream" ein sichtbares „der NPU rechnet".

## S16.6 – Zwei ehrliche Haken

**(a) Geschwindigkeit: der NPU ist nicht der Flaschenhals.** Ein Profiling-Zähler am
voll-CNN zeigt: die NPU-MMIO-Transaktionen sind nur ~12–20 % der Takte, das Pollen
vernachlässigbar – **~84 % der Zeit steckt in der CPU-Orchestrierung** (`im2col`, Patches
kopieren, Pooling, Argmax). Für kleine Schichten ist die Inferenz **orchestrierungs-gebunden**,
nicht rechengebunden. Ein DMA-Kanal würde kaum helfen; der echte nächste HW-Hebel wäre ein
**`im2col`-Adressgenerator**, der die Patches direkt aus der Feature-Map liest, statt dass
der Kern sie Wort für Wort umschichtet. (Genau deshalb ist [S15](S15-pipeline-kern-fmax.md)s
Forwarding – schnellere skalare Glue-Logik – überhaupt relevant für den NPU.)

**(b) Fläche: NPU und Forwarding-Kern passen nicht zusammen.** Der volle Linux-SoC *mit*
integriertem NPU **und** dem Forwarding-Pipeline-Kern aus S15 **platziert nicht** – der
GW2AR-18 ist dann bei **LUT4 93 %, RAM16SDP4 83 %**, und der dTLB-Verteilspeicher findet
keinen legalen Platz. Für einen Board-Build muss man sich entscheiden:

- **NPU + Interlock-Kern** (ohne Forwarding): mehr freie Fläche, höherer Spitzentakt – der
  naheliegende Weg, wenn der NPU aufs Board soll.
- **Forwarding-Kern ohne NPU:** maximaler skalarer Durchsatz, aber kein Beschleuniger.
- Oder den SoC verschlanken (HDMI/Ethernet/Coproc weglassen), bis beides passt.

> 🏁 **Lehre.** Der NPU zeigt, dass ein winziger DSP-MAC-Block eine quantisierte TFLite-
> Inferenz tragen kann – die Quantisierungs-Mathematik ist bit-genau, der Treiber steht.
> Aber „ein Modell aufs Board bringen" ist zu 80 % **Orchestrierung** und zu einem
> handfesten Teil **Flächen-Haushalt**, nicht MAC-Durchsatz. Das ehrliche Fazit: ein guter
> *Baustein*, dessen nächster Schritt nicht ein größerer Multiplizierer ist, sondern
> Adressgenerierung in Hardware – und eine bewusste Entscheidung, was neben ihm auf den
> Chip darf.
