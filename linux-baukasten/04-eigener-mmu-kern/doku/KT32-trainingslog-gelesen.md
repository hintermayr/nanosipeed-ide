# KT32 – Ein vollständiges Trainings-Log gelesen

Was sagen die Zahlen, die `model.fit` ausspuckt? Dieser Anhang liest ein komplettes
Trainings-Log Zeile für Zeile – und zeigt, wie man aus ihm Gesundheit, Overfitting und den
richtigen Abbruchzeitpunkt abliest.

## KT32.1 – Das Log

```
Epoch 1/15
469/469 ━━━━━━━━ 3s 5ms/step - loss: 0.6132 - accuracy: 0.8217 - val_loss: 0.2451 - val_accuracy: 0.9290
Epoch 2/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.2206 - accuracy: 0.9352 - val_loss: 0.1724 - val_accuracy: 0.9490
Epoch 3/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1619 - accuracy: 0.9523 - val_loss: 0.1383 - val_accuracy: 0.9588
Epoch 4/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1322 - accuracy: 0.9607 - val_loss: 0.1198 - val_accuracy: 0.9641
Epoch 5/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1135 - accuracy: 0.9663 - val_loss: 0.1083 - val_accuracy: 0.9672
...
Epoch 11/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0712 - accuracy: 0.9789 - val_loss: 0.0951 - val_accuracy: 0.9718
Epoch 12/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0668 - accuracy: 0.9801 - val_loss: 0.0968 - val_accuracy: 0.9715
Epoch 13/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0629 - accuracy: 0.9815 - val_loss: 0.0981 - val_accuracy: 0.9712
Early stopping: val_loss stieg 2 Epochen → restore_best_weights (Epoche 11)
```

## KT32.2 – Was jede Spalte bedeutet

- **`469/469`** – die Schritte je Epoche (60000 Bilder / 128 Batch ≈ 469).
- **`5ms/step`** – Tempo; nur relevant fürs Zeitgefühl.
- **`loss`** – Trainings-Verlust (sinkt = lernt).
- **`accuracy`** – Trainings-Genauigkeit.
- **`val_loss` / `val_accuracy`** – dasselbe auf *ungesehenen* Validierungsdaten. **Das sind
  die ehrlichen Zahlen.**

## KT32.3 – Die Geschichte, die das Log erzählt

**Epochen 1–5 (gesund):** `loss` fällt, `accuracy` steigt – und `val_accuracy` steigt **mit**
(0.929 → 0.967). Training und Validierung klettern zusammen → das Netz lernt echte Muster, kein
Auswendiglernen.

**Epochen 11–13 (Kipppunkt):** `loss`/`accuracy` steigen weiter (0.9815!), aber `val_loss`
*steigt* wieder (0.0951 → 0.0981) und `val_accuracy` *fällt* leicht (0.9718 → 0.9712). **Das ist
beginnendes Overfitting:** Das Netz lernt jetzt Trainings-Eigenheiten, die auf neuen Daten nicht
helfen.

**Abbruch:** `EarlyStopping` sieht zwei Epochen steigenden `val_loss` (patience=2), stoppt und
stellt die Gewichte von **Epoche 11** wieder her (bester `val_loss`). Genau so soll es laufen.

## KT32.4 – Die Lücke als Overfitting-Melder

```
Epoche:     1     5     11    13
train-acc:  0.82  0.966 0.979 0.982   ← steigt immer weiter
val-acc:    0.929 0.967 0.972 0.971   ← flacht ab, kippt leicht
Lücke:     −0.11  0.00  0.007 0.011   ← wächst = Overfitting
```

Solange die **Lücke** klein bleibt, ist alles gut. Wächst sie stetig, überanpasst das Netz –
Zeit für Regularisierung oder Abbruch ([T1.8](T1-modell-erstellen.md),
[KT18.3](KT18-trainingsexperimente.md)).

## KT32.5 – Warnzeichen im Log

| Beobachtung | Bedeutung | Gegenmittel |
|---|---|---|
| `loss: nan` | Lernrate zu hoch / Zahlen explodieren | `η` senken, Daten normieren |
| `loss` fällt nicht | zu klein `η` / Modell zu schwach | `η` hoch, mehr Kapazität |
| `accuracy` hoch, `val` niedrig | Overfitting | Dropout, Augmentation, EarlyStopping |
| beide niedrig, flach | Underfitting | mehr Schichten/Epochen |
| `val` springt wild | Validierung zu klein / `η` zu hoch | mehr Val-Daten, `η` senken |

## KT32.6 – Vom Log zum Board

Nach dem Training steht fest: Epoche 11, `val_accuracy ≈ 0.972`. Diese Gewichte speichert man
(`restore_best_weights`), quantisiert sie ([T2](T2-tflite-int8-quantisierung.md)) und misst die
INT8-Genauigkeit – die laut [KT18.6](KT18-trainingsexperimente.md) fast gleich bleibt. Das Log
ist damit nicht nur Trainings-Protokoll, sondern die Begründung, *welche* Gewichte überhaupt
aufs Board gehen.

> 🦣 **Die Lehre dieses Anhangs.** Ein Trainings-Log liest sich wie ein Krimi: Steigen `accuracy`
> und `val_accuracy` zusammen, ist alles gesund; öffnet sich die Lücke, beginnt Overfitting.
> `EarlyStopping` hält den besten Moment fest – und genau dessen Gewichte reisen, quantisiert,
> auf die NPU.
