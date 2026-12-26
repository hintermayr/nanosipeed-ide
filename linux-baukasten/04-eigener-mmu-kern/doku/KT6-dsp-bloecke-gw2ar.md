# KT6 – Die DSP-Blöcke des GW2AR und wie der MAC darauf landet

Unsere NPU rechnet ihr Punktprodukt nicht in LUTs, sondern in den **DSP-Blöcken** des FPGA.
Dieser Anhang erklärt, was diese Blöcke sind, welche der Gowin GW2AR-18C hat, und wie die
Synthese unser INT8-MAC darauf abbildet – samt der gemessenen Belegung.

## KT6.1 – Was ist ein DSP-Block?

Ein FPGA besteht aus LUT4 (beliebige Logik) und DFF (Register) – aber ein Multiplizierer aus
LUTs ist riesig und langsam (ein 18×18-Produkt kostet Hunderte LUTs und viele Logikebenen).
Darum gibt es **fest verdrahtete** Rechenblöcke: **DSP** (Digital Signal Processing). Ein
DSP-Block enthält einen schnellen Multiplizierer, einen Addierer/Akkumulator und
Pipeline-Register – alles in Silizium, nicht aus Fabric gebaut. Er rechnet ein Produkt in
*einer* kurzen Stufe, wo LUTs viele bräuchten.

## KT6.2 – Die DSP-Primitiven der GW2A-18C-Familie

Der GW2AR-18C bietet (vereinfacht) diese DSP-Grundzellen:

| Primitive | Breite | Zweck |
|---|---|---|
| `MULT9X9` | 9×9 Bit signed | kleinste Multiplikation – ideal für INT8 (`8×8` + Vorzeichen) |
| `MULT18X18` | 18×18 Bit | mittlere Produkte |
| `MULT36X36` | 36×36 Bit (aus mehreren zusammengesetzt) | breite Produkte, z. B. 32×32 |
| `ALU54D` | 54-Bit-Addierer/Akku | Summen, Akkumulation |
| `PADD` | Vor-Addierer | `(a+b)·c` in einem Block |

Insgesamt hat der Chip rund **48** solcher DSP-Ressourcen (je nach Zählweise der
zusammengesetzten Blöcke) – genug für unsere kleine NPU und noch viel mehr.

## KT6.3 – Wie yosys `a*b` auf DSP abbildet

Schreibt man im Verilog `$signed(a)*$signed(b)` mit passender Breite, erkennt die Synthese
(`yosys synth_gowin`) das als Multiplikation und **inferiert** automatisch einen DSP-Block,
statt LUTs zu verbauen. Unser MAC ([T4](T4-npu-hardware.md), KT7) tut genau das:

```verilog
for (i = 0; i < LANES; i = i + 1)
    psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
```

Die `LANES=4` signed-8×8-Produkte passen je in einen `MULT9X9` (8 Bit + Vorzeichen = 9 Bit).
Der Addierbaum (`psum`) landet in Fabric-Logik oder im DSP-Addierer. Der 32×32-Multiplizierer
der Requantisierung (`$signed(a)*$signed(m0)` in `npu_requant.v`) braucht einen breiten
Block – er landet auf `MULT36X36`.

## KT6.4 – Die gemessene DSP-Belegung der NPU

Nach Synthese + Place&Route des Monitor-Boards (`soc_npu_board`, [T6](T6-modell-aufs-board.md)):

```
DSP-Nutzung: 2 × MULT36X36  +  4 × MULT9X9
             └─ Requant (32×32) ─┘  └─ 4 MAC-Spuren (8×8) ─┘
LUT4: ~48 %   ·   Fmax ~35,7 MHz   ·   0 Synthesefehler
```

Die vier `MULT9X9` sind die vier MAC-Spuren, die zwei `MULT36X36` tragen den breiten
Requant-Multiplizierer (gemmlowps `SaturatingRoundingDoublingHighMul` braucht ein
64-Bit-Produkt, zusammengesetzt aus 36×36-Blöcken). **Das ist der eigentliche Grund, warum
die NPU so billig ist:** Das Rechnen kostet fast keine LUTs, weil es in DSP-Silizium passiert.

## KT6.5 – Mehr Durchsatz: LANES erhöhen

Die Parallelität ist ein Parameter (`LANES`). Mit `LANES=8` würde der MAC acht INT8-Produkte
pro Takt bilden (8 `MULT9X9`), das Punktprodukt also halb so viele Takte brauchen. Das
DSP-Budget (≈48) trägt das locker. Warum trotzdem `LANES=4`? Weil der Flaschenhals **nicht**
das Rechnen ist, sondern die CPU-Orchestrierung (~84 %, [T5](T5-npu-treiber-cosim.md)): Mehr
Spuren würden die 12 % MAC-Zeit halbieren und am Gesamtbild fast nichts ändern. Ein schönes
Beispiel dafür, dass man die **richtige** Ressource vergrößern muss, nicht die größte.

## KT6.6 – Pipelining im DSP

DSP-Blöcke haben optionale Register an Ein- und Ausgang. Schaltet man sie ein, wird der
kritische Pfad kürzer (höherer Fmax), aber das Ergebnis kommt einen Takt später. Für unsere
NPU ist das bislang nicht nötig (35,7 MHz reichen, und der MAC ist ohnehin nicht der
Engpass). Bei einem breiteren MAC oder höherem Zieltakt wäre DSP-Pipelining der erste Hebel –
dieselbe Lehre wie beim CPU-Kern in Band 3 (mehr Stufen = höherer Takt, mehr Latenz).

> 🦣 **Die Lehre dieses Anhangs.** DSP-Blöcke sind fest verdrahtete Multiplizierer – genau das,
> was ein INT8-Netz massenhaft braucht. Die Synthese bildet `a*b` automatisch darauf ab; unsere
> NPU belegt nur `2×MULT36X36 + 4×MULT9X9` und bleibt dadurch winzig in LUTs. Und weil die
> Rechenzeit nicht der Engpass ist, bleibt `LANES=4` die vernünftige Wahl – Ressourcen dort
> einsetzen, wo sie wirken.
