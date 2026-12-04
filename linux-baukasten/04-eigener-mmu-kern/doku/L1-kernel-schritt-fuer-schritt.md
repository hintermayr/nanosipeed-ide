# L1 — Kernel/Linux Schritt für Schritt bauen

Dieses Kapitel ist die **punktgenaue Nachbau-Anleitung**. Kapitel 19 erklärt *warum*
jeder Schalter so steht, S8 zeigt *wie* der Build innen funktioniert — hier bekommst
du jeden Befehl **einzeln**, mit erwarteter Ausgabe und einem Troubleshooting-Kasten
pro Schritt. Wer von oben nach unten durchgeht, hat am Ende ein bootfähiges
`Image` + `eigenkern.dtb` auf einer FAT32-microSD und eine geflashte Boot-Firmware,
die beides ins SDRAM lädt und den Kernel in S-Mode anspringt.

> **Ehrliche Einordnung vorweg:** Der **Bau-, Flash- und Lade-Weg funktioniert** —
> Firmware liest `IMAGE` und `BOARD.DTB` von der Karte ins SDRAM und springt den
> Kernel an. Der **Kernel-Boot selbst ist am Board noch in Debug**: er hängt früh
> (wenige Millisekunden nach der Relocation) stumm. Diese Anleitung bringt dich bis
> genau an diesen offenen Punkt und markiert ihn klar (Schritt 10).

---

## Schritt 0 — Überblick und Voraussetzungen

Es entstehen **drei** Bauprodukte mit **drei** Werkzeugketten:

```mermaid
flowchart TB
    src["linux-6.6.52 Quelle"]
    frag["kernel-fragment.config"]
    dts["eigenkern.dts"]
    initc["init.c"]
    img["arch/riscv/boot/Image · ca. 5,14 MB"]
    dtb["eigenkern.dtb · 797 B"]
    initbin["init · statisch · wenige KB"]
    sd["FAT32-microSD · IMAGE + BOARD.DTB"]
    fs["sd_linux.fs · Bitstream mit boot_sd.c"]
    board["Tang Nano 20K · Konsole an ttyUSB1"]

    src --> img
    frag --> img
    initc --> initbin
    initbin --> img
    dts --> dtb
    img --> sd
    dtb --> sd
    fs --> board
    sd --> board
```

Die drei Werkzeugketten und ihre Rollen:

| Produkt | Werkzeug | Grund |
|---|---|---|
| Linux-Kernel (inkl. vDSO) | `riscv64-linux-gnu-gcc` (apt: `gcc-riscv64-linux-gnu`) | Die vDSO braucht ein echtes `linux`-Target; bare-metal scheitert hier |
| `/init`, Boot-Firmware | `~/oss-cad-suite/bin/riscv-none-elf-gcc` (newlib/bare-metal) | `-nostdlib -static`, eigener Startcode, kein OS darunter |
| Device Tree | `scripts/dtc/dtc` (kernel-eigener Compiler) | `.dts` (Text) → `.dtb` (Binär), rein deklarativ |

**Benötigte Pakete (Debian/Ubuntu):**

```bash
sudo apt update
sudo apt install -y gcc-riscv64-linux-gnu wget flex bison libncurses-dev \
    build-essential bc libssl-dev
```

- `gcc-riscv64-linux-gnu` — die Linux-Cross-Toolchain für den Kernel.
- `flex bison` — der Kernel-Build braucht sie (u. a. für Kconfig/dtc-Generierung).
- `libncurses-dev` — nur falls du `make menuconfig` interaktiv nutzen willst.
- `bc libssl-dev` — Kbuild-Hilfswerkzeuge beim Kernel-Bau.

Die **zweite** Toolchain (`riscv-none-elf-gcc`) steckt in `~/oss-cad-suite/bin` und
wird nicht per apt installiert (siehe Toolchain-Setup des Projekts).

> **Platzbedarf:** Kernel-Tarball ~140 MB, entpackt + gebaut rechne mit **~2 GB**
> freiem Plattenplatz. Der erste Build dauert je nach CPU wenige Minuten.

**Arbeitsverzeichnis** für alle Kernel-Schritte ist der `linux/`-Ordner des
Projekts:

```bash
cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern/linux
```

