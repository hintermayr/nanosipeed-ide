# KP4 — Hardware-Near Kernel Drivers

In KP3 our "device" was pure software. Now we address **real hardware**:
memory-mapped registers via `ioremap`, interrupts via `request_irq`, and we bind the
driver to the hardware through the **Device Tree**. This is the step that S7.9 announced
— from software toy to a real Linux driver. As a running example,
**our own UART** at `0x02000008`, which we have long mastered bare metal, serves.

> **Honest classification:** All the `ioremap`/`request_irq` mechanisms here are real
> kernel-6.6 API and verifiable on the host build. The **UART driver in KP4.6 is
> conceptual/a template**: It shows the correct structure for our hardware, but is
> not verified as a ready-to-run board module (our Linux uses the console
> over the SBI, not over a dedicated UART driver — see S8.9). The MMIO and
> IRQ building blocks themselves are correct and fundamentally valid on the board.

## KP4.1 Our Hardware from the Kernel's View

Bare metal (e.g. `board_boot.c`) we access fixed physical addresses directly.
This is the memory map of our SoC:

| Peripheral | physical address | Register |
|---|---|---|
| UART send (TX/DATA) | `0x02000008` | write byte = send |
| UART status (STAT) | `0x0200000C` | bit 0 = TX busy, bit 1 = RX byte ready |
| UART receive (RX) | `0x02000014` | read byte (`& 0xFF`) |
| CLINT (timer) | `0x02010000` | `mtime`/`mtimecmp` |
| SD controller | `0x02004000` | block access |
| SDRAM | `0x80000000` | 8 MB main memory |

Bare metal, this works like so (from our `boot_mp.c`, here only as a reminder):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT & 1u){} UART_TX = (unsigned char)c; }
```

Under Linux, exactly this **no longer works** — and KP4.2 explains why.

## KP4.2 MMIO: Why Not Just a Pointer

In the Linux kernel, **paging is active** (our Sv32 MMU). The number `0x02000008` is a
*physical* address; but the kernel works with *virtual* ones. A
`*(volatile unsigned*)0x02000008` in the kernel hits either an unmapped address
(Oops) or, by chance, something entirely different. Therefore physical device addresses must first be
**mapped into the kernel address space** — that is what `ioremap` does:

```c
#include <linux/io.h>

void __iomem *uart;                       /* __iomem: "zeigt auf Geraeteregister" */

uart = ioremap(0x02000008, 0x10);         /* 16 Byte ab TX einblenden */
if (!uart)
    return -ENOMEM;                       /* Einblenden kann scheitern */

/* ... benutzen ... */

iounmap(uart);                            /* beim Entladen wieder freigeben */
```

Four reasons why `ioremap` + `readl`/`writel` are mandatory, not pointer access:

1. **Translation.** `ioremap` creates a valid virtual address that points to the
   physical device page. Only through it is access permitted.
2. **Caching off.** `ioremap` maps the region **uncached** (resp. as device memory).
   If the CPU cached device registers, it would read stale values and writes would arrive
   delayed — fatal for a UART status register.
3. **Ordering/barriers.** `readl()`/`writel()` contain the necessary
   memory barriers so that accesses arrive at the device **in program order**. A
   bare `volatile` access does not guarantee this on weakly ordered architectures.
4. **Portability & checkability.** The `__iomem` tag lets `sparse` check that
   MMIO pointers are not confused with normal pointers.

The access functions (from `linux/io.h`):

| Function | Width | Direction |
|---|---|---|
| `readb/readw/readl` | 8/16/32 bit | register → CPU |
| `writeb/writew/writel` | 8/16/32 bit | CPU → register |

Our UART pulse, correctly formulated for the kernel:

```c
/* uart zeigt per ioremap auf 0x02000008; STAT liegt 4 Byte weiter (0x0200000C). */
static void kp4_putc(void __iomem *uart, char c)
{
    while (readl(uart + 0x04) & 0x1)       /* STAT Bit 0: TX belegt -> warten */
        cpu_relax();
    writel((unsigned char)c, uart + 0x00); /* Byte nach TX (0x02000008) */
}
```

> **Better than raw `ioremap`:** In a `platform_driver` you use
> `devm_platform_ioremap_resource(pdev, 0)`. This reads the address from the Device Tree,
> maps it in **and** frees it automatically on unload
> (`devm_` managed resources — no leak in the error path). See KP4.6.

## KP4.3 Interrupts: `request_irq`, Top and Bottom Half

Polling (like `while (readl...)` above) wastes CPU. Real drivers let themselves be woken by the
device **via interrupt**. The kernel connects an interrupt number with an
**interrupt service routine (ISR)**:

```c
#include <linux/interrupt.h>

