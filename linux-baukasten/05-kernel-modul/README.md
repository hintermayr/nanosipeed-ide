# Beispiel-Kernel-Modul `hello_nanosipeed`

Ein vollständiges, lauffähiges Linux-Kernel-Modul als Begleitmaterial zum
Kapitel **„Kernel-Modul kompilieren"** im Buch *Vom Transistor zum Linux*.

Es legt ein misc-Zeichengerät `/dev/nanosipeed` an:

| Zugriff | Wirkung |
|---|---|
| `cat /dev/nanosipeed` | Begrüßung + Zähler, wie oft gelesen wurde |
| `echo "text" > /dev/nanosipeed` | `text` landet im Kernel-Log (`dmesg`) |
| `cat /sys/class/misc/nanosipeed/reads` | aktueller Lesezähler (sysfs) |

Außerdem demonstriert es einen **Modulparameter** (`name=`).

## Schnelltest auf dem Host (zum Üben)

Voraussetzung: passende Kernel-Header (`sudo apt install linux-headers-$(uname -r)`).

```bash
./build.sh                 # baut hello_nanosipeed.ko
sudo insmod hello_nanosipeed.ko name=Mammut
cat /dev/nanosipeed        # -> "Hallo Mammut, vom eigenen RISC-V-Kernel-Modul! ..."
echo "test" > /dev/nanosipeed
dmesg | tail -n 5          # zeigt die Lade- und Schreibmeldungen
cat /sys/class/misc/nanosipeed/reads
sudo rmmod hello_nanosipeed
```

## Für den eigenen RISC-V-Kernel (Cross-Build)

```bash
./build.sh cross           # ARCH=riscv, riscv64-linux-gnu-, KDIR auf den Kernel-Baum
```

Die erzeugte `hello_nanosipeed.ko` wird ins RISC-V-Root-FS gelegt und dort mit
`insmod` geladen (Details im Buchkapitel).

> Hinweis: Die Dateien `*.ko`, `*.o`, `*.mod.c` usw. sind Build-Artefakte und
> werden von `.gitignore` ausgeschlossen – nur Quelltext, `Makefile`, `build.sh`
> und dieses README gehören ins Repository.
