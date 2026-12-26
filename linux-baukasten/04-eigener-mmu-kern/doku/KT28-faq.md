# KT28 – Häufige Fragen (FAQ)

Zum Abschluss die Fragen, die beim Lesen immer wieder aufkommen – kurz und ehrlich beantwortet,
mit Verweis aufs Kapitel, das in die Tiefe geht.

## Grundsätzliches

**Ist das eine „neuronale CPU"?**
Nein. Es ist ein kleiner **INT8-MMIO-Beschleuniger**, der *ein Punktprodukt* rechnet. Die
Schicht-Orchestrierung macht die normale RISC-V-CPU. Der ehrliche Scope zieht sich durch den
ganzen Band ([T4](T4-npu-hardware.md), [KT20](KT20-projektgeschichte.md)).

**Läuft da wirklich TensorFlow drauf?**
TensorFlow trainiert am PC. Aufs Board kommt das **INT8-quantisierte** Netz, dessen
Punktprodukte bit-genau wie TensorFlow Lite gerechnet werden ([T2](T2-tflite-int8-quantisierung.md),
[T5](T5-npu-treiber-cosim.md)). TensorFlow selbst läuft nicht auf dem FPGA.

**Ist das schon auf echter Hardware gelaufen?**
Ja. Die NPU-Logik ist **simulativ bit-genau** bewiesen **und auf dem Tang Nano bestätigt**:
MicroPython spricht die NPU sowohl bare-metal als auch unter dem eigenen Linux-Kern (via
`/dev/mem`) an, die Ergebnisse stimmen mit der Co-Sim überein ([T7.10](T7-npu-studio-ide.md)).
Ein mit TensorFlow trainiertes, voll INT8-quantisiertes `.tflite` läuft inzwischen bit-genau
durch den echten Kern ([S16.5](S16-npu-tflite-board.md) – Dense-Netz, 5/5) – und ebenso ein
echtes TF-**CNN**-`.tflite` (Conv/MaxPool/Conv/FC) über denselben Offload-Pfad
(`gen_tflm_cnn_real.py`, 5/5). Beide kommen aus echtem TensorFlow; ein synthetischer
Platzhalter ist nirgends mehr nötig.

## Technik

**Warum INT8 und nicht float?**
4× kleiner, DSP-Multiplizierer winzig, Netze robust gegen die Rundung – und ein FPGA hat keine
billige Fließkomma-Einheit ([T0.6](T0-einfuehrung-tensorflow.md), [KT6](KT6-dsp-bloecke-gw2ar.md)).

**Warum nur ReLU, kein Sigmoid?**
ReLU ist `max(0,x)` – ein Vergleich, in INT8 geschenkt. Sigmoid/Tanh bräuchten Tabellen
([T0.9](T0-einfuehrung-tensorflow.md)).

**Warum macht die CPU das `im2col` und nicht die NPU?**
Die NPU rechnet Punktprodukte; `im2col` ist Adressrechnung/Umkopieren. Genau das ist der
gemessene Flaschenhals (~84 %) – der nächste sinnvolle HW-Schritt wäre ein
`im2col`-Adressgenerator ([T5.5](T5-npu-treiber-cosim.md), [KT10](KT10-ausblick-echte-npus.md)).

**Bringt ein DMA-Controller etwas?**
Nein, gemessen kaum – der Engpass ist nicht der Bus, sondern die CPU-Orchestrierung
([T5.5](T5-npu-treiber-cosim.md), [KT17](KT17-soc-speicherbus.md)).

**Warum passt die NPU nicht mit dem Forwarding-Kern zusammen?**
Beide zusammen sprengen die FPGA-Kapazität (LUT4 93 %). Für ein Board-Design mit NPU den
Interlock-Kern nehmen oder den SoC verschlanken ([T4.6](T4-npu-hardware.md)).

**Was ist der häufigste Bug?**
Ein nicht gesetzter Global Pointer (`gp`) – `const`-Arrays lesen dann Müll. Symptom:
völliger Unsinn, obwohl die Logik stimmt ([KT14](KT14-crt0-linker-baremetal.md),
[KT16](KT16-fehlersuche-bitgenau.md)).

## Praxis

**Welche `-march`-Option brauche ich?**
Mindestens `rv32im` (das `m` für Multiply!), fürs Board mit CSR `rv32ima_zicsr`. Ohne `m`
fehlt `__mulsi3` ([KT14.5](KT14-crt0-linker-baremetal.md)).

**Welche Baudrate hat die Konsole?**
Beim Monitor-Board (27 MHz) **115200**; beim großen SoC `sysclk/27`
([KT26](KT26-serielle-konsole-deploy.md)).

**Wie prüfe ich auf dem Board, ob die NPU lebt?**
`npu!` im Monitor – erwartet `acc=10, RESULT=10` für `A=[1,2,3,4]·W=[1,1,1,1]`
([T6.8](T6-modell-aufs-board.md)).

**Kann ich eigene Modelle aufspielen?**
Ja – solange sie klein, Conv/Dense-basiert und ReLU-only sind. Keyword-Spotting ist ein
realistisches zweites Beispiel ([KT25](KT25-zweites-modell-keyword.md)).

**Wie groß darf ein Modell sein?**
Die Gewichte sollten on-chip passen; eine Zelle muss in `DEPTH=64` Scratchpad-Wörter passen
(256 INT8), sonst in mehrere Aufrufe zerlegen ([KT19.5](KT19-rechenuebungen-teil2.md)).

**Wie schnell ist eine Inferenz?**
Für das Mini-CNN ~4 ms bei ~35,7 MHz (~230/s) – für Edge-Demos reichlich
([KT19.7](KT19-rechenuebungen-teil2.md)).

## Weiterlernen

**Wo fange ich an, wenn ich ML neu bin?**
[T0](T0-einfuehrung-tensorflow.md) (Neuron, Netz, Training) → [T1](T1-modell-erstellen.md)
(selbst bauen) → [KT2](KT2-backpropagation-herleitung.md) (die Mathematik dahinter).

**Wo fange ich an, wenn ich Hardware neu bin?**
[T3](T3-prozessor-architektur.md) (Prozessor + FPGA-Grundlagen) →
[KT27](KT27-zahlensysteme-bits.md)/[KT5](KT5-festkomma-arithmetik.md) (Bits/Festkomma) →
[T4](T4-npu-hardware.md) (die NPU).

**Wie geht es nach diesem Band weiter?**
[KT10](KT10-ausblick-echte-npus.md): systolische Arrays, HW-`im2col`, QAT – der Weg zu
größeren Beschleunigern, ohne die Durchschaubarkeit zu verlieren.

> 🦣 **Die Lehre dieses Anhangs.** Die meisten Fragen laufen auf dasselbe hinaus: ehrlicher
> Scope (ein Punktprodukt-Beschleuniger), bewusste Entscheidungen (INT8, ReLU, ein Bus) und
> gemessene statt geratene Prioritäten (im2col vor mehr MACs). Wer das verinnerlicht, hat den
> Band verstanden – und kann ihn für eigene Projekte weiterdenken. 🦣
