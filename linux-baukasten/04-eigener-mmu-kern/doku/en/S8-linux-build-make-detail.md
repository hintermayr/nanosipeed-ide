# S8 – The Linux Build in Extreme Detail: from Source to Image

Chapter 19 and S5 show *that* you build the kernel. This chapter shows *how* the
build works at its innermost level – every step, every tool, every file, every make
rule. It is deliberately written as a **hands-on reference**: anyone who follows
along line by line ends up reproducibly building a bootable RISC-V Linux image and
understands why every switch is set the way it is.

> **Target picture:** From millions of lines of C source, a single file `Image` (a
> few MB) is to emerge, which our SBI firmware loads into SDRAM and jumps to. In
> addition come a **device tree blob** (`.dtb`) and a tiny **init program**.

## S8.1 The big map

```mermaid
flowchart TB
    subgraph Input
        SRC["Kernel source<br/>(linux-src/)"]
        CFG[".config<br/>(configuration)"]
        DTS["eigenkern.dts<br/>(device tree)"]
        INIT["init.c<br/>(static /init)"]
    end
    SRC --> MK["make ARCH=riscv<br/>CROSS_COMPILE=riscv64-linux-gnu-"]
    CFG --> MK
    MK --> VM["vmlinux<br/>(ELF, unstripped)"]
    VM --> IMG["Image<br/>(raw binary, unpacked)"]
    DTS --> DTC["dtc"] --> DTB["eigenkern.dtb"]
    INIT --> GCC2["riscv-none-elf-gcc<br/>(bare-metal)"] --> INITBIN["init (static)"]
    IMG --> LOAD["SBI loads to 0x80000000"]
    DTB --> LOAD
    INITBIN --> LOAD
```

Three separate build products, three different toolchains – that is the most common
knot in understanding. We untie it in S8.3.

## S8.2 What "building" actually means

A C program always goes through the same phases. With the kernel, millions of times
over:

```mermaid
flowchart LR
    C[".c"] -->|preprocessor| I[".i"]
    I -->|compiler| S[".s (assembler)"]
    S -->|assembler| O[".o (object)"]
    O -->|linker| ELF["vmlinux (ELF)"]
    H[".h / Kconfig"] -. "included" .-> C
```

- The **preprocessor** resolves `#include`/`#define`/`#ifdef CONFIG_*`. This is
  where `.config` takes effect: every option `CONFIG_FOO=y` becomes
  `#define CONFIG_FOO 1` and switches entire code blocks on or off via `#ifdef`.
- The **compiler** generates RISC-V machine code (because of `CROSS_COMPILE`).
- The **assembler** makes object files (`.o`).
- The **linker** joins all the `.o` files into `vmlinux` according to the **linker
  script** and puts each function at its address.

## S8.3 The three toolchains – and why

| Product | Tool | Why exactly this |
|---|---|---|
| Linux kernel | `riscv64-linux-gnu-gcc` (glibc target) | The kernel build produces, among other things, the **vDSO**, which requires a `linux` target in the compiler. A bare-metal `none` compiler fails here. |
| SBI firmware, `init` | `riscv-none-elf-gcc` (bare-metal) | No operating system underneath, `-nostdlib`, own startup code. |
| Device tree | `dtc` (device tree compiler) | Translates `.dts` (text) → `.dtb` (binary), purely declarative, no compiler. |

> ⚠️ **Pitfall we actually hit:** If you build the kernel with the bare-metal `none`
> compiler, the vDSO step aborts. Solution: keep **two** toolchains installed and
> pick the right one deliberately via `CROSS_COMPILE`.

That we use a **64-bit-named** cross compiler (`riscv64-linux-gnu-`) for our
**32-bit** kernel as well is correct: the bit width is determined not by the name
but by the flags `-march=rv32ima_zicsr -mabi=ilp32`, which follow from `ARCH=riscv`
+ the `.config` (32-bit selected).

### How `CROSS_COMPILE` works technically

`CROSS_COMPILE` is **just a prefix** that Kbuild glues in front of every tool name:

