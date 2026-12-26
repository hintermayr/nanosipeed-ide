# T6 – Schritt für Schritt: das Modell aufs Board

Alle Bausteine liegen bereit: ein trainiertes Modell ([T1](T1-modell-erstellen.md)),
INT8-Quantisierung ([T2](T2-tflite-int8-quantisierung.md)), der Prozessor
([T3](T3-prozessor-architektur.md)), die NPU-Hardware ([T4](T4-npu-hardware.md)) und der
Treiber ([T5](T5-npu-treiber-cosim.md)). Jetzt setzen wir sie zu **dem** Arbeitsablauf
zusammen, der aus einem Keras-Modell eine leuchtende Ziffernerkennung auf dem Tang Nano 20K
macht – einmal bequem mit der IDE aus [T7](T7-npu-studio-ide.md), einmal „zu Fuß"
bare-metal, damit klar ist, was die IDE eigentlich tut.

## T6.1 – Die sechs Stationen auf einen Blick

```mermaid
flowchart TB
  S1["① Trainieren (PC)<br/>Keras float32 → mnist_cnn.keras"]
  S2["② Quantisieren (PC)<br/>TFLite full-integer → model_int8.tflite"]
  S3["③ Parameter ziehen (PC)<br/>pro Schicht M0/shift/bias/zp + gepackte Gewichte → *_data.h"]
  S4["④ Orchestrierung (PC)<br/>C mit npu.h: im2col + Schichtschleife"]
  S5["⑤ Bauen (PC)<br/>riscv-none-elf-gcc → firmware.hex / .fs-Bitstream"]
  S6["⑥ Aufs Board<br/>flashen + Konsole + npu-Monitor"]
  S1 --> S2 --> S3 --> S4 --> S5 --> S6
```

Stationen ①–⑤ passieren am PC (einmal pro Modell), ⑥ am Board. Wir gehen jede durch.

## T6.2 – ① Trainieren

Nichts Neues – genau das Modell aus [T1](T1-modell-erstellen.md):

```python
model = build_mnist_cnn()           # Conv(4)→Conv(8)→Flatten→Dense(10)
model.fit(x_train, y_train, epochs=5, validation_data=(x_test, y_test))
model.save("mnist_cnn.keras")
```

In der IDE ist das der Knopf **„Modell trainieren"** im Tab *Modell*.

## T6.3 – ② Quantisieren

Die Post-Training-Quantisierung aus [T2](T2-tflite-int8-quantisierung.md):

```python
conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = rep_data            # ~100–200 echte Bilder
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8
conv.inference_output_type = tf.int8
open("mnist_cnn_int8.tflite", "wb").write(conv.convert())
```

**Falle:** Das `representative_dataset` muss *echte* Bilder liefern. Füttert man Rauschen,
schätzt TFLite die Aktivierungs-Skalen falsch, und das Modell sättigt auf dem Board. In der
IDE erledigt das der Knopf **„→ INT8 quantisieren"**.

## T6.4 – ③ Quant-Parameter extrahieren (die Brücke zur Hardware)

Jetzt übersetzen wir das `.tflite` in das, was die NPU-Register erwarten. Pro Conv-/FC-Schicht:

| Aus dem `.tflite` | Rechnung | NPU-Register |
|---|---|---|
| `S_in, S_w, S_out` | `M = (S_in·S_w)/S_out` → `quantize_multiplier(M)` | `M0 (0x20)`, `RQSHIFT (0x2C)` |
| `bias_float` | `BIAS = round(bias_float/(S_in·S_w))` | `BIAS (0x24)` |
| `Z_out` | direkt | `OUT_ZP (0x28)` |
| Gewichte INT8 | je 4 Lanes little-endian packen | `W`-Scratchpad `(0x200)` |

Das macht `quantize.py` aus [T7](T7-npu-studio-ide.md) und schreibt einen C-Header:

```c
// mnist_data.h  (generiert)
static const int8_t  L0_w[] = { ... };      // Conv0-Gewichte, 4-gepackt
static const int32_t L0_bias[] = { ... };
static const int32_t L0_m0[]   = { ... };   // je Ausgabekanal
static const int8_t  L0_shift[]= { ... };
static const int32_t OUT_ZP = -12;
// ... L1, L2 ...
```

> 🔎 Genau diese Extraktion nimmt die Co-Simulation aus [T5](T5-npu-treiber-cosim.md) bereits
> vorweg – nur aus synthetischen statt echten Gewichten. Der Code-Pfad ab ④ ist **identisch**;
> es wird nur die Quelle der Zahlen getauscht. Darum ist der Weg schon bit-genau bewiesen,
> bevor je ein echtes `.tflite` eingespielt wurde.

## T6.5 – ④ Orchestrierung schreiben

Die CPU baut aus NPU-Zellen die ganze Inferenz. Für MNIST: Conv→ReLU→Conv→ReLU→Flatten→FC→Argmax.
Mit den `fast-path`-Funktionen aus [T5](T5-npu-treiber-cosim.md):

