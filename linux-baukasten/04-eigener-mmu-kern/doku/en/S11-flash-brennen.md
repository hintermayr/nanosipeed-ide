# S11 – Burning the Bitstream Permanently and Booting from Flash

In [S4](S4-bitstream-board.md) you got your RISC-V running on real hardware for the
first time – but only **volatilely**: as soon as the power was gone, the FPGA was
empty again. For a real "switch on and it runs" computer, the last step is missing.
This chapter shows it: we **burn** the bitstream into the SPI flash of the Tang Nano
20K, so that the board boots your SoC on its own after every power-on – entirely
without a PC.

All commands in this chapter come from the real project scripts (`build_board.sh`,
`build_sdram_board.sh`, `build_boot_linux.sh`, `build_mp_board.sh`) and from
`linux/upload-linux.py`. Nothing is invented.

## S11.1 Two Targets: FPGA SRAM or SPI Flash

The FPGA on the Tang Nano 20K is an **SRAM-based** device. Its configuration (that is,
your logic) resides in volatile memory cells – they are empty after power-off. So that
the board can nevertheless boot on its own, a small, **non-volatile SPI flash chip**
sits next to the FPGA. At power-on the FPGA automatically loads its configuration from
this flash.

`openFPGALoader` can serve both targets – the difference lies in the one flag `-f`:

| Target | Command | What happens | After power-off |
|------|--------|--------------|----------------|
| **FPGA SRAM** | `openFPGALoader -b tangnano20k x.fs` | loads the configuration directly into the FPGA (via JTAG) | **gone** – must be reloaded |
| **SPI flash** | `openFPGALoader -b tangnano20k -f x.fs` | burns the bitstream permanently into the flash chip | **stays** – FPGA loads from there at power-on |

Mnemonic:

- **without `-f`** = test run. Fast, as often as you like, overwrites nothing
  permanently. Perfect for developing.
- **with `-f`** = fully built. The SoC now belongs to the board and starts by itself –
  even on a plain USB power supply without a computer.

In the NanoSipeed IDE these correspond to the buttons **⚡ Flash (SRAM)** and
**⬇ To flash** (see [S1](S1-werkzeuge-ide.md), section S1.6).

> **Rule of thumb for practice:** First test with `-b` until everything fits. **Then**
> burn permanently once with `-f`. That way you never burn a half-finished version into
> the flash.

## S11.2 The Complete Path from Verilog to Flash

Before anything can be burned at all, the bitstream (`*.fs`) must exist. This path is
exactly the same as in [S4](S4-bitstream-board.md) – here once more as an overall
picture, with the flash step as the goal:

```mermaid
graph LR
  V["*.v<br/>(Verilog-Quellen)"] -->|"yosys<br/>synth_gowin"| J["*.json<br/>(Netzliste)"]
  C["*.cst<br/>(Pin-Constraints)"] --> N
  FW["firmware.hex<br/>(Boot-BRAM)"] --> G
  J --> N["nextpnr-himbaechel<br/>(Place & Route)"]
  N -->|"*_pnr.json"| G["gowin_pack"]
  G --> FS["*.fs<br/>(Bitstream)"]
  FS -->|"-b tangnano20k"| SRAM["FPGA-SRAM<br/>(flüchtig, Test)"]
  FS -->|"-b tangnano20k -f"| FLASH["SPI-Flash<br/>(dauerhaft)"]
```

The first three arrows (yosys → nextpnr → gowin_pack) are the classic FPGA toolchain
from the oss-cad-suite. Only the **last** arrow is new: `-b` loads volatilely, `-b … -f`
burns permanently.

Important to understand: the **boot firmware** (`firmware.hex`) is at this point already
**contained in the bitstream**. `gowin_pack` places it as a preload into the boot BRAM
(see [V8](V8-boot-vorgang-detail.md)). So when you burn the bitstream into the flash,
you burn logic **and** boot firmware in one go.

## S11.3 The Real Build Scripts

Each project script builds exactly one `*.fs` and tells you at the end how to flash it.
Here the four relevant variants with their output files:

| Script | SoC variant | Bitstream | Boot firmware in the BRAM |
|--------|--------------|-----------|-----------------------|
| `build_board.sh` | core without SDRAM | `soc_core_board.fs` | `board_boot.c` |
| `build_sdram_board.sh` | core + 32-bit SDRAM | `soc_sdram_board.fs` | `board_sdram.c` (SDRAM test) |
| `build_boot_linux.sh` | SDRAM + Linux loader | `boot_linux.fs` | `boot_linux.c` (SBI + kernel loader) |
| `build_mp_board.sh` | SDRAM + MicroPython | `mp_board.fs` | `boot_mp.c` (MicroPython loader) |

