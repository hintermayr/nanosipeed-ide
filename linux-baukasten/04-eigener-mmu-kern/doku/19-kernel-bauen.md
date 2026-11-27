# Kapitel 19 – Den Linux-Kernel bauen

Jetzt bauen wir einen echten Linux-Kernel (Version 6.6.52), passend für unseren
Prozessor. Dieses Kapitel ist eine praktische Anleitung **mit allen Fallen**, die
real auftraten – denn den Kernel „irgendwie" zu bauen ist leicht, ihn *passend und
klein genug* zu bauen war die eigentliche Herausforderung. Dateien:
`linux/build-kernel.sh`, `linux/kernel-fragment.config`, `linux/init.c`.

## 19.1 Das winzige `/init` (Userspace ohne libc)

Zuerst das erste Programm, das Linux starten wird. Da glibc nicht in 8 MB passt
([Kapitel 18](18-linux-anforderungen.md)), schreiben wir `/init` **ohne jede
Bibliothek** – es nutzt direkt die Linux-Systemaufrufe per `ecall`:

```c
static long sys3(long n, long a, long b, long c){
    register long r7 asm("a7")=n;   // Syscall-Nummer
    register long r0 asm("a0")=a, r1 asm("a1")=b, r2 asm("a2")=c;
    asm volatile("ecall":"+r"(r0):"r"(r1),"r"(r2),"r"(r7):"memory");
    return r0;
}
void _start(void){
    sys3(64, 1, (long)"Linux lebt auf eigenem RISC-V!\n", 30);  // write(1,...)
    for(;;) sys3(101, (long)&ts, 0, 0);   // nanosleep (nie enden!)
}
```
Syscall 64 = `write`, 101 = `nanosleep`. Gebaut mit der bare-metal-Toolchain:
```bash
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -o init init.c
riscv-none-elf-strip init     # Ergebnis: ~850 Bytes!
```
⚠️ **Wichtig:** `/init` darf **nie enden** – sonst paniced der Kernel („init
exited"). Darum die Endlosschleife mit `nanosleep`.

## 19.2 Die Kernel-Quelle holen

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz && cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-   # die Linux-Toolchain!
```

## 19.3 Die Basis-Konfiguration

Der Kernel hat tausende Konfigurationsoptionen. Wir starten von `rv32_defconfig`
(32-Bit-Basis) und ergänzen ein **Fragment** mit unseren Anpassungen:
```bash
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config kernel-fragment.config
make olddefconfig
```

## 19.4 Die VIER kritischen Config-Fixes

Hier liegt das Herz dieses Kapitels. Vier Einstellungen *müssen* stimmen, sonst
bootet der Kernel nicht oder ist zu groß. Jede war eine eigene Fehlersuche.

### Fix 1 – Keine Compressed-Befehle
```
# CONFIG_RISCV_ISA_C is not set
```
Unser Kern kann kein „C" ([Kapitel 6](06-riscv-isa.md)). Ein Kernel mit
C-Befehlen würde beim ersten komprimierten Befehl „illegaler Befehl" auslösen.

### Fix 2 – EFI abschalten (sonst kommt C zurück!)
```
# CONFIG_EFI is not set
```
⚠️ **Die fieseste Falle:** `CONFIG_RISCV_ISA_C` lässt sich zunächst *nicht*
abschalten – es springt immer wieder auf „an". Grund: Die Option `CONFIG_EFI`
(UEFI-Unterstützung, standardmäßig an) macht intern `select RISCV_ISA_C` – sie
*erzwingt* C. Erst wenn man **EFI** abschaltet, bleibt C aus. Diese versteckte
Abhängigkeit zu finden kostete Zeit (man muss im Kernel-Quelltext nach
`select RISCV_ISA_C` suchen). UEFI brauchen wir auf unserem nackten SoC ohnehin
nicht.

### Fix 3 – Kein Megapage-RWX (sonst Image 21 MB!)
```
# CONFIG_STRICT_KERNEL_RWX is not set
```
⚠️ **Die verblüffendste Falle:** Mit dieser Option richtet der Linker `.text`,
`.rodata` und `.data` jeweils auf **4-MB-Grenzen** aus (damit sie mit
unterschiedlichen Rechten als Megapages gemappt werden können). Das rohe Image
(`objcopy -O binary`) füllt die Lücken dazwischen mit Nullen → aus 4,5 MB echtem
Inhalt wurde ein **21-MB-Image** (16 MB Null-Padding!). Das passt niemals in 8 MB.
Ohne `STRICT_KERNEL_RWX` packen die Abschnitte dicht → **5,1 MB**. Diese Falle
findet man nur, indem man die Section-Adressen im `vmlinux` anschaut und die
4-MB-Sprünge bemerkt.

### Fix 4 – Konsole über SBI
```
CONFIG_RISCV_SBI=y
CONFIG_RISCV_SBI_V01=y
CONFIG_HVC_RISCV_SBI=y
CONFIG_SERIAL_EARLYCON=y
```
Damit nutzt Linux die SBI-Konsole ([Kapitel 16](16-sbi.md)) statt eines UART-
Treibers, den wir nicht haben.

## 19.5 Die Diät: alles Unnötige raus

`rv32_defconfig` ist **nicht** minimal – es zieht Grafik (DRM/nouveau!),
Netzwerk, USB und hunderte Treiber herein (viel zu groß, langer Build). Das
Fragment schaltet das Fette ab:
```
# CONFIG_NET is not set
# CONFIG_DRM is not set
# CONFIG_USB_SUPPORT is not set
# CONFIG_MMC is not set
# CONFIG_BLOCK is not set
# CONFIG_MODULES is not set
# ... und mehr ...
CONFIG_SLUB_TINY=y            # kleiner Speicher-Allokator
CONFIG_CC_OPTIMIZE_FOR_SIZE=y # auf Größe optimieren
```
Plus das `/init` als eingebettetes **initramfs**:
```
CONFIG_BLK_DEV_INITRD=y
CONFIG_INITRAMFS_SOURCE="...initramfs.list"   # enthält /init + /dev/console
```

## 19.6 Bauen und prüfen

```bash
make -j$(nproc) Image
```
Danach die zwei entscheidenden Kontrollen:
```bash
ls -l arch/riscv/boot/Image
# Ziel: ~5 MB.  21 MB = STRICT_KERNEL_RWX noch an!
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"
# muss 0 sein – sonst sind Compressed-Befehle drin (Fix 1/2 prüfen)
```
Erst wenn das Image ~5 MB groß ist **und** null Compressed-Befehle enthält, ist der
Kernel für unseren Prozessor brauchbar.

## 19.7 Den Device-Tree bauen

Der Kernel bringt seinen eigenen Device-Tree-Compiler mit:
```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o eigenkern.dtb eigenkern.dts
```
Heraus kommt ein ~800-Byte-DTB, das die Boot-Chain ([Kapitel 17](17-boot-chain.md))
ins SDRAM lädt.

## 19.8 Die Toolchain-Falle: vDSO

⚠️ **Falle (real).** Ein erster Versuch baute den Kernel mit der bare-metal-
Toolchain `riscv-none-elf-gcc`. Er brach ab mit
`error: '__vdso_rt_sigreturn_offset' undeclared`. Grund: Die **vDSO** (eine kleine
gemeinsame Bibliothek, die der Kernel in jeden Prozess einblendet) lässt sich mit
der bare-metal-Toolchain nicht bauen – sie braucht echte „shared library"-
Unterstützung. Die Linux-gerichtete `riscv64-linux-gnu-gcc` kann es. Deshalb: Kernel
mit der Linux-Toolchain, `/init` mit der bare-metal-Toolchain.

## 19.9 Zusammenfassung

- **`/init`**: winziges statisches Programm (~850 B) mit rohen Syscalls, **ohne
  libc**; darf nie enden.
- **Kernel**: Linux 6.6.52, Basis `rv32_defconfig` + Fragment, mit der
  **Linux-Toolchain** (`riscv64-linux-gnu-gcc`, wegen vDSO).
- **Vier kritische Fixes**: (1) `RISCV_ISA_C` aus, (2) **EFI aus** (sonst kommt C
  zurück!), (3) **`STRICT_KERNEL_RWX` aus** (sonst 21-MB-Padding), (4) **SBI-
  Konsole**.
- **Diät** entfernt Grafik/Netz/USB/… → Image **5,1 MB**, 0 Compressed-Befehle.
- **DTB** mit dem kernel-eigenen `dtc` bauen.

Der Kernel ist gebaut. Im nächsten Kapitel sehen wir, *wie* er innen bootet – und
wo genau unsere „letzte Meile" liegt.

---

*Weiter mit [Kapitel 20 – Der Linux-Boot-Vorgang von innen](20-linux-boot-intern.md).*