```c
#include "npu.h"
#include "mnist_data.h"

// eine Conv-Ausgabespur (ein Filter über alle im2col-Patches):
npu_load_w(base, L0_w + k*LEN, LEN);                 // Filter k einmal laden
npu_set_quant(base, L0_m0[k], L0_shift[k], L0_bias[k], OUT_ZP);
for (int p = 0; p < N_PATCHES; p++) {
    im2col(feature_map, p, patch);                   // Fenster schneiden (CPU)
    out[k][p] = npu_run_a(base, patch, LEN);         // Punktprodukt + Requant (NPU)
}
// danach: ReLU (CFG-Bit oder gegen OUT_ZP klemmen), MaxPool, nächste Conv, FC, Argmax
```

Das ist exakt das Muster aus `cnn_test.c` ([KT1](KT1-code-npu-material.md)). In der IDE
liefert der Tab *Modell* ein fertiges Orchestrierungs-Gerüst mit; von Hand schreibt man es
einmal pro Netztopologie.

## T6.6 – ⑤ Bauen

Variable×variable-Multiplikation braucht `rv32im` (die `__mulsi3`-Lehre aus Band 3):

```bash
riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 -I. crt0.S mnist_infer.c -o infer.elf
riscv-none-elf-objcopy -O binary infer.elf infer.bin
python3 bin2hex.py infer.bin firmware.hex
```

> ⚠️ **Die teuerste gelernte Lektion:** Im Startup (`crt0.S`) **`gp` initialisieren**, sonst
> lesen `.sdata`-Arrays Müll. Genau dieser Bug hat einmal die halbe CNN-Co-Sim verfälscht.

Der Bitstream entsteht wie in [T3](T3-prozessor-architektur.md) beschrieben; für das
Monitor-Board liefert `build_npu_mon.sh` alles in einem (Firmware ins BRAM, dann
yosys→nextpnr→gowin_pack → `soc_npu_board.fs`).

## T6.7 – ⑥ Aufs Board: zwei Wege

### Weg A – bare-metal (das Monitor-Board)

Firmware läuft direkt, `NPU_BASE = 0x0200E000`. Flashen mit openFPGALoader:

```bash
openFPGALoader -b tangnano20k soc_npu_board.fs        # flüchtig (SRAM)
openFPGALoader -b tangnano20k -f soc_npu_board.fs     # dauerhaft (SPI-Flash)
```

### Weg B – unter Linux (`/dev/mem`)

Läuft Linux auf dem SoC, macht man die NPU per `mmap` sichtbar:

```c
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

(Sauberer wäre ein Kernel-Modul mit `ioremap`; `/dev/mem` genügt zum Hochbringen.) Für große
Modelle lädt man `IMAGE`/`BOARD.DTB` über den seriellen SD-Writer direkt auf die Karte im
Board (siehe Band 3) – kein Kartenwechsel nötig.

## T6.8 – Auf dem Silizium nachschauen: der NPU-Monitor

Damit man die NPU auf echter Hardware **anfassen** kann, gibt es die Monitor-Firmware
`npu_mon.c` – einen seriellen Kommando-Interpreter (115200 Baud) auf dem minimalen Board-Top
`soc_npu_board`:

```
npu?            # liest alle NPU-Register, gibt sie als [NPU] …-Zeilen aus
npu!            # Selbsttest: A=[1,2,3,4]·W=[1,1,1,1], erwartet acc=10, RESULT=10
help            # Kommandoliste
```

`npu!` ist der **Ein-Zeilen-Beweis**, dass der MMIO-Pfad zum DSP-MAC auf dem Silizium
wirklich rechnet:

```
> npu!
[NPU] start A=[1,2,3,4] W=[1,1,1,1] NCHUNK=1
[NPU] STATUS=0x2 (done)
[NPU] ACC=10  RESULT=10   -> PASS
```

Die IDE **NPU Studio** ([T7](T7-npu-studio-ide.md)) schickt genau diese Kommandos aus ihrem
Tab *NPU-Info* und spiegelt die `[NPU]`-Antworten live – aus „die NPU ist im Bitstream" wird
ein sichtbares „die NPU rechnet".

## T6.9 – Was bewiesen ist – und was noch aussteht

Ehrlichkeit statt Hochglanz:

| Station | Status |
|---|---|
| NPU-HW im SoC (MAC, Requant, Batch) | simulativ verifiziert, Synthese 0 Fehler |
| Requant bit-genau gegen TFLite/numpy | ✅ 87/87 + Fuzz |
| End-zu-Ende-Co-Sim MLP/Conv/voll-CNN | ✅ bit-genau durch den echten Kern |
| `npu.h`-Treiber | korrekt-per-Konstruktion aus der Registerkarte |
| Monitor-Board `soc_npu_board` | ✅ synthetisiert, passt (~48 % LUT), ~35,7 MHz |
| **echtes trainiertes `.tflite`** | ✅ Dense-Netz ([S16.5](S16-npu-tflite-board.md), `gen_tflm_real.py`, 5/5) **und** ganzes CNN (Conv/MaxPool/Conv/FC, `gen_tflm_cnn_real.py`, 5/5) bit-genau durch den Kern |
| **Lauf auf echter Hardware** | ✅ auf dem Tang Nano gelaufen – NPU aus MicroPython, bit-genau wie die Co-Sim |

Die ganze Werkzeugkette **vom `.tflite` bis zum INT8-Ergebnis** ist also in Simulation
bit-genau nachgewiesen – **und auf echter Hardware bestätigt**: MicroPython spricht die NPU
sowohl bare-metal als auch unter dem eigenen Linux-Kern (via `/dev/mem`) an, die Ergebnisse
stimmen mit der Simulation überein (siehe [T7.10](T7-npu-studio-ide.md)). Seit
[S16.5](S16-npu-tflite-board.md) ist auch die letzte externe Zutat eingelöst: sowohl ein mit
TensorFlow trainiertes, voll INT8-quantisiertes Dense-`.tflite` (`gen_tflm_real.py`, 5/5) als
auch ein ganzes TF-**CNN**-`.tflite` (Conv/MaxPool/Conv/FC, `gen_tflm_cnn_real.py`, 5/5) laufen
bit-genau durch den Kern. Der `npu!`-Monitor
war dabei der kleinste erste Schritt, der aus Simulation Silizium machte.

## T6.10 – Firmware/Kernel über Seriell → SD aufspielen

Ein großes Modell oder ein Linux-Kernel passt nicht ins BRAM – es kommt auf die SD-Karte. Statt
die Karte ständig aus dem Board zu nehmen, schiebt ein serieller Writer die Dateien **im
laufenden Board** auf die Karte:

```bash
# Board-seitig läuft sdwrite.fs (ein kleiner SD-Schreib-Dienst über UART)
python3 sdput.py IMAGE   /pfad/zum/kernel     # Kernel-Image schreiben
python3 sdput.py BOARD.DTB /pfad/zum/board.dtb  # Device-Tree schreiben
```

Wichtig (eine teuer gelernte Lektion): Die Konsolen-Baudrate ist `sysclk/27`, und für hohe
Raten (z. B. 1,25 MBaud) braucht es `pyserial` statt einfacher Terminal-Tricks. Der
`timebase` im Device-Tree muss **exakt** der CPU-Taktfrequenz entsprechen, sonst geht die
Zeitrechnung des Kernels schief.

## T6.11 – Fehlersuche auf dem Board

Was tun, wenn auf dem Board nichts/Unsinn passiert? Eine Checkliste, von „gar nichts" zu
„fast richtig":

| Symptom | wahrscheinliche Ursache | Prüfung |
|---|---|---|
| Konsole stumm | falsche Baudrate | 115200 beim Monitor-Board (27 MHz) |
| `npu!` → FEHLER | NPU nicht im Bitstream | richtigen `.fs` geflasht? (`soc_npu_board`) |
| Ergebnis völlig falsch | `gp` nicht gesetzt | [KT14](KT14-crt0-linker-baremetal.md) |
| Ergebnis fast richtig | Vorverarbeitung ≠ Training | `/255`, Zero-Point, Form prüfen |
| sporadisch falsch | `done`-Bit zu früh gelesen | Poll-Schleife prüfen |
| Modell sättigt | schlechtes `rep_dataset` | [T2.14](T2-tflite-int8-quantisierung.md) |

Der erste Schritt auf unbekannter Hardware ist **immer** `npu!` (T6.8): Rechnet der MMIO-Pfad
zum DSP überhaupt? Erst wenn `acc=10` zurückkommt, lohnt die Fehlersuche im Modell.

## T6.12 – SRAM- vs. Flash-Deploy

`openFPGALoader` kennt zwei Ziele:

- **SRAM** (`openFPGALoader -b tangnano20k x.fs`): lädt den Bitstream flüchtig – beim nächsten
  Strom-aus ist er weg. Ideal zum Entwickeln (schnell, kein Flash-Verschleiß).
- **Flash** (`-f`): schreibt ins SPI-Flash – das Board startet auch nach dem Aus-/Einschalten
  mit diesem Design. Für die „fertige" Installation.

Für die NPU-Demo entwickelt man im SRAM (schnelle Runden mit `npu_mon`) und brennt erst das
finale Design ins Flash.

> 🦣 **Die Lehre dieses Kapitels.** „Ein Modell aufs Board bringen" ist eine Kette aus sechs
> nüchternen Stationen – trainieren, quantisieren, Parameter ziehen, orchestrieren, bauen,
> flashen. Keine davon ist Magie, jede ist nachvollziehbar, und der heikelste Teil ist nicht
> die NPU, sondern die saubere Übersetzung der Quant-Parameter und das ehrliche Buchführen
> darüber, was bewiesen ist und was noch auf das Board wartet.
