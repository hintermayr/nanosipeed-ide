# S7 – Compiling a kernel module (step by step)

A **kernel module** is code that runs *inside* the operating-system core and can be
loaded at runtime – without a reboot. Drivers for new hardware are the
classic case: this is exactly how you'd later make, say, our CAN or W5500 interface
addressable under Linux. This chapter builds a **complete, working
module** and explains every step. The full companion material is in the project
under `linux-baukasten/05-kernel-modul/` and can be **rebuilt directly here**.

> **Two ways to practice:** (1) against your PC's **host kernel** – fast, instantly
> loadable, ideal for learning; (2) as a **cross build** for your own RISC-V kernel.
> We show both. Start with the host route.

## S7.1 Module vs. built-in code

The kernel can contain functions in two ways:

```mermaid
flowchart LR
    SRC["driver source"] --> B{"Kconfig"}
    B -->|"= y"| IN["built in<br/>(in vmlinux/Image)"]
    B -->|"= m"| MOD["module (.ko)<br/>loadable at runtime"]
    MOD -->|"insmod/modprobe"| RUN["runs in kernel space"]
    RUN -->|"rmmod"| OUT["unloaded"]
```

**Advantages of modules:** no reboot, smaller base kernel, you load only what
the hardware needs. **Price:** a module runs with full kernel privileges – a
bug can tear down the whole system (no memory protection as with user programs).

## S7.2 Anatomy of a module

Every module has at least an **entry** and an **exit** and declares
license/author. The smallest conceivable module:

```c
#include <linux/module.h>
#include <linux/init.h>

static int __init hello_init(void) { pr_info("hallo\n"); return 0; }
static void __exit hello_exit(void) { pr_info("tschuess\n"); }

module_init(hello_init);
module_exit(hello_exit);
MODULE_LICENSE("GPL");
```

Important differences from "normal" C:
- **No libc.** There's `printk`/`pr_info` instead of `printf`, `kmalloc` instead of
  `malloc`, `copy_to_user`/`copy_from_user` instead of direct pointer access to
  user memory.
- **`__init`/`__exit`** mark functions whose memory may be
  freed after use.
- **Return value of `*_init`:** `0` = success, negative = error code (`-ENOMEM` …).
- **`MODULE_LICENSE`** is mandatory; without a GPL-compatible license the
  module "taints" the kernel (Tainted) and many symbols are locked.

## S7.3 Our example: a character device `/dev/nanosipeed`

The companion module `hello_nanosipeed.c` is deliberately **realistic** and shows the
building blocks that almost every driver needs:

| Building block | what for |
|---|---|
| `miscdevice` | automatically creates `/dev/nanosipeed` (simplest kind of character device) |
| `file_operations` | `.read`/`.write` – what happens on `cat`/`echo` |
| `copy_to_user`/`copy_from_user` | safe data exchange with user space |
| `module_param` | parameter at load time: `insmod … name=Mammut` |
| `atomic_t` + sysfs | a counter, visible under `/sys/class/misc/nanosipeed/reads` |

The read path in the core (abridged):

```c
static ssize_t ns_read(struct file *f, char __user *buf, size_t len, loff_t *off)
{
    char msg[MSG_MAX]; int n, c;
    if (*off > 0) return 0;                     // nur einmal pro open(): danach EOF
    c = atomic_inc_return(&read_count);
    n = snprintf(msg, sizeof msg,
                 "Hallo %s, vom eigenen RISC-V-Kernel-Modul!\n"
                 "Dies ist Lesezugriff Nr. %d.\n", name, c);
    if (n > (int)len) n = (int)len;
    if (copy_to_user(buf, msg, n)) return -EFAULT;  // niemals direkt in buf schreiben!
    *off += n;
    return n;                                   // Anzahl gelieferter Bytes
}
```

The write path takes text and logs it to the kernel log:

