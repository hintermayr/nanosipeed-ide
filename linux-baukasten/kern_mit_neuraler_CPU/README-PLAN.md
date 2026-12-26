# Linux-RISC-V + neuraler Kern (INT8-NPU) für TensorFlow-Lite-Inferenz

Ziel: Der bestehende Linux-fähige RISC-V-SoC (Tang Nano 20K, GW2AR-LV18) bekommt
einen **zweiten „Kern": eine neuronale Recheneinheit (NPU)**, die der Linux-Prozessor
ansteuert, um **quantisierte TensorFlow-Lite-Modelle** (INT8) zu beschleunigen —
z. B. Bildklassifikation (winziges CNN, MNIST-Klasse) oder Keyword-Spotting
(DS-CNN auf Audio-MFCC-Merkmalen).

## 0. Die ehrliche Machbarkeit zuerst

Ein *vollwertiger* neuronaler Prozessor als eigene CPU passt neben Linux **nicht**
auf den GW2AR-18. Was passt und genau richtig ist: eine **MMIO-angebundene
INT8-MAC-Beschleunigereinheit**, die die rechenintensiven Inneren von Conv- und
Fully-Connected-Schichten auf den FPGA-DSP-Blöcken ausführt. Linux orchestriert das
Modell Schicht für Schicht; die NPU erledigt die Multiply-Accumulate-Lawine.

**Warum INT8 / TFLite der Schlüssel ist:** Ein nach *Post-Training-Quantization* in
INT8 konvertiertes TFLite-Modell rechnet ausschließlich mit 8-Bit-Ganzzahlen und
32-Bit-Akkumulatoren — **exakt** das, was die Hardware billig kann (ein
DSP-18×18-Multiplizierer schluckt ein INT8×INT8-Produkt mühelos). Float würde die
DSPs sprengen. INT8 ist der Grund, warum „das Modell zum neuronalen Kern passt".

## 1. Ressourcen-Budget (GW2AR-LV18, Tang Nano 20K)

| Ressource | gesamt | schon durch Linux-SoC belegt | für die NPU gedacht |
|---|---|---|---|
| DSP (18×18-MAC) | 48 | wenige (CPU-`MUL`) | **~16–32 INT8-MAC-Spuren** |
| Block-RAM (BSRAM) | ~103 KB | Konsole/Cache/Coproc | Gewicht-/Aktivierungs-Scratchpad |
| LUT4 | ~20.700 | ~30–40 % | Steuerwerk + Requantisierung |
| SDRAM | 8 MB @ 36 MHz | Linux-RAM | Modellgewichte + Tensoren (geteilt) |

Die DSPs sind das eigentliche Kapital. Mit 16 INT8-MAC-Spuren bei ~45 MHz sind das
~720 MOP/s — für Keyword-Spotting und kleine Bildnetze real nutzbar.

## 2. Systemarchitektur

```
            ┌─────────────────────────────────────────────┐
            │                SDRAM (8 MB, 36 MHz)           │
            │   Linux-RAM  │ Modellgewichte │ Tensorpuffer  │
            └──────┬───────────────┬────────────────┬───────┘
                   │ (via L1/Cache) │                │
          ┌────────┴────────┐      │        ┌────────┴────────┐
          │ RISC-V (Linux)  │─MMIO─┼───────▶│   NPU (INT8)    │
          │ rv32ima+MMU     │◀─IRQ─┘        │ MAC-Array+Requant│
          └─────────────────┘               └─────────────────┘
```

- Die **NPU ist ein MMIO-Modul** im Peripheriebereich des bestehenden SoC (ab
  `0x0200A000`, wie die anderen Zusatz-Peripherien in `soc_sdlinux_top`).
- Linux schreibt Kommando + Zeiger (Gewichte, Eingang, Ausgang, Längen,
  Requantisierungs-Shift) in NPU-Register, startet, wartet per IRQ auf `done`.
- Die NPU liest Gewichte/Aktivierungen (zunächst aus einem BSRAM-Scratchpad, später
  per DMA aus SDRAM), akkumuliert in INT32, requantisiert (Shift + Sättigung) und
  schreibt INT8 zurück — die TFLite-Rechenregel für Conv/FC.

## 3. NPU-Mikroarchitektur (Phase für Phase)

1. **`npu_mac.v` – das Herzstück (DIESE Phase):** paralleles INT8-MAC-Rechenwerk.
   `LANES` signed-INT8-Produkte pro Takt, Addierbaum, INT32-Akkumulator; am Ende
   Requantisierung (arithmetischer Rechts-Shift), optional ReLU, Sättigung auf INT8.
   Das ist exakt das Dot-Produkt hinter jeder Conv-/FC-Ausgabe.
2. **`npu_mmio.v`:** Registerfile + Ablaufsteuerung (Scratchpad-Adressen, Längen,
   start/done, IRQ), füttert `npu_mac` aus BSRAM-Puffern.