| Kbuild variable | Result with `CROSS_COMPILE=riscv64-linux-gnu-` |
|---|---|
| `$(CC)` | `riscv64-linux-gnu-gcc` |
| `$(LD)` | `riscv64-linux-gnu-ld` |
| `$(OBJCOPY)` | `riscv64-linux-gnu-objcopy` |
| `$(AR)`, `$(NM)`, `$(STRIP)` … | `riscv64-linux-gnu-ar`, `-nm`, `-strip` … |

This whole tool family must be in the `PATH` (the apt package
`gcc-riscv64-linux-gnu` brings them all). Crucially: a GCC named `riscv64` is a
**multilib** compiler — it can produce both rv64 and rv32. Which of the two is
decided only by the `-march`/`-mabi` flags that `arch/riscv/Makefile` derives from
`ARCH=riscv` and the 32-bit `.config`:

```text
CONFIG_ARCH_RV32I=y   ->  -march=rv32ima_zicsr_zifencei   -mabi=ilp32
CONFIG_ARCH_RV64I=y   ->  -march=rv64ima…                 -mabi=lp64
```

The name `riscv64` is thus purely a historical artifact of the package triple — a
`riscv32-…-gcc` doesn't exist in most distributions at all, and you don't **need**
one either.

## S8.4 The `.config` – the heart of the build

The kernel has tens of thousands of switches (Kconfig). The whole set lives in
`.config`. You don't create it by hand but from a **defconfig** plus targeted
changes.

### Ways to configure

```mermaid
flowchart TB
    DEF["make rv32_defconfig<br/>(sensible baseline)"] --> CFG[".config"]
    FRAG["kernel-fragment.config<br/>(our 4 changes)"] -->|merge_config.sh| CFG
    MENU["make menuconfig<br/>(interactive, for exploring)"] -.-> CFG
    CFG --> SYNC["make olddefconfig<br/>(fill in open questions)"]
```

- **`make <board>_defconfig`** sets a proven baseline configuration.
- **`menuconfig`** opens a text menu (arrow keys, `/` searches for an option) –
  invaluable for understanding, but bad for reproducible builds (if you click
  something away, nobody knows later). That is why we use a **fragment**.
- **Fragment + `merge_config.sh`** writes only our deliberate deviations over the
  defconfig – version-controllable and traceable.

### `merge_config.sh` in detail

The script lives in the tree at `scripts/kconfig/merge_config.sh`. Invocation:

```bash
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
```

| Part | Meaning |
|---|---|
| `-m` | "merge only" — merge only, **don't** immediately follow up with `alldefconfig`/`olddefconfig` |
| `.config` | the **base** (our freshly set `rv32_defconfig`) |
| `../kernel-fragment.config` | the **fragment**, whose lines override the base |

Process: for each symbol in the fragment, the script replaces the corresponding line
in the base (or appends it). Afterwards the `.config` is still **inconsistent** — a
newly set `=n` can, for example, violate a `depends on` elsewhere. Only the
subsequent

```bash
make olddefconfig
```

resolves all `select`/`depends on`/`default` and fills open questions with the
defaults. **Exactly here** the EFI effect strikes: as long as `EFI=y` is set,
`olddefconfig` selects `RISCV_ISA_C` back to `y`. That is why
`# CONFIG_EFI is not set` absolutely must go into the fragment.

> 💡 `merge_config.sh` sometimes reports "not found" for a symbol. That is **not**
> an error, but a hint that this kernel version names the symbol differently or
> doesn't know it. Afterwards you have to check with `grep` on the finished
> `.config` anyway (see the check in S5/L1).

### Our four deliberate deviations

```
# kernel-fragment.config
CONFIG_RISCV_ISA_C=n       # no compressed -> our core does not have the C extension
CONFIG_EFI=n               # EFI pulls RISCV_ISA_C back in -> off
CONFIG_STRICT_KERNEL_RWX=n # otherwise 4 MB section alignment -> 21 MB image
# earlycon via SBI/HVC -> console without its own UART driver
```

Each of these lines is a lesson from a concrete failure (see the error catalog in
Appendix C). The causal chains:

```mermaid
flowchart LR
    A["RISCV_ISA_C=y"] -->|"core has no C"| X1["Illegal instruction at boot"]
    B["EFI=y"] -->|"select RISCV_ISA_C"| A
    C["STRICT_RWX=y"] -->|"4 MB alignment"| X2["Image 21 MB > SDRAM budget"]
```

