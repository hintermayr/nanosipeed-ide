# KP2 — Programming Kernel Modules

KP1 clarified the rules of the game. Now we write modules **ourselves** and build
them — first against the host kernel (fast, immediately loadable), then as a cross
build for our RISC-V. Chapter **S7** has already introduced the first module
(`hello_nanosipeed`) and the Kbuild principle; KP2 **deepens** the mechanics that S7
only touches on: the exact anatomy of `module_init`/`module_exit`, the `printk` log
levels, **all** `module_param` variants, multi-file modules, `EXPORT_SYMBOL`, clean
cleanup in the error path and the `vermagic`. We do not duplicate S7, but go deeper.

> **Verified:** The companion module `hello_nanosipeed.c`
> (`linux-baukasten/05-kernel-modul/`) has been **built and loaded against the host
> kernel**. The counter module `kp2_counter.c` shown in KP2.5 is built following the
> same pattern and is meant for you to rebuild yourself.

## KP2.1 The skeleton explained exactly

A module needs at least an entry point, an exit point and a license. S7 shows the
short form — here each line with its justification:

```c
#include <linux/module.h>    /* module_init, module_exit, MODULE_* */
#include <linux/kernel.h>    /* pr_info & co. */
#include <linux/init.h>      /* __init, __exit */

static int __init mein_init(void)      /* __init: code section that may be
                                          freed after loading */
{
    pr_info("mein_modul: geladen\n");
    return 0;                          /* 0 = success; negative = abort load */
}

static void __exit mein_exit(void)     /* __exit: only needed for unloadable modules */
{
    pr_info("mein_modul: entladen\n");
}

module_init(mein_init);   /* registers mein_init as the entry point */
module_exit(mein_exit);   /* registers mein_exit as the exit point */

MODULE_LICENSE("GPL");                 /* mandatory — otherwise "tainted" kernel */
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Minimalmodul fuer KP2");
MODULE_VERSION("1.0");
```

What matters — beyond S7:

- **Return value of `*_init`:** Exactly `0` means success. Every **negative** value
  (`-ENOMEM`, `-ENODEV` …) tells the kernel "abort loading", and the module does
  *not* end up in `lsmod`. A positive return value is a bug (misinterpreted as
  success).
- **`__init`/`__exit`** are placement hints for the linker: `__init` code goes into a
  section of its own that is freed after loading (saves RAM — relevant with our
  8 MB). `__exit` code is omitted if the module is built in statically (then there
  is no unloading).
- **`static`** on both functions: module functions should **not** export global
  symbols unless you explicitly want to (`EXPORT_SYMBOL`, KP2.7).
- **`MODULE_LICENSE`** is not decoration: without a GPL-compatible license the kernel
  sets the **taint flag** and blocks many symbols visible only to GPL modules.

## KP2.2 `printk` and the log levels

`printk` is the kernel's `printf` — but with an **urgency level** in front. The
convenience macros `pr_*` set this level automatically:

| Macro | Level | KERN constant | Used for |
|---|---|---|---|
| `pr_emerg` | 0 | `KERN_EMERG` | system unusable |
| `pr_alert` | 1 | `KERN_ALERT` | act immediately |
| `pr_crit` | 2 | `KERN_CRIT` | critical |
| `pr_err` | 3 | `KERN_ERR` | error (e.g. registration failed) |
| `pr_warn` | 4 | `KERN_WARNING` | warning |
| `pr_notice` | 5 | `KERN_NOTICE` | noteworthy |
| `pr_info` | 6 | `KERN_INFO` | normal info (load/unload) |
| `pr_debug` | 7 | `KERN_DEBUG` | only with DEBUG/dynamic-debug |

```c
pr_info("wert = %d, zeiger = %p\n", 42, ptr);
pr_err("konnte nicht anlegen: %d\n", -ENOMEM);
```

Important differences from `printf`:

- **No `%f`** (no floating point in the kernel — see KP1).
- The format `%pK`/`%p` may print pointers **hashed** (security — real kernel
  addresses are not betrayed to the user).
- Output lands in the **ring buffer**, readable with `dmesg` or `journalctl -k`. On
  our board `dmesg` appears via the SBI console (`earlycon=sbi console=hvc0`) on the
  UART — i.e. on the PC's serial terminal.
- A `\n` at the end makes sure the line is output immediately; without a newline the
  kernel collects partial pieces until the next `\n`.

For drivers with a `struct device` it is better to use `dev_info(dev, ...)` /
`dev_err(dev, ...)`: they automatically prepend the driver and device name — KP4
shows this.