3. **SoC-Integration:** NPU als neues MMIO-Modul einhängen (wie `ws2812_mmio` &
   Co.), ohne den verifizierten CPU-Kern anzufassen.
4. **DMA aus SDRAM:** Gewichts-/Tensor-Streaming direkt aus dem geteilten SDRAM.

## 4. Software-Stack

1. Modell in TensorFlow trainieren → **TFLite-Konvertierung mit INT8-PTQ**
   (`converter.optimizations=[DEFAULT]`, repräsentativer Datensatz → voll-INT8).
2. Auf dem FPGA-Linux: **TFLite-Micro-Interpreter** (C++, schlank) fährt den Graph.
3. **Custom-Kernel / Delegate:** `CONV_2D`, `DEPTHWISE_CONV_2D`, `FULLY_CONNECTED`
   (INT8) rufen einen NPU-Treiber (`/dev/npu` oder mmap der MMIO-Register) statt der
   CPU-Referenzimplementierung auf.
4. **Demo-Modelle, die gut passen:** DS-CNN-Keyword-Spotter (Audio, ~38 kB INT8) oder
   ein MNIST-CNN (~Zehntausende Parameter). Beide sind INT8-freundlich und klein.

## 5. Phasenplan & Status

| Phase | Inhalt | Status |
|---|---|---|
| P0 | `npu_mac.v` INT8-MAC-Rechenwerk + Testbench, simuliert verifiziert | **fertig ✅** |
| P1 | `npu_mmio.v` Registerfile + Scratchpad-Ablauf, Simulation | **fertig ✅** |
| P2 | NPU als MMIO-Modul in den Linux-SoC @ **0x0200E000** (kein CPU-Edit) | **fertig ✅** |
| P3 | C-Treiber (`npu.h`) + **CPU+NPU-Co-Simulation** (Kern führt Treiber aus) | **Treiber + Co-Sim ✅** (Board/Linux-mmap offen) |
| P4a | TFLite/gemmlowp-konforme **Requantisierung** in HW (`npu_requant.v`) | **fertig ✅** (bit-genau vs. Referenz) |
| P4a+ | **Mehrschicht-Co-Sim** + **Fuzz**: zweischichtiges INT8-MLP (8→4 ReLU→2, eigene Quant pro Schicht) über `npu.h` durch den echten Kern, 60 Zufallsnetze | **fertig ✅** (= numpy-Referenz, 60/60) |
| P4a++ | **Conv-Co-Sim** + **Fuzz**: mehrkanalige INT8-2D-Faltung (im2col im Treiber, Quant pro Ausgabekanal) durch den echten Kern, 20 Zufallsfaltungen | **fertig ✅** (= numpy-Referenz, 20/20) |
| P4a+++ | **End-zu-Ende-CNN-Co-Sim** + **Fuzz**: komplettes winziges INT8-CNN (Conv→ReLU→MaxPool→Conv→ReLU→FC→Argmax) durch den echten Kern, 8 Zufallsnetze | **fertig ✅** (= numpy-Referenz, 8/8) |
| P4b | TFLite-Micro + NPU-Kernel-Offload für Conv/FC + echtes (trainiertes) Modell | **Offload-Kernel FC + Conv ✅** (bit-genau, 20/20 + 20/20 Fuzz); echtes TFLite-Modell + Board offen |
| P5 | Demo: Keyword-Spotting ODER MNIST, Ende-zu-Ende auf dem Board | Board-Bitstream **gebaut** (`soc_npu_board.fs`, NPU-Monitor, Fmax 35.71 MHz); Selbsttest-Harness bereit (`run_npu_board_selftest.py`); HW-Flash/`npu!`-Lauf steht noch aus (nur mit ausdrücklicher Freigabe) |

## 5a. P2-Integration – wie sie verdrahtet ist

Die NPU hängt als gewöhnliches MMIO-Modul **ab `0x0200E000`** im SoC (freier Slot
nach 0x0200A–0x0200D). Konkret in `04-eigener-mmu-kern/soc_sdlinux_top.v` additiv
ergänzt (ändert kein bestehendes Verhalten, reagiert nur auf 0x0200E):

- `wire is_npu = (mem_addr[31:12] == 20'h0200E);`
- Instanz `npu_soc u_npu` mit `wen = is_npu && sc_access && is_write`,
  `ren = is_npu && sc_access && !is_write` (Haus-Muster wie ws2812_mmio & Co.),
- Lese-Mux: `else if (is_npu) sc_rdata <= npu_rdata;`

`npu_soc.v` bildet den SoC-Bus (wen/ren/addr/wdata/rdata) auf `npu_mmio` ab. Die
drei Dateien `npu_mac.v`/`npu_mmio.v`/`npu_soc.v` sind in beide Build-Skripte
(`build_sd_linux.sh`, `build_sdlinux_pipe.sh`) in die SRC-Liste eingetragen.

