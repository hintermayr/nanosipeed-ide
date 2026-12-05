# UE2 – Exercises, Tasks and Solutions (Volume 2)

This exercise chapter accompanies **Volume 2 – "I Build an Operating System (Linux) for
My FPGA Processor"**. It is meant for *self-testing*: first read only the
**Exercise** block, work on it yourself (calculate, write code, draw the memory map)
and only then open the **Solution** block. Every solution shows the
**line of reasoning or calculation**, not merely the result.

The exercises are grouped by topic and, within each group, sorted from
**easy → medium → challenging**. The 💡 hints point to the chapter in which the material is
covered in detail. At least three exercises require
**real code** (kernel module, MMIO function in C, linker script, context switch);
there the model solution is a complete, compilable excerpt.

> **How to work.** Keep paper next to the keyboard. For code exercises, type it yourself
> first, then compare – the model solution is *one* correct form, not the
> only one. Error messages are part of learning: if your linker says "region `ram`
> overflowed", you have just understood exercise 1.

---

## Group A – Bare Metal: Linker Script and Startup

💡 Material: [15 – Bare Metal](15-bare-metal.md), [S12 – Bare-Metal Workflow](S12-bare-metal-workflow.md),
[CP1 – Low-Level C](CP1-c-hardwarenah-grundlagen.md).

### A.1 – Assigning the four sections *(easy)*

**Exercise.** Assign each of the following C lines to the section in which its content
ends up in the ELF: `.text`, `.rodata`, `.data`, `.bss`. Justify briefly.

```c
int zaehler = 0;                 // (a)
int schwelle = 42;               // (b)
const char *name = "FPGA";       // (c)
void blink(void) { /* ... */ }   // (d)
static char puffer[4096];        // (e)
```

**Solution.**

| Line | Section | Reason |
|------|---------|--------|
| (a) `zaehler = 0` | `.bss` | Global variable initialized with **zero** → needs no space in the image, only a size entry. |
| (b) `schwelle = 42` | `.data` | Global variable with a **non-zero** value → the value `42` must be stored in the image. |
| (c) `"FPGA"` | `.rodata` | The string content is constant → read-only data. The *pointer* `name` itself lives (initialized) in `.data`. |
| (d) `blink` | `.text` | Executable machine code. |
| (e) `puffer[4096]` | `.bss` | Uninitialized → 4 KiB only as a reservation, not as zero bytes in the image. |

**Key point:** `.bss` costs **no** space in the `.bin` file, only in RAM at
runtime. That is exactly why `start.S` has to zero `.bss` itself – there is nothing
stored in the image that could be loaded.

### A.2 – Calculating image size against RAM size *(medium)*

**Exercise.** A program has `.text` = 18 KiB, `.rodata` = 2 KiB, `.data` = 1 KiB,
`.bss` = 100 KiB, and you want 64 KiB of stack. The bare-metal RAM (here: a block
in SDRAM) is 256 KiB.

1. How large is the `.bin` file that gets loaded?
2. How much RAM does the program occupy at runtime?
3. Does it fit? How much headroom remains?

**Solution.**

*(1) Image size* = everything that actually has bytes in the image. `.bss` and stack
are merely reservations and are **not** in the image:

```
.text + .rodata + .data = 18 + 2 + 1 = 21 KiB  → the .bin is 21 KiB
```

*(2) RAM at runtime* = image parts in RAM **plus** `.bss` **plus** stack:

```
21 KiB (text/rodata/data) + 100 KiB (.bss) + 64 KiB (stack) = 185 KiB
```

*(3)* `256 − 185 = 71 KiB` free. It fits. The 71 KiB are the buffer for heap,
deeper recursion and the like – if the stack grows larger than expected, it grows downwards into
this reserve (or into `.bss` if the layout is wrong → exactly the error
from A.3).

### A.3 – Writing a linker script and `start.S` *(challenging)*

**Exercise.** Write (a) a minimal linker script for a core with RAM starting at
`0x8000_0000`, length 256 KiB, and (b) the matching `start.S`, which sets the stack to the
**top** end of the RAM, zeroes `.bss` and jumps to `main`. The script
must provide the symbols that `start.S` needs for this.

**Solution.**

*(a) `link.ld`* – we define a memory region, place the sections in
order and export the boundaries as symbols:

```
/* link.ld */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    ram (rwxa) : ORIGIN = 0x80000000, LENGTH = 256K
}

SECTIONS
{
    .text : {
        *(.text.init)      /* _start first, so that it sits at 0x80000000 */
        *(.text .text.*)
    } > ram

    .rodata : { *(.rodata .rodata.*) } > ram

    .data : {
        *(.data .data.*)
    } > ram

    .bss : {
        __bss_start = .;   /* symbol: start of .bss */
        *(.bss .bss.*)
        *(COMMON)
        __bss_end = .;     /* symbol: end of .bss  */
    } > ram

    /* stack top = upper end of RAM (ORIGIN + LENGTH) */
    __stack_top = ORIGIN(ram) + LENGTH(ram);
}
```

*(b) `start.S`* – the `.text.init` section ensures (via the script) that `_start`
sits at the very front. Order: set stack → zero `.bss` → call `main` →
infinite loop in case `main` ever returns:

```asm
# start.S
    .section .text.init
    .globl _start
_start:
    # 1) stack pointer to the upper RAM end (address supplied by the linker)
    la      sp, __stack_top

    # 2) zero .bss:  for (p = __bss_start; p < __bss_end; p++) *p = 0;
    la      t0, __bss_start
    la      t1, __bss_end
1:  bgeu    t0, t1, 2f          # done when t0 >= t1
    sw      zero, 0(t0)         # *(uint32_t*)t0 = 0
    addi    t0, t0, 4
    j       1b
2:
    # 3) jump into C
    call    main

    # 4) main must not return – if it does, park
3:  wfi
    j       3b
```

**Reasoning for the three steps.** Before step 1, `sp` is undefined – any
function call that puts something on the stack would write to some random place. Step 2
is necessary because C programs rely on zero-initialized globals being
*really* zero; but the image contains no zero bytes (see A.1). Step 4
catches the case that `main` executes a `return`: without an operating system there is
no "process exit", so we halt the CPU in `wfi`.

💡 Why `-nostdlib -ffreestanding`? See the solution to A.4.

### A.4 – Why `-nostdlib` and `-ffreestanding`? *(medium)*

**Exercise.** Explain what happens (or goes wrong) if you **leave out** each of these two
flags, and assemble the compile line for `start.S` + `main.c` into `kern.bin`.

**Solution.**

`-ffreestanding` tells the compiler: there is **no hosted environment**. It may then
no longer assume, for example, that `main` is called as usual by the C runtime, and it also no longer
replaces a `for` loop that looks like `memcpy` with
a `call memcpy` – because `memcpy` wouldn't exist at all.

`-nostdlib` tells the **linker**: do **not** add the `crt0`/`libc`/`libgcc` startup.
Without the flag the linker pulls in its own `_start`, which expects an
operating-system environment (argc/argv, `exit`, …) – on bare metal this crashes
immediately or collides with our own `_start` (symbol defined twice).

Compile line:

```bash
riscv32-unknown-elf-gcc \
    -march=rv32ima -mabi=ilp32 \
    -ffreestanding -nostdlib -O2 -g \
    -T link.ld \
    start.S main.c \
    -o kern.elf

riscv32-unknown-elf-objcopy -O binary kern.elf kern.bin
```

`objcopy` throws away the ELF metadata and leaves the **raw section bytes** –
exactly the 21 KiB from A.2 that the firmware loads into SDRAM.

---

## Group B – SBI: the M-Mode Runtime

💡 Material: [16 – SBI](16-sbi.md), [K2 – Code SBI](K2-code-sbi.md),
[V4 – SBI Call in Detail](V4-sbi-aufruf-detail.md).

### B.1 – What does SBI provide? *(easy)*

**Exercise.** Name three services that SBI provides to the S-mode kernel, and
say in one sentence for each why the kernel doesn't simply do it itself via MMIO.

**Solution.**

| Service | What | Why not directly |
|---------|------|------------------|
| Console (`putchar`) | Output a character to the UART | The UART base address and its protocol are board-specific; the kernel stays portable if the M-mode runtime encapsulates this. |
| Timer (`set_timer`) | Program the next timer interrupt | The CLINT's `mtimecmp` register is **accessible only in M-mode**; the S-mode kernel *cannot* write it at all. |
| IPI / start hart | Wake another core | Concerns M-mode state (`mip.MSIP`) that S-mode may not set directly. |

