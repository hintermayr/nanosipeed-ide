# S5 – Building and Booting Linux Entirely Yourself

The masterpiece: building a real Linux kernel for the custom RISC-V, loading it into the
SDRAM over the serial line, and starting it. This chapter is the complete,
practical guide – with **every** pitfall that actually occurred. It goes deeper into
[Chapters 18–21](18-linux-anforderungen.md).

## S5.1 Checking Prerequisites

- The SDRAM bitstream runs on the board (`build_sdram_board.sh`, "SDRAM OK").
- The **Linux toolchain** is present: `sudo apt install gcc-riscv64-linux-gnu`.
- Build helpers: `make gcc git wget bc flex bison cpio`, and `python3` + `pyserial`.

⚠️ **Why a second toolchain?** The bare-metal `riscv-none-elf-gcc` cannot build the
**vDSO** of the kernel. The kernel needs `riscv64-linux-gnu-gcc` (builds
rv32). The `/init`, by contrast, is still built with the bare-metal toolchain.

## S5.1a Two Paths to a Userspace — and Why Only One Works

A kernel alone is not yet a runnable system: After boot Linux looks for a
first program (`/init`, PID 1). For this there are fundamentally two paths:

| Path | What you get | Reality on our HW |
|---|---|---|
| **A — full Buildroot userspace** | BusyBox shell, real tools, libc, `/etc`, package tree | **not viable** (see below) |
| **B — own mini initramfs** | a single static `/init` without libc | **our path** — fits in the 8 MB |

🔑 **The decisive insight (verified):** For **RISC-V 32-bit**, Buildroot offers
**only glibc** as a C library — the leaner alternatives **musl** and
**uClibc** are available in Buildroot only for **RV64**. But glibc alone takes up
several MB. Together with the ~5-MB kernel, that immediately blows the **8 MB** of SDRAM.

The calculation makes it unmistakable:

```text
   Kernel-Image          ~5,1 MB
 + glibc + BusyBox        mehrere MB
 ----------------------------------
   > 8 MB  -> passt NIE in unseren SDRAM
```

Therefore path A is completely out on **this** hardware. We take path B: a
**self-written, static `/init` without any library** that issues
syscalls directly via `ecall` (below, S5.2). This way the userspace stays at **a few
kilobytes** instead of several megabytes.

```mermaid
flowchart TB
    Q{"Userspace for RV32?"}
    Q -->|"Full Buildroot system"| A["glibc (only RV32 libc in Buildroot)"]
    A --> X["several MB + 5-MB kernel > 8 MB  ❌"]
    Q -->|"own mini init"| B["static, -nostdlib, raw syscalls"]
    B --> OK["a few KB  ✔  fits next to the kernel"]
```

> 💡 **Outlook:** Anyone with more RAM (larger SDRAM, external memory) could take path A
> with musl via an external toolchain after all. On the board's 8 MB, path B is
> without alternative — which is why the rest of this chapter revolves around the mini `/init`.

## S5.2 Step 1 – the Tiny `/init`

Since Buildroot offers only glibc for RV32 (too large for 8 MB, [Chapter 18](18-linux-anforderungen.md)),
we write a **static `/init` without libc** (raw syscalls):
```bash
cd linux
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -o init init.c
riscv-none-elf-strip init         # ~850 Bytes
```
⚠️ `/init` must **never end** (otherwise kernel panic) → infinite loop.

## S5.3 Step 2 – Fetching the Kernel

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz && cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-
```

## S5.4 Step 3 – Configuration (the FOUR Critical Fixes)

```bash
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig
```
The fragment enforces the four things without which it **does not** work:

```mermaid
graph TD
  A["RISCV_ISA_C = off"] -->|core cannot do C| OK1[no illegal fault]
  B["EFI = off"] -->|EFI does select RISCV_ISA_C| A
  C["STRICT_KERNEL_RWX = off"] -->|otherwise 4-MB align| OK2[Image 5 MB instead of 21 MB]
  D["HVC_RISCV_SBI + earlycon=sbi"] --> OK3[console without UART driver]
```

| Fix | Why |
|-----|-------|
| `# CONFIG_RISCV_ISA_C is not set` | our core has no compressed instructions |
| `# CONFIG_EFI is not set` | **EFI otherwise forces C** (`select RISCV_ISA_C`!) |
| `# CONFIG_STRICT_KERNEL_RWX is not set` | otherwise **21-MB** padding in the image |
| `CONFIG_HVC_RISCV_SBI=y`, `earlycon=sbi` | console over the SBI, no driver needed |

🔧 **Check (must be correct):**
```bash
grep -E "RISCV_ISA_C|EFI|STRICT_KERNEL_RWX" .config   # alle "is not set"
```

## S5.5 Step 4 – Build and Check

```bash
make -j$(nproc) Image
ls -l arch/riscv/boot/Image                               # Ziel ~5 MB (21 MB = RWX noch an!)
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # muss 0 sein
```
Everything automated in **one** step: `./build-kernel.sh`.

## S5.6 Step 5 – Device Tree

