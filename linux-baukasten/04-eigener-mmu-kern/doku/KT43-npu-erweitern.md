# KT43 – Die NPU erweitern

Die Mammut-NPU ist bewusst minimal. Dieser Anhang sammelt konkrete Erweiterungsideen – mit
ehrlicher Einschätzung von Aufwand und Nutzen, geordnet nach dem, was die Messung
([T5.5](T5-npu-treiber-cosim.md)) empfiehlt.

## KT43.1 – Die Rangliste (nach gemessenem Nutzen)

```mermaid
flowchart TB
  A["1. im2col-Adressgenerator (HW)<br/>Nutzen: GROSS (greift die 84% an)<br/>Aufwand: mittel-hoch"]
  B["2. Breiteres MAC (LANES 4→8/16)<br/>Nutzen: erst NACH 1. spürbar<br/>Aufwand: niedrig"]
  C["3. Per-Channel-Bias/Quant-Puffer<br/>Nutzen: spart Register-Schreibzugriffe<br/>Aufwand: niedrig"]
  D["4. Aktivierungs-LUT (Sigmoid/Tanh)<br/>Nutzen: neue Modelltypen<br/>Aufwand: mittel"]
  E["5. DMA / eigener SDRAM-Port<br/>Nutzen: nur für große Modelle<br/>Aufwand: hoch"]
  A --> B --> C --> D --> E
```

**Die goldene Regel aus der Profilierung:** Zuerst der `im2col`-Adressgenerator (Punkt 1) – alles
andere wirkt erst, wenn der Datentransport nicht mehr der Engpass ist
([KT10](KT10-ausblick-echte-npus.md), [KT6.5](KT6-dsp-bloecke-gw2ar.md)).

## KT43.2 – (1) Der im2col-Adressgenerator

Heute kopiert die CPU jeden Faltungs-Patch Wort für Wort ins A-Scratchpad – das sind die ~84 %.
Ein Hardware-Modul, das die Patch-Adressen selbst aus der Feature-Map rechnet (Höhe, Breite,
Kanal, Stride) und das Scratchpad direkt füllt, würde die CPU fast vollständig entlasten:

```
CPU heute:   for jeden Patch: 9 Wörter einzeln schreiben  (teuer)
HW-Generator: NPU liest Patch selbst aus dem Speicher      (CPU gibt nur Parameter)
```

Aufwand: ein neues Adressrechen-Modul + ein Lese-Port in den Speicher. Nutzen: der mit Abstand
größte – es greift den gemessenen Flaschenhals direkt an.

## KT43.3 – (2) Breiteres MAC

`LANES` von 4 auf 8 oder 16 zu erhöhen ist fast geschenkt (DSP-Budget reicht,
[KT19.2](KT19-rechenuebungen-teil2.md)): mehr INT8-Produkte pro Takt, kürzere Punktprodukte.
**Aber:** Es halbiert nur die 12 % MAC-Zeit und ändert am Ganzen fast nichts – *solange* der
`im2col`-Engpass (Punkt 1) nicht gelöst ist. Danach wird es sinnvoll. Reihenfolge beachten.

## KT43.4 – (3) Quant-Parameter-Puffer je Kanal

Bei per-axis-Quantisierung ([T2.12](T2-tflite-int8-quantisierung.md)) schreibt der Treiber
`M0`/`shift`/`bias`/`zp` pro Kanal neu. Ein kleiner On-Chip-Puffer (ein Satz je Kanal, einmal
geladen) spart diese Schreibzugriffe im Batch-Modus. Kleiner Aufwand, kleiner, aber realer
Nutzen – reduziert die MMIO-Runden weiter.

## KT43.5 – (4) Aktivierungs-LUT

Heute kann die NPU nur ReLU (ein Vergleich). Eine kleine Nachschlagetabelle (256 Einträge INT8)
würde beliebige Aktivierungen erlauben (Sigmoid, Tanh, Swish) – für Modelltypen, die sie
brauchen. Aufwand: ein BSRAM + Adressierung am Ausgang. Nutzen: erweitert die Modellklasse,
ist aber für die typischen ReLU-CNNs ([KT38](KT38-effiziente-architekturen.md)) unnötig.

## KT43.6 – (5) DMA / eigener Speicherport

Ein DMA-Master, der Daten selbst holt, klingt verlockend – aber die Messung sagt klar: **lohnt
nicht** für kleine Schichten, weil der Bus nicht der Engpass ist
([T5.5](T5-npu-treiber-cosim.md), [KT17.4](KT17-soc-speicherbus.md)). Erst für *große* Modelle,
die nicht on-chip passen und aus dem SDRAM streamen müssen, würde ein eigener Port helfen.
Hoher Aufwand, enger Nutzen – bewusst zurückgestellt.

## KT43.7 – Was man beim Erweitern NICHT vergessen darf

Jede HW-Änderung muss durch dieselbe Verifikation ([KT35](KT35-verifikationsstrategie.md)):
Unit-Bench → Co-Sim → Fuzzing, bit-genau gegen numpy. Eine Erweiterung, die die Bit-Genauigkeit
bricht, ist keine Verbesserung. Und: Die Fläche prüfen – NPU + Forwarding passen schon heute
nicht zusammen ([T4.6](T4-npu-hardware.md)); jede Erweiterung frisst weiter LUTs/Routing.

## KT43.8 – Die Grundhaltung

Erweitern heißt nicht „alles einbauen", sondern „den gemessenen Engpass angreifen". Die
Profilierung hat die Reihenfolge vorgegeben: `im2col`-Generator zuerst, der Rest danach. Diese
Disziplin – Messung vor Ausbau – ist mehr wert als jede Einzelidee.

> 🦣 **Die Lehre dieses Anhangs.** Die NPU lässt sich auf viele Arten erweitern – aber die
> Messung ordnet sie: Hardware-`im2col` zuerst (greift die 84 %), dann breiteres MAC, Quant-Puffer,
> Aktivierungs-LUT, DMA zuletzt. Erweitern mit Augenmaß, bit-genau verifiziert und mit Blick aufs
> Flächenbudget – nicht „größer um des Größeren willen".