> **Troubleshooting — Schritt 0**
> - `apt` findet `gcc-riscv64-linux-gnu` nicht → `universe`-Repo aktivieren
>   (`sudo add-apt-repository universe`) und `apt update` wiederholen.
> - Wenig Platz → der Build bricht später mit „No space left on device" ab;
>   vorher `df -h .` prüfen.

---

## Schritt 1 — Beide Toolchains prüfen

```bash
riscv64-linux-gnu-gcc --version
~/oss-cad-suite/bin/riscv-none-elf-gcc --version
```

**Erwartete Ausgabe (Versionen können abweichen):**

```text
riscv64-linux-gnu-gcc (Debian 12.2.0-...) 12.2.0
...
riscv-none-elf-gcc (xPack GNU RISC-V Embedded GCC ...) 13.2.0
```

Beide Compiler müssen **ohne Fehler** eine Version melden. Der erste baut den
Kernel, der zweite `/init` und die Boot-Firmware.

> **Troubleshooting — Schritt 1**
> - `riscv64-linux-gnu-gcc: command not found` → Paket `gcc-riscv64-linux-gnu`
>   fehlt (Schritt 0).
> - `riscv-none-elf-gcc: command not found` → `~/oss-cad-suite` nicht entpackt oder
>   Pfad falsch. Prüfe `ls ~/oss-cad-suite/bin/riscv-none-elf-gcc`.
> - **Nicht verwechseln:** Der Kernel wird mit dem `riscv64`-benannten Compiler
>   gebaut, obwohl es ein **32-Bit**-Kernel ist. Die Bitbreite macht nicht der Name,
>   sondern `ARCH=riscv` + die rv32-`.config` (`-march=rv32ima -mabi=ilp32`).

---

## Schritt 2 — Kernel-Quelle holen und entpacken

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz
```

**Erwartete Ausgabe:**

```text
... linux-6.6.52.tar.xz    100%[==================>] 139,XXM ...
```

Danach existiert der Ordner `linux-6.6.52/`. Kontrolle:

```bash
ls -d linux-6.6.52 && cat linux-6.6.52/Makefile | head -3
```

```text
linux-6.6.52
# SPDX-License-Identifier: GPL-2.0
VERSION = 6
PATCHLEVEL = 6
```

> **Hinweis:** Das Projekt-Skript `build-kernel.sh` macht genau das automatisch
> (lädt nach `linux-6.6.52/`, nutzt `KVER=6.6.52`). Dieses Kapitel zeigt die
> Einzelschritte, damit jeder Zwischenstand prüfbar ist. Wer es bequem will, ruft
> am Ende einfach `./build-kernel.sh` auf — es kapselt Schritt 2 bis 7.

> **Troubleshooting — Schritt 2**
> - Download bricht ab → URL exakt prüfen (`v6.x`, Dateiname `linux-6.6.52.tar.xz`).
> - `tar: xz: command not found` → `sudo apt install xz-utils`.
> - **Genau diese Version** (6.6.52) nehmen; andere Minor-Versionen können die
>   Config-Symbole leicht verschieben.

---

## Schritt 3 — Konfiguration erzeugen (Basis + Fragment + 4 Fixes)

Erst in den Kernel-Baum wechseln und die beiden Umgebungsvariablen setzen:

```bash
cd linux-6.6.52
export ARCH=riscv
export CROSS_COMPILE=riscv64-linux-gnu-
```

Basis-Konfiguration (32-Bit) setzen:

```bash
make rv32_defconfig
```

```text
#
# configuration written to .config
#
```

Jetzt unser Fragment darüberlegen. Das echte Fragment liegt im Projekt als
`linux/kernel-fragment.config` (es enthält zusätzlich die „Diät", die Grafik, Netz,
USB usw. entfernt). Der Merge:

```bash
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig
```

**Erwartete Ausgabe (Auszug):**

```text
Using .config as base
Merging ../kernel-fragment.config
...
#
# merged configuration written to .config
#
```

### Die VIER kritischen Fixes — was sie bewirken

Diese vier stehen im Fragment und entscheiden über **bootet / bootet nicht** bzw.
**passt in 8 MB / passt nicht**:

| # | Config-Zeile | Warum sie sein muss |
|---|---|---|
| 1 | `# CONFIG_RISCV_ISA_C is not set` | Unser Kern kann **keine Compressed-Befehle**. Ein Kernel mit C-Befehlen löst beim ersten komprimierten Befehl „illegaler Befehl" aus. |
| 2 | `# CONFIG_EFI is not set` | **Fieseste Falle:** `CONFIG_EFI` macht intern `select RISCV_ISA_C` — schaltet C **wieder an**, obwohl man es in Fix 1 ausgeschaltet hat. Nur mit EFI=aus bleibt C aus. UEFI braucht unser nackter SoC nicht. |
| 3 | `# CONFIG_STRICT_KERNEL_RWX is not set` | Sonst richtet der Linker `.text`/`.rodata`/`.data` auf **4-MB-Grenzen** aus (für Megapage-Rechte). Das rohe Image füllt die Lücken mit Nullen → **21 MB statt ~5 MB**. Passt nie in 8 MB. |
| 4 | SBI-Konsole: `CONFIG_HVC_RISCV_SBI=y`, `CONFIG_SERIAL_EARLYCON=y` (+ `CONFIG_RISCV_SBI`, `CONFIG_RISCV_SBI_V01`) | Linux nutzt die **SBI-Konsole** statt eines UART-Treibers, den wir nicht haben. `earlycon=sbi` gibt schon vor dem Treiber-Start aus. |

