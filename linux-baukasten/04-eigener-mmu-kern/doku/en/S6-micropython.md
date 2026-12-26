# S6 – Building and Flashing MicroPython

Python on your own RISC-V – without Linux. A full CPython would need an
operating system and many MB; **MicroPython**, by contrast, runs bare-metal and fits
nicely into our 8 MB. In the end you get a **Python REPL over the serial
console**.

## S6.1 The Idea

MicroPython is a lean Python 3 implementation for microcontrollers. We
build our **own port** for our SoC: input/output over our UART, the
Python heap (2 MB) in SDRAM, no operating system underneath. The interpreter
(~470 KB) runs directly from SDRAM.

```
   M-Mode:  MicroPython-Interpreter (im SDRAM)
              │  liest/schreibt Zeichen
   Hardware: unser RISC-V-SoC + UART  ◄──► PC (REPL)
```

## S6.2 Fetching and Building the Port

The port lives in the project under `python/port/` (derived from the MicroPython
`minimal` port):
```bash
cd python
# MicroPython-Quelle (einmalig):
git clone --depth 1 https://github.com/micropython/micropython
./build-micropython.sh        # kopiert port/ hinein und baut firmware.bin
```
Result: `micropython/ports/nanosipeed/build/firmware.bin` (~470 KB).

## S6.3 What the Port Contains

| File | Purpose |
|-------|-------|
| `uart_core.c` | REPL I/O over our UART (0x02000008/0C/14) |
| `start.S` | RISC-V startup (stack, zero BSS, `main`) |
| `link_mp.ld` | runs entirely in SDRAM from `0x80000000` |
| `mpconfigport.h` | minimal + compiler/REPL/GC, **2 MB heap**, without float (no FPU) |
| `main.c` | banner + `pyexec_friendly_repl()` |

💡 **Without libc:** The port builds with `riscv-none-elf-gcc -nostdlib` plus
MicroPython's own `string0.c`/`printf.c` – no C library needed.

## S6.4 Getting It onto the Board

As with the Linux kernel: an **M-Mode loader** receives `firmware.bin` over UART into
SDRAM and jumps into it.
```bash
cd ..                            # 04-eigener-mmu-kern/
./build_mp_board.sh              # Loader-Bitstream mp_board.fs
openFPGALoader -b tangnano20k mp_board.fs
# Board druckt "SENDPY", dann:
python3 python/upload_mp.py      # sendet firmware.bin, dann interaktiver REPL
```
Transferring the 470 KB takes only **~40 s** (much faster than the Linux kernel).

## S6.5 The REPL

After loading, you see:
```
   MicroPython ... NanoSipeed RV32IMA with eigener-riscv
   >>> x = [i*i for i in range(6)]
   >>> print(x)
   [0, 1, 4, 9, 16, 25]
```
Python computes on your self-built processor. Lists, loops, integers
of arbitrary size (`2**100`) – all there (floating point is off, since there is no FPU).

## S6.6 The UART FIFO Trap

⚠️ **Observed in practice:** With fast typing, characters are lost – the REPL
*echoes* each character (TX ~87 µs), and during that time an incoming
RX character can be lost, because our UART has **no FIFO**. Workaround: type slowly.
**Proper solution:** place a small **RX FIFO** (e.g. 16 bytes) in the SoC in front of
the CPU read port – then the buffer decouples reception and echo. That is a
worthwhile small hardware extension.

## S6.7 Extending: SD Card as a File System

MicroPython can mount a file system. With the existing `sd_spi.v` core
([E3](E3-grafik-tastatur-sd.md)), a **FAT file system** on the microSD could be
attached (MicroPython VFS) – then `import` from and `open()`/`write()` to the card.
Likewise, you could connect the peripherals (PWM/SPI/I2C) as `machine` modules.

## S6.8 Summary

- **MicroPython** gives Python bare-metal on your own RISC-V – a custom port
  (`python/port/`) with UART REPL, 2 MB heap in SDRAM, without libc.
- Building: `build-micropython.sh` → `firmware.bin` (~470 KB).
- Onto the board: `build_mp_board.sh` + `upload_mp.py` (~40 s transfer) → **REPL**.
- Python **computes correctly** (lists, loops, bignums) on your own core.
- For reliable input, only an **RX FIFO** in the UART is missing.
- Extensible: **SD card (FAT)** and **peripheral modules**.

---

*Continue with [E1 – CAN Bus & CANopen Stack](E1-can-canopen.md).*