The common thread: SBI is the **firmware layer beneath the kernel**, just like BIOS/UEFI
on a PC. It does exactly those things that require the highest privilege level.

### B.2 – Setting up an `ecall` by hand *(medium)*

**Exercise.** The kernel wants to output the character `'A'` (0x41) via the SBI console.
The call is `sbi_console_putchar` with **EID = 0x01**, **FID = 0x00**, character in
`a0`. Write the assembly sequence and explain which registers hold EID and FID
and what `ecall` triggers.

**Solution.**

Convention: **`a7` = EID** (extension ID), **`a6` = FID** (function ID), arguments
starting at **`a0`**. `ecall` raises an **environment-call exception**; since the kernel runs in
S-mode, execution lands in the **M-mode** trap handler of the SBI firmware
(`mcause` = "ecall from S-mode").

```asm
    li      a0, 0x41        # argument: the character 'A'
    li      a6, 0x00        # FID  = 0  (console_putchar)
    li      a7, 0x01        # EID  = 1  (legacy console)
    ecall                   # -> jump into the M-mode runtime
    # return: a0 = error code (0 = ok), a1 = return value
```

Step by step: the CPU switches to M-mode, saves the PC in `mepc`, and jumps
to `mtvec`. The firmware reads `a7`/`a6`, recognizes "console, putchar", fetches the
character from `a0`, writes it into the UART transmit register (MMIO), and returns with
`mret` – the CPU continues at `mepc + 4` in S-mode.

### B.3 – Why an M-mode runtime instead of direct MMIO in S-mode? *(challenging)*

**Exercise.** A student asks: "My kernel runs privileged anyway – why not
drive the UART and the timer directly in S-mode and skip the SBI fuss?" Give
three technically sound reasons.

**Solution.**

1. **Hardware access rights.** `mtime`/`mtimecmp` and the interrupt delegation
   (`mideleg`, `medeleg`) live in **M-mode CSRs**. S-mode cannot write `mtimecmp`
   – without an M-mode runtime there would be no periodic timer tick at all,
   and hence no scheduler. This is not a convenience but an architectural boundary.

2. **Portability / ABI.** SBI is a **stable binary interface**. The same
   Linux kernel boots on our FPGA SoC *and* on QEMU *and* on real silicon,
   as long as an SBI firmware (OpenSBI, or our mini runtime) in each case
   encapsulates the board-specific addresses. Direct MMIO access would nail the kernel
   to *our* addresses.

3. **Separation of faults and privileges.** Fault traps, soft reset, and starting
   further harts (SMP) require M-mode. The runtime is a small, auditable
   layer; a bug in the large kernel doesn't immediately drag the lowest level down with it.

Analogy: for RISC-V Linux, SBI is what BIOS/UEFI + ACPI is on x86 – the
thin layer that answers "where is the console, how do I keep time" so that
the kernel can stay generic.

---

## Group C – Boot Chain and Device Tree

💡 Material: [17 – Boot Chain](17-boot-chain.md), [V8 – Boot Process in Detail](V8-boot-vorgang-detail.md).

### C.1 – Order of the boot steps *(easy)*

**Exercise.** Put these events in the correct order and say in
which privilege mode the kernel runs **after** the jump:
(A) jump to the kernel entry, (B) firmware/SBI initializes UART and timer,
(C) copy kernel image and DTB into SDRAM, (D) CPU starts in M-mode in ROM/BRAM.

**Solution.**

Order: **D → B → C → A**.

```
D  CPU starts in M-mode, PC points into the boot ROM/BRAM
B  SBI firmware sets up console, timer, trap delegation
C  Firmware places kernel image and DTB at fixed SDRAM addresses
A  Firmware sets a0=hartid, a1=DTB address and jumps (mret) to S-mode
```

After the jump the kernel runs in **S-mode** (supervisor). The firmware has dropped from M- to S-mode
via `mret` and in the process placed the two
hand-over arguments in `a0`/`a1` – that is the RISC-V boot convention.

### C.2 – Placing kernel + DTB in SDRAM *(medium)*

**Exercise.** SDRAM begins at `0x8000_0000`. The firmware loads the kernel to
`0x8020_0000` and wants to place the DTB **behind** the kernel image. The kernel is
3.0 MiB. (a) At which address do you sensibly place the DTB? (b) Which two
registers does the kernel receive on the jump, and what do they contain?