```c
static ssize_t ns_write(struct file *f, const char __user *buf, size_t len, loff_t *off)
{
    char msg[MSG_MAX]; size_t n = min(len, (size_t)(MSG_MAX - 1));
    if (copy_from_user(msg, buf, n)) return -EFAULT;
    msg[n] = '\0';
    pr_info("%s: empfangen: %s", DEVICE_NAME, msg);
    return len;
}
```

> **Safety rule #1 in the kernel:** *never* dereference user-space pointers (`__user`)
> directly. Always `copy_to_user`/`copy_from_user` – they check validity and
> catch page faults. A direct access would be a security hole and can
> crash the kernel.

## S7.4 The Makefile (Kbuild)

Modules are built **not** with a normal `gcc` call but by the
kernel's **Kbuild** system. The Makefile is therefore surprisingly short:

```make
obj-m += hello_nanosipeed.o                 # "baue dieses Modul"

KDIR ?= /lib/modules/$(shell uname -r)/build   # Kernel-Baum (Host)
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules      # Kbuild im Kernel-Baum, Module hier
clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
```

The principle: `make -C $(KDIR)` switches into the kernel tree (that's where rules and
headers live), `M=$(PWD)` says "but the module sources are here". The result is a
file `hello_nanosipeed.ko` (**k**ernel **o**bject).

```mermaid
flowchart LR
    C["hello_nanosipeed.c"] --> KB["Kbuild in the kernel tree<br/>(KDIR, headers, rules)"]
    KB --> O["hello_nanosipeed.o"]
    O --> MP["modpost:<br/>.mod.c, Module.symvers,<br/>vermagic"]
    MP --> KO["hello_nanosipeed.ko"]
```

The **vermagic** string (kernel version, SMP, compiler) is baked in during this.
If it doesn't exactly match the running kernel, `insmod` refuses to load – that
prevents incompatible modules from damaging the kernel.

## S7.5 Prerequisites

For the **host build** you need the kernel headers of the running kernel:

```bash
# Debian/Ubuntu:
sudo apt install build-essential linux-headers-$(uname -r)
```

Check that the kernel tree is there:

```bash
ls -d /lib/modules/$(uname -r)/build      # muss existieren
```

## S7.6 Build, load, use (host)

```bash
cd linux-baukasten/05-kernel-modul
./build.sh                                 # oder einfach: make
```

A successful build ends with a `hello_nanosipeed.ko`. `modinfo` shows the
metadata:

```
$ modinfo hello_nanosipeed.ko
version:        1.0
description:    Beispiel-Zeichengeraet fuer den NanoSipeed-RISC-V
author:         Mammut
license:        GPL
parm:           name:Name in der Begruessung (Standard: Welt) (charp)
vermagic:       7.0.0-... SMP preempt mod_unload modversions
```

Load and try it out:

```bash
sudo insmod hello_nanosipeed.ko name=Mammut
cat /dev/nanosipeed
#  -> Hallo Mammut, vom eigenen RISC-V-Kernel-Modul!
#     Dies ist Lesezugriff Nr. 1.
cat /dev/nanosipeed                         # Zähler steigt auf 2
echo "Testnachricht" > /dev/nanosipeed
dmesg | tail -n 6                           # zeigt Lade- und Schreibmeldungen
cat /sys/class/misc/nanosipeed/reads        # Zähler über sysfs
sudo rmmod hello_nanosipeed
dmesg | tail -n 1                           # "entladen. Insgesamt N Lesezugriffe."
```

```mermaid
sequenceDiagram
    participant U as Shell (user space)
    participant K as kernel module
    U->>K: insmod (name=Mammut) -> ns_init(): misc_register
    U->>K: cat /dev/nanosipeed -> ns_read(): copy_to_user
    U->>K: echo ... > /dev/nanosipeed -> ns_write(): copy_from_user + pr_info
    U->>K: rmmod -> ns_exit(): misc_deregister
```