## KP2.3 Module parameters (`module_param`)

Parameters make a module configurable at load time (`insmod modul.ko name=Mammut`).
S7 shows only `charp`. Here is the **whole** family:

```c
#include <linux/moduleparam.h>

static int      intervall = 100;             /* integer */
static char    *name      = "Welt";          /* string */
static bool     laut      = false;           /* switch */
static int      werte[4];                     /* array */
static int      werte_n;                      /* actual count */

module_param(intervall, int,  0644);         /* type int,  permissions rw-r--r-- */
module_param(name,      charp, 0444);        /* type charp, permissions r--r--r-- */
module_param(laut,      bool, 0644);
module_param_array(werte, int, &werte_n, 0444);

MODULE_PARM_DESC(intervall, "Messintervall in ms (Standard 100)");
MODULE_PARM_DESC(name,      "Name in der Begruessung");
MODULE_PARM_DESC(laut,      "ausfuehrliche Logausgabe");
MODULE_PARM_DESC(werte,     "bis zu 4 Startwerte");
```

| Type | C type | Example at load time |
|---|---|---|
| `byte`, `short`, `int`, `long` | integers | `intervall=250` |
| `uint`, `ulong` | unsigned | `maske=255` |
| `bool`, `invbool` | switch | `laut=1` or `laut=Y` |
| `charp` | `char *` (string) | `name=Mammut` |
| `module_param_array` | array with fixed upper bound | `werte=1,2,3` |

The third parameter of `module_param` is the **sysfs permission mode**: with `0644`
the value appears under `/sys/module/<module>/parameters/<name>` and is even
**readable/writable at run time** there (provided the module handles it sensibly);
`0` hides the parameter completely. `MODULE_PARM_DESC` supplies the text that
`modinfo` displays.

```bash
# After loading, look at the parameter at run time:
cat /sys/module/kp2_counter/parameters/schritt
# (with write permission 0644 it could also be set anew)
```

## KP2.4 The hello module — complete and explained

For rebuilding yourself, here is a **complete** minimal module (deliberately smaller
than `hello_nanosipeed`, to show the pure module mechanics — without a `/dev`
device, which comes in KP3):

```c
// SPDX-License-Identifier: GPL-2.0
/* kp2_hello.c — minimal module: shows loading, parameters, log levels. */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>

static char *gruss = "Welt";
module_param(gruss, charp, 0444);
MODULE_PARM_DESC(gruss, "wen begruessen (Standard: Welt)");

static int __init kp2_hello_init(void)
{
    pr_info("kp2_hello: Hallo %s! Modul geladen.\n", gruss);
    return 0;
}

static void __exit kp2_hello_exit(void)
{
    pr_info("kp2_hello: Auf Wiedersehen, %s!\n", gruss);
}

module_init(kp2_hello_init);
module_exit(kp2_hello_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Hello-Modul fuer KP2");
MODULE_VERSION("1.0");
```

## KP2.5 The counter module — with a clean error path

This second example (`kp2_counter.c`) shows three things that every real driver
needs: **dynamic memory allocation**, **concurrency-safe state** (`atomic_t`) and a
**correct error/cleanup path**. On loading it allocates a buffer, counts up in a
timer and prints the final value on unloading.