## S8.5 Important make targets at a glance

`make` in the kernel is not an ordinary makefile but the **Kbuild** system. The
targets you really need:

| Target | Effect |
|---|---|
| `make rv32_defconfig` | set the baseline configuration |
| `make olddefconfig` | make `.config` consistent after changes |
| `make menuconfig` | interactive configuration menu |
| `make -jN` | build the kernel with N parallel jobs |
| `make Image` | build only the raw kernel binary |
| `make dtbs` | compile device trees |
| `make modules` | build loose modules (`.ko`) |
| `make clean` | delete object files (config stays) |
| `make mrproper` | delete everything, including `.config` (careful!) |
| `make V=1` | verbose output (see the real compiler lines) |

> 🔧 **Hands-on:** `make -j$(nproc)` uses all CPU cores. A RISC-V kernel builds in
> a few minutes on a modern PC; the first run is the longest (everything new),
> after that Kbuild rebuilds only what changed, **incrementally**.

## S8.5a Kbuild internals: how `.config` really becomes code

The `.config` is just text. So that compiler and makefiles understand it, Kbuild
generates two derived files from it on the first `make`:

| Generated file | Form | Read by |
|---|---|---|
| `include/config/auto.conf` | `CONFIG_FOO=y` (make syntax) | the **makefiles** (controls which `.o` files get built at all) |
| `include/generated/autoconf.h` | `#define CONFIG_FOO 1` | the **preprocessor** of every `.c` file (controls `#ifdef` blocks) |

So a switch acts on **two levels** at once:

```text
CONFIG_HVC_RISCV_SBI=y
   │
   ├─ auto.conf   ──► Makefile: obj-$(CONFIG_HVC_RISCV_SBI) += hvc_riscv_sbi.o
   │                  (the .o file is put into the build list in the first place)
   └─ autoconf.h  ──► #ifdef CONFIG_HVC_RISCV_SBI … Code … #endif  (im Quelltext)
```

That is why changing `.config` is **not** enough — afterwards you have to run
`make olddefconfig` (for consistency) and then `make`, so that
`auto.conf`/`autoconf.h` are regenerated. If only **one** symbol changes, Kbuild
rebuilds only the affected `.o` files (that is the "incremental" property).

### The three Kbuild object lists

In the makefiles, three kinds of assignment control **how** a `.o` gets into the
kernel:

| Line | Meaning |
|---|---|
| `obj-y   += foo.o` | compiled firmly **into** `vmlinux` |
| `obj-m   += bar.o` | as a loadable module `.ko` (for us **off**: `CONFIG_MODULES=n`) |
| `obj-$(CONFIG_X) += baz.o` | depending on `.config` either `y`, `m` or not at all |

Because we set `CONFIG_MODULES=n`, for us there is **only** the `obj-y` case:
everything we need is linked firmly into `vmlinux` — no loadable modules, no
`/lib/modules`, no `depmod`. That saves space and complexity on our 8 MB.

### Why `mrproper` is dangerous

```bash
make clean      # deletes .o/vmlinux/Image, keeps .config  -> harmless
make mrproper   # ADDITIONALLY deletes .config + auto.conf/autoconf.h  -> start over!
```

After `mrproper` the painstakingly assembled `.config` is **gone** — you have to
repeat `rv32_defconfig` + fragment + `olddefconfig` completely. In everyday work
`make clean` is enough; `mrproper` only if the tree really should be "virgin".

## S8.6 The build run step by step

```bash
cd linux-src
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- rv32_defconfig
./scripts/kconfig/merge_config.sh .config ../kernel-fragment.config
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- olddefconfig
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- -j$(nproc) Image dtbs
```

What happens along the way (simplified):

```mermaid
sequenceDiagram
    participant M as make
    participant K as Kbuild
    participant CC as riscv64-linux-gnu-gcc
    participant LD as Linker
    M->>K: read .config -> auto.conf, autoconf.h
    K->>CC: each .c -> .o (only CONFIG_*=y)
    CC-->>K: thousands of .o
    K->>LD: link according to vmlinux.lds
    LD-->>K: vmlinux (ELF)
    K->>K: objcopy -O binary -> arch/riscv/boot/Image
```

