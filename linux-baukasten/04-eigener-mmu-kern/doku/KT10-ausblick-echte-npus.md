# KT10 – Ausblick: von der Mammut-NPU zu echten NPUs und TPUs

Unsere NPU rechnet *ein* Punktprodukt pro Aufruf – ehrlich klein. Dieser Anhang ordnet sie in
die Welt der großen Beschleuniger ein (Google TPU, NPUs in Handys) und zeigt, welche Schritte
die Mammut-NPU in diese Richtung bewegen würden. Kein Marketing, sondern eine nüchterne
Landkarte.

## KT10.1 – Was echte Beschleuniger anders machen: systolische Arrays

Die zentrale Idee großer Matrix-Beschleuniger (Google **TPU**, viele Handy-NPUs) ist das
**systolische Array**: ein zweidimensionales Gitter aus MAC-Zellen, durch das Daten
rhythmisch „pulsieren". Jede Zelle multipliziert-akkumuliert und reicht ihr Ergebnis an den
Nachbarn weiter – so rechnet ein `N×N`-Array ein `N×N`-Matrixprodukt in ~`N` Takten, mit
`N²` Multiplizierern gleichzeitig.

```
  Gewichte strömen von oben ↓            Unsere NPU (zum Vergleich):
   w   w   w                              eine Zeile aus LANES=4 MACs,
 x→[M]→[M]→[M]→   Aktivierungen           sequentiell über NCHUNK Takte.
 x→[M]→[M]→[M]→   strömen von links →     1 Punktprodukt / Zelle,
 x→[M]→[M]→[M]→                           CPU orchestriert die Matrix.
   ↓   ↓   ↓
  Teilsummen akkumulieren nach unten
```

Die TPU v1 hatte ein **256×256**-Array (65.536 MACs) – unsere NPU hat 4. Der Unterschied ist
nicht die Mathematik (es ist dasselbe INT8-MAC + Requant), sondern die **Parallelität** und
vor allem der **Datentransport**: Ein systolisches Array hält die Daten in Bewegung, statt sie
wie wir Wort für Wort über einen MMIO-Bus zu schieben.

## KT10.2 – Dataflow: weight-stationary vs. output-stationary

Große Beschleuniger optimieren, *was* im Array stehen bleibt, um Speicherzugriffe zu sparen:

- **Weight-stationary:** Gewichte bleiben in den Zellen, Aktivierungen strömen durch (gut,
  wenn ein Filter auf viele Patches trifft – genau unser Conv-Fall).
- **Output-stationary:** Teilsummen bleiben, Gewichte und Aktivierungen strömen.
- **Row-stationary** (Eyeriss): Mischform, minimiert Bewegung über alle Datenarten.

Unsere NPU ist – im Kleinen – **weight-stationary**: Der `fast path`/Batch-Modus lädt die
Gewichte einmal und schickt viele A-Patches dagegen ([T5](T5-npu-treiber-cosim.md)). Das ist
genau das richtige Muster für Faltung, nur eben eine Zelle breit statt ein Array.

## KT10.3 – Der nächste Schritt für die Mammut-NPU

Die Profilierung ([T5](T5-npu-treiber-cosim.md)) war eindeutig: ~84 % der Zeit steckt in
CPU-`im2col`, nur ~12 % im MAC. Daraus folgt eine klare Reihenfolge der Verbesserungen:

```mermaid
flowchart LR
  A["1. HW-im2col-Adressgenerator<br/>liest Patches direkt aus der Feature-Map<br/>→ nimmt die 84% CPU-Last weg"]
  B["2. Breiteres MAC (LANES↑) / kleines Array<br/>→ wirkt erst, wenn 1. erledigt ist"]
  C["3. DMA / eigener SDRAM-Port<br/>→ für große Modelle, die nicht on-chip passen"]
  D["4. Quantisierungs-bewusstes Training<br/>→ Genauigkeit bei noch kleineren Bits"]
  A --> B --> C --> D
```

**Wichtig:** Zuerst der `im2col`-Adressgenerator (Punkt 1), *dann* mehr Rechenbreite (Punkt 2).
Mehr MACs ohne gelösten Datentransport würden die 12 % halbieren und am Ganzen fast nichts
ändern – die Lehre aus [KT6](KT6-dsp-bloecke-gw2ar.md). Genau diese Reihenfolge trennt
sinnvolle Hardware-Arbeit von Zahlenspielerei.

## KT10.4 – Quantisierungs-bewusstes Training (QAT)

Unser Weg ist **Post-Training-Quantisierung** (PTQ): erst float trainieren, dann auf INT8
abbilden ([T2](T2-tflite-int8-quantisierung.md)). Für sehr kleine Netze oder noch weniger
Bits (INT4) reicht das manchmal nicht. **Quantization-Aware Training** simuliert die
Rundungsfehler schon *während* des Trainings, sodass das Netz lernt, mit ihnen zu leben – und
bleibt auf INT8 fast so gut wie in float. TensorFlow bringt das mit (`tfmot`); für unsere
Mammut-NPU wäre es der Weg zu noch kleineren Modellen, ohne die Hardware zu ändern.

## KT10.5 – Andere Modelltypen

Unsere NPU kann, was ein Punktprodukt ist: `Dense`, `Conv2D`, `DepthwiseConv2D`. Moderne Netze
nutzen auch:

- **Transformer / Attention** – im Kern viele Matrixprodukte (passt prinzipiell), aber mit
  Softmax-Zwischenschritten, die die CPU macht.
- **RNN / LSTM** – rekurrent, mit Sigmoid/Tanh – bräuchten Aktivierungstabellen.
- **Batch-Normalisierung** – lässt sich in die Gewichte „einfalten" und verschwindet zur
  Inferenz.

Für den Mikrocontroller-/FPGA-Maßstab sind kleine CNNs (Keyword-Spotting, Gestenerkennung,
MNIST) der realistische und sinnvolle Einsatz – genau das Feld von **TFLite-Micro**, in dessen
Nähe die Mammut-NPU spielt.

## KT10.6 – Einordnung: wo die Mammut-NPU steht

| | Mammut-NPU | Handy-NPU | Google TPU v1 |
|---|---|---|---|
| MAC-Einheiten | 4 | ~Tausende | 65.536 |
| Datentyp | INT8 | INT8/FP16 | INT8 |
| Datentransport | MMIO, Wort für Wort | DMA + SRAM-Hierarchie | 24 MiB on-chip + Array |
| Zweck | lernen & verstehen | App-Inferenz | Rechenzentrum |

Der Wert der Mammut-NPU liegt nicht im Durchsatz, sondern darin, dass **jede Schicht –
von TensorFlow bis zum DSP-Block – offen, nachrechenbar und bit-genau** ist. Keine Black Box.
Wer sie verstanden hat, versteht auch, was in den großen Beschleunigern passiert – nur eben
tausendfach breiter.

> 🦣 **Die Lehre dieses Anhangs – und des ganzen Bandes.** Eine NPU ist ein MAC plus
> Requantisierung plus cleverer Datentransport. Wir haben den MAC und die Requantisierung
> bit-genau gebaut und bewiesen; der Datentransport ist – ehrlich gemessen – der nächste
> Schritt. Von hier führt ein gerader, verständlicher Weg zu den großen systolischen Arrays der
> Welt. Nicht größer, aber vollständig durchschaut: das ist der Sinn des Selberbauens. 🦣