**Nachgewiesen:** `tb_npu_soc.v` treibt die NPU mit exakt den SoC-Zugriffen
(1-Takt-wen/ren-Strobe, volle 0x0200E-Adressen) → Punktprodukt korrekt. Und der
volle Linux-SoC **synthetisiert mit der NPU fehlerfrei** (yosys exit 0); die vier
INT8-MACs mappen auf **4× `MULT9X9`-DSP** (CPU nutzt separat 1× `MULT36X36`) →
winziges DSP-Budget.

**Byte-Adresskarte (BASE = 0x0200E000):** +0x00 CTRL · +0x04 STATUS · +0x08 NCHUNK
· +0x0C CFG · +0x10 RESULT · +0x14 ACC · +0x18 IRQACK · +0x100.. A-Scratchpad ·
+0x200.. W-Scratchpad.

**IRQ:** `npu_irq` ist herausgeführt, aber noch nicht am PLIC (NSRC=1). P3-Treiber
pollt zunächst STATUS-done; PLIC-Quelle + DT-Knoten sind eine spätere Verfeinerung.

## 5b. P3 – Treiber + Co-Simulation (validiert)

- [`npu.h`](npu.h): portabler C-Treiber (bare-metal `NPU_BASE` oder Linux-mmap),
  `npu_dot(base, a, w, len, shift, relu, &acc)` — packt die Scratchpads, startet,
  pollt STATUS-done, liest RESULT/ACC. Korrekt-per-Konstruktion aus der Registerkarte.
- **CPU+NPU-Co-Simulation** (`run_cosim.sh`): das RISC-V-Programm `npu_test.S`
  steuert die NPU @ 0x0200E (genau wie `npu.h`) und läuft durch den **echten
  Pipeline-Kern** im Sim-SoC `soc_pipe_top` (NPU dort additiv eingehängt). Der
  Testbench `tb_soc_npu.v` prüft, dass der Kern das Dot-Produkt (36) korrekt an die
  Konsole schreibt → **Treiber-/Hardware-Kette Ende-zu-Ende in Simulation bewiesen**.
- Noch offen: Ausführung auf echtem Board-Linux (mmap `/dev/mem` oder Kernmodul).

## 5c. P4a – TFLite/gemmlowp-konforme Requantisierung (validiert)

`npu_requant.v` bildet den INT32-Akkumulator bit-genau nach der TFLite-Referenz auf
INT8 ab: `clamp_int8( MultiplyByQuantizedMultiplier(acc+bias, m0, shift) + out_zp )`
mit `SaturatingRoundingDoublingHighMul` + `RoundingDivideByPOT` (gemmlowp). Additiv in
`npu_mmio` eingehängt: neue Register **M0 (0x20), BIAS (0x24), OUT_ZP (0x28),
RQSHIFT (0x2C)** und Leseport **RESULT_RQ (0x1C)**; der alte Shift-Pfad (RESULT,
0x10) bleibt unverändert, bestehende Tests grün.

**Nachgewiesen:** `gen_requant_vectors.py` erzeugt mit einer bit-genauen numpy-
Nachbildung der gemmlowp-Integer-Regel 87 Vektoren; `tb_npu_requant.v` prüft die HW
dagegen → 87/87. `tb_npu_mmio` Test 4 prüft den Requant-Pfad über den Bus
(ACC 44 × 0.5 → 22). Voller SoC synthetisiert weiter fehlerfrei (4× MULT9X9 +
2× MULT36X36 DSP). Treiber: `npu_cell()` in `npu.h` rechnet eine ganze Conv/FC-Zelle
(Dot-Produkt + Requant) in einem Aufruf.

> ⚠️ **Ehrliche Grenze der Validierung:** bit-genau gegen die *nachgebaute*
> gemmlowp-Integer-Regel geprüft (exakt die Formel, die TFLite nutzt). Die
> endgültige Abnahme gegen Werte aus *echtem* TFLite braucht einmal TensorFlow auf
> dem Host (nicht installiert) — das ist Teil von P4b.

## 5d. P4a+ – Mehrschicht-MLP-Co-Simulation (validiert)

Capstone des HW/Treiber-Teils: ein echtes **zweischichtiges INT8-MLP
(8 → 4 ReLU → 2)** läuft Ende-zu-Ende durch den **echten Pipeline-Kern**.
`gen_mlp.py` ist die eine Quelle (Daten → `mlp_data.h`, Erwartung → `mlp_expected.txt`);
`mlp_test.c` (C, via `crt0.S` ab Adresse 0) ruft pro Neuron `npu_cell()` aus `npu.h`
(Dot-Produkt + TFLite-Requant), wendet zwischen den Schichten ReLU an, packt die 2
INT8-Ausgaben und schreibt sie an die Konsole. `tb_soc_mlp.v` fährt das durch
`soc_pipe_top` (6 NPU-Zellen: 4 in Schicht 1, 2 in Schicht 2) und prüft das Ergebnis
gegen die numpy-Referenz.

