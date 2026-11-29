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

⚠️ **Genau diese Version (6.6.52).** Andere Minor-Versionen verschieben manchmal
Config-Symbole oder ziehen Abhängigkeiten anders — dann stimmen die vier Fixes unten
nicht mehr buchstabengetreu. Wer reproduzierbar bauen will, nagelt den Tag fest:

```bash
sha256sum linux-6.6.52.tar.xz          # Prüfsumme gegen kernel.org vergleichen
cat linux-6.6.52/Makefile | head -5    # VERSION=6 PATCHLEVEL=6 SUBLEVEL=52
```

Die beiden Umgebungsvariablen `ARCH` und `CROSS_COMPILE` sind der Dreh- und Angelpunkt
des ganzen Builds:

| Variable | Wert | Was sie bewirkt |
|---|---|---|
| `ARCH` | `riscv` | wählt den Zweig `arch/riscv/` (Linker-Skript, `head.S`, defconfigs) |
| `CROSS_COMPILE` | `riscv64-linux-gnu-` | Präfix vor **jedem** Werkzeug: ruft `riscv64-linux-gnu-gcc`, `-ld`, `-objcopy` … |

Man kann sie auch bei jedem `make` direkt mitgeben
(`make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- …`) — das Ergebnis ist identisch.
`export` spart nur Tipparbeit.

## 19.3 Die Basis-Konfiguration

Der Kernel hat tausende Konfigurationsoptionen. Wir starten von `rv32_defconfig`
(32-Bit-Basis) und ergänzen ein **Fragment** mit unseren Anpassungen:
```bash
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config kernel-fragment.config
make olddefconfig
```

Was die drei Zeilen tun:

| Befehl | Wirkung |
|---|---|
| `make rv32_defconfig` | schreibt eine **erprobte** 32-Bit-Grundkonfiguration nach `.config` (kommt aus `arch/riscv/configs/rv32_defconfig`) |
| `merge_config.sh -m` | legt unser Fragment **über** die Basis; `-m` = nur mergen, nicht gleich `olddefconfig` laufen lassen |
| `make olddefconfig` | füllt alle durch den Merge offen gewordenen Fragen **ohne Rückfrage** mit den Defaults und löst `select`/`depends on` auf |

