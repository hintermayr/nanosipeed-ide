# KT42 – Ein eigenes Projekt von A bis Z (das Rezept)

Dieser Anhang zieht alles zusammen: eine Schritt-für-Schritt-Anleitung, um ein **eigenes**
Edge-ML-Projekt auf der Mammut-NPU umzusetzen – von der Idee bis zur blinkenden LED. Eine
Checkliste, die auf alle Kapitel verweist.

## KT42.1 – Phase 0: Die Aufgabe scharf schneiden

Bevor eine Zeile Code entsteht: **Was genau soll das Gerät erkennen?** Je enger, desto besser.

- Wenige Klassen (2–10), klar unterscheidbar.
- Kleine Eingabe (bis ~32×32 bzw. ein MFCC-Bild).
- Reicht „gut genug" (90 %+)? Edge heißt nicht „perfekt".

Gute Beispiele: Keyword-Spotting ([KT25](KT25-zweites-modell-keyword.md)), Gestenerkennung,
„Maschine normal/auffällig", Ziffern/Symbole. Schlecht: offene Objekterkennung, Sprache in
Volltext.

## KT42.2 – Phase 1: Daten sammeln und ansehen

```
□ genug Beispiele je Klasse (hunderte+), ausgewogen
□ realistische Bedingungen (nicht nur Laborqualität)
□ Train/Val/Test sauber getrennt (KT22.5)
□ Daten VISUALISIERT (Regel Nr. 1, T1.3)
```

## KT42.3 – Phase 2: Modell bauen und trainieren

```
□ NPU-freundlich: nur Conv2D/Dense, nur ReLU, klein (T1.11)
□ Eingabe als "Bild" (Audio → MFCC, KT25.2)
□ normieren, Form prüfen (KT31)
□ compile: Adam 1e-3, passende Loss (KT29.3)
□ fit mit EarlyStopping; Lernkurve lesen (KT32)
□ auf Testsatz bewerten; Konfusionsmatrix ansehen (KT33)
```

Ziel dieser Phase: ein `float32`-Modell, das auf *ungesehenen* Daten gut genug ist.

## KT42.4 – Phase 3: Quantisieren

```
□ representative_dataset = echte, vielfältige Eingaben (NICHT Rauschen!) (T2.4)
□ full-integer INT8 konvertieren → .tflite (T2.4)
□ INT8-Genauigkeit gegen float prüfen: Verlust < ~1 %? (KT18.6)
□ Quant-Parameter extrahieren → C-Header (quantize.py, T6.4)
```

## KT42.5 – Phase 4: Orchestrierung schreiben

```
□ Vorverarbeitung auf dem Board = exakt wie im Training (KT31.7) ← häufigster Fehler!
□ Schicht-Schleife mit npu.h: Conv (im2col+npu_run_a), ReLU, Pool, FC, Argmax (T5.2, T5.6)
□ fast-path: konstante Register nur einmal setzen (T5.1)
```

## KT42.6 – Phase 5: Bauen und aufs Board

```
□ -march=rv32im (oder rv32ima_zicsr fürs Board), crt0.S mit gp! (KT14)
□ Bitstream mit NPU (soc_npu_board oder voller SoC) (T3.12)
□ flashen (SRAM zum Testen, Flash fürs Finale) (T6.12)
□ erst npu! (lebt die NPU?), dann das Modell (T6.8)
```

## KT42.7 – Phase 6: Prüfen und iterieren

```
□ Co-Simulation gegen numpy-Referenz, bevor aufs Board (T5, KT12)
□ bei Abweichung: halbieren + Ebenen paaren (KT16)
□ auf dem Board: Eingaben durchspielen, Fehlerfälle ansehen
□ unzufrieden? zurück zu Phase 1 (mehr/bessere Daten) oder 2 (Architektur)
```

## KT42.8 – Der Entscheidungsbaum

```mermaid
flowchart TB
  A["Aufgabe klein genug?"] -->|nein| A2["enger schneiden / Cloud erwägen (KT39)"]
  A -->|ja| B["Modell passt on-chip?<br/>Params × 1B ≤ Speicher"]
  B -->|nein| B2["verschlanken: separable (KT38) / Aufgabe kürzen"]
  B -->|ja| C["float-Genauigkeit ok?"]
  C -->|nein| C2["mehr Daten / mehr Kapazität / länger trainieren"]
  C -->|ja| D["INT8 hält Genauigkeit?"]
  D -->|nein| D2["rep_dataset verbessern / QAT (KT10.4)"]
  D -->|ja| E["aufs Board, npu! → Modell"]
```

## KT42.9 – Die häufigsten Stolpersteine (gebündelt)

1. Schlechtes `representative_dataset` → Sättigung (T2.14).
2. Board-Vorverarbeitung ≠ Training → falsch trotz korrekter HW (KT31.7).
3. `gp` nicht gesetzt → Müll (KT14).
4. Kein `-march=…m` → `__mulsi3` fehlt (KT14.5).
5. Modell zu groß → passt nicht on-chip (KT41).
6. Am falschen Engpass optimiert → miss erst (T5.5).

> 🦣 **Die Lehre dieses Anhangs.** Ein eigenes Edge-ML-Projekt ist ein Rezept in sieben Phasen:
> Aufgabe scharf schneiden, Daten, Modell, Quantisieren, Orchestrieren, Bauen, Prüfen. Jede Phase
> hat ihr Kapitel – und ihre typischen Stolpersteine. Wer die Checkliste abhakt, bringt sein
> eigenes Netz auf die Mammut-NPU.
