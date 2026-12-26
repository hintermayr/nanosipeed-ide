#!/usr/bin/env python3
# Nach erfolgreichem 'rx' nach /mnt/IMGNEW: altes IMAGE sichern, neues aktivieren,
# syncen, warm rebooten. Sicher: bricht der Transfer ab, bleibt /mnt/IMAGE unberuehrt.
#
# Aktivierung: seit dem Warm-Reboot-Firmware-Fix (boot_sd.c EXT_SRST -> 'j main')
# startet 'reboot' die Firmware NEU und laedt IMAGE frisch von der SD -> das neue
# Image bootet ohne JTAG-Reflash. Dieses Skript wartet auf das Reboot-Banner und
# meldet, ob der Warm-Reboot wirklich durchlief.
#
# Aufruf:  python3 -I swap_reboot.py [port]   (Default /dev/ttyUSB1)
import serial, time, sys
port = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyUSB1"
p = serial.Serial(port, 1000000, timeout=0.4)   # Konsole: 1 Mbaud (CON_DIV=27)

def wait(tok, secs):
    buf = b""; end = time.time() + secs
    while time.time() < end:
        d = p.read(4096)
        if d: buf += d
        if tok in buf: return True
    return False

# --- an die Shell kommen ---
p.write(b"\r"); time.sleep(0.4)
if not wait(b"nanosipeed:/#", 3):
    wait(b"login:", 35); p.write(b"root\r"); wait(b"Password", 4)
    p.write(b"mammut\r"); wait(b"nanosipeed:/#", 6)

# --- Swap: neues Image aktivieren, altes als .bak sichern ---
for cmd in [b"rm -f /mnt/IMAGE.bak",
            b"mv /mnt/IMAGE /mnt/IMAGE.bak",
            b"mv /mnt/IMGNEW /mnt/IMAGE",
            b"sync"]:
    p.write(cmd + b"\r")
    if not wait(b"nanosipeed:/#", 8):
        print("FEHLER: Prompt blieb aus nach:", cmd.decode()); p.close(); sys.exit(2)
print("Swap erledigt, warm reboote ...")

# --- Warm-Reboot ausloesen und auf das Firmware-Neustart-Banner warten ---
p.timeout = 0.4
p.write(b"reboot\r"); p.flush()
# SRST-Marke ('$' + Hinweis) -> Firmware laedt IMAGE neu -> SD/Boot-Banner
ok_srst = wait(b"SRST: Reboot", 20)
ok_boot = wait(b"Kernel von SD laden", 30) or wait(b"Starte Linux", 30)
ok_login = wait(b"login:", 40)
p.close()
if ok_boot or ok_login:
    print("OK: Warm-Reboot durchlief, Board bootet das neue IMAGE.")
    sys.exit(0)
if ok_srst:
    print("WARN: SRST ausgeloest, aber kein Boot-Banner gesehen - bitte Konsole pruefen.")
    sys.exit(3)
print("FEHLER: kein Warm-Reboot erkannt (altes Firmware ohne SRST-Fix?).")
sys.exit(4)
