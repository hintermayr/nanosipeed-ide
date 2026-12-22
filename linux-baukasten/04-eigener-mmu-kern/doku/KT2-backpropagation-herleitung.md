# KT2 – Backpropagation komplett hergeleitet

In [T0](T0-einfuehrung-tensorflow.md) und [T1](T1-modell-erstellen.md) haben wir
Backpropagation *benutzt* und an kleinen Beispielen gezeigt. Dieser Anhang leitet sie
**vollständig** her – mit Notation, den vier Grundgleichungen, der vektorisierten Form und
einem durchgerechneten Beispiel. Wer verstehen will, was `model.fit` unter der Haube tut,
findet hier das ganze Getriebe. (Für die NPU brauchen wir Backprop nicht in Hardware – aber
ohne sie gäbe es keine gelernten Gewichte, die wir quantisieren könnten.)

## KT2.1 – Notation

Wir betrachten ein Netz mit `L` Schichten. Für Schicht `ℓ`:

```
a^{ℓ-1}  Eingabe (= Aktivierung der Vorschicht; a^0 = x, der Netz-Eingang)
W^ℓ      Gewichtsmatrix  (Zeilen = Neuronen dieser Schicht, Spalten = Eingänge)
b^ℓ      Bias-Vektor
z^ℓ = W^ℓ·a^{ℓ-1} + b^ℓ        gewichtete Summe ("preactivation")
a^ℓ = φ(z^ℓ)                    Aktivierung
```

Am Ende steht eine **Verlustfunktion** `L(a^L, y)`, die die Netzausgabe `a^L` mit dem Ziel
`y` vergleicht. Ziel des Trainings: alle `W^ℓ, b^ℓ` so stellen, dass `L` minimal wird.

Der zentrale Hilfswert ist der **Fehler** einer Schicht:

```
δ^ℓ := ∂L / ∂z^ℓ        (wie stark wirkt eine kleine Änderung von z^ℓ auf den Verlust)
```

Hat man `δ^ℓ`, folgen die gesuchten Gradienten nach Gewichten und Bias fast geschenkt.

## KT2.2 – Die vier Grundgleichungen

Die gesamte Backpropagation steckt in vier Gleichungen. `⊙` ist das elementweise Produkt,
`φ'` die Ableitung der Aktivierung.

**(BP1) Fehler der Ausgabeschicht:**
```
δ^L = ∇_a L ⊙ φ'(z^L)
```
`∇_a L` ist, wie empfindlich der Verlust auf die Ausgabe reagiert. Für MSE
`L=½Σ(a^L−y)²` ist `∇_a L = (a^L − y)`. Für Softmax + Kreuzentropie vereinfacht sich der
ganze Ausdruck sogar zu `δ^L = a^L − y` (ein Grund, warum diese Kombination so beliebt ist).

**(BP2) Fehler zurückschieben:**
```
δ^ℓ = ((W^{ℓ+1})ᵀ · δ^{ℓ+1}) ⊙ φ'(z^ℓ)
```
Der Fehler der *nächsten* Schicht wird mit der transponierten Gewichtsmatrix „rückwärts"
durchs Netz propagiert – daher der Name. Das `⊙ φ'(z^ℓ)` dreht den eingehenden Fehler durch
die lokale Steigung der Aktivierung.

**(BP3) Gradient nach dem Bias:**
```
∂L / ∂b^ℓ = δ^ℓ
```

**(BP4) Gradient nach den Gewichten:**
```
∂L / ∂W^ℓ = δ^ℓ · (a^{ℓ-1})ᵀ      (äußeres Produkt)
```

Das war alles. Der ganze Rest ist Buchhaltung.

## KT2.3 – Woher (BP2) kommt (die Kettenregel im Kern)

Warum `δ^ℓ = ((W^{ℓ+1})ᵀ δ^{ℓ+1}) ⊙ φ'(z^ℓ)`? Eine kleine Änderung von `z^ℓ_j` wirkt auf
den Verlust nur über die `z^{ℓ+1}_k` der nächsten Schicht:

```
δ^ℓ_j = ∂L/∂z^ℓ_j = Σ_k ∂L/∂z^{ℓ+1}_k · ∂z^{ℓ+1}_k/∂z^ℓ_j
                  = Σ_k δ^{ℓ+1}_k · ∂z^{ℓ+1}_k/∂z^ℓ_j
```
Weil `z^{ℓ+1}_k = Σ_j W^{ℓ+1}_{kj} φ(z^ℓ_j) + b^{ℓ+1}_k`, ist
`∂z^{ℓ+1}_k/∂z^ℓ_j = W^{ℓ+1}_{kj} φ'(z^ℓ_j)`. Einsetzen und als Matrix schreiben gibt genau
(BP2). Das ist die *ganze* Mathematik – eine sorgfältig angewandte Kettenregel.

## KT2.4 – Der Algorithmus (ein Trainingsschritt)

