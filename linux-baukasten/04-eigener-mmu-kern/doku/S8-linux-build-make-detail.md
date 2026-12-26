# S8 – Der Linux-Build superausführlich: vom Quelltext zum Image

Kapitel 19 und S5 zeigen *dass* man den Kernel baut. Dieses Kapitel zeigt *wie* der
Bau im Innersten abläuft – jeder Schritt, jedes Werkzeug, jede Datei, jede
Make-Regel. Es ist bewusst als **Nachschlagewerk zum Mitmachen** geschrieben: Wer
hier Zeile für Zeile folgt, baut am Ende reproduzierbar ein bootfähiges
RISC-V-Linux-Image und versteht, warum jeder Schalter so steht.

> **Zielbild:** Aus Millionen Zeilen C-Quelltext soll eine einzige Datei `Image`
> (wenige MB) entstehen, die unsere SBI-Firmware ins SDRAM lädt und anspringt. Dazu
> kommen ein **Device Tree Blob** (`.dtb`) und ein winziges **Init-Programm**.

## S8.1 Die große Landkarte

```mermaid
flowchart TB
    subgraph Eingang
        SRC["Kernel-Quelltext<br/>(linux-src/)"]
        CFG[".config<br/>(Konfiguration)"]
        DTS["eigenkern.dts<br/>(Device Tree)"]
        INIT["init.c<br/>(statisches /init)"]
    end
    SRC --> MK["make ARCH=riscv<br/>CROSS_COMPILE=riscv64-linux-gnu-"]
    CFG --> MK
    MK --> VM["vmlinux<br/>(ELF, ungestript)"]
    VM --> IMG["Image<br/>(rohes Binär, entpackt)"]
    DTS --> DTC["dtc"] --> DTB["eigenkern.dtb"]
    INIT --> GCC2["riscv-none-elf-gcc<br/>(bare-metal)"] --> INITBIN["init (statisch)"]
    IMG --> LOAD["SBI lädt nach 0x80000000"]
    DTB --> LOAD
    INITBIN --> LOAD
```

Drei getrennte Bauprodukte, drei unterschiedliche Werkzeugketten – das ist der
häufigste Verständnisknoten. Wir lösen ihn in S8.3 auf.

## S8.2 Was „bauen" überhaupt heißt

Ein C-Programm durchläuft immer dieselben Phasen. Beim Kernel millionenfach:

```mermaid
flowchart LR
    C[".c"] -->|Präprozessor| I[".i"]
    I -->|Compiler| S[".s (Assembler)"]
    S -->|Assembler| O[".o (Objekt)"]
    O -->|Linker| ELF["vmlinux (ELF)"]
    H[".h / Kconfig"] -. "eingebunden" .-> C
```

- **Präprozessor** löst `#include`/`#define`/`#ifdef CONFIG_*` auf. Hier wirkt die
  `.config`: Jede Option `CONFIG_FOO=y` wird zu `#define CONFIG_FOO 1` und schaltet
  per `#ifdef` ganze Codeblöcke ein oder aus.
- **Compiler** erzeugt RISC-V-Maschinencode (wegen `CROSS_COMPILE`).
- **Assembler** macht Objektdateien (`.o`).
- **Linker** fügt alle `.o` nach dem **Linker-Skript** zu `vmlinux` zusammen und
  legt jede Funktion an ihre Adresse.

## S8.3 Die drei Werkzeugketten – und warum

| Produkt | Werkzeug | Warum gerade das |
|---|---|---|
| Linux-Kernel | `riscv64-linux-gnu-gcc` (glibc-Target) | Der Kernel-Bau erzeugt u. a. die **vDSO**, die ein `linux`-Target im Compiler voraussetzt. Ein bare-metal-`none`-Compiler scheitert hier. |
| SBI-Firmware, `init` | `riscv-none-elf-gcc` (bare-metal) | Kein Betriebssystem darunter, `-nostdlib`, eigener Startcode. |
| Device Tree | `dtc` (Device Tree Compiler) | Übersetzt `.dts` (Text) → `.dtb` (Binär), rein deklarativ, kein Compiler. |

> ⚠️ **Falle, die wir real trafen:** Baut man den Kernel mit dem bare-metal-`none`-
> Compiler, bricht der vDSO-Schritt ab. Lösung: **zwei** Toolchains installiert
> halten und gezielt die richtige per `CROSS_COMPILE` wählen.

