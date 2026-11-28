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
- **`vmlinux`** ist zum Debuggen, **`Image`** zum Laden; 4-MB-Ausrichtung ist Pflicht.
- Der **Device Tree** beschreibt unsere Hardware deklarativ – ändert sich die
  Hardware, ändert sich nur der Tree.
- Ein winziges **statisches `/init`** umgeht die zu große glibc.

Damit ist der Linux-Bau von außen (S5) und von innen (dieses Kapitel) vollständig
abgedeckt. Wer beide gelesen hat, kann den Kernel nicht nur bauen, sondern jeden
Schritt begründen und Fehler gezielt eingrenzen.
