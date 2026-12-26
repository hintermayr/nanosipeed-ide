# KT9 – Glossar und Abkürzungen

Nachschlagewerk für alle Begriffe des Bandes – von „Aktivierung" bis „Zero-Point". Verweise
in eckigen Klammern zeigen auf das Kapitel, das den Begriff einführt.

## Maschinelles Lernen

**Aktivierungsfunktion** – nichtlineare Funktion `φ` nach der gewichteten Summe eines Neurons
(ReLU, Sigmoid, Tanh, Softmax). Ohne sie bliebe ein Netz linear. [T0.9]

**Argmax** – Index des größten Vektorelements; wählt die wahrscheinlichste Klasse am
Netzausgang. [T1]

**Backpropagation** – Algorithmus, der die Gradienten aller Gewichte effizient per Kettenregel
rückwärts durchs Netz berechnet. [KT2]

**Batch** – Stapel von Beispielen, die gemeinsam durchs Netz laufen; erste Tensor-Achse. [T0.3]

**Bias** – additiver Term je Neuron (`z = w·x + b`). [T0.2]

**CNN** (Convolutional Neural Network) – Netz mit Faltungsschichten, Standard für Bilder. [T0.3]

**Dense / Fully-Connected** – Schicht, in der jedes Neuron alle Eingänge sieht; ein
Matrix×Vektor. [T1.4]

**Epoche** – ein vollständiger Durchlauf durch den gesamten Trainingsdatensatz. [T1.6]

**Faltung (Convolution)** – gleitendes Skalarprodukt eines Filters übers Bild. [KT4]

**Filter / Kernel** – kleine Gewichtsmatrix einer Faltung, lernt ein lokales Muster. [KT4.1]

**Forward Pass** – Rechnung von der Eingabe zur Ausgabe (Inferenz). [T0.3]

**Gewicht (Weight)** – gelernter multiplikativer Parameter. [T0.1]

**Gradient** – Vektor der Ableitungen des Verlusts nach allen Gewichten; zeigt bergauf. [T0.4]

**Gradientenabstieg** – Optimierung durch kleine Schritte entgegen dem Gradienten. [T0.4]

**im2col** – Umformung einer Faltung in ein Matrixprodukt, indem jedes Fenster zur Spalte
wird. [KT4.5]

**Inferenz** – Anwenden eines trainierten Netzes (nur Forward Pass); was die NPU beschleunigt.

**Keras** – High-Level-API in TensorFlow zum Bauen/Training von Netzen. [T0.5]

**Klassifikation** – Aufgabe, eine Eingabe einer von K Klassen zuzuordnen. [T0.14]

**Kreuzentropie** – Verlustfunktion für Klassifikation; klein bei hoher Wahrscheinlichkeit der
richtigen Klasse. [T0.10]

**Logit** – rohe (un-softmaxte) Ausgabezahl einer Klasse. [T1.4]

**Loss / Verlust** – Maß, wie falsch das Netz liegt; wird minimiert. [T0.4]

**MaxPooling** – Verkleinern durch Maximum über ein Fenster; keine Gewichte. [KT4.6]

**MLP** (Multi-Layer Perceptron) – Netz aus mehreren Dense-Schichten. [KT2]

**MNIST** – Standard-Datensatz: 70.000 handgeschriebene Ziffern 28×28. [T1.1]

**Neuron** – kleinster Baustein: gewichtete Summe + Bias + Aktivierung. [T0.2]

**Normierung** – Skalieren der Eingaben (z. B. `/255` auf 0…1) für stabiles Training. [T1.3]

**Optimizer** – Regel, wie der Gradient angewandt wird (SGD, Momentum, Adam). [T0.11]

**Overfitting / Überanpassung** – Netz lernt Trainingsdaten auswendig, generalisiert
schlecht. [T0.4]

**Perzeptron** – historisches einzelnes lernendes Neuron; kann nur linear trennen. [T0.8]

**ReLU** – `max(0, x)`; die dominante Aktivierung, hardware-freundlich. [T0.9]

**Repräsentativer Datensatz** – echte Beispieleingaben, mit denen TFLite die
Aktivierungs-Skalen misst. [T2.4]

**Softmax** – macht aus Logits Wahrscheinlichkeiten (Summe 1). [T0.5]

**Tensor** – Zahlengitter beliebig vieler Achsen (Skalar/Vektor/Matrix als Spezialfälle). [KT3]

**TensorFlow** – Open-Source-Framework für maschinelles Lernen. [T0.5]

**Training** – Lernen der Gewichte aus Beispielen (Forward + Backward + Update). [T0.4]

**Underfitting** – Netz zu schwach/zu kurz trainiert; auch Trainingsgenauigkeit niedrig. [T1.8]

## Quantisierung & Arithmetik

**Affine Quantisierung** – `r = S·(q − Z)`: lineare Abbildung float ↔ int. [T2.2]

