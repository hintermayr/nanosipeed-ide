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

## S5.12 Zusammenfassung (Checkliste)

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
