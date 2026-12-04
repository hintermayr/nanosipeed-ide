# KP3 — Zeichengeräte-Treiber programmieren

KP2 hat Module gebaut, die nur ins Kernel-Log schreiben. Ein echter Treiber bietet dem
Nutzerraum aber eine **Datei** an, über die man ihn mit `cat`, `echo` oder einem
eigenen Programm anspricht: ein **Zeichengerät** (character device) unter `/dev`.
Kapitel S7 hat mit `hello_nanosipeed` schon ein misc-Zeichengerät gezeigt; KP3
**vertieft** das: Wann misc und wann das klassische `cdev`, wie `file_operations`
genau funktioniert, **warum** `copy_to_user`/`copy_from_user` unverzichtbar sind, wie
sysfs-Attribute und `ioctl` dazukommen — mit einem kompletten, selbst testbaren
Beispiel.

> **Verifiziert:** Das misc-Device `hello_nanosipeed` ist **gegen den Host-Kernel
> gebaut und mit `cat`/`echo` getestet**. Das erweiterte Beispiel in KP3.7
> (`kp3_echo.c`) ist nach demselben Muster gebaut und zum Nachbauen gedacht.

## KP3.1 Was ein Zeichengerät ist

Unter Linux ist fast alles eine Datei. Ein **Zeichengerät** ist eine Gerätedatei, die
Daten **byteweise, strömend** liefert — wie ein serieller Port, eine Tastatur oder
unser UART. (Gegenstück: **Blockgeräte** wie die SD-Karte, die in festen Blöcken
arbeiten und ein Dateisystem tragen.)

```mermaid
flowchart LR
    CAT["cat /dev/kp3echo · Nutzerraum"] --> VFS["VFS · Kern"]
    VFS --> FOPS["file_operations.read"]
    FOPS --> C2U["copy_to_user · Kern zu Nutzer"]
    C2U --> CAT
    ECHO["echo hi liefert write"] --> VFS
    VFS --> FOPSW["file_operations.write"]
    FOPSW --> CFU["copy_from_user · Nutzer zu Kern"]
```

Jedes Zeichengerät hat eine **Major**- und eine **Minor**-Nummer. Die Major sagt dem
Kern, *welcher Treiber* zuständig ist; die Minor unterscheidet mehrere Geräte
desselben Treibers. Der Knoten `/dev/...` verbindet einen Namen mit diesem
Major/Minor-Paar.

## KP3.2 Zwei Wege: misc-Device vs. cdev

Es gibt zwei Arten, ein Zeichengerät anzulegen. Für die allermeisten einfachen
Treiber ist **misc** die richtige Wahl.

| | **miscdevice** | **cdev** (klassisch) |
|---|---|---|
| Major-Nummer | fest **10** (geteilt), Minor dynamisch | eigene, per `alloc_chrdev_region` |
| `/dev`-Knoten | entsteht **automatisch** (udev) | muss selbst erzeugt werden (`device_create` oder `mknod`) |
| Anzahl Geräte | genau eins pro Registrierung | beliebig viele Minors auf einen Schlag |
| Code-Aufwand | sehr gering (`misc_register`) | mehr Schritte |
| Wann nehmen | ein einzelnes, einfaches Gerät | viele Minors, volle Kontrolle |

**Faustregel:** Ein Gerät, einfache Semantik → **misc**. Viele gleichartige Kanäle
oder spezielle Major-Anforderungen → **cdev**. Wir zeigen beide, mit Schwerpunkt auf
misc (wie `hello_nanosipeed`).

## KP3.3 `file_operations` — der Kern des Treibers

Eine `struct file_operations` ist eine **Sprungtabelle**: Sie sagt dem Kern, welche
Funktion bei welchem Dateizugriff aus dem Nutzerraum aufgerufen wird.

```c
static const struct file_operations kp3_fops = {
    .owner   = THIS_MODULE,    /* Referenzzählung: verhindert rmmod bei offener Datei */
    .open    = kp3_open,       /* open("/dev/...")            */
    .release = kp3_release,    /* close() (letzter Deskriptor) */
    .read    = kp3_read,       /* read()  -> liefert Daten an den Nutzer */
    .write   = kp3_write,      /* write() -> nimmt Daten vom Nutzer */
    .llseek  = default_llseek, /* lseek() -> Positionierung    */
    .unlocked_ioctl = kp3_ioctl, /* ioctl() -> Steuerbefehle (KP3.8) */
};
```

