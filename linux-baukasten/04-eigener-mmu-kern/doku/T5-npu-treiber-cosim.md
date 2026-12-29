# T5 – Der Treiber und die Co-Simulation

Die NPU-Hardware aus [T4](T4-npu-hardware.md) kann ein Punktprodukt rechnen und
requantisieren – aber jemand muss sie **füttern**: Scratchpads füllen, Register setzen,
starten, pollen, Ergebnis holen. Das ist der Treiber. Und bevor wir irgendetwas aufs Board
bringen, beweisen wir mit **Co-Simulation**, dass die Kette *C-Treiber → echter RISC-V-Kern →
NPU-Hardware* bit-genau dasselbe liefert wie TensorFlow Lite. Dieses Kapitel zeigt beides.

## T5.1 – Der Treiber `npu.h`

`npu.h` ist ein portabler C-Treiber. Dieselbe Datei funktioniert **bare-metal** (Basis =
`0x0200E000` direkt) und **unter Linux** (Basis = ein per `mmap(/dev/mem)` gemappter Zeiger).
Die Register-Offsets sind Byte-Adressen (= Wortadresse aus [T4](T4-npu-hardware.md) × 4):

```c
#define NPU_BASE      0x0200E000u
#define NPU_CTRL      0x00u   // W: bit0 = start
#define NPU_STATUS    0x04u   // R: bit0 busy, bit1 done
#define NPU_NCHUNK    0x08u   // RW: Vektorlänge = NCHUNK*4
#define NPU_IRQACK    0x18u   // W: löscht done/irq
#define NPU_RESULT_RQ 0x1Cu   // R: INT8 aus TFLite-Requant
#define NPU_M0   0x20u  #define NPU_BIAS 0x24u
#define NPU_OUT_ZP 0x28u  #define NPU_RQSHIFT 0x2Cu
#define NPU_A    0x100u  #define NPU_W 0x200u  #define NPU_R 0x300u
```

### Vier INT8 in ein Wort packen

Jedes Scratchpad-Wort hält 4 INT8 (die 4 MAC-Spuren). Das Packen – **little-endian**, Lane 0
in den untersten 8 Bit – muss exakt zur Hardware passen:

```c
static inline uint32_t npu_pack4(const int8_t *p) {
    return ((uint32_t)(uint8_t)p[0])       | ((uint32_t)(uint8_t)p[1] << 8)
         | ((uint32_t)(uint8_t)p[2] << 16) | ((uint32_t)(uint8_t)p[3] << 24);
}
```

### Eine komplette Zelle: `npu_cell`

Das ist die zentrale Funktion – ein Punktprodukt plus volle TFLite-Requantisierung, genau
die Mathematik aus [T2](T2-tflite-int8-quantisierung.md):

```c
static inline int8_t npu_cell(uintptr_t base, const int8_t *a, const int8_t *w,
                              int len, int32_t m0, int shift, int32_t bias, int out_zp) {
    int nch = len >> 2;
    for (int c = 0; c < nch; c++) {                       // Scratchpads füllen
        *npu_reg(base, NPU_A + c*4) = npu_pack4(a + c*4);
        *npu_reg(base, NPU_W + c*4) = npu_pack4(w + c*4);
    }
    *npu_reg(base, NPU_NCHUNK)  = nch;                    // Vektorlänge
    *npu_reg(base, NPU_M0)      = m0;    *npu_reg(base, NPU_BIAS)    = bias;
    *npu_reg(base, NPU_OUT_ZP)  = out_zp;*npu_reg(base, NPU_RQSHIFT) = shift;
    *npu_reg(base, NPU_CTRL)    = 1u;                     // start
    while (!(*npu_reg(base, NPU_STATUS) & 0x2u)) { }      // auf done pollen
    int8_t q = (int8_t)(*npu_reg(base, NPU_RESULT_RQ) & 0xFF);
    *npu_reg(base, NPU_IRQACK) = 1u;                      // quittieren
    return q;
}
```

