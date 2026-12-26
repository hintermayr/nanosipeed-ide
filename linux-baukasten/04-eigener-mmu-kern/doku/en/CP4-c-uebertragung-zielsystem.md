# CP4 — Transfer to the Target System: from Firmware to Silicon

This is the **fourth and final** part of the C guide. The firmware is written
([CP1](CP1-c-hardwarenah-grundlagen.md)), built ([CP2](CP2-c-compilieren-toolchain.md))
and checked in simulation ([CP3](CP3-c-debuggen.md)). Now it has to run on **real
hardware** — the Tang Nano 20K with the RISC-V we built ourselves.

What makes our setup special: the firmware is **not a separate program** that gets loaded into
a running system. It becomes **part of the FPGA bitstream** — baked into the boot BRAM. This part shows the whole chain `firmware.hex → bitstream → board`, the
two flash targets (volatile vs. permanent), the UART console and — for large images —
the route via UART and SD card. The fundamentals are in
[S4](S4-bitstream-board.md) and [S11](S11-flash-brennen.md); here we cover the
**practical execution** from the C programmer's point of view. All commands are real
(`build_board.sh`, `build_sd_board.sh`).

## CP4.1 The Key Difference: Firmware Lives in the Bitstream

On a PC, an operating system loads a program. There is no such thing here — the core's reset vector
is `0x0`, and that is where the **boot BRAM** sits. So the firmware has to be in the BRAM already
*when the FPGA is configured*. The path there:

```mermaid
flowchart LR
    C["app.c — your C"]
    HEX["firmware.hex — hex words"]
    BRAM["into the BRAM — Verilog readmemh"]
    FS["Bitstream .fs — logic PLUS firmware"]
    HW["Board — RISC-V starts at 0x0"]
    C -->|gcc objcopy bin2hex| HEX
    HEX --> BRAM
    BRAM -->|yosys nextpnr gowin_pack| FS
    FS -->|openFPGALoader| HW
```

The decisive spot: the SoC's Verilog code loads `firmware.hex` into the block RAM
during synthesis — via `$readmemh`:

```verilog
reg [31:0] bram [0:4095];                  // 16 KiB boot BRAM = 4096 words
initial $readmemh("firmware.hex", bram);   // PRELOAD firmware
```

`gowin_pack` puts this preloaded BRAM content into the bitstream. **That is why
the finished `.fs` already contains your firmware** — there is no separate "upload firmware"
step. When you flash the bitstream, the firmware comes along (see
[S11.2](S11-flash-brennen.md)).

## CP4.2 Firmware to Hex Format: `bin2hex.py` and `$readmemh`

The step from the ELF to `firmware.hex` was built in
[CP2.8](CP2-c-compilieren-toolchain.md). Here it is once more, showing why the format looks
exactly the way `$readmemh` needs it:

```bash
"$TC/riscv-none-elf-objcopy" -O binary app.elf app.bin   # ELF -> raw bytes
python3 -I "$MK/bin2hex.py" app.bin firmware.hex          # bytes -> hex words
```

`bin2hex.py` assembles every **four bytes in little-endian order** (CP1.7) into one 32-bit word
and writes **one word per line**:

```python
w = data[i] | (data[i+1] << 8) | (data[i+2] << 16) | (data[i+3] << 24)
words.append('%08x' % w)        # e.g. "00008137"
```

The result is a text file like:

```text
00008137
0000a103
0040a023
...
```

Exactly this "one hex word per line" is the format that Verilog's
`$readmemh("firmware.hex", bram)` expects — **word 0 lands in `bram[0]`** (address
`0x0`), word 1 in `bram[1]` (address `0x4`), and so on. That is why execution after
reset begins with the very first word of your firmware — the `_start` from `start_main.S`.

⚠️ **Size trap.** The boot BRAM of `soc_core_board` holds **16384 bytes** (4096 words).
`build_sd_board.sh` even checks this explicitly: `muss < 16384 fuer BRAM`. If the firmware
does not fit, `-Os` helps (CP2.3) — or the route via SDRAM/SD (CP4.8).