Kontrolle, dass alle vier wirklich in `.config` angekommen sind:

```bash
grep -E "RISCV_ISA_C|CONFIG_EFI |HVC_RISCV_SBI|STRICT_KERNEL_RWX|SERIAL_EARLYCON" .config
```

**Erwartete Ausgabe:**

```text
# CONFIG_RISCV_ISA_C is not set
# CONFIG_EFI is not set
CONFIG_HVC_RISCV_SBI=y
# CONFIG_STRICT_KERNEL_RWX is not set
CONFIG_SERIAL_EARLYCON=y
```

> **Troubleshooting — Schritt 3**
> - `RISCV_ISA_C` steht trotz Fragment wieder auf `=y` → **EFI ist noch an**. Prüfe
>   `grep CONFIG_EFI .config`; muss `# CONFIG_EFI is not set` sein. Danach
>   `make olddefconfig` erneut.
> - `merge_config.sh` meldet „not found" für Symbole → kein Fehler, nur Hinweis auf
>   Optionen, die diese Kernel-Version anders benennt. Entscheidend sind die vier
>   oben.
> - Unsicher, was eine Option tut → `make menuconfig`, mit `/` nach dem Symbol
>   suchen (nur zum **Erkunden**; Änderungen gehören ins Fragment, nicht ins Menü).

---

## Schritt 4 — Kernel bauen

```bash
make -j$(nproc) Image
```

`-j$(nproc)` nutzt alle CPU-Kerne. Gebaut wird nur das rohe `Image` (kein
`zImage`, keine Module — die sind abgeschaltet).

**Erwartete Ausgabe (Ende):**

```text
  ...
  OBJCOPY arch/riscv/boot/Image
  Kernel: arch/riscv/boot/Image is ready
```

Der erste Lauf dauert am längsten (alles neu). Danach baut Kbuild **inkrementell**
nur Geändertes.

> **Troubleshooting — Schritt 4**
> - Abbruch mit `__vdso_rt_sigreturn_offset undeclared` o. ä. → du baust mit der
>   **bare-metal**-Toolchain. `echo $CROSS_COMPILE` muss `riscv64-linux-gnu-` zeigen.
> - `flex: not found` / `bison: not found` → Pakete aus Schritt 0 nachinstallieren.
> - `No space left on device` → Platte voll (Schritt 0).
> - Sehr lange Grafik/DRM-Compiles → Fragment wurde nicht gemergt; `.config` ist das
>   nackte `rv32_defconfig`. Schritt 3 wiederholen.

---

## Schritt 5 — Image prüfen (Größe + keine Compressed-Befehle)

Zwei Kontrollen entscheiden, ob das Image für **unseren** Prozessor taugt.

**5a — Größe:**

```bash
ls -l arch/riscv/boot/Image
```

**Erwartete Ausgabe:**

```text
-rw-rw-r-- 1 user user 5394516 ... arch/riscv/boot/Image
```