## S7.7 Tools around modules

| Command | Purpose |
|---|---|
| `insmod file.ko` | load exactly this file |
| `modprobe name` | load the module **together with its dependencies** (from `/lib/modules`) |
| `rmmod name` | unload |
| `lsmod` | list loaded modules + use counts |
| `modinfo file.ko` | metadata (author, parameters, vermagic) |
| `dmesg` / `journalctl -k` | kernel log messages (`pr_info` lands here) |

## S7.8 Cross build for your own RISC-V kernel

For the module to run on **our** RISC-V under Linux, it has to be built against **its**
kernel tree and with the **RISC-V compiler** – not against the host.
For this you pass `ARCH`, `CROSS_COMPILE`, and `KDIR`:

```bash
cd linux-baukasten/05-kernel-modul
./build.sh cross
#   entspricht:
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
     KDIR=../04-eigener-mmu-kern/linux/linux-src
```

Prerequisite: your own kernel was configured and built once (Chapters 19
and S5), so that `KDIR` contains the matching headers and `Module.symvers`. Important:
**the same kernel version and configuration** as the running image – otherwise
loading fails on vermagic.

```mermaid
flowchart LR
    SRC["hello_nanosipeed.c"] --> X["Kbuild<br/>ARCH=riscv<br/>riscv64-linux-gnu-"]
    X --> KO["hello_nanosipeed.ko<br/>(RISC-V object code)"]
    KO --> FS["copy into the root FS"]
    FS --> BRD["Board: insmod on your<br/>own RISC-V Linux"]
```

The finished `.ko` goes into the RISC-V root file system (e.g. into the initramfs or onto
the SD card we mount in the E3/S chapters) and is loaded there with `insmod`.

## S7.9 From here to a real hardware driver

Our example invents its "device" only in software. A real driver for our
peripherals would use the same structure and additionally:

1. map the memory-mapped registers via **`ioremap()`** into the kernel address space
   (instead of, bare-metal style, directly `*(volatile unsigned*)0x02005000`),
2. access the registers with `readl()`/`writel()`,
3. register an **interrupt** via `request_irq()` at the PLIC,
4. bind itself to the hardware through the **device tree** (our `eigenkern.dts`)
   (`platform_driver`, `of_match_table`).

That's how the bare-metal driver `web_demo.c` would become a clean Linux network driver.
That's the next logical step – and exactly why understanding
kernel modules is the link between "your own processor" and "real Linux".

## S7.10 Common errors

| Symptom | Cause / solution |
|---|---|
| `insmod: ERROR … Invalid module format` | vermagic doesn't match → rebuild against the **running** kernel |
| `make: *** /lib/modules/.../build: Datei nicht gefunden` | kernel headers missing → install `linux-headers-$(uname -r)` |
| module loads, `/dev/nanosipeed` missing | `misc_register` failed → read `dmesg` |
| `rmmod: … Module is in use` | still a `cat`/open file descriptor → close it |
| "Tainting kernel" in the log | forgot `MODULE_LICENSE("GPL")` |
| `copy_to_user` returns ≠ 0 | invalid user pointer → handle as `-EFAULT` |

## S7.11 Summary

- A **module (`.ko`)** is runtime-loadable kernel code with `module_init`/
  `module_exit` and a mandatory license.
- It's built with **Kbuild** (`obj-m`, `make -C $(KDIR) M=$(PWD) modules`), not
  with bare `gcc`; the **vermagic** binds it to a kernel version.
- Our **`hello_nanosipeed`** shows a real character device with `read`/`write`,
  `copy_*_user`, a module parameter, and sysfs – **verified built** against the host
  kernel.
- The **cross build** (`ARCH=riscv`, `riscv64-linux-gnu-`) produces the same module
  for your own RISC-V.
- The path to a real driver leads through `ioremap`, `request_irq`, and the device
  tree – the same registers we already master bare-metal.
