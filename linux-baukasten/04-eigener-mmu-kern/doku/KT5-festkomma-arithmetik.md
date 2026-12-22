# KT5 – Festkomma-Arithmetik von Grund auf

Die Requantisierung aus [T2](T2-tflite-int8-quantisierung.md) ersetzt eine
Fließkomma-Multiplikation durch „Ganzzahl mal Festkomma-Konstante, dann Shift". Dieser Anhang
baut das Verständnis dafür von unten auf: Binärbrüche, das Q-Format, Multiplikation,
Rundung, Überlauf – und leitet den gemmlowp-Trick aus ersten Prinzipien her.

## KT5.1 – Binärbrüche

Nachkommastellen im Binärsystem sind negative Zweierpotenzen:
```
0.101₂ = 1·2⁻¹ + 0·2⁻² + 1·2⁻³ = 0.5 + 0 + 0.125 = 0.625
```
Mit `n` Nachkommabits kann man Vielfache von `2⁻ⁿ` exakt darstellen – aber nur die. `0.1`
(dezimal) ist binär periodisch und damit **nie** exakt (derselbe Grund, warum `0.1+0.2≠0.3`
in float). Festkomma umgeht das, indem es eine **feste** Anzahl Nachkommabits wählt und alles
als Ganzzahl behandelt.

## KT5.2 – Das Q-Format

Ein Festkommawert `Qm.n` hat `m` Vorkomma- und `n` Nachkommabits. Man **speichert eine
Ganzzahl** `X` und **meint** den Wert `X·2⁻ⁿ`:
```
Q4.4 (8 Bit):  X = 0b0011_0100 = 52  →  Wert = 52 / 2⁴ = 52/16 = 3.25
```
Die **Skala** `2⁻ⁿ` ist genau das, was in [T2](T2-tflite-int8-quantisierung.md) der `Scale S`
war – nur dort beliebig (ein float), hier eine Zweierpotenz. Gemmlowps Multiplikator `M0q`
ist nichts anderes als eine `Q0.31`-Zahl: 31 Nachkommabits, Wertebereich `[0.5, 1)`.

## KT5.3 – Rechnen im Q-Format

**Addition** zweier `Qm.n` ist einfach Ganzzahl-Addition (gleiche Skala):
```
3.25 + 1.5 in Q4.4:  52 + 24 = 76  →  76/16 = 4.75  ✔
```

**Multiplikation** verdoppelt die Nachkommabits – man muss **zurückskalieren**:
```
(X·2⁻ⁿ)·(Y·2⁻ⁿ) = (X·Y)·2⁻²ⁿ
3.25 · 1.5 in Q4.4:  52 · 24 = 1248  = Q8.8-Wert 1248/256 = 4.875  ✔
zurück auf Q4.4:  1248 >> 4 = 78  →  78/16 = 4.875  ✔
```
**Genau das ist der Kern der Requantisierung:** Der INT32-Akkumulator (eine Ganzzahl in der
Skala `S_in·S_w`) wird mit `M0q` (einer `Q0.31`-Zahl) multipliziert und dann um die passende
Bitzahl zurückgeschoben, bis er in der Ausgabeskala `S_out` liegt.

## KT5.4 – Zweierkomplement und arithmetischer Shift

Negative Zahlen stehen im **Zweierkomplement**: Das oberste Bit ist das Vorzeichen, `−x`
ergibt sich aus „alle Bits kippen, +1".
```
8-Bit:  −5 = ~00000101 + 1 = 11111010 + 1 = 11111011 = 0xFB
```
Ein **arithmetischer** Rechts-Shift (`>>>` in Verilog, `>>` bei signed C) füllt mit dem
Vorzeichenbit auf – er teilt durch `2ᵏ` **gegen minus unendlich** gerundet:
```
−8 >>> 1 = 11111000 >>> 1 = 11111100 = −4   ✔
−7 >>> 1 = 11111001 >>> 1 = 11111100 = −4   (nicht −3! rundet abwärts)
```
Diese „Rundung nach unten" ist der Grund, warum gemmlowp **nicht** einfach schiebt, sondern
`RoundingDivideByPOT` mit einer Schwelle benutzt (KT5.6) – sonst entstünde ein systematischer
Bias.

## KT5.5 – Rundung und Überlauf