Ziel: **ca. 5,14 MB (5 394 516 Bytes)**. Sind es ~21 MB, ist
`STRICT_KERNEL_RWX` noch an (Fix 3).

**5b — Null Compressed-Befehle:**

```bash
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"
```

**Erwartete Ausgabe:**

```text
0
```

Jede Zahl **größer als 0** bedeutet: Compressed-Befehle im Kernel → beim Boot
„illegaler Befehl". Dann Fix 1 **und** Fix 2 prüfen.

| Prüfung | Soll | Fehler deutet auf |
|---|---|---|
| `Image`-Größe | ~5,14 MB | ~21 MB → `STRICT_KERNEL_RWX` an (Fix 3) |
| `c.`-Instr-Zähler | `0` | `> 0` → `RISCV_ISA_C` an, meist weil `EFI` an (Fix 1/2) |

**Das 8-MB-Budget als Rechnung.** Warum ~5,14 MB das Ziel ist und 21 MB tödlich:

```text
   SDRAM gesamt         0x00800000 = 8 388 608 B = 8,00 MiB
 - Image                             5 394 516 B ≈ 5,14 MiB
 ----------------------------------------------------------
 = frei für Kernel-RAM             ≈ 2,9 MiB      (knapp, aber reicht zum Boot)

   Image mit STRICT_RWX ≈ 21 MB  >  8 MB          -> passt NIE
```

Der Kernel wird nach `0x80000000` geladen (4-MB-ausgerichtet, s. Schritt 10), das DTB
ans obere Ende nach `0x807F0000` (64 KiB unter dem SDRAM-Ende) — so kollidieren Kernel
(wächst von unten) und DTB (liegt oben) nie.

> **Troubleshooting — Schritt 5**
> - `objdump` findet `vmlinux` nicht → im Kernel-Baum bleibt `vmlinux` nach `make`
>   im Wurzelverzeichnis. Prüfe `ls -l vmlinux`.
> - Zähler > 0, obwohl EFI aus → `make olddefconfig` nach dem Fragment-Merge
>   vergessen; danach `make -j$(nproc) Image` neu.

---

## Schritt 6 — Device Tree (DTB) bauen

Der Kernel bringt seinen eigenen `dtc` mit. Erst bauen, dann unsere `eigenkern.dts`
übersetzen:

```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
ls -l ../eigenkern.dtb
```

**Erwartete Ausgabe:**

```text
-rw-rw-r-- 1 user user 797 ... ../eigenkern.dtb
```

Das DTB ist **797 Bytes** groß. Es beschreibt unsere Hardware deklarativ:

| Eigenschaft im DTS | Wert | Bedeutung |
|---|---|---|
| `bootargs` | `console=hvc0 earlycon=sbi rdinit=/init keep_bootcon loglevel=8` | Konsole über SBI, `/init` direkt starten |
| `memory@80000000` `reg` | `<0x80000000 0x00800000>` | 8 MB SDRAM ab 0x80000000 |
| `riscv,isa` | `"rv32ima"` | **ohne C** — genau unsere Extensions |
| `mmu-type` | `"riscv,sv32"` | Sv32-Paging |
| `timebase-frequency` | `27000000` | mtime-Takt = 27 MHz |

Kurz prüfen, dass es ein gültiges DTB ist (Magic `d00dfeed`):

```bash
od -An -tx1 -N4 ../eigenkern.dtb
```

```text
 d0 0d fe ed
```

> **Troubleshooting — Schritt 6**
> - `scripts/dtc/dtc: No such file` → `make scripts_dtc` zuerst. Fällt das aus,
>   notfalls System-`dtc` (`sudo apt install device-tree-compiler`).
> - DTB deutlich größer/kleiner als 797 B → anderes `eigenkern.dts` benutzt; prüfe,
>   dass du die Projekt-DTS aus `linux/` übersetzt hast.
> - Magic ist nicht `d00dfeed` → Datei ist kein DTB (falsche `-O`-Option).

---

## Schritt 7 — `/init` bauen und als initramfs einbetten

`/init` ist das erste Userspace-Programm (PID 1). Es ist **statisch, ohne libc**
(glibc passt nicht in 8 MB) und setzt rohe Syscalls per `ecall` ab (write=64,
nanosleep=101). Gebaut mit der **bare-metal**-Toolchain:

```bash
~/oss-cad-suite/bin/riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os \
    -ffreestanding -nostdlib -static -fno-pic -o ../init ../init.c
~/oss-cad-suite/bin/riscv-none-elf-strip ../init
wc -c < ../init
```

**Erwartete Ausgabe:**

```text
<wenige tausend> 
```

Das `init` wird über die initramfs-Liste (`linux/initramfs.list`) in den Kernel
eingebettet — darum zeigt `CONFIG_INITRAMFS_SOURCE` im Fragment auf diese Liste. Die
Liste enthält `/init`, `/dev` und `/dev/console`:

```text
dir /dev 755 0 0
nod /dev/console 644 0 0 c 5 1
file /init <pfad-zu-init> 755 0 0
```

> **Wichtig:** `/init` darf **nie enden** — sonst paniced der Kernel („init
> exited"). Deshalb läuft es nach der Begrüßung in einer Endlosschleife mit
> `nanosleep` (Heartbeat-Punkt alle ~2 s).

> **Bequemer Gesamtlauf:** Genau Schritt 2–7 steckt im Projekt-Skript. Statt alles
> einzeln reicht:
> ```bash
> cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern/linux
> ./build-kernel.sh
> ```
> Es baut `/init`, holt/konfiguriert/baut den Kernel, kompiliert das DTB und gibt am
> Ende die Image-Größe aus (der entscheidende 8-MB-Test).

> **Troubleshooting — Schritt 7**
> - Kernel paniced „Kernel panic - not syncing: No working init found" →
>   initramfs-Pfad in der Liste falsch oder `/init` nicht ausführbar (755).
> - `/init` mit der **Linux**-Toolchain gebaut → zieht ungewollt libc-Abhängigkeiten;
>   immer `riscv-none-elf-gcc` + `-nostdlib -static` nehmen.

---

## Schritt 8 — SD-Karte vorbereiten (FAT32, Image + DTB kopieren)

Die Boot-Firmware liest **zwei** Dateien von einer **FAT32**-microSD. Die Namen
müssen im **8.3-Format in GROSSSCHREIBUNG** stehen, weil die Firmware exakt nach
`IMAGE` und `BOARD.DTB` sucht:

| Datei auf der Karte | Quelle | Lädt die Firmware nach |
|---|---|---|
| `IMAGE` | `arch/riscv/boot/Image` | `0x80000000` (SDRAM-Anfang) |
| `BOARD.DTB` | `eigenkern.dtb` | `0x807F0000` |

Karte als FAT32 formatieren (Beispiel — **Gerät prüfen, nicht blind kopieren!**):

```bash
lsblk                       # das richtige Gerät finden, z.B. /dev/sdX1
sudo mkfs.vfat -F 32 /dev/sdX1
```

Mounten und die zwei Dateien mit **Großbuchstaben-Namen** kopieren:

```bash
sudo mkdir -p /mnt/sd
sudo mount /dev/sdX1 /mnt/sd
sudo cp arch/riscv/boot/Image /mnt/sd/IMAGE
sudo cp ../eigenkern.dtb      /mnt/sd/BOARD.DTB
sync
ls -l /mnt/sd
sudo umount /mnt/sd
```

**Erwartete Ausgabe von `ls`:**

```text
-rwxr-xr-x 1 root root 5394516 ... IMAGE
-rwxr-xr-x 1 root root     797 ... BOARD.DTB
```

> **Troubleshooting — Schritt 8**
> - Firmware meldet später „IMAGE nicht gefunden" → Datei heißt `Image` statt
>   `IMAGE` oder liegt in einem Unterordner. Beide Dateien gehören ins **Wurzel**-
>   Verzeichnis, Name in Großbuchstaben.
> - „FAT32-Mount fehlgeschlagen" → Karte ist exFAT/NTFS, nicht FAT32. Neu mit
>   `mkfs.vfat -F 32` formatieren.
> - Karte zu groß für FAT32 im GUI-Tool → `-F 32` erzwingt FAT32 auch bei großen
>   Karten.

---

## Schritt 9 — Bitstream mit Boot-Firmware flashen

Der Bitstream `sd_linux.fs` enthält den kombinierten SoC (eigener Kern + 32-Bit-
SDRAM + SD-Controller) **und** die Boot-Firmware `boot_sd.c` im BRAM. Bauen:

```bash
cd /home/mammut/C_programs/nanosipeed_ide/linux-baukasten/04-eigener-mmu-kern
./build_sd_linux.sh
```

**Erwartete Ausgabe (Ende):**

```text
   Bitstream: sd_linux.fs (<...> Bytes)
FERTIG. Flashen (ttyUSB1 schliessen!):  .../openFPGALoader -b tangnano20k sd_linux.fs
```

Dann flashen — **wichtig: `/dev/ttyUSB1` muss geschlossen sein** (kein picocom/
screen offen), sonst scheitert der Zugriff:

```bash
~/oss-cad-suite/bin/openFPGALoader -b tangnano20k sd_linux.fs
```

**Erwartete Ausgabe:**

```text
write to ram
Done
```

> **Board-Ports:** `ttyUSB0` = JTAG (zum Flashen/Debuggen), `ttyUSB1` = UART-Konsole.
> Nicht verwechseln.

> **Troubleshooting — Schritt 9**
> - `openFPGALoader` findet das Board nicht → USB-Kabel/Rechte prüfen
>   (`sudo` oder udev-Regel).
> - Flashen hängt oder bricht ab → eine offene Konsole auf `ttyUSB1` blockiert.
>   Erst picocom/screen beenden, dann flashen.
> - Firmware „< 16384 Bytes für BRAM" überschritten → `boot_sd.c` zu groß; das
>   Skript meldet die Firmware-Größe oben.

---

## Schritt 10 — Konsole öffnen und booten

Konsole auf `ttyUSB1` mit **115200 Baud** öffnen:

```bash
picocom -b 115200 /dev/ttyUSB1
# Alternative:
# screen /dev/ttyUSB1 115200
```

Dann das Board neu starten (Reset-Knopf oder Strom). Die **Boot-Firmware** gibt
zuerst aus (das ist der Teil, der verlässlich funktioniert):

```text
== Kernel von SD laden (FAT32) ==
SD bereit.
FAT32: bps=512 spc=... rootClus=...
Lade IMAGE -> 0x80000000 ...
Lade BOARD.DTB -> 0x807F0000 ...
Geladen. ksz=5394516 dsz=797
K[0..3]: ... DTB0=edfe0dd0
Starte Linux (S-Mode)...
 [ARMED mtime=...]
```

- `ksz=5394516` bestätigt: das ganze Image kam an.
- `dsz=797` bestätigt: das DTB kam an.
- `DTB0=edfe0dd0` ist das DTB-Magic `d00dfeed` (little-endian gelesen) — die
  Firmware hat eine **gültige** DTB im SDRAM.
- `[ARMED ...]` = der Watchdog/PC-Sampler ist scharf; feuert der Kernel nicht,
  druckt ein M-Timer-Tick den Hänge-Punkt (`mepc`/`scause`/`sepc`/`stvec`).

**Wenn der Kernel durchbootet** (Zielbild), erscheint die SBI-earlycon-Ausgabe und
am Ende `/init`:

```text
[    0.000000] Linux version 6.6.52 ...
[    0.000000] Machine model: NanoSipeed Tang Nano 20K (eigener RV32IMA-Kern)
...
========================================
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
========================================
```

> **Offener Punkt (ehrlich):** Aktuell **hängt der Kernel am Board früh** — rund
> 3 ms nach der Relocation, noch bevor die ersten `printk`-Zeilen durchkommen. Der
> Lade- und Sprung-Weg (alles bis `Starte Linux (S-Mode)...`) ist bewiesen; die
> „letzte Meile" des Kernel-Boots ist Gegenstand laufender Fehlersuche (siehe
> Debugging-Kapitel). Die Firmware-Diagnose (`[ARMED]` + PC-Sampler) ist genau dafür
> eingebaut.