static irqreturn_t kp4_isr(int irq, void *dev_id)
{
    struct kp4 *d = dev_id;                /* Kontext, den wir bei request_irq gaben */
    unsigned st = readl(d->regs + 0x04);   /* Statusregister lesen */
    if (!(st & 0x2))                       /* war es gar nicht unser Interrupt? */
        return IRQ_NONE;                   /* -> Kern fragt den nächsten Handler */

    /* kurz: Ursache quittieren, Daten sichern, Rest später erledigen */
    d->last = readl(d->regs + 0x0C) & 0xFF;   /* RX-Byte holen (0x02000014) */
    schedule_work(&d->bh);                 /* schwere Arbeit in die Bottom-Half */
    return IRQ_HANDLED;                    /* "erledigt" */
}

/* ... beim Öffnen/Proben: */
ret = request_irq(d->irq, kp4_isr, 0, "kp4uart", d);
if (ret)
    return ret;                            /* IRQ schon belegt o. Ä. */
/* ... beim Schließen/Entfernen: */
free_irq(d->irq, d);
```

**The ISR rules** (interrupt context — here KP1.9 rule 3 applies most strictly):

- **Never sleep.** No `kmalloc(GFP_KERNEL)`, no `mutex_lock`, no `copy_*_user`,
  no `msleep`. Only `GFP_ATOMIC`, spinlocks, atomic operations.
- **Stay short.** The ISR runs with interrupts (partly) disabled. Anything lengthy
  is moved into a **bottom half**.
- **Acknowledge.** Clear the interrupt cause in the device, otherwise it fires again immediately.
- **`IRQ_HANDLED` vs. `IRQ_NONE`.** With shared interrupts, the ISR must recognize whether
  *its* device was the source, and otherwise return `IRQ_NONE`.

**Top half / bottom half** divides the work:

```mermaid
flowchart LR
    HW["Device raises IRQ"] --> TH["Top half · ISR · short · save cause"]
    TH --> BH["Bottom half · workqueue or tasklet · may take longer"]
    BH --> USR["Data to waiters · wake_up"]
```

| | Top half (ISR) | Bottom half |
|---|---|---|
| When | immediately on the interrupt | shortly after, in a relaxed context |
| Duration | minimal | may take longer |
| Sleep? | **no** | workqueue: yes; tasklet/softirq: no |
| Typical | read status, save byte, acknowledge | process buffer, wake waiters |

Variants of the bottom half: **workqueue** (`schedule_work`, runs in a kernel thread,
may sleep), **tasklet**/**softirq** (faster, but without sleeping), or directly
**threaded IRQ** (`request_threaded_irq` with a short top half and a sleep-capable
thread part).

## KP4.4 GPIO, Platform Devices, and Device Tree Binding

How does the driver know the address `0x02000008` and the IRQ number? It should
**not** hardcode them. Instead, the **Device Tree** describes the hardware (see
S8.8), and a **platform_driver** binds to it.

Excerpt of how our UART would appear in the Device Tree:

```dts
/ {
    soc {
        #address-cells = <1>;
        #size-cells = <1>;
        myuart@2000008 {
            compatible = "nanosipeed,uart0";   /* Schlüssel zum Treiber */
            reg = <0x02000008 0x10>;           /* Basis + Größe -> ioremap */
            interrupts = <3>;                  /* IRQ-Nummer am PLIC */
        };
    };
};
```

The driver registers itself with an **of_match_table**. The kernel calls `kp4_probe`
as soon as it finds a matching `compatible` entry in the Device Tree:

```c
#include <linux/platform_device.h>
#include <linux/of.h>

static const struct of_device_id kp4_of_match[] = {
    { .compatible = "nanosipeed,uart0" },      /* muss zum .dts passen */
    { }                                        /* Abschluss-Nulleintrag */
};
MODULE_DEVICE_TABLE(of, kp4_of_match);

