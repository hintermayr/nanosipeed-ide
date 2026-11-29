# KP2 — Kernel-Module programmieren

KP1 hat die Spielregeln geklärt. Jetzt schreiben wir **selbst** Module und bauen sie —
erst gegen den Host-Kernel (schnell, sofort ladbar), dann als Cross-Build für unseren
RISC-V. Kapitel **S7** hat das erste Modul (`hello_nanosipeed`) und das Kbuild-Prinzip
bereits vorgestellt; KP2 **vertieft** die Mechanik, die S7 nur streift: die genaue
Anatomie von `module_init`/`module_exit`, die `printk`-Loglevel, **alle**
`module_param`-Varianten, mehrdateilige Module, `EXPORT_SYMBOL`, sauberes Aufräumen im
Fehlerpfad und der `vermagic`. Wir duplizieren S7 nicht, sondern gehen tiefer.

> **Verifiziert:** Das Begleitmodul `hello_nanosipeed.c`
> (`linux-baukasten/05-kernel-modul/`) ist **gegen den Host-Kernel gebaut und geladen**
> worden. Das in KP2.5 gezeigte Zähler-Modul `kp2_counter.c` ist nach demselben
> Muster gebaut und ist zum Selbst-Nachbauen gedacht.

## KP2.1 Das Skelett genau erklärt

Ein Modul braucht mindestens einen Einstieg, einen Ausstieg und eine Lizenz. S7 zeigt
die Kurzform — hier jede Zeile mit Begründung:

```c
#include <linux/module.h>    /* module_init, module_exit, MODULE_* */
#include <linux/kernel.h>    /* pr_info & Co. */
#include <linux/init.h>      /* __init, __exit */

static int __init mein_init(void)      /* __init: Code-Abschnitt, der nach dem
                                          Laden freigegeben werden darf */
{
    pr_info("mein_modul: geladen\n");
    return 0;                          /* 0 = Erfolg; negativ = Ladeabbruch */
}

static void __exit mein_exit(void)     /* __exit: nur bei entladbaren Modulen nötig */
{
    pr_info("mein_modul: entladen\n");
}

module_init(mein_init);   /* registriert mein_init als Einstieg */
module_exit(mein_exit);   /* registriert mein_exit als Ausstieg */

MODULE_LICENSE("GPL");                 /* Pflicht — sonst "tainted" Kernel */
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Minimalmodul fuer KP2");
MODULE_VERSION("1.0");
```

Worauf es ankommt — über S7 hinaus:

- **Rückgabe von `*_init`:** Exakt `0` heißt Erfolg. Jeder **negative** Wert
  (`-ENOMEM`, `-ENODEV` …) sagt dem Kern „Laden abbrechen", und das Modul landet
  *nicht* in `lsmod`. Ein positiver Rückgabewert ist ein Bug (wird als Erfolg
  missdeutet).
- **`__init`/`__exit`** sind Platzierungshinweise für den Linker: `__init`-Code kommt
  in einen eigenen Abschnitt, der nach dem Laden freigegeben wird (spart RAM —
  relevant bei unseren 8 MB). `__exit`-Code wird weggelassen, wenn das Modul fest
  eingebaut wird (dann gibt es kein Entladen).
- **`static`** bei beiden Funktionen: Modulfunktionen sollen **keine** globalen
  Symbole exportieren, außer man will es ausdrücklich (`EXPORT_SYMBOL`, KP2.7).
- **`MODULE_LICENSE`** ist nicht Deko: Ohne GPL-kompatible Lizenz setzt der Kern das
  **Taint-Flag** und sperrt viele nur für GPL-Module sichtbare Symbole.

## KP2.2 `printk` und die Loglevel

`printk` ist das `printf` des Kerns — aber mit einer **Dringlichkeitsstufe** davor. Die
Komfortmakros `pr_*` setzen diese Stufe automatisch:

| Makro | Level | KERN-Konstante | Wofür |
|---|---|---|---|
| `pr_emerg` | 0 | `KERN_EMERG` | System unbenutzbar |
| `pr_alert` | 1 | `KERN_ALERT` | sofort handeln |
| `pr_crit` | 2 | `KERN_CRIT` | kritisch |
| `pr_err` | 3 | `KERN_ERR` | Fehler (z. B. Registrierung schlug fehl) |
| `pr_warn` | 4 | `KERN_WARNING` | Warnung |
| `pr_notice` | 5 | `KERN_NOTICE` | bemerkenswert |
| `pr_info` | 6 | `KERN_INFO` | normale Info (Laden/Entladen) |
| `pr_debug` | 7 | `KERN_DEBUG` | nur mit DEBUG/dynamic-debug |

```c
pr_info("wert = %d, zeiger = %p\n", 42, ptr);
pr_err("konnte nicht anlegen: %d\n", -ENOMEM);
```

Wichtige Unterschiede zu `printf`:

- **Kein `%f`** (kein Fließkomma im Kern — siehe KP1).
- Format `%pK`/`%p` gibt Zeiger ggf. **gehasht** aus (Sicherheit — echte Kernadressen
  werden nicht an den Nutzer verraten).
- Ausgaben landen im **Ringpuffer**, lesbar mit `dmesg` oder `journalctl -k`. Auf
  unserem Board erscheint `dmesg` über die SBI-Konsole (`earlycon=sbi console=hvc0`)
  am UART — also am seriellen Terminal des PCs.
- Ein `\n` am Ende sorgt dafür, dass die Zeile sofort ausgegeben wird;
  ohne Zeilenumbruch sammelt der Kern Teilstücke bis zum nächsten `\n`.

Für Treiber mit `struct device` nimmt man besser `dev_info(dev, ...)` /
`dev_err(dev, ...)`: sie stellen automatisch Treiber- und Gerätename voran — das zeigt
KP4.

## KP2.3 Modul-Parameter (`module_param`)

Parameter machen ein Modul beim Laden konfigurierbar (`insmod modul.ko name=Mammut`).
S7 zeigt nur `charp`. Hier die **ganze** Familie:

```c
#include <linux/moduleparam.h>

static int      intervall = 100;             /* Ganzzahl */
static char    *name      = "Welt";          /* Zeichenkette */
static bool     laut      = false;           /* Schalter */
static int      werte[4];                     /* Feld */
static int      werte_n;                      /* tatsächliche Anzahl */

module_param(intervall, int,  0644);         /* Typ int,  Rechte rw-r--r-- */
module_param(name,      charp, 0444);        /* Typ charp, Rechte r--r--r-- */
module_param(laut,      bool, 0644);
module_param_array(werte, int, &werte_n, 0444);

MODULE_PARM_DESC(intervall, "Messintervall in ms (Standard 100)");
MODULE_PARM_DESC(name,      "Name in der Begruessung");
MODULE_PARM_DESC(laut,      "ausfuehrliche Logausgabe");
MODULE_PARM_DESC(werte,     "bis zu 4 Startwerte");
```

| Typ | C-Typ | Beispiel beim Laden |
|---|---|---|
| `byte`, `short`, `int`, `long` | Ganzzahlen | `intervall=250` |
| `uint`, `ulong` | vorzeichenlos | `maske=255` |
| `bool`, `invbool` | Schalter | `laut=1` oder `laut=Y` |
| `charp` | `char *` (Zeichenkette) | `name=Mammut` |
| `module_param_array` | Feld fester Obergrenze | `werte=1,2,3` |

Der dritte Parameter von `module_param` ist der **sysfs-Rechtemodus**: Mit `0644`
erscheint der Wert unter `/sys/module/<modul>/parameters/<name>` und ist dort sogar
**zur Laufzeit lesbar/schreibbar** (sofern das Modul es sinnvoll behandelt); `0`
versteckt den Parameter komplett. `MODULE_PARM_DESC` liefert den Text, den `modinfo`
anzeigt.

```bash
# Nach dem Laden den Parameter zur Laufzeit ansehen:
cat /sys/module/kp2_counter/parameters/schritt
# (mit Schreibrecht 0644 ließe er sich auch neu setzen)
```

## KP2.4 Das Hello-Modul — vollständig und erklärt

Zum Selbst-Nachbauen hier ein **komplettes** Minimalmodul (bewusst kleiner als
`hello_nanosipeed`, um die reine Modulmechanik zu zeigen — ohne `/dev`-Gerät, das
kommt in KP3):