## CP4.3 The Whole Transfer Chain as a Picture

```mermaid
flowchart LR
    V["Verilog .v — SoC logic"]
    J["Netlist .json"]
    CST[".cst — pin assignment"]
    FW["firmware.hex — into the BRAM"]
    PNR["placed — pnr.json"]
    FS["Bitstream .fs"]
    SRAM["FPGA SRAM — volatile"]
    FLASH["SPI flash — permanent"]
    V -->|yosys synth_gowin| J
    CST --> PNR
    J --> PNR
    FW --> FS
    PNR -->|gowin_pack| FS
    FS -->|openFPGALoader -b tangnano20k| SRAM
    FS -->|openFPGALoader -b tangnano20k -f| FLASH
```

The three FPGA steps are the classic oss-cad-suite chain (covered in detail in
[Chapter 4](04-toolchain.md) and [S4](S4-bitstream-board.md)); here are the fixed parameters
and commands from `build_board.sh`:

```bash
TC="$HOME/oss-cad-suite/bin"
DEVICE="GW2AR-LV18QN88C8/I7"      # the Gowin chip on the Tang Nano 20K
FAMILY="GW2A-18C"                 # the chip family

# 1/3  Synthesis (Verilog -> netlist)
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_core_board -json soc_core_board.json"

# 2/3  Place & route (place + wire; reports utilization + fmax)
"$TC/nextpnr-himbaechel" --json soc_core_board.json --write soc_core_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst

# 3/3  Pack bitstream (logic + preloaded BRAM -> .fs)
"$TC/gowin_pack" -d "$FAMILY" -o soc_core_board.fs soc_core_board_pnr.json
```

In practice you do not call the individual commands but the finished script:

```bash
cd linux-baukasten/04-eigener-mmu-kern
./build_board.sh      # builds firmware.hex AND soc_core_board.fs in one go
```

## CP4.4 Flashing to SRAM: Volatile, for Testing

`openFPGALoader` loads the bitstream into the FPGA. **Without** `-f` it goes straight into the
FPGA's volatile configuration cells (SRAM-based) — ideal for experimenting:

```bash
"$TC/openFPGALoader" -b tangnano20k soc_core_board.fs
```

- `-b tangnano20k` selects the **board** (it tells openFPGALoader which JTAG cable and which
  flash are attached). It finds the JTAG path (`ttyUSB0`) on its own.
- The bitstream is active **immediately** — within seconds your RISC-V is running.
- **After power-off it is gone.** On the next power-up the FPGA is empty again. Perfect
  for development: overwrite as often as you like, nothing sticks.

**Expectation** (core variant): on reset the banner appears over the UART, the LEDs
show a chaser light, and typed characters come back framed (`[A]`). Then your
self-built processor is running on silicon.

## CP4.5 Flashing to SPI Flash: Permanent

For a real "power on and it runs" computer, you burn the same bitstream with
**`-f`** into the non-volatile SPI flash chip next to the FPGA:

```bash
"$TC/openFPGALoader" -b tangnano20k -f soc_core_board.fs
```

| Target | Command | After power-off |
|------|--------|----------------|
| **FPGA SRAM** | `openFPGALoader -b tangnano20k x.fs` | **gone** (reload) |
| **SPI flash** | `openFPGALoader -b tangnano20k -f x.fs` | **stays** (the FPGA loads from there at power-up) |

The **whole difference is the `-f`**. Two things matter here:

- **It takes longer**: openFPGALoader has to erase the flash, write it and
  read it back (verify). Leave the board alone, do not pull the cable.
- **Power-up reconfig needed**: right after burning, the FPGA often still shows the old
  configuration. Only a **power cycle** (USB-C unplug/replug) or the **reset button** really loads
  from the flash — and proves that the flash content is correct.