Jede Schicht hat **eigene, nicht-triviale Quant-Parameter** (eigener `M0`,
`shift ≠ 0`, Zero-Point `≠ 0`, Bias `≠ 0`) – so wird der volle `npu_requant`-Pfad
(gemmlowp-Rundung + Sättigung + ReLU auf Zero-Point) wirklich belastet, nicht umgangen.
Standardnetz: Hidden = [51, 3, 19, 3], Ausgabe = [25, −6] → **gepackt `0x0000fa19`** ✅
bei jedem Optimierungsgrad (−O0…−O3, −Os). Start: `./run_mlp_cosim.sh`.

**Fuzz-Test (`./run_mlp_fuzz.sh [N]`, Default 16):** erzeugt N zufällige (seeded,
reproduzierbare) INT8-MLPs derselben Topologie mit je eigenen Zufalls-Quant-Parametern
und lässt jedes Ende-zu-Ende durch Kern+NPU laufen; pro Netz wird gegen die numpy-
Referenz geprüft. **60/60 bestanden** – mit voller Abdeckung (±127/−128-Sättigung,
negative Zero-Point-ReLU, negative und positive Ausgaben). Damit ist die Kette für
**beliebige** Netze/Parameter bewiesen, nicht nur für einen Handfall.

> **Gelöster Bug (gp/Small-Data):** Die erste Fassung lieferte je nach
> `-O`-Stufe verschiedene falsche Ergebnisse. Ursache: GCC legt kleine const-Arrays
> (`mlp_in`, `mlp_w2`, `mlp_b2`) in `.sdata` und adressiert sie **gp-relativ**
> (`lw rd, off(gp)`). `crt0.S` hatte `gp` nie initialisiert, sodass diese Zugriffe
> bei Adresse 0 (Programmcode) landeten und Müll (`0x00000013` = NOP) lasen – die
> `.rodata`-Arrays (`mlp_w1`) waren korrekt, die `.sdata`-Arrays nicht. Fix: `gp` in
> `crt0.S` aus `__global_pointer$` laden (Standard-RISC-V-Startup). Deterministischer
> Logikfehler, kein Timing-Effekt – die `-O`-Varianz kam nur vom Constant-Folding, das
> den kaputten Load bei höheren Stufen zufällig umging.

Damit ist die Kette **C-Treiber → RISC-V-Kern → NPU → mehrschichtiges Netz** in
Simulation bewiesen.

## 5e. P4a++ – Convolution-Co-Simulation (validiert)

Die Zielmodelle (MNIST, Keyword-Spotting) sind **Faltungsnetze** – die offene
Kernfrage war daher: trägt dieser MAC-Beschleuniger auch die **Convolution**? Antwort:
ja, **ohne HW-Änderung**. Eine Faltung ist nichts als viele Punktprodukte über
im2col-Patches, und genau das ist `npu_cell()`. `gen_conv.py` definiert eine kleine
mehrkanalige INT8-2D-Faltung (Standard: Eingang 5×5×2, 2 Filter 2×2, 'valid', stride 1
→ 4×4×2 = 32 Ausgaben; Punktproduktlänge 8), mit **Requant pro Ausgabekanal**.
`conv_test.c` baut pro Ausgabepixel/-kanal den Patch per im2col im Treiber und ruft
`npu_cell()`; über alle Ausgaben wird eine FNV-1a-32-Prüfsumme gebildet und an die
Konsole geschrieben. `tb_soc_conv.v` fährt das durch `soc_pipe_top` und prüft gegen die
numpy-Referenz (`conv_expected.txt`): **`0x4f6982c5`** ✅. Start: `./run_conv_cosim.sh`.
Fuzz (`./run_conv_fuzz.sh [N]`): 20 zufällige Faltungen, **20/20** gegen numpy.

Damit deckt die NPU **beide** dominanten CNN-/MLP-Operationen (Fully-Connected **und**
Convolution) end-to-end durch den echten Kern ab.

## 5f. P4a+++ – End-zu-Ende-CNN-Inferenz (validiert)

Der Capstone der Simulations-Phase: ein **komplettes winziges INT8-CNN** – genau die
Struktur echter MNIST-/Keyword-Modelle – läuft Schicht für Schicht durch den echten
Kern:

```
  8×8×1 → Conv1 2×2 ×4 + ReLU → 7×7×4
        → MaxPool 2×2          → 3×3×4
        → Conv2 2×2 ×4 + ReLU  → 2×2×4
        → Flatten (16) → FC 16→4 → 4 Logits → Argmax → Klasse 0..3
```