Die `m0`/`shift`/`bias`/`out_zp` sind genau die Requant-Parameter, die TFLite in
[T2](T2-tflite-int8-quantisierung.md) ausgerechnet hat.

### Der „fast path": Konstantes nur einmal schreiben

In einer Faltungsschicht sind pro Ausgabekanal **Gewichte und Quant-Parameter konstant** –
nur der `im2col`-Patch `a` wechselt je Ausgabepixel. Darum trennt der Treiber das Laden:

```c
npu_load_w(base, w, len);                  // 1× pro Kanal: Gewichte + NCHUNK
npu_set_quant(base, m0, shift, bias, zp);  // 1× pro Kanal: Requant-Parameter
for (each output pixel)
    out[p] = npu_run_a(base, patch[p], len); // je Pixel nur: A + start + poll + Ergebnis
```

Das halbiert die MMIO-Transaktionen pro Zelle – und ist **bit-identisch** zu wiederholtem
`npu_cell`, weil die NPU-Register ihren Wert zwischen zwei `start` behalten.

## T5.2 – Eine ganze Schicht orchestrieren

Die NPU rechnet *eine Zelle*. Eine **Schicht** baut die CPU daraus zusammen.

**Fully-Connected** (`M` Ausgänge, Vektorlänge `N`): ein `npu_cell` je Ausgangsneuron.

```c
for (int o = 0; o < M; o++)
    y[o] = npu_cell(base, x, W + o*N, N, m0[o], shift[o], bias[o], out_zp);
```

**Faltung** über `im2col`: Jeder Ausgabepixel entsteht aus einem Punktprodukt zwischen dem
Filter und einem herausgeschnittenen Bildfenster. Die CPU schneidet das Fenster (`im2col`),
die NPU rechnet das Punktprodukt:

```mermaid
flowchart LR
  IMG["Eingabe-Feature-Map"] -->|im2col: Fenster schneiden| PATCH["Patch-Vektor a"]
  W["Filtergewichte w"] --> CELL
  PATCH --> CELL["npu_cell / npu_run_a"]
  CELL --> OUT["ein Ausgabepixel (INT8)"]
  OUT -.je Pixel wiederholen.-> IMG
```

Genau diese Orchestrierung – FC, Conv, ReLU, MaxPool, Argmax – setzen die Co-Sim-Programme
`mlp_test.c`, `conv_test.c` und `cnn_test.c` zusammen zu einem ganzen Netz (siehe
[KT1](KT1-code-npu-material.md)).

## T5.3 – Co-Simulation: den ganzen Stapel beweisen

Ein Treiber, der „in der Theorie" stimmt, reicht nicht. **Co-Simulation** schießt dieselben
Zahlen durch zwei Welten und verlangt exakte Gleichheit:

```mermaid
flowchart TB
  GEN["① gen_*.py<br/>festes INT8-Netz + Quant-Parameter<br/>→ numpy-Referenzausgabe + *_data.h"]
  CC["② riscv-none-elf-gcc<br/>crt0.S + *_test.c (nutzt npu.h)<br/>→ firmware.hex"]
  SIM["③ iverilog<br/>echter Pipeline-Kern + L1 + CLINT/PLIC + NPU<br/>(soc_pipe_top + npu_*.v)"]
  RUN["④ vvp: Firmware läuft im Sim-SoC<br/>CPU orchestriert, NPU rechnet"]
  CMP{"Ausgabe == numpy-Referenz?"}
  GEN --> CC --> SIM --> RUN --> CMP
  CMP -->|ja| OK["✅ bit-genau"]
  CMP -->|nein| FAIL["❌ Fehler lokalisieren"]
```

Das ist kein Hardware-Stub: Es läuft der **echte** RISC-V-Kern aus
[T3](T3-prozessor-architektur.md), der die **echte** `npu.h` ausführt und die **echte**
NPU-Logik aus [T4](T4-npu-hardware.md) ansteuert. Der Verilog-Build zeigt es (gekürzt):