> **Troubleshooting — Schritt 10**
> - Gar keine Ausgabe → falsche Baudrate (muss **115200**) oder falscher Port
>   (`ttyUSB1`, nicht `ttyUSB0`).
> - „SD nicht bereit (CTRL=...)" → Karte nicht erkannt; neu stecken, FAT32 prüfen.
> - Firmware-Ausgaben kommen, aber nach `Starte Linux...` **Stille** → genau der
>   oben beschriebene offene Kernel-Hang; die `[ARMED]`-Diagnose liefert den
>   Hänge-PC.

---

## Schritt 11 — Troubleshooting-Gesamtkatalog

| Symptom | Wahrscheinliche Ursache | Abhilfe |
|---|---|---|
| `Image` ist ~21 MB | `CONFIG_STRICT_KERNEL_RWX=y` (Fix 3 fehlt) | Fragment prüfen, `make olddefconfig`, neu bauen |
| `objdump`-Zähler > 0 (Compressed drin) | `RISCV_ISA_C=y`, meist weil `EFI=y` | Fix 1 **und** Fix 2, dann `make olddefconfig` + Image neu |
| vDSO-Fehler beim Bauen | bare-metal-Compiler statt Linux-Toolchain | `CROSS_COMPILE=riscv64-linux-gnu-` setzen |
| „No working init found" (Panic) | initramfs-Pfad/Rechte falsch | `/init` auf 755, Pfad in `initramfs.list` prüfen |
| Firmware: „IMAGE nicht gefunden" | Dateiname nicht `IMAGE` (8.3, GROSS) oder Unterordner | Datei als `IMAGE` ins Karten-Wurzelverz. kopieren |
| Firmware: „BOARD.DTB nicht gefunden" | DTB-Name nicht `BOARD.DTB` | als `BOARD.DTB` ins Wurzelverz. kopieren |
| Firmware: „FAT32-Mount fehlgeschlagen" | Karte ist exFAT/NTFS | `mkfs.vfat -F 32` neu formatieren |
| `DTB0` ist **nicht** `edfe0dd0` | DTB beschädigt/falsch kopiert | Schritt 6 + 8 wiederholen |
| Flashen scheitert/hängt | Konsole auf `ttyUSB1` offen | picocom/screen schließen, dann flashen |
| Keine Konsolenausgabe | falsche Baud/Port | **115200** auf `ttyUSB1` |
| Stille **nach** `Starte Linux...` | **offener Kernel-Hang** (~3 ms nach Relocation) | bekannter Debug-Punkt; `[ARMED]`-PC-Sampler auswerten |

