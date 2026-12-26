# KT31 – Datenvorverarbeitung im Detail

„Daten rein, Modell raus" – aber *wie* die Daten hineinkommen, entscheidet oft über Erfolg oder
Scheitern. Dieser Anhang sammelt die Vorverarbeitungs-Techniken, die ein Netz braucht, mit
Beispielen und dem Bezug zur Quantisierung.

## KT31.1 – Warum überhaupt vorverarbeiten?

Netze lernen mit kleinen Gewichten und kleinen Schritten. Eingaben im Bereich 0…255 (Pixel) oder
mit stark unterschiedlichen Größenordnungen (Temperatur in °C, Druck in Pa) lassen das Training
divergieren oder kriechen. Vorverarbeitung bringt alle Eingaben auf einen **gemeinsamen,
handlichen Bereich**.

## KT31.2 – Normalisierung vs. Standardisierung

**Normalisierung** (Min-Max) → Bereich [0,1]:
```
x' = (x − min) / (max − min)
Pixel: x' = x / 255           (min=0, max=255)
```

**Standardisierung** (Z-Score) → Mittelwert 0, Streuung 1:
```
x' = (x − μ) / σ              (μ = Mittelwert, σ = Standardabweichung)
```

Für Bilder reicht meist `/255`; für Tabellen mit unterschiedlichen Einheiten ist
Standardisierung besser. **Wichtig:** `μ`/`σ` immer nur aus dem **Trainingssatz** schätzen und
auf Validierung/Test *dieselben* Werte anwenden – sonst leakt Testwissen.

## KT31.3 – Labels aufbereiten

| Form | wann | Keras-Loss |
|---|---|---|
| Ganzzahl `3` | kompakt, Standard | `SparseCategoricalCrossentropy` |
| One-Hot `[0,0,0,1,0,…]` | wenn Loss es verlangt | `CategoricalCrossentropy` |

One-Hot: `tf.keras.utils.to_categorical(y, num_classes=10)`. Für MNIST nehmen wir die kompakten
int-Labels (sparse) – ein Byte statt zehn.

## KT31.4 – Die Form stimmt machen

Conv-Schichten wollen `[H, W, C]`, Dense `[Features]`. MNIST kommt als `[28,28]` – die
Kanal-Achse fehlt:
```python
x = x[..., None]        # (N,28,28) → (N,28,28,1)
```
Fast jeder Keras-Fehler „expected ndim=4, got 3" ist genau dieser fehlende Kanal
([KT3.5](KT3-lineare-algebra-tensoren.md)).

## KT31.5 – Aufteilen: Train / Val / Test

```python
# aus einem Trainingssatz 10% Validierung abzweigen:
n = len(x); k = int(0.9*n)
xtr, xval = x[:k], x[k:]
ytr, yval = y[:k], y[k:]
# ODER direkt in fit:
model.fit(x, y, validation_split=0.1)
```
Vorher **mischen** (`shuffle`), damit die Validierung nicht zufällig nur eine Ziffer enthält.
Der Testsatz bleibt getrennt und unberührt ([KT22.5](KT22-modelle-bewerten.md)).

## KT31.6 – `tf.data`-Pipelines

Für große Datenmengen ein Fließband statt alles in den RAM:
```python
ds = (tf.data.Dataset.from_tensor_slices((x, y))
        .shuffle(10000).batch(128).prefetch(tf.data.AUTOTUNE))
```
`shuffle` gegen Reihenfolge-Lernen, `batch` für Häppchen, `prefetch` überlappt Laden und
Rechnen. Vorverarbeitung kann man als `.map(fn)` einhängen – sie läuft dann parallel zum
Training.

## KT31.7 – Der kritische Punkt: Board = Training

**Die Vorverarbeitung auf dem Board muss exakt die des Trainings sein.** Hat das Modell mit
`/255` trainiert, muss das C-Programm auf dem Board *dieselbe* Skalierung anwenden, bevor es
quantisiert:
```c
float xf = pixel / 255.0f;                 // wie im Training!
int8_t q = (int8_t)(roundf(xf / S_in) + Z_in);   // dann quantisieren
```
Weicht die Board-Vorverarbeitung ab (z. B. kein `/255`), sieht die NPU völlig andere Zahlen –
das Ergebnis ist falsch, obwohl Modell und Hardware stimmen. Einer der häufigsten
„fast-richtig"-Fehler ([T6.11](T6-modell-aufs-board.md), [KT16](KT16-fehlersuche-bitgenau.md)).

## KT31.8 – Checkliste

1. Form korrekt? (`[H,W,C]` / `[Features]`, Batch-Achse).
2. Wertebereich normiert/standardisiert? (`μ`/`σ` nur aus Training).
3. Labels im passenden Format (sparse/one-hot)?
4. Gemischt und sauber in Train/Val/Test geteilt?
5. **Board-Vorverarbeitung identisch zum Training?**

> 🦣 **Die Lehre dieses Anhangs.** Vorverarbeitung ist kein Vorgeplänkel, sondern Teil des
> Modells: Normieren, Form, Labels, saubere Aufteilung. Und der oft übersehene Punkt für dieses
> Projekt – die Vorverarbeitung auf dem Board muss der des Trainings **bit-gleich** entsprechen,
> sonst rechnet die beste NPU das Falsche.
