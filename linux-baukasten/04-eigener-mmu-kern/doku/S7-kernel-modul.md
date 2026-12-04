# S7 – Kernel-Modul kompilieren (Schritt für Schritt)

Ein **Kernel-Modul** ist Code, der *im* Betriebssystemkern läuft und zur Laufzeit
nachgeladen werden kann – ohne Neustart. Treiber für neue Hardware sind der
klassische Fall: Genau so würde man später z. B. unser CAN- oder W5500-Interface
unter Linux ansprechbar machen. Dieses Kapitel baut ein **vollständiges, lauffähiges
Modul** und erklärt jeden Schritt. Das komplette Begleitmaterial liegt im Projekt
unter `linux-baukasten/05-kernel-modul/` und lässt sich **hier direkt nachbauen**.

> **Zwei Wege zum Üben:** (1) gegen den **Host-Kernel** eures PCs – schnell, sofort
> ladbar, ideal zum Lernen; (2) als **Cross-Build** für den eigenen RISC-V-Kernel.
> Wir zeigen beides. Fangt mit dem Host-Weg an.

## S7.1 Modul vs. eingebauter Code

Der Kernel kann Funktionen auf zwei Arten enthalten:

```mermaid
flowchart LR
    SRC["Treiber-Quelltext"] --> B{"Kconfig"}
    B -->|"= y"| IN["fest eingebaut<br/>(im vmlinux/Image)"]
    B -->|"= m"| MOD["Modul (.ko)<br/>zur Laufzeit ladbar"]
    MOD -->|"insmod/modprobe"| RUN["läuft im Kernelraum"]
    RUN -->|"rmmod"| OUT["entladen"]
```

**Vorteile von Modulen:** kein Neustart, kleinerer Grundkernel, man lädt nur, was
die Hardware braucht. **Preis:** Ein Modul läuft mit vollen Kernelrechten – ein
Fehler kann das ganze System reißen (kein Speicherschutz wie bei Nutzerprogrammen).

## S7.2 Anatomie eines Moduls

Jedes Modul hat mindestens einen **Einstieg** und einen **Ausstieg** und meldet
Lizenz/Autor. Das kleinste denkbare Modul:

```c
#include <linux/module.h>
#include <linux/init.h>

static int __init hello_init(void) { pr_info("hallo\n"); return 0; }
static void __exit hello_exit(void) { pr_info("tschuess\n"); }

module_init(hello_init);
module_exit(hello_exit);
MODULE_LICENSE("GPL");
```

Wichtige Unterschiede zu „normalem" C:
- **Keine libc.** Es gibt `printk`/`pr_info` statt `printf`, `kmalloc` statt
  `malloc`, `copy_to_user`/`copy_from_user` statt direktem Pointer-Zugriff auf
  Nutzerspeicher.
- **`__init`/`__exit`** markieren Funktionen, deren Speicher nach Gebrauch
  freigegeben werden darf.
- **Rückgabewert von `*_init`:** `0` = Erfolg, negativ = Fehlercode (`-ENOMEM` …).
- **`MODULE_LICENSE`** ist Pflicht; ohne GPL-kompatible Lizenz „verunreinigt" das
  Modul den Kernel (Tainted) und viele Symbole sind gesperrt.

## S7.3 Unser Beispiel: ein Zeichengerät `/dev/nanosipeed`

Das Begleitmodul `hello_nanosipeed.c` ist bewusst **realistisch** und zeigt die
Bausteine, die fast jeder Treiber braucht:

| Baustein | wofür |
|---|---|
| `miscdevice` | legt automatisch `/dev/nanosipeed` an (einfachste Art eines Zeichengeräts) |
| `file_operations` | `.read`/`.write` – was bei `cat`/`echo` passiert |
| `copy_to_user`/`copy_from_user` | sicherer Datenaustausch mit dem Nutzerraum |
| `module_param` | Parameter beim Laden: `insmod … name=Mammut` |
| `atomic_t` + sysfs | ein Zähler, sichtbar unter `/sys/class/misc/nanosipeed/reads` |

Der Lesepfad im Kern (gekürzt):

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

