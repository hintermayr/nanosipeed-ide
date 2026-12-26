# KP3 — Programming Character Device Drivers

KP2 built modules that only write to the kernel log. A real driver, however, offers
user space a **file** through which you address it with `cat`, `echo` or your
own program: a **character device** under `/dev`.
Chapter S7 has already shown a misc character device with `hello_nanosipeed`; KP3
**deepens** that: when misc and when the classic `cdev`, how `file_operations`
works exactly, **why** `copy_to_user`/`copy_from_user` are indispensable, how
sysfs attributes and `ioctl` are added — with a complete, self-testable
example.

> **Verified:** The misc device `hello_nanosipeed` is **built against the host
> kernel and tested with `cat`/`echo`**. The extended example in KP3.7
> (`kp3_echo.c`) is built after the same pattern and intended for you to rebuild.

## KP3.1 What a character device is

Under Linux almost everything is a file. A **character device** is a device file that
delivers data **byte by byte, streaming** — like a serial port, a keyboard or
our UART. (Counterpart: **block devices** like the SD card, which work in fixed blocks
and carry a filesystem.)

```mermaid
flowchart LR
    CAT["cat /dev/kp3echo · user space"] --> VFS["VFS · kernel"]
    VFS --> FOPS["file_operations.read"]
    FOPS --> C2U["copy_to_user · kernel to user"]
    C2U --> CAT
    ECHO["echo hi triggers write"] --> VFS
    VFS --> FOPSW["file_operations.write"]
    FOPSW --> CFU["copy_from_user · user to kernel"]
```

Every character device has a **major** and a **minor** number. The major tells the
kernel *which driver* is responsible; the minor distinguishes several devices
of the same driver. The node `/dev/...` connects a name with this
major/minor pair.

## KP3.2 Two ways: misc device vs. cdev

There are two ways to create a character device. For the vast majority of simple
drivers, **misc** is the right choice.

| | **miscdevice** | **cdev** (classic) |
|---|---|---|
| Major number | fixed **10** (shared), minor dynamic | own, via `alloc_chrdev_region` |
| `/dev` node | arises **automatically** (udev) | must be created yourself (`device_create` or `mknod`) |
| Number of devices | exactly one per registration | arbitrarily many minors at once |
| Code effort | very low (`misc_register`) | more steps |
| When to use | a single, simple device | many minors, full control |

**Rule of thumb:** one device, simple semantics → **misc**. Many similar channels
or special major requirements → **cdev**. We show both, with emphasis on
misc (like `hello_nanosipeed`).

## KP3.3 `file_operations` — the core of the driver

A `struct file_operations` is a **jump table**: it tells the kernel which
function is called on which file access from user space.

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

What each hook means:

| Field | User-space call | Driver's task |
|---|---|---|
| `.open` | `open("/dev/x")` | prepare access, possibly create per-open state |
| `.read` | `read(fd, buf, n)` | deliver up to `n` bytes **into** `buf` (user space) |
| `.write` | `write(fd, buf, n)` | take up to `n` bytes **from** `buf` |
| `.release` | last `close(fd)` | clean up what `.open` created |
| `.llseek` | `lseek(fd, ...)` | set the file position |
| `.unlocked_ioctl` | `ioctl(fd, cmd, arg)` | special commands outside the byte stream |

**Read the signatures carefully** — here lies the most important rule:

```c
static ssize_t kp3_read (struct file *f, char __user *buf,
                         size_t len, loff_t *off);
static ssize_t kp3_write(struct file *f, const char __user *buf,
                         size_t len, loff_t *off);
```

- `buf` is `char __user *`: a pointer into the **user address space**. The `__user` tag
  is a warning to the programmer (and to the checking tool `sparse`): *this
  pointer is not directly valid in the kernel*.
- Return `ssize_t`: number of bytes processed (`>= 0`), or a negative error code
  (`-EFAULT`, `-EINVAL`). `0` on `read` means **EOF**.
- `off` is the file position; `read`/`write` must advance it.

## KP3.4 Why `copy_to_user`/`copy_from_user` is mandatory

This is the central point of this chapter. A `__user` pointer must **never** be
dereferenced directly in the kernel. Four reasons why `*buf = x` or `memcpy(buf, ...)`
is a grave error here:

1. **Different address space.** `buf` is a *virtual* address in the process that made the
   syscall. In kernel context the same number can point to something completely different
   or not be mapped at all. `copy_*_user` accesses it with the right context.
2. **Validity check.** A malicious program could pass as `buf` a
   **kernel address** in order to read or overwrite kernel memory.
   `copy_*_user` checks that the region really lies in the permitted user area —
   a direct access would be a classic privilege-escalation hole.
3. **Page-fault safety.** The user page may be swapped out or not yet
   mapped in (demand paging). `copy_*_user` can *sleep* at this point
   and have the page paged in; a bare access would trigger an unhandleable
   fault in the kernel (oops).