## S8.7 `vmlinux` vs. `Image` vs. `zImage`

An often-confused trio:

| File | What | For what |
|---|---|---|
| `vmlinux` | complete ELF with symbols/debug info | debugging (`gdb`), `nm`, `objdump` |
| `Image` | raw, **unpacked** binary (ELF wrapper removed) | load straight into memory & jump to it |
| `zImage`/`Image.gz` | compressed + self-extractor | where the bootloader is meant to decompress |

We load `Image` because our SBI firmware is simple: it copies the binary to a fixed
address and jumps into it – no decompressor needed.

### From `vmlinux` to `Image`: the `objcopy` step

The last step of the build turns the ELF into a raw binary:

```bash
riscv64-linux-gnu-objcopy -O binary -R .note -R .comment -S \
    vmlinux arch/riscv/boot/Image
```

| Flag | Effect |
|---|---|
| `-O binary` | output format **raw binary** — no ELF wrapper, no program headers |
| `-S` | omit **all** symbols and debug info |
| `-R .note -R .comment` | remove meta sections that do nothing at runtime |

In doing so, `objcopy` writes out the **entire address range** from the first to the
last load section — gaps in between are materialized as **zero bytes**. This is
exactly the lever behind the 21 MB trap: if `STRICT_KERNEL_RWX` aligns the sections
to 4 MiB boundaries, huge holes sit between them, which become real zero bytes in
the `Image` (in `vmlinux` they cost nothing, because ELF notes gaps only as an
address). That is why the `vmlinux` is small and the wrongly configured `Image` is
huge.

**Comparison of the three files in numbers (our build):**

| File | typical size | contains symbols? | directly bootable? |
|---|---|---|---|
| `vmlinux` | tens of MB (with debug info) | yes | no (ELF) |
| `Image` | **5,394,516 B (~5.14 MB)** | no | yes, at the 4 MB boundary |
| `Image.gz`/`zImage` | smaller, but self-extractor | no | only with a decompressor |

> ⚠️ **Pitfall:** The image must be loaded **4 MB-aligned** (`setup_vm`
> `BUG_ON`). We load to `0x80000000` (start of SDRAM, fits). If you load it
> crooked, the kernel dies before the first output.

## S8.8 The device tree: describe hardware, don't program it

The kernel doesn't know our home-built hardware. Instead of compiling it in
permanently, we **describe** it declaratively in the device tree. Excerpt from
`eigenkern.dts`:

```dts
/dts-v1/;
/ {
    #address-cells = <1>; #size-cells = <1>;
    compatible = "nanosipeed,eigenkern";
    chosen { bootargs = "earlycon=sbi console=hvc0"; };
    cpus {
        cpu@0 {
            device_type = "cpu";
            riscv,isa = "rv32ima";          /* exactly our extensions */
            mmu-type = "riscv,sv32";
            interrupt-controller { };
        };
    };
    memory@80000000 { device_type="memory"; reg=<0x80000000 0x800000>; }; /* 8 MB */
    soc {
        clint@2010000  { compatible="riscv,clint0";  reg=<0x2010000 0x10000>; };
        plic@c000000   { compatible="riscv,plic0";   reg=<0xc000000 0x400000>; };
    };
};
```

Compile it:

```bash
dtc -I dts -O dtb -o eigenkern.dtb eigenkern.dts
# or inside the kernel tree: make dtbs
```

At boot the kernel reads the `.dtb` (it gets the address from the SBI firmware in
register `a1`) and configures itself accordingly: how much RAM, which CPU
extensions, where CLINT/PLIC are, which console. **If the hardware changes, only
the device tree changes – not the kernel.** That is the central idea.

## S8.9 The root file system: `/init` without libc

After the kernel starts, Linux needs a first user program: `/init` (PID 1). A full
userland (BusyBox + glibc) blows our 8 MB. Solution: a **static, libc-free**
mini-`init` that issues syscalls directly.

```c
/* init.c (excerpt) – writes via raw syscall and then stops */
static long sys_write(int fd, const void *b, long n){
    register long a0 asm("a0")=fd, a1 asm("a1")=(long)b, a2 asm("a2")=n;
    register long sn asm("a7")=64 /* __NR_write */;
    asm volatile("ecall":"+r"(a0):"r"(a1),"r"(a2),"r"(sn):"memory");
    return a0;
}
void _start(void){ sys_write(1,"Hallo aus /init!\n",17); for(;;); }
```

