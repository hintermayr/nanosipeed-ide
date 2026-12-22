# T2 – INT8-Quantisierung mit TensorFlow Lite

Unser Modell aus [T1](T1-modell-erstellen.md) rechnet in `float32` – schön für den PC,
unbezahlbar für eine kleine FPGA-NPU. Dieses Kapitel macht die Fließkomma-Welt zu 8-Bit-
Ganzzahlen, **ohne nennenswert an Genauigkeit zu verlieren** – und zwar so präzise, dass die
Hardware in [T4](T4-npu-hardware.md) *bit-genau* dasselbe rechnet wie TensorFlow Lite. Das
ist der mathematische Kern des ganzen Bandes. Wir gehen ihn mit Zahlen durch, die man
nachrechnen kann.

## T2.1 – Die Grundidee: Fließkomma auf ein Raster zwingen

Eine `float32`-Zahl kann Milliarden Werte feinstufig darstellen. INT8 kennt nur **256**
Stufen (−128…127). Quantisierung heißt: Man legt über den tatsächlich vorkommenden
Wertebereich ein **gleichmäßiges Raster** aus 256 Stufen und merkt sich, wie breit eine
Stufe ist.

```
float-Bereich:   -2.5  ........  0  ........  +3.0
                  |----|----|----|----|----|----|
INT8-Raster:    -128  ...  Z=  -11  ...        127
                  \__ eine Stufe = "Scale" S ≈ 0.0216 breit __/
```

Zwei Zahlen beschreiben das Raster vollständig:

- **Scale `S`** (ein `float`): wie viel „echter Wert" eine INT8-Stufe wert ist.
- **Zero-Point `Z`** (ein `int`): welche INT8-Zahl der echten `0.0` entspricht.

## T2.2 – Die affine Abbildung (mit Beispiel)

Hin und zurück rechnet man so:

```
echter Wert  r = S · (q − Z)          (Dequantisierung: int → float)
int-Wert     q = round(r / S) + Z     (Quantisierung:   float → int, dann clampen)
```

**Beispiel.** Ein Aktivierungstensor reicht von `−2.5` bis `+3.0`. Wir wollen ihn auf INT8
asymmetrisch abbilden:

```
Spanne = 3.0 − (−2.5) = 5.5
S = Spanne / 255 = 5.5 / 255 = 0.021569
Z = round(−min / S) − 128 = round(2.5 / 0.021569) − 128 = 116 − 128 = −12
```

Probe – was wird aus `r = 1.0`?
```
q = round(1.0 / 0.021569) + (−12) = round(46.37) − 12 = 46 − 12 = 34
```
Und zurück: `r ≈ 0.021569 · (34 − (−12)) = 0.021569 · 46 = 0.9922`. Der kleine Fehler
(`1.0 → 0.9922`) ist der **Quantisierungsfehler** – genau eine halbe Stufe, mehr nicht. Über
viele Werte mittelt er sich weg; darum überlebt die Treffergenauigkeit.

## T2.3 – Gewichte symmetrisch, Aktivierungen asymmetrisch

TensorFlow Lite quantisiert zwei Sorten Zahlen unterschiedlich:

| | Zero-Point | Bereich | Warum |
|---|---|---|---|
| **Gewichte** | `Z = 0` (symmetrisch) | `−127…127` | 0 bleibt exakt 0 → das Punktprodukt wird einfacher und die Hardware billiger |
| **Aktivierungen** | `Z ≠ 0` (asymmetrisch) | `−128…127` | ReLU-Ausgaben sind ≥ 0; ein verschobener Z nutzt die 256 Stufen voll aus |

Zusätzlich oft **per-axis**: Jeder Faltungsfilter bekommt seinen *eigenen* Scale (ein
`S_w[k]` je Ausgabekanal), weil manche Filter kräftige, andere feine Gewichte haben. Das
holt Genauigkeit heraus, kostet aber in Hardware einen Scale pro Kanal – ein Kompromiss, den
[T4](T4-npu-hardware.md) explizit macht.

## T2.4 – TFLite: volle Integer-Quantisierung in Code

TFLite braucht echte Beispieldaten, um die Wertebereiche (`min/max`) jeder Schicht zu
*messen*. Das liefert ein **repräsentativer Datensatz**:

```python
import tensorflow as tf
model = tf.keras.models.load_model("mnist_cnn.keras")   # aus T1

def representative_data():
    for i in range(200):                 # ein paar hundert echte Bilder reichen
        img = x_train[i:i+1]             # Form (1,28,28,1), float 0..1
        yield [img.astype("float32")]

conv = tf.lite.TFLiteConverter.from_keras_model(model)
conv.optimizations = [tf.lite.Optimize.DEFAULT]
conv.representative_dataset = representative_data
conv.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
conv.inference_input_type  = tf.int8     # auch Ein-/Ausgang als INT8
conv.inference_output_type = tf.int8
tflite_model = conv.convert()
open("mnist_cnn_int8.tflite", "wb").write(tflite_model)
```

**Was hier passiert:** `Optimize.DEFAULT` + `representative_dataset` schaltet die *volle*
Integer-Quantisierung ein. Der Converter schickt die Beispielbilder durchs Netz, beobachtet
an jeder Schicht die min/max-Spannen und berechnet daraus `S` und `Z` für jede Aktivierung
und jedes Gewicht. `TFLITE_BUILTINS_INT8` erzwingt reine INT8-Kernel. Heraus kommt eine
`.tflite`-Datei, in der **jedes** Gewicht ein Byte ist – rund **4× kleiner** als vorher.

Die gelernten Quantisierungsparameter liest man wieder aus:

```python
interp = tf.lite.Interpreter(model_content=tflite_model)
interp.allocate_tensors()
for d in interp.get_tensor_details():
    s, z = d["quantization"]
    if s: print(f'{d["name"]:30s} S={s:.6g}  Z={z}')
```

Genau diese `S`/`Z`-Werte zieht unser `quantize.py` aus [T7](T7-npu-studio-ide.md) heraus
und gießt sie in C-Header für das Board.

## T2.5 – Das Punktprodukt in Ganzzahlen – und das Requant-Problem

Jetzt der Knackpunkt. Eine Schicht rechnet `Ausgabe = Gewichte · Eingabe + Bias`. In INT8
liegen Eingabe `q_in` und Gewicht `q_w` als kleine Ganzzahlen vor. Das Punktprodukt
akkumuliert man in **INT32** (viel Platz, kein Überlauf):

```
acc = Σ ( q_w[i] · q_in[i] )          // INT8·INT8 → INT32-Summe
```

Aber: `acc` lebt im Skalenprodukt `S_w · S_in`, die **Ausgabe** soll aber in `S_out` liegen.
Es fehlt also eine Umrechnung:

```
echte Ausgabe ≈ (S_w · S_in) · acc            // worin acc gerade steckt
q_out = round( echte Ausgabe / S_out ) + Z_out
      = round( (S_w·S_in / S_out) · acc ) + Z_out
             \________ M ________/
```

Der Faktor **`M = (S_w · S_in) / S_out`** ist eine kleine `float`-Zahl (typisch zwischen
0.0001 und 0.1). Ihn dürfen wir auf der NPU **nicht** als Fließkomma rechnen. Die Lösung ist
ein Kunstgriff aus gemmlowp (der Mathematik-Bibliothek hinter TFLite): `M` als
**Festkomma-Multiplikator plus Bit-Shift**.

## T2.6 – `M` zerlegen: QuantizeMultiplier

Jede Zahl `M ∈ (0,1)` lässt sich schreiben als

```
M = M0 · 2^(−n)      mit M0 ∈ [0.5, 1)  und  n ≥ 0 (ganzzahlig)
```

Das ist nichts anderes als die Zerlegung, die `frexp()` liefert. `M0` skaliert man dann auf
einen 32-Bit-Festkommawert `M0q = round(M0 · 2^31) ∈ [2^30, 2^31)`. Als Code (pure NumPy,
bit-genau zu TFLite):

```python
import math
def quantize_multiplier(M):            # M in (0,1)
    if M == 0: return 0, 0
    frac, exp = math.frexp(M)          # M = frac · 2^exp, frac ∈ [0.5,1)
    q = round(frac * (1 << 31))        # auf 32-Bit-Festkomma
    if q == (1 << 31):                 # Rundung kann überlaufen
        q //= 2; exp += 1
    return q, exp                      # (M0q, exp)  -> right_shift = -exp
```

**Beispiel.** `S_in = 0.05`, `S_w = 0.02`, `S_out = 0.1`:

```
M = (0.05 · 0.02) / 0.1 = 0.001 / 0.1 = 0.01
frexp(0.01)  →  frac = 0.64 , exp = −6     (denn 0.64 · 2^-6 = 0.01)
M0q = round(0.64 · 2^31) = round(0.64 · 2147483648) = 1374389535
exp = −6   →   right_shift = 6
```

Wir haben `M = 0.01` jetzt als **(M0q = 1374389535, shift = 6)** ausgedrückt – zwei
Ganzzahlen, die jede CPU und jedes FPGA exakt verarbeiten.

## T2.7 – Die zwei gemmlowp-Bausteine (bit-genau)

Das eigentliche „mal M" ist eine Folge aus zwei Operationen. Beide bauen wir in
[T4](T4-npu-hardware.md) in Verilog nach – darum hier genau:

**① SaturatingRoundingDoublingHighMul (SRDHM)** – „verdoppeltes, gerundetes oberes Produkt":

```python
def srdhm(a, b):                       # a,b : int32
    if a == -2**31 and b == -2**31:    # der einzige Überlauf-Sonderfall
        return 2**31 - 1               # saturieren
    ab = a * b                         # exaktes 64-Bit-Produkt
    nudge = (1 << 30) if ab >= 0 else (1 - (1 << 30))
    return (2 * ab + nudge) >> 31      # verdoppeln, runden, obere 32 Bit
```

**② RoundingDivideByPOT (RDBPOT)** – „gerundete Division durch 2^exp":

```python
def rdbpot(x, exp):                    # x : int32, exp ≥ 0
    if exp == 0: return x
    mask = (1 << exp) - 1
    rem  = x & mask
    thr  = mask >> 1
    if x < 0: thr += 1                 # Ties-Runden symmetrisch
    return (x >> exp) + (1 if rem > thr else 0)
```

Zusammen ergibt das **MultiplyByQuantizedMultiplier**:

```python
def mbqm(acc, M0q, shift):             # shift = exp aus quantize_multiplier
    if shift > 0:                      # M ≥ 1 (bei uns selten): erst links schieben
        acc = acc << shift
        return srdhm(acc, M0q)
    return rdbpot(srdhm(acc, M0q), -shift)   # Normalfall: rechts schieben
```

**Beispiel zu Ende gerechnet.** Akkumulator `acc = 12345`, `M0q = 1374389535`, `shift = −6`:

```
srdhm(12345, 1374389535):
   ab      = 12345 · 1374389535 = 16 966 838 809 575
   2·ab    = 33 933 677 619 150
   +nudge  = + 2^30
   >> 31   = 15802            (≈ 12345 · 0.64, die obere Hälfte)
rdbpot(15802, 6):
   15802 / 64 = 246.90…  →  gerundet 247
Ergebnis: 12345 · 0.01 = 123.45  →  die Kette liefert 247 · (Rest im Scale)…
```

…genauer: `mbqm` bildet `acc·M` ab. Hier ist `acc·M = 12345·0.01 = 123.45`; die
Festkomma-Kette liefert denselben Wert gerundet, **ohne je eine `float`-Operation** –
nur Ganzzahl-Multiplikation, Addition und Shift. Exakt das kann ein DSP-Block.

## T2.8 – Die komplette INT8-Schicht in einem Bild

So sieht der Weg eines Wertes durch eine quantisierte Schicht aus – das ist zugleich der
Bauplan der NPU-Datenpfad aus [T4](T4-npu-hardware.md):

```mermaid
flowchart LR
  QIN["q_in (INT8)<br/>Z_in abgezogen"] --> MAC
  QW["q_w (INT8)<br/>Z_w = 0"] --> MAC
  MAC["Σ q_w·q_in<br/>INT32-Akkumulator"] --> ADDB["+ bias (INT32)"]
  ADDB --> RQ["Requantisieren<br/>mbqm(acc, M0q, shift)"]
  RQ --> ADDZ["+ Z_out"]
  ADDZ --> CL["clamp(−128, 127)"]
  CL --> QOUT["q_out (INT8)"]
```

In Pseudocode, der exakt dem Hardware-Verhalten entspricht:

