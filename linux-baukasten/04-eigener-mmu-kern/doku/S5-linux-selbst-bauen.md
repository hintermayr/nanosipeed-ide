# S5 – Linux komplett selbst bauen und booten

Das Königsstück: einen echten Linux-Kernel für den eigenen RISC-V bauen, über die
serielle Leitung ins SDRAM laden und starten. Dieses Kapitel ist die vollständige,
praktische Anleitung – mit **jeder** Falle, die real auftrat. Es vertieft
[Kapitel 18–21](18-linux-anforderungen.md).

## S5.1 Voraussetzungen prüfen

- Der SDRAM-Bitstream läuft am Board (`build_sdram_board.sh`, „SDRAM OK").
- Die **Linux-Toolchain** ist da: `sudo apt install gcc-riscv64-linux-gnu`.
- Build-Helfer: `make gcc git wget bc flex bison cpio`, und `python3` + `pyserial`.

⚠️ **Warum eine zweite Toolchain?** Die bare-metal-`riscv-none-elf-gcc` kann die
**vDSO** des Kernels nicht bauen. Der Kernel braucht `riscv64-linux-gnu-gcc` (baut
rv32). Das `/init` dagegen baut weiter die bare-metal-Toolchain.

## S5.1a Zwei Wege zum Userspace — und warum nur einer geht

Ein Kernel allein ist noch kein lauffähiges System: Nach dem Boot sucht Linux ein
erstes Programm (`/init`, PID 1). Dafür gibt es grundsätzlich zwei Wege:

| Weg | Was man bekommt | Realität auf unserer HW |
|---|---|---|
| **A — Buildroot-Volluserspace** | BusyBox-Shell, echte Tools, libc, `/etc`, Paketbaum | **nicht gangbar** (siehe unten) |
| **B — eigenes Mini-initramfs** | ein einziges statisches `/init` ohne libc | **unser Weg** — passt in die 8 MB |

🔑 **Die entscheidende Erkenntnis (verifiziert):** Buildroot bietet für **RISC-V-32**
als C-Bibliothek **nur glibc** an — die schlankeren Alternativen **musl** und
**uClibc** stehen bei Buildroot nur für **RV64** zur Wahl. glibc belegt aber schon für
sich mehrere MB. Zusammen mit dem ~5-MB-Kernel sprengt das die **8 MB** SDRAM sofort.

Die Rechnung macht es unmissverständlich:

```text
   Kernel-Image          ~5,1 MB
 + glibc + BusyBox        mehrere MB
 ----------------------------------
   > 8 MB  -> passt NIE in unseren SDRAM
```

Daher fällt Weg A auf **dieser** Hardware komplett weg. Wir gehen Weg B: ein
**selbstgeschriebenes, statisches `/init` ohne jede Bibliothek**, das direkt
Syscalls per `ecall` absetzt (unten S5.2). So bleibt der Userspace bei **wenigen
Kilobyte** statt mehreren Megabyte.

```mermaid
flowchart TB
    Q{"Userspace für RV32?"}
    Q -->|"Buildroot-Vollsystem"| A["glibc (einzige RV32-libc bei Buildroot)"]
    A --> X["mehrere MB + 5-MB-Kernel > 8 MB  ❌"]
    Q -->|"eigenes Mini-init"| B["statisch, -nostdlib, rohe Syscalls"]
    B --> OK["wenige KB  ✔  passt neben den Kernel"]
```

> 💡 **Ausblick:** Wer mehr RAM hätte (größerer SDRAM, externer Speicher), könnte Weg A
> mit musl per externer Toolchain doch beschreiten. Auf den 8 MB des Boards ist Weg B
> alternativlos — darum dreht sich der Rest dieses Kapitels um das Mini-`/init`.

## S5.2 Schritt 1 – das winzige `/init`

Da Buildroot für RV32 nur glibc bietet (zu groß für 8 MB, [Kapitel 18](18-linux-anforderungen.md)),
schreiben wir ein **statisches `/init` ohne libc** (rohe Syscalls):
```bash
cd linux
riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding \
    -nostdlib -static -o init init.c
riscv-none-elf-strip init         # ~850 Bytes
```
⚠️ `/init` darf **nie enden** (sonst Kernel-Panic) → Endlosschleife.

## S5.3 Schritt 2 – Kernel holen

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz && cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-
```

## S5.4 Schritt 3 – Konfiguration (die VIER kritischen Fixes)

```bash
make rv32_defconfig
./scripts/kconfig/merge_config.sh -m .config ../kernel-fragment.config
make olddefconfig
```
Das Fragment erzwingt die vier Dinge, ohne die es **nicht** geht:

```mermaid
graph TD
  A["RISCV_ISA_C = aus"] -->|Kern kann kein C| OK1[kein Illegal-Fault]
  B["EFI = aus"] -->|EFI macht select RISCV_ISA_C| A
  C["STRICT_KERNEL_RWX = aus"] -->|sonst 4-MB-Align| OK2[Image 5 MB statt 21 MB]
  D["HVC_RISCV_SBI + earlycon=sbi"] --> OK3[Konsole ohne UART-Treiber]
```

| Fix | Warum |
|-----|-------|
| `# CONFIG_RISCV_ISA_C is not set` | unser Kern hat keine Compressed-Befehle |
| `# CONFIG_EFI is not set` | **EFI erzwingt sonst C** (`select RISCV_ISA_C`!) |
| `# CONFIG_STRICT_KERNEL_RWX is not set` | sonst **21-MB**-Padding im Image |
| `CONFIG_HVC_RISCV_SBI=y`, `earlycon=sbi` | Konsole über die SBI, kein Treiber nötig |

🔧 **Kontrolle (muss stimmen):**
```bash
grep -E "RISCV_ISA_C|EFI|STRICT_KERNEL_RWX" .config   # alle "is not set"
```

## S5.5 Schritt 4 – bauen und prüfen

```bash
make -j$(nproc) Image
ls -l arch/riscv/boot/Image                               # Ziel ~5 MB (21 MB = RWX noch an!)
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # muss 0 sein
```
Alles automatisiert in **einem** Schritt: `./build-kernel.sh`.

## S5.6 Schritt 5 – Device-Tree

```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
```
Die DTS sagt dem Kernel: CPU `rv32ima`+`sv32`, `memory@80000000` (8 MB),
`bootargs = "console=hvc0 earlycon=sbi rdinit=/init"`.

## S5.7 Schritt 6 – die Boot-Firmware

Der 5-MB-Kernel passt nicht ins 16-KB-BRAM → ein **M-Mode-Loader** (`boot_linux.c`)
empfängt Kernel+DTB über UART ins SDRAM und springt nach S-Mode:
```bash
cd ..               # zurück nach 04-eigener-mmu-kern/
./build_boot_linux.sh    # Loader-Firmware -> Bitstream boot_linux.fs
```
Lade-Layout: Kernel an `0x80000000` (**4-MB-ausgerichtet!**), DTB oben bei
`0x807F0000`. Der Loader delegiert Page-Faults an S (für den MMU-Trick in `head.S`).

## S5.8 Schritt 7 – flashen, senden, booten

```bash
openFPGALoader -b tangnano20k boot_linux.fs          # Loader ins SRAM
# Board druckt "SENDKERNEL" und wartet. Dann:
python3 linux/upload-linux.py /dev/ttyUSB1 \
        linux/linux-6.6.52/arch/riscv/boot/Image linux/eigenkern.dtb
```
Der Transfer der 5 MB dauert bei 115200 Baud **~7–8 Minuten**. Danach startet Linux.

⚠️ **Fallen beim Laden:**
- Im Loader **nichts senden** während des Empfangs (UART ohne FIFO → Byteverlust).
- Das „SENDKERNEL"-**Wettrennen**: der Host lauscht kurz und sendet dann trotzdem.

## S5.9 Was man im Boot-Log erwartet

```
   Geladen. Starte Linux (S-Mode)...
   [    0.000000] Linux version 6.6.52 ...
   [    0.000000] Machine model: NanoSipeed Tang Nano 20K ...
   ... earlycon: sbi ... Memory: ... available ...
   [    x.xxxxxx] Run /init as init process
   === Eigener RISC-V (RV32IMA+Sv32) bootet / Linux -> /init laeuft ===
```
Die Zeile **„Linux version"** ist der Meilenstein: Ab da läuft der Kernel und redet
über *deine* SBI-Konsole.

## S5.10 Die harte Grenze: 8 MB

Nach dem Image (5 MB) bleiben nur **~2,9 MB** freier RAM – unter Linux' Komfort-
bereich. Mögliche Ausgänge: Boot bis `/init`, oder früher „Out of memory". Und ohne
Caches bei 27 MHz dauert der Boot **Minuten**. Das ist Teil des Experiments. Wege,
es kleiner/schneller zu machen: `tinyconfig`-Basis, höherer Takt, Caches/TLB
([Kapitel 21](21-debugging-ausblick.md)).

## S5.11 Debugging mit der SBI-Sonde

Bleibt der Kernel stumm, rüste die SBI zur **Diagnose-Sonde**: bei unerwarteten
M-Traps `mcause`/`mepc`/`mtval` ausgeben ([Kapitel 21](21-debugging-ausblick.md)).
So fanden wir, dass die Ladeadresse 4-MB-ausgerichtet sein muss und der Kernel den
`relocate_enable_mmu`-Page-Fault-Trick nutzt (Page-Faults an S delegieren!).

## S5.11a Troubleshooting-Tabelle

| Symptom | Wahrscheinliche Ursache | Abhilfe |
|---|---|---|
| Build bricht mit vDSO-Fehler ab | Kernel mit bare-metal-Toolchain gebaut | `CROSS_COMPILE=riscv64-linux-gnu-` |
| `Image` ~21 MB statt ~5 MB | `STRICT_KERNEL_RWX` an | Fragment prüfen, auf `n`, neu bauen |
| „illegaler Befehl" ganz früh | Compressed-Befehle im Kernel | `RISCV_ISA_C=n` **und** `EFI=n` |
| Buildroot-Userspace passt nicht | glibc (einzige RV32-libc) zu groß | Weg B: eigenes Mini-`/init` (S5.1a) |
| Kernel-Panic „init exited" | `/init` endet statt zu laufen | Endlosschleife mit `nanosleep` (S5.2) |
| Panic „no working init found" | initramfs-Pfad/Rechte falsch | `/init` auf 755, Pfad in Liste prüfen |
| Kernel läuft, bleibt aber stumm | falsche Konsole/Bootargs | `earlycon=sbi console=hvc0`, `keep_bootcon` |
| Kernel stirbt direkt nach dem Sprung | Ladeadresse nicht 4-MB-ausgerichtet | Kernel nach `0x80000000` laden |
| Byteverlust beim 5-MB-Transfer | während des Empfangs gesendet (kein UART-FIFO) | nichts senden, bis Loader fertig |
| nach wenigen MB „Out of memory" | 8-MB-Grenze erreicht | Diät verstärken, `tinyconfig`, mehr RAM/Takt |

## S5.12 Zusammenfassung (Checkliste)

0. **Userspace-Weg wählen:** Buildroot-Vollsystem scheidet aus (nur glibc für RV32,
   zu groß) → **eigenes Mini-initramfs** (S5.1a).
1. `/init` statisch ohne libc bauen (bare-metal-Toolchain).
2. Kernel 6.6.52 holen, `rv32_defconfig` + Fragment, **Linux-Toolchain**.
3. Vier Fixes: **ISA_C aus, EFI aus, STRICT_KERNEL_RWX aus, SBI-Konsole**.
4. `make Image` → ~5 MB, 0 Compressed; DTB mit `scripts/dtc`.
5. Loader-Bitstream (`build_boot_linux.sh`), Kernel an **0x80000000** (4-MB-align),
   Page-Faults an S delegieren.
6. Flashen, `upload-linux.py` (~8 min), Boot-Log lesen.
7. Grenze **8 MB** beachten; stummen Kernel mit der **SBI-Sonde** debuggen.

---

*Weiter mit [S6 – MicroPython bauen und aufspielen](S6-micropython.md).*
