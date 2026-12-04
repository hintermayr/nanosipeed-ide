#!/usr/bin/env bash
# build.sh – baut das Beispiel-Kernel-Modul hello_nanosipeed.ko.
#
#   ./build.sh            -> gegen den laufenden Host-Kernel (schnell testen)
#   ./build.sh cross      -> gegen den eigenen RISC-V-Kernel (Cross-Build)
#
# Fuer den Cross-Build muss der eigene Kernel-Baum konfiguriert und einmal gebaut
# sein (siehe Kapitel "Linux-Kernel bauen"). KDIR darauf zeigen lassen.
set -euo pipefail
cd "$(dirname "$0")"

MODE="${1:-host}"
if [ "$MODE" = "cross" ]; then
    KDIR="${KDIR:-../04-eigener-mmu-kern/linux/linux-src}"
    echo "== Cross-Build (riscv) gegen $KDIR =="
    make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- KDIR="$KDIR"
else
    echo "== Host-Build gegen /lib/modules/$(uname -r)/build =="
    make
fi

echo
echo "Fertig:"
ls -l hello_nanosipeed.ko
echo
echo "modinfo:"
modinfo hello_nanosipeed.ko | sed 's/^/  /'
