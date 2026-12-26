# KP4 — Hardwarenahe Kernel-Treiber

In KP3 war unser „Gerät" reine Software. Jetzt sprechen wir **echte Hardware** an:
memory-mapped Register per `ioremap`, Interrupts per `request_irq`, und wir binden den
Treiber übers **Device Tree** an die Hardware. Das ist der Schritt, den S7.9 angekündigt
hat — vom Software-Spielzeug zum richtigen Linux-Treiber. Als durchgehendes Beispiel
dient **unser eigener UART** bei `0x02000008`, den wir bare-metal längst beherrschen.

> **Ehrliche Einordnung:** Alle `ioremap`/`request_irq`-Mechanismen hier sind echte
> Kernel-6.6-API und am Host-Build überprüfbar. Der **UART-Treiber in KP4.6 ist
> konzeptionell/Vorlage**: Er zeigt die korrekte Struktur für unsere Hardware, ist aber
> nicht als fertig lauffähiges Board-Modul verifiziert (unser Linux nutzt die Konsole
> über die SBI, nicht über einen eigenen UART-Treiber — siehe S8.9). Die MMIO- und
> IRQ-Bausteine selbst sind korrekt und am Board grundsätzlich gültig.

## KP4.1 Unsere Hardware aus Kern-Sicht

Bare-metal (z. B. `board_boot.c`) greifen wir direkt auf feste physische Adressen zu.
Das ist die Speicherkarte unseres SoC:

| Peripherie | physische Adresse | Register |
|---|---|---|
| UART Senden (TX/DATA) | `0x02000008` | Byte schreiben = senden |
| UART Status (STAT) | `0x0200000C` | Bit 0 = TX belegt, Bit 1 = RX-Byte da |
| UART Empfangen (RX) | `0x02000014` | Byte lesen (`& 0xFF`) |
| CLINT (Timer) | `0x02010000` | `mtime`/`mtimecmp` |
| SD-Controller | `0x02004000` | Blockzugriff |
| SDRAM | `0x80000000` | 8 MB Hauptspeicher |

Bare-metal funktioniert das so (aus unserem `boot_mp.c`, hier nur zur Erinnerung):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT & 1u){} UART_TX = (unsigned char)c; }
```

Unter Linux geht genau das **nicht mehr** — und KP4.2 erklärt, warum.

## KP4.2 MMIO: warum nicht einfach ein Zeiger

Im Linux-Kern ist **Paging aktiv** (unsere Sv32-MMU). Die Zahl `0x02000008` ist eine
*physische* Adresse; der Kern arbeitet aber mit *virtuellen*. Ein
`*(volatile unsigned*)0x02000008` im Kern trifft entweder eine ungemappte Adresse
(Oops) oder zufällig etwas ganz anderes. Deshalb muss man physische Geräteadressen erst
**in den Kernadressraum einblenden** — das macht `ioremap`:

```c
#include <linux/io.h>

void __iomem *uart;                       /* __iomem: "zeigt auf Geraeteregister" */

uart = ioremap(0x02000008, 0x10);         /* 16 Byte ab TX einblenden */
if (!uart)
    return -ENOMEM;                       /* Einblenden kann scheitern */

/* ... benutzen ... */