```bash
# C fürs Board-ISA bauen
riscv-none-elf-gcc -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 crt0.S mlp_test.c -o mlp_test.elf
objcopy -O binary mlp_test.elf mlp_test.bin && bin2hex.py mlp_test.bin mlp_test.hex

# Sim-SoC aus echten Quellen + NPU
iverilog -g2012 -o cosim.vvp \
    soc_pipe_top.v rv32ima_mmu_pipe.v soc_pipe_busadapter.v sdram_stub.v \
    clint.v plic.v l1cache.v \
    npu_mac.v npu_requant.v npu_mmio.v npu_soc.v tb_soc_mlp.v
vvp cosim.vvp     # druckt PASS, wenn Ausgabe == numpy
```

## T5.4 – Fuzzing: nicht ein Netz, sondern hunderte

Ein einzelnes bestandenes Netz könnte Glück sein. Die `run_*_fuzz.sh`-Skripte würfeln immer
neue Zufallsnetze (zufällige Gewichte, Eingaben, Quant-Parameter), erzeugen jeweils die
numpy-Referenz und jagen alles durch die Co-Simulation. Verifizierte Ergebnisse:

| Netz | Co-Sim-Programm | Fuzz-Läufe |
|---|---|---|
| 2-Schicht-MLP (8→4 ReLU→2) | `mlp_test.c` | **60/60** grün |
| Multichannel-2D-Conv (im2col) | `conv_test.c` | **20/20** grün |
| Ganzes CNN (Conv→ReLU→Pool→Conv→ReLU→FC→Argmax) | `cnn_test.c` | **8/8** grün |

Jeder einzelne Lauf verlangt **bit-genaue** Gleichheit zur numpy/TFLite-Referenz – über die
ganze Kette, nicht nur im Requant-Baustein. Das ist die eigentliche Zusage dieses Bandes,
eingelöst in Simulation.

## T5.5 – Was die Profilierung lehrt (und was nicht)

Mit funktionierender Co-Simulation lässt sich **messen**, wohin die Zeit geht. Das Ergebnis
war die wichtigste architektonische Einsicht des Projekts:

```mermaid
pie showData
  title Zeitanteil im kleinen CNN
  "CPU: im2col + Orchestrierung" : 84
  "NPU-MMIO (644 Transaktionen)" : 12
  "Polling" : 4
```

- **Nur ~12 %** der Zeit steckt im NPU-MMIO, das Pollen ist vernachlässigbar.
- **~84 %** geht in CPU-seitiges `im2col` und Orchestrierung.
- Der **fast path** aus T5.1 (konstante Register hochziehen) brachte **−19 %** – ein echter,
  kostenloser Gewinn.
- Der HW-**Batch-Modus** brachte gemessen **~0 %** – weil nicht das MMIO der Flaschenhals ist.

**Schlussfolgerung, ehrlich:** Für kleine Schichten ist die Architektur
*orchestrierungs-gebunden*, nicht rechen-gebunden. Ein DMA-Controller lohnt **nicht**; der
echte Hebel wäre eine Hardware-Adressgenerierung fürs `im2col`. Diese Erkenntnis ist mehr
wert als ein weiterer DSP – sie sagt, *wo* der nächste Baustein hingehört.

## T5.6 – Eine ganze Schicht in C (vollständig)

Damit die Orchestrierung nicht abstrakt bleibt – eine komplette Fully-Connected-Schicht,
genau wie sie in `mlp_test.c` steht:

```c
#include "npu.h"

// FC-Schicht: M Ausgänge, je ein Punktprodukt über N Eingänge.
// W[o*N .. o*N+N-1] = Gewichte von Ausgang o;  m0[]/shift[]/bias[] je Ausgang.
void fc_layer(uintptr_t base, const int8_t *x, int N,
              const int8_t *W, const int32_t *m0, const int8_t *shift,
              const int32_t *bias, int out_zp, int M, int8_t *y) {
    for (int o = 0; o < M; o++)
        y[o] = npu_cell(base, x, W + o*N, N,
                        m0[o], shift[o], bias[o], out_zp);
}

// Argmax über die Logits (die CPU-Arbeit nach der letzten Schicht):
int argmax(const int8_t *y, int M) {
    int best = 0;
    for (int i = 1; i < M; i++) if (y[i] > y[best]) best = i;
    return best;
}
```

