#!/usr/bin/env bash
# build-micropython-linux.sh - baut MicroPython als RV32-Linux-USERSPACE-Programm
# (laeuft UNTER dem eigenen Linux-Kern, nicht bare-metal). NPU-Zugriff per
# /dev/mem-mmap. Ergebnis: ports/nanosipeed_linux/build/micropython (statisches
# rv32ima-ilp32-ELF), das ins initramfs gelegt werden kann.
#
# Nutzung: ./build-micropython-linux.sh
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MP=micropython
PORTDIR="$MP/ports/nanosipeed_linux"

[ -d "$MP" ] || { echo "micropython/ fehlt - erst 'git clone' (siehe README)"; exit 1; }

echo "== Port in den micropython-Baum kopieren (Basis aus port/, Overlay aus port_linux/) =="
mkdir -p "$PORTDIR"
cp port/*       "$PORTDIR/"      # gemeinsame Dateien: mpconfigport.h, modnpu.c, ...
cp port_linux/* "$PORTDIR/"      # Linux-Overlay: start.S, Makefile, main_linux.c, linux_io.c
rm -f "$PORTDIR/main.c" "$PORTDIR/uart_core.c" "$PORTDIR/link_mp.ld"   # bare-metal-only

echo "== Bauen (qstr-Generierung + Port) =="
make -C "$PORTDIR" CROSS_COMPILE="$TC/riscv-none-elf-" -j"$(nproc)"

echo
echo "== Ergebnis =="
ls -l "$PORTDIR/build/micropython" 2>/dev/null
file "$PORTDIR/build/micropython" 2>/dev/null || true
echo
echo "Ins initramfs legen (siehe linux/initramfs.list) und unter Linux starten:"
echo "    /micropython"
echo "  >>> import npu; npu.selftest()"