iounmap(uart);                            /* beim Entladen wieder freigeben */
```

Vier Gründe, warum `ioremap` + `readl`/`writel` Pflicht sind, nicht Zeiger-Zugriff:

1. **Übersetzung.** `ioremap` legt eine gültige virtuelle Adresse an, die auf die
   physische Geräteseite zeigt. Erst darüber ist der Zugriff erlaubt.
2. **Caching aus.** `ioremap` mappt den Bereich **uncached** (bzw. device memory).
   Würde die CPU Geräteregister cachen, läse sie alte Werte und Schreibvorgänge kämen
   verzögert — bei einem UART-Statusregister fatal.
3. **Reihenfolge/Barrieren.** `readl()`/`writel()` enthalten die nötigen
   Speicherbarrieren, damit Zugriffe **in Programmreihenfolge** am Gerät ankommen. Ein
   nackter `volatile`-Zugriff garantiert das auf schwach geordneten Architekturen
   nicht.
4. **Portabilität & Prüfbarkeit.** Das `__iomem`-Tag lässt `sparse` prüfen, dass
   MMIO-Zeiger nicht mit normalen Zeigern verwechselt werden.

Die Zugriffsfunktionen (aus `linux/io.h`):

| Funktion | Breite | Richtung |
|---|---|---|
| `readb/readw/readl` | 8/16/32 Bit | Register → CPU |
| `writeb/writew/writel` | 8/16/32 Bit | CPU → Register |

Unser UART-Puls, korrekt für den Kern formuliert:

```c
/* uart zeigt per ioremap auf 0x02000008; STAT liegt 4 Byte weiter (0x0200000C). */
static void kp4_putc(void __iomem *uart, char c)
{
    while (readl(uart + 0x04) & 0x1)       /* STAT Bit 0: TX belegt -> warten */
        cpu_relax();
    writel((unsigned char)c, uart + 0x00); /* Byte nach TX (0x02000008) */
}
```

> **Besser als rohes `ioremap`:** In einem `platform_driver` nimmt man
> `devm_platform_ioremap_resource(pdev, 0)`. Das liest die Adresse aus dem Device Tree,
> blendet sie ein **und** gibt sie beim Entladen automatisch wieder frei
> (`devm_`-Managed Resources — kein Leak im Fehlerpfad). Siehe KP4.6.

## KP4.3 Interrupts: `request_irq`, Top- und Bottom-Half

Polling (wie oben `while (readl...)`) verschwendet CPU. Echte Treiber lassen sich vom
Gerät **per Interrupt** wecken. Der Kern verbindet eine Interrupt-Nummer mit einer
**Interrupt-Service-Routine (ISR)**:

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

**Die ISR-Regeln** (Interrupt-Kontext — hier gilt KP1.9 Regel 3 am härtesten):

- **Nie schlafen.** Kein `kmalloc(GFP_KERNEL)`, kein `mutex_lock`, kein `copy_*_user`,
  kein `msleep`. Nur `GFP_ATOMIC`, Spinlocks, atomare Operationen.
- **Kurz bleiben.** Die ISR läuft mit (teils) gesperrten Interrupts. Alles Langwierige
  wird in eine **Bottom-Half** verschoben.
- **Quittieren.** Die Interrupt-Ursache im Gerät löschen, sonst feuert er sofort wieder.
- **`IRQ_HANDLED` vs. `IRQ_NONE`.** Bei geteilten Interrupts muss die ISR erkennen, ob
  *ihr* Gerät die Quelle war, und sonst `IRQ_NONE` liefern.

**Top-Half / Bottom-Half** teilt die Arbeit:

```mermaid
flowchart LR
    HW["Geraet loest IRQ aus"] --> TH["Top-Half · ISR · kurz · Ursache sichern"]
    TH --> BH["Bottom-Half · workqueue oder tasklet · darf laenger"]
    BH --> USR["Daten an Wartende · wake_up"]
