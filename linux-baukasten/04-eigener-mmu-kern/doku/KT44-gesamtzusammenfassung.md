# KT44 – Der ganze Band in einem Bild

Zum Abschluss ein Rückblick, der alle Fäden zusammenführt: Wie hängt alles zusammen – vom Neuron
bis zum DSP-Block? Dieser Anhang ist die Landkarte des ganzen Bandes.

## KT44.1 – Die große Kette

```mermaid
flowchart TB
  N["Neuron: Punktprodukt + Aktivierung (T0)"] --> M["Modell: Schichten stapeln, trainieren (T1)"]
  M --> Q["Quantisieren: float32 → INT8 (T2)"]
  Q --> H["Hardware: NPU auf dem Prozessor (T3, T4)"]
  H --> D["Treiber + bit-genaue Co-Sim (T5)"]
  D --> B["Aufs Board: flashen, npu! (T6)"]
  B --> I["NPU Studio: die Werkbank (T7)"]
  N -.rote Faden: das PUNKTPRODUKT.-> H
```

**Der rote Faden ist das Punktprodukt.** Es ist das Neuron (T0), die Matrixzeile (KT3), das
Faltungsfenster (KT4), der INT8-Akkumulator (T2), das MAC-Rechenwerk (T4), die NPU-Zelle (T5).
Alles in diesem Band ist eine Variation über diese eine Operation – und genau sie gießt die
Hardware in DSP-Blöcke.

## KT44.2 – Die drei Zahlenwelten

| Welt | Format | wo | Kapitel |
|---|---|---|---|
| Lernen | float32 | PC/GPU, TensorFlow | T0, T1, KT2, KT30 |
| Schrumpfen | float32 → INT8 | TFLite-Konverter | T2, KT5, KT36 |
| Rechnen | INT8 | Mammut-NPU auf FPGA | T4, KT6, KT11 |

Die Architektur bleibt gleich; nur die Zahlen wechseln ihr Kleid. Dieser Formatwechsel ist der
Kern des Bandes – und der Grund, warum ein Netz, das in float trainiert wurde, bit-genau in
INT8-Hardware rechnen kann.

## KT44.3 – Die Arbeitsteilung CPU ↔ NPU

```
NPU (Hardware):   Punktprodukte  (Conv, Dense)  ← das Rechenintensive
CPU (RISC-V):     im2col, ReLU, Pooling, Argmax,
                  Orchestrierung, Vorverarbeitung ← ~84% der Zeit
```

Die NPU nimmt der CPU die Multiplizier-Akkumulier-Arbeit ab, nicht die Ablaufsteuerung. Die
Profilierung ([T5.5](T5-npu-treiber-cosim.md)) zeigte: Für kleine Schichten ist das System
**orchestrierungs-gebunden** – der nächste HW-Schritt ist ein `im2col`-Generator
([KT43](KT43-npu-erweitern.md)), nicht mehr Rechenwerk.

## KT44.4 – Was bit-genau bewiesen ist

```
✅ MAC, Requantisierung, Treiber:            bit-genau (Unit-Benches)
✅ End-zu-End-CNN gegen numpy/TFLite:        bit-genau (Co-Sim, Fuzz 8/8)
✅ NPU-Monitor-Board:                        synthetisiert, passt (~48% LUT, ~35,7 MHz)
✅ Lauf auf echter Hardware:                 NPU aus MicroPython (bare-metal + Linux/dev-mem), bit-genau
✅ echtes trainiertes .tflite (Dense):       bit-genau durch den Kern (S16.5, gen_tflm_real.py, 5/5)
✅ echtes TF-CNN-.tflite (Conv/Pool/FC):      bit-genau durch den Kern (S16.5, gen_tflm_cnn_real.py, 5/5)
```

Drei unabhängige Implementierungen derselben Mathematik (TFLite-Idee, Python, Verilog,
[KT15.6](KT15-tflite-referenz-kernel.md)) müssen übereinstimmen – das ist die Grundlage des
„bit-genau".

## KT44.5 – Die Leitlinien des Projekts

Was dieses Projekt trägt und über es hinaus gilt ([KT20.7](KT20-projektgeschichte.md)):

1. **Ehrlicher Zuschnitt** – ein Punktprodukt-Beschleuniger, keine „neuronale CPU".
2. **Bottom-up mit Verifikation** – jede Stufe getestet, bevor die nächste kommt.
3. **Bit-genau, mehrfach unabhängig** – Referenz, Nachbau, Hardware.
4. **Erst messen, dann optimieren** – der vermutete Engpass ist oft nicht der echte.
5. **Weglassen ist Design** – jede nicht gebaute Komponente ist begründet.
6. **Ehrlich dokumentieren** – was bewiesen ist, was nicht, und warum.

## KT44.6 – Wo man weiterliest

- **ML vertiefen:** [KT2](KT2-backpropagation-herleitung.md) (Backprop),
  [KT37](KT37-wahrscheinlichkeit-statistik.md) (Statistik), [KT38](KT38-effiziente-architekturen.md)
  (effiziente Netze).
- **Hardware vertiefen:** [KT6](KT6-dsp-bloecke-gw2ar.md) (DSP),
  [KT34](KT34-wie-ein-fpga-funktioniert.md) (FPGA), [KT17](KT17-soc-speicherbus.md) (Bus).
- **Selber machen:** [KT42](KT42-eigenes-projekt-rezept.md) (Rezept),
  [KT43](KT43-npu-erweitern.md) (NPU erweitern), [KT10](KT10-ausblick-echte-npus.md) (Ausblick).

## KT44.7 – Das Schlusswort

Dieser Band hatte ein kühnes Ziel: ein neuronales Netz mit TensorFlow bauen, auf 8 Bit
schrumpfen und auf **selbstgebauter** Hardware rechnen lassen – vollständig durchschaut, bit für
bit. Das Ergebnis ist klein: vier MAC-Spuren, 48 % eines winzigen FPGA, ein Punktprodukt pro
Aufruf. Aber es ist **ganz** verstanden – vom Neuron bis zum DSP-Block, von TensorFlow bis zum
Bitstream, ohne Black Box an irgendeiner Stelle.

Das ist der Sinn des Selberbauens: nicht das Größte zu haben, sondern das Eigene ganz zu
begreifen. Von hier führt ein gerader, verständlicher Weg zu den großen Beschleunigern der Welt
([KT10](KT10-ausblick-echte-npus.md)) – systolische Arrays, tausendfach breiter, aber derselbe
Kern: das Punktprodukt.

> 🦣 **Das letzte Wort.** Eine NPU ist ein MAC plus Requantisierung plus cleverer
> Datentransport. Wir haben den MAC und die Requantisierung bit-genau gebaut und bewiesen, den
> Datentransport ehrlich vermessen und den nächsten Schritt benannt. Klein, aber vollständig
> durchschaut – vom Mammut selbst gebaut. 🦣