All four use the same fixed parameters – good to know if you rebuild the commands by
hand:

```bash
TC="$HOME/oss-cad-suite/bin"          # die oss-cad-suite-Werkzeuge
DEVICE="GW2AR-LV18QN88C8/I7"          # der Chip auf dem Tang Nano 20K
FAMILY="GW2A-18C"                     # die Chip-Familie
```

As an example, the core from `build_board.sh` (shortened to the three FPGA steps):

```bash
# 1/3  Synthese
"$TC/yosys" -q -p "read_verilog -sv $SRC; \
    synth_gowin -top soc_core_board -json soc_core_board.json"

# 2/3  Place & Route
"$TC/nextpnr-himbaechel" --json soc_core_board.json \
    --write soc_core_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst

# 3/3  Bitstream packen
"$TC/gowin_pack" -d "$FAMILY" -o soc_core_board.fs soc_core_board_pnr.json
```

At the end the script reports verbatim:

```
FERTIG. Flashen:  .../oss-cad-suite/bin/openFPGALoader -b tangnano20k soc_core_board.fs
```

That is the **SRAM** command (without `-f`). For permanent, you append `-f` – more on
that shortly.

## S11.4 Step 1: First Test Volatilely (SRAM)

Before you burn, verify on the volatile run that everything really is correct. This is
exactly the flow from [S4](S4-bitstream-board.md):

```bash
cd linux-baukasten/04-eigener-mmu-kern
./build_board.sh                                    # -> soc_core_board.fs
openFPGALoader -b tangnano20k soc_core_board.fs     # ins FPGA-SRAM (flüchtig)
picocom -b 115200 /dev/ttyUSB1                       # UART-Konsole öffnen
```

**Expectation:** on reset the banner appears over the UART, the LEDs show a running
light, typed characters come back framed. If this runs cleanly, the bitstream is good –
and *only then* is burning worthwhile.

If no board is detected, the same check as in [S1](S1-werkzeuge-ide.md) helps:

```bash
ls /dev/ttyUSB*         # ttyUSB0 = JTAG (Flashen), ttyUSB1 = UART (Konsole)
openFPGALoader --detect # sollte den Gowin-Chip (GW2A(R)-18) melden
```

## S11.5 Step 2: Burn Permanently (SPI Flash)

Now the actual point of this chapter. You take **the same** bitstream and just append
`-f`:

```bash
# flüchtiger Test (wie oben)
openFPGALoader -b tangnano20k soc_core_board.fs

# dauerhaft in den SPI-Flash brennen:
openFPGALoader -b tangnano20k -f soc_core_board.fs
```

For the other variants accordingly with their `*.fs` file:

```bash
openFPGALoader -b tangnano20k -f soc_sdram_board.fs   # SDRAM-Variante
openFPGALoader -b tangnano20k -f boot_linux.fs         # Linux-Loader
openFPGALoader -b tangnano20k -f mp_board.fs           # MicroPython
```

Burning takes noticeably longer than the SRAM run: openFPGALoader has to **erase, write,
and read back (verify)** the flash chip. Leave the board alone while doing so and do not
pull the cable.

> **Note on the `-b` flag when burning:** `-b tangnano20k` selects the **board** in both
> cases (it tells openFPGALoader which JTAG cable/which flash is attached). Whether
> volatile or permanent is decided solely by the additional `-f`. Some openFPGALoader
> versions also accept an explicit mode or offset parameter; the project scripts do
> **not** use it, which is why we stick with the plain form `-b tangnano20k [-f] datei.fs`,
> which demonstrably works here.

### After Burning: Reset / Power-Cycle

Right after flashing, the FPGA is often still in the state of the last load operation.
So that the board **really** starts from the flash (and you see that it does), you do a
clean restart:

- press the **reset button**, **or**
- **unplug and reconnect** USB-C once (power-cycle).

Now the FPGA loads its configuration from the SPI flash – no longer from the PC.

## S11.6 What Happens at Power-On (Boot from Flash)

Once the bitstream is in the flash, a fixed chain runs when the voltage is applied. The
order is decisive: **first** the FPGA configures itself from the flash, **then** your SoC
starts, **then** the firmware runs.