static struct platform_driver kp4_driver = {
    .probe  = kp4_probe,
    .remove = kp4_remove,
    .driver = {
        .name           = "kp4uart",
        .of_match_table = kp4_of_match,
    },
};
module_platform_driver(kp4_driver);            /* ersetzt module_init/exit */
```

This inverts the control: Not the module searches for the hardware, but the kernel
**calls the driver** when the hardware described in the Device Tree is present
("probe"). Address and IRQ the driver then gets from the `platform_device` — not from
hardwired constants.

For simple **GPIO** lines there is the gpiod API
(`devm_gpiod_get`, `gpiod_set_value`, `gpiod_get_value`), which likewise gets its pins from
the Device Tree — the same principle, only for individual lines instead of
register blocks.

## KP4.5 DMA — Very Briefly

For large amounts of data (network, SD), byte-wise `readl` in a loop would be too
slow. **DMA** (Direct Memory Access) lets the hardware itself write into RAM,
while the CPU does something else. The kernel basics in one sentence: You allocate a
DMA-capable buffer (`dma_alloc_coherent`) and give the hardware its **physical
(bus) address**, not the virtual one. After the transfer an **interrupt** reports the
completion (hence the relation to KP4.3). For our small SoC with 8 MB, DMA is
usually overkill — we mention it for completeness; the mechanics are
the same chain of MMIO register setup and IRQ completion.

## KP4.6 Template: UART Driver Skeleton (Conceptual)

This skeleton puts together KP4.2–KP4.4: a `platform_driver` that finds our UART via the
Device Tree, maps in its registers, registers an interrupt, and offers a
`/dev` character device (misc, as in KP3). **It is a template, not a verified
board module** (our Linux uses the SBI console). It shows the *correct structure*.

```c
// SPDX-License-Identifier: GPL-2.0
/* kp4_uart.c — VORLAGE: hardwarenaher Treiber fuer unseren UART (0x02000008).
 * Zeigt ioremap via Device Tree, request_irq, misc-Zeichengeraet.
 * Konzeptionell: nicht als Board-Modul verifiziert (Konsole laeuft ueber SBI).
 */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/of.h>
#include <linux/io.h>
#include <linux/interrupt.h>
#include <linux/miscdevice.h>
#include <linux/uaccess.h>
#include <linux/wait.h>

/* Registeroffsets relativ zur Basis 0x02000008 (siehe Speicherkarte): */
#define R_TX    0x00      /* 0x02000008 schreiben = senden            */
#define R_STAT  0x04      /* 0x0200000C: Bit0 TX belegt, Bit1 RX da    */
#define R_RX    0x0C      /* 0x02000014 lesen = empfangenes Byte       */

struct kp4 {
    void __iomem       *regs;     /* von devm_platform_ioremap_resource */
    int                 irq;
    struct miscdevice   misc;
    wait_queue_head_t   rxq;      /* hier schlafen Leser, bis ein Byte da ist */
    unsigned char       rxbyte;
    bool                have;
};

/* --- Senden mit Busy-Wait (kurz, daher ok im Prozesskontext) --- */
static void kp4_putc(struct kp4 *d, char c)
{
    while (readl(d->regs + R_STAT) & 0x1)   /* TX belegt? warten */
        cpu_relax();
    writel((unsigned char)c, d->regs + R_TX);
}

/* --- Interrupt: Byte sichern und Leser wecken (Top-Half genuegt hier) --- */
static irqreturn_t kp4_isr(int irq, void *dev_id)
{
    struct kp4 *d = dev_id;
    if (!(readl(d->regs + R_STAT) & 0x2))   /* kein RX-Byte -> nicht wir */
        return IRQ_NONE;
    d->rxbyte = readl(d->regs + R_RX) & 0xFF;
    d->have = true;
    wake_up_interruptible(&d->rxq);         /* wartenden read() wecken */
    return IRQ_HANDLED;
}

/* --- /dev: write sendet, read liefert ein empfangenes Byte --- */
static ssize_t kp4_write(struct file *f, const char __user *buf,
                         size_t len, loff_t *off)
{
    struct kp4 *d = container_of(f->private_data, struct kp4, misc);
    size_t i;
    char c;
    for (i = 0; i < len; i++) {
        if (copy_from_user(&c, buf + i, 1))   /* Nutzerpuffer sicher lesen */
            return -EFAULT;
        kp4_putc(d, c);
    }
    return len;
}

static ssize_t kp4_read(struct file *f, char __user *buf, size_t len, loff_t *off)
{
    struct kp4 *d = container_of(f->private_data, struct kp4, misc);
    if (len < 1)
        return 0;
    /* schlafen, bis die ISR ein Byte geliefert hat (Prozesskontext -> erlaubt) */
    if (wait_event_interruptible(d->rxq, d->have))
        return -ERESTARTSYS;                 /* durch Signal unterbrochen */
    d->have = false;
    if (copy_to_user(buf, &d->rxbyte, 1))    /* Byte in den Nutzerraum */
        return -EFAULT;
    return 1;
}

static const struct file_operations kp4_fops = {
    .owner = THIS_MODULE,
    .read  = kp4_read,
    .write = kp4_write,
    .llseek = noop_llseek,
};