> 💡 **Background:** Buildroot offers only glibc for RV32 (too big). Hence the
> hand-written approach. The `init` is built statically with the **bare-metal**
> compiler and provided as an initramfs or on the SD card.

Pack it into the initramfs:

```bash
riscv-none-elf-gcc -nostdlib -static -o init init.c
echo init | cpio -o -H newc > initramfs.cpio     # (schematic)
```

## S8.10 Bringing it all together – the boot timetable

```mermaid
sequenceDiagram
    participant F as SBI firmware (M-mode)
    participant K as Linux kernel (S-mode)
    participant I as /init (U-mode)
    F->>F: load Image to 0x80000000, dtb to 0x807F0000
    F->>K: a0=hartid, a1=dtb address, switch to S, jump
    K->>K: parse device tree, set up MMU (Sv32)
    K->>K: console earlycon=sbi, init drivers
    K->>I: start /init from initramfs (PID 1)
    I->>F: write() syscall -> SBI console -> UART -> PC
```

## S8.11 Troubleshooting matrix

| Symptom | likely cause | Remedy |
|---|---|---|
| vDSO error while building | bare-metal compiler used | use `riscv64-linux-gnu-` |
| `Image` is ~21 MB | `STRICT_KERNEL_RWX=y` | set to `n` in the fragment |
| "Illegal instruction" very early | `RISCV_ISA_C=y`, core without C | `RISCV_ISA_C=n`, `EFI=n` |
| Kernel silent right after the jump | Image not 4 MB-aligned | load to `0x80000000` |
| no console output | wrong `console=`/`earlycon=` | `earlycon=sbi console=hvc0` |
| Panic "no init found" | initramfs missing/`/init` not executable | check path/permissions |
| `make` rebuilds everything every time | `.config` or clock/timestamps | not `mrproper`; build incrementally |
| `RISCV_ISA_C` flips to `y` after `olddefconfig` | `EFI=y` selects it back | put `# CONFIG_EFI is not set` in the fragment |
| Fragment "has no effect" | forgot `make olddefconfig` after the merge | run `olddefconfig`, then rebuild |
| `riscv64-linux-gnu-ld`/`-objcopy` not found | only `gcc` installed, not the binutils family | the whole package `gcc-riscv64-linux-gnu` |
| `.config` vanished after a rebuild | accidentally ran `make mrproper` | defconfig + fragment + `olddefconfig` again |

## S8.12 Staying reproducible and maintainable

- **Fragment instead of menuconfig clicking:** Every deviation is a line in
  `kernel-fragment.config` and thus documented.
- **One build script** (`build-kernel.sh`) encapsulates the exact command sequence –
  so everyone builds the same thing.
- **Pin versions:** Note the kernel tag and compiler version; "it built last year"
  is not a specification.
- **First `Image`, then comfort:** First a minimal bootable image, then add
  drivers/modules step by step (see S7) – not the other way round.

## S8.13 Summary

- The build produces **three** things with **three** toolchains: kernel (`Image`,
  glibc cross compiler), device tree (`.dtb`, `dtc`), init (bare-metal).
- The **`.config`** controls via Kconfig which code gets compiled at all; we keep
  deviations in a **fragment**.
- **Kbuild mechanics:** `.config` → `auto.conf` (controls the makefiles) +
  `autoconf.h` (controls the `#ifdef`s in the source); `merge_config.sh -m` lays the
  fragment on top, only `olddefconfig` resolves `select`/`depends on` (that is where
  C would otherwise come back via EFI). `CROSS_COMPILE` is just a prefix in front of
  the whole `riscv64` tool family.
- **`vmlinux`** is for debugging, **`Image`** for loading; 4 MB alignment is
  mandatory.
- The **device tree** describes our hardware declaratively – if the hardware changes,
  only the tree changes.
- A tiny **static `/init`** gets around the too-large glibc.

With that, the Linux build is completely covered from the outside (S5) and from the
inside (this chapter). Anyone who has read both can not only build the kernel but
justify every step and narrow down errors precisely.
