# Linux auf dem eigenen Kern (M9b.4b)

Platform-korrekte Linux-Build-Eingaben für den **eigenen** RISC-V-SoC
(`soc_sdram_board`) – im Gegensatz zu `../../02-buildkit/`, das auf den
VexRiscv-SoC zielt.

## Was hier anders ist (an den eigenen Kern angepasst)

| Punkt | eigener Kern | (VexRiscv-Buildkit) |
|-------|--------------|---------------------|
| RAM-Basis | `0x80000000`, 8 MiB | 0x40000000 |
| Konsole | **SBI** (`hvc0`, `earlycon=sbi`) | liteuart-Treiber |
| ISA | `rv32ima` **ohne C** | rv32imac |
| Timer | SBI-TIME (`set_timer`) | CLINT direkt |
| timebase | 27 MHz | 50 MHz |

Dateien: `eigenkern.dts` (Device-Tree), `linux-fragment.config` (Kernel-Fragment:
SBI-Konsole, kein C, minimal), `eigenkern_defconfig` (Buildroot: musl, BusyBox-
initramfs), `build-eigenkern-linux.sh` (Build).

## Warum das booten *kann* (Readiness-Checks, bestanden)

- **CSRs/ISA grün**: der Kern liefert `time`/`cycle`/`instret` (rdtime), `misa`
  meldet **RV32IMASU**, alle S-Mode-CSRs vorhanden; unbekannte CSRs lesen 0 /
  Schreiben ignoriert → Linux' CSR-Prober löst keine Illegal-Traps aus.
- **Konsole grün**: Linux nutzt `earlycon=sbi` + `hvc0` über die eigene SBI –
  der Custom-UART braucht **keinen** Linux-Treiber.
- **MMU/SBI grün**: Sv32 + die SBI-/S-Mode-Umgebung sind in Sim bewiesen (M9b.4a).

## Was noch fehlt (ehrlich)

1. **Build**: `./build-eigenkern-linux.sh` (lange, GB-weise Downloads).
2. **SBI erweitern**: M9b.4a ist ein Legacy-Subset. Für Linux nötig:
   - `set_timer` **absolut** (Linux übergibt absolute `stime_value`; M schreibt
     `mtimecmp` direkt) – aktuell relativ.
   - SBI-v0.2 **base/probe**, **TIME**-Extension, **HSM** (1 Hart), **SRST**.
3. **Boot-Chain**: Kernel-`Image` + DTB müssen ins SDRAM (`0x80000000`). Das
   16-KB-Boot-BRAM ist zu klein → Bootloader liest Image+DTB aus dem **SPI-Flash**
   (per `openFPGALoader -f` an feste Offsets geschrieben) ins SDRAM, setzt
   `a0=hartid`, `a1=dtb` und springt per `mret` nach S-Mode. Dafür einen
   SPI-Flash-Leser im SoC/Bootloader ergänzen.
4. **Validierung**: nur am Board (Kernel-Image ist zu groß für die iverilog-Sim).

## Wichtige Erkenntnis: Buildroot-Userspace scheidet für 8 MB aus

Ein Testlauf mit Buildroot 2024.02.10 hat gezeigt: **Für RISC-V 32-Bit bietet
Buildroot nur glibc an** – `musl` und `uClibc` sind dort nur für **RISC-V 64**
freigegeben (`BR2_PACKAGE_MUSL_ARCH_SUPPORTS: default y if BR2_RISCV_64`, ebenso
uClibc). glibc (mehrere MB) passt zusammen mit dem Kernel **niemals in 8 MB**.
Der Weg „Buildroot-Volluserspace" ist auf dieser Hardware also **nicht gangbar**.

## Revidierter Plan (für 8 MB realistisch)

Statt eines libc-Userspaces: **Kernel + winziges statisches initramfs ohne libc**.
1. **Linux-Kernel** (rv32ima, Sv32, SBI-Konsole) direkt bauen – mit der vorhandenen
   `riscv-none-elf-gcc` (der Kernel ist freistehend, `-nostdlib`), kein
   Buildroot/Toolchain-Bau nötig. DTB aus `eigenkern.dts` kompiliert der Kernel.
2. **`/init`** als winziges, statisch gelinktes Programm mit `riscv-none-elf-gcc
   -nostdlib` und rohen `ecall`-Syscalls (write/exit) – wenige KB, **keine libc**.
   Als CPIO-initramfs in den Kernel eingebettet (`CONFIG_INITRAMFS_SOURCE`).
3. **SBI**: `test_sbi_linux.c` (Linux-taugliche SBI, hier verifiziert) ist die
   M-Mode-Firmware darunter.
4. **Boot-Chain**: Kernel-`Image` + DTB ins SDRAM (`0x80000000`). Da das 16-KB-
   Boot-BRAM zu klein ist, liest der Bootloader beides aus dem **SPI-Flash**
   (per `openFPGALoader -f` an feste Offsets geschrieben) ins SDRAM und springt
   per `mret` nach S-Mode. Dafür einen SPI-Flash-Leser im SoC/Bootloader ergänzen.
5. **Validierung nur am Board** (Kernel zu groß für die iverilog-Sim); erster
   Erfolg kann „Kernel bootet, mountet initramfs, `/init` läuft" sein.

Das ist ein mehrteiliges Board-Projekt – die Firmware-Basis (SBI) steht und ist
verifiziert, der Kernel-/Boot-Chain-Teil ist der nächste große Brocken.

## Stand Kernel-Build (Teil 1 versucht) – zwei echte Blocker gefunden

`build-kernel.sh` lädt Linux 6.6.52 und versucht einen Direkt-Build. Ergebnis:

1. **Toolchain**: Die vorhandene `riscv-none-elf-gcc` (newlib, bare-metal) kann die
   **vDSO** nicht bauen → `error: '__vdso_rt_sigreturn_offset' undeclared`. Für
   den Kernel braucht es eine **Linux-gerichtete** RV32-Toolchain mit `ilp32`-
   Multilib (z. B. ein Bootlin-`riscv32`-glibc/musl-Toolchain, oder Debians
   `gcc-riscv64-linux-gnu` **nur** falls es rv32-Multilib mitbringt). Keine solche
   ist hier installiert.
2. **Config**: `rv32_defconfig` ist **nicht** minimal – es zieht DRM/nouveau,
   Netzwerk und hunderte Treiber herein (viel zu groß für 8 MB, langer Build). Für
   diese Hardware muss die Config **from scratch minimal** sein (Basis
   `tinyconfig` + nur RV32/MMU/SBI-Konsole/initramfs), nicht `rv32_defconfig`.

### Konkreter nächster Schritt (M9b.4d, Teil 1 – braucht Zutun)

- Eine **rv32-Linux-Toolchain** bereitstellen (Download eines Bootlin-Toolchains
  **oder** `sudo apt install gcc-riscv64-linux-gnu` + rv32-Multilib prüfen).
- `CROSS_COMPILE` darauf setzen, Config von `tinyconfig` aus **minimal** aufbauen
  (nur das Nötige), Image bauen und Größe gegen 8 MB prüfen.

`/init` (statisch, 852 B, ohne libc) und das initramfs-Gerüst stehen bereits und
sind wiederverwendbar; nur der Kernel selbst fehlt noch.
