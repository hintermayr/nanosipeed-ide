# Chapter 1b – The Tang Nano 20K in Detail

Before we pour logic into the FPGA, it is worth taking a close look at the **board**: what
sits on it, how everything is connected, which ports do we use? This
chapter is the datasheet in an understandable form – with block diagram, pinout and
all the information you need in the project.

## 1b.1 Overview: a complete FPGA computer for ~€20

The **Sipeed Tang Nano 20K** is a small development board (approx. 5 × 2 cm) built
around the FPGA **Gowin GW2AR-LV18QN88C8/I7** (GW2AR-18C for short). "20K" stands for the
~20,000 logic cells. It brings along everything we need for our own computer:
FPGA, **8 MB SDRAM**, clock, serial interface, HDMI, LEDs, buttons,
microSD and many GPIOs – powered and programmed over a single USB-C socket.

## 1b.2 The block diagram

```
                       ┌──────────────────── Tang Nano 20K ────────────────────┐
                       │                                                        │
   USB-C ──► 5V ──► [Regler 3V3/1V2] ──► Versorgung aller Bausteine            │
     │                                                                          │
     └──► [BL616 Debug-MCU] ──┬── JTAG ──────────► FPGA (Konfiguration)         │
          (USB-Bridge)        └── UART ──────────► FPGA Pin 69/70 (Konsole)     │
                                                                                │
   27-MHz-Oszillator ─────────────────────────────► FPGA Pin 4 (clk27)         │
                                                                                │
   ┌──────────────── GW2AR-18C (im Gehäuse) ───────────────┐                   │
   │   ┌───────────┐          ┌──────────────┐             │                   │
   │   │  FPGA-    │◄────────►│  8 MB SDRAM   │  (magische  │                   │
   │   │  Logik    │  O_sdram │  2M × 32 Bit  │   Pins)     │                   │
   │   └─────┬─────┘          └──────────────┘             │                   │
   │         │ GPIO / dedizierte Pins                      │                   │
   └─────────┼──────────────────────────────────────────────┘                 │
             │                                                                  │
   ┌─────────┼───────────┬──────────┬──────────┬──────────┬──────────┐        │
   │ HDMI    │ 6 LEDs     │ 2 Tasten │ microSD  │ 2× 20-Pin│ RGB-LED  │        │
   │ (TMDS)  │ (Pin15-20) │ (Reset/  │ (SPI/SD) │ Header   │ (WS2812) │        │
   │         │            │  User)   │          │ (GPIO)   │          │        │
   └─────────┴────────────┴──────────┴──────────┴──────────┴──────────┘        │
                       └────────────────────────────────────────────────────────┘
```

## 1b.3 The FPGA: GW2AR-18C

The heart of the board. The resources relevant to us (cf. [Chapter 2](02-fpga-grundlagen.md)):

| Resource | Quantity | Our use |
|-----------|-------|----------------|
| LUT4 (logic cells) | 20,736 | entire logic (CPU ~5.6k) |
| Flip-flops (DFF) | 15,552 | all registers/states |
| Block RAM (BSRAM) | 46 × 18 Kbit | boot RAM, video RAM, buffers |
| DSP blocks | 48 | hardware multipliers |
| PLL (rPLL) | 2 | clock generation (SDRAM, HDMI) |
| Package | QN88 (88 pins) | – |

**Special feature:** Inside the same package sits a **64-Mbit SDR SDRAM die (8 MB,
2M×32)**, wired internally ([Chapter 13](13-sdram.md)). In addition there is an external
**SPI flash** on the board, in which the bitstream can be stored permanently.

## 1b.4 Clock: 27 MHz

A crystal oscillator delivers **27 MHz** to **FPGA pin 4** (`clk27` in the design). From it
we derive all the other clocks via the PLLs (system clock, SDRAM clock,
pixel clock). 27 MHz is no accident: it divides nicely for video resolutions
(25.2 MHz / 74.25 MHz can be generated from it via PLL).

## 1b.5 Programming & console: the BL616

