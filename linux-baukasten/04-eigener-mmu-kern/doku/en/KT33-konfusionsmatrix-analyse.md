# KT33 – Analyzing the MNIST Confusion Matrix

[KT22](KT22-modelle-bewerten.md) introduces the confusion matrix. This appendix looks at a
real 10×10 matrix of our mini CNN and draws concrete conclusions – which digits are hard,
why, and what that means for the quantization.

## KT33.1 – The Full Matrix

Rows = true digit, columns = predicted digit (typical values, 10,000 test images):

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

Diagonal = hits, everything off it = errors. Overall accuracy ≈ (sum of diagonal)/10000 ≈ 97.2 %.

## KT33.2 – Who Gets Confused with Whom?

The largest off-diagonal values reveal the weaknesses:

| Confusion | Count | Why (shape similarity) |
|---|---|---|
| true 4 → 9 | 12 | open/closed loop at the top, often written the same |
| true 7 → 2 | 12 | crossbar + slant vs. arc + base |
| true 9 → 4 | 12 | reversal of 4↔9 |
| true 5 → 3 | 11 | both "belly on the right", round curves |
| true 7 → 9 | 10 | downward slant with loop |

**These are exactly the pairs that humans too write sloppily alike.** The net does not err
at random but at the objectively ambiguous spots – a sign that it has learned real shape features,
not noise.

## KT33.3 – Reading Off Per-Class Metrics

For digit "5" (row 5): 861 correct out of 884 true → **recall = 861/884 = 97.4 %**. Column 5
has, besides the 861, also false alarms (0+1+0+9+0+…+4 ≈ 29) → **precision = 861/(861+29) ≈ 96.7 %**.
"5" is the weakest digit (most confusions), "1" the strongest (clearest shape).

## KT33.4 – What to Make of It

- **Targeted more data / augmentation** for the weak pairs (4/9, 5/3).
- **Look at error images:** often the "errors" are actually illegible scribbles – then
  the net is not to blame.
- **Important for the NPU:** these confusions are *substantive*, not caused by INT8.
  The quantized matrix looks almost identical – the quantization shifts the accuracy
  by ~0.2 %, it does **not** change *which* digits get confused. So one can analyze on the
  float model and the findings hold for the INT8 board.

## KT33.5 – Generating the Matrix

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

The heatmap shows the diagonal as a dark line and the confusions as pale spots
next to it – one glance suffices to see the weak pairs.

> 🦣 **The lesson of this appendix.** The confusion matrix turns "97 %" into a diagnosis: the net
> errs exactly at the ambiguous digit pairs (4/9, 5/3) that humans too confuse – a
> good sign. And these substantive errors survive the quantization unchanged, which is why
> one comfortably studies them on the float model.
