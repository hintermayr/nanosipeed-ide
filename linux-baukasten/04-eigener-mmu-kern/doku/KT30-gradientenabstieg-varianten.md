# KT30 – Gradientenabstieg-Varianten im Detail

[T0.11](T0-einfuehrung-tensorflow.md) nennt SGD, Momentum und Adam. Dieser Anhang rechnet sie
aus – mit Formeln und einem kleinen Zahlenbeispiel, damit klar wird, *warum* Adam fast immer
gewinnt.

## KT30.1 – SGD: der nackte Schritt

```
w ← w − η · g          (g = Gradient, η = Lernrate)
```

Einfach, aber zwei Schwächen: In engen, gekrümmten „Tälern" zickzackt es; und eine feste
Lernrate `η` passt selten für alle Gewichte gleichzeitig.

**Beispiel.** `w=1.0`, `g=0.5`, `η=0.1`: `w ← 1.0 − 0.05 = 0.95`.

## KT30.2 – Momentum: Schwung mitnehmen

```
v ← β·v + g            (β≈0.9, gleitender Mittelwert der Gradienten)
w ← w − η·v
```

Die „Geschwindigkeit" `v` sammelt die bisherige Richtung. In einem Tal mit konsistentem Gefälle
beschleunigt das; über kleine Dellen rollt es hinweg. Das dämpft das Zickzack von reinem SGD.

**Beispiel** (drei Schritte, `g` konstant 0.5, β=0.9, η=0.1):
```
v1 = 0.9·0 + 0.5 = 0.5   → Schritt 0.05
v2 = 0.9·0.5 + 0.5 = 0.95 → Schritt 0.095  (schneller!)
v3 = 0.9·0.95 + 0.5 = 1.355 → Schritt 0.136
```
Bei gleichbleibendem Gradienten wird der Schritt immer größer – der „Schwung".

## KT30.3 – RMSprop: pro Gewicht skalieren

```
s ← ρ·s + (1−ρ)·g²     (gleitender Mittelwert der Gradient-Quadrate)
w ← w − η · g / (√s + ε)
```

`s` misst, wie *stark* ein Gewicht typischerweise schwankt. Dividiert man durch `√s`, bekommen
unruhige Gewichte kleine, ruhige Gewichte große Schritte – jede Richtung ihre eigene, passende
Lernrate.

## KT30.4 – Adam: Momentum + RMSprop

Adam kombiniert beides – gleitender Mittelwert des Gradienten (`m`, wie Momentum) **und** seiner
Quadrate (`v`, wie RMSprop), plus eine Bias-Korrektur für die ersten Schritte:

```
m ← β1·m + (1−β1)·g            (β1≈0.9)
v ← β2·v + (1−β2)·g²           (β2≈0.999)
m̂ = m / (1−β1ᵗ) ,  v̂ = v / (1−β2ᵗ)     (Korrektur, t = Schrittnummer)
w ← w − η · m̂ / (√v̂ + ε)
```

Das Ergebnis: Richtung *und* Schrittweite werden pro Gewicht automatisch geregelt. Darum
funktioniert Adam mit dem Standard-`η=1e-3` fast immer „einfach so" – der Grund, warum wir ihn in
[T1.5](T1-modell-erstellen.md) nehmen.

## KT30.5 – Vergleich an der Lernkurve

```
Verlust ↓
  |  *            SGD:      langsam, zickzack
  |   \ *         Momentum: schneller, glatter
  |    \ \*       Adam:     am schnellsten + stabil ins Tal
  |     \_\_*___
  +------------------ Epoche
```

In [KT18.1](KT18-trainingsexperimente.md) steht das in Zahlen: Mit Adam und `1e-3` erreicht
unser Mini-CNN in 5 Epochen ~97 %, wo reines SGD mehr Epochen und Feintuning bräuchte.

## KT30.6 – Lernraten-Planung (Scheduling)

Oft senkt man `η` im Lauf des Trainings – groß starten (schnell vorankommen), klein enden (fein
einrasten):

```python
tf.keras.callbacks.LearningRateScheduler(lambda e: 1e-3 * 0.9**e)   # je Epoche ×0.9
tf.keras.callbacks.ReduceLROnPlateau(factor=0.5, patience=2)        # halbieren bei Stillstand
```

Das holt oft den letzten Genauigkeits-Prozentpunkt – ohne das Risiko, mit zu großem `η` am Ende
aus dem Tal zu springen.

## KT30.7 – Warum das für die NPU irrelevant ist (aber trotzdem wichtig)

All diese Optimierung passiert **beim Training am PC**. Auf dem Board läuft nur die *fertige*
Inferenz – kein Gradient, kein Optimizer, kein `η`. Trotzdem lohnt das Verständnis: Ohne guten
Optimizer gäbe es keine guten Gewichte, die man quantisieren und auf die NPU bringen könnte. Die
Qualität des Board-Ergebnisses beginnt bei Adam.

> 🦣 **Die Lehre dieses Anhangs.** Vom nackten SGD-Schritt zu Adam ist es ein kurzer Weg: Momentum
> gibt Schwung, RMSprop skaliert pro Gewicht, Adam vereint beides mit Bias-Korrektur. Darum ist
> Adam der bequeme Standard – und darum lernt unser Netz in wenigen Epochen die Gewichte, die
> später bit-genau auf der NPU rechnen.