**Solution.**

*(a)* The kernel occupies `0x8020_0000 … 0x8020_0000 + 0x300000 = 0x8050_0000`. The DTB
is placed behind it, **aligned** (the kernel often expects the DTB to be 8-byte or
page-aligned) and with some gap, so that the kernel doesn't run into the DTB while
decompressing/relocating. Practical choice: the next 2 MiB boundary, i.e. `0x8060_0000`:

```
0x8000_0000  start of SDRAM (possibly firmware/reserve here)
0x8020_0000  kernel image (3.0 MiB) ... up to 0x8050_0000
0x8060_0000  DTB  (2 MiB-aligned, with a buffer behind the kernel)
```

*(b)* On the jump to S-mode:

| Register | Content |
|----------|---------|
| `a0` | **hart ID** of the booting core (usually 0) |
| `a1` | **physical address of the DTB**, here `0x8060_0000` |

The kernel reads the DTB via the address in `a1` before its own MMU is up – the
DTB must therefore be located physically and be reachable, not only after paging.

### C.3 – Writing a minimal `.dts` *(challenging)*

**Exercise.** Write a minimal device-tree source (`.dts`) for our
SoC: 1 CPU with ISA `rv32ima`, 64 MiB RAM at `0x8000_0000`, an SBI console as
`chosen`, kernel command line `console=hvc0 earlycon`. Explain what the nodes
`memory`, `cpu`/`riscv,isa` and `chosen/bootargs` are for.

**Solution.**

```dts
/dts-v1/;

/ {
    #address-cells = <1>;
    #size-cells = <1>;
    compatible = "nanosipeed,rv32-soc";
    model = "FPGA RV32IMA SoC";

    chosen {
        bootargs = "console=hvc0 earlycon";
        /* hvc0 = SBI console; earlycon prints boot messages
           before the real console driver is up                 */
    };

    cpus {
        #address-cells = <1>;
        #size-cells = <0>;
        timebase-frequency = <1000000>;   /* mtime clock, e.g. 1 MHz */

        cpu@0 {
            device_type = "cpu";
            reg = <0>;
            compatible = "riscv";
            riscv,isa = "rv32ima";        /* exactly our extensions */
            mmu-type = "riscv,sv32";
            status = "okay";

            cpu_intc: interrupt-controller {
                #interrupt-cells = <1>;
                interrupt-controller;
                compatible = "riscv,cpu-intc";
            };
        };
    };

    memory@80000000 {
        device_type = "memory";
        reg = <0x80000000 0x04000000>;    /* base 0x8000_0000, length 64 MiB */
    };
};
```

**What the nodes are for:**

- **`memory`** tells the kernel *where and how much* RAM physically exists. If the wrong length
  is given here, the kernel places pages into nonexistent RAM → crash on the
  first access. `0x04000000` = 64 MiB.
- **`cpu` / `riscv,isa`** describes *which* instruction-set extensions the CPU has.
  `rv32ima` = base integer + mul/div (`m`) + atomics (`a`). **No `c`** (no
  compressed instructions) – must match the hardware and the kernel config (see D.1).
  `mmu-type = sv32` enables Linux's paging code for our format.
- **`chosen/bootargs`** is the **kernel command line**: `console=hvc0` routes the
  console to the SBI hypervisor console, `earlycon` makes output visible already in the early
  boot – indispensable when you don't know why the boot hangs silently.

Compile with `dtc`:

```bash
dtc -I dts -O dtb -o soc.dtb soc.dts
```

---

## Group D – Building the Linux Kernel and Early Boot

💡 Material: [18 – Linux Requirements](18-linux-anforderungen.md),
[19 – Building the Kernel](19-kernel-bauen.md), [20 – Linux Boot Internals](20-linux-boot-intern.md),
[S8 – Build/Make Detail](S8-linux-build-make-detail.md).

### D.1 – Critical config options *(easy)*

**Exercise.** For `rv32ima` on our SoC: which three configuration points are
critical for the kernel to load at all and "talk"? Justify each.

**Solution.**

