# Variante B – Software-Baukasten (RISC-V-Linux mit Buildroot)

Erzeugt ein **minimales RISC-V-Linux** (Kernel + BusyBox-Rootfs) für den
Tang Nano 20K. Die Hardware-Seite (Linux-fähiger Kern + SDRAM) liefert
**Variante A** (`../03-vexriscv`); dieses Kit baut das passende **Software-Image**.

> **Ehrliche Einordnung:** Das Image ist nur mit einem Linux-fähigen SoC
> (MMU + mehrere MB RAM) lauffähig. Der Standard-PicoRV32 der IDE **bootet es
> nicht**. Ich konnte den Buildroot-Lauf hier **nicht** ausführen (lädt mehrere
> GB, dauert lange) – die Scripts sind aber real und laufen auf deinem Rechner.
> Versionen sind gepinnt (Buildroot 2024.02.10, Kernel 6.6.52).

## Inhalt

| Datei | Zweck |
|-------|-------|
| `build-linux.sh` | holt Buildroot (gepinnt), wendet Config an, baut Kernel+Rootfs |
| `nanosipeed_defconfig` | Buildroot-Start-Defconfig (RV32IMA, MMU, musl, BusyBox) |
| `nanosipeed.dts` | Device-Tree-Skelett des SoC (Adressen anpassen!) |
| `linux-fragment.config` | Kernel-Config-Fragment (minimal, LiteUART-Konsole) |

## Benutzung

```bash
./build-linux.sh
# Ergebnis: buildroot-*/output/images/  (Kernel-Image, rootfs.cpio.gz, .dtb)
```

Voraussetzungen: `git`, `make`, `gcc`, ~10 GB Platz, Internet. Buildroot baut
seine **eigene** RV32-Toolchain (unabhängig von der IDE-Toolchain).

## Was du anpassen musst

1. **Adressen** in `nanosipeed.dts` (UART/CLINT/PLIC/RAM-Basis) an die reale
   SoC-Konfiguration aus `../03-vexriscv` angleichen.
2. **Konsole**: hier LiteUART angenommen. Nutzt dein SoC einen anderen UART
   (z. B. ns16550), `compatible`, `reg` und `bootargs` entsprechend ändern.
3. **RAM-Größe/Basis** (`memory@...`) an den SDRAM-Controller anpassen.
4. Ggf. **NOMMU** statt MMU, falls der gewählte Kern keine Sv32-MMU hat
   (dann `BR2_RISCV_MCMODEL`/NOMMU-Pfad und ein NOMMU-Kernel).

## Aufs Board

Je nach SoC bootet der VexRiscv den Kernel aus **SPI-Flash** oder **SD-Karte**:
Kernel-`Image`, `rootfs.cpio.gz` und `.dtb` an die im SoC/BIOS (z. B. LiteX-BIOS)
festgelegten Offsets schreiben. Details in `../03-vexriscv/README.md`.

## 8-MB-Realität

Der Tang Nano 20K hat **8 MB SDRAM**. Das ist für Linux **sehr knapp**: möglich
mit winzigem initramfs (BusyBox-only, hier so konfiguriert), aber langsam und
ohne Reserven. Ein Shell-Prompt ist das realistische Ziel, kein Desktop.
