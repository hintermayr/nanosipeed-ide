# KT41 – Von MNIST zu schwereren Aufgaben

MNIST ist absichtlich einfach. Dieser Anhang zeigt, was sich ändert, wenn man schwerere
Standard-Aufgaben angeht – Fashion-MNIST, CIFAR-10 – und ob und wie sie noch auf eine kleine NPU
passen.

## KT41.1 – Fashion-MNIST: gleiches Format, mehr Verwechslung

Fashion-MNIST hat dasselbe Format (28×28 grau, 10 Klassen), aber statt Ziffern zehn
Kleidungsstücke (T-Shirt, Hose, Pullover, Kleid, …). Technisch ändert sich **nichts** – dieselbe
Architektur, derselbe Code. Nur:

- Die Genauigkeit sinkt (unser Mini-CNN: ~88–90 % statt 97 %), weil Pullover/Mantel/Hemd
  schwerer zu trennen sind als klare Ziffern.
- Die Konfusionsmatrix ([KT33](KT33-konfusionsmatrix-analyse.md)) zeigt andere Paare
  (Pullover↔Mantel statt 4↔9).

**Lehre:** Dieselbe NPU, dasselbe Modell – nur die Daten sind schwerer. Ein guter Testfall, um
die Pipeline zu üben, ohne etwas umzubauen.

## KT41.2 – CIFAR-10: Farbe und mehr Struktur

CIFAR-10 ist der nächste Sprung: 32×32 **Farbbilder** (3 Kanäle), 10 Klassen (Flugzeug, Auto,
Vogel, …). Jetzt ändert sich echt etwas:

- **3 Eingangskanäle** statt 1 → die erste Conv-Schicht hat 3× mehr Gewichte pro Filter.
- Mehr Struktur → man braucht mehr Filter und tiefere Netze (~95 % erreicht man erst mit
  deutlich größeren Netzen).
- Ein brauchbares CIFAR-Netz hat schnell **Hunderttausende** Parameter – zu viel für den
  On-Chip-Speicher.

```
MNIST-Mini-CNN:    4.266 Parameter   → passt bequem
CIFAR-brauchbar:   ~200.000+         → passt NICHT mehr komplett on-chip
```

**Lehre:** Ab CIFAR muss man Modell *und* Hardware ehrlich abwägen – kleinere Architekturen
(Depthwise-separable, [KT38](KT38-effiziente-architekturen.md)), Gewichte nachladen, oder die
Aufgabe zuschneiden.

## KT41.3 – Was mit der Schwierigkeit wächst

| Aufgabe | Eingabe | Kanäle | typ. Parameter | NPU-tauglich? |
|---|---|---|---|---|
| MNIST | 28×28 | 1 | ~5k | ✅ bequem |
| Fashion-MNIST | 28×28 | 1 | ~5k | ✅ bequem |
| CIFAR-10 | 32×32 | 3 | ~200k+ | ⚠️ nur klein/separable |
| ImageNet | 224×224 | 3 | Millionen | ❌ Cloud/großer Chip |

Je größer Eingabe, Kanäle und Klassenzahl, desto mehr Parameter und Rechnung. Die Mammut-NPU
bleibt im MNIST/Fashion-Bereich souverän, schafft kleine CIFAR-Netze mit Mühe, und ImageNet ist
klar außerhalb – das ist der ehrliche Rahmen.

## KT41.4 – Mehrkanal-Eingabe: der eine Code-Unterschied

Von grau (1 Kanal) auf Farbe (3 Kanäle) ändert sich im NPU-Weg genau eine Sache: Das
Punktprodukt der ersten Conv-Schicht läuft über `K·K·3` statt `K·K·1` Werte. Das `im2col`
schneidet entsprechend tiefere Patches:

```c
int len = K*K*Cin;          // Cin=3 statt 1 → längeres Punktprodukt
// alles andere (npu_cell, Requant, ReLU) bleibt identisch
```

Die NPU selbst merkt davon nichts – sie rechnet ein längeres Punktprodukt (mehr `NCHUNK`), fertig.
Das zeigt, wie allgemein der Mechanismus ist ([KT4.4](KT4-faltung-im-detail.md)).

## KT41.5 – Die Strategie für schwerere Aufgaben

1. **Erst messen, ob's passt:** Parameterzahl × 1 Byte ≤ On-Chip-Speicher?
2. **Architektur verschlanken:** Depthwise-separable, weniger/kleinere Schichten
   ([KT38](KT38-effiziente-architekturen.md)).
3. **Aufgabe zuschneiden:** Statt „erkenne alles" lieber „erkenne diese 4 Dinge gut".
4. **Nachladen in Kauf nehmen:** Passt es gar nicht on-chip, Gewichte aus dem SDRAM streamen –
   langsamer, aber möglich.

Für die typischen Edge-Aufgaben ([KT39](KT39-ki-am-rand.md)) reicht Stufe 1–3 fast immer.

> 🦣 **Die Lehre dieses Anhangs.** MNIST → Fashion-MNIST ändert nur die Daten (gleiche Hardware,
> gleiche Genauigkeits-Mechanik). CIFAR bringt Farbe und Größe – ab hier zählt das
> Modell-/Hardware-Budget. Die NPU bleibt im kleinen, scharf zugeschnittenen Bereich stark; die
> Kunst ist, die Aufgabe dorthin zu bringen.