| Option | Setting | Why |
|--------|---------|-----|
| 32-bit base | `CONFIG_ARCH_RV32I=y` | Our CPU is RV32, not RV64. An RV64 kernel has the wrong word width and the wrong `sv` format. |
| Compressed instructions | `CONFIG_RISCV_ISA_C` **off** | Our core implements no `c`. With RVC in kernel code, the first compressed instruction would raise an "illegal instruction" exception. |
| Early console | `earlycon` (+ SBI console) | Without an early console, any hang before driver init is a silent death – you would see nothing at all. |

The ISA line in the kernel build (`-march`) must match the hardware **and** the `.dts`
(`riscv,isa`): all three say `rv32ima`.

### D.2 – Image size and `dtc` *(medium)*

**Exercise.** (a) Which output file of the kernel build do you load onto the board – `vmlinux`
or `Image`? Why? (b) You generate the DTB from C.3. How do you quickly check that the
DTB is valid before pushing it to the board?

**Solution.**

*(a)* You load **`arch/riscv/boot/Image`**, not `vmlinux`. `vmlinux` is the
*ELF* with symbols and debug info (huge, meant for `gdb`/`objdump`). `Image` is
the **raw, loadable binary** – what the firmware copies to the kernel load address
(analogous to `objcopy -O binary` on bare metal, A.4). Rule of thumb: `vmlinux` for
*debugging*, `Image` for *booting*.

*(b)* Compile and decompile, then compare:

```bash
dtc -I dts -O dtb -o soc.dtb soc.dts      # build
dtc -I dtb -O dts -o rueck.dts soc.dtb    # read back to .dts
less rueck.dts                            # check memory/isa/bootargs
```

If `dtc` runs through without a warning when building and `rueck.dts` shows the expected
`reg` values (64 MiB, base `0x8000_0000`) and `riscv,isa = "rv32ima"`, the
DTB is structurally fine. A common mistake: `reg` as a single number instead of a
`<base length>` pair – this is immediately noticeable when reading back.

### D.3 – The first two hurdles in early boot *(challenging)*

**Exercise.** Explain what happens in the early Linux boot (`head.S`), and why
**paging** and **console** are the first two hurdles. Sketch the
order: relocation, setting `satp`, trap vector.

**Solution.**

Flow in early boot:

```
1. Entry (S-mode):  a0=hartid, a1=DTB address (physical)
2. Relocation / PC-relative accesses: code still runs on physical addresses
3. Build the early page table (identity map + kernel virtual addresses)
4. satp = (MODE=Sv32 | PPN of the root table)   -> MMU on
5. Jump to the virtual address (now the kernel runs "up there")
6. stvec = address of the trap handler           -> traps now go somewhere sensible
7. earlycon/console, parse DTB, start_kernel()
```

**Why paging is the first hurdle:** The kernel is linked for **virtual** addresses
(on RV32 typically the upper address space). As long as the MMU is off, however, it runs
physically. The moment `satp` arms the Sv32 table (step 4)
and the kernel jumps to its virtual address (step 5) is razor-sharp: if
the early page table is wrong by even a single page (missing identity map of the
currently running code), **the code vanishes from under its own feet** – the CPU
fetches the next instruction from an unmapped address and traps into nothing.
That is why an identity map is needed for the transition.

**Why the console is the second hurdle:** Directly after the MMU transition no
driver is loaded yet. If anything goes wrong now (wrong `satp`, wrong
trap vector), you see **nothing** – unless `earlycon` is set and talks via
SBI. That is why the SBI console + `earlycon` (D.1, C.3) is the life insurance:
step 6 sets `stvec` so that an error at least lands in the handler, and
`earlycon` makes the panic message visible. Without both you debug blind.

Mnemonic: **first the bandage (trap vector + console), then the risk (MMU on).** In
practice Linux partly reverses this and relies on a carefully correct
early table – which is exactly why this code is so delicate.

---

## Group E – Kernel Programming (with Code)

💡 Material: [KP1 – Kernel Basics](KP1-kernel-programmierung-grundlagen.md),
[KP2 – Modules](KP2-kernel-module-programmieren.md),
[KP3 – Character Devices](KP3-kernel-zeichengeraete.md),
[KP4 – Drivers/Hardware](KP4-kernel-treiber-hardware.md),
[S7 – Kernel Module](S7-kernel-modul.md).

### E.1 – Writing a loadable kernel module *(easy)*

**Exercise.** Write a complete "hello" kernel module with `init` and
`exit` functions that prints one line each via `printk` on loading and unloading.
Also give the two commands for loading/unloading and say where the output ends up.