Was welcher Haken bedeutet:

| Feld | Nutzerraum-Aufruf | Aufgabe des Treibers |
|---|---|---|
| `.open` | `open("/dev/x")` | Zugriff vorbereiten, ggf. Zustand pro Öffnung anlegen |
| `.read` | `read(fd, buf, n)` | bis zu `n` Bytes **in** `buf` (Nutzerraum) liefern |
| `.write` | `write(fd, buf, n)` | bis zu `n` Bytes **aus** `buf` übernehmen |
| `.release` | letztes `close(fd)` | aufräumen, was `.open` angelegt hat |
| `.llseek` | `lseek(fd, ...)` | Dateiposition setzen |
| `.unlocked_ioctl` | `ioctl(fd, cmd, arg)` | Sonderbefehle außerhalb des Byte-Stroms |

**Signaturen genau lesen** — hier steckt die wichtigste Regel:

```c
static ssize_t kp3_read (struct file *f, char __user *buf,
                         size_t len, loff_t *off);
static ssize_t kp3_write(struct file *f, const char __user *buf,
                         size_t len, loff_t *off);
```

- `buf` ist `char __user *`: ein Zeiger in den **Nutzeradressraum**. Das `__user`-Tag
  ist eine Warnung an den Programmierer (und an das Prüfwerkzeug `sparse`): *dieser
  Zeiger ist im Kern nicht direkt gültig*.
- Rückgabe `ssize_t`: Anzahl verarbeiteter Bytes (`>= 0`), oder negativer Fehlercode
  (`-EFAULT`, `-EINVAL`). `0` bei `read` bedeutet **EOF**.
- `off` ist die Dateiposition; `read`/`write` müssen sie fortschreiben.

## KP3.4 Warum `copy_to_user`/`copy_from_user` Pflicht ist

Das ist der zentrale Punkt dieses Kapitels. Ein `__user`-Zeiger darf im Kern **niemals
direkt** dereferenziert werden. Vier Gründe, warum `*buf = x` oder `memcpy(buf, ...)`
hier ein schwerer Fehler ist:

1. **Anderer Adressraum.** `buf` ist eine *virtuelle* Adresse im Prozess, der den
   Syscall gestellt hat. Im Kernkontext kann dieselbe Zahl auf etwas ganz anderes
   zeigen oder gar nicht gemappt sein. `copy_*_user` greift mit dem richtigen Kontext
   zu.
2. **Gültigkeitsprüfung.** Ein böswilliges Programm könnte als `buf` eine
   **Kernadresse** übergeben, um Kernspeicher zu lesen oder zu überschreiben.
   `copy_*_user` prüft, dass der Bereich wirklich im erlaubten Nutzerbereich liegt —
   ein direkter Zugriff wäre eine klassische Privilege-Escalation-Lücke.
3. **Page-Fault-Sicherheit.** Die Nutzerseite ist vielleicht ausgelagert oder noch
   nicht eingeblendet (demand paging). `copy_*_user` kann an dieser Stelle *schlafen*
   und die Seite einlagern lassen; ein nackter Zugriff würde im Kern einen nicht
   behandelbaren Fault auslösen (Oops).
4. **Rückgabewert = Rest.** Beide Funktionen liefern die **Anzahl nicht kopierter
   Bytes**: `0` heißt Erfolg. Alles andere behandelt man als `-EFAULT`.

```c
if (copy_to_user(buf, msg, n))      /* Rückgabe != 0 -> Teil blieb übrig */
    return -EFAULT;                 /* "bad address" an den Nutzer melden */
```

> **Regel aus KP1, hier konkret:** Nutzerzeiger nur über `copy_to_user` (Kern→Nutzer)
> und `copy_from_user` (Nutzer→Kern). Für einzelne Werte gibt es `get_user`/`put_user`.
> Ein direkter Zugriff ist eine Sicherheitslücke und kann den Kern abstürzen lassen.

## KP3.5 Der `/dev`-Knoten

Bei **misc** entsteht der Knoten automatisch: `misc_register` meldet das Gerät an,
udev im Nutzerraum legt `/dev/<name>` an. Man muss nichts weiter tun.

Bei **cdev** sind mehr Schritte nötig:

```c
dev_t dev;                               /* trägt Major+Minor */
alloc_chrdev_region(&dev, 0, 1, "kp3");  /* Nummernbereich reservieren */
cdev_init(&meine_cdev, &kp3_fops);       /* fops anheften */
cdev_add(&meine_cdev, dev, 1);           /* beim Kern registrieren */
/* Knoten erzeugen, damit /dev/kp3 erscheint: */
cls = class_create("kp3");
device_create(cls, NULL, dev, NULL, "kp3");
```

Zum Entladen genau in **umgekehrter** Reihenfolge: `device_destroy`,
`class_destroy`, `cdev_del`, `unregister_chrdev_region`. Dieses manuelle
Auf-/Abbauen ist der Hauptgrund, misc zu bevorzugen, wo es reicht.

## KP3.6 sysfs-Attribute — kleine Werte ohne read/write-Protokoll

Für einzelne Statuswerte (ein Zähler, ein Schwellwert) ist ein eigenes
read/write-Protokoll über `/dev` zu schwer. Leichter ist ein **sysfs-Attribut**: eine
winzige Datei unter `/sys`, die genau einen Wert als Text zeigt und ggf. annimmt.

```c
/* Nur-Lese-Attribut: /sys/class/misc/kp3echo/zaehler */
static ssize_t zaehler_show(struct device *d, struct device_attribute *a, char *buf)
{
    return sysfs_emit(buf, "%d\n", atomic_read(&read_count));
}
static DEVICE_ATTR_RO(zaehler);          /* erzeugt dev_attr_zaehler, RO */

/* Lese/Schreib-Attribut: /sys/.../schwelle */
static ssize_t schwelle_show(struct device *d, struct device_attribute *a, char *buf)
{
    return sysfs_emit(buf, "%d\n", schwelle);
}
static ssize_t schwelle_store(struct device *d, struct device_attribute *a,
                              const char *buf, size_t len)
{
    int v, ret = kstrtoint(buf, 10, &v);  /* Text -> int, sicher parsen */
    if (ret)
        return ret;                       /* -EINVAL bei Müll */
    schwelle = v;
    return len;                           /* "alles verarbeitet" */
}
static DEVICE_ATTR_RW(schwelle);
```

Angemeldet werden sie mit `device_create_file(misc.this_device, &dev_attr_zaehler)` —
genau wie in `hello_nanosipeed`. Beachte: In `*_show`/`*_store` arbeitet man mit einem
**normalen Kernpuffer** `buf` (kein `__user`!) — sysfs kopiert selbst in den
Nutzerraum. Deshalb hier **kein** `copy_*_user`.

## KP3.7 Vollständiges Beispiel: `/dev/kp3echo`

Dieses Modul legt `/dev/kp3echo` an. **Lesen** liefert einen festen Text plus einen
Lesezähler; **Schreiben** merkt sich die letzte Nachricht, protokolliert sie ins
Kernel-Log und macht sie über sysfs sichtbar. Alles mit `cat`/`echo` testbar.