⚠️ Das abschließende `make olddefconfig` ist **nicht optional**: Erst hier greifen die
`select`-Abhängigkeiten (etwa „EFI zieht RISCV_ISA_C nach"). Wer es vergisst, baut aus
einer halbfertigen `.config` und wundert sich, dass trotz Fragment wieder C drin ist.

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

So macht man die versteckte Abhängigkeit selbst sichtbar:

```bash
grep -rn "select RISCV_ISA_C" arch/riscv/Kconfig
# zeigt, dass config EFI (und ggf. andere) RISCV_ISA_C per select erzwingt
```

Die Mechanik dahinter: Ein `select FOO` in Kconfig schaltet `FOO` **hart** an und
ignoriert, dass der Nutzer es per Fragment auf `n` wollte — `select` sticht den
Wunsch des Nutzers. Solange also irgendeine *aktive* Option `RISCV_ISA_C` selektiert,
kommt C zurück, egal wie oft man `# CONFIG_RISCV_ISA_C is not set` schreibt. Erst wenn
der **Selektor** (hier `EFI`) selbst aus ist, bleibt C aus. Merksatz: *Eine
`is not set`-Zeile verliert immer gegen ein `select` von woanders.*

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

So macht man die 4-MB-Sprünge selbst sichtbar — die Startadressen von `.text`,
`.rodata`, `.init` und `.data` liegen mit RWX jeweils ein Vielfaches von `0x400000`
(= 4 MiB) auseinander:

```bash
riscv64-linux-gnu-readelf -S vmlinux | grep -E "\.text|\.rodata|\.data|\.init"
# Mit STRICT_KERNEL_RWX=y: Adressen springen in 0x400000-Schritten
# Ohne:                    Abschnitte folgen dicht aufeinander
```

Die Rechnung, warum aus 4,5 MB plötzlich 21 MB werden: Vier Abschnitte, jeder auf die
nächste 4-MiB-Grenze geschoben, plus der Rest → grob `5 × 4 MiB ≈ 20–21 MB`. Das rohe
`Image` kennt keine „Löcher": `objcopy -O binary` schreibt jedes Byte zwischen erstem
und letztem Abschnitt **wirklich** heraus, die Lücken als Nullen. Der ELF `vmlinux`
bleibt dabei klein (er speichert Lücken nur als Adressangabe) — deshalb sieht man die
Explosion erst am `Image`, nicht am `vmlinux`.

### Fix 4 – Konsole über SBI
```
CONFIG_RISCV_SBI=y
CONFIG_RISCV_SBI_V01=y
CONFIG_HVC_RISCV_SBI=y
CONFIG_SERIAL_EARLYCON=y
```
Damit nutzt Linux die SBI-Konsole ([Kapitel 16](16-sbi.md)) statt eines UART-
Treibers, den wir nicht haben. Die vier Symbole spielen zusammen:

| Symbol | Rolle |
|---|---|
| `CONFIG_RISCV_SBI=y` | Grund-Unterstützung für die SBI-Schnittstelle (unsere M-Mode-Firmware) |
| `CONFIG_RISCV_SBI_V01=y` | die **alte** SBI-v0.1-Konsolen-Calls (`console_putchar`) — genau was unsere Firmware anbietet |
| `CONFIG_HVC_RISCV_SBI=y` | der „hvc0"-Terminaltreiber, der über die SBI ausgibt |
| `CONFIG_SERIAL_EARLYCON=y` | erlaubt `earlycon=…`, also Ausgabe **bevor** der echte Treiber läuft |

Die Konfig allein genügt nicht — die **Bootargs** müssen die Konsole auch anwählen.
Darum steht in der DTS (`chosen { bootargs = … }`):

```
earlycon=sbi console=hvc0
```

- `earlycon=sbi` — ganz früher Draht direkt auf die SBI; die allerersten `printk`
  erscheinen schon, bevor Treiber initialisiert sind. Unverzichtbar zum Debuggen eines
  stummen Boots.
- `console=hvc0` — die „richtige" Konsole, sobald der hvc-Treiber steht.
- `keep_bootcon` — verhindert, dass Linux die earlycon abschaltet, sobald `console=`
  übernimmt (sonst verliert man Ausgaben im Übergang).

⚠️ Ohne `CONFIG_RISCV_SBI_V01` fällt der v0.1-Konsolen-Call weg — unsere Firmware
spricht aber genau diese alte Variante. Dann bleibt der Kernel **stumm**, obwohl er
läuft.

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
`-j$(nproc)` nutzt alle CPU-Kerne; der erste Lauf baut alles neu (Minuten), danach
baut Kbuild **inkrementell** nur Geändertes. Am Ende steht:

```text
  OBJCOPY arch/riscv/boot/Image
  Kernel: arch/riscv/boot/Image is ready
```

Danach die zwei entscheidenden Kontrollen:
```bash
ls -l arch/riscv/boot/Image
# Ziel: ~5 MB (5 394 516 B).  21 MB = STRICT_KERNEL_RWX noch an!
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"
# muss 0 sein – sonst sind Compressed-Befehle drin (Fix 1/2 prüfen)
```
Erst wenn das Image ~5 MB groß ist **und** null Compressed-Befehle enthält, ist der
Kernel für unseren Prozessor brauchbar.

**Warum funktioniert der objdump-Test?** `objdump -d` disassembliert `vmlinux`. Alle
komprimierten RVC-Befehle beginnen im GNU-Assembler-Mnemonik mit `c.` (z. B. `c.addi`,
`c.lw`, `c.jr`). Das Muster `\sc\.[a-z]` (Whitespace, dann `c.`, dann Kleinbuchstabe)
zählt genau diese Zeilen. `-c` lässt `grep` nur die Trefferzahl ausgeben. Steht dort
eine `0`, enthält der gesamte Kernel **keinen einzigen** 16-Bit-Befehl — unser Kern
ohne C-Extension kann ihn also garantiert ausführen. Jede Zahl > 0 heißt: Beim ersten
dieser Befehle löst die Hardware „illegaler Befehl" aus, meist noch vor der ersten
Ausgabe.

> 💡 Man prüft bewusst **`vmlinux`** (das ELF mit Symbolen), nicht `Image` — nur im
> ELF trennt der Disassembler Code sauber von Daten. Ein `objdump` über das rohe
> `Image` würde Datenbytes fälschlich als Befehle deuten und falsche Treffer melden.

## 19.7 Den Device-Tree bauen

Der Kernel bringt seinen eigenen Device-Tree-Compiler mit:
```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o eigenkern.dtb eigenkern.dts
```
Heraus kommt ein **797-Byte**-DTB, das die Boot-Chain ([Kapitel 17](17-boot-chain.md))
ins SDRAM lädt. Die `-I`/`-O`-Flags wählen Ein- und Ausgabeformat (`dts` = Text,
`dtb` = Binär). Kurz prüfen, dass wirklich ein gültiges DTB herauskam (Magic-Zahl
`d00dfeed`, big-endian):

```bash
ls -l eigenkern.dtb              # ~797 Bytes
od -An -tx1 -N4 eigenkern.dtb    # -> d0 0d fe ed
```

Die wichtigsten Felder der `eigenkern.dts` und was sie dem Kernel sagen:

| DTS-Feld | Wert | Bedeutung |
|---|---|---|
| `memory@80000000` `reg` | `<0x80000000 0x00800000>` | 8 MB SDRAM ab `0x80000000` |
| `riscv,isa` | `"rv32ima"` | **ohne C** — exakt unsere Extensions |
| `mmu-type` | `"riscv,sv32"` | Sv32-Paging (32-Bit, 2-stufig) |
| `timebase-frequency` | `27000000` | mtime-Takt = 27 MHz (für Zeitrechnung/Delays) |
| `chosen`/`bootargs` | `console=hvc0 earlycon=sbi rdinit=/init keep_bootcon loglevel=8` | Konsole über SBI, `/init` als PID 1, maximal gesprächig |

> ⚠️ **Hardware und DTB müssen übereinstimmen.** Steht im DTB z. B. `rv32imac`
> (mit C) oder eine falsche `timebase-frequency`, verhält sich der Kernel falsch,
> obwohl das Image korrekt gebaut ist. Der Device-Tree ist die *Wahrheit* über die
> Hardware — er muss zu dem passen, was der SoC wirklich kann (siehe die Fixes oben).

## 19.8 Die Toolchain-Falle: vDSO

⚠️ **Falle (real).** Ein erster Versuch baute den Kernel mit der bare-metal-
Toolchain `riscv-none-elf-gcc`. Er brach ab mit
`error: '__vdso_rt_sigreturn_offset' undeclared`. Grund: Die **vDSO** (eine kleine
gemeinsame Bibliothek, die der Kernel in jeden Prozess einblendet) lässt sich mit
der bare-metal-Toolchain nicht bauen – sie braucht echte „shared library"-
Unterstützung. Die Linux-gerichtete `riscv64-linux-gnu-gcc` kann es. Deshalb: Kernel
mit der Linux-Toolchain, `/init` mit der bare-metal-Toolchain.

## 19.9 Die komplette Build-Prozedur am Stück

Alle Schritte dieses Kapitels in einer kopierbaren Folge — das ist genau, was das
Projekt-Skript `linux/build-kernel.sh` kapselt:

```bash
# (0) in den Projekt-Ordner, Toolchains stehen bereit
cd linux-baukasten/04-eigener-mmu-kern/linux

# (1) /init bauen (bare-metal-Toolchain, ohne libc)
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -fno-pic -o init init.c
riscv-none-elf-strip init

# (2) Kernel holen
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz
cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-

# (3) konfigurieren: Basis + Fragment + Fixes auflösen
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig

# (3b) kontrollieren, dass die vier Fixes wirklich sitzen
grep -E "RISCV_ISA_C|CONFIG_EFI |HVC_RISCV_SBI|STRICT_KERNEL_RWX" .config

# (4) bauen
make -j$(nproc) Image

# (5) prüfen: Größe UND keine Compressed-Befehle
ls -l arch/riscv/boot/Image                               # ~5,14 MB
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # 0

# (6) Device-Tree
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
```

Kommen bei (5) **~5,14 MB** und **`0`** heraus, ist der Kernel fertig und passt zu
unserem Prozessor. Jede Abweichung zeigt genau auf einen der vier Fixes zurück.

## 19.10 Größen- und Alignment-Mathematik

Warum „passt / passt nicht" kein Bauchgefühl ist, sondern eine Rechnung:

| Größe | Wert | Hex |
|---|---|---|
| SDRAM gesamt | 8 MiB = 8 388 608 B | `0x00800000` |
| Image (fertig) | 5 394 516 B ≈ 5,14 MiB (5268 KiB) | — |
| Ladeadresse Kernel | 2 147 483 648 | `0x80000000` |
| Ladeadresse DTB | — | `0x807F0000` |
| freier RAM nach dem Image | ≈ 2,9 MiB | — |

Die DTB liegt bewusst **ganz oben**: `0x807F0000 − 0x80000000 = 0x7F0000` = 8 128 KiB,
also 64 KiB unter dem SDRAM-Ende. So kollidiert sie nie mit dem wachsenden Kernel am
unteren Ende.

**Warum 4-MB-ausgerichtet laden?** Die frühe MMU-Einrichtung (`setup_vm` in
`arch/riscv/mm/init.c`) mappt den Kernel über einen **PMD-Eintrag** (eine „Megapage").
Ein PMD deckt bei Sv32 genau 4 MiB ab und verlangt, dass die physische Startadresse
ein Vielfaches von 4 MiB ist. `0x80000000` ist durch `0x400000` teilbar — passt.
Lädt man krumm (z. B. `0x80001000`), schlägt intern ein `BUG_ON`/`PMD_ALIGN` zu und
der Kernel stirbt **vor** der ersten Ausgabe. Darum fällt der SDRAM-Anfang als
Ladeadresse so günstig: Er ist von Natur aus 4-MB-ausgerichtet.

**Warum sprengt STRICT_KERNEL_RWX das Budget?** Siehe Fix 3: Vier Abschnitte, jeder
auf die nächste 4-MiB-Grenze geschoben → `≈ 5 × 4 MiB = 20–21 MB` rohes Image. `21 MB`
in `8 MB` ist unmöglich — deshalb ist Fix 3 kein Schönheits-, sondern ein
Überlebens-Schalter.

## 19.11 Troubleshooting-Tabelle

| Symptom | Wahrscheinliche Ursache | Abhilfe |
|---|---|---|
| Build bricht mit `__vdso_rt_sigreturn_offset undeclared` ab | Kernel mit bare-metal-`riscv-none-elf-gcc` gebaut | `CROSS_COMPILE=riscv64-linux-gnu-` setzen (19.8) |
| `Image` ist ~21 MB statt ~5 MB | `STRICT_KERNEL_RWX` noch an (Fix 3 fehlt) | Fragment + `make olddefconfig`, neu bauen |
| objdump-Zähler > 0 (Compressed drin) | `RISCV_ISA_C=y`, meist weil `EFI=y` | Fix 1 **und** Fix 2, dann `olddefconfig` + Image neu |
| `RISCV_ISA_C` kippt nach `olddefconfig` wieder auf `y` | `select` von EFU/EFI sticht die `is not set`-Zeile | `# CONFIG_EFI is not set` setzen (Fix 2) |
| sehr lange DRM/Netz/USB-Compiles | Fragment nicht gemergt, `.config` = nacktes defconfig | 19.3 wiederholen |
| Kernel „paniced: no init found" | initramfs-Pfad/Rechte falsch | `/init` auf 755, Pfad in `initramfs.list` prüfen |
| DTB-Magic ≠ `d00dfeed` | falsche `-O`-Option oder Datei kein DTB | `dtc` mit `-O dtb` neu (19.7) |
| Kernel läuft, bleibt aber stumm | `CONFIG_RISCV_SBI_V01` fehlt oder falsche Bootargs | `RISCV_SBI_V01=y`, `earlycon=sbi console=hvc0` (Fix 4) |

## 19.12 Zusammenfassung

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
