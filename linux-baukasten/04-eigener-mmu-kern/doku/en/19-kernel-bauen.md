# Chapter 19 – Building the Linux Kernel

Now we build a real Linux kernel (version 6.6.52), suitable for our
processor. This chapter is a practical guide **with all the pitfalls** that
really occurred – because building the kernel "somehow" is easy, building it *suitable and
small enough* was the actual challenge. Files:
`linux/build-kernel.sh`, `linux/kernel-fragment.config`, `linux/init.c`.

## 19.1 The Tiny `/init` (Userspace without libc)

First the first program that Linux will start. Since glibc does not fit in 8 MB
([Chapter 18](18-linux-anforderungen.md)), we write `/init` **without any
library** – it uses the Linux system calls directly via `ecall`:

```c
static long sys3(long n, long a, long b, long c){
    register long r7 asm("a7")=n;   // Syscall-Nummer
    register long r0 asm("a0")=a, r1 asm("a1")=b, r2 asm("a2")=c;
    asm volatile("ecall":"+r"(r0):"r"(r1),"r"(r2),"r"(r7):"memory");
    return r0;
}
void _start(void){
    sys3(64, 1, (long)"Linux lebt auf eigenem RISC-V!\n", 30);  // write(1,...)
    for(;;) sys3(101, (long)&ts, 0, 0);   // nanosleep (nie enden!)
}
```
Syscall 64 = `write`, 101 = `nanosleep`. Built with the bare-metal toolchain:
```bash
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -o init init.c
riscv-none-elf-strip init     # Ergebnis: ~850 Bytes!
```
⚠️ **Important:** `/init` must **never end** – otherwise the kernel panics ("init
exited"). Hence the infinite loop with `nanosleep`.

## 19.2 Fetching the Kernel Source

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz && cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-   # die Linux-Toolchain!
```

⚠️ **Exactly this version (6.6.52).** Other minor versions sometimes shift
config symbols or pull dependencies differently — then the four fixes below
no longer match letter for letter. Whoever wants to build reproducibly nails down the tag:

```bash
sha256sum linux-6.6.52.tar.xz          # Prüfsumme gegen kernel.org vergleichen
cat linux-6.6.52/Makefile | head -5    # VERSION=6 PATCHLEVEL=6 SUBLEVEL=52
```

The two environment variables `ARCH` and `CROSS_COMPILE` are the linchpin
of the whole build:

| Variable | Value | What it does |
|---|---|---|
| `ARCH` | `riscv` | selects the branch `arch/riscv/` (linker script, `head.S`, defconfigs) |
| `CROSS_COMPILE` | `riscv64-linux-gnu-` | prefix in front of **every** tool: calls `riscv64-linux-gnu-gcc`, `-ld`, `-objcopy` … |

You can also pass them directly with every `make`
(`make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- …`) — the result is identical.
`export` only saves typing.

## 19.3 The Base Configuration

The kernel has thousands of configuration options. We start from `rv32_defconfig`
(32-bit base) and add a **fragment** with our adjustments:
```bash
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config kernel-fragment.config
make olddefconfig
```

What the three lines do:

| Command | Effect |
|---|---|
| `make rv32_defconfig` | writes a **proven** 32-bit base configuration to `.config` (comes from `arch/riscv/configs/rv32_defconfig`) |
| `merge_config.sh -m` | lays our fragment **over** the base; `-m` = merge only, don't immediately run `olddefconfig` |
| `make olddefconfig` | fills all questions opened up by the merge **without prompting** with the defaults and resolves `select`/`depends on` |

⚠️ The concluding `make olddefconfig` is **not optional**: only here do the
`select` dependencies take effect (e.g. "EFI pulls in RISCV_ISA_C"). Whoever forgets it builds from
a half-finished `.config` and wonders why C is in again despite the fragment.

## 19.4 The FOUR Critical Config Fixes

Here lies the heart of this chapter. Four settings *must* be right, otherwise the
kernel does not boot or is too large. Each was its own debugging hunt.

### Fix 1 – No Compressed Instructions
```
# CONFIG_RISCV_ISA_C is not set
```
Our core cannot do "C" ([Chapter 6](06-riscv-isa.md)). A kernel with
C instructions would trigger "illegal instruction" at the first compressed instruction.

### Fix 2 – Disable EFI (otherwise C comes back!)
```
# CONFIG_EFI is not set
```
⚠️ **The nastiest trap:** `CONFIG_RISCV_ISA_C` cannot be disabled at first –
it keeps jumping back to "on". Reason: the option `CONFIG_EFI`
(UEFI support, on by default) internally does `select RISCV_ISA_C` – it
*forces* C. Only when you disable **EFI** does C stay off. Finding this hidden
dependency cost time (you have to search the kernel source for
`select RISCV_ISA_C`). We don't need UEFI on our bare SoC anyway.

This is how you make the hidden dependency visible yourself:

```bash
grep -rn "select RISCV_ISA_C" arch/riscv/Kconfig
# zeigt, dass config EFI (und ggf. andere) RISCV_ISA_C per select erzwingt
```

The mechanics behind it: a `select FOO` in Kconfig turns `FOO` on **hard** and
ignores that the user wanted it set to `n` via a fragment — `select` trumps the user's
wish. So as long as any *active* option selects `RISCV_ISA_C`,
C comes back, no matter how often you write `# CONFIG_RISCV_ISA_C is not set`. Only when
the **selector** (here `EFI`) itself is off does C stay off. Rule of thumb: *An
`is not set` line always loses against a `select` from elsewhere.*

### Fix 3 – No Megapage RWX (otherwise Image 21 MB!)
```
# CONFIG_STRICT_KERNEL_RWX is not set
```
⚠️ **The most astonishing trap:** With this option the linker aligns `.text`,
`.rodata`, and `.data` each to **4 MB boundaries** (so they can be mapped as megapages
with different permissions). The raw image
(`objcopy -O binary`) fills the gaps in between with zeros → from 4.5 MB of real
content came a **21 MB image** (16 MB of zero padding!). That never fits into 8 MB.
Without `STRICT_KERNEL_RWX`, the sections pack tightly → **5.1 MB**. You find this trap
only by looking at the section addresses in the `vmlinux` and noticing the
4 MB jumps.

This is how you make the 4 MB jumps visible yourself — the start addresses of `.text`,
`.rodata`, `.init`, and `.data` lie, with RWX, a multiple of `0x400000`
(= 4 MiB) apart:

```bash
riscv64-linux-gnu-readelf -S vmlinux | grep -E "\.text|\.rodata|\.data|\.init"
# Mit STRICT_KERNEL_RWX=y: Adressen springen in 0x400000-Schritten
# Ohne:                    Abschnitte folgen dicht aufeinander
```

The calculation of why 4.5 MB suddenly becomes 21 MB: four sections, each pushed to the
next 4 MiB boundary, plus the rest → roughly `5 × 4 MiB ≈ 20–21 MB`. The raw
`Image` knows no "holes": `objcopy -O binary` writes every byte between the first
and last section out **for real**, the gaps as zeros. The ELF `vmlinux`
stays small (it stores gaps only as an address specification) — that is why you only see the
explosion at the `Image`, not at the `vmlinux`.

### Fix 4 – Console over SBI
```
CONFIG_RISCV_SBI=y
CONFIG_RISCV_SBI_V01=y
CONFIG_HVC_RISCV_SBI=y
CONFIG_SERIAL_EARLYCON=y
```
With this, Linux uses the SBI console ([Chapter 16](16-sbi.md)) instead of a UART
driver that we don't have. The four symbols work together:

| Symbol | Role |
|---|---|
| `CONFIG_RISCV_SBI=y` | basic support for the SBI interface (our M-Mode firmware) |
| `CONFIG_RISCV_SBI_V01=y` | the **old** SBI v0.1 console calls (`console_putchar`) — exactly what our firmware offers |
| `CONFIG_HVC_RISCV_SBI=y` | the "hvc0" terminal driver that outputs over the SBI |
| `CONFIG_SERIAL_EARLYCON=y` | allows `earlycon=…`, i.e. output **before** the real driver runs |

The config alone is not enough — the **boot args** must also select the console.
That is why the DTS (`chosen { bootargs = … }`) contains:

```
earlycon=sbi console=hvc0
```

- `earlycon=sbi` — very early wire directly to the SBI; the very first `printk`
  appear even before drivers are initialized. Indispensable for debugging a
  silent boot.
- `console=hvc0` — the "real" console, as soon as the hvc driver is up.
- `keep_bootcon` — prevents Linux from disabling earlycon as soon as `console=`
  takes over (otherwise you lose output in the transition).

⚠️ Without `CONFIG_RISCV_SBI_V01` the v0.1 console call drops out — but our firmware
speaks exactly this old variant. Then the kernel stays **silent**, even though it
runs.

## 19.5 The Diet: Everything Unnecessary Out

`rv32_defconfig` is **not** minimal – it pulls in graphics (DRM/nouveau!),
networking, USB, and hundreds of drivers (far too big, long build). The
fragment disables the fat:
```
# CONFIG_NET is not set
# CONFIG_DRM is not set
# CONFIG_USB_SUPPORT is not set
# CONFIG_MMC is not set
# CONFIG_BLOCK is not set
# CONFIG_MODULES is not set
# ... und mehr ...
CONFIG_SLUB_TINY=y            # kleiner Speicher-Allokator
CONFIG_CC_OPTIMIZE_FOR_SIZE=y # auf Größe optimieren
```
Plus the `/init` as an embedded **initramfs**:
```
CONFIG_BLK_DEV_INITRD=y
CONFIG_INITRAMFS_SOURCE="...initramfs.list"   # enthält /init + /dev/console
```

## 19.6 Building and Checking

```bash
make -j$(nproc) Image
```
`-j$(nproc)` uses all CPU cores; the first run builds everything anew (minutes), after that
Kbuild builds **incrementally** only what changed. In the end stands:

```text
  OBJCOPY arch/riscv/boot/Image
  Kernel: arch/riscv/boot/Image is ready
```

Then the two decisive checks:
```bash
ls -l arch/riscv/boot/Image
# Ziel: ~5 MB (5 394 516 B).  21 MB = STRICT_KERNEL_RWX noch an!
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"
# muss 0 sein – sonst sind Compressed-Befehle drin (Fix 1/2 prüfen)
```
Only when the image is ~5 MB **and** contains zero compressed instructions is the
kernel usable for our processor.

**Why does the objdump test work?** `objdump -d` disassembles `vmlinux`. All
compressed RVC instructions begin in the GNU assembler mnemonic with `c.` (e.g. `c.addi`,
`c.lw`, `c.jr`). The pattern `\sc\.[a-z]` (whitespace, then `c.`, then a lowercase letter)
counts exactly these lines. `-c` makes `grep` output only the hit count. If a
`0` stands there, the entire kernel contains **not a single** 16-bit instruction — so our core
without the C extension can execute it for sure. Any number > 0 means: at the first
of these instructions the hardware triggers "illegal instruction", usually even before the first
output.

> 💡 You deliberately check **`vmlinux`** (the ELF with symbols), not `Image` — only in the
> ELF does the disassembler cleanly separate code from data. An `objdump` over the raw
> `Image` would wrongly interpret data bytes as instructions and report false hits.

## 19.7 Building the Device Tree

The kernel brings its own device tree compiler:
```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o eigenkern.dtb eigenkern.dts
```
Out comes a **797-byte** DTB, which the boot chain ([Chapter 17](17-boot-chain.md))
loads into SDRAM. The `-I`/`-O` flags select the input and output format (`dts` = text,
`dtb` = binary). Briefly check that a valid DTB really came out (magic number
`d00dfeed`, big-endian):

```bash
ls -l eigenkern.dtb              # ~797 Bytes
od -An -tx1 -N4 eigenkern.dtb    # -> d0 0d fe ed
```

The most important fields of `eigenkern.dts` and what they tell the kernel:

| DTS field | Value | Meaning |
|---|---|---|
| `memory@80000000` `reg` | `<0x80000000 0x00800000>` | 8 MB SDRAM from `0x80000000` |
| `riscv,isa` | `"rv32ima"` | **without C** — exactly our extensions |
| `mmu-type` | `"riscv,sv32"` | Sv32 paging (32-bit, 2-level) |
| `timebase-frequency` | `27000000` | mtime clock = 27 MHz (for time arithmetic/delays) |
| `chosen`/`bootargs` | `console=hvc0 earlycon=sbi rdinit=/init keep_bootcon loglevel=8` | console over SBI, `/init` as PID 1, maximally talkative |

> ⚠️ **Hardware and DTB must match.** If the DTB contains, e.g., `rv32imac`
> (with C) or a wrong `timebase-frequency`, the kernel behaves wrongly,
> even though the image is built correctly. The device tree is the *truth* about the
> hardware — it must match what the SoC can really do (see the fixes above).

## 19.8 The Toolchain Trap: vDSO

⚠️ **Trap (real).** A first attempt built the kernel with the bare-metal
toolchain `riscv-none-elf-gcc`. It broke off with
`error: '__vdso_rt_sigreturn_offset' undeclared`. Reason: the **vDSO** (a small
shared library that the kernel maps into every process) cannot be built with
the bare-metal toolchain – it needs real "shared library"
support. The Linux-targeted `riscv64-linux-gnu-gcc` can do it. Therefore: kernel
with the Linux toolchain, `/init` with the bare-metal toolchain.

## 19.9 The Complete Build Procedure in One Piece

All steps of this chapter in one copy-pasteable sequence — this is exactly what the
project script `linux/build-kernel.sh` encapsulates:

```bash
# (0) in den Projekt-Ordner, Toolchains stehen bereit
cd linux-baukasten/04-eigener-mmu-kern/linux

# (1) /init bauen (bare-metal-Toolchain, ohne libc)
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -fno-pic -o init init.c
riscv-none-elf-strip init

# (2) Kernel holen
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz
cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-

# (3) konfigurieren: Basis + Fragment + Fixes auflösen
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig

# (3b) kontrollieren, dass die vier Fixes wirklich sitzen
grep -E "RISCV_ISA_C|CONFIG_EFI |HVC_RISCV_SBI|STRICT_KERNEL_RWX" .config

# (4) bauen
make -j$(nproc) Image

# (5) prüfen: Größe UND keine Compressed-Befehle
ls -l arch/riscv/boot/Image                               # ~5,14 MB
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # 0

# (6) Device-Tree
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
```

If at (5) **~5.14 MB** and **`0`** come out, the kernel is finished and fits
our processor. Any deviation points precisely back to one of the four fixes.

## 19.10 Size and Alignment Arithmetic

Why "fits / doesn't fit" is not gut feeling but a calculation:

| Size | Value | Hex |
|---|---|---|
| SDRAM total | 8 MiB = 8 388 608 B | `0x00800000` |
| Image (finished) | 5 394 516 B ≈ 5.14 MiB (5268 KiB) | — |
| kernel load address | 2 147 483 648 | `0x80000000` |
| DTB load address | — | `0x807F0000` |
| free RAM after the image | ≈ 2.9 MiB | — |

The DTB sits deliberately **at the very top**: `0x807F0000 − 0x80000000 = 0x7F0000` = 8 128 KiB,
i.e. 64 KiB below the SDRAM end. This way it never collides with the growing kernel at the
lower end.

**Why load 4 MB-aligned?** The early MMU setup (`setup_vm` in
`arch/riscv/mm/init.c`) maps the kernel via a **PMD entry** (a "megapage").
A PMD covers exactly 4 MiB in Sv32 and requires that the physical start address
be a multiple of 4 MiB. `0x80000000` is divisible by `0x400000` — it fits.
If you load it crooked (e.g. `0x80001000`), internally a `BUG_ON`/`PMD_ALIGN` hits and
the kernel dies **before** the first output. That is why the SDRAM start works out so
favorably as a load address: it is naturally 4 MB-aligned.

**Why does STRICT_KERNEL_RWX blow the budget?** See Fix 3: four sections, each
pushed to the next 4 MiB boundary → `≈ 5 × 4 MiB = 20–21 MB` raw image. `21 MB`
in `8 MB` is impossible — that is why Fix 3 is not a beauty but a
survival switch.

## 19.11 Troubleshooting Table

| Symptom | Probable cause | Remedy |
|---|---|---|
| build aborts with `__vdso_rt_sigreturn_offset undeclared` | kernel built with bare-metal `riscv-none-elf-gcc` | set `CROSS_COMPILE=riscv64-linux-gnu-` (19.8) |
| `Image` is ~21 MB instead of ~5 MB | `STRICT_KERNEL_RWX` still on (Fix 3 missing) | fragment + `make olddefconfig`, rebuild |
| objdump counter > 0 (compressed inside) | `RISCV_ISA_C=y`, usually because `EFI=y` | Fix 1 **and** Fix 2, then `olddefconfig` + rebuild Image |
| `RISCV_ISA_C` flips back to `y` after `olddefconfig` | `select` from EFU/EFI trumps the `is not set` line | set `# CONFIG_EFI is not set` (Fix 2) |
| very long DRM/net/USB compiles | fragment not merged, `.config` = bare defconfig | repeat 19.3 |
| kernel "panics: no init found" | initramfs path/permissions wrong | set `/init` to 755, check path in `initramfs.list` |
| DTB magic ≠ `d00dfeed` | wrong `-O` option or file not a DTB | rebuild `dtc` with `-O dtb` (19.7) |
| kernel runs but stays silent | `CONFIG_RISCV_SBI_V01` missing or wrong boot args | `RISCV_SBI_V01=y`, `earlycon=sbi console=hvc0` (Fix 4) |

## 19.12 Summary

- **`/init`**: tiny static program (~850 B) with raw syscalls, **without
  libc**; must never end.
- **Kernel**: Linux 6.6.52, base `rv32_defconfig` + fragment, with the
  **Linux toolchain** (`riscv64-linux-gnu-gcc`, because of the vDSO).
- **Four critical fixes**: (1) `RISCV_ISA_C` off, (2) **EFI off** (otherwise C comes
  back!), (3) **`STRICT_KERNEL_RWX` off** (otherwise 21 MB padding), (4) **SBI
  console**.
- **Diet** removes graphics/net/USB/… → Image **5.1 MB**, 0 compressed instructions.
- **DTB** built with the kernel's own `dtc`.

The kernel is built. In the next chapter we see *how* it boots inside – and
where exactly our "last mile" lies.

---

*Continue with [Chapter 20 – The Linux Boot Process from Inside](20-linux-boot-intern.md).*