Dass wir einen **64-Bit-benannten** Cross-Compiler (`riscv64-linux-gnu-`) auch für
unseren **32-Bit**-Kernel nehmen, ist korrekt: Die Bitbreite bestimmt nicht der Name,
sondern die Flags `-march=rv32ima_zicsr -mabi=ilp32`, die aus `ARCH=riscv` + der
`.config` (32-Bit gewählt) folgen.

### Wie `CROSS_COMPILE` technisch wirkt

`CROSS_COMPILE` ist **nur ein Präfix**, das Kbuild vor jeden Werkzeugnamen klebt:

| Kbuild-Variable | Ergibt mit `CROSS_COMPILE=riscv64-linux-gnu-` |
|---|---|
| `$(CC)` | `riscv64-linux-gnu-gcc` |
| `$(LD)` | `riscv64-linux-gnu-ld` |
| `$(OBJCOPY)` | `riscv64-linux-gnu-objcopy` |
| `$(AR)`, `$(NM)`, `$(STRIP)` … | `riscv64-linux-gnu-ar`, `-nm`, `-strip` … |

Diese ganze Werkzeugfamilie muss im `PATH` liegen (das apt-Paket
`gcc-riscv64-linux-gnu` bringt sie alle mit). Entscheidend: Ein `riscv64`-benannter
GCC ist ein **Multilib**-Compiler — er kann sowohl rv64 als auch rv32 erzeugen. Welches
von beiden, legen erst die `-march`/`-mabi`-Flags fest, die `arch/riscv/Makefile` aus
`ARCH=riscv` und der 32-Bit-`.config` ableitet:

```text
CONFIG_ARCH_RV32I=y   ->  -march=rv32ima_zicsr_zifencei   -mabi=ilp32
CONFIG_ARCH_RV64I=y   ->  -march=rv64ima…                 -mabi=lp64
```

Der Name `riscv64` ist also reine Historie des Paket-Tripels — ein `riscv32-…-gcc`
existiert in den meisten Distributionen gar nicht, und man **braucht** ihn auch nicht.

## S8.4 Die `.config` – das Herz des Builds

Der Kernel hat zehntausende Schalter (Kconfig). Die Gesamtheit steht in `.config`.
Man erzeugt sie nicht von Hand, sondern aus einem **defconfig** plus gezielten
Änderungen.

### Wege zur Konfiguration

```mermaid
flowchart TB
    DEF["make rv32_defconfig<br/>(sinnvolle Grundlage)"] --> CFG[".config"]
    FRAG["kernel-fragment.config<br/>(unsere 4 Änderungen)"] -->|merge_config.sh| CFG
    MENU["make menuconfig<br/>(interaktiv, zum Erkunden)"] -.-> CFG
    CFG --> SYNC["make olddefconfig<br/>(offene Fragen auffüllen)"]
```

- **`make <board>_defconfig`** setzt eine erprobte Grundkonfiguration.
- **`menuconfig`** öffnet ein Textmenü (Pfeiltasten, `/` sucht eine Option) – zum
  Verstehen unschätzbar, aber für reproduzierbare Builds schlecht (klickt man was
  weg, weiß es später keiner). Darum nutzen wir ein **Fragment**.
- **Fragment + `merge_config.sh`** schreibt nur unsere bewussten Abweichungen über
  das defconfig – versionierbar und nachvollziehbar.

### `merge_config.sh` im Detail

Das Skript liegt im Baum unter `scripts/kconfig/merge_config.sh`. Aufruf:

```bash
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
```

| Teil | Bedeutung |
|---|---|
| `-m` | „merge only" — nur zusammenführen, **nicht** gleich `alldefconfig`/`olddefconfig` nachziehen |
| `.config` | die **Basis** (unser frisch gesetztes `rv32_defconfig`) |
| `../kernel-fragment.config` | das **Fragment**, dessen Zeilen die Basis überschreiben |

Ablauf: Für jedes Symbol im Fragment ersetzt das Skript die entsprechende Zeile in der
Basis (oder hängt sie an). Danach ist die `.config` noch **inkonsistent** — ein neu
gesetztes `=n` kann z. B. ein `depends on` anderswo verletzen. Erst das anschließende

```bash
make olddefconfig
```

