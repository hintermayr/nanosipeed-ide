# KT42 – Your Own Project from A to Z (the Recipe)

This appendix pulls everything together: a step-by-step guide for realizing your **own**
edge-ML project on the Mammut NPU – from the idea to the blinking LED. A
checklist that points to all chapters.

## KT42.1 – Phase 0: Cut the Task Sharply

Before a line of code is written: **what exactly should the device recognize?** The narrower, the better.

- Few classes (2–10), clearly distinguishable.
- Small input (up to ~32×32 or an MFCC image).
- Is "good enough" (90 %+) enough? Edge does not mean "perfect".

Good examples: keyword spotting ([KT25](KT25-zweites-modell-keyword.md)), gesture recognition,
"machine normal/abnormal", digits/symbols. Bad: open object detection, speech into
full text.

## KT42.2 – Phase 1: Collect and Look at the Data

```
□ genug Beispiele je Klasse (hunderte+), ausgewogen
□ realistische Bedingungen (nicht nur Laborqualität)
□ Train/Val/Test sauber getrennt (KT22.5)
□ Daten VISUALISIERT (Regel Nr. 1, T1.3)
```

## KT42.3 – Phase 2: Build and Train the Model

```
□ NPU-freundlich: nur Conv2D/Dense, nur ReLU, klein (T1.11)
□ Eingabe als "Bild" (Audio → MFCC, KT25.2)
□ normieren, Form prüfen (KT31)
□ compile: Adam 1e-3, passende Loss (KT29.3)
□ fit mit EarlyStopping; Lernkurve lesen (KT32)
□ auf Testsatz bewerten; Konfusionsmatrix ansehen (KT33)
```

The goal of this phase: a `float32` model that is good enough on *unseen* data.

## KT42.4 – Phase 3: Quantize

```
□ representative_dataset = echte, vielfältige Eingaben (NICHT Rauschen!) (T2.4)
□ full-integer INT8 konvertieren → .tflite (T2.4)
□ INT8-Genauigkeit gegen float prüfen: Verlust < ~1 %? (KT18.6)
□ Quant-Parameter extrahieren → C-Header (quantize.py, T6.4)
```

## KT42.5 – Phase 4: Write the Orchestration

```
□ Vorverarbeitung auf dem Board = exakt wie im Training (KT31.7) ← häufigster Fehler!
□ Schicht-Schleife mit npu.h: Conv (im2col+npu_run_a), ReLU, Pool, FC, Argmax (T5.2, T5.6)
□ fast-path: konstante Register nur einmal setzen (T5.1)
```

## KT42.6 – Phase 5: Build and Onto the Board

```
□ -march=rv32im (oder rv32ima_zicsr fürs Board), crt0.S mit gp! (KT14)
□ Bitstream mit NPU (soc_npu_board oder voller SoC) (T3.12)
□ flashen (SRAM zum Testen, Flash fürs Finale) (T6.12)
□ erst npu! (lebt die NPU?), dann das Modell (T6.8)
```

## KT42.7 – Phase 6: Check and Iterate

```
□ Co-Simulation gegen numpy-Referenz, bevor aufs Board (T5, KT12)
□ bei Abweichung: halbieren + Ebenen paaren (KT16)
□ auf dem Board: Eingaben durchspielen, Fehlerfälle ansehen
□ unzufrieden? zurück zu Phase 1 (mehr/bessere Daten) oder 2 (Architektur)
```

## KT42.8 – The Decision Tree

```mermaid
flowchart TB
  A["Task small enough?"] -->|no| A2["cut narrower / consider cloud (KT39)"]
  A -->|yes| B["Model fits on-chip?<br/>Params × 1B ≤ memory"]
  B -->|no| B2["slim down: separable (KT38) / shorten task"]
  B -->|yes| C["float accuracy ok?"]
  C -->|no| C2["more data / more capacity / train longer"]
  C -->|yes| D["INT8 holds accuracy?"]
  D -->|no| D2["improve rep_dataset / QAT (KT10.4)"]
  D -->|yes| E["onto the board, npu! → model"]
```

## KT42.9 – The Most Common Pitfalls (Bundled)

1. Bad `representative_dataset` → saturation (T2.14).
2. Board preprocessing ≠ training → wrong despite correct HW (KT31.7).
3. `gp` not set → garbage (KT14).
4. No `-march=…m` → `__mulsi3` missing (KT14.5).
5. Model too large → does not fit on-chip (KT41).
6. Optimized at the wrong bottleneck → measure first (T5.5).

> 🦣 **The lesson of this appendix.** Your own edge-ML project is a recipe in seven phases:
> cut the task sharply, data, model, quantize, orchestrate, build, check. Each phase
> has its chapter – and its typical pitfalls. Whoever ticks off the checklist gets their
> own net onto the Mammut NPU.
