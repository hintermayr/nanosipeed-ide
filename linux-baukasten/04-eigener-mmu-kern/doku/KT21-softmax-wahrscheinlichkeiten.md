# KT21 – Softmax, Wahrscheinlichkeiten und Entscheidungen

Am Ende eines Klassifikationsnetzes stehen `K` rohe Zahlen (Logits). Dieser Anhang erklärt, wie
daraus Wahrscheinlichkeiten werden (Softmax), warum man sie zum *Trainieren* braucht, aber zum
*Entscheiden* oft nicht – und was das für unsere NPU bedeutet.

## KT21.1 – Logits sind noch keine Wahrscheinlichkeiten

Die letzte Dense-Schicht liefert Logits wie `[−2.1, 0.4, 8.7, …]` – beliebige reelle Zahlen,
„je größer, desto sicherer". Aber sie summieren sich nicht zu 1 und können negativ sein. Zum
Interpretieren als Wahrscheinlichkeit braucht es die **Softmax**:

```
softmax(z)_i = e^{z_i} / Σ_j e^{z_j}
```

Das macht drei Dinge: `e^{…}` ist immer positiv, das Teilen durch die Summe normiert auf 1, und
große Logits werden exponentiell betont.

## KT21.2 – Worked Example

```
Logits z = [1.0, 2.0, 4.0]
e^z      = [2.718, 7.389, 54.598]
Summe    = 64.705
softmax  = [0.042, 0.114, 0.844]   (summiert zu 1.0 ✔)
```

Die Klasse mit Logit 4.0 bekommt 84 % – obwohl ihr Logit nur doppelt so groß ist wie der
nächste. Das Exponential „spreizt": Kleine Logit-Unterschiede werden zu klaren
Wahrscheinlichkeits-Unterschieden.

## KT21.3 – Der numerische Trick (Überlauf vermeiden)

`e^{z}` läuft für große `z` über. Darum zieht man vorher das Maximum ab (ändert das Ergebnis
nicht):

```
softmax(z)_i = e^{z_i − max(z)} / Σ_j e^{z_j − max(z)}
```

Mit `max(z)=4` aus dem Beispiel: `e^{1−4}, e^{2−4}, e^{4−4} = e^{−3}, e^{−2}, e^0` – alle ≤ 1,
kein Überlauf. TensorFlow macht das intern; darum trainiert man mit `from_logits=True` und
überlässt softmax der Loss-Funktion ([T1.5](T1-modell-erstellen.md)).

## KT21.4 – Warum Softmax + Kreuzentropie ein Traumpaar sind

Die Kreuzentropie ([T0.10](T0-einfuehrung-tensorflow.md)) auf Softmax-Ausgaben hat eine
wunderschöne Ableitung:

```
∂L/∂z_i = softmax(z)_i − y_i     (Vorhersage minus Wahrheit)
```

Das ist genau der Fehler `δ^L` aus [KT2](KT2-backpropagation-herleitung.md) – ohne jede
Verkomplizierung. Deshalb ist diese Kombination der Standard für Klassifikation: Der Gradient
ist einfach „wie weit daneben", direkt verwendbar.

## KT21.5 – Zum Entscheiden reicht Argmax

Will man nur die **Klasse** wissen (nicht die Wahrscheinlichkeit), braucht man Softmax gar
nicht: `argmax(Logits) = argmax(softmax(Logits))`, weil Softmax **monoton** ist (größter Logit
→ größte Wahrscheinlichkeit). Darum rechnet unsere Inferenz auf dem Board nur `argmax` über die
INT8-Logits ([KT11](KT11-mnist-bild-end-to-end.md)) – kein `e^{…}`, keine Division, kein
Fließkomma. Softmax braucht man nur, wenn man die **Konfidenz** anzeigen oder einen
Schwellwert („nur sicher genug") setzen will.

## KT21.6 – Was das für die NPU heißt

| Operation | wo | warum |
|---|---|---|
| Logits (Punktprodukte) | **NPU** | das Rechenintensive |
| Argmax | CPU | nur Vergleiche, kein Punktprodukt |
| Softmax (optional) | CPU, in float | `e^{…}` ist keine INT8-Operation |

Softmax auf der NPU zu bauen wäre teuer (Exponential-Tabellen) und unnötig – für die
*Entscheidung* genügt der größte Logit. Das ist dieselbe Arbeitsteilung wie bei ReLU und
Pooling: Die NPU macht Punktprodukte, die CPU den Rest.

> 🦣 **Die Lehre dieses Anhangs.** Softmax verwandelt Logits in Wahrscheinlichkeiten und macht
> zusammen mit der Kreuzentropie das Training besonders sauber (`Fehler = Vorhersage − Wahrheit`).
> Zum bloßen *Entscheiden* aber genügt `argmax` – weshalb unsere Hardware sich die teure
> Exponentialfunktion spart.