Der Schreibpfad nimmt Text entgegen und protokolliert ihn ins Kernel-Log:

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

> **Sicherheitsregel #1 im Kernel:** Nutzerraum-Zeiger (`__user`) *nie* direkt
> dereferenzieren. Immer `copy_to_user`/`copy_from_user` – sie prüfen Gültigkeit und
> fangen Seitenfehler ab. Ein direkter Zugriff wäre eine Sicherheitslücke und kann
> den Kernel abstürzen lassen.

## S7.4 Das Makefile (Kbuild)

Module werden **nicht** mit einem normalen `gcc`-Aufruf gebaut, sondern vom
**Kbuild**-System des Kernels. Das Makefile ist deshalb erstaunlich kurz:

```make
obj-m += hello_nanosipeed.o                 # "baue dieses Modul"

KDIR ?= /lib/modules/$(shell uname -r)/build   # Kernel-Baum (Host)
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules      # Kbuild im Kernel-Baum, Module hier
clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
```

Das Prinzip: `make -C $(KDIR)` wechselt in den Kernel-Baum (dort stehen Regeln und
Header), `M=$(PWD)` sagt „die Modulquellen liegen aber hier". Ergebnis ist eine
Datei `hello_nanosipeed.ko` (**k**ernel **o**bject).

```mermaid
flowchart LR
    C["hello_nanosipeed.c"] --> KB["Kbuild im Kernel-Baum<br/>(KDIR, Header, Regeln)"]
    KB --> O["hello_nanosipeed.o"]
    O --> MP["modpost:<br/>.mod.c, Module.symvers,<br/>vermagic"]
    MP --> KO["hello_nanosipeed.ko"]
```

Der **vermagic**-String (Kernelversion, SMP, Compiler) wird dabei eingebacken.
Passt er nicht exakt zum laufenden Kernel, verweigert `insmod` das Laden – das
verhindert, dass inkompatible Module den Kernel beschädigen.

## S7.5 Voraussetzungen

Für den **Host-Build** braucht man die Kernel-Header des laufenden Kernels:

```bash
# Debian/Ubuntu:
sudo apt install build-essential linux-headers-$(uname -r)
```

Prüfen, ob der Kernel-Baum da ist:

```bash
ls -d /lib/modules/$(uname -r)/build      # muss existieren
```

## S7.6 Bauen, laden, benutzen (Host)

```bash
cd linux-baukasten/05-kernel-modul
./build.sh                                 # oder einfach: make
```

Erfolgreicher Build endet mit einer `hello_nanosipeed.ko`. `modinfo` zeigt die
Metadaten:

```
$ modinfo hello_nanosipeed.ko
version:        1.0
description:    Beispiel-Zeichengeraet fuer den NanoSipeed-RISC-V
author:         Mammut
license:        GPL
parm:           name:Name in der Begruessung (Standard: Welt) (charp)
vermagic:       7.0.0-... SMP preempt mod_unload modversions
```

Laden und ausprobieren:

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
    participant U as Shell (Nutzerraum)
    participant K as Kernel-Modul
    U->>K: insmod (name=Mammut) -> ns_init(): misc_register
    U->>K: cat /dev/nanosipeed -> ns_read(): copy_to_user
    U->>K: echo ... > /dev/nanosipeed -> ns_write(): copy_from_user + pr_info
    U->>K: rmmod -> ns_exit(): misc_deregister
```

## S7.7 Werkzeuge rund um Module

| Befehl | Zweck |
|---|---|
| `insmod datei.ko` | genau diese Datei laden |
| `modprobe name` | Modul **samt Abhängigkeiten** laden (aus `/lib/modules`) |
| `rmmod name` | entladen |
| `lsmod` | geladene Module + Benutzerzähler auflisten |
| `modinfo datei.ko` | Metadaten (Autor, Parameter, vermagic) |
| `dmesg` / `journalctl -k` | Kernel-Logmeldungen (`pr_info` landet hier) |

## S7.8 Cross-Build für den eigenen RISC-V-Kernel

Damit das Modul auf **unserem** RISC-V unter Linux läuft, muss es gegen **dessen**
Kernel-Baum und mit dem **RISC-V-Compiler** gebaut werden – nicht gegen den Host.
Dafür übergibt man `ARCH`, `CROSS_COMPILE` und `KDIR`:

```bash
cd linux-baukasten/05-kernel-modul
./build.sh cross
#   entspricht:
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
     KDIR=../04-eigener-mmu-kern/linux/linux-src