```c
// SPDX-License-Identifier: GPL-2.0
/* kp2_counter.c — counts up via kernel timer; shows kmalloc, atomic_t,
 * error path with goto and timer_setup/del_timer_sync. */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/slab.h>       /* kzalloc, kfree */
#include <linux/atomic.h>     /* atomic_t */
#include <linux/timer.h>      /* timer_list, mod_timer */
#include <linux/jiffies.h>    /* msecs_to_jiffies */

static int schritt = 1;
module_param(schritt, int, 0644);
MODULE_PARM_DESC(schritt, "um wieviel pro Tick erhoeht wird (Standard 1)");

static int intervall_ms = 1000;
module_param(intervall_ms, int, 0644);
MODULE_PARM_DESC(intervall_ms, "Tick-Intervall in Millisekunden (Standard 1000)");

struct kp2_state {
    atomic_t      count;      /* concurrency-safe: timer vs. unloading */
    struct timer_list tmr;
    char         *puffer;     /* dynamically allocated — example for kzalloc/kfree */
};
static struct kp2_state *st;

/* Timer callback: runs in softirq context -> do NOT sleep, no copy_*_user! */
static void kp2_tick(struct timer_list *t)
{
    int c = atomic_add_return(schritt, &st->count);
    pr_info("kp2_counter: tick, stand = %d\n", c);
    mod_timer(&st->tmr, jiffies + msecs_to_jiffies(intervall_ms)); /* re-arm */
}

static int __init kp2_counter_init(void)
{
    int ret;

    st = kzalloc(sizeof(*st), GFP_KERNEL);   /* 1) allocate state */
    if (!st)
        return -ENOMEM;                      /* nothing to clean up -> exit directly */

    st->puffer = kzalloc(64, GFP_KERNEL);    /* 2) allocate buffer */
    if (!st->puffer) {
        ret = -ENOMEM;
        goto err_free_state;                 /* undo step 1 */
    }

    atomic_set(&st->count, 0);
    timer_setup(&st->tmr, kp2_tick, 0);      /* 3) set up timer */
    mod_timer(&st->tmr, jiffies + msecs_to_jiffies(intervall_ms));

    pr_info("kp2_counter: geladen (schritt=%d, intervall=%dms)\n",
            schritt, intervall_ms);
    return 0;

err_free_state:
    kfree(st);
    return ret;                              /* negative code -> loading aborts */
}

static void __exit kp2_counter_exit(void)
{
    del_timer_sync(&st->tmr);                /* stop timer safely (waits until
                                                a running tick has finished) */
    pr_info("kp2_counter: entladen, Endstand = %d\n", atomic_read(&st->count));
    kfree(st->puffer);                       /* free in reverse order */
    kfree(st);
}

module_init(kp2_counter_init);
module_exit(kp2_counter_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Zaehler-Modul mit Timer fuer KP2");
MODULE_VERSION("1.0");
```

Three lessons that go beyond S7:

1. **A `goto` error path** is **good style** in the kernel, not a code smell. Every
   successful allocation gets a label; in the error case you jump to exactly the
   label that releases everything allocated so far in **reverse** order. That way
   there are no leaks and no doubly nested `if` tree.
2. **`del_timer_sync` before `kfree`.** If you freed `st` while the timer could still
   fire, `kp2_tick` would access freed memory — a classic use-after-free.
   `del_timer_sync` ensures that no tick is running any more.
3. **`atomic_t`** protects the counter against simultaneous access from timer
   context and unload context. (This very pattern is used by `hello_nanosipeed` for
   its read counter.)

## KP2.6 The Makefile and what Kbuild makes of it

S7 shows the Makefile. Here is the **mechanism** behind it, step by step. For our
counter module:

```make
# Makefile
obj-m += kp2_counter.o                  # "build a module from kp2_counter.o"

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules
clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
```

`make -C $(KDIR)` enters the **kernel tree** (where all the build rules and headers
live), `M=$(PWD)` says "but the sources are *here*". What Kbuild produces internally:

```mermaid
flowchart LR
    C["kp2_counter.c"] --> O["kp2_counter.o · compiler"]
    O --> MP["modpost · checks symbols · generates kp2_counter.mod.c"]
    MP --> MO["kp2_counter.mod.o · vermagic baked in"]
    O --> LD["Linker"]
    MO --> LD
    LD --> KO["kp2_counter.ko"]
```

- **modpost** checks that every kernel symbol used by the module actually exists
  (comparison with `Module.symvers`) and generates `kp2_counter.mod.c`. That is where
  the `MODULE_*` metadata and the **vermagic** live.
- **vermagic** is a string made of kernel version, SMP setting, preemption and
  compiler features. On `insmod` the kernel compares it with itself. If it does not
  match, it refuses to load — this prevents a module built for a different kernel
  from assuming wrong structure layouts and corrupting memory.

### Multi-file module

If a module consists of several `.c` files, you name the **module**, not the
objects:

```make
obj-m += meintreiber.o
meintreiber-objs := kern.o hilfs.o regs.o   # these .o files get linked into meintreiber.ko
```

Important: the **module name** (`meintreiber`) must *not* be equal to one of its
object names — otherwise Kbuild collides.

## KP2.7 Sharing symbols between modules (`EXPORT_SYMBOL`)

A module sees only kernel symbols that are explicitly **exported**. If module A wants
to provide a function for module B, A exports it:

```c
int kp2_messwert_lesen(void) { return 42; }
EXPORT_SYMBOL_GPL(kp2_messwert_lesen);   /* visible to GPL modules only */
```

Module B then declares it like an external function (`extern int ...`) and uses it.
On loading, A must be loaded **before** B; `modprobe` resolves such dependencies
automatically (via the `modules.dep` database), `insmod` does not. `EXPORT_SYMBOL_GPL`
limits visibility to GPL-licensed modules; `EXPORT_SYMBOL` would be for everyone.

