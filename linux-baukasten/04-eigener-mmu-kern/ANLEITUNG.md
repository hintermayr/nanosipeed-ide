# Anleitung: Eigener RISC-V + Linux auf dem Tang Nano 20K

Ausführliche Anleitung zum **selbst gebauten RISC-V-Prozessor** und dem Weg zu
**Linux** darauf – inklusive aller Schritte, um das Ganze **manuell nachzubauen**.
Zielhardware: **Sipeed Tang Nano 20K** (FPGA Gowin **GW2AR-18C**, 8 MB
eingebettetes SDRAM), Open-Source-Toolchain.

> Wenn du nur „loslegen" willst: springe zu [Teil B – Manueller Nachbau](#teil-b--manueller-nachbau).
> Teil A erklärt das Warum.

---

# Teil A – Theorie: RISC-V und Linux verstehen

## A.1 Was ist RISC-V?

RISC-V ist eine **offene, freie Befehlssatz-Architektur** (ISA). „Offen" heißt:
Jeder darf einen Prozessor bauen, der sie versteht – ohne Lizenzgebühren. Die ISA
ist modular aufgebaut:

| Buchstabe | Bedeutung | In unserem Kern? |
|-----------|-----------|------------------|
| **I** | Basis-Integer (Laden/Speichern, Addieren, Sprünge …) | ✅ |
| **M** | Multiplikation & Division | ✅ |
| **A** | Atomics (lr/sc, amo* – für Mehrkern/Sperren) | ✅ |
| **C** | Compressed (16-Bit-Befehle, spart Platz) | ❌ (bewusst nicht!) |
| **Zicsr** | Control-and-Status-Register (CSRs) | ✅ |