löst alle `select`/`depends on`/`default` auf und füllt offene Fragen mit den
Vorgaben. **Genau hier** schlägt der EFI-Effekt zu: Solange `EFI=y` steht, selektiert
`olddefconfig` `RISCV_ISA_C` zurück auf `y`. Darum gehört `# CONFIG_EFI is not set`
zwingend ins Fragment.

> 💡 `merge_config.sh` meldet manchmal „not found" für ein Symbol. Das ist **kein**
> Fehler, sondern ein Hinweis, dass diese Kernel-Version das Symbol anders benennt
> oder nicht kennt. Prüfen muss man danach ohnehin per `grep` an der fertigen
> `.config` (siehe Kontrolle in S5/L1).

### Unsere vier bewussten Abweichungen

```
# kernel-fragment.config
CONFIG_RISCV_ISA_C=n       # kein Compressed -> unser Kern hat die C-Extension nicht
CONFIG_EFI=n               # EFI zieht RISCV_ISA_C wieder herein -> aus
CONFIG_STRICT_KERNEL_RWX=n # sonst 4-MB-Section-Alignment -> 21-MB-Image
# earlycon ueber SBI/HVC -> Konsole ohne eigenen UART-Treiber
```

Jede dieser Zeilen ist eine Lehre aus einem konkreten Fehlschlag (siehe Fehlerkatalog
in Anhang C). Die Kausalketten:

```mermaid
flowchart LR
    A["RISCV_ISA_C=y"] -->|"Kern kennt kein C"| X1["Illegaler Befehl beim Boot"]
    B["EFI=y"] -->|"select RISCV_ISA_C"| A
    C["STRICT_RWX=y"] -->|"4 MB Alignment"| X2["Image 21 MB > SDRAM-Budget"]
```

## S8.5 Wichtige Make-Ziele im Überblick

`make` im Kernel ist kein gewöhnliches Makefile, sondern das **Kbuild**-System. Die
Ziele, die man wirklich braucht:

| Ziel | Wirkung |
|---|---|
| `make rv32_defconfig` | Grundkonfiguration setzen |
| `make olddefconfig` | `.config` nach Änderungen konsistent machen |
| `make menuconfig` | interaktives Konfigurationsmenü |
| `make -jN` | Kernel bauen mit N parallelen Jobs |
| `make Image` | nur das rohe Kernel-Binär bauen |
| `make dtbs` | Device Trees übersetzen |
| `make modules` | lose Module (`.ko`) bauen |
| `make clean` | Objektdateien löschen (Konfig bleibt) |
| `make mrproper` | alles löschen, auch `.config` (Vorsicht!) |
| `make V=1` | ausführliche Ausgabe (echte Compilerzeilen sehen) |

> 🔧 **Praxis:** `make -j$(nproc)` nutzt alle CPU-Kerne. Ein RISC-V-Kernel baut auf
> einem modernen PC in wenigen Minuten; der erste Lauf ist am längsten (alles neu),
> danach baut Kbuild **inkrementell** nur Geändertes neu.

## S8.5a Kbuild-Interna: wie aus `.config` wirklich Code wird

Die `.config` ist nur Text. Damit Compiler und Makefiles sie verstehen, erzeugt Kbuild
beim ersten `make` daraus zwei abgeleitete Dateien:

| Erzeugte Datei | Form | Von wem gelesen |
|---|---|---|
| `include/config/auto.conf` | `CONFIG_FOO=y` (Make-Syntax) | von den **Makefiles** (steuert, welche `.o` überhaupt gebaut werden) |
| `include/generated/autoconf.h` | `#define CONFIG_FOO 1` | vom **Präprozessor** jeder `.c`-Datei (steuert `#ifdef`-Blöcke) |

So wirkt ein Schalter auf **zwei Ebenen** zugleich:

```text
CONFIG_HVC_RISCV_SBI=y
   │
   ├─ auto.conf   ──► Makefile: obj-$(CONFIG_HVC_RISCV_SBI) += hvc_riscv_sbi.o
   │                  (die .o-Datei wird überhaupt erst in die Build-Liste gesetzt)
   └─ autoconf.h  ──► #ifdef CONFIG_HVC_RISCV_SBI … Code … #endif  (im Quelltext)
```