Die MAC-lastigen Conv-/FC-Schichten laufen auf der NPU (pro Ausgabe ein `npu_cell`:
im2col-Patch → Dot + TFLite-Requant, Quant pro Schicht); **ReLU, MaxPool, Flatten und
Argmax orchestriert der Treiber** auf dem RISC-V-Kern – ~216 NPU-Zellen pro Inferenz.
Das Programm wird mit `-march=rv32im` gebaut (der Kern hat einen HW-Multiplizierer für
die Index-Arithmetik). `gen_cnn.py` liefert die bit-genaue numpy-Referenz; geprüft wird
ein gepacktes Wort `(Klasse<<28) | (FNV-1a-32-Prüfsumme über ALLE Schichtausgaben &
0x0FFFFFFF)` – die Prüfsumme deckt **jedes** Zwischenergebnis (Conv1, Pool, Conv2,
Logits) lückenlos ab, nicht nur das Endresultat. Standardnetz: Klasse 2,
`packed = 0x2a97d197` ✅. Start: `./run_cnn_cosim.sh`. Fuzz (`./run_cnn_fuzz.sh [N]`):
8 zufällige CNNs, **8/8** gegen numpy (alle 4 Klassen treten als Gewinner auf).

Damit ist eine **vollständige CNN-Inferenz** (Faltung + Pooling + Flatten + FC + Argmax,
inkl. Inter-Layer-Requantisierung) end-to-end durch Kern+NPU in Simulation bewiesen –
die P5-Demo-Struktur, nur ohne trainierte Gewichte und ohne Board. Offen bleibt damit
nur noch, ein **echtes, trainiertes** TFLite-Modell einzuspeisen (P4b, braucht
TensorFlow auf dem Host) und das Ganze auf dem Board laufen zu lassen (P5).

**Performance (Simulation) – gemessen statt geraten.** Die Referenzinferenz braucht
**277 830 Takte** (bei 48 MHz ~5,8 ms) für ~216 NPU-Zellen. Zwei Optimierungen und eine
**gemessene Aufschlüsselung** haben die anfängliche Vermutung (der Flaschenhals sei die
NPU-MMIO / das Pollen) klar **widerlegt**:

1. **Treiber-Hoisting (−19 %):** In einer Conv-Schicht sind pro Ausgabekanal die Gewichte
   UND die Quant-Parameter (NCHUNK, M0, Shift, Bias, ZP) **konstant** – nur der im2col-Patch
   `A` wechselt je Pixel. Der geteilte Pfad in `npu.h` (`npu_load_w` + `npu_set_quant` einmal
   je Kanal, dann `npu_run_a`/Batch je Pixel) schreibt diese Register nicht mehr pro Zelle
   neu (die NPU-Register halten ihren Wert zwischen zwei `start` → bit-identisch):
   **345 767 → 278 603 Takte**.
2. **HW-Batch-Modus (~0 %):** Die NPU bekam `NBATCH` + ein Ergebnis-Scratchpad `R` – ein
   `start` rechnet N Zellen, die sich einen Filter teilen (eine ganze Conv-Zeile/ein Kanal).
   Korrekt (directed test `tb_npu_batch`, CNN-Fuzz bit-identisch) und ohne zusätzlichen DSP
   (die eine Requant-Einheit wird per Mux geteilt), aber der Effekt ist **~0**
   (278 603 → 277 830). Das heißt: der Steuer-Overhead pro Zelle (Start/Poll/Ack) war nach
   dem Hoisting schon vernachlässigbar.

**Die Messung (Profiling-Zähler in `tb_soc_cnn.v`) sagt, wo die Takte wirklich bleiben:**
nur **644 NPU-MMIO-Transaktionen** (408 Writes, 236 Reads, davon nur **20** STATUS-Polls –
Pollen ist dank Batch irrelevant). Bei ~50 Takten je MMIO-Zugriff sind das ~32 000 Takte,
also nur **~12 %**. Die test-only FNV-Prüfsumme kostet ~11 000 Takte (**~4 %**; echte
Inferenz ohne sie: 266 801 Takte, `-DNO_CHECKSUM`). Der **große Rest (~84 %) ist CPU-
seitige Orchestrierung** – vor allem die **im2col-Patch-Erzeugung** (der skalare Kern
berechnet für jedes Pixel die Adressen und kopiert die Bytes ins A-Scratchpad), dazu
Pooling, ReLU, Argmax und Schleifen-/Index-Arithmetik.

**Ehrliche Schlussfolgerung (korrigiert die frühere Vermutung):** Für kleine Schichten ist
diese Architektur **orchestrierungs-gebunden**, nicht interface- oder poll-gebunden. Eine
DMA-/Bus-Master-Umbaute der NPU würde nur die ~12 % MMIO angehen – der Aufwand lohnt den
Eingriff in den verifizierten SoC **nicht**.

