# KT25 – Ein zweites Modell: Keyword-Spotting

MNIST ist der Klassiker – aber die NPU kann mehr. Dieser Anhang skizziert ein zweites,
realistisches Mini-Projekt: **Keyword-Spotting** („ja"/"nein"/Rest aus dem Mikrofon). Es zeigt,
dass derselbe Weg (TF → INT8 → NPU) auch für Audio trägt, und wiederholt die Entwurfsregeln an
einem neuen Beispiel.

## KT25.1 – Das Problem

Ein kleines Gerät soll auf wenige Sprachkommandos reagieren, ohne Cloud, in Echtzeit. Das ist
das Paradebeispiel für **TFLite-Micro** – und genau die Größenklasse, für die eine kleine NPU
gemacht ist. Aufgabe: 1 Sekunde Audio → Klasse aus `{ja, nein, unbekannt, Stille}`.

## KT25.2 – Von Audio zu einem „Bild": MFCC

Rohes Audio (16.000 Abtastwerte/s) ist für ein CNN ungeeignet. Man verwandelt es in ein
**Spektrogramm** bzw. **MFCC** (Mel-Frequency Cepstral Coefficients) – eine 2D-Karte
„Zeit × Frequenz", die wie ein kleines Graustufenbild aussieht:

```
Frequenz ↑   (ein MFCC-"Bild", z.B. 49×10)
  hoch | . . @ @ . . . . . .
       | . @ @ @ @ . . . . .
  tief | @ @ @ . . @ @ @ . .
       +------------------- Zeit →
```

Damit ist das Audio-Problem auf ein **Bild-Klassifikationsproblem** zurückgeführt – und unser
CNN-Wissen aus [T1](T1-modell-erstellen.md)/[KT4](KT4-faltung-im-detail.md) gilt eins zu eins.
Die MFCC-Berechnung (FFT, Mel-Filter, Log, DCT) macht die CPU einmal pro Fenster; sie ist kein
Punktprodukt und damit kein NPU-Job.

## KT25.3 – Das Modell (NPU-freundlich entworfen)

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input((49, 10, 1)),                 # MFCC-"Bild"
    tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Conv2D(16, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(4),                            # 4 Klassen
])
```

Dieselben Regeln wie in [T1.11](T1-modell-erstellen.md): nur `Conv2D`/`Dense`, nur ReLU, klein
gehalten. Rund 5.000 Gewichte – passt on-chip, ideal für die NPU.

## KT25.4 – Der Weg ist identisch

Ab hier ändert sich **nichts** gegenüber MNIST:

```mermaid
flowchart LR
  A["Audio → MFCC<br/>(CPU, einmalig)"] --> B["INT8-Quantisierung<br/>(TFLite, T2)"]
  B --> C["Parameter ziehen<br/>(quantize.py, T6)"]
  C --> D["Orchestrierung<br/>Conv/ReLU/Pool/FC/Argmax (T5)"]
  D --> E["NPU rechnet Punktprodukte<br/>(T4)"]
```

Derselbe Treiber (`npu.h`), dieselbe Quantisierung, dieselbe Co-Sim-Infrastruktur. Nur die
Eingabe ist ein MFCC- statt eines Pixel-Bildes, und es gibt 4 statt 10 Klassen. **Das ist der
Beweis, dass der Band-4-Weg allgemein ist** – nicht auf MNIST zugeschnitten.

## KT25.5 – Echtzeit-Schleife auf dem Board

```c
for (;;) {
    audio_capture(buf, 16000);          // 1 s Mikrofon (CPU/Peripherie)
    mfcc(buf, mfcc_img);                // Audio → 49×10 (CPU)
    quantize(mfcc_img, q_in);           // float → INT8 (CPU)
    conv_layer(base, q_in, ...);        // NPU + im2col
    // ... ReLU, Pool, Conv, FC ...
    int kw = argmax(logits, 4);         // Entscheidung (CPU)
    if (kw == JA)  led_gruen();
    if (kw == NEIN) led_rot();
}
```

Bei ~4 ms pro Inferenz ([KT19.7](KT19-rechenuebungen-teil2.md)) bleibt zwischen den
1-Sekunden-Fenstern reichlich Zeit – Echtzeit ist bequem erreichbar.

## KT25.6 – Grenzen und Realismus

Ehrlich bleiben: Keyword-Spotting mit 4 Klassen ist machbar; echte Sprach­erkennung (Tausende
Wörter, Grammatik) ist es nicht – das sind große Netze (Transformer), die weder on-chip passen
noch nur aus Punktprodukten bestehen. Die Mammut-NPU spielt in der Liga **TFLite-Micro**:
kleine, feste Aufgaben (Keyword, Geste, Anomalie, einfache Bildklassen). Genau dort ist sie
aber vollwertig – und genau dort braucht die Welt am häufigsten „KI am Rand".

> 🦣 **Die Lehre dieses Anhangs.** Derselbe Weg – TF trainieren, INT8 quantisieren, auf der NPU
> rechnen – trägt weit über MNIST hinaus, sobald man das Problem in ein „Bild" übersetzt (bei
> Audio: MFCC). Treiber, Quantisierung und Co-Sim bleiben unverändert. Die NPU ist kein
> Einzweck-Ding, sondern ein kleiner, allgemeiner Punktprodukt-Beschleuniger für Edge-Modelle.
