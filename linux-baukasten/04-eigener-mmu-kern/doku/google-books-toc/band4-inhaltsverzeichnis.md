# Inhaltsverzeichnis / Table of Contents — Band 4

> Fuer die Google-Play-Books-Verkaufsseite. Deutsch zuerst, danach Englisch.

---

## Deutsch — Band 4: TensorFlow Lite mit Mammut
*Jetzt baue ich eine NPU zu meinem Linux-Prozessor*

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

**Inhaltsverzeichnis**

- T0 – Was ist TensorFlow? Eine Reise vom Neuron bis zur Mammut-NPU
- T1 – Das TensorFlow-Modell bauen und trainieren (Schritt für Schritt)
- T2 – INT8-Quantisierung mit TensorFlow Lite
- T3 – Die Prozessor-Architektur: RISC-V-Kern, SoC und wie das alles gebaut wird
- T4 – Die NPU-Hardware: MAC, Requantisierung, MMIO
- T5 – Der Treiber und die Co-Simulation
- T6 – Schritt für Schritt: das Modell aufs Board
- T7 – NPU Studio: die eigene IDE
- T8 – Das TensorFlow-Modell in Jupyter Lab erstellen
- KT1 – Arbeitsmaterial: der NPU-Code zum Nachbauen
- KT2 – Backpropagation komplett hergeleitet
- KT3 – Lineare Algebra und Tensoren für ML
- KT4 – Faltung (Convolution) im Detail
- KT5 – Festkomma-Arithmetik von Grund auf
- KT6 – Die DSP-Blöcke des GW2AR und wie der MAC darauf landet
- KT7 – Vollständige Listings
- KT8 – Rechenübungen mit Lösungen
- KT9 – Glossar und Abkürzungen
- KT10 – Ausblick: von der Mammut-NPU zu echten NPUs und TPUs
- KT11 – Ein MNIST-Bild von Anfang bis Ende
- KT12 – Der Referenzgenerator `gen_cnn.py`
- KT13 – Die Co-Sim-Testbench von innen
- KT14 – Bare-metal-Startup: `crt0.S` und das Linker-Skript
- KT15 – Die TFLite-Referenz-Kernel
- KT16 – Fehlersuche: wie man eine Bit-Abweichung findet
- KT17 – Der SoC-Speicherbus im Detail
- KT18 – Trainingsexperimente: Parameter verstehen durch Messen
- KT19 – Rechenübungen, Teil 2 (Fortgeschritten)
- KT20 – Projektgeschichte und Designentscheidungen
- KT21 – Softmax, Wahrscheinlichkeiten und Entscheidungen
- KT22 – Modelle bewerten: Genauigkeit, Konfusion, Precision/Recall
- KT23 – RISC-V-Assembler-Grundlagen
- KT24 – Wie die MMU Linux ermöglicht
- KT25 – Ein zweites Modell: Keyword-Spotting
- KT26 – Die serielle Konsole und das Deploy-Protokoll
- KT27 – Zahlensysteme und Bit-Tricks
- KT28 – Häufige Fragen (FAQ)
- KT29 – Die Keras-API im Überblick
- KT30 – Gradientenabstieg-Varianten im Detail
- KT31 – Datenvorverarbeitung im Detail
- KT32 – Ein vollständiges Trainings-Log gelesen
- KT33 – Die MNIST-Konfusionsmatrix analysiert
- KT34 – Wie ein FPGA funktioniert
- KT35 – Verifikationsstrategie und Testabdeckung
- KT36 – Von float zu fix: ein kompletter Schicht-Dump nebeneinander
- KT37 – Wahrscheinlichkeit und Statistik fürs ML
- KT38 – Effiziente Architekturen: weniger Rechnen, gleiche Leistung
- KT39 – KI am Rand: Energie, Latenz und warum INT8 auf dem FPGA
- KT40 – Die vollständige SoC-Peripherie
- KT41 – Von MNIST zu schwereren Aufgaben
- KT42 – Ein eigenes Projekt von A bis Z (das Rezept)
- KT43 – Die NPU erweitern
- KT45 – Die NPU auf echter Hardware prüfen: Beispiele zum Nachrechnen
- KT46 – MicroPython spricht mit der NPU
- KT44 – Der ganze Band in einem Bild
- W1 – Workshop: Vom Neuron zur NPU (mit Aufgaben und Lösungen)