```mermaid
flowchart TB
  F["Forward: z^ℓ, a^ℓ für ℓ=1..L speichern"]
  O["δ^L = ∇_a L ⊙ φ'(z^L)      (BP1)"]
  B["für ℓ=L-1..1:  δ^ℓ = (W^{ℓ+1}ᵀ δ^{ℓ+1}) ⊙ φ'(z^ℓ)   (BP2)"]
  G["Gradienten: ∂L/∂W^ℓ=δ^ℓ a^{ℓ-1}ᵀ (BP4),  ∂L/∂b^ℓ=δ^ℓ (BP3)"]
  U["Update: W^ℓ ← W^ℓ − η ∂L/∂W^ℓ ;  b^ℓ ← b^ℓ − η ∂L/∂b^ℓ"]
  F --> O --> B --> G --> U
```

Wichtig: Der **Forward Pass muss die Zwischenwerte `z^ℓ, a^ℓ` aufheben** – der Backward Pass
braucht sie. Das ist der Grund, warum Training viel mehr Speicher braucht als reine Inferenz
(und warum die NPU, die *nur* Inferenz macht, so viel kleiner sein darf).

## KT2.5 – Vollständiges Zahlenbeispiel (2→2→1)

Wir nehmen exakt das Netz aus [T0](T0-einfuehrung-tensorflow.md), T0.12, und schreiben es in
der `δ`-Notation, damit die Grundgleichungen sichtbar werden.

```
W1=[[0.1,0.2],[0.3,0.4]]  b1=[0,0]   W2=[0.5,0.6] b2=0
x=[1,2]  y=1  η=0.1  φ=ReLU  L=(a−y)²
```

**Forward (mit gespeicherten Zwischenwerten):**
```
z^1 = W1·x = [0.5, 1.1]          a^1 = ReLU(z^1) = [0.5, 1.1]
z^2 = W2·a^1 = 0.91              a^2 = z^2 = 0.91   (Ausgabeschicht linear)
L   = (0.91−1)² = 0.0081
```

**(BP1)** Ausgabeschicht (linear → `φ'=1`):
```
∇_a L = 2(a^2−y) = −0.18
δ^2   = −0.18
```

**(BP4)/(BP3)** Gradienten der Ausgabeschicht:
```
∂L/∂W2 = δ^2 · (a^1)ᵀ = −0.18·[0.5,1.1] = [−0.09, −0.198]
∂L/∂b2 = δ^2 = −0.18
```

**(BP2)** Fehler der verdeckten Schicht (ReLU, `z^1>0` → `φ'=1`):
```
W2ᵀ·δ^2 = [0.5,0.6]·(−0.18) = [−0.09, −0.108]
δ^1 = [−0.09, −0.108] ⊙ [1,1] = [−0.09, −0.108]
```

**(BP4)/(BP3)** Gradienten der verdeckten Schicht:
```
∂L/∂W1 = δ^1·xᵀ = [[−0.09,−0.18],[−0.108,−0.216]]
∂L/∂b1 = δ^1 = [−0.09, −0.108]
```

**Update** (`−η·Gradient`): identisch zu T0.12 – `W2←[0.509,0.6198]`,
`W1←[[0.109,0.218],[0.3108,0.4216]]`, und der neue Verlust `L'≈0.0038` ist kleiner. Die
`δ`-Notation macht nur sichtbar, dass `δ^1` *aus* `δ^2` entsteht – genau das „Rückwärts".

## KT2.6 – Gradient-Checking (die Probe aufs Exempel)

Woher weiß man, dass die analytischen Gradienten stimmen? Man vergleicht sie mit einer
**numerischen** Näherung (zentraler Differenzenquotient):

```python
def grad_check(f, w, eps=1e-5):
    g = np.zeros_like(w)
    for i in range(w.size):
        w0 = w.flat[i]
        w.flat[i] = w0 + eps; lp = f(w)
        w.flat[i] = w0 - eps; lm = f(w)
        w.flat[i] = w0
        g.flat[i] = (lp - lm) / (2*eps)      # ≈ ∂L/∂w_i
    return g
```

Stimmen analytische und numerische Gradienten auf ~1e-7 überein, ist die Backprop-Implementierung
korrekt. Genau diese Disziplin – zwei unabhängige Wege, die dasselbe liefern müssen – ist
dieselbe, mit der wir in [T5](T5-npu-treiber-cosim.md) die Hardware gegen numpy prüfen.

## KT2.7 – Warum tiefe Netze schwer zu trainieren waren

(BP2) multipliziert Fehler Schicht für Schicht mit `φ'(z)`. Bei **Sigmoid** ist `φ'≤0.25` –
über viele Schichten schrumpft der Fehler exponentiell: der **verschwindende Gradient**.
Tiefe Netze lernten darum früher kaum. Zwei Mittel halfen: **ReLU** (`φ'=1` im positiven
Bereich, kein Schrumpfen) und gute **Initialisierung** der Gewichte. Deshalb ist ReLU nicht
nur hardware-freundlich (T0.9), sondern auch der Grund, warum tiefe Netze überhaupt
trainierbar wurden.

> 🦣 **Die Lehre dieses Anhangs.** Backpropagation ist die Kettenregel, systematisch und
> rückwärts angewandt: ein Fehler `δ` je Schicht, vier kurze Gleichungen, und ein Forward
> Pass, der seine Zwischenwerte aufhebt. Das Training ist teuer (Speicher, Rechnen) – die
> *Inferenz* danach, die unsere NPU beschleunigt, ist dagegen schlank. Darum trainiert man auf
> dem PC und lässt nur das fertige, quantisierte Netz aufs Board.