---

## Schritt 12 — Fehlerbehebung: die drei klassischen Fehler im Detail

Drei Fehler trafen im Projekt **real** auf und kosten Anfänger regelmäßig Stunden.
Hier jeder mit Fehlertext, Ursache, Diagnose und Fix — so erkennt man sie sofort
wieder.

### 12.1 Der vDSO-Build-Fehler (falsche Toolchain)

**Fehlertext (typisch):**

```text
error: '__vdso_rt_sigreturn_offset' undeclared
arch/riscv/kernel/vdso/... : recipe failed
```

**Ursache:** Der Kernel baut eine **vDSO** — eine winzige shared library, die er
später in jeden Userspace-Prozess einblendet (für schnelle Syscalls wie
`gettimeofday`). Shared-Library-Code setzt ein echtes **`linux`-Target** im Compiler
voraus. Die bare-metal-`riscv-none-elf-gcc` (newlib, Target `none`) kann das nicht und
bricht genau am vDSO-Schritt ab.

**Diagnose:**

```bash
echo $CROSS_COMPILE        # MUSS  riscv64-linux-gnu-  zeigen
which ${CROSS_COMPILE}gcc  # darf NICHT auf ~/oss-cad-suite/... zeigen
```

**Fix:** Den Kernel mit der **Linux**-Toolchain bauen, nur `/init`/Firmware mit der
bare-metal:

```bash
export CROSS_COMPILE=riscv64-linux-gnu-   # Kernel
# /init dagegen weiterhin:  ~/oss-cad-suite/bin/riscv-none-elf-gcc ...
```

> 💡 Merke: **zwei** Toolchains, bewusst getrennt. Der Name `riscv64` ist korrekt,
> obwohl der Kernel 32-Bit ist — die Bitbreite macht `-march=rv32ima -mabi=ilp32`.

### 12.2 RVC kommt durch EFI zurück (Compressed-Befehle trotz Fix 1)

**Symptom:** Man hat `# CONFIG_RISCV_ISA_C is not set` gesetzt, trotzdem meldet der
objdump-Test (Schritt 5b) eine Zahl **> 0**, oder am Board kommt ganz früh
„illegaler Befehl".

