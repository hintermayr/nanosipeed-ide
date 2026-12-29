# KT22 – Evaluating Models: Accuracy, Confusion, Precision/Recall

"97 % accuracy" sounds good – but what does that mean, and when does the number deceive? This appendix
explains the measures with which you evaluate a classification model honestly, with examples.

## KT22.1 – Accuracy and Its Trap

```
Accuracy = richtige Vorhersagen / alle Vorhersagen
```

Simple and usually useful – but **deceptive on imbalanced data**. Example:
detecting a rare disease (1 % of cases). A model that **always says "healthy"**
has 99 % accuracy – and is completely useless. That is why accuracy alone is not enough.

## KT22.2 – The Confusion Matrix

It shows **what gets confused with what**. For MNIST (10×10); here a 3-class excerpt:

```
            vorhergesagt →
            "3"   "5"   "8"
echt "3"  [ 95    4     1 ]   ← 95 richtig, 4-mal als "5" verwechselt
echt "5"  [  6   88     6 ]
echt "8"  [  2    3    95 ]
```

The **diagonal** are hits, everything off it errors. You read off immediately: `3↔5` and `5↔8`
get confused (similar shapes) – exactly the pairs that humans too write sloppily.
The confusion matrix says *where* the model is weak, not just *how often*.

## KT22.3 – Precision and Recall (per Class)

For one class (e.g. "8") you consider four cases:

```
            vorhergesagt "8"   vorhergesagt nicht "8"
echt "8"       TP (richtig+)       FN (verpasst)
echt nicht     FP (falscher Alarm) TN (richtig−)
```

```
Precision = TP / (TP + FP)   "wenn das Modell '8' sagt, wie oft stimmt's?"
Recall    = TP / (TP + FN)   "von allen echten '8', wie viele findet es?"
```

**Example.** Of 100 real "8", the model finds 95 (recall 95 %); but it also calls "8" 10 times
falsely on other digits (FP=10), so precision = 95/(95+10) = 90.5 %. High recall,
somewhat lower precision – typical.

## KT22.4 – The F1 Score

Precision and recall are often in conflict (more cautious → higher precision, less
recall). The **F1 score** combines both (harmonic mean):

```
F1 = 2 · (Precision · Recall) / (Precision + Recall)
F1(0.905, 0.95) = 2·(0.905·0.95)/(0.905+0.95) = 0.927
```

F1 is high only when **both** are high – a good single value for imbalanced classes.

## KT22.5 – Train / Validation / Test

Three datasets, three roles:

| Set | for what | the network sees it during … |
|---|---|---|
| **Training** | learning the weights | training (constantly) |
| **Validation** | choosing hyperparameters, measuring overfitting | after each epoch (not learning) |
| **Test** | **final, honest** evaluation | **never** during development |

The golden rule: the **test set is looked at exactly once at the end**. Whoever chooses
hyperparameters based on the test set "leaks" it into the model – and the number becomes optimistic.

## KT22.6 – What Counts for the NPU Demo

For our MNIST example ([T1](T1-modell-erstellen.md)), accuracy on the test set is the
practical measure (the classes are roughly balanced). **More important** than the last
percentage point, however, is: does the accuracy stay intact after INT8 quantization? You measure that
by evaluating the `.tflite` model on the same test set and comparing it with float –
exactly the line from [KT18.6](KT18-trainingsexperimente.md) (float 97.0 % → INT8 96.8 %).

> 🦣 **The lesson of this appendix.** Accuracy is a good start, but on skewed data
> deceptive. The confusion matrix shows *what* gets confused, precision/recall/F1 evaluate per
> class, and the test set stays untouched until the very end. Decisive for the project: the
> accuracy loss through INT8 – and that is tiny with a good `rep_dataset`.