**Solution.**

```c
// hello.c
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>

static int __init hello_init(void)
{
    printk(KERN_INFO "hello: Modul geladen\n");
    return 0;                 // 0 = success; !=0 aborts loading
}

static void __exit hello_exit(void)
{
    printk(KERN_INFO "hello: Modul entladen\n");
}

module_init(hello_init);      // registers the load function
module_exit(hello_exit);      // registers the unload function

MODULE_LICENSE("GPL");        // without a license: "module taints kernel"
MODULE_AUTHOR("Baukasten");
MODULE_DESCRIPTION("Minimales Hello-Modul");
```

Load / unload / view:

```bash
sudo insmod hello.ko      # calls hello_init()
sudo rmmod  hello         # calls hello_exit()
dmesg | tail              # printk output lands in the kernel ring buffer
```

**Reasoning.** `__init`/`__exit` mark code that the kernel may free again after loading.
`printk` writes into the **kernel ring buffer** (visible with
`dmesg`), not to stdout – there is no `printf`/stdout in the kernel. If
`MODULE_LICENSE` is missing, the module still loads, but "taints" the kernel (taint flag).

### E.2 – A character device with `read`/`write` *(medium)*

**Exercise.** Extend the module into a **character device** that holds a 128-byte buffer:
`write` stores, `read` returns. Show the `file_operations` structure and
the two handlers. Explain why you need `copy_to_user`/`copy_from_user` instead of
`memcpy`.

**Solution.**

```c
#include <linux/fs.h>
#include <linux/uaccess.h>     // copy_to_user / copy_from_user
#include <linux/miscdevice.h>

static char   kbuf[128];
static size_t kbuf_len;

static ssize_t mydev_read(struct file *f, char __user *ubuf,
                          size_t count, loff_t *ppos)
{
    // at the end of the content? -> 0 signals EOF
    if (*ppos >= kbuf_len)
        return 0;
    if (count > kbuf_len - *ppos)
        count = kbuf_len - *ppos;

    if (copy_to_user(ubuf, kbuf + *ppos, count))
        return -EFAULT;        // user pointer invalid

    *ppos += count;
    return count;              // number of bytes actually delivered
}

static ssize_t mydev_write(struct file *f, const char __user *ubuf,
                           size_t count, loff_t *ppos)
{
    if (count > sizeof(kbuf))
        count = sizeof(kbuf);

    if (copy_from_user(kbuf, ubuf, count))
        return -EFAULT;

    kbuf_len = count;
    return count;              // that many bytes "consumed"
}

static const struct file_operations mydev_fops = {
    .owner = THIS_MODULE,
    .read  = mydev_read,
    .write = mydev_write,
};

static struct miscdevice mydev = {
    .minor = MISC_DYNAMIC_MINOR,
    .name  = "mydev",          // appears as /dev/mydev
    .fops  = &mydev_fops,
};
// in init: misc_register(&mydev);  // in exit: misc_deregister(&mydev);
```

Test from the shell:

```bash
echo "hallo FPGA" > /dev/mydev
cat /dev/mydev        # -> hallo FPGA
```

**Why `copy_to_user`/`copy_from_user`?** The `ubuf` pointer comes from a
**user process** – it is a *virtual* address in a different address space and
could be invalid or malicious (e.g. pointing to kernel memory). A bare
`memcpy` would either fault or allow the user to read/overwrite arbitrary kernel memory.
The `copy_*` functions **check** the pointer and catch
page faults; if the access fails, they return ≠ 0 and we return `-EFAULT`.

### E.3 – Driver basics: MMIO via `ioremap` *(challenging)*

**Exercise.** Sketch a minimal driver that reads/writes a hardware register of our SoC.
The status register is at physical `0x1000_0000`, the
data register at `0x1000_0004`. Show `ioremap`, `readl`/`writel` and the
`iounmap` structure. Explain why in the kernel you do **not** simply write
`*(volatile uint32_t*)0x10000000`.

**Solution.**