```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
```
The DTS tells the kernel: CPU `rv32ima`+`sv32`, `memory@80000000` (8 MB),
`bootargs = "console=hvc0 earlycon=sbi rdinit=/init"`.

## S5.7 Step 6 – the Boot Firmware

The 5-MB kernel does not fit in the 16-KB BRAM → an **M-mode loader** (`boot_linux.c`)
receives kernel+DTB over UART into the SDRAM and jumps to S-mode:
```bash
cd ..               # zurück nach 04-eigener-mmu-kern/
./build_boot_linux.sh    # Loader-Firmware -> Bitstream boot_linux.fs
```
Load layout: kernel at `0x80000000` (**4-MB-aligned!**), DTB up at
`0x807F0000`. The loader delegates page faults to S (for the MMU trick in `head.S`).

## S5.8 Step 7 – Flash, Send, Boot

```bash
openFPGALoader -b tangnano20k boot_linux.fs          # Loader ins SRAM
# Board druckt "SENDKERNEL" und wartet. Dann:
python3 linux/upload-linux.py /dev/ttyUSB1 \
        linux/linux-6.6.52/arch/riscv/boot/Image linux/eigenkern.dtb
```
The transfer of the 5 MB takes **~7–8 minutes** at 115200 baud. After that Linux starts.

⚠️ **Pitfalls during loading:**
- In the loader, **send nothing** during reception (UART without FIFO → byte loss).
- The "SENDKERNEL" **race**: the host listens briefly and then sends anyway.

## S5.9 What to Expect in the Boot Log

```
   Geladen. Starte Linux (S-Mode)...
   [    0.000000] Linux version 6.6.52 ...
   [    0.000000] Machine model: NanoSipeed Tang Nano 20K ...
   ... earlycon: sbi ... Memory: ... available ...
   [    x.xxxxxx] Run /init as init process
   === Eigener RISC-V (RV32IMA+Sv32) bootet / Linux -> /init laeuft ===
```
The line **"Linux version"** is the milestone: From there the kernel runs and talks
over *your* SBI console.

## S5.10 The Hard Limit: 8 MB

After the image (5 MB), only **~2.9 MB** of free RAM remain – below Linux's comfort
range. Possible outcomes: boot up to `/init`, or earlier "Out of memory". And without
caches at 27 MHz the boot takes **minutes**. That is part of the experiment. Ways
to make it smaller/faster: a `tinyconfig` base, a higher clock, caches/TLB
([Chapter 21](21-debugging-ausblick.md)).

## S5.11 Debugging with the SBI Probe

If the kernel stays mute, retrofit the SBI into a **diagnostic probe**: on unexpected
M-traps, output `mcause`/`mepc`/`mtval` ([Chapter 21](21-debugging-ausblick.md)).
This is how we found that the load address must be 4-MB-aligned and that the kernel uses the
`relocate_enable_mmu` page-fault trick (delegate page faults to S!).

## S5.11a Troubleshooting Table

| Symptom | Probable cause | Remedy |
|---|---|---|
| Build aborts with vDSO error | kernel built with bare-metal toolchain | `CROSS_COMPILE=riscv64-linux-gnu-` |
| `Image` ~21 MB instead of ~5 MB | `STRICT_KERNEL_RWX` on | check fragment, set to `n`, rebuild |
| "illegal instruction" very early | compressed instructions in the kernel | `RISCV_ISA_C=n` **and** `EFI=n` |
| Buildroot userspace does not fit | glibc (only RV32 libc) too large | path B: own mini `/init` (S5.1a) |
| Kernel panic "init exited" | `/init` ends instead of running | infinite loop with `nanosleep` (S5.2) |
| Panic "no working init found" | initramfs path/permissions wrong | `/init` to 755, check path in list |
| Kernel runs but stays mute | wrong console/bootargs | `earlycon=sbi console=hvc0`, `keep_bootcon` |
| Kernel dies right after the jump | load address not 4-MB-aligned | load kernel at `0x80000000` |
| Byte loss during the 5-MB transfer | sent during reception (no UART FIFO) | send nothing until loader done |
| "Out of memory" after a few MB | 8-MB limit reached | tighten the diet, `tinyconfig`, more RAM/clock |

## S5.12 Summary (Checklist)

0. **Choose a userspace path:** the full Buildroot system is ruled out (only glibc for RV32,
   too large) → **own mini initramfs** (S5.1a).
1. Build `/init` statically without libc (bare-metal toolchain).
2. Fetch kernel 6.6.52, `rv32_defconfig` + fragment, **Linux toolchain**.
3. Four fixes: **ISA_C off, EFI off, STRICT_KERNEL_RWX off, SBI console**.
4. `make Image` → ~5 MB, 0 compressed; DTB with `scripts/dtc`.
5. Loader bitstream (`build_boot_linux.sh`), kernel at **0x80000000** (4-MB align),
   delegate page faults to S.
6. Flash, `upload-linux.py` (~8 min), read the boot log.
7. Mind the **8 MB** limit; debug a mute kernel with the **SBI probe**.

---

*Continue with [S6 – Building and Deploying MicroPython](S6-micropython.md).*
