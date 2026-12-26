# KT3 – Lineare Algebra und Tensoren für ML

Neuronale Netze sind zu 95 % lineare Algebra – ein paar Matrizen, die man multipliziert.
Dieser Anhang gibt das Handwerkszeug, das man zum Mitlesen von [T0](T0-einfuehrung-tensorflow.md),
[T1](T1-modell-erstellen.md) und der NPU-Mathematik braucht – kompakt, mit Zahlen, ohne
Vorwissen.

## KT3.1 – Die vier Objekte

| Objekt | Dimension | Beispiel | In TF/NumPy |
|---|---|---|---|
| **Skalar** | 0D | `3.14` | `shape ()` |
| **Vektor** | 1D | `[1, 2, 3]` | `shape (3,)` |
| **Matrix** | 2D | `[[1,2],[3,4]]` | `shape (2,2)` |
| **Tensor** | nD | ein Bild-Batch `[32,28,28,1]` | `shape (32,28,28,1)` |

„Tensor" ist einfach der Sammelbegriff für ein Zahlengitter beliebig vieler Achsen. Eine
Zahl, ein Vektor, eine Matrix sind Spezialfälle. Die **Form** (shape) ist das Tupel der
Achsenlängen – die wichtigste Eigenschaft überhaupt.

## KT3.2 – Das Skalarprodukt (Punktprodukt)

Zwei gleich lange Vektoren → eine Zahl:
```
a·b = Σ aᵢ·bᵢ
[1,2,3]·[4,5,6] = 1·4 + 2·5 + 3·6 = 4+10+18 = 32
```
**Das ist die Operation, die ein Neuron rechnet** (`z = w·x + b`) und die unsere NPU in
Hardware gießt ([T4](T4-npu-hardware.md)). Merke sie dir als *den* Grundbaustein.

## KT3.3 – Matrix × Vektor (eine ganze Schicht)

Eine `m×n`-Matrix mal einen `n`-Vektor → `m`-Vektor. Jede **Zeile** der Matrix bildet ein
Skalarprodukt mit dem Vektor:
```
[ 1 2 3 ] [1]   [1·1+2·0+3·2]   [7]
[ 4 5 6 ]·[0] = [4·1+5·0+6·2] = [16]
          [2]
```
Eine Dense-Schicht mit `m` Neuronen und `n` Eingängen ist **genau** ein Matrix×Vektor: Zeile
`i` sind die Gewichte von Neuron `i`. Darum ist „ein Layer" in Keras im Kern eine Matrix.

## KT3.4 – Matrix × Matrix (ein ganzer Batch)

`(m×k)·(k×n) = (m×n)`. Element `(i,j)` ist das Skalarprodukt von Zeile `i` links und Spalte
`j` rechts. **Regel:** innere Dimensionen müssen passen (`k=k`), äußere ergeben das Ergebnis.
```
[1 2] [5 6]   [1·5+2·7  1·6+2·8]   [19 22]
[3 4]·[7 8] = [3·5+4·7  3·6+4·8] = [43 50]
```
Schickt man statt einem Bild einen **Batch** von `B` Bildern durch eine Schicht, wird aus
Matrix×Vektor ein Matrix×Matrix – die zusätzliche Spaltenachse ist der Batch. Das ist der
Grund, warum GPUs so gut passen: ein großes Matrixprodukt lässt sich massiv parallelisieren.

## KT3.5 – Transponieren, Einheitsmatrix, Achsen

- **Transponieren** `Aᵀ`: Zeilen und Spalten tauschen. `[[1,2,3]]ᵀ = [[1],[2],[3]]`. Taucht
  in Backpropagation ([KT2](KT2-backpropagation-herleitung.md), BP2) als `W ᵀ` auf.
- **Einheitsmatrix** `I`: Diagonale 1, sonst 0; `A·I = A` (das „Mal 1" der Matrizen).
- **Achsen (axis):** `axis=0` läuft über Zeilen (die Batch-Achse), `axis=1` über Spalten.
  `A.sum(axis=0)` summiert jede Spalte → ein Zeilenvektor. Viele Keras-Fehler sind in
  Wahrheit Achsen-Verwechslungen.

## KT3.6 – Broadcasting (das stille Arbeitspferd)

Oft will man zu jeder Zeile einer Matrix denselben Vektor addieren – den Bias. NumPy/TF
„dehnen" (broadcasten) die kleinere Form automatisch, ohne zu kopieren:
```
[[1,2,3],      [10,20,30]      [[11,22,33],
 [4,5,6]]  +   (wird auf    =   [14,25,36]]
               beide Zeilen
               angewandt)
```
Regel: Formen werden von rechts verglichen; eine Achse der Länge 1 (oder fehlend) wird
gedehnt. `z = W·x + b` nutzt genau das, wenn `x` ein Batch ist.

## KT3.7 – Normen und Abstände

Die **Länge** eines Vektors (L2-Norm) misst „wie groß":
```
‖v‖₂ = √(Σ vᵢ²)      ‖[3,4]‖ = √(9+16) = 5
```
Gewichtsnormen tauchen bei **Regularisierung** auf (große Gewichte bestrafen → gegen
Overfitting). Abstände (`‖a−b‖`) messen Ähnlichkeit – die Grundlage von Clustern und
k-nächste-Nachbarn.

## KT3.8 – `einsum`: ein Werkzeug für alles

Fast jede Tensoroperation lässt sich mit der Einstein-Summenkonvention schreiben:
```python
np.einsum('ij,j->i',  W, x)        # Matrix×Vektor
np.einsum('ik,kj->ij', A, B)       # Matrix×Matrix
np.einsum('bij,bjk->bik', A, B)    # Batch-Matrixprodukt
```
Die Buchstaben sind Achsennamen; wiederholte Buchstaben werden aufsummiert, die rechts vom
`->` bleiben stehen. Wer `einsum` liest, versteht jede Tensorgleichung – es ist die
präziseste Kurzschrift der Branche.

## KT3.9 – Von der Mathematik zur NPU

Die Brücke zu [T4](T4-npu-hardware.md): Unsere NPU rechnet **ein Skalarprodukt pro Aufruf**
(KT3.2). Eine Dense-Schicht (KT3.3) ist `m` solcher Aufrufe, eine Faltung
([KT4](KT4-faltung-im-detail.md)) viele. Die CPU orchestriert die Matrix aus
Skalarprodukten; die NPU beschleunigt den heißen Kern. Lineare Algebra ist damit nicht
abstrakt – sie ist die exakte Landkarte dessen, was auf welcher Hardware läuft.

> 🦣 **Die Lehre dieses Anhangs.** Vektor, Matrix, Tensor; Skalarprodukt, Matrix×Vektor,
> Matrix×Matrix; Transponieren und Broadcasting – das ist das gesamte Vokabular, mit dem ein
> neuronales Netz spricht. Alles Weitere sind Variationen über das **Skalarprodukt**, den
> einen Baustein, den unsere Hardware kann.
