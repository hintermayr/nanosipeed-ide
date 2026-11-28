#!/usr/bin/env python3
# upload-linux.py – schickt Kernel-Image + DTB ueber die serielle Konsole an die
# Boot-Firmware (boot_linux.c) und zeigt danach den Linux-Boot-Log.
# Protokoll: Board druckt "SENDKERNEL", dann Host -> [ksize u32 LE][dsize u32 LE]
# [kernel bytes][dtb bytes]. Danach laeuft Linux und redet ueber dieselbe UART.
#
# Aufruf:  ./upload-linux.py [port] [Image] [DTB]
# Default: /dev/ttyUSB1  linux-6.6.52/arch/riscv/boot/Image  ../eigenkern.dtb
import sys, os, time, struct

PORT = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyUSB1"
IMG  = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__), "linux-6.6.52/arch/riscv/boot/Image")
DTB  = sys.argv[3] if len(sys.argv) > 3 else os.path.join(os.path.dirname(__file__), "eigenkern.dtb")
BAUD = 115200

kernel = open(IMG, "rb").read()
dtb    = open(DTB, "rb").read()
print(f"[host] Image={len(kernel)} B  DTB={len(dtb)} B  Port={PORT}")

try:
    import serial
    ser = serial.Serial(PORT, BAUD, timeout=1)
    def rd(n=1): return ser.read(n)
    def wr(b):   ser.write(b); ser.flush()
except Exception:
    # Fallback ohne pyserial: stty + rohe Datei-I/O
    os.system(f"stty -F {PORT} {BAUD} raw -echo -echoe -echok -crtscts min 0 time 10")
    f = os.open(PORT, os.O_RDWR | os.O_NOCTTY)
    def rd(n=1):
        try: return os.read(f, n)
        except Exception: return b""
    def wr(b):
        os.write(f, b)

# Auf "SENDKERNEL" warten – aber nach kurzer Zeit TROTZDEM senden. Das Board
# schickt SENDKERNEL nur EINMAL beim Boot; haben wir den Port zu spaet geoeffnet,
# wartet es bereits auf die Kernel-Bytes. Also: 6 s lauschen; bei SENDKERNEL sofort
# weiter, sonst einfach senden (das Board liest die Groessen dann direkt).
print("[host] lausche kurz (6 s), sende dann auf jeden Fall ...")
line = b""
deadline = time.time() + 30   # DIAGNOSE: laenger lauschen, damit wir waehrend des Fensters flashen und SENDKERNEL sauber abfangen koennen
seen = False
while time.time() < deadline:
    c = rd(1)
    if not c: continue
    sys.stdout.write(c.decode("latin1")); sys.stdout.flush()
    line = (line + c)[-80:]
    if b"SENDKERNEL" in line:
        seen = True
        break
print(f"\n[host] {'SENDKERNEL gesehen' if seen else 'kein SENDKERNEL – sende trotzdem (Board wartet vermutlich schon)'}.")

# Header + Daten senden
print("\n[host] sende Groessen + Image + DTB ...")
wr(struct.pack("<II", len(kernel), len(dtb)))
CHUNK = 4096
def send_blob(blob, name):
    sent = 0
    for i in range(0, len(blob), CHUNK):
        wr(blob[i:i+CHUNK]); sent += len(blob[i:i+CHUNK])
        print(f"\r[host] {name}: {sent}/{len(blob)} B", end=""); sys.stdout.flush()
    print()
send_blob(kernel, "Kernel")
send_blob(dtb, "DTB")

# Boot-Log anzeigen
print("[host] fertig. Linux-Boot-Log:")
print("-" * 50)
try:
    while True:
        c = rd(1)
        if c:
            sys.stdout.write(c.decode("latin1")); sys.stdout.flush()
except KeyboardInterrupt:
    print("\n[host] Ende.")