```c
// SPDX-License-Identifier: GPL-2.0
/* kp3_echo.c — Zeichengeraet /dev/kp3echo (misc).
 *   read:  Begruessung + Lesezaehler
 *   write: merkt sich die Nachricht, loggt sie, zeigt sie in sysfs
 * Testen: cat /dev/kp3echo ; echo hallo > /dev/kp3echo ; dmesg | tail
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/fs.h>
#include <linux/miscdevice.h>
#include <linux/uaccess.h>     /* copy_to_user, copy_from_user */
#include <linux/atomic.h>
#include <linux/mutex.h>

#define MSG_MAX 256

static atomic_t read_count = ATOMIC_INIT(0);
static DEFINE_MUTEX(last_lock);          /* schützt last_msg gegen parallele writes */
static char last_msg[MSG_MAX] = "(noch nichts)";

/* ---- open/release: nur zur Illustration mit Logausgabe ---- */
static int kp3_open(struct inode *ino, struct file *f)
{
    pr_info("kp3echo: open\n");
    return 0;                            /* 0 = ok */
}
static int kp3_release(struct inode *ino, struct file *f)
{
    pr_info("kp3echo: release\n");
    return 0;
}

/* ---- read: Text + Zaehler in den Nutzerpuffer ---- */
static ssize_t kp3_read(struct file *f, char __user *buf, size_t len, loff_t *off)
{
    char msg[MSG_MAX];
    int n, c;

    if (*off > 0)                        /* nach der ersten Lieferung: EOF */
        return 0;

    c = atomic_inc_return(&read_count);
    n = snprintf(msg, sizeof(msg),
                 "kp3echo auf dem eigenen RISC-V.\n"
                 "Lesezugriff Nr. %d. Letzte Nachricht: %s\n",
                 c, last_msg);
    if (n > (int)len)                    /* nie mehr liefern als angefordert */
        n = (int)len;
    if (copy_to_user(buf, msg, n))       /* NIE direkt in buf schreiben! */
        return -EFAULT;

    *off += n;                           /* Position fortschreiben */
    return n;                            /* Anzahl gelieferter Bytes */
}

/* ---- write: Nachricht uebernehmen, merken, loggen ---- */
static ssize_t kp3_write(struct file *f, const char __user *buf,
                         size_t len, loff_t *off)
{
    char tmp[MSG_MAX];
    size_t n = min(len, (size_t)(MSG_MAX - 1));

    if (copy_from_user(tmp, buf, n))     /* sicher aus dem Nutzerraum holen */
        return -EFAULT;
    tmp[n] = '\0';
    if (n > 0 && tmp[n - 1] == '\n')     /* abschliessenden Zeilenumbruch kappen */
        tmp[n - 1] = '\0';

    mutex_lock(&last_lock);
    strscpy(last_msg, tmp, sizeof(last_msg));   /* sicher kopieren (kein strcpy!) */
    mutex_unlock(&last_lock);

    pr_info("kp3echo: empfangen: %s\n", tmp);
    return len;                          /* so tun, als sei alles verarbeitet */
}

static const struct file_operations kp3_fops = {
    .owner   = THIS_MODULE,
    .open    = kp3_open,
    .release = kp3_release,
    .read    = kp3_read,
    .write   = kp3_write,
    .llseek  = default_llseek,
};

static struct miscdevice kp3_misc = {
    .minor = MISC_DYNAMIC_MINOR,         /* Minor dynamisch vergeben lassen */
    .name  = "kp3echo",                  /* ergibt /dev/kp3echo */
    .fops  = &kp3_fops,
    .mode  = 0666,                       /* jeder darf lesen/schreiben */
};

/* ---- sysfs: /sys/class/misc/kp3echo/zaehler ---- */
static ssize_t zaehler_show(struct device *d, struct device_attribute *a, char *buf)
{
    return sysfs_emit(buf, "%d\n", atomic_read(&read_count));
}
static DEVICE_ATTR_RO(zaehler);

static int __init kp3_init(void)
{
    int ret = misc_register(&kp3_misc);  /* legt /dev/kp3echo an */
    if (ret) {
        pr_err("kp3echo: misc_register fehlgeschlagen: %d\n", ret);
        return ret;
    }
    ret = device_create_file(kp3_misc.this_device, &dev_attr_zaehler);
    if (ret)
        pr_warn("kp3echo: sysfs-Attribut nicht angelegt (%d)\n", ret);

    pr_info("kp3echo: geladen, /dev/kp3echo bereit.\n");
    return 0;
}

static void __exit kp3_exit(void)
{
    device_remove_file(kp3_misc.this_device, &dev_attr_zaehler);
    misc_deregister(&kp3_misc);
    pr_info("kp3echo: entladen. %d Lesezugriffe.\n", atomic_read(&read_count));
}

module_init(kp3_init);
module_exit(kp3_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Zeichengeraet-Beispiel /dev/kp3echo fuer KP3");
MODULE_VERSION("1.0");
```

Bauen und testen (Host-Weg, wie in KP2):

```bash
make                                      # obj-m += kp3_echo.o
sudo insmod kp3_echo.ko
cat /dev/kp3echo                          # -> Begruessung, Lesezugriff Nr. 1
echo "mein erster Treiber" > /dev/kp3echo # loest kp3_write aus
cat /dev/kp3echo                          # -> zeigt jetzt die letzte Nachricht
cat /sys/class/misc/kp3echo/zaehler       # Lesezaehler ueber sysfs
dmesg | tail -n 6                         # open/write/release-Meldungen
sudo rmmod kp3_echo
```

