# KT20 – Projektgeschichte und Designentscheidungen

Dieser abschließende Anhang erzählt, *wie* die NPU entstand – welche Entscheidungen getroffen
wurden, welche Irrwege sich als lehrreich erwiesen, und warum das Ergebnis so aussieht, wie es
aussieht. Technikgeschichte im Kleinen, als Orientierung für eigene Projekte.

## KT20.1 – Die Ausgangslage

Am Anfang stand ein funktionierender, selbstgebauter Linux-Prozessor (Bände 1–3): ein
RV32IMA-Kern mit MMU, SoC, Peripherie, L1-Cache, SDRAM über zwei Taktdomänen. Die Frage:
*Kann dieser winzige Rechner auch „KI"?* Nicht als Schlagwort, sondern konkret: ein
quantisiertes TensorFlow-Lite-Netz ausführen, mit Hardware-Beschleunigung.

**Erste Entscheidung – ehrlicher Zuschnitt.** Keine „neuronale CPU", kein Marketing. Das Ziel
wurde bewusst klein gesteckt: ein **INT8-DSP-Beschleuniger**, der *ein Punktprodukt* rechnet –
den heißen Kern jeder Conv-/FC-Schicht. Die Schicht-Orchestrierung bleibt bei der CPU. Dieser
nüchterne Zuschnitt zieht sich durch den ganzen Band.

## KT20.2 – Die Reihenfolge der Bausteine

Das Projekt wuchs in klaren Stufen, jede verifiziert, bevor die nächste begann:

```mermaid
flowchart TB
  P0["P0: MAC (Punktprodukt → INT32)"] --> P1["P1: MMIO-Hülle + Scratchpads"]
  P1 --> P2["P2: SoC-Integration @0x0200E"]
  P2 --> P3["P3: Treiber npu.h + CPU/NPU-Co-Sim"]
  P3 --> P4a["P4a: TFLite/gemmlowp-Requant (bit-genau 87/87)"]
  P4a --> P4b["P4a+: Multi-Layer-MLP-Co-Sim (Fuzz 60/60)"]
  P4b --> P4c["P4a++: Conv via im2col (Fuzz 20/20)"]
  P4c --> P4d["P4a+++: ganzes CNN (Fuzz 8/8)"]
  P4d --> OPT["Opt: fast-path (−19%), Batch-Modus, Profiling"]
```

**Entscheidung – bottom-up mit Verifikation.** Erst das MAC isoliert (eigene Bench), dann die
MMIO-Hülle, dann die Integration. Jede Stufe hatte ihren Test, bevor die nächste draufsetzte.
Das verhinderte, dass sich Fehler über mehrere Schichten versteckten – genau die Disziplin aus
[KT16](KT16-fehlersuche-bitgenau.md).

## KT20.3 – Die prägenden Irrwege

Lehrreicher als die Erfolge waren die Sackgassen:

- **Der `gp`-Bug** ([KT14](KT14-crt0-linker-baremetal.md)): tagelang „unmöglicher" Unsinn, bis
  klar war, dass nicht initialisierter Global Pointer `const`-Arrays ins Leere lesen ließ. Lehre:
  bei Bare-metal zuerst die Laufzeitumgebung verdächtigen.
- **Der Batch-Modus** ([T4.8](T4-npu-hardware.md)): sauber gebaut, HW-Schleife über Patches –
  und gemessen **~0 %** Gewinn. Weil der Engpass woanders lag. Lehre: **erst messen, dann
  optimieren**. Der Batch-Modus ist trotzdem im Band, weil der Irrweg selbst die Lektion ist.
- **NPU + Forwarding-Kern** ([T4.6](T4-npu-hardware.md)): beide zusammen platzieren nicht
  (LUT4 93 %). Eine Kapazitäts-, keine Logikfrage. Lehre: Fläche ist eine echte Ressource, über
  die man genauso bewusst entscheiden muss wie über Takt.

## KT20.4 – Die wichtigste Messung