```c
#include <linux/io.h>          // ioremap, readl, writel, iounmap

#define HW_BASE   0x10000000u
#define HW_SIZE   0x8u
#define REG_STATUS 0x0
#define REG_DATA   0x4

static void __iomem *regs;     // mapped kernel pointer

static int __init drv_init(void)
{
    // map the physical MMIO region into the kernel address space
    regs = ioremap(HW_BASE, HW_SIZE);
    if (!regs)
        return -ENOMEM;

    u32 st = readl(regs + REG_STATUS);     // read register
    printk(KERN_INFO "drv: status=0x%08x\n", st);

    writel(0x41, regs + REG_DATA);         // write register
    return 0;
}

static void __exit drv_exit(void)
{
    iounmap(regs);             // release the mapping again
}

module_init(drv_init);
module_exit(drv_exit);
MODULE_LICENSE("GPL");
```

**Why not `*(volatile uint32_t*)0x10000000`?** Two reasons:

1. **The kernel runs with the MMU on (paging).** `0x1000_0000` is a *physical*
   address; in the kernel address space it is not mapped at all. A direct access
   hits an unmapped virtual address → page fault/oops. `ioremap` first creates
   a mapping and returns the **virtual** pointer (`regs`) through which
   access is allowed.
2. **`ioremap` maps `uncached`/`device`.** The MMIO page is set up so that
   the cache does not buffer it and accesses are not reordered – exactly what
   `readl`/`writel` additionally secure with the necessary barriers. A bare
   `volatile` on a randomly mapped, *cacheable* page would not guarantee the order and
   visibility of the register accesses.

In short: `volatile` is enough on **bare metal** (group F.1, where the pointer is the real
physical address). In the **kernel with paging** you additionally need `ioremap` to make the
address reachable at all and correct (uncached).

---

## Group F – Low-Level C and the Mini-Kernel (with Code)

💡 Material: [CP1 – Low-Level C](CP1-c-hardwarenah-grundlagen.md),
[CP3 – Debugging](CP3-c-debuggen.md), [K12 – Mini-Kernel](K12-code-minikernel.md).

### F.1 – `volatile` and fixed widths *(easy)*

**Exercise.** (a) Why must an MMIO pointer be `volatile`? (b) Why `uint32_t`
rather than `unsigned int` for a 32-bit register? (c) What is wrong with the following code?

```c
uint32_t *uart = (uint32_t*)0x02000000;
while ((uart[5] & 0x20) == 0) { }   // wait for "ready to send"
uart[0] = 'X';
```

**Solution.**

*(a)* Without `volatile` the compiler may assume that `uart[5]` does not change on its
own, and "optimize" the loop into `if (read once) infinite loop` –
it reads the register **only once**. Hardware registers, however, change through the
hardware. `volatile` forces a real memory access on **every** access.

*(b)* `unsigned int` is only "at least 16 bits", the width is platform-dependent.
A register is **exactly** 32 bits. `uint32_t` guarantees exactly 32 bits – otherwise offsets
and bit masks might not be right.

*(c)* The `volatile` is missing: the code must read

```c
volatile uint32_t *uart = (volatile uint32_t*)0x02000000;
```

Otherwise the wait loop can be optimized into an infinite loop (see a).

### F.2 – MMIO register functions with bit manipulation *(medium)*

**Exercise.** For a GPIO peripheral, write three `static inline` functions in C:
**set**, **clear** and **test** a bit, each cleanly with `volatile` and
`uint32_t`. The output register is at `0x0300_0000`. Also show how to set bit 3
without disturbing the other bits.

**Solution.**

```c
#include <stdint.h>

#define GPIO_OUT (*(volatile uint32_t *)0x03000000)

// set bit n (the other bits stay as they are)
static inline void bit_set(volatile uint32_t *reg, unsigned n)
{
    *reg |= (1u << n);           // OR with the mask -> only bit n becomes 1
}

// clear bit n
static inline void bit_clear(volatile uint32_t *reg, unsigned n)
{
    *reg &= ~(1u << n);          // AND with the inverted mask -> only bit n becomes 0
}

// test bit n (0 or 1)
static inline int bit_test(volatile uint32_t *reg, unsigned n)
{
    return (*reg >> n) & 1u;     // bit n to the far right, mask out the rest
}

void beispiel(void)
{
    bit_set(&GPIO_OUT, 3);       // set bit 3, bits 0-2,4-31 unchanged
    if (bit_test(&GPIO_OUT, 3))
        bit_clear(&GPIO_OUT, 3); // clear it again
}
```

**Reasoning for the masks.**