## KP2.8 Build, load, check — host

For practice, always go against the **host kernel** first (verified path from S7):

```bash
# One-time prerequisite:
sudo apt install build-essential linux-headers-$(uname -r)

# Build:
make                                   # produces kp2_counter.ko
modinfo kp2_counter.ko                 # view metadata + parameters + vermagic

# Load with parameters:
sudo insmod kp2_counter.ko schritt=5 intervall_ms=500
dmesg | tail -n 5                      # "geladen ..." and the first ticks
lsmod | grep kp2_counter               # is now in the list
cat /sys/module/kp2_counter/parameters/schritt   # parameter via sysfs

# Unload:
sudo rmmod kp2_counter
dmesg | tail -n 1                      # "entladen, Endstand = N"
```

Tool overview (complementing S7.7):

| Command | Purpose |
|---|---|
| `insmod file.ko [param=value]` | load exactly this file, with parameters |
| `modprobe name` | load a module **including dependencies** from `/lib/modules` |
| `rmmod name` | unload |
| `lsmod` | loaded modules + use counts |
| `modinfo file.ko` | author, license, parameters, **vermagic** |
| `dmesg -w` | follow the kernel log live (good with the timer example) |

## KP2.9 Cross build for our RISC-V

For the module to run on **our** Linux 6.6.52, it must be built against **its**
kernel tree and with the **RISC-V compiler** — not against the host. We pass `ARCH`,
`CROSS_COMPILE` and `KDIR`:

```bash
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
     KDIR=../04-eigener-mmu-kern/linux/linux-src modules
```

- **`ARCH=riscv`** selects the RISC-V architecture in Kbuild.
- **`CROSS_COMPILE=riscv64-linux-gnu-`** is the prefix of the cross toolchain
  (installed via `apt`). That it is called "64" but our 32-bit kernel is built is
  correct: the bit width is determined by `-march`/`-mabi` from the `.config` (RV32),
  not by the name (see S8.3).
- **`KDIR`** points to the once-configured and built kernel tree — only there are the
  matching headers and `Module.symvers`.

```mermaid
flowchart LR
    SRC["kp2_counter.c"] --> X["Kbuild · ARCH=riscv · riscv64-linux-gnu-"]
    X --> KO["kp2_counter.ko · RV32 object code"]
    KO --> FS["copy into the RISC-V root FS · SD or initramfs"]
    FS --> BRD["Board · insmod on our Linux"]
```

The finished `.ko` goes into the RISC-V root file system (initramfs or SD card) and
is loaded on the board with `insmod`. **Mandatory:** exactly the same kernel version
and `.config` with which the running image was built — otherwise `insmod` fails on
the **vermagic** (`Invalid module format`).

## KP2.10 Common errors (complementing S7.10)

| Symptom | Cause / solution |
|---|---|
| `Unknown symbol in module` on loading | symbol used is not exported → `EXPORT_SYMBOL` in the other module, or wrong kernel |
| Module loads, but parameter "has no effect" | parameter set only *after* `init` or wrong type → check the type in `module_param` |
| `rmmod` hangs / kernel oops on unloading | timer/IRQ/thread not stopped cleanly → `del_timer_sync` **before** `kfree` |
| `kmalloc` returns `NULL` | too large or memory scarce (8 MB!) → check the size, take the error path |
| `pr_debug` shows nothing | debug level inactive → `dmesg -n 8` or enable dynamic-debug |
| Build complains about `GPL-incompatible` | `MODULE_LICENSE("GPL")` forgotten or GPL-only symbol used |

## KP2.11 Summary

- A module consists of **`module_init`/`module_exit`**, the mandatory
  **`MODULE_LICENSE`** and optional **parameters** (`module_param` in many types).
- **`printk`/`pr_*`** write to the ring buffer with a log level; visible on the board
  via the SBI console on the UART.
- The **clean error path** (`goto`, releasing in reverse order, `del_timer_sync`
  before `kfree`) is no luxury but prevents leaks and use-after-free — our 8 MB do
  not forgive leaks.
- **Kbuild** (`obj-m`, `make -C KDIR M=$PWD modules`) builds the `.ko`; **modpost**
  checks symbols and bakes in the **vermagic**.
- The **cross build** (`ARCH=riscv`, `riscv64-linux-gnu-`, matching `KDIR`) produces
  the same module for our RV32 core — with exactly the same version and `.config`.

The counter module does not yet know a `/dev` device. Exactly that — a **character
device** with `open`/`read`/`write`, testable via `cat`/`echo` — we build in **KP3**.