Das Profiling ([T5.5](T5-npu-treiber-cosim.md), [KT13](KT13-cosim-testbench-innen.md)) ergab:
~12 % NPU-MMIO, ~84 % CPU-`im2col`/Orchestrierung. **Das hat die ganze Projektrichtung
gedreht:** Nicht mehr MACs, nicht DMA – der nächste sinnvolle Baustein ist ein
Hardware-`im2col`-Adressgenerator. Diese eine Zahl war mehr wert als jede Durchsatz-Schätzung
vorab. Entscheidung: **die Architektur folgt der Messung**, nicht der Intuition.

## KT20.5 – Was bewusst *nicht* gebaut wurde

| Weggelassen | Warum |
|---|---|
| DMA-Controller | Engpass ist nicht der Bus, sondern `im2col` (Messung) |
| Fließkomma-Pfad | passt nicht in INT8-Hardware; TFLite-full-integer genügt |
| größeres MAC-Array | wirkt erst, wenn der Datentransport gelöst ist |
| eigener SDRAM-Port für die NPU | Modelle passen on-chip; ein Master genügt |
| Sigmoid/Tanh in HW | ReLU reicht und ist geschenkt |

**Weglassen ist auch Design.** Jede dieser Entscheidungen ist begründet – meistens durch eine
Messung oder eine klare Reichweiten-Überlegung. Ein kleines, vollständig verstandenes System
ist mehr wert als ein großes, halb durchschautes.

## KT20.6 – Der ehrliche Stand

Am Ende dieses Bandes gilt:

- **Bit-genau bewiesen (Simulation):** MAC, Requantisierung, Treiber, End-zu-End-CNN gegen
  numpy/TFLite-Referenz, hundertfach per Fuzzing.
- **Synthese:** NPU-Monitor-Board baut durch (0 Fehler), passt (~48 % LUT), ~35,7 MHz.
- **Auf echter Hardware gelaufen:** MicroPython spricht die NPU auf dem Tang Nano an – bare-metal
  und unter dem eigenen Linux-Kern (via `/dev/mem`), bit-genau wie die Co-Sim ([T7.10](T7-npu-studio-ide.md)).
- **Echtes TensorFlow-`.tflite`:** erledigt – ein mit TensorFlow trainiertes und voll
  INT8-quantisiertes Dense-Netz läuft bit-genau durch den echten Kern
  ([S16.5](S16-npu-tflite-board.md), `gen_tflm_real.py`, 5/5) – und ebenso ein echtes
  TF-**CNN**-`.tflite` (Conv/MaxPool/Conv/FC) über denselben Offload-Pfad
  (`gen_tflm_cnn_real.py`, 5/5). Damit steht am Ende kein synthetischer Platzhalter mehr: beide
  Modelltypen kommen aus echtem TensorFlow.

Keine dieser Aussagen ist beschönigt – die Status-Tabellen in
[T6](T6-modell-aufs-board.md)/[T7](T7-npu-studio-ide.md) sagen dasselbe. Ehrlichkeit über das,
was bewiesen ist und was nicht, ist Teil der Ingenieursarbeit, nicht ihr Gegenteil.

## KT20.7 – Was man mitnimmt

Für eigene Projekte destilliert:

1. **Zuschnitt ehrlich wählen** – lieber ein kleines Ding ganz als ein großes halb.
2. **Bottom-up bauen, jede Stufe testen** – Fehler nicht über Schichten verstecken.
3. **Bit-genau prüfen, mehrfach unabhängig** – Referenz, Nachbau, Hardware.
4. **Erst messen, dann optimieren** – der vermutete Engpass ist oft nicht der echte.
5. **Weglassen ist Design** – jede nicht gebaute Komponente ist eine bewusste Entscheidung.
6. **Ehrlich dokumentieren** – was bewiesen ist, was nicht, und warum.

> 🦣 **Die Lehre dieses Anhangs – und das Schlusswort des Bandes.** Eine NPU zu bauen hat wenig
> mit Zauberei und viel mit Handwerk, Messen und ehrlicher Buchführung zu tun. Vom Neuron
> ([T0](T0-einfuehrung-tensorflow.md)) über die Quantisierung ([T2](T2-tflite-int8-quantisierung.md))
> bis zum DSP-Block ([KT6](KT6-dsp-bloecke-gw2ar.md)) ist jeder Schritt offen und nachrechenbar.
> Das Ergebnis ist klein – aber vollständig verstanden. Und genau darin liegt der Wert des
> Selberbauens. 🦣
