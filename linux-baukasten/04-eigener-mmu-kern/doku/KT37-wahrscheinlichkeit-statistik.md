# KT37 – Wahrscheinlichkeit und Statistik fürs ML

Maschinelles Lernen ist angewandte Statistik. Dieser Anhang gibt das Minimum, das man braucht,
um Loss-Funktionen, Softmax und Modellbewertung wirklich zu verstehen – mit Beispielen, ohne
Formalismus-Overkill.

## KT37.1 – Wahrscheinlichkeit als Zahl zwischen 0 und 1

Eine Wahrscheinlichkeit `p` sagt, wie sicher ein Ereignis ist: `0` unmöglich, `1` sicher. Über
alle sich ausschließenden Ausgänge summieren sie zu 1. Die Softmax-Ausgabe eines Netzes ist
genau so eine **Verteilung** über die Klassen:

```
p = [0.02, 0.95, 0.03]   → Klasse 1 mit 95 % sehr wahrscheinlich; Summe = 1.00
```

## KT37.2 – Mittelwert und Varianz

Für einen Datensatz `x₁…xₙ`:

```
Mittelwert  μ = (1/n) Σ xᵢ                "wo liegt das Zentrum?"
Varianz     σ² = (1/n) Σ (xᵢ − μ)²        "wie breit streut es?"
Std.abw.    σ = √σ²
```

**Beispiel.** `x=[2,4,4,4,5,5,7,9]`: `μ=5`, `σ²=((9+1+1+1+0+0+4+16)/8)=4`, `σ=2`. Diese beiden
Zahlen stecken in der **Standardisierung** ([KT31.2](KT31-datenvorverarbeitung.md),
`x'=(x−μ)/σ`) und in der Batch-Normalisierung.

## KT37.3 – Bedingte Wahrscheinlichkeit und Klassifikation

Ein Klassifikator schätzt `P(Klasse | Eingabe)` – „wie wahrscheinlich ist Ziffer *k*, *gegeben*
dieses Bild?". Die Softmax-Ausgabe ist genau diese bedingte Verteilung. Argmax wählt das
wahrscheinlichste `k` ([KT21](KT21-softmax-wahrscheinlichkeiten.md)).

## KT37.4 – Entropie: Unsicherheit messen

```
H(p) = − Σ pᵢ · log pᵢ
```

Entropie ist maximal bei Gleichverteilung (alles gleich unsicher), minimal (0) bei Sicherheit:

```
H([0.5, 0.5]) = −2·(0.5·log 0.5) = 0.693   (maximal unsicher, 2 Klassen)
H([0.99,0.01]) = −(0.99·log0.99 + 0.01·log0.01) = 0.056   (fast sicher)
H([1, 0])     = 0                          (völlig sicher)
```

Ein selbstsicheres Netz hat niedrige Ausgabe-Entropie; ein zögerndes hohe.

## KT37.5 – Kreuzentropie: zwei Verteilungen vergleichen

Die **Kreuzentropie** misst, wie weit die Netz-Verteilung `q` von der Wahrheit `p` entfernt ist:

```
H(p, q) = − Σ pᵢ · log qᵢ
```

Bei Klassifikation ist `p` ein One-Hot (die wahre Klasse hat 1, der Rest 0), also bleibt nur
`−log q_richtig` – der Loss aus [T0.10](T0-einfuehrung-tensorflow.md). Gibt das Netz der
richtigen Klasse 99 %, ist der Loss `−log 0.99 ≈ 0.01`; gibt es nur 1 %, `−log 0.01 ≈ 4.6`. So
bestraft Kreuzentropie **selbstsichere Fehler** am härtesten – genau das, was man will.

## KT37.6 – Warum MSE für Regression, Kreuzentropie für Klassifikation

- **Regression** sagt eine *Zahl* voraus (Temperatur). Fehler ist „wie weit daneben" →
  quadratischer Abstand (**MSE**) passt: große Fehler zählen überproportional.
- **Klassifikation** sagt eine *Verteilung* voraus. Fehler ist „falsche Wahrscheinlichkeit" →
  **Kreuzentropie** passt, und ihr Gradient mit Softmax ist besonders einfach
  (`Vorhersage − Wahrheit`, [KT21.4](KT21-softmax-wahrscheinlichkeiten.md)).

Den Loss zur Aufgabe passend zu wählen, ist keine Formsache – ein MSE auf Klassifikation lernt
viel schlechter.

## KT37.7 – Das Gesetz der großen Zahlen (warum Quantisierung überlebt)

Einzelne Quantisierungsfehler sind zufällig verteilt (mal zu hoch, mal zu tief, ~halbe Stufe,
[T2.2](T2-tflite-int8-quantisierung.md)). In einem Punktprodukt über `N` Summanden mitteln sich
unkorrelierte Fehler teilweise weg – der relative Gesamtfehler sinkt grob mit `1/√N`. Darum
verliert ein Netz durch INT8 nur ~0,2 % Genauigkeit ([KT18.6](KT18-trainingsexperimente.md)):
Statistik rettet die Präzision, wo die einzelne Zahl ungenau ist.

> 🦣 **Die Lehre dieses Anhangs.** Ein bisschen Statistik erklärt das ganze „Warum": Softmax ist
> eine bedingte Verteilung, Kreuzentropie misst ihren Abstand zur Wahrheit (und bestraft
> selbstsichere Fehler), und das Gesetz der großen Zahlen ist der Grund, warum INT8-Rundung im
> Mittel kaum schadet. ML ist angewandte Wahrscheinlichkeit – und die ist zum Glück
> handhabbar.