| Operation | Expression | Effect |
|-----------|------------|--------|
| Set | `x |= (1<<n)` | Bit n → 1, rest unchanged (OR with 0 changes nothing). |
| Clear | `x &= ~(1<<n)` | `~(1<<n)` is 1 everywhere except at n; AND leaves everything alone, only bit n becomes 0. |
| Test | `(x>>n)&1` | Shift bit n to position 0, mask away everything else. |

Important: when setting/clearing a single bit, **never** write `reg = (1<<n)` –
that would set all other bits to 0 (read-modify-write is the point).

### F.3 – Cooperative context switch in the mini-kernel *(challenging)*

**Exercise.** Explain cooperative multitasking with `yield()`, write the core of the
context switch (save/load registers) in RISC-V assembly for two tasks, and
justify why the *simple* mini-kernel uses **round-robin** rather than
priority-based scheduling. Which registers must be saved?

**Solution.**

**Cooperative** means: a task runs until it calls `yield()` **itself** – there is
no timer interrupt that takes the CPU away from it. That makes the context switch
simple: it happens only at precisely defined places (inside `yield`), and you only need to
save the registers that must live across a function call – the
**callee-saved** registers plus `ra` and `sp`. The temporaries (`t0..t6`, `a0..a7`)
are "lost" at a `call` boundary anyway according to the ABI; the calling task has already
saved them itself if it needs them.

To save per task: `ra`, `sp`, `s0..s11` (= 14 registers on RV32).

```asm
# void ctx_switch(uint32_t *alt_sp, uint32_t *neu_sp);
#   a0 = address where the old sp is stored
#   a1 = address from which the new sp is loaded
#
# Each task has its own stack; we put the callee-saved registers
# on the stack of the OLD task and fetch them from the stack of the NEW one.
    .globl ctx_switch
ctx_switch:
    addi    sp, sp, -56          # room for 14 words (14*4=56)
    sw      ra,  0(sp)
    sw      s0,  4(sp)
    sw      s1,  8(sp)
    sw      s2, 12(sp)
    sw      s3, 16(sp)
    sw      s4, 20(sp)
    sw      s5, 24(sp)
    sw      s6, 28(sp)
    sw      s7, 32(sp)
    sw      s8, 36(sp)
    sw      s9, 40(sp)
    sw      s10,44(sp)
    sw      s11,48(sp)

    sw      sp, 0(a0)            # store the old sp in the task control block
    lw      sp, 0(a1)            # load the new task's sp  <-- the switch!

    lw      ra,  0(sp)           # restore the new task's registers
    lw      s0,  4(sp)
    lw      s1,  8(sp)
    lw      s2, 12(sp)
    lw      s3, 16(sp)
    lw      s4, 20(sp)
    lw      s5, 24(sp)
    lw      s6, 28(sp)
    lw      s7, 32(sp)
    lw      s8, 36(sp)
    lw      s9, 40(sp)
    lw      s10,44(sp)
    lw      s11,48(sp)
    addi    sp, sp, 56
    ret                          # jumps to the ra of the NEW task
```

The `yield()` in C merely calls `ctx_switch` with the appropriate stack-pointer slots:

```c
struct task { uint32_t *sp; };
struct task tasks[2];
int cur = 0;

void yield(void)
{
    int alt = cur;
    cur = (cur + 1) % 2;                 // round-robin: take turns
    ctx_switch(&tasks[alt].sp, &tasks[cur].sp);
}
```

**Why round-robin?** In a cooperative mini-kernel, fairness is self-discipline anyway
(every task must call `yield`). Round-robin – "take turns, everyone equal"
– is then the **simplest correct** rule: one index increment modulo the
number of tasks, no priority comparison, no starvation risk, no
data structure beyond the index. Priorities would need a queue, an
aging logic against starvation and – for them to be of any use – a
**preemptive** timer interrupt that takes the CPU from a task even against its will.
That is the next expansion step (timer IRQ + scheduler), but deliberately
*not* the first: first the mechanism (context switch), then the policy
(scheduling strategy).

💡 You will find the complete, runnable mini-kernel with exactly this context switch
in [K12 – Mini-Kernel Code](K12-code-minikernel.md).

---

*End of UE2. Anyone who has gotten all three code exercises (A.3, E.2/E.3, F.3) running
themselves has the tools together to rebuild Volume 2 in practice – from
`start.S` to the context switch.*