```c
// SPDX-License-Identifier: GPL-2.0
/* kp2_hello.c — Minimalmodul: zeigt Laden, Parameter, Loglevel. */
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

## KP2.5 Das Zähler-Modul — mit sauberem Fehlerpfad

Dieses zweite Beispiel (`kp2_counter.c`) zeigt drei Dinge, die jeder echte Treiber
braucht: **dynamische Speicherbelegung**, **nebenläufigkeitssicheren Zustand**
(`atomic_t`) und einen **korrekten Fehler-/Aufräumpfad**. Es legt beim Laden einen
Puffer an, zählt in einem Timer hoch und gibt beim Entladen den Endstand aus.

```c
// SPDX-License-Identifier: GPL-2.0
/* kp2_counter.c — zaehlt per Kernel-Timer hoch; zeigt kmalloc, atomic_t,
 * Fehlerpfad mit goto und timer_setup/del_timer_sync. */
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
    atomic_t      count;      /* nebenläufigkeitssicher: Timer vs. Entladen */
    struct timer_list tmr;
    char         *puffer;     /* dynamisch belegt — Beispiel für kzalloc/kfree */
};
static struct kp2_state *st;

/* Timer-Rückruf: läuft im Softirq-Kontext -> NICHT schlafen, kein copy_*_user! */
static void kp2_tick(struct timer_list *t)
{
    int c = atomic_add_return(schritt, &st->count);
    pr_info("kp2_counter: tick, stand = %d\n", c);
    mod_timer(&st->tmr, jiffies + msecs_to_jiffies(intervall_ms)); /* neu armen */
}

static int __init kp2_counter_init(void)
{
    int ret;

    st = kzalloc(sizeof(*st), GFP_KERNEL);   /* 1) Zustand belegen */
    if (!st)
        return -ENOMEM;                      /* nichts zu räumen -> direkt raus */

    st->puffer = kzalloc(64, GFP_KERNEL);    /* 2) Puffer belegen */
    if (!st->puffer) {
        ret = -ENOMEM;
        goto err_free_state;                 /* Schritt 1 rückabwickeln */
    }

    atomic_set(&st->count, 0);
    timer_setup(&st->tmr, kp2_tick, 0);      /* 3) Timer einrichten */
    mod_timer(&st->tmr, jiffies + msecs_to_jiffies(intervall_ms));

    pr_info("kp2_counter: geladen (schritt=%d, intervall=%dms)\n",
            schritt, intervall_ms);
    return 0;

err_free_state:
    kfree(st);
    return ret;                              /* negativer Code -> Laden bricht ab */
}

static void __exit kp2_counter_exit(void)
{
    del_timer_sync(&st->tmr);                /* Timer sicher stoppen (wartet, bis
                                                ein laufender Tick fertig ist) */
    pr_info("kp2_counter: entladen, Endstand = %d\n", atomic_read(&st->count));
    kfree(st->puffer);                       /* in umgekehrter Reihenfolge freigeben */
    kfree(st);
}

