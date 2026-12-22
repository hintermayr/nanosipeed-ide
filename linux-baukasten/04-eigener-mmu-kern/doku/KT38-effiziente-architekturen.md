# KT38 – Effiziente Architekturen: weniger Rechnen, gleiche Leistung

Für kleine Hardware zählt jede Multiplikation. Dieser Anhang zeigt die Tricks, mit denen moderne
Netze (MobileNet & Co.) bei gleicher Genauigkeit **viel weniger** rechnen – und welche davon auf
unsere NPU passen.

## KT38.1 – Die teure Standard-Faltung

Eine normale `Conv2D` mit `C_out` Filtern `K×K` auf `C_in` Kanälen kostet pro Ausgabepixel:

```
Multiplikationen = K · K · C_in · C_out
Beispiel: 3×3, 64→128 Kanäle = 9·64·128 = 73728 pro Pixel
```

Bei vielen Pixeln summiert sich das enorm. Hier setzen die Effizienz-Tricks an.

## KT38.2 – Depthwise Separable Convolution

Die Idee: die Faltung in **zwei billige Schritte** zerlegen:

1. **Depthwise:** jeder Eingangskanal wird *einzeln* mit einem `K×K`-Filter gefaltet (kein
   Mischen der Kanäle). Kosten: `K·K·C_in`.
2. **Pointwise (1×1):** eine `1×1`-Faltung mischt die Kanäle. Kosten: `C_in·C_out`.

```
Standard:   K·K·C_in·C_out
Separable:  K·K·C_in  +  C_in·C_out
Beispiel (3×3, 64→128):  73728   vs.   9·64 + 64·128 = 576 + 8192 = 8768   → ~8× weniger!
```

Fast dieselbe Genauigkeit, ein Bruchteil der Rechnung. Das ist der Kern von **MobileNet** – und
der Grund, warum ML auf Handys läuft.

## KT38.3 – Passt das auf die Mammut-NPU?

Ja – und zwar ohne HW-Änderung:

- **Depthwise** (`DepthwiseConv2D`) ist pro Kanal ein kleines Punktprodukt (`K·K` Werte) → ein
  `npu_cell` je Ausgabepixel und Kanal.
- **Pointwise (1×1)** ist exakt eine Dense-Schicht pro Pixel ([KT19.4](KT19-rechenuebungen-teil2.md))
  → `npu_cell` über `C_in` Werte.

Beide sind Punktprodukte, also NPU-Jobs. Ein MobileNet-artiges Mini-Netz würde auf unserer NPU
laufen – mit deutlich weniger NPU-Aufrufen als eine Standard-Faltung gleicher Leistung. Für ein
Board mit knappem Takt ist das genau die richtige Architektur.

## KT38.4 – Weitere Spar-Tricks

| Trick | Idee | NPU-tauglich? |
|---|---|---|
| **1×1-Bottleneck** | Kanäle erst runter-, dann hochprojizieren | ✅ (Dense-artig) |
| **Globales Pooling statt großer Dense** | `GlobalAveragePooling` am Ende spart riesige FC-Matrix | ✅ (Pooling = CPU) |
| **Gruppierte Faltung** | Kanäle in Gruppen, weniger Verbindungen | ✅ |
| **Pruning** | kleine Gewichte auf 0 setzen, dünn rechnen | teilweise (dünne MACs) |
| **INT4/Binär** | noch weniger Bits | HW-Änderung nötig |

Die ersten vier passen ins NPU-Schema (Punktprodukte + CPU-Glue). Nur noch kleinere Bitbreiten
(INT4) bräuchten eine andere Hardware.

## KT38.5 – Die Rechnung für den Entwurf

Beim Entwurf eines NPU-Modells hilft eine einfache Kosten-Schätzung:

```
NPU-Aufrufe ≈ Σ_Schichten (Anzahl Ausgabe-Elemente)
Takte ≈ Σ (Ausgabe-Elemente · (NCHUNK + Overhead))
```

Weil der Overhead pro Aufruf (im2col, start, poll) dominiert ([T5.5](T5-npu-treiber-cosim.md)),
zählt vor allem die **Anzahl der Aufrufe** – und die senken genau die Effizienz-Architekturen.
Weniger, größere Punktprodukte schlagen viele winzige.

## KT38.6 – Die Lehre für kleine Hardware

Effiziente Architekturen gewinnen nicht durch mehr Rechenleistung, sondern durch **weniger
Rechnen bei gleicher Leistung**. Depthwise-separable Faltung ist der Star: ~8× weniger
Multiplikationen, kaum Genauigkeitsverlust, voll NPU-tauglich. Für ein Board mit 4 MAC-Spuren und
knappem Takt ist die *Architektur* oft der größere Hebel als die Hardware – man rechnet das
Richtige weniger oft, statt das Gleiche schneller.

> 🦣 **Die Lehre dieses Anhangs.** Die billigste Multiplikation ist die, die man gar nicht
> rechnet. Depthwise-separable Faltung und 1×1-Bottlenecks liefern MobileNet-Effizienz – und weil
> beide Punktprodukte sind, passen sie direkt auf unsere NPU. Guter Modell-Entwurf schlägt mehr
> MAC-Spuren.