```

Voraussetzung: Der eigene Kernel wurde einmal konfiguriert und gebaut (Kapitel 19
und S5), sodass `KDIR` die passenden Header und `Module.symvers` enthält. Wichtig:
**dieselbe Kernelversion und -konfiguration** wie das laufende Image – sonst
scheitert das Laden am vermagic.

```mermaid
flowchart LR
    SRC["hello_nanosipeed.c"] --> X["Kbuild<br/>ARCH=riscv<br/>riscv64-linux-gnu-"]
    X --> KO["hello_nanosipeed.ko<br/>(RISC-V-Objektcode)"]
    KO --> FS["ins Root-FS kopieren"]
    FS --> BRD["Board: insmod auf dem<br/>eigenen RISC-V-Linux"]
```

Die fertige `.ko` kommt ins RISC-V-Root-Dateisystem (z. B. ins Initramfs oder auf
die SD-Karte, die wir in E3/S-Kapiteln mounten) und wird dort mit `insmod` geladen.

## S7.9 Von hier zum echten Hardware-Treiber

Unser Beispiel erfindet sein „Gerät" nur in Software. Ein echter Treiber für unsere
Peripherie würde dieselbe Struktur nutzen und zusätzlich:

1. die memory-mapped Register per **`ioremap()`** in den Kerneladressraum legen
   (statt wie bare-metal direkt `*(volatile unsigned*)0x02005000`),
2. mit `readl()`/`writel()` auf die Register zugreifen,
3. einen **Interrupt** via `request_irq()` am PLIC registrieren,
4. sich übers **Device Tree** (unsere `eigenkern.dts`) an die Hardware binden
   (`platform_driver`, `of_match_table`).

So würde aus dem Bare-Metal-Treiber `web_demo.c` ein sauberer Linux-Netzwerktreiber.
Das ist der nächste logische Schritt – und genau deshalb ist das Verständnis von
Kernel-Modulen das Bindeglied zwischen „eigener Prozessor" und „richtiges Linux".

## S7.10 Häufige Fehler

| Symptom | Ursache / Lösung |
|---|---|
| `insmod: ERROR … Invalid module format` | vermagic passt nicht → gegen den **laufenden** Kernel neu bauen |
| `make: *** /lib/modules/.../build: Datei nicht gefunden` | Kernel-Header fehlen → `linux-headers-$(uname -r)` installieren |
| Modul lädt, `/dev/nanosipeed` fehlt | `misc_register` schlug fehl → `dmesg` lesen |
| `rmmod: … Module is in use` | noch ein `cat`/offener Dateideskriptor → schließen |
| „Tainting kernel" im Log | `MODULE_LICENSE("GPL")` vergessen |
| `copy_to_user` gibt ≠ 0 zurück | ungültiger Nutzerzeiger → als `-EFAULT` behandeln |

## S7.11 Zusammenfassung

- Ein **Modul (`.ko`)** ist zur Laufzeit ladbarer Kernelcode mit `module_init`/
  `module_exit` und Pflicht-Lizenz.
- Gebaut wird mit **Kbuild** (`obj-m`, `make -C $(KDIR) M=$(PWD) modules`), nicht
  mit nacktem `gcc`; der **vermagic** bindet es an eine Kernelversion.
- Unser **`hello_nanosipeed`** zeigt ein echtes Zeichengerät mit `read`/`write`,
  `copy_*_user`, Modulparameter und sysfs – gegen den Host-Kernel **verifiziert
  gebaut**.
- Der **Cross-Build** (`ARCH=riscv`, `riscv64-linux-gnu-`) erzeugt dasselbe Modul
  für den eigenen RISC-V.
- Der Weg zum echten Treiber führt über `ioremap`, `request_irq` und das Device
  Tree – dieselben Register, die wir bare-metal schon beherrschen.