Und eine Faltungsschicht mit `im2col` (gekürzt, der Kern von `conv_test.c`):

```c
void conv_layer(uintptr_t base, const int8_t *in, int H, int W, int Cin,
                const int8_t *filt, int K, int Cout, /* quant-params... */ int8_t *out) {
    int Ho = (H-K)+1, Wo = (W-K)+1;          // valid, stride 1
    int len = K*K*Cin;
    int8_t patch[256];
    for (int c = 0; c < Cout; c++) {
        npu_load_w(base, filt + c*len, len);          // Filter c einmal laden
        npu_set_quant(base, m0[c], shift[c], bias[c], out_zp);
        for (int oy = 0; oy < Ho; oy++)
          for (int ox = 0; ox < Wo; ox++) {
            im2col(in, H, W, Cin, oy, ox, K, patch);  // Fenster → patch (CPU)
            out[(c*Ho+oy)*Wo+ox] = npu_run_a(base, patch, len); // NPU
          }
    }
}
```

Man sieht die Arbeitsteilung in Reinform: `im2col` (CPU) schneidet, `npu_run_a` (NPU) rechnet.
Die `for`-Schleifen sind die ~84 % aus T5.5 – und zugleich der Ort, wo ein
Hardware-`im2col`-Generator ([KT10](KT10-ausblick-echte-npus.md)) ansetzen würde.

## T5.7 – Die drei Verifikationsebenen im Überblick

Das Projekt prüft auf drei Stufen, von schnell+eng bis langsam+breit:

```mermaid
flowchart TB
  U["① Unit-Benches (iverilog)<br/>je Modul, Sekunden<br/>tb_npu_mac/requant/mmio/soc"]
  C["② End-zu-End-Co-Sim<br/>echter Kern + NPU, ein Netz<br/>gegen numpy, Sekunden"]
  F["③ Fuzzing<br/>hunderte Zufallsnetze<br/>Minuten"]
  U --> C --> F
```

Jede Ebene fängt andere Fehler: Unit-Benches die Logikfehler im Modul, die Co-Sim die
Nahtstellen-Fehler (Treiber, Offsets, Byte-Order), das Fuzzing die seltenen Randfälle
(Überlauf, extreme Quant-Parameter). Erst wenn alle drei grün sind, gilt eine Änderung als
sicher. Diese Staffelung ist Standard in echten Chip-Projekten – hier im Kleinen.

## T5.8 – Bare-metal und Linux aus einer Treiberdatei

Ein Detail, das `npu.h` elegant macht: **dieselbe** Datei bedient beide Welten. Der einzige
Unterschied ist, woher die Basisadresse kommt:

```c
// bare-metal: feste MMIO-Adresse
uintptr_t base = 0x0200E000u;

// Linux: Peripherie per mmap sichtbar machen
int fd = open("/dev/mem", O_RDWR | O_SYNC);
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
// danach identisch:
int8_t q = npu_cell(base, a, w, len, m0, shift, bias, out_zp);
```

Weil der Treiber nur mit `base`-relativen Zugriffen arbeitet (`npu_reg(base, off)`), ist er
vom Adressierungsweg unabhängig. Die Co-Simulation testet den bare-metal-Pfad; der Linux-Pfad
(`/dev/mem`) ist derselbe Code mit anderem `base`.

> 🦣 **Die Lehre dieses Kapitels.** Ein Beschleuniger ist nur so gut wie sein Treiber und so
> glaubwürdig wie sein Test. `npu.h` füttert die NPU minimal und bit-identisch; die
> Co-Simulation beweist mit echtem Kern, echtem Treiber und echter Hardware-Logik die
> Gleichheit zu TensorFlow Lite – hundertfach per Fuzzing. Und die Profilierung sagt
> schonungslos, dass der nächste Fortschritt nicht vom Rechenwerk kommt, sondern vom
> Datentransport.
