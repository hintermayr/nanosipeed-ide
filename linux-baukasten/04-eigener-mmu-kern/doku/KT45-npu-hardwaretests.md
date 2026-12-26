# KT45 – Die NPU auf echter Hardware prüfen: Beispiele zum Nachrechnen

Alle bisherigen Kapitel haben die NPU in der *Simulation* bewiesen. Dieser Anhang zeigt die
nächste Stufe: eine kleine **Test-Batterie, die auf der echten Tang-Nano-20K-Hardware läuft** –
über die serielle Konsole, mit Zahlen, die du von Hand nachrechnen kannst. Jedes Beispiel prüft
genau *einen* Aspekt des INT8-Datenpfads. Wer die Rechnungen hier mit der Board-Ausgabe
vergleicht, hat den Beweis in der Hand, dass das Silizium exakt das rechnet, was die
TFLite-Referenz vorschreibt.

Die Firmware dazu ist der NPU-Monitor (`npu_mon.c`); das Kommando `test` fährt die ganze
Batterie. Geflasht wird **flüchtig ins SRAM** (`openFPGALoader -b tangnano20k soc_npu_board.fs`,
ohne `-f`), sodass dein permanentes Image unangetastet bleibt – ein Stromaus/-ein stellt es
wieder her.

## KT45.1 – Zwei Ausgabepfade, zwei Register

Die NPU bietet zwei Wege, einen INT32-Akkumulator auf INT8 abzubilden. Beide werden hier
getestet:

```mermaid
flowchart LR
  ACC["INT32-Akkumulator<br/>(Punktprodukt A·W)"]
  ACC --> S["Einfacher Shift-Pfad<br/>sat8( ReLU?( acc >>> shift ) )"]
  ACC --> R["gemmlowp-Requant-Pfad<br/>clamp8( MBQM(acc+bias, M0, shift) + out_zp )"]
  S --> RES["Register RESULT (0x10)"]
  R --> RQ["Register RESULT_RQ (0x1C)"]
```

- Der **Shift-Pfad** (Register `RESULT`) ist der einfache: arithmetischer Rechts-Shift, optional
  ReLU, dann Sättigung auf [-128, 127]. Gut, um Grundrechnung, Vorzeichen und Sättigung zu prüfen.
- Der **Requant-Pfad** (Register `RESULT_RQ`) ist der bit-genaue TFLite-/gemmlowp-Weg aus
  [KT15](KT15-tflite-referenz-kernel.md) und [KT5](KT5-festkomma-arithmetik.md):
  `MultiplyByQuantizedMultiplier` mit `M0`/`shift`, dann Zero-Point und Sättigung.

## KT45.2 – Shift-Pfad: sieben Beispiele

Jede Zeile ist ein Punktprodukt zweier INT8-Vektoren A·W, danach die Shift-Pfad-Ausgabe.
„Shift" ist der arithmetische Rechts-Shift aus dem `CFG`-Register, „ReLU" dessen Bit 8.

| # | A | W | Shift | ReLU | ACC = ΣA·W | RESULT |
|---|---|---|-------|------|-----------:|-------:|
| T1 | [1,2,3,4] | [1,1,1,1] | 0 | – | 10 | **10** |
| T2 | [-5,10,-3,2] | [2,1,1,1] | 0 | – | -10+10-3+2 = -1 | **-1** |
| T3 | [1..8] | [1,…,1] | 0 | – | 36 | **36** |
| T4 | [10,10,10,10] | [1,1,1,1] | 2 | – | 40 → 40≫2 | **10** |
| T5 | [-5,0,0,0] | [1,1,1,1] | 0 | ja | -5 → ReLU | **0** |
| T6 | [100,100,100,100] | [1,1,1,1] | 0 | – | 400 → sat | **127** |
| T7 | [-100,…] | [1,1,1,1] | 0 | – | -400 → sat | **-128** |

Worauf die einzelnen Fälle zielen:

- **T1** – die Grundrechnung (dieselbe wie `npu!`): 1+2+3+4 = 10.
- **T2** – **Vorzeichen**: negative Aktivierungen *und* ein Gewicht ≠ 1. −10+10−3+2 = −1.
- **T3** – **mehr als ein Chunk**: 8 Elemente = 2 Chunks à 4 Spuren, 1+2+…+8 = 36.
- **T4** – **Shift**: 40 arithmetisch um 2 nach rechts = 10 (der einfache Skalierungsweg).
- **T5** – **ReLU**: −5 wird zu 0; ohne ReLU bliebe −5 (die Firmware prüft beides).
- **T6/T7** – **Sättigung**: 400 bzw. −400 passen nicht in INT8 und werden auf +127/−128 geklemmt.

