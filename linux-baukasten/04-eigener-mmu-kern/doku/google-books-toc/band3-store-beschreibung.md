# Store-Beschreibung / Store Description — Band 3

Quelltext / Code: https://github.com/hintermayr/nanosipeed-ide

---

## Deutsch — Band 3: Ich baue die Schnittstellen für meinen Prozessor und Linux
*Peripherie, Krypto, Netzwerk und Feldbus*

Ein Prozessor wird erst durch seine Schnittstellen nützlich. Band 3 erweitert den
selbstgebauten RISC-V-SoC um echte Peripherie – in Hardware (Verilog) und mit den passenden
Treibern unter Linux und MicroPython.

Du baust und programmierst CAN-Bus mit CANopen-Stack, PWM, SPI, I2C und I2S, eine
HDMI/DVI-Grafikausgabe, PS/2-Tastatur und SD-Karte. Beim Netzwerk geht es von Ethernet und
TCP/IP über den WIZnet W5500 bis zu einem EtherCAT-Slave im FPGA, dazu Socket-Programmierung
und SSH. Für Sicherheit sorgen eigene Krypto-Einheiten: SHA-256 und AES-128 in Hardware. Zum
Abschluss reizt du die Taktgrenze aus (SDRAM-Wand, L1-Cache), setzt einen Pipeline-Kern ein und
baust sogar einen INT8-NPU-Beschleuniger samt dem Weg vom TensorFlow-Modell aufs Board.

**Das steckt drin:**
- CAN/CANopen, PWM, SPI, I2C, I2S – Hardware und Treiber
- Grafik (HDMI/DVI), PS/2-Tastatur, SD-Karte und ein SHA-256d-Bitcoin-Miner im Code
- Ethernet & TCP/IP, WIZnet W5500 unter Linux, EtherCAT-Slave im FPGA, Sockets und SSH
- Krypto in Hardware: SHA-256 und AES-128, mit Algorithmus und Programmierung
- MicroPython auf dem eigenen Kern, eigene Peripherie von der Idee zum Treiber
- Taktgrenze, L1-Cache, Pipeline-Kern und ein INT8-NPU-Beschleuniger

---

## English — Volume 3: I Build the Interfaces for My Processor and Linux
*Peripherals, Crypto, Networking and Fieldbus*

A processor only becomes useful through its interfaces. Volume 3 extends the self-built RISC-V
SoC with real peripherals — in hardware (Verilog) and with matching drivers under Linux and
MicroPython.

You build and program a CAN bus with a CANopen stack, PWM, SPI, I2C and I2S, an HDMI/DVI
graphics output, a PS/2 keyboard and an SD card. Networking spans Ethernet and TCP/IP, the
WIZnet W5500, and an EtherCAT slave in the FPGA, plus socket programming and SSH. Security comes
from your own crypto units: SHA-256 and AES-128 in hardware. Finally you push the clock limit
(the SDRAM wall, an L1 cache), drop in a pipelined core, and even build an INT8 NPU accelerator
together with the path from a TensorFlow model onto the board.

**What's inside:**
- CAN/CANopen, PWM, SPI, I2C, I2S — hardware and drivers
- Graphics (HDMI/DVI), PS/2 keyboard, SD card and a SHA-256d Bitcoin miner in code
- Ethernet & TCP/IP, the WIZnet W5500 under Linux, an EtherCAT slave in the FPGA, sockets and SSH
- Crypto in hardware: SHA-256 and AES-128, with algorithm and programming
- MicroPython on your own core, and adding your own peripheral from idea to driver
- The clock limit, an L1 cache, a pipelined core and an INT8 NPU accelerator
