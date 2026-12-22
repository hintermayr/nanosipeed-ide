#!/usr/bin/env bash
# sd-linux-deploy.sh – microSD fuer den "Linux-von-SD"-Bitstream (sd_linux.fs /
# boot_sd.c) vorbereiten: FAT32 anlegen und die ZWEI Dateien ablegen, die die
# Boot-Firmware liest:
#     IMAGE      <- linux/linux-6.6.52/arch/riscv/boot/Image   (Kernel)
#     BOARD.DTB  <- linux/eigenkern.dtb                        (Device Tree, 27 MHz)
#
# Aufruf:   ./sd-linux-deploy.sh /dev/sdX      (X = der Kartenleser, NICHT die SSD!)
# Beispiel: ./sd-linux-deploy.sh /dev/sdb
#
# Sicherheit: Das Skript weigert sich, die System-/NVMe-Platte oder das Geraet
# hinter "/" bzw. "/boot/efi" anzufassen, akzeptiert nur Wechselmedien und
# verlangt, dass du den Geraetepfad zur Bestaetigung noch einmal eintippst.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMG="$SCRIPT_DIR/linux/linux-6.6.52/arch/riscv/boot/Image"
DTB="$SCRIPT_DIR/linux/eigenkern.dtb"
LABEL="NANOLINUX"

die(){ echo "ABBRUCH: $*" >&2; exit 1; }

[ $# -eq 1 ] || die "genau ein Argument erwartet: der Kartenleser-Geraetepfad (z.B. /dev/sdb)."
DEV="$1"

[ -f "$IMG" ] || die "Kernel nicht gefunden: $IMG"
[ -f "$DTB" ] || die "DTB nicht gefunden: $DTB"
[ -b "$DEV" ] || die "$DEV ist kein Blockgeraet. Steckt der Kartenleser? (lsblk pruefen)"

# ---- Basisgeraet bestimmen (sdb1 -> sdb, mmcblk0p1 -> mmcblk0) ----
BASE="$(lsblk -ndo PKNAME "$DEV" 2>/dev/null || true)"
[ -n "$BASE" ] || BASE="$(basename "$DEV")"
BASEDEV="/dev/$BASE"

# ---- Harte Schutzregeln ----
case "$BASE" in
  nvme*|loop*|dm-*|md*|zram*) die "$BASEDEV ist eine System-/virtuelle Platte. Niemals!";;
esac
# Geraet hinter / und /boot/efi ermitteln und ausschliessen
for mp in / /boot /boot/efi /home; do
  src="$(findmnt -nvo SOURCE --target "$mp" 2>/dev/null || true)"
  [ -z "$src" ] && continue
  sysbase="$(lsblk -ndo PKNAME "$src" 2>/dev/null || basename "$src")"
  [ "/dev/$sysbase" = "$BASEDEV" ] && die "$BASEDEV traegt das System ($mp). Niemals formatieren!"
done
# Nur Wechselmedien zulassen (mmcblk oder removable==1); sonst nur mit FORCE=1
RM="$(cat "/sys/block/$BASE/removable" 2>/dev/null || echo 0)"
if [ "$RM" != "1" ] && [[ "$BASE" != mmcblk* ]]; then
  [ "${FORCE:-0}" = "1" ] || die "$BASEDEV ist nicht als Wechselmedium markiert. Wenn du SICHER bist: FORCE=1 davor setzen."
fi
SIZE_BYTES="$(blockdev --getsize64 "$BASEDEV" 2>/dev/null || echo 0)"
if [ "$SIZE_BYTES" -gt $((256*1024*1024*1024)) ]; then
  die "$BASEDEV ist $((SIZE_BYTES/1024/1024/1024)) GB gross – das ist keine typische microSD. Sicherheitsstopp."
fi

# ---- Partitionsknoten (sdb -> sdb1, mmcblk0 -> mmcblk0p1) ----
if [[ "$BASE" =~ [0-9]$ ]]; then PART="${BASEDEV}p1"; else PART="${BASEDEV}1"; fi

echo "================= microSD vorbereiten ================="
lsblk -o NAME,SIZE,TYPE,RM,MOUNTPOINT,MODEL "$BASEDEV"
echo "-------------------------------------------------------"
echo "ES WIRD KOMPLETT GELOESCHT:  $BASEDEV  ($((SIZE_BYTES/1024/1024)) MB)"
echo "Danach FAT32 + Dateien:      IMAGE ($(wc -c < "$IMG") B), BOARD.DTB ($(wc -c < "$DTB") B)"
echo "-------------------------------------------------------"
read -r -p "Zum Bestaetigen den Geraetepfad exakt eintippen ($BASEDEV): " CONFIRM
[ "$CONFIRM" = "$BASEDEV" ] || die "Bestaetigung stimmt nicht ueberein."

# ---- Alle Partitionen des Geraets aushaengen ----
for p in $(lsblk -nro NAME "$BASEDEV" | tail -n +2); do
  sudo umount "/dev/$p" 2>/dev/null || true
done

echo "== 1/3  MBR + eine FAT32-Partition anlegen =="
sudo sfdisk --quiet --wipe always "$BASEDEV" <<<'label: dos
,,c'
sudo partprobe "$BASEDEV" 2>/dev/null || true
# auf den Partitionsknoten warten
for _ in $(seq 1 20); do [ -b "$PART" ] && break; sleep 0.3; done
[ -b "$PART" ] || die "Partition $PART ist nicht aufgetaucht."

echo "== 2/3  FAT32 formatieren ($LABEL) =="
sudo mkfs.vfat -F 32 -n "$LABEL" "$PART" >/dev/null

echo "== 3/3  Dateien kopieren =="
MNT="$(mktemp -d)"
sudo mount "$PART" "$MNT"
sudo cp "$IMG" "$MNT/IMAGE"
sudo cp "$DTB" "$MNT/BOARD.DTB"
sync
echo "   Inhalt der Karte:"
ls -l "$MNT" | sed 's/^/     /'
sudo umount "$MNT"; rmdir "$MNT"

echo "======================================================="
echo "FERTIG. microSD ins Board stecken, dann den Bitstream flashen:"
echo "  (ttyUSB1 vorher im Seriell-Monitor schliessen!)"
echo "  fluechtig (SRAM, zum Testen):  openFPGALoader -b tangnano20k $SCRIPT_DIR/sd_linux.fs"
echo "  dauerhaft (SPI-Flash):         openFPGALoader -b tangnano20k -f $SCRIPT_DIR/sd_linux.fs"
echo "Danach Reset -> der Bootlog ('Lade IMAGE ... Lade BOARD.DTB ...') kommt auf"
echo "UART (115200 auf ttyUSB1) und HDMI, dann bootet Linux von der Karte."