A small debug MCU (**BL616** from Bouffalo Lab) hangs on the USB-C socket and
provides the PC with **two** functions:
- **JTAG** for loading the bitstream (on the PC as `/dev/ttyUSB0`),
- **UART** as a serial console to the FPGA (on the PC as `/dev/ttyUSB1`, 115200 8N1).

That is why throughout the project we speak of "ttyUSB0 = flashing, ttyUSB1 = console".
`openFPGALoader` uses the JTAG path, `picocom`/our upload scripts use the UART.

## 1b.6 The ports in detail

| Port | Description | Used in the project for |
|-----------|--------------|------------------------|
| **USB-C** | power + JTAG + UART (via BL616) | flashing, console, kernel/Python upload |
| **HDMI** | TMDS video (DVI-compatible) out of the FPGA | graphics/text output (retro demos, [E3](E3-grafik-tastatur-sd.md)) |
| **6 LEDs** | pins 15–20, active-low | status display, LED chaser |
| **2 buttons** | reset + user button | optional (we use the internal power-on reset) |
| **microSD** | SD card over SPI/SD mode | mass storage option ([E3](E3-grafik-tastatur-sd.md)) |
| **2× 20-pin header** | many GPIOs (3.3 V) | UART (69/70), PS/2, CAN, SPI, I2C, I2S … |
| **RGB LED** | addressable LED (WS2812) | gimmick |

## 1b.7 The pinout we actually use

From the project's constraints files (`.cst`) – the pins that our designs
occupy:

| Signal | Pin | Direction | Level |
|--------|-----|----------|-------|
| `clk27` (27 MHz clock) | 4 | input | LVCMOS33 |
| `uart_tx_pin` | 69 | output | LVCMOS33 |
| `uart_rx_pin` | 70 | input | LVCMOS33 (pullup) |
| `led[0]`…`led[5]` | 15–20 | output | LVCMOS33 |
| `ps2_clk` / `ps2_data` | 71 / 72 | – | LVCMOS33 (pullup) |
| HDMI TMDS (clk/d0/d1/d2) | 33/34, 35/36, 37/38, 39/40 | output (diff.) | TMDS |
| SDRAM (`O_sdram_*`) | – | – | "magic", **no** CST needed |

⚠️ **Important:** The SDRAM pins do **not** appear in the `.cst` – the toolchain
wires them automatically to the embedded die ([Chapter 13](13-sdram.md)). For
CAN/SPI/I2C/I2S and the graphics you use free header pins that you assign yourself in the
`.cst`.

## 1b.8 Power supply

Everything runs off the **USB-C 5V**. On-board regulators generate the FPGA voltages
(typically 1.2 V core, 3.3 V I/O). The power consumption of our designs is low (a few
100 mA) – an ordinary USB port suffices.

## 1b.9 What the board does (not yet) have

Honesty is part of it:
- **No Ethernet PHY** – networking would need external hardware ([E3](E3-grafik-tastatur-sd.md)).
- **No audio DAC** – I2S outputs the digital signal, a DAC module is external.
- **No CAN transceiver** – the CAN logic is in the FPGA, the bus-level driver is
  external ([E1](E1-can-canopen.md)).
- **Only 8 MB RAM** – the toughest opponent in the Linux boot ([Chapter 18](18-linux-anforderungen.md)).

## 1b.10 Summary

- The **Tang Nano 20K** combines an FPGA (GW2AR-18C), **8 MB SDRAM**, 27 MHz clock,
  USB-C (JTAG+UART via BL616), HDMI, LEDs, buttons, microSD and many GPIOs.
- It is programmed/operated via **ttyUSB0 (JTAG)** and **ttyUSB1 (console)**.
- The **SDRAM pins are magic** (no CST); clock on pin 4, UART on 69/70, LEDs
  15–20.
- For CAN/SPI/I2C/I2S/graphics you use free header pins (+ external drivers/DACs).

With this board knowledge behind us, we move on to the FPGA fundamentals.

---

*Continue with [Chapter 2 – How an FPGA works](02-fpga-grundlagen.md).*