Unser Kern ist **RV32IMA + Zicsr**: 32-Bit, mit M, A und CSRs, **ohne** C. Das
„ohne C" ist wichtig: Compressed-Befehle müsste der Kern in Hardware dekodieren
können – unser Kern tut das nicht, also muss später **auch Linux ohne C**
übersetzt werden (sonst gäbe es „illegal instruction"-Abstürze).

## A.2 Was braucht Linux von einem Prozessor?

Ein „nackter" RV32I-Kern (wie der Standard-PicoRV32 der IDE) kann **kein** Linux
booten. Linux setzt voraus:

1. **M + A** – Multiplikation/Division und Atomics (glibc/Kernel nutzen beides).
2. **Privileg-Ebenen M/S/U**:
   - **M (Machine)** – höchste Ebene, die Firmware (unsere SBI) läuft hier.
   - **S (Supervisor)** – hier läuft der **Linux-Kernel**.
   - **U (User)** – hier laufen die Programme (z. B. `/init`, die Shell).
3. **CSRs + Trap-Logik** – Register für Status/Interrupts (`mstatus`, `satp`, …)
   und die Fähigkeit, bei Ausnahmen/Interrupts kontrolliert in den Handler zu
   springen (`mret`/`sret`, Delegation an S-Mode).
4. **Sv32-MMU** – **virtueller Speicher**. Die MMU übersetzt virtuelle in
   physische Adressen über zweistufige **Seitentabellen** (Page Tables). Ohne MMU
   kein Prozess-Schutz, kein normales Linux (nur „NOMMU").
5. **Zeit & Interrupts** – ein Timer (`time`-CSR + SBI-Timer) für den Scheduler.
6. **Genug RAM** – mehrere MB. On-Chip-BRAM (einige KB) reicht nicht → **SDRAM**.

Unser eigener Kern (`rv32ima_mmu_core.v`) implementiert **all das**: M, A, Zicsr,
M/S/U, Traps/Delegation, **Sv32-MMU mit Hardware-Page-Table-Walker**, und die
Zähler `time/cycle/instret`.

## A.3 Die Rollen: SBI, Kernel, Userspace

Beim Booten von RISC-V-Linux gibt es drei Schichten:

```
  U-Mode:  /init, BusyBox, deine Programme        (User)
             │  Systemaufrufe (ecall)
  S-Mode:  Linux-Kernel                            (Supervisor)
             │  SBI-Aufrufe (ecall) für Konsole/Timer/…
  M-Mode:  SBI-Firmware  (bei uns: eigene SBI)     (Machine)
             │
  Hardware: unser RISC-V-SoC (CPU + SDRAM + UART + CLINT)
```

- **SBI** (Supervisor Binary Interface) ist die **Firmware-Schnittstelle**. Der
  Kernel darf nicht alles selbst (z. B. den Maschinen-Timer stellen) – er bittet
  die M-Mode-Firmware per `ecall`. Das Standard-Produkt dafür heißt **OpenSBI**;
  wir haben eine **eigene, schlanke SBI** geschrieben (`test_sbi_linux.c` /
  `boot_linux.c`), die dieselben Aufrufe beherrscht (Konsole, Timer, Base/Probe,
  HSM, RFENCE, SRST).
- Der **Kernel** läuft in S-Mode mit eingeschalteter MMU.
- **Konsole-Trick:** Statt eines echten UART-Treibers nutzt Linux die
  **SBI-Konsole** (`earlycon=sbi`, `console=hvc0`). Der Kernel schickt jedes
  Zeichen per `ecall` an unsere SBI, die es auf den UART legt. Dadurch braucht
  unser *selbst gebauter* UART **keinen** Linux-Treiber.

## A.4 Die Hardware-Bausteine (unser SoC)

| Baustein | Datei | Aufgabe |
|----------|-------|---------|
| CPU | `rv32ima_mmu_core.v` | RV32IMA + Zicsr + M/S/U + Sv32-MMU |
| CLINT | `clint.v` | Maschinen-Timer (`mtime`/`mtimecmp`) + Software-IRQ |
| PLIC | `plic.v` | externe Interrupts (hier kaum genutzt) |
| SDRAM-Controller | `sdram32.v` | 32-Bit-Zugriff auf die 8 MB des GW2AR-Die |
| UART | `uart_tx.v` / `uart_rx.v` | serielle Konsole 115200 8N1 |
| Boot-BRAM | im SoC-Top | On-Chip-RAM für die SBI/Bootloader-Firmware |

**Speicherkarte** (physische Adressen):

```
  0x0000_0000 ..  Boot-BRAM (SBI/Bootloader-Firmware)
  0x0200_0000     GPIO/LEDs
  0x0200_0008     UART senden     | 0x0200_000C Status (Bit0=TX busy, Bit1=RX da)
  0x0200_0014     UART empfangen
  0x0201_0000 ..  CLINT  (mtimecmp @ +0x4000, mtime @ +0xBFF8)
  0x0C00_0000 ..  PLIC
  0x8000_0000 ..  SDRAM (8 MB) – hier lebt der Linux-Kernel
```

## A.5 Der SDRAM-Trick (GW2AR eingebettetes Die)

Der GW2AR-18C hat ein **eingebettetes 64-Mbit-SDRAM (2M × 32 Bit, 4 Bänke)** im
selben Gehäuse. Im Open-Flow (apicula) haben seine Pins **feste „magische" Namen**
(`O_sdram_*`, `IO_sdram_dq[31:0]`) – man muss sie **nicht** in die Constraints
schreiben, die Toolchain verdrahtet sie automatisch.

Unser `sdram32.v` ist ein **selbst geschriebener** SDR-SDRAM-Controller:
Init-Sequenz, Auto-Refresh, Bank/Zeile/Spalte, byte-genaue Schreibzugriffe über
die DQM-Masken. Ein **rPLL** erzeugt den Systemtakt (27 MHz) und einen **um 180°
phasenverschobenen** SDRAM-Takt, damit die Lesedaten sauber abgetastet werden.

## A.6 Die ehrliche Grenze: 8 MB RAM

8 MB ist für modernes RV32-Linux **sehr** knapp (üblich sind ≥ 16 MB). Der Kernel
allein belegt ~5 MB, es bleiben nur ~3 MB Arbeitsspeicher. Mögliche Ausgänge:
Boot bis `/init`, oder früher Boot-Log und dann `Out of memory`. Und ohne Caches
bei 27 MHz dauert der Boot **Minuten**. Das ist Teil des Experiments.

---

# Teil B – Manueller Nachbau

## B.0 Voraussetzungen

**Werkzeuge** (einmalig):

- **oss-cad-suite** in `~/oss-cad-suite` – enthält `yosys`, `nextpnr-himbaechel`,
  `gowin_pack`, `openFPGALoader`, `iverilog`, `vvp` und die bare-metal
  `riscv-none-elf-gcc`. (Von YosysHQ herunterladen, entpacken.)
- **Linux-gerichtete RISC-V-Toolchain** für den Kernel-Build:
  ```bash
  sudo apt install gcc-riscv64-linux-gnu
  ```
  (Baut die vDSO, die die bare-metal-Toolchain **nicht** kann. Sie kompiliert
  rv32ima; eine rv32-libc ist nicht nötig, da der Kernel freistehend ist.)
- **Build-Helfer:** `make gcc git wget bc flex bison cpio` und `python3` mit
  `pyserial` (`pip install pyserial`).

**Umgebungsvariable** für die FPGA-Tools (in jeder Shell):
```bash
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```

Alle folgenden Pfade sind relativ zu `linux-baukasten/04-eigener-mmu-kern/`.

---

## B.1 Den Kern in Simulation prüfen (ohne Board)

Jeder Meilenstein hat ein Selbsttest-Skript. Reihenfolge M1→M9:

```bash
./sim_m2.sh        # RV32IM  – differenziell gegen PicoRV32
./sim_m3.sh        # + Atomics (A)            -> 10/10
./sim_m4.sh        # + CSRs/Traps/Privileg    -> 13/13
./sim_m5.sh        # + Sv32-MMU               -> 5/5
./sim_m6.sh        # + CLINT/PLIC             -> 3/3
./sim_m7.sh        # 16-Bit-SDRAM-Controller  -> 26/26
./sim_m8.sh        # Mini-SBI (M->S + Timer)
./sim_m9.sh        # integrierter SoC-Top     -> 11/11
./sim_m9b2.sh      # 32-Bit-SDRAM im SoC      -> 11/11
./sim_m9b4.sh      # SBI + S-Mode unter MMU   -> 3/3
./sim_sbi_linux.sh # Linux-taugliche SBI      -> 8/8
```

Jedes Skript baut eine kleine Test-Firmware, startet `iverilog`/`vvp` und druckt
`PASS n/n`. Wenn alle grün sind, ist der Kern funktional korrekt.

---

## B.2 Den eigenen Kern aufs Board bringen (ohne SDRAM)

Erster Hardware-Beweis: CPU + UART + LEDs, Firmware im BRAM.

```bash
./build_board.sh
# -> yosys -> nextpnr -> gowin_pack -> riscv_core_board.fs (bzw. demos/)
openFPGALoader -b tangnano20k soc_core_board.fs        # ins SRAM (flüchtig)
# oder -f statt nichts: dauerhaft ins SPI-Flash
picocom -b 115200 /dev/ttyUSB1                          # UART ansehen
```
Erwartung: Banner, LED-Lauflicht, und getippte Zeichen werden als `[x]` zurück­
geschickt.

**Falle (wichtig):** Der Boot-BRAM muss in Verilog einen **eigenen always-Block
mit unbedingtem, registriertem Leseport** haben (`bram_do <= bram[widx]`), sonst
bildet nextpnr ihn als **verteiltes LUT-RAM** ab und das Design sprengt die LUTs
(149 % statt 27 %). Siehe `soc_core_board.v`.

---

## B.3 Den 8-MB-SDRAM aktivieren und am Board prüfen

```bash
./build_sdram_board.sh     # baut riscv_sdram_board.fs (SoC + sdram32 + rPLL)
openFPGALoader -b tangnano20k soc_sdram_board.fs
picocom -b 115200 /dev/ttyUSB1
```
Erwartung: `SDRAM OK: alle Muster korrekt zurueckgelesen.` + Heartbeat.

**Fallen:**
- **rPLL-VCO**: Der VCO muss in **500–1250 MHz** liegen.
  `VCO = 27 MHz × ODIV_SEL`. Für 27 MHz Ausgang: `ODIV_SEL=32` → VCO 864 MHz ✅
  (`ODIV_SEL=16` → 432 MHz ❌, `gowin_pack` bricht ab).
- **nextpnr NICHT** mit `--vopt ioreg_in_iob` bauen – bekannter Bug: dann lesen
  alle SDRAM-Zugriffe 0.
- **CAS-Latenz/Phase** (`CL`, `O_sdram_clk` 180°) sind im RTL gesetzt; bei einem
  anderen Takt ggf. am Board nachjustieren.

---

## B.4 Den Linux-Kernel bauen

Das macht `linux/build-kernel.sh` automatisch; hier die Schritte einzeln, damit
du verstehst, was passiert.

### B.4.1 Das winzige `/init` (Userspace ohne libc)

Da Buildroot für **RV32 nur glibc** anbietet (zu groß für 8 MB), bauen wir **kein**
libc-Userspace, sondern ein **statisches `/init`** mit rohen Syscalls:

```bash
cd linux
~/oss-cad-suite/bin/riscv-none-elf-gcc -march=rv32ima -mabi=ilp32 -Os \
    -ffreestanding -nostdlib -static -fno-pic -o init init.c
~/oss-cad-suite/bin/riscv-none-elf-strip init     # ~850 Bytes
```
`init.c` gibt per `write()`-`ecall` eine Meldung aus und läuft dann weiter
(init darf nie enden – sonst paniced der Kernel).

### B.4.2 Kernel-Quelle holen

```bash
wget https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.6.52.tar.xz
tar xf linux-6.6.52.tar.xz && cd linux-6.6.52
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-
```

### B.4.3 Konfiguration: klein + passend zu unserem Kern

```bash
make rv32_defconfig                                   # 32-Bit-Basis
# initramfs-Liste mit absolutem Pfad zu /init vorbereiten:
sed "s#REPLACE_INIT_PATH#$PWD/../init#" ../initramfs.list > .initramfs.list
sed "s#REPLACE_INITRAMFS_LIST#$PWD/.initramfs.list#" ../kernel-fragment.config > .frag.config
./scripts/kconfig/merge_config.sh -m .config .frag.config
make olddefconfig
```

Das Fragment (`kernel-fragment.config`) erzwingt die **vier entscheidenden
Einstellungen**:

| Einstellung | Warum |
|-------------|-------|
| `# CONFIG_RISCV_ISA_C is not set` | Kern kann keine Compressed-Befehle |
| `# CONFIG_EFI is not set` | **EFI macht `select RISCV_ISA_C`** – ohne EFI bleibt C aus! |
| `# CONFIG_STRICT_KERNEL_RWX is not set` | sonst 4-MB-Section-Alignment → **21-MB**-Padding im Image |
| `CONFIG_HVC_RISCV_SBI=y` + `earlycon=sbi` | Konsole über SBI, kein UART-Treiber |

Dazu: `CONFIG_NET/DRM/USB/MMC/BLOCK/MODULES … is not set` (Diät), `SLUB_TINY`,
`CC_OPTIMIZE_FOR_SIZE`, `INITRAMFS_SOURCE` auf unsere Liste.

Prüfen, dass es griff:
```bash
grep -E "RISCV_ISA_C|EFI|STRICT_KERNEL_RWX" .config
# erwartet: alle drei "is not set"
```

### B.4.4 Bauen und Größe prüfen

```bash
make -j$(nproc) Image
ls -l arch/riscv/boot/Image
# Ziel: ~5 MB. 21 MB = STRICT_KERNEL_RWX noch an. Kein Compressed:
riscv64-linux-gnu-objdump -d vmlinux | grep -cE "\sc\.[a-z]"   # muss 0 sein
```

### B.4.5 Device-Tree (DTB) bauen

```bash
make scripts_dtc
scripts/dtc/dtc -I dts -O dtb -o ../eigenkern.dtb ../eigenkern.dts
```
`eigenkern.dts` beschreibt: CPU `rv32ima` + `sv32`, `timebase-frequency 27 MHz`,
`memory@80000000` (8 MB), und `bootargs = "console=hvc0 earlycon=sbi rdinit=/init"`.

---

## B.5 Die Boot-Firmware + den Boot-Bitstream bauen

Der Kernel (5 MB) passt nicht ins 16-KB-Boot-BRAM. Lösung: Eine M-Mode-Firmware
(`boot_linux.c` = unsere SBI **+** ein UART-Loader) empfängt Kernel+DTB über die
serielle Leitung ins SDRAM und springt dann nach S-Mode.

```bash
cd ..                      # zurück nach 04-eigener-mmu-kern/
./build_boot_linux.sh      # Firmware -> firmware.hex -> Bitstream boot_linux.fs
```
Lade-Layout (in `boot_linux.c`): Kernel @ `0x8000_0000`, DTB @ `0x807F_0000`
(die SBI liegt im BRAM, also ist das ganze SDRAM frei für Linux).

**Falle:** Im Empfang **nichts senden** (keine Fortschritts-Zeichen)! Der UART hat
**kein FIFO** – ein `putc` blockiert ~87 µs und würde ankommende Bytes
verschlucken → korrupter Kernel. Der Fortschritt kommt vom Host-Skript.

---

## B.6 Flashen, Kernel senden, booten

```bash
openFPGALoader -b tangnano20k boot_linux.fs        # Boot-Firmware ins SRAM
# Board druckt jetzt "SENDKERNEL" und wartet. Dann:
python3 linux/upload-linux.py /dev/ttyUSB1 \
        linux/linux-6.6.52/arch/riscv/boot/Image \
        linux/eigenkern.dtb
```
Das Skript wartet auf `SENDKERNEL`, schickt `[Kernel-Größe][DTB-Größe][Kernel][DTB]`
(je 4-Byte little-endian Längen), und zeigt danach den **Boot-Log**. Der Transfer
der 5 MB dauert bei 115200 Baud **~7–8 Minuten**. Danach läuft (hoffentlich) Linux.

**Was du im Log erwarten kannst:**
- `NSBI (eigene SBI) bereit.` + `SENDKERNEL` (von der Firmware)
- nach dem Transfer: `Starte Linux (S-Mode)...`
- dann der Linux-Boot-Log über die SBI-Konsole: `Linux version …`,
  Speichererkennung, bis `Run /init as init process` und unser `/init`-Banner.
- **Oder** ein früher `Out of memory`/Panic – dann ist 8 MB zu wenig (siehe A.6).

---

## B.7 Typische Fehler & Lösungen (gesammelt)

| Symptom | Ursache | Lösung |
|---------|---------|--------|
| `gowin_pack`: VCO not in range | rPLL-VCO < 500 MHz | `ODIV_SEL` so wählen, dass VCO 500–1250 MHz |
| Design 149 % LUT4 | BRAM als LUT-RAM | eigener BRAM-Block mit unbedingtem Leseport |
| SDRAM liest 0 | `--vopt ioreg_in_iob` | Flag weglassen |
| Image 21 MB | `STRICT_KERNEL_RWX=y` | abschalten |
| Kernel hat `c.`-Befehle | `RISCV_ISA_C=y` via EFI | `CONFIG_EFI` **und** `RISCV_ISA_C` aus |
| vDSO-Build-Fehler | bare-metal-Toolchain | `riscv64-linux-gnu-gcc` für den Kernel |
| „No C library enabled" (Buildroot) | RV32 hat in Buildroot nur glibc | kein Buildroot-Userspace; statisches `/init` |
| korrupter Kernel nach Upload | TX blockiert RX (kein FIFO) | im Loader beim Empfang nichts senden |
| Illegal instruction früh | Kernel mit C gebaut | C aus (siehe oben) |

---

## B.8 Dateiübersicht

- **CPU/SoC:** `rv32i_core.v` → `rv32im_core.v` → `rv32ima_core.v` →
  `rv32ima_priv_core.v` → `rv32ima_mmu_core.v` (jeder baut auf dem vorigen auf),
  `clint.v`, `plic.v`, `sdram32.v`.
- **SoC-Tops:** `soc_core_board.v` (ohne SDRAM), `soc_sdram_board.v` (mit SDRAM +
  rPLL), `soc_linux_top32.v` (SoC-Innenleben).
- **Firmware:** `board_boot.c`/`board_sdram.c` (Tests), `test_sbi_linux.c`
  (Linux-SBI), **`boot_linux.c`** (SBI + Kernel-Loader).
- **Linux:** `linux/init.c`, `linux/eigenkern.dts`, `linux/kernel-fragment.config`,
  `linux/build-kernel.sh`, `linux/upload-linux.py`.
- **Build:** `build_board.sh`, `build_sdram_board.sh`, `build_boot_linux.sh`.
- **Hintergrund:** `DESIGN.md` (Meilenstein-Plan M1–M9), diese `ANLEITUNG.md`.

---

## B.9 Wenn 8 MB nicht reichen – Auswege

- **Kernel weiter verkleinern:** von `tinyconfig` aus statt `rv32_defconfig`
  aufbauen; alles abwählen außer MMU/SBI-Konsole/initramfs/ELF.
- **Takt erhöhen:** Der Kern schafft ~38 MHz. Mit PLL auf 33 MhZ (VCO prüfen!)
  bootet es ~20 % schneller.
- **Mehr RAM:** Der GW2AR-Die ist auf 8 MB festgelegt; mehr ginge nur mit externem
  SDRAM/HyperRAM an freien Pins (größerer Umbau).
- **Pipelining:** Den mehrzyklischen Kern pipelinen hebt den Takt deutlich – das
  ist aber ein eigenes, großes Projekt.

Viel Erfolg – und denk dran: Schon ein Kernel, der über **deine eigene SBI** die
ersten Zeilen druckt, ist ein kompletter, selbst gebauter RISC-V-Software-Stack.
