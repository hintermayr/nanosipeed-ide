#!/usr/bin/env bash
# fetch-vexriscv.sh – holt den LiteX/VexRiscv-Stack, mit dem sich ein Linux-
# fähiger SoC (inkl. SDRAM-Controller) für den Tang Nano 20K erzeugen lässt.
#
# Das ist EXTERNE IP (LiteX, VexRiscv, Migen u.a.) – bewusst getrennt vom
# Eigencode der IDE. Der eigentliche Boot ist hier NICHT verifiziert.
set -euo pipefail
cd "$(dirname "$0")"

mkdir -p stack && cd stack

if [ ! -f litex_setup.py ]; then
    echo "== litex_setup.py holen =="
    wget -q https://raw.githubusercontent.com/enjoy-digital/litex/master/litex_setup.py
fi

echo "== LiteX + Abhängigkeiten installieren (in dieses Verzeichnis) =="
# installiert litex, litex-boards, migen, pythondata-* (inkl. VexRiscv-SMP),
# und die RISC-V-Toolchain-Anbindung. Lädt viel aus dem Netz.
python3 litex_setup.py --init --install --user

echo
echo "== linux-on-litex-vexriscv holen =="
[ -d linux-on-litex-vexriscv ] || \
    git clone --depth 1 https://github.com/litex-hub/linux-on-litex-vexriscv

echo
echo "Fertig. Weiter in ../README.md: SoC für sipeed_tang_nano_20k generieren."