**Rundungsarten:**
- *Truncation* (abschneiden): schnell, aber verzerrt (immer Richtung 0 oder −∞).
- *Round half up*: `+0.5` dann abschneiden – kippt bei `.5` immer nach oben.
- *Round half to even* („Banker"): `.5` zur geraden Zahl – kein Bias über viele Werte.
- gemmlowp nutzt **round half away from zero** mit Vorzeichenkorrektur (symmetrisch).

**Überlauf:** Ergebnisse, die nicht in die Zielbreite passen. Zwei Antworten:
- *Wrap* (modulo): `127 + 1 = −128` in INT8 – katastrophal für ein Netz.
- *Saturation* (klemmen): `127 + 1 = 127` – das Richtige. Darum endet jede NPU-Zelle mit
  `clamp(−128, 127)` ([T4](T4-npu-hardware.md)).

## KT5.6 – Der gemmlowp-Trick, aus ersten Prinzipien

Ziel: `acc · M` rechnen, wobei `M∈(0,1)` ein beliebiger float ist, **ohne** Fließkomma.

**Schritt 1 – `M` in Festkomma zerlegen.** Jedes `M∈(0,1)` ist `M = M0 · 2⁻ⁿ` mit
`M0∈[0.5,1)`. Speichere `M0` als `Q0.31`-Ganzzahl `M0q = round(M0·2³¹) ∈ [2³⁰, 2³¹)`. Das ist
`quantize_multiplier` (KT5.2, [T2](T2-tflite-int8-quantisierung.md)).

**Schritt 2 – multiplizieren und die oberen Bits nehmen.** `acc · M0q` ist ein 63-Bit-Produkt
in der Skala `2⁻³¹`. Die **oberen 32 Bit** sind `acc·M0` – aber mit Rundung und Verdopplung
(weil `M0∈[0.5,1)`, nutzt die Verdopplung das Vorzeichenbit voll aus). Das ist
`SaturatingRoundingDoublingHighMul`:
```
srdhm(acc, M0q) ≈ round( 2·acc·M0q / 2³¹ )  =  round( acc · M0 · 2 )
```

**Schritt 3 – den Rest wegschieben.** Es fehlt noch `2⁻ⁿ` (der Exponent) und die
Verdopplung von Schritt 2. Beides erledigt `RoundingDivideByPOT(x, n)` – eine Division durch
`2ⁿ` **mit korrekter Rundung** (Schwelle `thr`, Vorzeichenkorrektur), nicht der verzerrende
nackte Shift aus KT5.4.

**Zusammen** ist das exakt `mbqm` aus [T2](T2-tflite-int8-quantisierung.md) und
`npu_requant.v` aus [T4](T4-npu-hardware.md). Jeder Schritt ist jetzt nur noch
Ganzzahl-Multiplikation, Addition und Shift – genau das, was ein DSP-Block kann.

## KT5.7 – Zahlenbeispiel Ende-zu-Ende

```
M = 0.015625 = 2⁻⁶ exakt  →  frexp: frac=0.5, exp=−5
M0q = round(0.5·2³¹) = 2³⁰ = 1073741824 ,  shift = −5   (right_shift=5)
acc = 1000
srdhm(1000, 1073741824) = round(2·1000·2³⁰ / 2³¹) = round(1000·1) = 1000
rdbpot(1000, 5) = round(1000/32) = round(31.25) = 31
Kontrolle: 1000 · 0.015625 = 15.625 … und 1000·M0·2 / 2^(right_shift) = 1000/32 ✔
```
(Der Faktor 2 aus der Verdopplung und das `2⁻⁵` statt `2⁻⁶` heben sich auf – `0.5·2·2⁻⁵ =
2⁻⁵·… = 0.015625`.) Das Ergebnis `31` ist `acc·M` gerundet, bit-genau ohne float.

> 🦣 **Die Lehre dieses Anhangs.** Festkomma ist „Ganzzahl mit gemerkter Skala". Multiplizieren
> verdoppelt die Nachkommabits, also schiebt man zurück – mit *korrekter* Rundung, sonst
> schleicht sich ein Bias ein. Der gemmlowp-Trick ist nur diese Idee, sauber ausgeführt für
> einen beliebigen float-Faktor `M`. Wer KT5 verstanden hat, sieht `npu_requant.v` nicht mehr
> als Magie, sondern als Schulrechnung in Hardware.