> **Rule of thumb:** test **without** `-f` first until everything works — **then** burn once **with**
> `-f`. That way you never burn a half-finished version into the flash. (Complete in
> [S11](S11-flash-brennen.md).)

## CP4.6 The Most Important Board Rule: ttyUSB0 vs. ttyUSB1

The Tang Nano 20K shows up on the PC as **two** serial devices. Mixing them up
is the most common stumbling block:

| Device | Role | Used for |
|-------|-------|-------|
| `/dev/ttyUSB0` | **JTAG** | Flashing — `openFPGALoader` talks through this |
| `/dev/ttyUSB1` | **UART** @ 115200 | Console: banner, echo, logs, REPL |

⚠️ **The central rule.** Both devices hang off the **same FTDI/BL chip**. If you have a terminal (`picocom`/`screen`) open on `ttyUSB1` while flashing, it can
**disturb** openFPGALoader. So:

> **Close `ttyUSB1` (the UART console) before you start `openFPGALoader`.** Flash
> first, then reopen the terminal.

Check which devices are present:

```bash
ls /dev/ttyUSB*            # ttyUSB0 = JTAG, ttyUSB1 = UART
"$TC/openFPGALoader" --detect   # should report the Gowin chip GW2A(R)-18
```

If permissions are missing, it is usually the group (`dialout`/`plugdev`, see
[S1](S1-werkzeuge-ide.md)).

## CP4.7 The UART Console: Reading and Typing

The running firmware talks over the UART (`ttyUSB1`, **115200 baud, 8N1**). To follow along
you open a terminal program:

```bash
picocom -b 115200 /dev/ttyUSB1     # lightweight, exit with Ctrl-A Ctrl-Q
# or:
screen /dev/ttyUSB1 115200          # exit with Ctrl-A k
```

For **automation** (sending/receiving data from a script) you use `pyserial`.
This is how you read the banner and send a character back — which the echo firmware
returns framed:

```python
#!/usr/bin/env python3
import serial                                   # pip install pyserial
s = serial.Serial('/dev/ttyUSB1', 115200, timeout=1)
print(s.read(200).decode('latin1'), end='')     # read the banner
s.write(b'A')                                    # send one byte
print(s.read(8).decode('latin1'))                # firmware answers "[A]"
s.close()
```

💡 **The same UART is both input and output.** Sending (`UART_TX`, 0x02000008) and receiving
(`UART_RX`, 0x02000014, bit 1 of `UART_STAT` shows "byte available") run over **one**
line. That is why the same wire can output logs *and* accept commands/data —
the basis for the next section.

## CP4.8 Large Images: Load via UART or SD Instead of the BRAM

Small firmware (echo, SDRAM test, FAT demo) fits entirely into the 16 KiB BRAM and thus sits
in the bitstream — one `-f`, done. A **Linux kernel image**, however, is **far too
large** for that. Two routes lead onward.

**(a) Load over the UART.** You burn only a small **loader firmware** into the
BRAM, which at startup fetches the actual payload over the UART into the SDRAM
(`0x80000000`, 8 MB) and jumps into it. The loader (`boot_linux.c`) prints
`SENDKERNEL` once at boot, then the host sends a simple length-prefixed
protocol:

```text
[ksize u32 LE][dsize u32 LE][kernel-bytes][dtb-bytes]
```

that is, the length of the kernel image, the length of the device-tree blob, and then both
files raw (all lengths **little-endian**, CP1.7). It is triggered by the host:

```bash
./build_boot_linux.sh                              # build the loader firmware
"$TC/openFPGALoader" -b tangnano20k -f boot_linux.fs
# restart the board -> it announces itself and waits for the kernel:
python3 linux/upload-linux.py                      # kernel + DTB over ttyUSB1 @115200
```

You can copy this **protocol idea** for your own payloads: send the length first
(so the receiver knows how much is coming), then the bytes. The loader reads byte
by byte via `UART_RX`, assembles the four length bytes with `le32()` (CP1.7) and
writes the rest word by word into the SDRAM (CP1.4).