```python
acc = sum(qw[i] * (qin[i] - Z_in) for i in range(N))   # INT32
acc += bias_q                                          # INT32-Bias
y  = mbqm(acc, M0q, shift)                              # Festkomma-mal-M
y += Z_out                                              # Nullpunkt der Ausgabe
q_out = max(-128, min(127, y))                          # sättigen auf INT8
```

Jede Zeile hat ihr Gegenstück in `npu_mac.v` (die Summe), `npu_requant.v` (`mbqm`) und dem
Clamp am Ausgang.

## T2.9 – Bit-genau prüfen (der entscheidende Test)

Der ganze Band steht und fällt mit *einer* Zusage: **Die Hardware rechnet Bit für Bit
dasselbe wie TFLite.** Darum prüfen wir drei Ebenen gegeneinander:

```mermaid
flowchart LR
  A["TFLite-Interpreter<br/>(Referenz)"] --- B["quantize.py<br/>(NumPy-Nachbau)"]
  B --- C["npu_requant.v<br/>(Hardware in Simulation)"]
  A -.müssen Byte-gleich sein.- C
```

- `quantize.py` (reines NumPy) implementiert `srdhm`/`rdbpot`/`mbqm` wie oben – und wird
  gegen den echten TFLite-Interpreter abgeglichen (Rundungs-Rückprobe mit relativem Fehler
  ~1e-10).
- `npu_requant.v` (Verilog) rechnet dieselbe Kette in Logik; die Co-Simulation in
  [T5](T5-npu-treiber-cosim.md) schießt dieselben Zahlen durch beide und verlangt
  **exakte** Gleichheit.

Nur wenn alle drei übereinstimmen, ist die Quantisierung „richtig". Diese Disziplin –
Festkomma statt Fließkomma, und bit-genaues Nachrechnen – ist der Grund, warum ein
selbstgebautes INT8-Netz auf selbstgebauter Hardware am Ende dieselbe Ziffer erkennt wie
TensorFlow auf dem PC.

## T2.10 – Ein ganzes Neuron end-to-end in INT8 (nachrechnen)

Damit nichts abstrakt bleibt, ein vollständiges Dense-Neuron vom float bis zur INT8-Ausgabe.
Gegeben (gelernt bzw. quantisiert):

```
float-Gewichte w = [0.5, −0.25, 1.0]     float-Eingabe x = [1.0, 2.0, −1.0]
S_in = 0.03  Z_in = −20      (Aktivierungen)
S_w  = 0.01  Z_w  = 0        (Gewichte symmetrisch)
S_out= 0.05  Z_out= 10       (Ausgabe)
bias_float = 0.1
```

**Schritt 1 – quantisieren.**
```
q_in = round(x/S_in)+Z_in = round([33.3, 66.7, −33.3]) + (−20) = [13, 47, −53]
q_w  = round(w/S_w)+0      = round([50, −25, 100])              = [50, −25, 100]
```

**Schritt 2 – INT32-Akkumulation** (mit abgezogenem `Z_in`, da `Z_w=0`):
```
acc = Σ q_w·(q_in − Z_in)
    = 50·(13+20) + (−25)·(47+20) + 100·(−53+20)
    = 50·33 + (−25)·67 + 100·(−33)
    = 1650 − 1675 − 3300 = −3325
```

**Schritt 3 – Bias quantisieren und addieren.** Der Bias lebt in der Akkumulator-Skala
`S_in·S_w`:
```
BIAS = round(bias_float/(S_in·S_w)) = round(0.1/(0.03·0.01)) = round(0.1/0.0003) = 333
acc + BIAS = −3325 + 333 = −2992
```

**Schritt 4 – Requantisieren.** `M = (S_in·S_w)/S_out = 0.0003/0.05 = 0.006`.
```
quantize_multiplier(0.006): frexp(0.006) → frac=0.768, exp=−7
  M0q = round(0.768·2³¹) = 1649267442 ,  shift = −7
mbqm(−2992, 1649267442, −7) ≈ round(−2992·0.006) = round(−17.95) = −18
```

**Schritt 5 – +Z_out, clamp.**
```
q_out = −18 + 10 = −8   →  clamp(−128,127) = −8
Zurück zu float: r ≈ S_out·(q_out − Z_out) = 0.05·(−8−10) = 0.05·(−18) = −0.9
Kontrolle float: w·x + b = 0.5 − 0.5 − 1.0 + 0.1 = −0.9  ✔ bit-nah!
```

