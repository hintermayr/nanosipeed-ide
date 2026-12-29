# KT26 – The Serial Console and the Deploy Protocol

Between PC and board almost everything flows over **one serial line** (UART): the
debug console, the `npu?`/`npu!` commands and the uploading of firmware/kernel/DTB. This
appendix explains how that works – from the byte to the file upload.

## KT26.1 – What a UART does

UART (Universal Asynchronous Receiver/Transmitter) transmits bytes serially, bit by bit, without
a clock line of its own. Both sides must have the same **baud rate** (bits/s) set. A
byte travels as a start bit, 8 data bits, stop bit:

```
Ruhe  Start  b0 b1 b2 b3 b4 b5 b6 b7  Stopp  Ruhe
 1  →   0  →  <--- 8 Datenbits --->  →  1  →  1
```

In the SoC these are two small modules: `uart_tx.v` (send) and `uart_rx.v` (receive), with a
divider that makes the baud rate out of the system clock.

## KT26.2 – The registers

From the firmware's point of view the UART is a few MMIO registers (here those of the monitor board,
[KT7](KT7-vollstaendige-listings.md)):

```c
#define UART_DATA (*(volatile unsigned*)0x02000008u)  // schreiben = senden
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)  // bit0=tx_busy, bit1=rx_valid
#define UART_RX   (*(volatile unsigned*)0x02000014u)  // lesen = empfangenes Byte
```

Send: wait until `tx_busy=0`, then byte into `UART_DATA`. Receive: wait until `rx_valid=1`,
then byte out of `UART_RX`. Exactly this is what `pc()`/`UART_RX` do in `npu_mon.c`.

## KT26.3 – Baud rate = system clock / divider

The baud rate is firmly coupled to the system clock:

```
Baud = Systemtakt / UART_DIV
Monitor-Board: 27 MHz / 234 ≈ 115200 Baud
großes Board:  sysclk / 27  (z.B. 33,75 MHz/27 = 1,25 MBaud)
```

**Pitfall:** if the baud rate on the PC does not match that of the board, only gibberish comes through.
So on the monitor board **115200**, on the large SoC the correspondingly higher rate. That is the
most frequent "console mute/garbled" error ([T6.11](T6-modell-aufs-board.md)).

## KT26.4 – The `npu?`/`npu!` protocol

The monitor is a **line-by-line** interpreter: the PC sends text + `\n`, the board
answers with `[NPU]`-prefixed lines. The prefix is no accident – the IDisplay
([T7](T7-npu-studio-ide.md)) filters by regex exactly on it and mirrors the answers into the
NPU info tab:

```
PC →  "npu?\n"
Board → "[NPU] STATUS=0x0 NCHUNK=0x1 CFG=0x0 NBATCH=0x1"
Board → "[NPU] ACC=0xa RESULT=0xa ..."
```

A text-based, human-readable protocol is chosen deliberately: one can operate it with any
terminal, without a special tool, and it is nonetheless machine-parsable.

## KT26.5 – Uploading files: serial → SD

For things that are too big for the BRAM (kernel, rootfs, large models), a
small SD write service runs on the board side (`sdwrite.fs`); on the PC side `sdput.py` pushes files over:

```mermaid
flowchart LR
  PC["sdput.py (PC)<br/>file into blocks"] -->|UART, high baud rate| B["sdwrite (board)<br/>block → SD sector"]
  B --> SD["SD card<br/>IMAGE / BOARD.DTB"]
```

This is how you update the kernel **in the running board**, without taking the card out. Because of the
data volumes one runs the UART at high rates (e.g. 1.25 MBaud) – and for that needs
`pyserial`, which can do such non-standard rates where simple terminals give up.

## KT26.6 – Why serial (and not USB/Ethernet)?

UART is tiny in hardware (two small modules, no stack), robust and present everywhere –
the BL616 debug chip of the Tang Nano 20K provides it as USB-serial on the PC. Ethernet or
USB device would be orders of magnitude more logic and protocol. For console, debugging and
the occasional file upload serial is exactly right – small, comprehensible, buildable
oneself. The same philosophy as with the NPU: the simplest thing that accomplishes the task.

> 🦣 **The lesson of this appendix.** A serial line suffices for astonishingly much: console,
> a text-based NPU debug protocol and even file uploads onto the SD card. Two small
> UART modules, a matching baud rate (system clock/divider) and a human-readable protocol –
> the communication between PC and self-built computer needs no more.