3. **im2col-Strength-Reduction im Treiber (−22 %) – die Bestätigung der These.** Weil eine
   Filterzeile (`FW*IC` Elemente) im Feature-Map-Speicher **kontiguierlich** liegt, kopiert
   `conv_relu` sie jetzt als Lauf und läuft mit **inkrementellen Zeigern** (kein Multiplizieren
   pro Element) statt die Index-Formel `((oy+fy)*IW+(ox+fx))*IC+ic` je Element neu zu rechnen.
   Ergebnis: **277 830 → 216 128 Takte** (−22 %, gleiches `0x2a97d197`, Fuzz grün). **Eine
   reine Software-Änderung am im2col schlägt jede NPU-Interface-HW um Längen** – genau wie es
   die Messung vorhergesagt hat.

Weitere SW-Mikro-Optimierungen (Pooling- und Ausgabe-Schleife ebenfalls auf inkrementelle
Zeiger umgestellt) brachten **~0** – erwartbar, denn das Pooling sind nur 36 Iterationen;
**der im2col war der einzige nennenswerte Orchestrierungsposten**. Also zurückgebaut, der
Lesbarkeit wegen.

Der Rest der CPU-Takte ist breit über die Glue-Logik verteilt und wird zusätzlich dadurch
teuer, dass der Pipeline-Kern **kein Forwarding** hat: jede Daten­abhängigkeit zwischen
aufeinanderfolgenden Befehlen kostet Interlock-Bubbles, was die skalare Glue-Logik (Adress-
Arithmetik, `pack4`, Schleifen) durchgängig verlangsamt. **Gemessen (Profiling-Zähler auf
`u_core.stall`): 97 276 der 216 128 Takte sind reine Interlock-Bubbles – ~45 %.** Nahezu die
Hälfte der Laufzeit steht die Pipeline wegen Datenhazards (EX/MEM/WB → EX) still, die ein
Forwarding bis auf die unvermeidbaren Load-Use-Fälle entfernen würde. Damit zeigt die Messung
auf den zurückgestellten **Forwarding**-Umbau des Kerns als den mit Abstand breitesten Hebel:
er beschleunigt nicht nur dieses CNN, sondern **jede** Last auf dem Kern (dieser ~45 %-Posten
ist größer als NPU-MMIO ~14 % und Prüfsumme ~4 % zusammen). Der eigentliche *NPU*-seitige HW-Hebel
(ein **im2col-Adressgenerator**, der die Patches direkt aus der Feature-Map liest, statt dass
der Kern sie kopiert) lohnt dagegen erst bei größeren Modellen/auf dem Board. Kurz: Der
NPU-MAC-Teil ist schnell; gebremst wird die Inferenz vom skalaren Kern beim **Füttern** –
und der ist ohne Forwarding langsamer, als er sein müsste. Gemessen, nicht geraten.

### Nachtrag (2026-12-22): Forwarding umgesetzt + vermessen
Der Forwarding-Umbau (Variante 2: ALU/Branch/CSR/MDU forwarden, Speicher-Ops bleiben
Interlock) wurde im Kern `../06_eigener_kern_doppelter_takt/rv32ima_mmu_pipe.v` umgesetzt
und mit allen 12 Benches + diesem CNN (bit-genau 0x2a97d197) verifiziert. **Ergebnis am
CNN: 216 128 → 154 560 Takte/Inferenz (−28,5 %)**, Interlock-Bubbles 97 276 → 33 404 (−66 %,
~45 % → ~21 % der Takte). Der ~45 %-Posten war also real und ließ sich zum Großteil
abbauen – die Messung oben war richtig.

**Der Preis (ehrlich): Fmax.** Der 3:1-Forward-Mux vor der ALU wird zum neuen kritischen
Pfad: Kern-Probe 63,81 → 47,08 MHz (−26 %), Full-SoC (NPU-frei) **50,21 → 38,47 MHz
(−23 %)**. Netto am Board bleibt +15…23 % Durchsatz (CPI-Gewinn > Taktverlust), aber der
CPU-Takt fällt unter das 43,875-Ziel. **Zusätzlich: NPU + Forwarding-Kern passen flächen­mäßig
NICHT zusammen** – der Full-SoC *inkl.* integrierter NPU placed nicht (LUT4 93 %,
RAM16SDP4 83 %). Ein Board-Build muss zwischen NPU-Beschleuniger und Forwarding-Durchsatz
wählen. Volle Zahlen/Analyse: `../06_eigener_kern_doppelter_takt/NOTES-forwarding.md`.

## 5g. P4b – TFLite-Micro-Offload-Kernel (Software, validiert)

Bisher riefen die Co-Sims `npu_cell()` *direkt* auf. P4b hebt das auf **Operator-Ebene**:
ein Kernel mit der Signatur und Integer-Semantik von
`tflite::reference_integer_ops::FullyConnected`, der die MAC-Lawine aber auf den NPU
auslagert – aus TFLite-Micros CPU-Referenzkernel wird ein **NPU-Delegate**, ohne
Bit-Genauigkeit zu verlieren. ([`npu_tflm.h`](npu_tflm.h): `npu_fully_connected_int8()`.)