module_init(kp2_counter_init);
module_exit(kp2_counter_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Zaehler-Modul mit Timer fuer KP2");
MODULE_VERSION("1.0");
```

Drei Lehren, die über S7 hinausgehen:

1. **`goto`-Fehlerpfad** ist im Kern **guter Stil**, kein Code-Smell. Jede erfolgreiche
   Belegung bekommt eine Marke; im Fehlerfall springt man zu genau der Marke, die alles
   bisher Belegte in **umgekehrter** Reihenfolge freigibt. So gibt es keine Leaks und
   keinen doppelt verschachtelten `if`-Baum.
2. **`del_timer_sync` vor `kfree`.** Würde man `st` freigeben, während der Timer noch
   feuern kann, griffe `kp2_tick` auf freigegebenen Speicher zu — ein klassischer
   Use-after-free. `del_timer_sync` stellt sicher, dass kein Tick mehr läuft.
3. **`atomic_t`** schützt den Zähler gegen gleichzeitigen Zugriff von Timer-Kontext und
   Entlade-Kontext. (Genau dieses Muster nutzt `hello_nanosipeed` für seinen
   Lesezähler.)

## KP2.6 Das Makefile und was Kbuild daraus macht

S7 zeigt das Makefile. Hier der **Mechanismus** dahinter, Schritt für Schritt. Für
unser Zählermodul:

```make
# Makefile
obj-m += kp2_counter.o                  # "baue ein Modul aus kp2_counter.o"

KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules
clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean
```

`make -C $(KDIR)` betritt den **Kernel-Baum** (dort liegen alle Build-Regeln und
Header), `M=$(PWD)` sagt „die Quellen stehen aber *hier*". Was Kbuild intern erzeugt:

```mermaid
flowchart LR
    C["kp2_counter.c"] --> O["kp2_counter.o · Compiler"]
    O --> MP["modpost · prueft Symbole · erzeugt kp2_counter.mod.c"]
    MP --> MO["kp2_counter.mod.o · vermagic eingebacken"]
    O --> LD["Linker"]
    MO --> LD
    LD --> KO["kp2_counter.ko"]
```

- **modpost** prüft, dass jedes vom Modul benutzte Kern-Symbol auch existiert
  (Abgleich mit `Module.symvers`), und erzeugt `kp2_counter.mod.c`. Dort stehen die
  `MODULE_*`-Metadaten und der **vermagic**.
- **vermagic** ist ein String aus Kernelversion, SMP-Einstellung, Preemption und
  Compiler-Merkmalen. Beim `insmod` vergleicht der Kern ihn mit sich selbst. Passt er
  nicht, verweigert er das Laden — das verhindert, dass ein für einen anderen Kern
  gebautes Modul falsche Strukturlayouts annimmt und Speicher zerstört.

### Mehrdateiliges Modul

Besteht ein Modul aus mehreren `.c`-Dateien, nennt man das **Modul**, nicht die
Objekte:

```make
obj-m += meintreiber.o
meintreiber-objs := kern.o hilfs.o regs.o   # diese .o werden zu meintreiber.ko gelinkt
```

Wichtig: Der **Modulname** (`meintreiber`) darf *nicht* gleich einer seiner
Objektnamen sein — sonst kollidiert Kbuild.

## KP2.7 Symbole zwischen Modulen teilen (`EXPORT_SYMBOL`)

Ein Modul sieht nur Kern-Symbole, die ausdrücklich **exportiert** sind. Will Modul A
eine Funktion für Modul B bereitstellen, exportiert A sie:

```c
int kp2_messwert_lesen(void) { return 42; }
EXPORT_SYMBOL_GPL(kp2_messwert_lesen);   /* nur für GPL-Module sichtbar */
```

Modul B deklariert sie dann wie eine externe Funktion (`extern int ...`) und benutzt
sie. Beim Laden muss A **vor** B geladen sein; `modprobe` löst solche Abhängigkeiten
automatisch auf (über die `modules.dep`-Datenbank), `insmod` nicht. `EXPORT_SYMBOL_GPL`
begrenzt die Sichtbarkeit auf GPL-lizenzierte Module; `EXPORT_SYMBOL` wäre für alle.

## KP2.8 Bauen, laden, prüfen — Host

Zum Üben immer zuerst gegen den **Host-Kernel** (verifizierter Weg aus S7):

```bash
# Voraussetzung einmalig:
sudo apt install build-essential linux-headers-$(uname -r)

# Bauen:
make                                   # erzeugt kp2_counter.ko
modinfo kp2_counter.ko                 # Metadaten + Parameter + vermagic ansehen

# Laden mit Parametern:
sudo insmod kp2_counter.ko schritt=5 intervall_ms=500
dmesg | tail -n 5                      # "geladen ..." und die ersten Ticks
lsmod | grep kp2_counter               # steht jetzt in der Liste
cat /sys/module/kp2_counter/parameters/schritt   # Parameter über sysfs

# Entladen:
sudo rmmod kp2_counter
dmesg | tail -n 1                      # "entladen, Endstand = N"
```

Werkzeug-Überblick (ergänzend zu S7.7):

| Befehl | Zweck |
|---|---|
| `insmod datei.ko [param=wert]` | genau diese Datei laden, mit Parametern |
| `modprobe name` | Modul **samt Abhängigkeiten** aus `/lib/modules` laden |
| `rmmod name` | entladen |
| `lsmod` | geladene Module + Benutzerzähler |
| `modinfo datei.ko` | Autor, Lizenz, Parameter, **vermagic** |
| `dmesg -w` | Kernel-Log live mitlesen (gut beim Timer-Beispiel) |

## KP2.9 Cross-Build für unseren RISC-V

Damit das Modul auf **unserem** Linux 6.6.52 läuft, muss es gegen **dessen**
Kernel-Baum und mit dem **RISC-V-Compiler** gebaut werden — nicht gegen den Host. Wir
übergeben `ARCH`, `CROSS_COMPILE` und `KDIR`:

```bash
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
     KDIR=../04-eigener-mmu-kern/linux/linux-src modules
```

- **`ARCH=riscv`** wählt die RISC-V-Architektur im Kbuild.
- **`CROSS_COMPILE=riscv64-linux-gnu-`** ist der Präfix der Cross-Toolchain (per `apt`
  installiert). Dass sie „64" heißt, aber unser 32-Bit-Kern gebaut wird, ist korrekt:
  die Bitbreite bestimmen `-march`/`-mabi` aus der `.config` (RV32), nicht der Name
  (siehe S8.3).
- **`KDIR`** zeigt auf den einmal konfigurierten und gebauten Kernel-Baum — nur dort
  liegen die passenden Header und `Module.symvers`.

```mermaid
flowchart LR
    SRC["kp2_counter.c"] --> X["Kbuild · ARCH=riscv · riscv64-linux-gnu-"]
    X --> KO["kp2_counter.ko · RV32-Objektcode"]
    KO --> FS["ins RISC-V-Root-FS kopieren · SD oder initramfs"]
    FS --> BRD["Board · insmod auf unserem Linux"]
```

Die fertige `.ko` kommt ins RISC-V-Root-Dateisystem (Initramfs oder SD-Karte) und wird
am Board mit `insmod` geladen. **Pflicht:** exakt dieselbe Kernelversion und
`.config`, mit der das laufende Image gebaut wurde — sonst scheitert `insmod` am
**vermagic** (`Invalid module format`).

## KP2.10 Häufige Fehler (ergänzend zu S7.10)

| Symptom | Ursache / Lösung |
|---|---|
| `Unknown symbol in module` beim Laden | benutztes Symbol nicht exportiert → `EXPORT_SYMBOL` im anderen Modul, oder falscher Kern |
| Modul lädt, aber Parameter „wirkt nicht" | Parameter erst *nach* `init` gesetzt oder falscher Typ → Typ in `module_param` prüfen |
| `rmmod` hängt / Kern-Oops beim Entladen | Timer/IRQ/Thread nicht sauber gestoppt → `del_timer_sync` **vor** `kfree` |
| `kmalloc` liefert `NULL` | zu groß oder Speicher knapp (8 MB!) → Größe prüfen, Fehlerpfad gehen |
| `pr_debug` zeigt nichts | Debug-Level inaktiv → `dmesg -n 8` oder dynamic-debug einschalten |
| Build klagt über `GPL-incompatible` | `MODULE_LICENSE("GPL")` vergessen oder GPL-only-Symbol benutzt |

## KP2.11 Zusammenfassung

- Ein Modul besteht aus **`module_init`/`module_exit`**, Pflicht-**`MODULE_LICENSE`**
  und optionalen **Parametern** (`module_param` in vielen Typen).
- **`printk`/`pr_*`** schreiben mit Loglevel in den Ringpuffer; auf dem Board sichtbar
  über die SBI-Konsole am UART.
- Der **saubere Fehlerpfad** (`goto`, umgekehrtes Freigeben, `del_timer_sync` vor
  `kfree`) ist kein Luxus, sondern verhindert Leaks und Use-after-free — unsere 8 MB
  verzeihen keine Lecks.
- **Kbuild** (`obj-m`, `make -C KDIR M=$PWD modules`) baut die `.ko`; **modpost**
  prüft Symbole und backt den **vermagic** ein.
- Der **Cross-Build** (`ARCH=riscv`, `riscv64-linux-gnu-`, passendes `KDIR`) erzeugt
  dasselbe Modul für unseren RV32-Kern — bei exakt gleicher Version und `.config`.

Das Zähler-Modul kennt noch kein `/dev`-Gerät. Genau das — ein **Zeichengerät** mit
`open`/`read`/`write`, testbar per `cat`/`echo` — bauen wir in **KP3**.