```mermaid
graph TD
  PWR["Power-on / Reset<br/>(USB-C oder Reset-Taster)"] --> CFG["FPGA liest Konfiguration<br/>aus dem SPI-Flash"]
  CFG --> LOGIK["SoC-Logik steht:<br/>CPU, BRAM, UART, SDRAM-Ctrl, CLINT/PLIC"]
  LOGIK --> BRAM["Boot-BRAM ist vorgeladen<br/>mit firmware.hex"]
  BRAM --> RST["Kern-Reset: pc = 0x0000_0000"]
  RST --> FW["Firmware läuft los<br/>(Banner über UART)"]
  FW --> APP["Anwendung:<br/>Echo / SDRAM-Test / Linux-Loader / MicroPython-REPL"]
```

Two things are important here and are stated this way in the project:

1. **The boot BRAM is preloaded during configuration.** The firmware (`firmware.hex`) is
   part of the bitstream; `gowin_pack` placed it in the block RAMs. When loading from the
   flash, it comes along automatically. So there is **no** separate "push the firmware
   into the flash" – it is already in there.
2. **The reset vector is 0x0.** The core begins at `pc = 0x0000_0000`, and exactly there
   lies the 128 KiB boot BRAM. The first instruction after reset is thus the first
   instruction of your firmware. All details clock by clock in [V8](V8-boot-vorgang-detail.md).

## S11.7 The Big Trap: Linux Does Not Fit into the BRAM

Here comes the most important real limitation of the project. For small firmware (echo
demo, SDRAM self-test) everything is simple: it fits entirely into the boot BRAM and is
thus in the burned bitstream. Once `-f`, done.

But a **Linux kernel image** is **far too large** for that – it does not fit into the
128 KiB boot BRAM. That is why, in the Linux variant, you do **not** burn the kernel but
only a small **loader firmware** (`boot_linux.c`) into the flash. This firmware fetches
the actual kernel at startup **over the UART** from the PC.

The flow (from `build_boot_linux.sh` and `linux/upload-linux.py`):

```bash
# 1) Bitstream mit dem Linux-Loader bauen und dauerhaft brennen
./build_boot_linux.sh                              # -> boot_linux.fs
openFPGALoader -b tangnano20k -f boot_linux.fs     # Loader-Firmware in den Flash

# 2) Board neu starten (Power-Cycle). Es meldet sich und wartet auf den Kernel.
# 3) Kernel-Image + DTB über die UART schicken:
python3 linux/upload-linux.py                      # Default: /dev/ttyUSB1 @115200
```

The protocol documented in `upload-linux.py`: at boot the board prints `SENDKERNEL`
once, then the host sends in sequence

```
[ksize u32 LE][dsize u32 LE][kernel-bytes][dtb-bytes]
```

that is, the length of the kernel image, the length of the device-tree blob, and then
both files raw. The loader firmware writes the kernel into SDRAM (for this the Linux
variant needs the SDRAM!) and jumps into it. After that Linux continues talking over
**the same UART**.

> **Consequence for burning:** In the Linux variant the flash content is **permanent**,
> but the system is after power-on still **not autonomous** – it waits for the kernel
> from the PC. For a truly standalone Linux boot without a PC, the kernel would have to
> be reloaded from a larger non-volatile storage (SPI flash partition / SD card); that is
> the next expansion step, not the state of the burned boot BRAM.

The MicroPython variant (`build_mp_board.sh`) uses the same idea: flashed is the small
loader `boot_mp.c`, the actual payload comes via `python/upload_mp.py` over the UART –
after that you have a Python REPL on the board.

## S11.8 The Two USB Devices: ttyUSB0 and ttyUSB1

The Tang Nano 20K reports in on the PC with **two** serial devices. Do not mix them up –
it is a classic stumbling block:

| Device | Role | What you need it for |
|-------|-------|----------------------|
| `/dev/ttyUSB0` | **JTAG** | flashing (openFPGALoader talks over this) |
| `/dev/ttyUSB1` | **UART** @ 115200 | console: banner, echo, Linux log, REPL |

- `openFPGALoader` finds the **JTAG** path (ttyUSB0) by itself – you do not have to
  specify it.
- Your terminal programs (`picocom`, `upload-linux.py`) address the **UART** (ttyUSB1)
  at **115200 baud**.

```bash
picocom -b 115200 /dev/ttyUSB1          # Konsole zum Mitlesen
```

If you see "no device" when burning, but a device when running the terminal, you have
probably swapped the numbers – or the permissions are missing (group `plugdev` /
`dialout`, see [S1](S1-werkzeuge-ide.md)).

## S11.9 Checking Whether It Worked

The one decisive success criterion: after a **power-cycle without a further flash
operation**, your SoC starts anyway. This is how you proceed:

