# MicroPython UNTER Linux (RV32-Userspace) mit NPU-Zugriff

Neben der bare-metal-Firmware (`build-micropython.sh` → `firmware.bin`, läuft
*statt* Linux im SDRAM) gibt es jetzt eine zweite Ausbaustufe: **MicroPython als
gewöhnliches Linux-Programm**, das *unter* dem eigenen RV32IMA-Linux-Kern läuft
und die NPU über `/dev/mem` anspricht.

## Warum ein zweiter Port?

| | bare-metal (`port/`) | unter Linux (`port_linux/`) |
|---|---|---|
| Läuft als | Firmware (ersetzt Linux) | Userspace-Prozess `/micropython` |
| I/O | direkt auf UART-MMIO | `read(0)`/`write(1)`-Syscalls |
| Heap | feste SDRAM-Region | statisches BSS (Kernel nullfüllt) |
| NPU | feste Adresse `0x0200E000` | `mmap("/dev/mem", 0x0200E000)` |
| Toolchain | `riscv-none-elf-gcc -nostdlib` | dieselbe, `-nostdlib -static -lgcc` |

Beide teilen sich `modnpu.c`, `mpconfigport.h`, `mphalport.h`. Der Linux-Port
überlagert nur Start-Code (`start.S`), I/O (`linux_io.c`), `main_linux.c` und das
`Makefile`. Kein libc, kein Buildroot – genau der freistehende Syscall-Stil von
`nsh.c` (dem `/init` der Linux-Shell).

## Voraussetzungen (schon erfüllt)

- Die **NPU steckt im Linux-Bitstream**: `build_sd_linux.sh` bindet die NPU-Verilog
  ein, `soc_linux_top32.v` dekodiert sie bei `0x0200E000`.
- **`/dev/mem` ist im initramfs freigeschaltet** (`linux/initramfs.list`:
  `nod /dev/mem 600 … c 1 1`). Damit reicht ein `mmap` – **kein Kernel-Treiber nötig**.

## Bauen

```bash
cd linux-baukasten/04-eigener-mmu-kern/python
./build-micropython-linux.sh
# -> micropython/ports/nanosipeed_linux/build/micropython
#    (statisches rv32ima-ilp32-ELF, ~500 KiB)
```

## Ins Linux bringen (initramfs)

`build-kernel.sh` bindet das Binary **optional** ein – nur wenn `MP_BIN` gesetzt ist
(Default: nicht enthalten, denn 8 MB RAM sind knapp):

```bash
cd ../linux
MP_BIN=../python/micropython/ports/nanosipeed_linux/build/micropython ./build-kernel.sh
# legt /micropython ins initramfs; baut arch/riscv/boot/Image
```

Danach wie gewohnt den Linux-Bitstream + das neue `Image` aufs Board/die SD-Karte
(`build_sd_linux.sh`, Serial→SD). Auf dem Board:

```text
/ # /micropython
=====================================================
  MicroPython UNTER LINUX auf dem eigenen RV32IMA
  REPL ueber stdin/stdout, NPU via /dev/mem-mmap
=====================================================
  [npu] /dev/mem @0x0200E000 gemappt -> import npu
>>> import npu
>>> npu.selftest()
True
>>> npu.cell([1,2,3,4],[1,1,1,1],0x40000000,0)
5
```

## Stand / Grenzen

- **Gebaut und statisch verifiziert** (gültiges rv32-Linux-ELF: LOAD-Segment mit
  BSS-Nullfüllung, `_start`→`main`→`exit_group`, Syscalls `openat`/`mmap`/`read`/
  `write` mit korrektem `a7`-ABI).
- **Laufzeittest steht aus** – er braucht das Board (Linux-mit-NPU booten,
  `/micropython` im initramfs). Ein Host-Smoke-Test ginge mit `qemu-riscv32`
  (User-Mode); dort schlägt nur das `/dev/mem`-mmap fehl (keine NPU), der REPL
  läuft. `qemu-riscv32` ist in dieser Umgebung nicht installiert.
- **MMIO-Caching:** `/dev/mem`-Mappings einer Nicht-RAM-Region bekommen vom Kernel
  üblicherweise `pgprot_noncached`. Falls sich die NPU am Board doch gecacht
  verhält, das `openat` in `linux_io.c` um `O_SYNC` ergänzen.
