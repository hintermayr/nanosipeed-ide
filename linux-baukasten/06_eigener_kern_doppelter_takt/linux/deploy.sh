#!/usr/bin/env bash
# deploy.sh - kartenfreier Ein-Kommando-Deploy eines neuen Linux-IMAGE aufs Board.
#
# Weg (ohne Karten-Umstecken, nur ueber die vorhandene Konsolen-UART ttyUSB1):
#   1) nsh_rx.py  : Image CRC-gesichert nach /mnt/IMGNEW uebertragen (rx-Builtin in nsh)
#   2) swap_reboot.py : /mnt/IMAGE -> .bak sichern, IMGNEW -> IMAGE, sync, WARM-REBOOT
#
# Der Warm-Reboot (boot_sd.c EXT_SRST -> 'j main') startet die Firmware neu und laedt
# das frische IMAGE von SD -> KEIN JTAG-Reflash zur Aktivierung noetig.
# Sicher: bricht der Transfer ab, bleibt das laufende /mnt/IMAGE unberuehrt.
#
# Aufruf:  ./deploy.sh [image] [port]
#   image : Default linux-6.6.52/arch/riscv/boot/Image
#   port  : Default /dev/ttyUSB1
#
# Hinweis Dauer: der Deploy ist SD-schreib-limitiert (~2,9 KiB/s), 5,3 MB ~ 30-38 min.
set -euo pipefail
cd "$(dirname "$0")"
IMG="${1:-linux-6.6.52/arch/riscv/boot/Image}"
PORT="${2:-/dev/ttyUSB1}"

if [ ! -f "$IMG" ]; then echo "FEHLER: Image nicht gefunden: $IMG"; exit 1; fi
echo "== Deploy $IMG -> $PORT =="
echo "   Groesse: $(wc -c < "$IMG") Bytes"

echo "== 1/2  Uebertragung nach /mnt/IMGNEW (CRC-gesichert) =="
python3 -I nsh_rx.py "$PORT" "$IMG" /mnt/IMGNEW

echo "== 2/2  Aktivieren (swap) + Warm-Reboot =="
python3 -I swap_reboot.py "$PORT"

echo "== Fertig: Board bootet das neue IMAGE. =="
