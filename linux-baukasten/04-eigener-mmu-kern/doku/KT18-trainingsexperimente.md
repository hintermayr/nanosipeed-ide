# KT18 – Trainingsexperimente: Parameter verstehen durch Messen

Theorie ([T0](T0-einfuehrung-tensorflow.md), [T1](T1-modell-erstellen.md)) sagt, *was* die
Stellschrauben tun. Dieser Anhang zeigt an systematischen Experimenten auf MNIST, *wie stark*
und *in welche Richtung* – und wie man die Ergebnisse liest. (Die Zahlen sind typische Werte
für unser Mini-CNN; eigene Läufe schwanken ein paar Zehntel.)

## KT18.1 – Lernrate (das wichtigste Hyperparameter)

Fünf Epochen, nur `learning_rate` variiert:

| Lernrate | Verhalten | Test-Genauigkeit |
|---|---|---|
| `1e-1` | springt, Loss zackig, teils `NaN` | ~11 % (Zufall) |
| `1e-2` | schnell, aber unruhig | ~96,5 % |
| **`1e-3`** | **stabil, guter Standard** | **~97,0 %** |
| `1e-4` | sehr langsam, in 5 Epochen nicht fertig | ~93 % |

**Lesart:** Zu groß → das Verfahren „überspringt" das Tal und divergiert (siehe
[T0.11](T0-einfuehrung-tensorflow.md)). Zu klein → es kriecht. `1e-3` mit Adam ist der robuste
Startpunkt – darum unser Default.

## KT18.2 – Batch-Größe

| Batch | Schritte/Epoche | Zeit/Epoche | Test-Genauigkeit |
|---|---|---|---|
| 16 | 3750 | langsam (viele Updates) | ~97,1 % |
| 128 | 469 | mittel | ~97,0 % |
| 1024 | 59 | schnell | ~96,2 % |

**Lesart:** Kleine Batches → mehr, rauschigere Updates (manchmal minimal besser, aber
langsam). Große Batches → glatte, schnelle Updates, aber bei fixer Epochenzahl etwas schlechter
(weniger Updates insgesamt). 128 ist ein guter Kompromiss.

## KT18.3 – Epochen und Overfitting

| Epochen | Train-Genauigkeit | Val-Genauigkeit | Diagnose |
|---|---|---|---|
| 1 | 82 % | 93 % | noch am Lernen |
| 5 | 96,6 % | 97,0 % | gesund (beide nah) |
| 50 (ohne Regularisierung) | 99,9 % | 97,2 % | **Overfitting** (Lücke wächst) |
| 50 (+Dropout+EarlyStopping) | 98,5 % | 98,3 % | gesund, stoppt bei ~15 |

**Lesart:** Die **Lücke** zwischen Train und Val ist der Overfitting-Melder
([T1.8](T1-modell-erstellen.md)). Mehr Epochen helfen nur mit Regularisierung;
EarlyStopping spart den Rest.

## KT18.4 – Architektur-Ablation

Bausteine einzeln weglassen zeigt, was sie bringen:

| Variante | Test-Genauigkeit | Kommentar |
|---|---|---|
| volles Mini-CNN | 97,0 % | Referenz |
| ohne 2. Conv (nur Conv→Dense) | 95,1 % | zweite Schicht lernt komplexere Muster |
| ReLU → keine Aktivierung (linear) | 92,3 % | ohne Nichtlinearität nur „lineares" Netz |
| ReLU → Sigmoid | 96,4 % | trainiert langsamer (verschw. Gradient, [KT2.7](KT2-backpropagation-herleitung.md)) |
| Dense(10) direkt auf Pixel (kein Conv) | 92,4 % | reine Logistik, kein Ortsbezug |

**Lesart:** Jeder Baustein zahlt sich messbar aus – und ReLU statt „linear" ist der größte
Einzelsprung. Das ist [T0.8](T0-einfuehrung-tensorflow.md) (XOR braucht Nichtlinearität) in
Zahlen.

## KT18.5 – Augmentation und Dropout

| Setup | Test-Genauigkeit | bei verrauschten Testbildern |
|---|---|---|
| nichts | 97,0 % | 88 % |
| + Dropout(0.25) | 97,2 % | 90 % |
| + Augmentation (Rotation/Zoom) | 97,1 % | **94 %** |

**Lesart:** Auf sauberem MNIST bringen beide wenig – aber auf **gestörten** Daten deutlich mehr
Robustheit. Regularisierung zahlt sich dort aus, wo die Testwelt nicht so brav ist wie der
Trainingssatz.

## KT18.6 – Der Preis der Quantisierung

Der für diesen Band wichtigste Versuch – was kostet INT8?

| Modell | Genauigkeit | Größe |
|---|---|---|
| float32 (Keras) | 97,0 % | 17 KB (4266×4 B) |
| INT8 (TFLite, full-integer) | ~96,8 % | ~4,3 KB |
| INT8, schlechtes `rep_dataset` | ~84 % | ~4,3 KB |

**Lesart:** Mit gutem repräsentativem Datensatz kostet INT8 fast nichts (−0,2 %) bei 4×
kleinerem Modell – der ganze Grund, warum sich die NPU lohnt
([T2](T2-tflite-int8-quantisierung.md)). Mit **schlechtem** `rep_dataset` bricht die
Genauigkeit ein (falsche Aktivierungs-Skalen → Sättigung). Die Zutat „echte Beispieldaten" ist
nicht optional.

## KT18.7 – Wie man Experimente führt

```mermaid
flowchart LR
  H["Hypothese<br/>'größere LR → schneller?'"] --> E["EINE Variable ändern"]
  E --> M["messen (Test-Genauigkeit,<br/>Lernkurve)"]
  M --> V["vergleichen zur Referenz"]
  V --> H
```

Die Regel: **immer nur eine Variable** auf einmal ändern, sonst weiß man nicht, was gewirkt
hat. Lernkurven (`history.history`) mitschreiben, Test-Genauigkeit auf *ungesehenen* Daten
messen, und reproduzierbar seeden. Das ist dieselbe Disziplin wie beim bit-genauen
Hardware-Test – nur dass hier Genauigkeit statt Prüfsummen die Messgröße ist.

> 🦣 **Die Lehre dieses Anhangs.** Hyperparameter versteht man nicht durch Lesen, sondern durch
> Messen: Lernrate dominiert, Regularisierung zahlt sich bei gestörten Daten aus, jeder
> Architektur-Baustein bringt messbar etwas – und INT8 kostet fast nichts, *wenn* der
> repräsentative Datensatz stimmt. Eine Variable, ein Lauf, ein Vergleich.