Deshalb genügt es **nicht**, `.config` zu ändern — man muss danach `make olddefconfig`
(für Konsistenz) und dann `make` laufen lassen, damit `auto.conf`/`autoconf.h` neu
entstehen. Ändert sich nur **ein** Symbol, baut Kbuild gezielt nur die betroffenen
`.o` neu (das ist die „inkrementelle" Eigenschaft).

### Die drei Kbuild-Objektlisten

In den Makefiles steuern drei Zuweisungen, **wie** ein `.o` in den Kernel kommt:

| Zeile | Bedeutung |
|---|---|
| `obj-y   += foo.o` | fest **in** `vmlinux` einkompiliert |
| `obj-m   += bar.o` | als ladbares Modul `.ko` (bei uns **aus**: `CONFIG_MODULES=n`) |
| `obj-$(CONFIG_X) += baz.o` | je nach `.config` entweder `y`, `m` oder gar nicht |

Weil wir `CONFIG_MODULES=n` setzen, gibt es bei uns **nur** den `obj-y`-Fall: Alles,
was wir brauchen, wird fest ins `vmlinux` gelinkt — keine nachladbaren Module, kein
`/lib/modules`, kein `depmod`. Das spart Platz und Komplexität auf unseren 8 MB.

### Warum `mrproper` gefährlich ist

```bash
make clean      # löscht .o/vmlinux/Image, behält .config  -> harmlos
make mrproper   # löscht ZUSÄTZLICH .config + auto.conf/autoconf.h  -> alles neu!
```

Nach `mrproper` ist die mühsam zusammengesetzte `.config` **weg** — man muss
`rv32_defconfig` + Fragment + `olddefconfig` komplett wiederholen. Im Alltag reicht
`make clean`; `mrproper` nur, wenn der Baum wirklich „jungfräulich" sein soll.

## S8.6 Der Build-Lauf Schritt für Schritt

```bash
cd linux-src
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- rv32_defconfig
./scripts/kconfig/merge_config.sh .config ../kernel-fragment.config
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- olddefconfig
make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- -j$(nproc) Image dtbs
```

Was dabei passiert (vereinfacht):

```mermaid
sequenceDiagram
    participant M as make
    participant K as Kbuild
    participant CC as riscv64-linux-gnu-gcc
    participant LD as Linker
    M->>K: .config einlesen -> auto.conf, autoconf.h
    K->>CC: jede .c -> .o (nur CONFIG_*=y)
    CC-->>K: tausende .o
    K->>LD: nach vmlinux.lds verlinken
    LD-->>K: vmlinux (ELF)
    K->>K: objcopy -O binary -> arch/riscv/boot/Image
```

## S8.7 `vmlinux` vs. `Image` vs. `zImage`

Ein oft verwechseltes Trio:

| Datei | Was | Wofür |
|---|---|---|
| `vmlinux` | vollständiges ELF mit Symbolen/Debug-Info | Debugging (`gdb`), `nm`, `objdump` |
| `Image` | rohes, **entpacktes** Binär (ELF-Hülle entfernt) | direkt in den Speicher laden & anspringen |
| `zImage`/`Image.gz` | komprimiert + Selbstentpacker | wo der Bootloader entpacken soll |

Wir laden `Image`, weil unsere SBI-Firmware schlicht ist: Sie kopiert das Binär an
eine feste Adresse und springt hinein – kein Entpacker nötig.

### Vom `vmlinux` zum `Image`: der `objcopy`-Schritt

Der letzte Schritt des Builds verwandelt das ELF in ein rohes Binär:

```bash
riscv64-linux-gnu-objcopy -O binary -R .note -R .comment -S \
    vmlinux arch/riscv/boot/Image
```

| Flag | Wirkung |
|---|---|
| `-O binary` | Ausgabeformat **rohes Binär** — keine ELF-Hülle, keine Programm-Header |
| `-S` | **alle** Symbole und Debug-Info weglassen |
| `-R .note -R .comment` | Meta-Abschnitte entfernen, die zur Laufzeit nichts tun |

Dabei schreibt `objcopy` den **gesamten Adressbereich** vom ersten bis zum letzten
Lade-Abschnitt aus — Lücken dazwischen werden als **Null-Bytes** materialisiert. Genau
das ist der Hebel hinter der 21-MB-Falle: Richtet `STRICT_KERNEL_RWX` die Abschnitte
auf 4-MiB-Grenzen aus, stehen zwischen ihnen riesige Löcher, die im `Image` zu echten
Nullbytes werden (im `vmlinux` kosten sie nichts, weil ELF Lücken nur als Adresse
notiert). Deshalb ist das `vmlinux` klein und das falsch konfigurierte `Image` riesig.

**Vergleich der drei Dateien in Zahlen (unser Build):**

| Datei | typische Größe | enthält Symbole? | direkt bootfähig? |
|---|---|---|---|
| `vmlinux` | zig MB (mit Debug-Info) | ja | nein (ELF) |
| `Image` | **5 394 516 B (~5,14 MB)** | nein | ja, an 4-MB-Grenze |
| `Image.gz`/`zImage` | kleiner, aber Selbstentpacker | nein | nur mit Entpacker |

> ⚠️ **Falle:** Das Image muss **4-MB-ausgerichtet** geladen werden
> (`setup_vm`-`BUG_ON`). Wir laden nach `0x80000000` (SDRAM-Anfang, passt). Lädt man
> krumm, stirbt der Kernel noch vor der ersten Ausgabe.

## S8.8 Der Device Tree: Hardware beschreiben, nicht programmieren

Der Kernel kennt unsere selbst gebaute Hardware nicht. Statt sie fest
einzukompilieren, **beschreiben** wir sie deklarativ im Device Tree. Auszug aus
`eigenkern.dts`:

```dts
/dts-v1/;
/ {
    #address-cells = <1>; #size-cells = <1>;
    compatible = "nanosipeed,eigenkern";
    chosen { bootargs = "earlycon=sbi console=hvc0"; };
    cpus {
        cpu@0 {
            device_type = "cpu";
            riscv,isa = "rv32ima";          /* genau unsere Extensions */
            mmu-type = "riscv,sv32";
            interrupt-controller { };
        };
    };
    memory@80000000 { device_type="memory"; reg=<0x80000000 0x800000>; }; /* 8 MB */
    soc {
        clint@2010000  { compatible="riscv,clint0";  reg=<0x2010000 0x10000>; };
        plic@c000000   { compatible="riscv,plic0";   reg=<0xc000000 0x400000>; };
    };
};
```

Übersetzen:

```bash
dtc -I dts -O dtb -o eigenkern.dtb eigenkern.dts
# oder im Kernel-Baum: make dtbs
```

Der Kernel liest beim Boot das `.dtb` (Adresse bekommt er von der SBI-Firmware im
Register `a1`) und richtet sich danach ein: wie viel RAM, welche CPU-Extensions, wo
CLINT/PLIC liegen, welche Konsole. **Ändert sich die Hardware, ändert sich nur der
Device Tree – nicht der Kernel.** Das ist die zentrale Idee.

## S8.9 Das Wurzel-Dateisystem: `/init` ohne libc

Nach dem Kernel-Start braucht Linux ein erstes Nutzerprogramm: `/init` (PID 1). Ein
volles Userland (BusyBox + glibc) sprengt unsere 8 MB. Lösung: ein **statisches,
libc-freies** Mini-`init`, das direkt Syscalls absetzt.

```c
/* init.c (Auszug) – schreibt per raw syscall und bleibt dann stehen */
static long sys_write(int fd, const void *b, long n){
    register long a0 asm("a0")=fd, a1 asm("a1")=(long)b, a2 asm("a2")=n;
    register long sn asm("a7")=64 /* __NR_write */;
    asm volatile("ecall":"+r"(a0):"r"(a1),"r"(a2),"r"(sn):"memory");
    return a0;
}
void _start(void){ sys_write(1,"Hallo aus /init!\n",17); for(;;); }
```

> 💡 **Hintergrund:** Buildroot bietet für RV32 nur glibc an (zu groß). Deshalb der
> handgeschriebene Ansatz. Das `init` wird mit dem **bare-metal**-Compiler statisch
> gebaut und als Initramfs bzw. auf der SD-Karte bereitgestellt.

Es ins Initramfs packen:

```bash
riscv-none-elf-gcc -nostdlib -static -o init init.c
echo init | cpio -o -H newc > initramfs.cpio     # (schematisch)
```

## S8.10 Alles zusammenführen – der Boot-Fahrplan

```mermaid
sequenceDiagram
    participant F as SBI-Firmware (M-Mode)
    participant K as Linux-Kernel (S-Mode)
    participant I as /init (U-Mode)
    F->>F: Image nach 0x80000000, dtb nach 0x807F0000 laden
    F->>K: a0=hartid, a1=dtb-Adresse, nach S wechseln, anspringen
    K->>K: Device Tree parsen, MMU (Sv32) aufsetzen
    K->>K: Konsole earlycon=sbi, Treiber init
    K->>I: /init aus Initramfs starten (PID 1)
    I->>F: write()-Syscall -> SBI-Konsole -> UART -> PC
```

## S8.11 Troubleshooting-Matrix

| Symptom | wahrscheinliche Ursache | Abhilfe |
|---|---|---|
| vDSO-Fehler beim Bauen | bare-metal-Compiler benutzt | `riscv64-linux-gnu-` verwenden |
| `Image` ist ~21 MB | `STRICT_KERNEL_RWX=y` | im Fragment auf `n` |
| „Illegal instruction" ganz früh | `RISCV_ISA_C=y`, Kern ohne C | `RISCV_ISA_C=n`, `EFI=n` |
| Kernel still direkt nach Sprung | Image nicht 4-MB-ausgerichtet | auf `0x80000000` laden |
| keine Konsolenausgabe | falsche `console=`/`earlycon=` | `earlycon=sbi console=hvc0` |
| Panik „no init found" | Initramfs fehlt/`/init` nicht ausführbar | Pfad/Rechte prüfen |
| `make` baut alles jedes Mal neu | `.config` oder Uhr/Timestamps | nicht `mrproper`; inkrementell bauen |
| `RISCV_ISA_C` kippt nach `olddefconfig` auf `y` | `EFI=y` selektiert es zurück | `# CONFIG_EFI is not set` ins Fragment |
| Fragment „wirkt nicht" | `make olddefconfig` nach dem Merge vergessen | `olddefconfig` nachziehen, dann neu bauen |
| `riscv64-linux-gnu-ld`/`-objcopy` not found | nur `gcc` installiert, nicht die Binutils-Familie | ganzes Paket `gcc-riscv64-linux-gnu` |
| `.config` nach einem Rebuild verschwunden | versehentlich `make mrproper` | defconfig + Fragment + `olddefconfig` neu |

## S8.12 Reproduzierbar und wartbar bleiben

- **Fragment statt menuconfig-Klicken:** Jede Abweichung steht als Zeile im
  `kernel-fragment.config` und ist damit dokumentiert.
- **Ein Build-Skript** (`build-kernel.sh`) kapselt die exakte Befehlsfolge – so baut
  jeder dasselbe.
- **Versionen festnageln:** Kernel-Tag und Compiler-Version notieren; „es baute
  letztes Jahr" ist keine Spezifikation.
- **Erst `Image`, dann Komfort:** Zuerst ein minimales bootfähiges Image, dann
  schrittweise Treiber/Module hinzunehmen (siehe S7) – nicht umgekehrt.

## S8.13 Zusammenfassung

- Der Build erzeugt **drei** Dinge mit **drei** Werkzeugketten: Kernel (`Image`,
  glibc-Cross-Compiler), Device Tree (`.dtb`, `dtc`), Init (bare-metal).
- Die **`.config`** steuert über Kconfig, welcher Code überhaupt kompiliert wird;
  wir halten Abweichungen in einem **Fragment** fest.
- **Kbuild-Mechanik:** `.config` → `auto.conf` (steuert die Makefiles) + `autoconf.h`
  (steuert die `#ifdef` im Quelltext); `merge_config.sh -m` legt das Fragment auf,
  erst `olddefconfig` löst `select`/`depends on` auf (dort kommt sonst C via EFI
  zurück). `CROSS_COMPILE` ist nur ein Präfix vor der ganzen `riscv64`-Werkzeugfamilie.
- **`vmlinux`** ist zum Debuggen, **`Image`** zum Laden; 4-MB-Ausrichtung ist Pflicht.
- Der **Device Tree** beschreibt unsere Hardware deklarativ – ändert sich die
  Hardware, ändert sich nur der Tree.
- Ein winziges **statisches `/init`** umgeht die zu große glibc.

Damit ist der Linux-Bau von außen (S5) und von innen (dieses Kapitel) vollständig
abgedeckt. Wer beide gelesen hat, kann den Kernel nicht nur bauen, sondern jeden
Schritt begründen und Fehler gezielt eingrenzen.
