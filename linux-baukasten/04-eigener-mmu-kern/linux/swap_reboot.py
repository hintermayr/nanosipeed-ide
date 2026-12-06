#!/usr/bin/env python3
# Nach erfolgreichem rx nach /mnt/IMGNEW: altes IMAGE sichern, neues aktivieren,
# syncen, rebooten. Sicher: bricht der Transfer ab, bleibt /mnt/IMAGE unberuehrt.
import serial, time, sys
port = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyUSB1"
p = serial.Serial(port, 115200, timeout=0.4)
def wait(tok, secs):
    buf = b""; end = time.time() + secs
    while time.time() < end:
        d = p.read(4096)
        if d: buf += d
        if tok in buf: return True
    return False
p.write(b"\r"); time.sleep(0.4)
if not wait(b"nanosipeed:/#", 3):
    wait(b"login:", 35); p.write(b"root\r"); wait(b"Password", 4); p.write(b"mammut\r"); wait(b"nanosipeed:/#", 6)
for cmd in [b"rm -f /mnt/IMAGE.bak",
            b"mv /mnt/IMAGE /mnt/IMAGE.bak",
            b"mv /mnt/IMGNEW /mnt/IMAGE",
            b"sync"]:
    p.write(cmd + b"\r"); wait(b"nanosipeed:/#", 6)
print("Swap erledigt, reboote ...")
p.write(b"reboot\r"); p.flush(); time.sleep(2)
p.close()