4. **Return value = remainder.** Both functions return the **number of bytes not copied**:
   `0` means success. Anything else is treated as `-EFAULT`.

```c
if (copy_to_user(buf, msg, n))      /* Rückgabe != 0 -> Teil blieb übrig */
    return -EFAULT;                 /* "bad address" an den Nutzer melden */
```

> **Rule from KP1, here made concrete:** user pointers only via `copy_to_user` (kernel→user)
> and `copy_from_user` (user→kernel). For single values there are `get_user`/`put_user`.
> A direct access is a security hole and can crash the kernel.

## KP3.5 The `/dev` node

With **misc** the node arises automatically: `misc_register` registers the device,
udev in user space creates `/dev/<name>`. You need do nothing more.

With **cdev** more steps are needed:

```c
dev_t dev;                               /* trägt Major+Minor */
alloc_chrdev_region(&dev, 0, 1, "kp3");  /* Nummernbereich reservieren */
cdev_init(&meine_cdev, &kp3_fops);       /* fops anheften */
cdev_add(&meine_cdev, dev, 1);           /* beim Kern registrieren */
/* Knoten erzeugen, damit /dev/kp3 erscheint: */
cls = class_create("kp3");
device_create(cls, NULL, dev, NULL, "kp3");
```

To unload, in exactly **reverse** order: `device_destroy`,
`class_destroy`, `cdev_del`, `unregister_chrdev_region`. This manual
setup/teardown is the main reason to prefer misc where it suffices.

## KP3.6 sysfs attributes — small values without a read/write protocol

For single status values (a counter, a threshold) a dedicated
read/write protocol over `/dev` is too heavy. Lighter is a **sysfs attribute**: a
tiny file under `/sys` that shows exactly one value as text and possibly accepts one.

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

They are registered with `device_create_file(misc.this_device, &dev_attr_zaehler)` —
exactly as in `hello_nanosipeed`. Note: in `*_show`/`*_store` you work with a
**normal kernel buffer** `buf` (no `__user`!) — sysfs itself copies into
user space. Therefore **no** `copy_*_user` here.

## KP3.7 Complete example: `/dev/kp3echo`

This module creates `/dev/kp3echo`. **Reading** delivers a fixed text plus a
read counter; **writing** remembers the last message, logs it to the
kernel log and makes it visible via sysfs. All testable with `cat`/`echo`.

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

Build and test (host path, as in KP2):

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
    participant U as Shell in user space
    participant K as kp3echo module
    U->>K: cat /dev/kp3echo triggers kp3_read
    K->>U: copy_to_user delivers text and counter
    U->>K: echo text triggers kp3_write
    K->>K: copy_from_user then strscpy and pr_info
    U->>K: close triggers kp3_release
```

## KP3.8 `ioctl` — control commands alongside the data stream

`read`/`write` transport **data**. For **control commands** (reset, choose mode,
query status) there is `ioctl`. Each command gets a number encoded with macros
that carries direction and data type with it:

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

The `_IO`/`_IOR`/`_IOW`/`_IOWR` macros produce unique command numbers so that an
`ioctl` for driver A does not accidentally match driver B. In `ioctl` too the rule holds:
`arg` is often a **user pointer** → `copy_*_user`. Unknown commands are answered
with `-ENOTTY`.

## KP3.9 Common errors

| Symptom | Cause / solution |
|---|---|
| `cat` delivers the same line endlessly | `read` does not set `*off` and never returns `0` (EOF) |
| Oops/"unable to handle kernel paging request" | user pointer dereferenced directly → use `copy_*_user` |
| `/dev/...` missing after loading | `misc_register` failed → read `dmesg`; with cdev, forgot `device_create` |
| `rmmod: Module is in use` | still an open descriptor (`cat` running) → close it; set `.owner=THIS_MODULE` |
| `echo` writes, but nothing happens | `write` returns `0` instead of `len` → shell repeats endlessly |
| sysfs `store` accepts garbage | input not checked with `kstrtoint` |

## KP3.10 Summary

- A **character device** gives user space a `/dev` file; **misc** is the
  simplest way (automatic node), **cdev** the full one (own major, many
  minors).
- **`file_operations`** connects `open`/`read`/`write`/`release`/`ioctl` with
  user-space calls; the signatures carry `__user` pointers.
- **`copy_to_user`/`copy_from_user`** are mandatory — because of address space, checking,
  page-fault safety and remainder return. Direct access is a hole.
- **sysfs** shows single values conveniently (without `copy_*_user`, since sysfs itself copies);
  **`ioctl`** carries control commands alongside the data stream.
- The example `/dev/kp3echo` is fully testable with `cat`/`echo` and follows exactly the
  pattern of the verified `hello_nanosipeed`.

So far our "device" was pure software. In **KP4** we address **real hardware**:
MMIO via `ioremap`, interrupts via `request_irq` — using the example of our UART at
`0x02000008`.
