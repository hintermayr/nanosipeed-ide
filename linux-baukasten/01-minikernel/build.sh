#!/usr/bin/env bash
# build.sh – baut den Mini-Kernel zu firmware.hex (für den generischen SoC).
# Nutzt die riscv-none-elf-Toolchain aus der oss-cad-suite.
set -euo pipefail
cd "$(dirname "$0")"

TC="${TC:-$HOME/oss-cad-suite/bin}"
GCC="$TC/riscv-none-elf-gcc"
OBJCOPY="$TC/riscv-none-elf-objcopy"
SIZE="$TC/riscv-none-elf-size"

CFLAGS="-march=rv32i -mabi=ilp32 -Os -ffreestanding -nostdlib -nostartfiles"
CFLAGS="$CFLAGS -ffunction-sections -fdata-sections -Wl,--gc-sections -Wall"

echo "== Kompilieren =="
"$GCC" $CFLAGS -T link.ld start.S ctx.S kernel.c -o kernel.elf
"$OBJCOPY" -O binary kernel.elf kernel.bin
python3 -I bin2hex.py kernel.bin firmware.hex
[ -x "$SIZE" ] && "$SIZE" kernel.elf || true

echo
echo "Fertig: firmware.hex"
echo "In der IDE: generischen SoC bauen (Standard 4096 Woerter / 16 KiB reicht)"
echo "und diese firmware.hex verwenden. Noch einfacher: Firmware 'Mini-Kernel"
echo "(Multitasking, kooperativ)' direkt im SoC-Tab waehlen."