1. Burn the board with `-f` (section S11.5).
2. Unplug USB-C, wait briefly, reconnect (or the reset button).
3. Open the console:
   ```bash
   picocom -b 115200 /dev/ttyUSB1
   ```
4. **Expectation:** the **banner** of your firmware appears by itself – entirely without
   you having called `openFPGALoader -b …` beforehand. Exactly this proves that the
   configuration comes from the **flash**.

You test even more strictly like this: plug the board into a plain **USB power supply**
(or a power bank) without a PC. If the LEDs show their running light, or if the banner
comes immediately when plugged into another computer, your computer runs autonomously
from the flash.

Depending on the variant, "it worked" looks like this:

| Variant | Success signal after power-cycle |
|----------|-------------------------------|
| `soc_core_board` | banner + LED running light + UART echo (`[A]`) |
| `soc_sdram_board` | message "SDRAM OK: alle Muster korrekt zurückgelesen" |
| `boot_linux` | board reports in and waits for `SENDKERNEL` (kernel then via UART) |
| `mp_board` | waits for the REPL payload, then Python prompt |

## S11.10 Common Traps When Burning

⚠️ **Nothing appears after the power-cycle.** Did you really burn with `-f` (not just
`-b`)? Without `-f` the bitstream is only in the volatile FPGA SRAM and gone after
power-off.

⚠️ **No reset after burning.** Right after `-f` the FPGA may still show the old
configuration. Only the **power-cycle / reset** loads reliably from the flash – and
proves that the flash content is correct.

⚠️ **Wrong device for flashing.** openFPGALoader uses the JTAG path (ttyUSB0), the
console lies on the UART (ttyUSB1). Better not to leave a `picocom`/terminal open on the
UART while burning, it can interfere.

⚠️ **Linux does not boot "on its own".** This is **not** an error: only the small loader
is in the flash, the kernel comes via `upload-linux.py` over the UART (see S11.7). The
board that waits for `SENDKERNEL` after power-on has booted correctly from the flash.

⚠️ **Cable pulled during burning.** An interrupted flash operation can damage the flash
content. Then simply test volatilely again (`-b`) and burn cleanly anew (`-f`). The FPGA
itself takes no damage in the process.

⚠️ **SDRAM variant reads only zeros.** This is the known project bug from
[S4](S4-bitstream-board.md): build nextpnr **without** `--vopt ioreg_in_iob`. The build
scripts (`build_sdram_board.sh`, `build_boot_linux.sh`) already do this correctly – one
more reason to use the finished scripts instead of assembling the commands freely.

## S11.11 By Hand or via the IDE

As everywhere in the project: everything works both ways.

- **Command line:** `./build_*.sh` builds the `*.fs`, then
  `openFPGALoader -b tangnano20k -f *.fs`.
- **NanoSipeed IDE:** button **Build**, then **⚡ Flash (SRAM)** for testing and **⬇ To
  flash** for permanent burning (see [S1](S1-werkzeuge-ide.md), section S1.6). The
  buttons call exactly the same openFPGALoader commands in the background.

## S11.12 Summary

- The FPGA is **volatile** (SRAM); the **SPI flash** is non-volatile. At power-on the
  FPGA loads its configuration **from the flash**.
- `openFPGALoader -b tangnano20k x.fs` = **volatile** (test).
  `openFPGALoader -b tangnano20k -f x.fs` = **permanent** (flash). The whole difference is
  the `-f`.
- The bitstream is created as in [S4](S4-bitstream-board.md):
  Verilog → `yosys synth_gowin` → `nextpnr-himbaechel` → `gowin_pack` → `*.fs`. The build
  scripts produce `soc_core_board.fs`, `soc_sdram_board.fs`, `boot_linux.fs`,
  `mp_board.fs`.
- The **boot firmware** (`firmware.hex`) is already in the bitstream (preloaded boot BRAM,
  reset vector `0x0`) – it comes along when burning.
- **Linux does not fit into the BRAM:** only the loader `boot_linux.c` is flashed, the
  kernel comes via `upload-linux.py` over the **UART** (`ttyUSB1` @ 115200). See
  [V8](V8-boot-vorgang-detail.md).
- **JTAG = ttyUSB0** (flashing), **UART = ttyUSB1** (console). After burning, **reset /
  power-cycle**.
- **Proof of success:** the banner appears after a power-cycle **without** flashing again
  – then your computer boots autonomously from the flash.

---

*Cross-references: [S4 – From the core to the bitstream onto the board](S4-bitstream-board.md)
for the build flow in detail, and [V8 – The boot process clock by clock](V8-boot-vorgang-detail.md)
for the preloaded boot BRAM and the reset vector.*
