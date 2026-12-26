# KT22 – Modelle bewerten: Genauigkeit, Konfusion, Precision/Recall

„97 % Genauigkeit" klingt gut – aber was heißt das, und wann täuscht die Zahl? Dieser Anhang
erklärt die Maße, mit denen man ein Klassifikationsmodell ehrlich bewertet, mit Beispielen.

## KT22.1 – Genauigkeit (Accuracy) und ihre Falle

```
Accuracy = richtige Vorhersagen / alle Vorhersagen
```

Einfach und meist nützlich – aber **trügerisch bei unausgewogenen Daten**. Beispiel:
Erkennung einer seltenen Krankheit (1 % der Fälle). Ein Modell, das **immer „gesund"** sagt,
hat 99 % Accuracy – und ist völlig nutzlos. Darum reicht Accuracy allein nicht.

## KT22.2 – Die Konfusionsmatrix

Sie zeigt **was mit was verwechselt** wird. Für MNIST (10×10); hier ein 3-Klassen-Ausschnitt:

```
            vorhergesagt →
            "3"   "5"   "8"
echt "3"  [ 95    4     1 ]   ← 95 richtig, 4-mal als "5" verwechselt
echt "5"  [  6   88     6 ]
echt "8"  [  2    3    95 ]
```

Die **Diagonale** sind Treffer, alles daneben Fehler. Man liest sofort ab: `3↔5` und `5↔8`
werden verwechselt (ähnliche Formen) – genau die Paare, die auch Menschen schludrig schreiben.
Die Konfusionsmatrix sagt *wo* das Modell schwach ist, nicht nur *wie oft*.

## KT22.3 – Precision und Recall (pro Klasse)

Für eine Klasse (z. B. „8") betrachtet man vier Fälle:

```
            vorhergesagt "8"   vorhergesagt nicht "8"
echt "8"       TP (richtig+)       FN (verpasst)
echt nicht     FP (falscher Alarm) TN (richtig−)
```

```
Precision = TP / (TP + FP)   "wenn das Modell '8' sagt, wie oft stimmt's?"
Recall    = TP / (TP + FN)   "von allen echten '8', wie viele findet es?"
```

**Beispiel.** Von 100 echten „8" findet das Modell 95 (Recall 95 %); aber es ruft auch 10-mal
fälschlich „8" bei anderen Ziffern (FP=10), also Precision = 95/(95+10) = 90,5 %. Hohe Recall,
etwas niedrigere Precision – typisch.

## KT22.4 – Der F1-Wert

Precision und Recall stehen oft im Zielkonflikt (vorsichtiger → höhere Precision, weniger
Recall). Der **F1-Wert** fasst beide zusammen (harmonisches Mittel):

```
F1 = 2 · (Precision · Recall) / (Precision + Recall)
F1(0.905, 0.95) = 2·(0.905·0.95)/(0.905+0.95) = 0.927
```

F1 ist hoch nur, wenn **beide** hoch sind – ein guter Einzelwert bei unausgewogenen Klassen.

## KT22.5 – Train / Validierung / Test

Drei Datensätze, drei Rollen:

| Satz | wofür | sieht das Netz beim … |
|---|---|---|
| **Training** | Gewichte lernen | Training (ständig) |
| **Validierung** | Hyperparameter wählen, Overfitting messen | nach jeder Epoche (nicht lernend) |
| **Test** | **finale, ehrliche** Bewertung | **nie** während der Entwicklung |

Die goldene Regel: Der **Testsatz wird genau einmal am Ende** angeschaut. Wer anhand des
Testsatzes Hyperparameter wählt, „leakt" ihn ins Modell – und die Zahl wird optimistisch.

## KT22.6 – Was für die NPU-Demo zählt

Für unser MNIST-Beispiel ([T1](T1-modell-erstellen.md)) ist Accuracy auf dem Testsatz das
praktische Maß (die Klassen sind ungefähr ausgewogen). **Wichtiger** als der letzte
Prozentpunkt ist aber: Bleibt die Genauigkeit nach der INT8-Quantisierung erhalten? Das misst
man, indem man das `.tflite`-Modell auf demselben Testsatz auswertet und mit float vergleicht –
genau die Zeile aus [KT18.6](KT18-trainingsexperimente.md) (float 97,0 % → INT8 96,8 %).

> 🦣 **Die Lehre dieses Anhangs.** Accuracy ist ein guter Start, aber bei schiefen Daten
> trügerisch. Konfusionsmatrix zeigt *was* verwechselt wird, Precision/Recall/F1 bewerten pro
> Klasse, und der Testsatz bleibt bis zum Schluss unberührt. Fürs Projekt entscheidend: der
> Genauigkeitsverlust durch INT8 – und der ist bei gutem `rep_dataset` winzig.
