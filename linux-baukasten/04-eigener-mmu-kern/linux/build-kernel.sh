#!/usr/bin/env bash
# build-kernel.sh – baut den Linux-Kernel (rv32ima, Sv32, SBI-Konsole) DIREKT mit
# der vorhandenen riscv-none-elf-gcc (kein Buildroot). Bettet unser statisches
# /init als initramfs ein. Ergebnis: arch/riscv/boot/Image (+ dessen Größe = der
# entscheidende 8-MB-Test). Milestone M9b.4d, Teil 1.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"
TC="${TC:-$HOME/oss-cad-suite/bin}"
KVER="${KVER:-6.6.52}"
KDIR="linux-${KVER}"
KURL="https://cdn.kernel.org/pub/linux/kernel/v6.x/${KDIR}.tar.xz"
# Kernel: Linux-gerichtete Toolchain (baut die vDSO; kompiliert rv32ima).
KCROSS="${KCROSS:-riscv64-linux-gnu-}"
# /init: bare-metal-Toolchain reicht (statisch, -nostdlib, keine libc noetig).
ICROSS="${ICROSS:-${TC}/riscv-none-elf-}"
export PATH="$TC:$PATH"
JOBS="$(nproc)"

# /init bauen (statisch, ohne libc). -lgcc liefert die 64-bit-Arithmetik-Helfer
# (__lshrdi3 u.a.), die der eingebaute SSH-Krypto-Stack (sha512/poly1305/curve25519)
# braucht; ohne -lgcc schlaegt das Linken mit undefined reference fehl.
echo "== /init bauen (NanoSipeed-Shell nsh.c) =="
"${ICROSS}gcc" -march=rv32ima -mabi=ilp32 -Os -ffreestanding -nostdlib -static -fno-pic \
    -o init nsh.c -lgcc
"${ICROSS}strip" init
echo "   /init: $(wc -c < init) Bytes"

# Kernel-Quelle holen
if [ ! -d "$KDIR" ]; then
    echo "== Kernel ${KVER} holen (~140 MB) =="
    wget -q "$KURL" -O "${KDIR}.tar.xz"
    tar xf "${KDIR}.tar.xz"
    rm -f "${KDIR}.tar.xz"
fi

# Eigene Kernel-Patches anwenden (idempotent: schon angewendete werden uebersprungen).
# Wichtigster Patch: Jitterentropy-Selbsttest ueberspringen - sonst Dauer-Hang beim
# Boot auf dem langsamen, TLB-losen Core (siehe patches/*.patch).
if [ -d patches ]; then
    for p in patches/*.patch; do
        [ -e "$p" ] || continue
        if patch -p1 -d "$KDIR" --dry-run --silent < "$p" >/dev/null 2>&1; then
            echo "== Patch anwenden: $(basename "$p") =="
            patch -p1 -d "$KDIR" < "$p"
        else
            echo "== Patch schon angewendet (uebersprungen): $(basename "$p") =="
        fi
    done
fi

# Eigenen Blockgeraetetreiber (microSD) in den Kernelbaum einklinken.
# Quelle bleibt bei uns getrackt (linux/nanosd_blk.c); hier nur hineinkopieren
# und per obj-y in drivers/block/Makefile fest einbauen (idempotent).
echo "== SD-Blocktreiber einklinken (nanosd_blk.c) =="
cp -f nanosd_blk.c "${KDIR}/drivers/block/nanosd_blk.c"
if ! grep -q 'nanosd_blk.o' "${KDIR}/drivers/block/Makefile"; then
    echo 'obj-y += nanosd_blk.o' >> "${KDIR}/drivers/block/Makefile"
fi

# Config vorbereiten: initramfs-Liste + init-Pfad absolut einsetzen
sed "s#REPLACE_INIT_PATH#${HERE}/init#" initramfs.list > "${KDIR}/.initramfs.list"

# Optional: MicroPython-Userspace-Binary (import npu via /dev/mem) ins initramfs
# legen, wenn MP_BIN gesetzt ist. Default: NICHT enthalten (spart RAM, 8 MB sind
# knapp). Beispiel:
#   MP_BIN=../python/micropython/ports/nanosipeed_linux/build/micropython ./build-kernel.sh
if [ -n "${MP_BIN:-}" ] && [ -f "${MP_BIN}" ]; then
    MP_ABS="$(readlink -f "${MP_BIN}")"
    echo "file /micropython ${MP_ABS} 755 0 0" >> "${KDIR}/.initramfs.list"
    echo "== initramfs: MicroPython eingebunden (${MP_ABS}, $(( $(wc -c < "${MP_ABS}") / 1024 )) KiB) =="
fi
sed "s#REPLACE_INITRAMFS_LIST#${HERE}/${KDIR}/.initramfs.list#" kernel-fragment.config \
    > "${KDIR}/.eigen-fragment.config"

cd "$KDIR"
export ARCH=riscv CROSS_COMPILE="$KCROSS"

echo "== Basis: rv32_defconfig =="
make rv32_defconfig
echo "== Fragment mergen =="
./scripts/kconfig/merge_config.sh -m .config .eigen-fragment.config
make olddefconfig

echo "== Kernel bauen (Image) =="
make -j"$JOBS" Image

echo "== DTB kompilieren (eigenkern.dts, mit Kernel-eigenem dtc) =="
make scripts_dtc >/dev/null 2>&1 || true
DTC="scripts/dtc/dtc"
[ -x "$DTC" ] || DTC="$(command -v dtc || true)"
"$DTC" -I dts -O dtb -o "${HERE}/eigenkern.dtb" "${HERE}/eigenkern.dts"
echo "   DTB: $(wc -c < "${HERE}/eigenkern.dtb") Bytes"

echo
echo "=== ERGEBNIS ==="
ls -l arch/riscv/boot/Image
echo "Image-Groesse: $(( $(wc -c < arch/riscv/boot/Image) / 1024 )) KiB"
echo "(8 MB RAM = 8192 KiB; Image + initramfs + Arbeitsspeicher muessen hineinpassen.)"
