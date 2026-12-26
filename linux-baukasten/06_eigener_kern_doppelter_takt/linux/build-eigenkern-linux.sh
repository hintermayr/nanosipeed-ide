#!/usr/bin/env bash
# build-eigenkern-linux.sh – baut ein minimales RV32-Linux (Kernel + BusyBox-
# initramfs) für den EIGENEN Kern (soc_sdram_board). Erzeugt ein kernel-Image
# mit eingebettetem Device-Tree (eigenkern.dts) und Rootfs. Milestone M9b.4b.
#
# ACHTUNG: Buildroot lädt beim ersten Lauf viele Quellen aus dem Netz und baut
# eine komplette Toolchain -> ~20-60 min und mehrere GB. Bewusst starten.
# Konsole läuft über SBI (hvc0); 8 MB RAM ist sehr knapp -> Rootfs minimal.
set -euo pipefail
cd "$(dirname "$0")"

BR_VERSION="${BR_VERSION:-2024.02.10}"
BR_DIR="buildroot-${BR_VERSION}"
BR_URL="https://github.com/buildroot/buildroot"

if [ ! -d "$BR_DIR" ]; then
    echo "== Buildroot ${BR_VERSION} holen =="
    git clone --depth 1 --branch "$BR_VERSION" "$BR_URL" "$BR_DIR"
fi

echo "== Konfiguration für den eigenen Kern anwenden =="
cp eigenkern_defconfig "$BR_DIR/configs/eigenkern_defconfig"
mkdir -p "$BR_DIR/board/eigenkern"
cp eigenkern.dts linux-fragment.config "$BR_DIR/board/eigenkern/"

make -C "$BR_DIR" eigenkern_defconfig
echo "== Bauen (dies dauert) =="
make -C "$BR_DIR" -j"$(nproc)"

echo
echo "Fertig. Ergebnisse in $BR_DIR/output/images/ :"
ls -l "$BR_DIR/output/images/" || true
echo "Erwartet: Image (Kernel) mit eingebettetem DTB + initramfs."
echo "Nächster Schritt: Image + DTB per Bootloader ins SDRAM (0x80000000) laden"
echo "und nach S-Mode uebergeben (a0=hartid, a1=dtb)."
