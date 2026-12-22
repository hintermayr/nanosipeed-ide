# KT33 – Die MNIST-Konfusionsmatrix analysiert

[KT22](KT22-modelle-bewerten.md) führt die Konfusionsmatrix ein. Dieser Anhang schaut sich eine
echte 10×10-Matrix unseres Mini-CNN an und zieht konkrete Schlüsse – welche Ziffern schwer sind,
warum, und was das für die Quantisierung bedeutet.

## KT33.1 – Die volle Matrix

Zeilen = echte Ziffer, Spalten = vorhergesagte Ziffer (typische Werte, 10.000 Testbilder):

```
       0    1    2    3    4    5    6    7    8    9
  0 [ 971   0    1    0    0    2    3    1    2    0 ]
  1 [  0  1126   3    1    0    1    2    0    2    0 ]
  2 [  5    2  998   4    2    0    3    8    9    1 ]
  3 [  0    0    4  985   0    9    0    6    4    2 ]
  4 [  1    0    3    0  957    0    5    2    2   12 ]
  5 [  3    1    0   11   1  861    6    1    6    2 ]
  6 [  6    3    1    0    4    6  935    0    3    0 ]
  7 [  1    6   12    3    1    0    0  994    1   10 ]
  8 [  4    1    4    9    4    7    3    5  932    5 ]
  9 [  5    5    1    8   12    4    1    7    4  962 ]
```

Diagonale = Treffer, alles daneben = Fehler. Gesamt-Genauigkeit ≈ (Summe Diagonale)/10000 ≈ 97,2 %.

## KT33.2 – Wer wird mit wem verwechselt?

Die größten Nicht-Diagonal-Werte verraten die Schwächen:

| Verwechslung | Anzahl | Warum (Form-Ähnlichkeit) |
|---|---|---|
| echt 4 → 9 | 12 | offene/geschlossene Schlaufe oben, oft gleich geschrieben |
| echt 7 → 2 | 12 | Querstrich + Schräge vs. Bogen + Boden |
| echt 9 → 4 | 12 | Umkehrung von 4↔9 |
| echt 5 → 3 | 11 | beide „Bauch rechts", runde Rundungen |
| echt 7 → 9 | 10 | Schräge nach unten mit Schlaufe |

**Das sind genau die Paare, die auch Menschen schludrig gleich schreiben.** Das Netz irrt nicht
zufällig, sondern an den objektiv mehrdeutigen Stellen – ein Zeichen, dass es echte Form-Merkmale
gelernt hat, nicht Rauschen.

## KT33.3 – Pro-Klasse-Metriken ablesen

Für Ziffer „5" (Zeile 5): 861 richtig von 884 echten → **Recall = 861/884 = 97,4 %**. Spalte 5
hat außer den 861 noch Fehlalarme (0+1+0+9+0+…+4 ≈ 29) → **Precision = 861/(861+29) ≈ 96,7 %**.
„5" ist die schwächste Ziffer (meiste Verwechslungen), „1" die stärkste (klarste Form).

## KT33.4 – Was man daraus macht

- **Gezielt mehr Daten / Augmentation** für die schwachen Paare (4/9, 5/3).
- **Fehlerbilder ansehen:** Oft sind die „Fehler" tatsächlich unleserliche Kritzeleien – dann
  ist das Netz nicht schuld.
- **Für die NPU wichtig:** Diese Verwechslungen sind *inhaltlich*, nicht durch INT8 verursacht.
  Die quantisierte Matrix sieht fast identisch aus – die Quantisierung verschiebt die Genauigkeit
  um ~0,2 %, sie ändert **nicht**, *welche* Ziffern verwechselt werden. Man kann also am
  float-Modell analysieren und die Erkenntnisse gelten fürs INT8-Board.

## KT33.5 – Die Matrix erzeugen

```python
import numpy as np
pred = np.argmax(model.predict(xtest), axis=1)
cm = tf.math.confusion_matrix(ytest, pred).numpy()
print(cm)
# schön zeichnen:
import matplotlib.pyplot as plt
plt.imshow(cm, cmap="Blues"); plt.colorbar()
plt.xlabel("vorhergesagt"); plt.ylabel("echt"); plt.show()
```

Die Heatmap zeigt die Diagonale als dunkle Linie und die Verwechslungen als blasse Flecken
daneben – ein Blick genügt, um die schwachen Paare zu sehen.

> 🦣 **Die Lehre dieses Anhangs.** Die Konfusionsmatrix macht aus „97 %" eine Diagnose: Das Netz
> irrt genau an den mehrdeutigen Ziffernpaaren (4/9, 5/3), die auch Menschen verwechseln – ein
> gutes Zeichen. Und diese inhaltlichen Fehler überleben die Quantisierung unverändert, weshalb
> man sie bequem am float-Modell studiert.