**Ursache:** `CONFIG_EFI` (standardmäßig **an**) enthält intern
`select RISCV_ISA_C`. Ein `select` **sticht** den `is not set`-Wunsch des Nutzers —
`make olddefconfig` schaltet C also stillschweigend wieder an.

**Diagnose:**

```bash
grep -rn "select RISCV_ISA_C" arch/riscv/Kconfig   # zeigt den Selektor (EFI)
grep -E "CONFIG_EFI |RISCV_ISA_C" .config          # beide prüfen!
```

Ist `CONFIG_EFI=y`, steht `RISCV_ISA_C` garantiert ebenfalls auf `y`, egal was man
wollte.

**Fix:** EFI **mit** abschalten, danach `olddefconfig` und Image neu:

```text
# CONFIG_RISCV_ISA_C is not set
# CONFIG_EFI is not set          <-- ohne diese Zeile bleibt C an!
```

```bash
make olddefconfig
make -j$(nproc) Image
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # jetzt 0
```

### 12.3 Das zu große Image (21 MB statt 5 MB)

**Symptom:** `ls -l arch/riscv/boot/Image` zeigt **~21 MB**. Auf die SD/den SDRAM
passt es nicht, oder die Firmware meldet „Image zu groß".

**Ursache:** `CONFIG_STRICT_KERNEL_RWX=y` richtet `.text`, `.rodata` und `.data`
jeweils auf **4-MiB-Grenzen** aus (für getrennte Megapage-Rechte). Das rohe `Image`
schreibt die Lücken dazwischen als **Null-Padding** heraus → aus ~4,5 MB Inhalt werden
~21 MB (≈ 16 MB Nullen).

**Diagnose:**

```bash
grep STRICT_KERNEL_RWX .config    # darf NICHT =y sein
riscv64-linux-gnu-readelf -S vmlinux | grep -E "\.text|\.rodata|\.data"
# Mit RWX=y springen die Adressen in 0x400000-Schritten (4 MiB)
```

**Fix:**

```text
# CONFIG_STRICT_KERNEL_RWX is not set
```

```bash
make olddefconfig
make -j$(nproc) Image
ls -l arch/riscv/boot/Image       # jetzt ~5,14 MB
```

### 12.4 Schnell-Entscheidungsbaum

```mermaid
flowchart TD
    S{"Build/Boot schlägt fehl"}
    S -->|"Build bricht mit vDSO-Fehler ab"| A["falsche Toolchain -> 12.1"]
    S -->|"objdump-Zähler > 0 / Illegal instr."| B["RVC durch EFI -> 12.2"]
    S -->|"Image ~21 MB"| C["STRICT_RWX -> 12.3"]
    S -->|"stumm nach 'Starte Linux...'"| D["offener Kernel-Hang -> Schritt 10"]
```

---

## Zusammenfassung

- **Drei Produkte, drei Toolchains:** Kernel-`Image` (glibc-Cross-Compiler, inkl.
  vDSO), `eigenkern.dtb` (kernel-eigener `dtc`), `/init` (bare-metal, statisch).
- **Vier kritische Config-Fixes:** `RISCV_ISA_C` aus, **EFI aus** (sonst kommt C
  zurück), **`STRICT_KERNEL_RWX` aus** (sonst 21-MB-Padding), **SBI-Konsole** an.
- **Zwei Pflicht-Kontrollen:** Image ~5,14 MB **und** null Compressed-Befehle.
- **SD + Flash:** `IMAGE` + `BOARD.DTB` (8.3-GROSS) auf FAT32; Firmware
  `sd_linux.fs` lädt nach `0x80000000` / `0x807F0000` und springt nach S-Mode.
- **Konsole:** `ttyUSB1` @115200; die Firmware-Ausgaben bis `Starte Linux...` sind
  bewiesen, der Kernel-Boot selbst ist der **offene Debug-Punkt**.
- **Drei klassische Fehler** (Schritt 12): vDSO-Fehler = falsche Toolchain; RVC trotz
  Fix 1 = EFI noch an; 21-MB-Image = `STRICT_KERNEL_RWX` noch an. Jeder hat eine
  eindeutige Diagnose (`echo $CROSS_COMPILE`, objdump-Zähler, `ls -l Image`).
```