```mermaid
sequenceDiagram
    participant U as Shell im Nutzerraum
    participant K as kp3echo Modul
    U->>K: cat /dev/kp3echo loest kp3_read aus
    K->>U: copy_to_user liefert Text und Zaehler
    U->>K: echo text loest kp3_write aus
    K->>K: copy_from_user dann strscpy und pr_info
    U->>K: close loest kp3_release aus
```

## KP3.8 `ioctl` — Steuerbefehle neben dem Datenstrom

`read`/`write` transportieren **Daten**. Für **Steuerbefehle** (zurücksetzen, Modus
wählen, Status abfragen) gibt es `ioctl`. Jeder Befehl bekommt eine mit Makros
kodierte Nummer, die Richtung und Datentyp mitführt:

```c
#include <linux/ioctl.h>

#define KP3_MAGIC 'k'
#define KP3_RESET      _IO(KP3_MAGIC, 1)            /* ohne Argument */
#define KP3_GET_COUNT  _IOR(KP3_MAGIC, 2, int)      /* liest int in den Nutzerraum */
#define KP3_SET_LIMIT  _IOW(KP3_MAGIC, 3, int)      /* schreibt int aus dem Nutzerraum */

static long kp3_ioctl(struct file *f, unsigned int cmd, unsigned long arg)
{
    int v;
    switch (cmd) {
    case KP3_RESET:
        atomic_set(&read_count, 0);
        return 0;
    case KP3_GET_COUNT:
        v = atomic_read(&read_count);
        if (copy_to_user((int __user *)arg, &v, sizeof(v)))   /* auch hier Pflicht! */
            return -EFAULT;
        return 0;
    case KP3_SET_LIMIT:
        if (copy_from_user(&v, (int __user *)arg, sizeof(v)))
            return -EFAULT;
        /* v als neues Limit übernehmen ... */
        return 0;
    default:
        return -ENOTTY;                  /* "kein solcher ioctl" — Konvention */
    }
}
```

Die `_IO`/`_IOR`/`_IOW`/`_IOWR`-Makros erzeugen eindeutige Befehlsnummern, sodass ein
`ioctl` für Treiber A nicht versehentlich auf Treiber B passt. Auch im `ioctl` gilt:
`arg` ist oft ein **Nutzerzeiger** → `copy_*_user`. Unbekannte Befehle beantwortet man
mit `-ENOTTY`.

## KP3.9 Häufige Fehler

| Symptom | Ursache / Lösung |
|---|---|
| `cat` liefert endlos dieselbe Zeile | `read` setzt `*off` nicht und gibt nie `0` (EOF) zurück |
| Oops/„unable to handle kernel paging request" | Nutzerzeiger direkt dereferenziert → `copy_*_user` benutzen |
| `/dev/...` fehlt nach dem Laden | `misc_register` schlug fehl → `dmesg` lesen; bei cdev `device_create` vergessen |
| `rmmod: Module is in use` | noch ein offener Deskriptor (`cat` läuft) → schließen; `.owner=THIS_MODULE` setzen |
| `echo` schreibt, aber nichts passiert | `write` gibt `0` statt `len` zurück → Shell wiederholt endlos |
| sysfs-`store` nimmt Müll an | Eingabe nicht mit `kstrtoint` geprüft |

## KP3.10 Zusammenfassung

- Ein **Zeichengerät** gibt dem Nutzerraum eine `/dev`-Datei; **misc** ist der
  einfachste Weg (automatischer Knoten), **cdev** der volle (eigene Major, viele
  Minors).
- **`file_operations`** verbindet `open`/`read`/`write`/`release`/`ioctl` mit
  Nutzerraum-Aufrufen; die Signaturen tragen `__user`-Zeiger.
- **`copy_to_user`/`copy_from_user`** sind Pflicht — wegen Adressraum, Prüfung,
  Page-Fault-Sicherheit und Rest-Rückgabe. Direkter Zugriff ist eine Lücke.
- **sysfs** zeigt einzelne Werte bequem (ohne `copy_*_user`, da sysfs selbst kopiert);
  **`ioctl`** trägt Steuerbefehle neben dem Datenstrom.
- Das Beispiel `/dev/kp3echo` ist komplett mit `cat`/`echo` testbar und folgt exakt dem
  Muster des verifizierten `hello_nanosipeed`.

Bisher war unser „Gerät" reine Software. In **KP4** sprechen wir **echte Hardware** an:
MMIO per `ioremap`, Interrupts per `request_irq` — am Beispiel unseres UART bei
`0x02000008`.
