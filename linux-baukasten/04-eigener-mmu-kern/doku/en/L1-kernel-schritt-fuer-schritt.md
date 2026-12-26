# L1 — Building the Kernel/Linux Step by Step

This chapter is the **precise rebuild guide**. Chapter 19 explains *why* each switch
is set the way it is, S8 shows *how* the build works inside — here you get
every command **individually**, with expected output and a troubleshooting box
per step. If you go through it from top to bottom, you end up with a bootable
`Image` + `eigenkern.dtb` on a FAT32 microSD and a flashed boot firmware
that loads both into the SDRAM and jumps to the kernel in S-mode.

> **An honest assessment up front:** The **build, flash and load path works** —
> the firmware reads `IMAGE` and `BOARD.DTB` from the card into the SDRAM and jumps to
> the kernel. The **kernel boot itself is still being debugged on the board**: it hangs early
> (a few milliseconds after the relocation), silently. This guide takes you right
> up to this open point and marks it clearly (step 10).

---

## Step 0 — Overview and Prerequisites

**Three** build products come out of **three** toolchains:

```mermaid
flowchart TB
    src["linux-6.6.52 source"]
    frag["kernel-fragment.config"]
    dts["eigenkern.dts"]
    initc["init.c"]
    img["arch/riscv/boot/Image · approx. 5.14 MB"]
    dtb["eigenkern.dtb · 797 B"]
    initbin["init · static · a few KB"]
    sd["FAT32 microSD · IMAGE + BOARD.DTB"]
    fs["sd_linux.fs · bitstream with boot_sd.c"]
    board["Tang Nano 20K · console on ttyUSB1"]

    src --> img
    frag --> img
    initc --> initbin
    initbin --> img
    dts --> dtb
    img --> sd
    dtb --> sd
    fs --> board
    sd --> board
```

The three toolchains and their roles:

| Product | Tool | Reason |
|---|---|---|
| Linux kernel (incl. vDSO) | `riscv64-linux-gnu-gcc` (apt: `gcc-riscv64-linux-gnu`) | The vDSO needs a real `linux` target; bare-metal fails here |
| `/init`, boot firmware | `~/oss-cad-suite/bin/riscv-none-elf-gcc` (newlib/bare-metal) | `-nostdlib -static`, own startup code, no OS underneath |
| Device tree | `scripts/dtc/dtc` (the kernel's own compiler) | `.dts` (text) → `.dtb` (binary), purely declarative |

**Required packages (Debian/Ubuntu):**

```bash
sudo apt update
sudo apt install -y gcc-riscv64-linux-gnu wget flex bison libncurses-dev \
    build-essential bc libssl-dev
```

- `gcc-riscv64-linux-gnu` — the Linux cross toolchain for the kernel.
- `flex bison` — the kernel build needs them (among other things for Kconfig/dtc generation).
- `libncurses-dev` — only if you want to use `make menuconfig` interactively.
- `bc libssl-dev` — Kbuild helper tools during the kernel build.

The **second** toolchain (`riscv-none-elf-gcc`) lives in `~/oss-cad-suite/bin` and
is not installed via apt (see the project's toolchain setup).

> **Space requirements:** the kernel tarball is ~140 MB; unpacked + built, plan for **~2 GB**
> of free disk space. The first build takes a few minutes, depending on the CPU.

The **working directory** for all kernel steps is the project's `linux/` folder:

```bash
cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern/linux
```

> **Troubleshooting — step 0**
> - `apt` does not find `gcc-riscv64-linux-gnu` → enable the `universe` repo
>   (`sudo add-apt-repository universe`) and repeat `apt update`.
> - Little space → the build later aborts with "No space left on device";
>   check `df -h .` beforehand.

---

## Step 1 — Check Both Toolchains

```bash
riscv64-linux-gnu-gcc --version
~/oss-cad-suite/bin/riscv-none-elf-gcc --version
```

**Expected output (versions may differ):**

```text
riscv64-linux-gnu-gcc (Debian 12.2.0-...) 12.2.0
...
riscv-none-elf-gcc (xPack GNU RISC-V Embedded GCC ...) 13.2.0
```

Both compilers must report a version **without errors**. The first builds the
kernel, the second `/init` and the boot firmware.

> **Troubleshooting — step 1**
> - `riscv64-linux-gnu-gcc: command not found` → package `gcc-riscv64-linux-gnu`
>   is missing (step 0).
> - `riscv-none-elf-gcc: command not found` → `~/oss-cad-suite` not unpacked or
>   path wrong. Check `ls ~/oss-cad-suite/bin/riscv-none-elf-gcc`.
> - **Do not mix them up:** the kernel is built with the `riscv64`-named compiler,
>   even though it is a **32-bit** kernel. The bit width is determined not by the name
>   but by `ARCH=riscv` + the rv32 `.config` (`-march=rv32ima -mabi=ilp32`).

---

## Step 2 — Fetch and Unpack the Kernel Source

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz
```

**Expected output:**

```text
... linux-6.6.52.tar.xz    100%[==================>] 139,XXM ...
```

Afterwards the folder `linux-6.6.52/` exists. Check:

```bash
ls -d linux-6.6.52 && cat linux-6.6.52/Makefile | head -3
```

```text
linux-6.6.52
# SPDX-License-Identifier: GPL-2.0
VERSION = 6
PATCHLEVEL = 6
```

> **Note:** the project script `build-kernel.sh` does exactly this automatically
> (downloads to `linux-6.6.52/`, uses `KVER=6.6.52`). This chapter shows the
> individual steps so that every intermediate state can be checked. If you want it convenient,
> just call `./build-kernel.sh` at the end — it encapsulates steps 2 to 7.

> **Troubleshooting — step 2**
> - Download aborts → check the URL exactly (`v6.x`, file name `linux-6.6.52.tar.xz`).
> - `tar: xz: command not found` → `sudo apt install xz-utils`.
> - Use **exactly this version** (6.6.52); other minor versions may shift the
>   config symbols slightly.

---

## Step 3 — Generate the Configuration (Base + Fragment + 4 Fixes)

First change into the kernel tree and set the two environment variables:

```bash
cd linux-6.6.52
export ARCH=riscv
export CROSS_COMPILE=riscv64-linux-gnu-
```

Set the base configuration (32-bit):

```bash
make rv32_defconfig
```

```text
#
# configuration written to .config
#
```

Now lay our fragment on top. The real fragment lives in the project as
`linux/kernel-fragment.config` (it additionally contains the "diet" that removes graphics, networking,
USB etc.). The merge:

```bash
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig
```

**Expected output (excerpt):**

```text
Using .config as base
Merging ../kernel-fragment.config
...
#
# merged configuration written to .config
#
```

### The FOUR Critical Fixes — What They Do

These four are in the fragment and decide **boots / does not boot** and
**fits in 8 MB / does not fit**:

| # | Config line | Why it has to be there |
|---|---|---|
| 1 | `# CONFIG_RISCV_ISA_C is not set` | Our core **cannot do compressed instructions**. A kernel with C instructions raises "illegal instruction" at the first compressed instruction. |
| 2 | `# CONFIG_EFI is not set` | **Nastiest trap:** `CONFIG_EFI` internally does `select RISCV_ISA_C` — it switches C **back on**, even though you turned it off in fix 1. Only with EFI=off does C stay off. Our bare SoC does not need UEFI. |
| 3 | `# CONFIG_STRICT_KERNEL_RWX is not set` | Otherwise the linker aligns `.text`/`.rodata`/`.data` to **4 MB boundaries** (for megapage permissions). The raw image fills the gaps with zeros → **21 MB instead of ~5 MB**. Never fits in 8 MB. |
| 4 | SBI console: `CONFIG_HVC_RISCV_SBI=y`, `CONFIG_SERIAL_EARLYCON=y` (+ `CONFIG_RISCV_SBI`, `CONFIG_RISCV_SBI_V01`) | Linux uses the **SBI console** instead of a UART driver, which we do not have. `earlycon=sbi` prints even before the driver starts. |

Check that all four really made it into `.config`:

```bash
grep -E "RISCV_ISA_C|CONFIG_EFI |HVC_RISCV_SBI|STRICT_KERNEL_RWX|SERIAL_EARLYCON" .config
```

**Expected output:**

```text
# CONFIG_RISCV_ISA_C is not set
# CONFIG_EFI is not set
CONFIG_HVC_RISCV_SBI=y
# CONFIG_STRICT_KERNEL_RWX is not set
CONFIG_SERIAL_EARLYCON=y
```

> **Troubleshooting — step 3**
> - `RISCV_ISA_C` is back at `=y` despite the fragment → **EFI is still on**. Check
>   `grep CONFIG_EFI .config`; it must be `# CONFIG_EFI is not set`. Then
>   run `make olddefconfig` again.
> - `merge_config.sh` reports "not found" for symbols → not an error, just a hint about
>   options that this kernel version names differently. The four above are what matter.
> - Unsure what an option does → `make menuconfig`, search for the symbol with `/`
>   (only for **exploring**; changes belong in the fragment, not in the menu).

---

## Step 4 — Build the Kernel

```bash
make -j$(nproc) Image
```

`-j$(nproc)` uses all CPU cores. Only the raw `Image` is built (no
`zImage`, no modules — those are disabled).

**Expected output (end):**

```text
  ...
  OBJCOPY arch/riscv/boot/Image
  Kernel: arch/riscv/boot/Image is ready
```

The first run takes the longest (everything is new). After that Kbuild builds **incrementally**,
only what changed.

> **Troubleshooting — step 4**
> - Abort with `__vdso_rt_sigreturn_offset undeclared` or similar → you are building with the
>   **bare-metal** toolchain. `echo $CROSS_COMPILE` must show `riscv64-linux-gnu-`.
> - `flex: not found` / `bison: not found` → install the packages from step 0.
> - `No space left on device` → disk full (step 0).
> - Very long graphics/DRM compiles → the fragment was not merged; `.config` is the
>   bare `rv32_defconfig`. Repeat step 3.

---

## Step 5 — Check the Image (Size + No Compressed Instructions)

Two checks decide whether the image is suitable for **our** processor.

**5a — Size:**

```bash
ls -l arch/riscv/boot/Image
```

**Expected output:**

```text
-rw-rw-r-- 1 user user 5394516 ... arch/riscv/boot/Image
```

Target: **approx. 5.14 MB (5,394,516 bytes)**. If it is ~21 MB,
`STRICT_KERNEL_RWX` is still on (fix 3).

**5b — Zero compressed instructions:**

```bash
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"
```

**Expected output:**

```text
0
```

Any number **greater than 0** means: compressed instructions in the kernel → at boot
"illegal instruction". Then check fix 1 **and** fix 2.

| Check | Target | Failure points to |
|---|---|---|
| `Image` size | ~5.14 MB | ~21 MB → `STRICT_KERNEL_RWX` on (fix 3) |
| `c.` instruction count | `0` | `> 0` → `RISCV_ISA_C` on, usually because `EFI` is on (fix 1/2) |

**The 8 MB budget as a calculation.** Why ~5.14 MB is the target and 21 MB is deadly:

```text
   SDRAM gesamt         0x00800000 = 8 388 608 B = 8,00 MiB
 - Image                             5 394 516 B ≈ 5,14 MiB
 ----------------------------------------------------------
 = frei für Kernel-RAM             ≈ 2,9 MiB      (knapp, aber reicht zum Boot)

   Image mit STRICT_RWX ≈ 21 MB  >  8 MB          -> passt NIE
```

The kernel is loaded to `0x80000000` (4 MB aligned, see step 10), the DTB
to the top end at `0x807F0000` (64 KiB below the end of the SDRAM) — so the kernel
(growing from below) and the DTB (sitting at the top) never collide.

> **Troubleshooting — step 5**
> - `objdump` does not find `vmlinux` → in the kernel tree `vmlinux` stays after `make`
>   in the root directory. Check `ls -l vmlinux`.
> - Count > 0 although EFI is off → you forgot `make olddefconfig` after the fragment merge;
>   then run `make -j$(nproc) Image` again.

---

## Step 6 — Build the Device Tree (DTB)

The kernel brings its own `dtc`. First build it, then compile our `eigenkern.dts`:

```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
ls -l ../eigenkern.dtb
```

**Expected output:**

```text
-rw-rw-r-- 1 user user 797 ... ../eigenkern.dtb
```

The DTB is **797 bytes** in size. It describes our hardware declaratively:

| Property in the DTS | Value | Meaning |
|---|---|---|
| `bootargs` | `console=hvc0 earlycon=sbi rdinit=/init keep_bootcon loglevel=8` | console via SBI, start `/init` directly |
| `memory@80000000` `reg` | `<0x80000000 0x00800000>` | 8 MB SDRAM from 0x80000000 |
| `riscv,isa` | `"rv32ima"` | **without C** — exactly our extensions |
| `mmu-type` | `"riscv,sv32"` | Sv32 paging |
| `timebase-frequency` | `27000000` | mtime clock = 27 MHz |

Quickly check that it is a valid DTB (magic `d00dfeed`):

```bash
od -An -tx1 -N4 ../eigenkern.dtb
```

```text
 d0 0d fe ed
```

> **Troubleshooting — step 6**
> - `scripts/dtc/dtc: No such file` → run `make scripts_dtc` first. If that fails,
>   fall back to the system `dtc` (`sudo apt install device-tree-compiler`).
> - DTB much larger/smaller than 797 B → a different `eigenkern.dts` was used; check
>   that you compiled the project DTS from `linux/`.
> - Magic is not `d00dfeed` → the file is not a DTB (wrong `-O` option).

---

## Step 7 — Build `/init` and Embed It as initramfs

`/init` is the first userspace program (PID 1). It is **static, without libc**
(glibc does not fit in 8 MB) and issues raw syscalls via `ecall` (write=64,
nanosleep=101). Built with the **bare-metal** toolchain:

```bash
~/oss-cad-suite/bin/riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os \
    -ffreestanding -nostdlib -static -fno-pic -o ../init ../init.c
~/oss-cad-suite/bin/riscv-none-elf-strip ../init
wc -c < ../init
```

**Expected output:**

```text
<wenige tausend> 
```

The `init` is embedded into the kernel via the initramfs list (`linux/initramfs.list`)
— that is why `CONFIG_INITRAMFS_SOURCE` in the fragment points to this list. The
list contains `/init`, `/dev` and `/dev/console`:

```text
dir /dev 755 0 0
nod /dev/console 644 0 0 c 5 1
file /init <pfad-zu-init> 755 0 0
```

> **Important:** `/init` must **never end** — otherwise the kernel panics ("init
> exited"). That is why after the greeting it runs in an endless loop with
> `nanosleep` (heartbeat dot every ~2 s).

> **Convenient all-in-one run:** exactly steps 2–7 are in the project script. Instead of doing everything
> individually, this suffices:
> ```bash
> cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern/linux
> ./build-kernel.sh
> ```
> It builds `/init`, fetches/configures/builds the kernel, compiles the DTB and at the
> end prints the image size (the decisive 8 MB test).

> **Troubleshooting — step 7**
> - Kernel panics "Kernel panic - not syncing: No working init found" →
>   initramfs path in the list is wrong or `/init` is not executable (755).
> - `/init` built with the **Linux** toolchain → unintentionally pulls in libc dependencies;
>   always use `riscv-none-elf-gcc` + `-nostdlib -static`.

---

## Step 8 — Prepare the SD Card (FAT32, Copy Image + DTB)

The boot firmware reads **two** files from a **FAT32** microSD. The names
must be in **8.3 format in UPPERCASE**, because the firmware looks for exactly
`IMAGE` and `BOARD.DTB`:

| File on the card | Source | Firmware loads it to |
|---|---|---|
| `IMAGE` | `arch/riscv/boot/Image` | `0x80000000` (start of SDRAM) |
| `BOARD.DTB` | `eigenkern.dtb` | `0x807F0000` |

Format the card as FAT32 (example — **check the device, do not copy blindly!**):

```bash
lsblk                       # find the right device, e.g. /dev/sdX1
sudo mkfs.vfat -F 32 /dev/sdX1
```

Mount it and copy the two files with **uppercase names**:

```bash
sudo mkdir -p /mnt/sd
sudo mount /dev/sdX1 /mnt/sd
sudo cp arch/riscv/boot/Image /mnt/sd/IMAGE
sudo cp ../eigenkern.dtb      /mnt/sd/BOARD.DTB
sync
ls -l /mnt/sd
sudo umount /mnt/sd
```

**Expected output of `ls`:**

```text
-rwxr-xr-x 1 root root 5394516 ... IMAGE
-rwxr-xr-x 1 root root     797 ... BOARD.DTB
```

> **Troubleshooting — step 8**
> - Firmware later reports "IMAGE nicht gefunden" → the file is called `Image` instead of
>   `IMAGE` or sits in a subfolder. Both files belong in the **root**
>   directory, name in uppercase.
> - "FAT32-Mount fehlgeschlagen" → the card is exFAT/NTFS, not FAT32. Reformat with
>   `mkfs.vfat -F 32`.
> - Card too large for FAT32 in a GUI tool → `-F 32` forces FAT32 even on large
>   cards.

---

## Step 9 — Flash the Bitstream with the Boot Firmware

The bitstream `sd_linux.fs` contains the combined SoC (own core + 32-bit
SDRAM + SD controller) **and** the boot firmware `boot_sd.c` in BRAM. Build:

```bash
cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern
./build_sd_linux.sh
```

**Expected output (end):**

```text
   Bitstream: sd_linux.fs (<...> Bytes)
FERTIG. Flashen (ttyUSB1 schliessen!):  .../openFPGALoader -b tangnano20k sd_linux.fs
```

Then flash — **important: `/dev/ttyUSB1` must be closed** (no picocom/
screen open), otherwise access fails:

```bash
~/oss-cad-suite/bin/openFPGALoader -b tangnano20k sd_linux.fs
```

**Expected output:**

```text
write to ram
Done
```

> **Board ports:** `ttyUSB0` = JTAG (for flashing/debugging), `ttyUSB1` = UART console.
> Do not mix them up.

> **Troubleshooting — step 9**
> - `openFPGALoader` does not find the board → check USB cable/permissions
>   (`sudo` or udev rule).
> - Flashing hangs or aborts → an open console on `ttyUSB1` is blocking.
>   First close picocom/screen, then flash.
> - Firmware "< 16384 Bytes für BRAM" exceeded → `boot_sd.c` is too large; the
>   script reports the firmware size at the top.

---

## Step 10 — Open the Console and Boot

Open the console on `ttyUSB1` at **115200 baud**:

```bash
picocom -b 115200 /dev/ttyUSB1
# Alternative:
# screen /dev/ttyUSB1 115200
```

Then restart the board (reset button or power). The **boot firmware** prints
first (this is the part that works reliably):

```text
== Kernel von SD laden (FAT32) ==
SD bereit.
FAT32: bps=512 spc=... rootClus=...
Lade IMAGE -> 0x80000000 ...
Lade BOARD.DTB -> 0x807F0000 ...
Geladen. ksz=5394516 dsz=797
K[0..3]: ... DTB0=edfe0dd0
Starte Linux (S-Mode)...
 [ARMED mtime=...]
```

- `ksz=5394516` confirms: the whole image arrived.
- `dsz=797` confirms: the DTB arrived.
- `DTB0=edfe0dd0` is the DTB magic `d00dfeed` (read little-endian) — the
  firmware has a **valid** DTB in the SDRAM.
- `[ARMED ...]` = the watchdog/PC sampler is armed; if the kernel does not fire,
  an M-timer tick prints the hang point (`mepc`/`scause`/`sepc`/`stvec`).

**If the kernel boots all the way through** (target picture), the SBI earlycon output appears and
at the end `/init`:

```text
[    0.000000] Linux version 6.6.52 ...
[    0.000000] Machine model: NanoSipeed Tang Nano 20K (eigener RV32IMA-Kern)
...
========================================
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
========================================
```

> **Open point (honestly):** currently **the kernel hangs early on the board** — about
> 3 ms after the relocation, before the first `printk` lines come through. The
> load-and-jump path (everything up to `Starte Linux (S-Mode)...`) is proven; the
> "last mile" of the kernel boot is the subject of ongoing troubleshooting (see the
> debugging chapter). The firmware diagnostics (`[ARMED]` + PC sampler) are built in for exactly this purpose.

> **Troubleshooting — step 10**
> - No output at all → wrong baud rate (must be **115200**) or wrong port
>   (`ttyUSB1`, not `ttyUSB0`).
> - "SD nicht bereit (CTRL=...)" → card not detected; reinsert, check FAT32.
> - Firmware outputs appear, but **silence** after `Starte Linux...` → exactly the
>   open kernel hang described above; the `[ARMED]` diagnostics deliver the
>   hang PC.

---

## Step 11 — Overall Troubleshooting Catalog

| Symptom | Probable cause | Remedy |
|---|---|---|
| `Image` is ~21 MB | `CONFIG_STRICT_KERNEL_RWX=y` (fix 3 missing) | check the fragment, `make olddefconfig`, rebuild |
| `objdump` count > 0 (compressed inside) | `RISCV_ISA_C=y`, usually because `EFI=y` | fix 1 **and** fix 2, then `make olddefconfig` + rebuild the image |
| vDSO error during build | bare-metal compiler instead of the Linux toolchain | set `CROSS_COMPILE=riscv64-linux-gnu-` |
| "No working init found" (panic) | initramfs path/permissions wrong | set `/init` to 755, check the path in `initramfs.list` |
| Firmware: "IMAGE nicht gefunden" | file name not `IMAGE` (8.3, UPPERCASE) or subfolder | copy the file as `IMAGE` to the card's root dir. |
| Firmware: "BOARD.DTB nicht gefunden" | DTB name not `BOARD.DTB` | copy as `BOARD.DTB` to the root dir. |
| Firmware: "FAT32-Mount fehlgeschlagen" | card is exFAT/NTFS | reformat with `mkfs.vfat -F 32` |
| `DTB0` is **not** `edfe0dd0` | DTB damaged/copied wrongly | repeat steps 6 + 8 |
| Flashing fails/hangs | console on `ttyUSB1` open | close picocom/screen, then flash |
| No console output | wrong baud/port | **115200** on `ttyUSB1` |
| Silence **after** `Starte Linux...` | **open kernel hang** (~3 ms after relocation) | known debug point; evaluate the `[ARMED]` PC sampler |

---

## Step 12 — Troubleshooting: the Three Classic Errors in Detail

Three errors **really** occurred in the project and regularly cost beginners hours.
Here each one with error text, cause, diagnosis and fix — so you recognize them immediately
next time.

### 12.1 The vDSO Build Error (Wrong Toolchain)

**Error text (typical):**

```text
error: '__vdso_rt_sigreturn_offset' undeclared
arch/riscv/kernel/vdso/... : recipe failed
```

**Cause:** The kernel builds a **vDSO** — a tiny shared library that it
later maps into every userspace process (for fast syscalls such as
`gettimeofday`). Shared-library code requires a real **`linux` target** in the compiler.
The bare-metal `riscv-none-elf-gcc` (newlib, target `none`) cannot do that and
aborts exactly at the vDSO step.

**Diagnosis:**

```bash
echo $CROSS_COMPILE        # MUSS  riscv64-linux-gnu-  zeigen
which ${CROSS_COMPILE}gcc  # darf NICHT auf ~/oss-cad-suite/... zeigen
```

**Fix:** Build the kernel with the **Linux** toolchain, only `/init`/firmware with the
bare-metal one:

```bash
export CROSS_COMPILE=riscv64-linux-gnu-   # kernel
# /init, on the other hand, still:  ~/oss-cad-suite/bin/riscv-none-elf-gcc ...
```

> 💡 Remember: **two** toolchains, deliberately separate. The name `riscv64` is correct,
> even though the kernel is 32-bit — the bit width is determined by `-march=rv32ima -mabi=ilp32`.

### 12.2 RVC Comes Back via EFI (Compressed Instructions Despite Fix 1)

**Symptom:** You set `# CONFIG_RISCV_ISA_C is not set`, yet the
objdump test (step 5b) reports a number **> 0**, or on the board "illegal instruction"
shows up very early.

**Cause:** `CONFIG_EFI` (**on** by default) internally contains
`select RISCV_ISA_C`. A `select` **trumps** the user's `is not set` wish —
`make olddefconfig` therefore silently switches C back on.

**Diagnosis:**

```bash
grep -rn "select RISCV_ISA_C" arch/riscv/Kconfig   # shows the selector (EFI)
grep -E "CONFIG_EFI |RISCV_ISA_C" .config          # check both!
```

If `CONFIG_EFI=y`, `RISCV_ISA_C` is guaranteed to be `y` as well, no matter what you
wanted.

**Fix:** Switch EFI off **too**, then `olddefconfig` and rebuild the image:

```text
# CONFIG_RISCV_ISA_C is not set
# CONFIG_EFI is not set          <-- ohne diese Zeile bleibt C an!
```

```bash
make olddefconfig
make -j$(nproc) Image
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # now 0
```

### 12.3 The Image That Is Too Big (21 MB Instead of 5 MB)

**Symptom:** `ls -l arch/riscv/boot/Image` shows **~21 MB**. It does not fit onto the SD/the SDRAM,
or the firmware reports "Image zu groß".

**Cause:** `CONFIG_STRICT_KERNEL_RWX=y` aligns `.text`, `.rodata` and `.data`
each to **4 MiB boundaries** (for separate megapage permissions). The raw `Image`
writes the gaps in between as **zero padding** → ~4.5 MB of content becomes
~21 MB (≈ 16 MB of zeros).

**Diagnosis:**

```bash
grep STRICT_KERNEL_RWX .config    # must NOT be =y
riscv64-linux-gnu-readelf -S vmlinux | grep -E "\.text|\.rodata|\.data"
# with RWX=y the addresses jump in 0x400000 steps (4 MiB)
```

**Fix:**

```text
# CONFIG_STRICT_KERNEL_RWX is not set
```

```bash
make olddefconfig
make -j$(nproc) Image
ls -l arch/riscv/boot/Image       # now ~5.14 MB
```

### 12.4 Quick Decision Tree

```mermaid
flowchart TD
    S{"Build/boot fails"}
    S -->|"build aborts with vDSO error"| A["wrong toolchain -> 12.1"]
    S -->|"objdump count > 0 / illegal instr."| B["RVC via EFI -> 12.2"]
    S -->|"Image ~21 MB"| C["STRICT_RWX -> 12.3"]
    S -->|"silent after 'Starte Linux...'"| D["open kernel hang -> step 10"]
```

---

## Summary

- **Three products, three toolchains:** kernel `Image` (glibc cross compiler, incl.
  vDSO), `eigenkern.dtb` (the kernel's own `dtc`), `/init` (bare-metal, static).
- **Four critical config fixes:** `RISCV_ISA_C` off, **EFI off** (otherwise C comes
  back), **`STRICT_KERNEL_RWX` off** (otherwise 21 MB padding), **SBI console** on.
- **Two mandatory checks:** image ~5.14 MB **and** zero compressed instructions.
- **SD + flash:** `IMAGE` + `BOARD.DTB` (8.3 UPPERCASE) on FAT32; the firmware
  `sd_linux.fs` loads to `0x80000000` / `0x807F0000` and jumps to S-mode.
- **Console:** `ttyUSB1` @115200; the firmware outputs up to `Starte Linux...` are
  proven, the kernel boot itself is the **open debug point**.
- **Three classic errors** (step 12): vDSO error = wrong toolchain; RVC despite
  fix 1 = EFI still on; 21 MB image = `STRICT_KERNEL_RWX` still on. Each has a
  clear diagnosis (`echo $CROSS_COMPILE`, objdump count, `ls -l Image`).
```
