# Store Description — Volume 3: The Interfaces
*Peripherals, networking and crypto*

Source code: https://github.com/hintermayr/nanosipeed-ide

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
