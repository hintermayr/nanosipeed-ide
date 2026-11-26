#!/usr/bin/env bash
# build-linux.sh – Software-Baukasten: baut ein minimales RISC-V-Linux
# (Kernel + Rootfs) mit Buildroot für den VexRiscv-SoC (Variante 03-vexriscv).
#
# WICHTIG: Das erzeugte Image braucht einen Linux-fähigen SoC (MMU + >= mehrere
# MB RAM). Der Standard-PicoRV32 der IDE kann es NICHT booten – dafür ist
# Variante D (Mini-Kernel) gedacht. Dieses Image ist das Gegenstück zum
# VexRiscv-SoC aus ../03-vexriscv.
#
# Buildroot lädt beim ersten Lauf viele Quellen aus dem Netz und braucht je nach
# Rechner 20–60 min und ~5–10 GB Plattenplatz. Nichts davon läuft automatisch
# ohne dein Zutun – du startest es bewusst.
set -euo pipefail
cd "$(dirname "$0")"

BR_VERSION="${BR_VERSION:-2024.02.10}"          # gepinnte Buildroot-LTS
BR_DIR="buildroot-${BR_VERSION}"
BR_URL="https://github.com/buildroot/buildroot"

if [ ! -d "$BR_DIR" ]; then
    echo "== Buildroot ${BR_VERSION} holen =="
    git clone --depth 1 --branch "$BR_VERSION" "$BR_URL" "$BR_DIR"
fi

echo "== Konfiguration anwenden =="
# Start-Defconfig als Grundlage (an den SoC anzupassen, siehe README/Kommentare)
cp nanosipeed_defconfig "$BR_DIR/configs/nanosipeed_defconfig"
# Device-Tree + Kernel-Fragment bereitstellen
mkdir -p "$BR_DIR/board/nanosipeed"
cp nanosipeed.dts linux-fragment.config "$BR_DIR/board/nanosipeed/" 2>/dev/null || true

make -C "$BR_DIR" nanosipeed_defconfig

echo "== Bauen (dies dauert) =="
make -C "$BR_DIR" -j"$(nproc)"

echo
echo "Fertig. Ergebnisse in $BR_DIR/output/images/ :"
ls -l "$BR_DIR/output/images/" || true
echo
echo "Typisch: Image (Kernel), rootfs.cpio/ext2, und die .dtb."
echo "Diese werden vom VexRiscv-SoC (../03-vexriscv) geladen (SPI-Flash/SD)."
