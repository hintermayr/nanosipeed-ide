# KT19 – Rechenübungen, Teil 2 (Fortgeschritten)

Weitere Aufgaben mit Lösungen – diesmal quer durch die Hardware-, Quant- und
Architektur-Themen, etwas anspruchsvoller als [KT8](KT8-rechenuebungen.md). Erst selbst
rechnen.

## KT19.1 – Akkumulator-Breite

**Aufgabe 1.** Ein Punktprodukt summiert 256 Produkte von je `127·127`. Passt die Summe in
INT32? (Brauchen wir die 32 Bit wirklich?)

<details><summary>Lösung</summary>

```
max |Produkt| = 127·128 = 16256  (INT8·INT8, −128 als Extrem)
256 · 16256 = 4 161 536 ≈ 4,16·10⁶
INT32-Maximum = 2 147 483 647 ≈ 2,1·10⁹   →  passt mit ~500× Reserve ✔
```
Selbst bei LANES-Vektoren bis 256 bleibt der INT32-Akkumulator weit vom Überlauf entfernt.
</details>

## KT19.2 – DSP-Budget

**Aufgabe 2.** Wie viele `MULT9X9` bräuchte ein MAC mit `LANES=16`? Wie viele hat der GW2AR
(~48 DSP) frei dafür?

<details><summary>Lösung</summary>

```
16 MAC-Spuren → 16 MULT9X9. Plus Requant-Multiplizierer (~2 MULT36X36).
Von ~48 DSP also problemlos machbar – das Budget ist nicht der Engpass (vgl. [KT6](KT6-dsp-bloecke-gw2ar.md)).
```
</details>

## KT19.3 – Requant-Takte

**Aufgabe 3.** `npu_requant` ist rein kombinatorisch. Wie viele Takte kostet die
Requantisierung einer Zelle?

<details><summary>Lösung</summary>

```
0 zusätzliche Takte im Datenfluss – sie passiert kombinatorisch im S_WAIT-Takt, in dem ohnehin
auf mac_qvld gewartet wird. Der 64-Bit-Multiplizierer kann aber den kritischen Pfad (Fmax)
begrenzen; dort hülfe DSP-Pipelining ([KT6.6](KT6-dsp-bloecke-gw2ar.md)).
```
</details>

## KT19.4 – Conv als FC

**Aufgabe 4.** Zeige, dass eine 1×1-Faltung mit `C_in` Eingangs- und `C_out`
Ausgangskanälen dasselbe ist wie eine Dense-Schicht je Pixel.

<details><summary>Lösung</summary>

```
Ein 1×1-Filter hat C_in Gewichte und bildet pro Pixel acc = Σ_{k} w[k]·in[k] – genau ein
Dense-Neuron über die C_in Kanäle. C_out Filter = C_out Neuronen. Also: 1×1-Conv = Dense,
unabhängig pro Pixel angewandt. (Darum kann die NPU beide mit demselben npu_cell rechnen.)
```
</details>

## KT19.5 – Speicherbedarf

**Aufgabe 5.** Unser MNIST-CNN hat 4266 INT8-Gewichte. Wie viele Scratchpad-Wörter belegt der
größte Filter von Conv2 (3×3×4 = 36 Gewichte)? Passt eine Zelle in `DEPTH=64`?

<details><summary>Lösung</summary>

```
36 Gewichte / 4 pro Wort = 9 Wörter → NCHUNK=9. 9 ≤ 64 ✔
Auch die Dense-Schicht (392 Eingänge → 98 Wörter) wäre zu groß für DEPTH=64 in einer Zelle –
sie würde in mehrere NPU-Aufrufe zerlegt oder DEPTH erhöht. Gut zu wissen beim Modell-Entwurf.
```
</details>

## KT19.6 – Zero-Point-Arithmetik

**Aufgabe 6.** Warum zieht die NPU `Z_in` von `q_in` ab, aber **nicht** `Z_w` von `q_w`?

<details><summary>Lösung</summary>

```
Gewichte sind symmetrisch quantisiert → Z_w = 0, also q_w − Z_w = q_w. Nur die Aktivierungen
sind asymmetrisch (Z_in ≠ 0), darum nur dort die Korrektur. Das vereinfacht die Hardware: ein
Abzug statt zwei (vgl. [T2.3](T2-tflite-int8-quantisierung.md)).
```
</details>

## KT19.7 – Fmax und Durchsatz

**Aufgabe 7.** Das Monitor-Board läuft mit ~35,7 MHz. Eine CNN-Inferenz braucht in der Co-Sim
~154.560 Takte. Wie lange dauert eine Inferenz auf dem Board (grob)?

<details><summary>Lösung</summary>

```
154560 Takte / 35,7·10⁶ Hz ≈ 4,3 ms pro Inferenz → ~230 Inferenzen/s.
(Mit dem schnelleren Forwarding-Kern weniger Takte, aber niedrigerer Fmax – netto ähnlich;
siehe Band 3. Für MNIST-Demos völlig ausreichend.)
```
</details>

## KT19.8 – Quantisierungsfehler abschätzen

**Aufgabe 8.** Eine Aktivierung hat `S=0.02`. Wie groß ist der maximale Quantisierungsfehler
eines einzelnen Wertes?

<details><summary>Lösung</summary>

```
max Fehler = halbe Stufe = S/2 = 0.01. Über ein Punktprodukt mit N Summanden mitteln sich die
Fehler teilweise weg (√N-Gesetz bei unkorrelierten Fehlern), darum überlebt die Genauigkeit
([T2.2](T2-tflite-int8-quantisierung.md)).
```
</details>

## KT19.9 – Batch-Nutzen

**Aufgabe 9.** Eine Conv-Spur hat 49 Ausgabepixel. Wie viele `start`/Poll-Runden spart der
Batch-Modus (NBATCH=49) gegenüber Einzelzellen – und warum bringt das gemessen fast nichts?

<details><summary>Lösung</summary>

```
49 Einzel-Runden → 1 Batch-Runde: 48 Runden gespart. Aber: Der Flaschenhals ist das
CPU-im2col (~84 %), nicht die MMIO-Runden (~12 %). 48 gesparte Runden wirken nur auf einen
kleinen Teil der 12 % → gemessen ~0 % ([T5.5](T5-npu-treiber-cosim.md)). Lehre: den richtigen
Engpass angreifen.
```
</details>

## KT19.10 – Modell-Entwurf

**Aufgabe 10.** Du willst ein Keyword-Spotting-Netz (Mikrofon → „ja"/"nein"/Rest). Welche drei
Entwurfsregeln aus [T1.11](T1-modell-erstellen.md) beachtest du für die NPU?

<details><summary>Lösung</summary>

```
1. Nur Conv2D/Dense (Punktprodukte) – kein LSTM/Attention.
2. Nur ReLU – kein Sigmoid/Tanh (teure Tabellen).
3. Klein halten (Gewichte on-chip), strides statt tiefer Pooling-Ketten.
Ein kleines CNN auf MFCC-Merkmalen (2D-Bild aus dem Audio) passt genau ins NPU-Schema.
```
</details>

> 🦣 **Die Lehre dieses Anhangs.** Die interessanten Fragen sind selten „wie rechnet man X",
> sondern „passt es, lohnt es, wo ist der Engpass". Wer Akkumulatorbreite, DSP-Budget,
> Scratchpad-Größe und den wahren Flaschenhals im Kopf hat, entwirft Hardware *und* Modell mit
> Augenmaß – genau die Haltung, die diesen Band trägt.