**(b) Load from SD card / FAT32.** Even larger, or independent of a PC: the payload sits as a
file on a **FAT32 SD card**, and the firmware reads it through the SD controller
(`soc_sd_board`, built with `build_sd_board.sh`). This is the route to a truly
autonomous system — the board then needs no PC any more. The FAT32 access (reading a
sector, parsing the directory, following the cluster chain) is implemented in `fat32_demo.c`; the
registers are memory-mapped as usual, and a 512-byte sector is read as an array
(CP1.4). Details in [K8 – SD/FAT code](K8-code-sd-fat.md).

| Payload size | Route | Destination | autonomous without PC? |
|---------------|-----|-------|------------------|
| < 16 KiB | into the BRAM (in the bitstream) | BRAM @ 0x0 | **yes** |
| medium/large | load via UART | SDRAM @ 0x80000000 | no (PC sends) |
| large | from SD/FAT32 | SDRAM @ 0x80000000 | **yes** |

## CP4.9 Checking Whether the Transfer Worked

The one decisive success criterion after **permanent** burning: the board
starts by itself **after a power cycle without flashing again**.

1. Burn with `-f` (CP4.5).
2. Unplug USB-C, wait briefly, plug it back in (or press the reset button).
3. Open the console (first make sure none was open while burning — CP4.6):
   ```bash
   picocom -b 115200 /dev/ttyUSB1
   ```
4. **Expectation:** your firmware's banner appears by itself — without you having called
   `openFPGALoader` beforehand. That is exactly what proves the configuration comes **from the
   flash**.

Depending on the variant, "it worked" looks like this:

| Variant | Success signal after power cycle |
|----------|-------------------------------|
| `soc_core_board` | Banner + LED chaser + UART echo (`[A]`) |
| `soc_sd_board` | FAT32 demo reads the SD card, reports files |
| `boot_linux` | waits for `SENDKERNEL` (kernel then via UART) |

## CP4.10 Summary

- The firmware is **part of the bitstream**: `bin2hex.py` → `firmware.hex` →
  `$readmemh` loads it into the boot BRAM → `gowin_pack` packs it into the `.fs`. Reset vector
  `0x0` = first word of the firmware.
- **Chain**: Verilog → `yosys synth_gowin` → `nextpnr-himbaechel`
  (`--device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=…`) → `gowin_pack`
  (`-d GW2A-18C`) → `*.fs`. In practice: `./build_board.sh`.
- **Flashing**: `openFPGALoader -b tangnano20k x.fs` = **SRAM, volatile** (testing);
  **`-f`** = **SPI flash, permanent** (needs power-up reconfig). The whole difference
  is the `-f`.
- **Board rule**: `ttyUSB0` = **JTAG** (flashing), `ttyUSB1` = **UART** @115200
  (console) — same FTDI/BL chip, so **keep `ttyUSB1` closed while flashing**.
- **Console**: `picocom`/`screen` for following along, `pyserial` for automation
  (115200 8N1). The same UART is input and output (`UART_TX`/`UART_RX`).
- **Large images**: they do not fit into the 16 KiB BRAM → load via **UART**
  (`[len][len][data]` protocol, upload-linux.py) or from **SD/FAT32** — in each case into the
  SDRAM (`0x80000000`, 8 MB).
- **Proof of success**: the banner appears after a power cycle **without** flashing again →
  the board boots autonomously from the flash.

That completes the chain: from the first `volatile` register ([CP1](CP1-c-hardwarenah-grundlagen.md))
through compiling ([CP2](CP2-c-compilieren-toolchain.md)) and debugging
([CP3](CP3-c-debuggen.md)) to the running program on the self-built RISC-V.

---

*See also: [S4 – From Core to Bitstream](S4-bitstream-board.md),
[S11 – Burning the Bitstream and Booting from Flash](S11-flash-brennen.md),
[Chapter 4 – The Toolchain](04-toolchain.md),
[K8 – SD/FAT code](K8-code-sd-fat.md).*