## KT45.3 – Requant-Pfad: sechs Beispiele (bit-genau TFLite)

Hier wird derselbe Akkumulator durch die **gemmlowp-Requantisierung** geschickt. `M0` ist der
normalisierte „quantized multiplier", `shift` sein Exponent (>0 links, ≤0 rechts), `bias` wird vor
der Skalierung addiert, `out_zp` danach. `M0 = 0x4000_0000` = 2³⁰ bedeutet „×0,5";
`M0 = 0x7FFF_FFFF` ≈ 2³¹ bedeutet „×1,0".

| # | ACC | bias | M0 | shift | out_zp | RESULT_RQ |
|---|----:|-----:|----|------:|-------:|----------:|
| RQ1 | 10 | 0 | 0x40000000 (×0,5) | 0 | 0 | **5** |
| RQ2 | 10 | 0 | 0x40000000 | 0 | 7 | **12** |
| RQ3 | 100 | 28 | 0x40000000 | -1 | -5 | **27** |
| RQ4 | 1000 | 0 | 0x7FFFFFFF (×1,0) | -3 | 0 | **125** |
| RQ5 | -40 | 0 | 0x40000000 | 0 | 0 | **-20** |
| RQ6 | groß | 0 | 0x7FFFFFFF | -2 | 0 | **127** (sat) |

**RQ1 Schritt für Schritt** (×0,5 auf 10):

1. `x = acc + bias = 10 + 0 = 10`.
2. `MultiplyByQuantizedMultiplier(10, 2³⁰, 0)`: kein Links-Shift. `SRDHM(10, 2³⁰)` =
   `round( 10·2³⁰ / 2³¹ )` = `round(10/2)` = **5**. Rechts-Shift 0 ändert nichts.
3. `+ out_zp (0)` → 5, passt in INT8 → **5**. ✔

**RQ3 Schritt für Schritt** (die „volle" Zeile mit Bias, Rechts-Shift und Zero-Point):

1. `x = 100 + 28 = 128`.
2. `SRDHM(128, 2³⁰)` = `round(128/2)` = 64.
3. `RoundingDivideByPOT(64, 1)` (shift = −1 → ein Rechts-Shift) = `round(64/2)` = 32.
4. `+ out_zp (-5)` = 27 → **27**. ✔

RQ4 prüft den **rundenden** Rechts-Shift (1000 ≈ ×1,0, ≫3 = 125), RQ5 die Skalierung
**negativer** Werte (−40 → −20), RQ6 die **Sättigung** nach der Requantisierung.

> **Übung.** Rechne RQ2 selbst nach (gleicher Weg wie RQ1, aber `out_zp = 7`) und RQ4
> (`SRDHM(1000, 0x7FFFFFFF) ≈ 1000`, dann `RoundingDivideByPOT(1000, 3)`). Die Lösungen stehen in
> der Tabelle. Die genauen Integer-Regeln (`SRDHM`, `RoundingDivideByPOT`) sind in
> [KT5](KT5-festkomma-arithmetik.md) hergeleitet.

## KT45.4 – So sieht ein echter Lauf aus

Nach dem Flashen meldet sich der Monitor über `/dev/ttyUSB1` @ 115200. `test` liefert Zeile für
Zeile `got`/`exp` und am Ende die Fehlerzahl:

```
> test
[TEST] NPU-HW-Batterie (echtes Silizium)
[T] T1 dot=10 got=10 exp=10  OK
[T] T1 RESULT got=10 exp=10  OK
[T] T2 neg acc=-1 got=-1 exp=-1  OK
...
[T] RQ6 gross -> sat got=127 exp=127  OK
[TEST] 0 Fehler -> ALLE BESTANDEN
```

Jede Zeile ist eine der Rechnungen oben – auf dem FPGA, nicht im Simulator. Weil die erwarteten
Werte von Hand (bzw. mit der numpy-Referenz aus [KT12](KT12-referenzgenerator.md)) berechnet
wurden, ist ein `ALLE BESTANDEN` der direkte Beweis: Der INT8-MMIO-Pfad der NPU rechnet auf
echtem Silizium exakt nach der TFLite-Regel.

> 🦣 **Die Lehre dieses Anhangs.** Ein guter Test besteht aus Zahlen, die man *vorher* kennt.
> Die Batterie oben deckt jeden Teil des Datenpfads getrennt ab – Vorzeichen, Mehr-Chunk,
> Shift, ReLU, Sättigung und den vollen gemmlowp-Requant – mit von Hand nachrechenbaren
> Erwartungen. Erst wenn das Silizium Ziffer für Ziffer dasselbe liefert wie der Taschenrechner,
> ist die Hardware wirklich verifiziert. Das ist der Unterschied zwischen „es läuft" und „es ist
> bewiesen".