Die INT8-Kette liefert exakt das, was die float-Rechnung ergeben hätte – das ist die ganze
Kunst der Quantisierung an einem Beispiel.

## T2.11 – Warum der Bias in der Akkumulator-Skala lebt

Ein häufiger Anfängerfehler: den Bias in `S_out` quantisieren. Falsch. Der Bias wird **vor**
der Requantisierung zum Akkumulator addiert (Schritt 3 oben), also muss er in derselben Skala
wie der Akkumulator liegen – und das ist `S_in·S_w`, nicht `S_out`:

```
BIAS_int32 = round(bias_float / (S_in · S_w))
```

TFLite macht das genau so; `npu_requant.v` ([T4](T4-npu-hardware.md)) addiert den Bias
dementsprechend direkt auf `acc`. Vertut man sich hier, ist das Ergebnis um Größenordnungen
daneben – und die Co-Simulation ([T5](T5-npu-treiber-cosim.md)) schlägt sofort Alarm.

## T2.12 – Per-axis-Quantisierung an einem Beispiel

Bei `per-tensor` hat die ganze Gewichtsmatrix *einen* Scale `S_w`. Bei `per-axis` bekommt
jeder Ausgabekanal (jede Zeile/jeder Filter) seinen eigenen `S_w[k]` – und damit sein eigenes
`M[k] = (S_in·S_w[k])/S_out`:

```
Filter 0: kräftige Gewichte, max |w|=2.0   → S_w[0] = 2.0/127 = 0.01575
Filter 1: feine Gewichte,    max |w|=0.3   → S_w[1] = 0.3/127 = 0.00236
→ M[0] und M[1] unterscheiden sich 7×; jeder Kanal hat eigenes (M0q, shift).
```

**Nutzen:** Der feine Filter 1 muss sich nicht am groben Filter 0 ausrichten – er nutzt seine
127 Stufen voll aus, die Genauigkeit steigt. **Preis:** ein `(M0q, shift)`-Paar je Kanal
statt einem. In unserer Hardware heißt das: Der Treiber lädt `npu_set_quant` pro Kanal neu
(genau der `fast path` aus [T5](T5-npu-treiber-cosim.md)). Darum ist per-axis für Gewichte
Standard, für Aktivierungen aber zu teuer (dort bleibt es per-tensor).

## T2.13 – Zwei Arten der Quantisierung

| | Dynamic-Range | Full-Integer (unser Weg) |
|---|---|---|
| Gewichte | INT8 | INT8 |
| Aktivierungen | zur Laufzeit float→int | **vorab** INT8 (aus `representative_dataset`) |
| braucht Beispieldaten | nein | **ja** |
| Hardware | braucht noch float-Einheit | **reine Ganzzahl** → FPGA-tauglich |

Nur **Full-Integer** passt auf unsere NPU: Es gibt keine Fließkomma-Einheit im Datenpfad.
Deshalb ist das `representative_dataset` (T2.4) nicht optional, sondern Pflicht – es legt die
Aktivierungs-Skalen fest, ohne die der Integer-Pfad nicht geschlossen wäre.

## T2.14 – Stolperfallen der Quantisierung

1. **Schlechtes `representative_dataset`** → falsche Aktivierungs-Skalen → Sättigung. Echte,
   vielfältige Eingaben nehmen.
2. **Bias in falscher Skala** (T2.11) → Ergebnis völlig daneben.
3. **`frexp`-Konvention verwechselt** → `M0q`/`shift` falsch (vgl. [KT8](KT8-rechenuebungen.md),
   Aufgabe 11). Immer gegen `quantize.py` prüfen.
4. **Rundung nicht gemmlowp-konform** (nackter Shift statt `rdbpot`) → systematischer Bias.
5. **Vorverarbeitung Board ≠ Training** → andere `q_in` (siehe [T6](T6-modell-aufs-board.md)).

Jede dieser Fallen fängt die bit-genaue Co-Simulation ([T5](T5-npu-treiber-cosim.md)) ab –
das ist ihr eigentlicher Wert.

## T2.15 – Ein Faltungs-Ausgabepixel vollständig quantisiert

T2.10 rechnet ein Dense-Neuron; hier ein **Conv**-Ausgabepixel (per-axis), damit auch der
Faltungsfall mit Zahlen steht. Filter 3×3, 1 Kanal, dieser Ausgabekanal hat `S_w=0.006`:

```
q_in-Fenster (3×3):      q_w (Filter):       S_in=0.02 Z_in=−30
[ 10  20  10 ]           [  5  10   5 ]       S_out=0.05 Z_out=−8
[  0   0   0 ]           [  0   0   0 ]       bias_float = 0.3
[−30 −30 −30 ]           [ −5 −10  −5 ]
```

**Akkumulieren** (`acc = Σ q_w·(q_in − Z_in)`, Z_in=−30):
```
obere Reihe: 5·(10+30) + 10·(20+30) + 5·(10+30) = 5·40 + 10·50 + 5·40 = 200+500+200 = 900
mittlere:    0
untere Reihe: −5·(−30+30) + −10·0 + −5·0 = 0
acc = 900
```

**Bias** (Skala `S_in·S_w = 0.02·0.006 = 0.00012`):
```
BIAS = round(0.3/0.00012) = 2500
acc + BIAS = 900 + 2500 = 3400
```

**Requant** (`M = (S_in·S_w)/S_out = 0.00012/0.05 = 0.0024`):
```
quantize_multiplier(0.0024): frexp → frac≈0.6144, exp=−8 → M0q≈1319413953, shift=−8
mbqm(3400, M0q, −8) ≈ round(3400·0.0024) = round(8.16) = 8
```

**+Z_out, ReLU (dieser Kanal hat ReLU), clamp:**
```
8 + (−8) = 0  → ReLU: 0 bleibt 0  → clamp = 0
```

Der Ausgabepixel ist `0` (INT8). Hätte das Fenster eine stärkere Kante getroffen (größeres
`acc`), käme ein positiver Wert heraus. Genau diese Rechnung läuft in der NPU-Zelle
([T4](T4-npu-hardware.md)) und in [KT11](KT11-mnist-bild-end-to-end.md) an einem echten Bild.

## T2.16 – Der Datenfluss der Skalen (warum es aufgeht)

Ein häufiger Verständnis-Knoten: *Welche Zahl lebt in welcher Skala?* Die Übersicht:

```
q_in        in Skala S_in           (INT8)
q_w         in Skala S_w            (INT8, Z_w=0)
acc = Σ q_w·(q_in−Z_in)   in Skala S_in·S_w   (INT32)  ← Produkt der Skalen!
bias                      in Skala S_in·S_w   (INT32)  ← deshalb hier addiert
M = (S_in·S_w)/S_out                                   ← bringt acc nach S_out
q_out       in Skala S_out          (INT8)
```

Die Kette „geht auf", weil jede Multiplikation die Skalen mitmultipliziert und `M` am Ende
genau den Faktor liefert, der von `S_in·S_w` nach `S_out` umrechnet. Wer diese Skalen-Buchführung
im Kopf hat, versteht jede Zeile von `npu_requant.v` ([KT15](KT15-tflite-referenz-kernel.md)).

## T2.17 – Dynamische vs. statische Quantisierung des Eingangs

Ein letzter praktischer Punkt: Woher kommt `S_in`/`Z_in` der *allerersten* Schicht? Zwei Wege:

- **Statisch** (full-integer, unser Weg): Das `representative_dataset` misst den Eingabebereich
  einmal; `S_in`/`Z_in` stehen fest im `.tflite`. Das Board quantisiert jede Eingabe mit diesen
  festen Werten.
- **Dynamisch:** Pro Eingabe neu `min/max` messen – genauer, aber braucht float zur Laufzeit.
  Für reine INT8-Hardware ungeeignet.

Darum nutzt der Board-Code feste `S_in`/`Z_in` und wendet **dieselbe** Vorverarbeitung wie das
Training an ([KT31.7](KT31-datenvorverarbeitung.md)) – sonst passen Eingabe und gemessener
Bereich nicht zusammen.

> 🦣 **Die Lehre dieses Kapitels.** Quantisierung ist kein grobes Abrunden, sondern eine
> saubere affine Abbildung (`r = S·(q−Z)`) plus ein eleganter Festkomma-Trick für die
> Rückskalierung (`M → M0q·2^−shift`, dann SRDHM + RDBPOT). Weil jeder Schritt in reiner
> Ganzzahl-Arithmetik lebt, lässt er sich **bit-genau** in Hardware gießen – was die nächsten
> Kapitel tun.