**Festkomma (Fixed-Point)** – Ganzzahl mit fest gemerkter Skala `2⁻ⁿ`. [KT5]

**gemmlowp** – Googles Festkomma-Bibliothek hinter TFLites INT8-Kerneln. [T2.6]

**INT8** – 8-Bit-Ganzzahl (−128…127); das Zahlenformat der NPU. [T0.6]

**MultiplyByQuantizedMultiplier (mbqm)** – `acc·M` als Festkomma: `srdhm` dann `rdbpot`. [T2.6]

**Per-axis / Per-tensor** – ein Scale je Ausgabekanal bzw. ein Scale für den ganzen Tensor.
[T2.3]

**Q-Format (Qm.n)** – `m` Vor-, `n` Nachkommabits einer Festkommazahl. [KT5.2]

**Quantisierungsfehler** – kleiner Rundungsfehler durch das 256-Stufen-Raster. [T2.2]

**QuantizeMultiplier** – zerlegt float `M` in `(M0q, shift)` via `frexp`. [T2.6]

**Requantisierung** – INT32-Akkumulator zurück auf INT8 bringen (×M, +bias, +zp, clamp). [T2.5]

**RoundingDivideByPOT (rdbpot)** – gerundete Division durch `2ᵉ`. [T2.7]

**SaturatingRoundingDoublingHighMul (srdhm)** – verdoppeltes, gerundetes oberes 32-Bit-Produkt.
[T2.7]

**Sättigung (Saturation)** – Überlauf auf den Randwert klemmen statt umlaufen. [KT5.5]

**Scale (S)** – wie viel echter Wert eine Quantisierungsstufe entspricht. [T2.2]

**Zero-Point (Z)** – die int-Zahl, die der echten 0.0 entspricht. [T2.2]

**Zweierkomplement** – Darstellung negativer Ganzzahlen; oberstes Bit = Vorzeichen. [KT5.4]

## Hardware & FPGA

**ALU54D** – 54-Bit-Addierer/Akku-Primitive des Gowin-DSP. [KT6.2]

**Bitstream (.fs)** – die Konfigurationsdatei, die das FPGA „verdrahtet". [T3.5]

**BSRAM / BRAM** – Block-RAM: kleiner schneller On-Chip-Speicher. [T3.5]

**CDC (Clock Domain Crossing)** – sichere Datenübergabe zwischen zwei Taktdomänen. [T3.4]

**CLINT** – Core-Local Interruptor: Maschinen-Timer + Software-IRQ. [T3.4]

**DSP-Block** – fest verdrahteter Multiplizierer/Akku im FPGA; trägt den MAC. [KT6]

**DFF** – D-Flipflop: 1-Bit-Register. [T3.5]

**Fmax** – maximale Taktfrequenz = 1 / längster kombinatorischer Pfad. [T3.5]

**GW2AR-18C** – der Gowin-FPGA des Tang Nano 20K. [T3.5]

**LUT4** – Look-Up-Table mit 4 Eingängen: beliebige 4-Bit-Logik. [T3.5]

**MAC (Multiply-Accumulate)** – Multiplizieren und Aufsummieren; das NPU-Herz. [T4.2]

**MMIO (Memory-Mapped I/O)** – Peripherie über Speicheradressen ansprechen. [T3.4]

**MULT9X9 / MULT18X18 / MULT36X36** – DSP-Multiplizierer-Primitiven. [KT6.2]

**nextpnr-himbaechel** – Place&Route-Werkzeug (platziert und verdrahtet). [T3.5]

**NPU** – hier: kleiner INT8-MMIO-Beschleuniger (nicht neuronale CPU). [T4]

**openFPGALoader** – flasht den Bitstream aufs Board. [T6.7]

**PLIC** – Platform-Level Interrupt Controller: externe IRQs. [T3.4]

**RV32IMA** – RISC-V 32-Bit mit Integer-/Multiply-/Atomic-Erweiterungen. [T3.1]

**Scratchpad** – kleiner lokaler Speicher der NPU (A/W/R). [T4.4]

**SoC (System-on-Chip)** – Kern + Speicher + Peripherie auf einem Chip. [T3.4]

**Sv32** – RISC-V-Seitentabellenschema für 32-Bit-virtuellen Speicher. [T3.1]

**Synthese (yosys)** – übersetzt Verilog in eine FPGA-Netzliste. [T3.5]

**Tang Nano 20K** – das verwendete FPGA-Board (Sipeed). [T3.5]

**TLB** – Translation Lookaside Buffer: cacht Adressübersetzungen der MMU. [T3.2]

> 🦣 **Hinweis.** Dieses Glossar ist bewusst knapp – die ausführliche Erklärung steht jeweils im
> verlinkten Kapitel. Wer einen Begriff hier findet, findet dort das „Warum".
