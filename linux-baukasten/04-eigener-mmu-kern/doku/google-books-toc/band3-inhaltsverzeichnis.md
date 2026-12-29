# Inhaltsverzeichnis / Table of Contents — Band 3

> Fuer die Google-Play-Books-Verkaufsseite. Deutsch zuerst, danach Englisch.

---

## Deutsch — Band 3: Ich baue die Schnittstellen für meinen Prozessor und Linux
*Peripherie, Krypto, Netzwerk und Feldbus*

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

**Inhaltsverzeichnis**

- E1 – CAN-Bus & CANopen-Stack
- CANH – CAN-Kommunikation komplett: Hardware-Controller und CANopen
- V12 – Der CANopen-Nachrichtenfluss auf dem Bus
- E2 – PWM, SPI, I2C, I2S (Hardware + Treiber)
- E3 – Grafik (HDMI/DVI), Tastatur, SD-Karte, Ethernet
- PS2 – Die PS/2-Schnittstelle (Tastatur)
- PINS – Pin-Übersicht: alle Anschlüsse des eigenen SoC
- V11 – Ein SD-Blocklesezugriff (CMD17) Takt für Takt
- E4 – Ethernet & TCP/IP: eine ausführliche Einführung
- WIZ – Ethernet mit dem WIZnet W5500 (SPI-Anbindung)
- WIZL – Netzwerk unter Linux: den W5500 aus der Shell steuern
- ECAT – EtherCAT verstehen: Funktionsweise, warum kein WIZnet, und der Weg zum FPGA-Slave
- ECATS – EtherCAT-Slave: das Datagramm-Grundgerüst im FPGA
- E5 – Socket-Programmierung und Kommunikation
- E6 – SSH und Sicherheit: was dazugehört und wie der Weg dahin aussieht
- SSHK – Die erste SSH-Grundlage: SHA-256 und HMAC in Software
- CR – Die Kryptoeinheit: SHA-256 in Hardware (für SSH)
- CRP – Die Kryptoeinheit im Detail: Algorithmus, Hardware und Programmierung
- AESU – Die AES-128-Kryptoeinheit: Algorithmus, Hardware und Programmierung
- S6 – MicroPython bauen und aufspielen
- S13 – MicroPython nutzen: REPL, eigene Skripte, Grenzen
- S10 – Eine eigene Peripherie hinzufügen (von der Idee zum getesteten Treiber)
- S14 – Die Taktgrenze ausreizen: SDRAM-Wand, Serial→SD-Update und ein L1-Cache
- S15 – Der Pipeline-Kern im SoC: Drop-in, die Fmax-Überraschung und die Jagd auf den kritischen Pfad
- S16 – Der INT8-NPU-Beschleuniger: Architektur und der Weg vom TensorFlow-Modell aufs Board
- K3 – Code-Durchgang: der CANopen-Slave (`canopen.c`)
- K7 – PWM, SPI, I2C & I2S im Code
- K8 – SD-Karte & FAT-Mount im Code
- K9 – Ethernet & Webserver im Code (W5500)
- K10 – MicroPython auf dem eigenen RISC-V (Code-Durchgang)
- K13 – Der SHA-256d-Bitcoin-Miner im Code
- K14 – HDMI/DVI-Ausgabe im Code (TMDS, Pixel, Timing)
- Anhang C – Fehlerkatalog (alle Fallen)
- C2 – Fehlerkatalog, erweitert: die Fallen aus der Praxis
- Anhang D – Glossar
- D2 – Glossar, erweitert
- UE3 – Übungen, Aufgaben und Lösungen (Band 3)
- Stichwortverzeichnis

---

## English — Volume 3: I Build the Interfaces for My Processor and Linux
*Peripherals, Crypto, Networking and Fieldbus*

Source code: https://github.com/hintermayr/nanosipeed-ide

**Contents**

- E1 – CAN Bus & CANopen Stack
- CANH – Complete CAN Communication: Hardware Controller and CANopen
- V12 – The CANopen message flow on the bus
- E2 – PWM, SPI, I2C, I2S (hardware + drivers)
- E3 – Graphics (HDMI/DVI), Keyboard, SD Card, Ethernet
- PS2 – The PS/2 Interface (Keyboard)
- PINS – Pin Overview: all connections of the custom SoC
- V11 – An SD Block Read (CMD17) Clock by Clock
- E4 – Ethernet & TCP/IP: a thorough introduction
- WIZ – Ethernet with the WIZnet W5500 (SPI Connection)
- WIZL – Networking under Linux: Controlling the W5500 from the Shell
- ECAT – Understanding EtherCAT: How It Works, Why Not a WIZnet, and the Path to an FPGA Slave
- ECATS – EtherCAT Slave: the Datagram Base Skeleton in the FPGA
- E5 – Socket Programming and Communication
- E6 – SSH and Security: What It Involves and What the Path There Looks Like
- SSHK – The First SSH Foundation: SHA-256 and HMAC in Software
- CR – The Crypto Unit: SHA-256 in Hardware (for SSH)
- CRP – The Crypto Unit in Detail: Algorithm, Hardware and Programming
- AESU – The AES-128 Crypto Unit: Algorithm, Hardware and Programming
- S6 – Building and Flashing MicroPython
- S13 – Using MicroPython: REPL, Your Own Scripts, Limits
- S10 – Adding Your Own Peripheral (From Idea to Tested Driver)
- S14 – Pushing the Clock Limit: the SDRAM Wall, Serial→SD Update and an L1 Cache
- S15 – The Pipelined Core in the SoC: Drop-in, the Fmax Surprise and the Hunt for the Critical Path
- S16 – The INT8 NPU Accelerator: Architecture and the Path from the TensorFlow Model to the Board
- K3 – Code Walkthrough: the CANopen Slave (`canopen.c`)
- K7 – PWM, SPI, I2C & I2S in code
- K8 – SD Card & FAT Mount in Code
- K9 – Ethernet & Web Server in Code (W5500)
- K10 – MicroPython on Our Own RISC-V (Code Walkthrough)
- K13 – The SHA-256d Bitcoin Miner in Code
- K14 – HDMI/DVI Output in Code (TMDS, Pixel, Timing)
- Appendix C – Troubleshooting (all the traps)
- C2 – Extended Error Catalog: Traps from Practice
- Appendix D – Glossary
- D2 – Glossary, extended
- UE3 – Exercises, Tasks and Solutions (Volume 3)
- Index

> Note: 3 of these English chapter titles are translations provided for the
> store listing; the corresponding chapters are not yet published in English.
