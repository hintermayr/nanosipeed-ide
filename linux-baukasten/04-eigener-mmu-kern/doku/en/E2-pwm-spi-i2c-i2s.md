# E2 – PWM, SPI, I2C, I2S (hardware + drivers)

A processor only becomes useful through **peripherals**: it must control the outside
world (motors, LEDs), talk to chips (sensors, memory) and output sound. This chapter
gives our own RISC-V four classic interfaces – as memory-mapped hardware
(`periph_mac.v`) with matching drivers (`periph_demo.c`).

## E2.1 PWM – analog effect from digital pins

**PWM** (pulse-width modulation) switches a pin on/off very quickly; the ratio (duty
cycle) determines the *average* voltage – ideal for LED brightness, motor speed or servo
control.

```
   Tastgrad 25%:  ▔▁▁▁▔▁▁▁▔▁▁▁   (wenig „an")
   Tastgrad 75%:  ▔▔▔▁▔▔▔▁▔▔▔▁   (viel „an")
```
The core `pwm.v` compares a free-running counter with the **duty register**:
`out = (cnt < duty)`. Driver: simply write the register.
```c
PWM_DUTY = 0x80;   // 128/256 = 50% Tastgrad
```

## E2.2 SPI – talk to chips fast

**SPI** (Serial Peripheral Interface) is a fast, synchronous bus with four lines:
**SCK** (clock), **MOSI** (master→slave), **MISO** (slave→master), **CS**
(chip select). Per transfer the master shifts one byte out and simultaneously one in.

```
   SCK   ▁▔▁▔▁▔▁▔▁▔▁▔▁▔▁▔
   MOSI  ⟨b7⟩⟨b6⟩ ... ⟨b0⟩
   MISO  ⟨r7⟩⟨r6⟩ ... ⟨r0⟩
```
Driver (`spi_master.v`): write byte into TX (starts), wait for !busy, read RX.
```c
unsigned r = spi_xfer(0x3C);   // sendet 0x3C, liefert empfangenes Byte
```
🔧 **Verification:** in **loopback** (MISO ← MOSI) the received byte must equal the sent
one (`rx == tx`).

## E2.3 I2C – many chips on two lines

**I2C** uses only **two** lines (SDA, SCL) for many devices, each with a **7-bit
address**. Sequence: START → address+R/W → ACK → data+ACK → STOP. The lines are
**open-drain** (pull-up resistors required).

```
   START  Adr(7)+RW  ACK  Daten(8)  ACK  ...  STOP
     │                └ Slave zieht SDA low = „verstanden"
```
Driver (`i2c_master.v`): set address + data, trigger `start_wr`/`start_rd`, wait for
!busy, read `ackerr`/`rdata`.
```c
i2c_write(0x50, 0x42);           // schreibt 0x42 an Gerät 0x50
unsigned v = i2c_read(0x50);     // liest ein Byte
```
🔧 **Verification:** against a slave model (`i2c_slave_model.v`, address 0x50, read byte
0xA5) – write ACK ok and read == 0xA5.

## E2.4 I2S – digital sound

**I2S** (Inter-IC Sound) transfers audio samples to a DAC. Three lines: **BCLK**
(bit clock), **LRCK** (left/right select), **SD** (serial data, MSB first).

```
   LRCK  ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔│▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁   (high=rechts, low=links)
   SD    ⟨L15⟩...⟨L0⟩      ⟨R15⟩...⟨R0⟩
```
The new core `i2s_tx.v` generates BCLK/LRCK itself and serializes a stereo 16-bit
sample. Driver: write the sample register.
```c
I2S_SAMPLE = (0x5678 << 16) | 0x1234;   // L=0x1234, R=0x5678
```
For real sound, an external **I2S DAC** (e.g. PCM5102) is connected to BCLK/LRCK/SD. You
generate a tone by feeding the sample register at the rate of the sampling frequency with
the values of a sine table (via timer interrupt).

## E2.5 All together: `periph_mac.v`

All four hang on a register block (base `0x0200_3000`):

| Offset | Register |
|--------|----------|
| 0x00 | PWM_DUTY |
| 0x10 / 0x14 | SPI_TX / SPI_STAT |
| 0x20/0x24/0x28/0x2C | I2C ADDR/WDATA/CTRL/STAT |
| 0x30 | I2S_SAMPLE |

🔧 **Overall verification:**
```bash
./sim_periph.sh      # erwartet: PASS 4/4 (Firmware) + TB-PASS 3/3
```
Checked: SPI loopback, I2C write/read, and in the testbench PWM duty cycle + I2S
activity.

## E2.6 The "stacks" / driver idea

On top of the bare registers you build convenient **driver functions** (the "stack"
principle):
- **PWM:** `pwm_set_percent(p)`, `servo_angle(deg)`.
- **SPI:** `spi_cs(n); spi_xfer(b);` → on top of it e.g. a flash or sensor protocol.
- **I2C:** `i2c_reg_write(dev, reg, val)` / `i2c_reg_read(dev, reg)` → standard for
  sensors (temperature, acceleration …).
- **I2S:** a sample-output routine (sine/WAV) via timer.

These driver layers encapsulate the hardware and make application code portable – exactly
as the SBI does for Linux.

## E2.7 Summary

- **PWM** (analog effect), **SPI** (fast chip bus), **I2C** (two-wire bus, many devices),
  **I2S** (digital sound) – all memory-mapped in `periph_mac.v`.
- Drivers in `periph_demo.c`; verification `sim_periph.sh` → **4/4 + 3/3**.
- External components required: SPI/I2C chips, I2C pull-ups, I2S DAC.
- On top of the registers you build convenient **driver/stack functions**.

---

*Continue with [E3 – Graphics, keyboard, SD card, Ethernet](E3-grafik-tastatur-sd.md).*