static int kp4_probe(struct platform_device *pdev)
{
    struct kp4 *d;
    int ret;

    d = devm_kzalloc(&pdev->dev, sizeof(*d), GFP_KERNEL);  /* auto-frei bei remove */
    if (!d)
        return -ENOMEM;

    d->regs = devm_platform_ioremap_resource(pdev, 0);     /* Adresse aus dem DT */
    if (IS_ERR(d->regs))
        return PTR_ERR(d->regs);

    d->irq = platform_get_irq(pdev, 0);                    /* IRQ aus dem DT */
    if (d->irq < 0)
        return d->irq;

    init_waitqueue_head(&d->rxq);
    ret = devm_request_irq(&pdev->dev, d->irq, kp4_isr, 0, "kp4uart", d);
    if (ret)
        return ret;

    d->misc.minor = MISC_DYNAMIC_MINOR;
    d->misc.name  = "kp4uart";                             /* -> /dev/kp4uart */
    d->misc.fops  = &kp4_fops;
    d->misc.mode  = 0666;
    ret = misc_register(&d->misc);
    if (ret)
        return ret;

    platform_set_drvdata(pdev, d);
    dev_info(&pdev->dev, "kp4uart: bereit, /dev/kp4uart\n");
    return 0;
}

static int kp4_remove(struct platform_device *pdev)
{
    struct kp4 *d = platform_get_drvdata(pdev);
    misc_deregister(&d->misc);                 /* devm_* (Speicher, IRQ) räumt der Kern */
    return 0;
}

static const struct of_device_id kp4_of_match[] = {
    { .compatible = "nanosipeed,uart0" },
    { }
};
MODULE_DEVICE_TABLE(of, kp4_of_match);

static struct platform_driver kp4_driver = {
    .probe  = kp4_probe,
    .remove = kp4_remove,
    .driver = {
        .name           = "kp4uart",
        .of_match_table = kp4_of_match,
    },
};
module_platform_driver(kp4_driver);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("VORLAGE: UART-Treiber fuer den NanoSipeed-RISC-V (KP4)");
MODULE_VERSION("1.0");
```

What this skeleton exemplarily shows:

- **`devm_*` managed resources** (`devm_kzalloc`, `devm_platform_ioremap_resource`,
  `devm_request_irq`): The kernel frees them automatically on `remove` or in the error path
  — no manual unwinding, no leak.
- **Separation of process/interrupt context:** `read` **may sleep**
  (`wait_event_interruptible`), the **ISR may not** — it only wakes the reader.
- **`container_of`** (from KP1) retrieves from `file->private_data` (which misc sets to
  `&d->misc`) the whole driver structure.
- **Binding via the Device Tree**, not via hardcoded addresses — address and IRQ
  come from `reg`/`interrupts`.

## KP4.7 Common Mistakes

| Symptom | Cause / Solution |
|---|---|
| Oops on the first register access | bare pointer instead of `ioremap`/`readl` → map in MMIO |
| read status values "hang" | region mapped cached → always `ioremap` (uncached) + `readl` |
| `request_irq` returns `-EBUSY` | IRQ already taken / wrong number → check DT `interrupts` |
| system freezes on an interrupt | cause not acknowledged in the ISR → interrupt fires endlessly |
| "scheduling while atomic" / Oops in ISR | slept in the ISR (`kmalloc`, `mutex`, `copy_*_user`) → move into bottom half |
| `probe` is never called | `compatible` in `.dts` and `of_match_table` do not match |
| leak after `rmmod` | `ioremap`/`request_irq` without a matching counterpart → use `devm_*` |

## KP4.8 Summary

- Physical device addresses (`0x02000008` …) need in the kernel **`ioremap`** +
  **`readl`/`writel`** — because of translation, disabled cache, and barriers. Bare
  pointers like bare metal **do not** work.
- **Interrupts** are registered with `request_irq`; the **ISR (top half)** stays short
  and never sleeps, heavy work goes into the **bottom half** (workqueue/tasklet/
  threaded IRQ).
- **Device Tree + `platform_driver`** supply address and IRQ, instead of
  hardcoding them; the kernel calls `probe` when the described hardware is present.
- **`devm_*` functions** free resources automatically — the cleanest error path.
- The UART skeleton in KP4.6 is a **template**: correct structure for our hardware, but
  not verified as a board module (the console runs over the SBI).

With this the KP series concludes: KP1 (fundamentals), KP2 (modules), KP3 (character devices), KP4
(hardware). From the software `hello` to the driver skeleton for our own
memory-mapped peripheral, the path from the self-built processor to a real
Linux driver is thus shown end to end.