---

## English — Volume 4: TensorFlow Lite with Mammut
*Now I Build an NPU for My Linux Processor*

Source code: https://github.com/hintermayr/nanosipeed-ide

**Contents**

- T0 – What Is TensorFlow? A Journey from the Neuron to the Mammoth NPU
- T1 – Building and Training the TensorFlow Model (Step by Step)
- T2 – INT8 Quantization with TensorFlow Lite
- T3 – The Processor Architecture: RISC-V Core, SoC and How It All Is Built
- T4 – The NPU Hardware: MAC, Requantization, MMIO
- T5 – The Driver and the Co-Simulation
- T6 – Step by Step: the Model onto the Board
- T7 – NPU Studio: Your Own IDE
- T8 – Creating the TensorFlow Model in Jupyter Lab
- KT1 – Working Material: the NPU Code to Rebuild
- KT2 – Backpropagation Derived in Full
- KT3 – Linear Algebra and Tensors for ML
- KT4 – Convolution in Detail
- KT5 – Fixed-Point Arithmetic from the Ground Up
- KT6 – The DSP Blocks of the GW2AR and How the MAC Maps onto Them
- KT7 – Complete Listings
- KT8 – Calculation Exercises with Solutions
- KT9 – Glossary and Abbreviations
- KT10 – Outlook: from the Mammoth NPU to Real NPUs and TPUs
- KT11 – An MNIST Image from Start to Finish
- KT12 – The Reference Generator `gen_cnn.py`
- KT13 – The Co-Sim Testbench from the Inside
- KT14 – Bare-Metal Startup: `crt0.S` and the Linker Script
- KT15 – The TFLite Reference Kernels
- KT16 – Debugging: How to Find a Single-Bit Deviation
- KT17 – The SoC Memory Bus in Detail
- KT18 – Training Experiments: Understanding Parameters by Measuring
- KT19 – Calculation Exercises, Part 2 (Advanced)
- KT20 – Project History and Design Decisions
- KT21 – Softmax, Probabilities and Decisions
- KT22 – Evaluating Models: Accuracy, Confusion, Precision/Recall
- KT23 – RISC-V Assembly Basics
- KT24 – How the MMU Makes Linux Possible
- KT25 – A Second Model: Keyword Spotting
- KT26 – The Serial Console and the Deploy Protocol
- KT27 – Number Systems and Bit Tricks
- KT28 – Frequently Asked Questions (FAQ)
- KT29 – The Keras API at a Glance
- KT30 – Gradient-Descent Variants in Detail
- KT31 – Data Preprocessing in Detail
- KT32 – Reading a Complete Training Log
- KT33 – Analyzing the MNIST Confusion Matrix
- KT34 – How an FPGA Works
- KT35 – Verification Strategy and Test Coverage
- KT36 – From Float to Fixed: a Complete Layer Dump Side by Side
- KT37 – Probability and Statistics for ML
- KT38 – Efficient Architectures: Less Computation, Same Performance
- KT39 – AI at the Edge: Energy, Latency and Why INT8 on the FPGA
- KT40 – The Complete SoC Peripherals
- KT41 – From MNIST to Harder Tasks
- KT42 – Your Own Project from A to Z (the Recipe)
- KT43 – Extending the NPU
- KT45 – Testing the NPU on Real Hardware: Worked Examples
- KT46 – MicroPython Talks to the NPU
- KT44 – The Whole Volume in One Picture
- W1 – Workshop: From the Neuron to the NPU (with Exercises and Solutions)

> Note: 56 of these English chapter titles are translations provided for the
> store listing; the corresponding chapters are not yet published in English.
