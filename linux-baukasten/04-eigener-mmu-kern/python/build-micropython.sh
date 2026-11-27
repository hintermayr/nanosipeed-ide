#!/usr/bin/env bash
# build-micropython.sh – baut MicroPython als bare-metal-Firmware für den eigenen
# RV32IMA-SoC. Kopiert den Port (port/) in den micropython-Baum und ruft make.
# Ergebnis: firmware.bin (läuft im SDRAM, REPL über UART).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MP=micropython
PORTDIR="$MP/ports/nanosipeed"

[ -d "$MP" ] || { echo "micropython/ fehlt – erst 'git clone' (siehe README)"; exit 1; }

echo "== Port in den micropython-Baum kopieren =="
mkdir -p "$PORTDIR"
cp port/* "$PORTDIR/"

echo "== Bauen (mpy qstr-Generierung + Port) =="
make -C "$PORTDIR" CROSS_COMPILE="$TC/riscv-none-elf-" -j"$(nproc)"

echo
echo "== Ergebnis =="
ls -l "$PORTDIR/build/firmware.bin" "$PORTDIR/build/firmware.elf" 2>/dev/null
echo "firmware.bin per Bootloader ins SDRAM (0x80000000) laden und anspringen."