Zwei Dinge gehen über P4a+ hinaus, weil echte TFLite-Modelle sie haben:
- **`input_offset ≠ 0` (asymmetrische Eingabe-Quantisierung).** TFLite-Micro rechnet
  `acc = Σ (input+input_offset)·filter + bias`. Der NPU liefert nur das rohe Punktprodukt
  `Σ input·filter`. Der Kernel faltet daher **einmal pro Kanal** den Term
  `input_offset · Σ filter` in einen **effektiven Bias** – danach ist NPU-Dot + gemmlowp-
  Requant bit-identisch zu TFLite-Micro.
- **Per-channel `output_multiplier/shift`** (jedes Ausgangsneuron eigener `M0`/Shift) plus
  expliziter fused-activation-Clamp `[act_min, act_max]` (z. B. ReLU).

`gen_tflm.py` modelliert die TFLM-Integer-Mathematik in numpy (dieselben srdhm/rdbpot wie
die HW) für ein Modell **16 → 8 ReLU → 4** und schreibt `tflm_data.h` + `tflm_expected.txt`
(`(klasse<<28) | FNV-1a-32` über beide Schichtausgaben). `tflm_test.c` fährt beide Schichten
über `npu_fully_connected_int8()` durch den **echten Pipeline-Kern** (`tb_soc_tflm.v`,
`soc_pipe_top`). Start: `./run_tflm_cosim.sh`. **Fuzz (`./run_tflm_fuzz.sh [N]`): 20/20**
zufällige Modelle bit-genau gegen die numpy-TFLite-Referenz (volle Abdeckung: ±127/−128-
Sättigung, negative Zero-Points/ReLU-Böden, per-channel Mult, asymmetrische Eingabe).

**Conv ebenso (`npu_conv_per_channel_int8`):** dasselbe Muster für
`tflite::reference_integer_ops::ConvPerChannel` – im2col pro Ausgabepixel, `input_offset
· Σ filter[oc]` je Kanal in den effektiven Bias gefaltet, per-channel Mult + ReLU-Clamp.
`gen_tflm_conv.py` / `tflm_conv_test.c` / `tb_soc_tflm_conv.v`, Start:
`./run_tflm_conv_cosim.sh` (fix `0xf5ee9d08`), Fuzz `./run_tflm_conv_fuzz.sh` = **20/20**
(mehrkanalige Faltung 6×6×4 → 5×5×4, asymmetrische Eingabe, per-channel Mult). Damit ist
**FC *und* Conv** – die beiden MAC-dominanten TFLite-Micro-Kernel – als bit-exakter
NPU-Offload bewiesen.

**Capstone – ganzes CNN über die Offload-Operatoren.** `tflm_cnn_test.c` fährt ein
komplettes INT8-CNN (`Conv→ReLU→MaxPool→Conv→ReLU→FC→Argmax`, Eingang 8×8×1) **nicht**
mehr über rohe `npu_cell()`-Aufrufe (so P4a+++), sondern Operator für Operator über
`npu_conv_per_channel_int8()` / `npu_fully_connected_int8()` – genau wie ein TFLite-Micro-
Interpreter den Graphen abarbeitet (MaxPool/ReLU-Fold/Flatten/Argmax auf der CPU). Mit
asymmetrischer Eingabe und per-channel Mult je Schicht; jede Schicht-Eingabe trägt den
`input_offset = -zero_point` der Vorschicht. `gen_tflm_cnn.py` liefert die numpy-TFLM-
Referenz (FNV-1a-32 über **alle** Schichtausgaben). Start: `./run_tflm_cnn_cosim.sh`
(fix `0x2e6f632a`), Fuzz `./run_tflm_cnn_fuzz.sh` = **12/12** zufällige CNNs bit-genau.
Damit ist bewiesen, dass die Offload-Operatoren sich zu einem **ganzen Netz komponieren**.

**Echt trainiertes Modell (numpy-PTQ, ohne TensorFlow).** `train_quantize.py` trainiert
einen kleinen Klassifikator (16→8 ReLU→4) per **numpy-SGD** auf lernbaren Daten, führt
dann **Post-Training-Quantization** exakt nach der TFLite-Regel durch: asymmetrische
Aktivierungs-Skalen aus Kalibrierung (`scale`/`zero_point`), per-channel symmetrische
Gewichts-Skalen, `output_multiplier/shift` via `frexp` (`quantize_multiplier`), Bias in
der Akkumulator-Skala. Das **gelernte** Modell läuft über denselben Offload-Pfad
(`tflm_test.c`) durch den echten Kern. Start: `./run_tflm_trained_cosim.sh`, Fuzz
`./run_tflm_trained_fuzz.sh` = **10/10** trainierte Modelle, HW **bit-genau** zur Integer-
Referenz – bei **float-Acc = INT8-Acc ≈ 1,00 (0 pp PTQ-Verlust)**. Wichtig: die PTQ
erzeugt reale Shift-Werte (−6…−8), also deutlich größere Rechts-Shifts als der
synthetische Fuzz (−4…+2) – die HW-Requant trägt auch die bit-genau.