```

| | Top-Half (ISR) | Bottom-Half |
|---|---|---|
| Wann | sofort beim Interrupt | kurz danach, entspannter Kontext |
| Dauer | minimal | darf länger |
| Schlafen? | **nein** | workqueue: ja; tasklet/softirq: nein |
| Typisch | Status lesen, Byte sichern, quittieren | Puffer verarbeiten, Wartende wecken |

Varianten der Bottom-Half: **workqueue** (`schedule_work`, läuft in einem Kernel-Thread,
darf schlafen), **tasklet**/**softirq** (schneller, aber ohne Schlafen), oder gleich
**threaded IRQ** (`request_threaded_irq` mit kurzer Top-Half und schlaffähigem
Thread-Teil).

## KP4.4 GPIO, Platform-Devices und Device-Tree-Bindung

Woher kennt der Treiber die Adresse `0x02000008` und die IRQ-Nummer? Er soll sie
**nicht** hartkodieren. Stattdessen beschreibt das **Device Tree** die Hardware (siehe
S8.8), und ein **platform_driver** bindet sich daran.

Auszug, wie unser UART im Device Tree stünde:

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

Der Treiber meldet sich mit einer **of_match_table** an. Der Kern ruft `kp4_probe`
auf, sobald er im Device Tree einen passenden `compatible`-Eintrag findet:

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

So dreht sich die Kontrolle um: Nicht das Modul sucht die Hardware, sondern der Kern
**ruft den Treiber**, wenn die im Device Tree beschriebene Hardware vorhanden ist
(„probe"). Adresse und IRQ holt der Treiber dann aus dem `platform_device` — nicht aus
fest verdrahteten Konstanten.

Für einfache **GPIO**-Leitungen gibt es die gpiod-API
(`devm_gpiod_get`, `gpiod_set_value`, `gpiod_get_value`), die ebenfalls ihre Pins aus
dem Device Tree bezieht — dasselbe Prinzip, nur für einzelne Leitungen statt
Registerblöcke.

## KP4.5 DMA — ganz kurz

Für große Datenmengen (Netzwerk, SD) wäre byteweises `readl` in einer Schleife zu
langsam. **DMA** (Direct Memory Access) lässt die Hardware selbst in den RAM schreiben,
während die CPU anderes tut. Die Kern-Grundlagen in einem Satz: Man belegt einen
DMA-tauglichen Puffer (`dma_alloc_coherent`) und gibt der Hardware dessen **physische
(Bus-)Adresse**, nicht die virtuelle. Nach dem Transfer meldet ein **Interrupt** die
Fertigstellung (daher der Bezug zu KP4.3). Für unseren kleinen SoC mit 8 MB ist DMA
meist überdimensioniert — wir nennen es der Vollständigkeit halber; die Mechanik ist
dieselbe Kette aus MMIO-Register-Setup und IRQ-Abschluss.

## KP4.6 Vorlage: UART-Treiber-Gerüst (konzeptionell)

Dieses Gerüst fügt KP4.2–KP4.4 zusammen: ein `platform_driver`, der unseren UART per
Device Tree findet, seine Register einblendet, einen Interrupt registriert und ein
`/dev`-Zeichengerät (misc, wie in KP3) anbietet. **Es ist Vorlage, nicht verifiziertes
Board-Modul** (unser Linux nutzt die SBI-Konsole). Es zeigt die *richtige Struktur*.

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

Was dieses Gerüst mustergültig zeigt:

- **`devm_*`-Managed Resources** (`devm_kzalloc`, `devm_platform_ioremap_resource`,
  `devm_request_irq`): Der Kern gibt sie bei `remove` oder im Fehlerpfad automatisch
  frei — kein manuelles Rückabwickeln, kein Leak.
- **Trennung Prozess-/Interrupt-Kontext:** `read` **darf schlafen**
  (`wait_event_interruptible`), die **ISR darf nicht** — sie weckt den Leser nur.
- **`container_of`** (aus KP1) holt aus `file->private_data` (das misc auf
  `&d->misc` setzt) die ganze Treiberstruktur zurück.
- **Bindung übers Device Tree**, nicht über hartkodierte Adressen — Adresse und IRQ
  kommen aus `reg`/`interrupts`.

## KP4.7 Häufige Fehler

| Symptom | Ursache / Lösung |
|---|---|
| Oops beim ersten Registerzugriff | nackter Zeiger statt `ioremap`/`readl` → MMIO einblenden |
| gelesene Statuswerte „hängen" | Bereich cached gemappt → immer `ioremap` (uncached) + `readl` |
| `request_irq` gibt `-EBUSY` | IRQ schon belegt / falsche Nummer → DT-`interrupts` prüfen |
| System friert bei Interrupt ein | Ursache in der ISR nicht quittiert → Interrupt feuert endlos |
| „scheduling while atomic" / Oops in ISR | in der ISR geschlafen (`kmalloc`, `mutex`, `copy_*_user`) → in Bottom-Half verlagern |
| `probe` wird nie gerufen | `compatible` in `.dts` und `of_match_table` stimmen nicht überein |
| Leak nach `rmmod` | `ioremap`/`request_irq` ohne passendes Gegenstück → `devm_*` nutzen |

## KP4.8 Zusammenfassung

- Physische Geräteadressen (`0x02000008` …) brauchen im Kern **`ioremap`** +
  **`readl`/`writel`** — wegen Übersetzung, deaktiviertem Cache und Barrieren. Nackte
  Zeiger wie bare-metal gehen **nicht**.
- **Interrupts** registriert man mit `request_irq`; die **ISR (Top-Half)** bleibt kurz
  und schläft nie, schwere Arbeit geht in die **Bottom-Half** (workqueue/tasklet/
  threaded IRQ).
- **Device Tree + `platform_driver`** liefern Adresse und IRQ, statt sie
  hartzukodieren; der Kern ruft `probe`, wenn die beschriebene Hardware da ist.
- **`devm_*`-Funktionen** geben Ressourcen automatisch frei — der sauberste Fehlerpfad.
- Das UART-Gerüst in KP4.6 ist **Vorlage**: korrekte Struktur für unsere Hardware, aber
  nicht als Board-Modul verifiziert (Konsole läuft über die SBI).

Damit schließt die KP-Reihe: KP1 (Grundlagen), KP2 (Module), KP3 (Zeichengeräte), KP4
(Hardware). Vom Software-`hello` bis zum Treibergerüst für unsere eigene
memory-mapped Peripherie ist der Weg vom selbst gebauten Prozessor zum richtigen
Linux-Treiber damit durchgängig gezeigt.