Und als **trainiertes CNN** (nicht nur FC): `train_quantize_cnn.py` trainiert ein echtes
Faltungsnetz (Conv→ReLU→MaxPool→Conv→ReLU→FC) per numpy-SGD inkl. eigenem Conv-/MaxPool-
Backprop auf lernbaren 8×8-„Bildern", quantisiert per-Schicht (MaxPool erhält Skala/ZP der
Conv-Schicht, genau wie TFLite) und läuft über **dieselbe** CNN-Offload-Kette
(`tflm_cnn_test.c`). Start: `./run_tflm_cnn_trained_cosim.sh`, Fuzz
`./run_tflm_cnn_trained_fuzz.sh` = **5/5** trainierte CNNs, HW bit-genau, float-Acc =
INT8-Acc ≈ 1,00. Damit ist der volle Weg **Training → PTQ → NPU-Offload → echter Kern**
sowohl für Dense- als auch für Convolution-Netze belegt – ohne TensorFlow.

> **Erledigt (P4b):** ein aus *echtem TensorFlow/Keras* exportiertes `.tflite`-Modell läuft
> bit-genau durch den Kern – sowohl ein **Dense**-Netz (`gen_tflm_real.py` +
> `run_tflm_real_cosim.sh`/`run_tflm_real_fuzz.sh`, 5/5) als auch ein ganzes **CNN**
> (Conv/MaxPool/Conv/FC: `gen_tflm_cnn_real.py` + `run_tflm_cnn_real_cosim.sh`/
> `run_tflm_cnn_real_fuzz.sh`, 5/5). TF läuft in einem eigenen `~/tf-venv` (Python 3.13,
> `tensorflow-cpu`); eine Gegenprobe gegen den TFLite-Interpreter sichert für beide
> Bit-Gleichheit über alle Schichten. Der Offload ist damit ein bit-exakter Ersatz für
> TFLite-Micros FC- **und** Conv-Kernel, komponiert zum ganzen CNN, getragen von echt
> trainierten + quantisierten Modellen aus beiden Quellen (numpy-PTQ **und** TensorFlow).
>
> **Noch offen an P4b:** allein die Ausführung auf Board-Linux (der Co-Sim-Pfad ist identisch).

## 5h. P5 – On-Board-Bring-up (Bitstream gebaut, Flash steht aus)

Für den Beweis auf **echtem Silizium** gibt es im Nachbarverzeichnis
`06_eigener_kern_doppelter_takt/` einen schlanken Board-SoC mit der NPU: minimaler
`rv32ima_mmu_core` + UART + CLINT/PLIC + **NPU @ 0x0200E000** (kein SDRAM, 27-MHz-Takt),
Firmware `npu_mon.c` (serieller Monitor). Gebaut mit `./build_npu_mon.sh` →
**`soc_npu_board.fs`** (yosys → nextpnr-himbaechel → gowin_pack, **Fmax 35,71 MHz**, Timing
mit Reserve erfüllt). Der Monitor versteht über die Konsolen-UART (115200 8N1):

- `npu?` – Live-Registerabzug der NPU,
- `npu!` – HW-Selbsttest: `A=[1,2,3,4]·W=[1,1,1,1] → acc=10, RESULT=10 → OK`
  (Beweis des INT8-MMIO-Datenpfads auf der HW).

Bring-up mit einem Kommando: **`run_npu_board_selftest.py`** flasht den Bitstream
**flüchtig ins SRAM** (openFPGALoader **ohne** `-f`, d. h. der permanente SPI-Flash bleibt
unberührt – ein Power-Cycle stellt das vorhandene Image wieder her), fährt dann `npu?`/`npu!`
und liefert Exit 0 nur bei `OK`. Der eigentliche Flash-Schritt fasst die Hardware an und
wird nur mit ausdrücklicher Freigabe ausgeführt.

## 6. Bezug zum bestehenden Baukasten

- CPU/SoC/Toolchain wie `04-eigener-mmu-kern/` (oss-cad-suite, iverilog für Sim,
  yosys/nextpnr-himbaechel für GW2AR-LV18).
- MMIO-Anbindung nach dem Muster der vorhandenen Zusatzmodule (`ws2812_mmio.v`,
  `onewire_mmio.v` …) im Bereich ab `0x0200A000`.
- Der verifizierte RISC-V-Kern (Multi-Cycle-Baseline bei 48 MHz) bleibt die
  Grundlage; die NPU ist additiv.
