#!/usr/bin/env python3
# upload_mp.py – schickt MicroPython (firmware.bin) an den boot_mp-Loader und
# zeigt dann die REPL. Protokoll: Board druckt "SENDPY", Host -> [size u32 LE][bytes].
# Aufruf: ./upload_mp.py [port] [firmware.bin]
import sys, os, time, struct
PORT = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyUSB1"
BIN  = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(__file__),
        "micropython/ports/nanosipeed/build/firmware.bin")
BAUD = 115200
app = open(BIN, "rb").read()
print(f"[host] firmware.bin = {len(app)} B  Port={PORT}")
try:
    import serial
    ser = serial.Serial(PORT, BAUD, timeout=1)
    rd = lambda n=1: ser.read(n); wr = lambda b: (ser.write(b), ser.flush())
except Exception:
    os.system(f"stty -F {PORT} {BAUD} raw -echo -echoe -echok -crtscts min 0 time 10")
    f = os.open(PORT, os.O_RDWR | os.O_NOCTTY)
    def rd(n=1):
        try: return os.read(f, n)
        except Exception: return b""
    def wr(b): os.write(f, b if isinstance(b,bytes) else bytes(b))

print("[host] lausche kurz, sende dann firmware.bin ...")
line=b""; t=time.time()+6
while time.time()<t:
    c=rd(1)
    if not c: continue
    sys.stdout.write(c.decode("latin1")); sys.stdout.flush()
    line=(line+c)[-40:]
    if b"SENDPY" in line: break
wr(struct.pack("<I", len(app)))
CH=4096; sent=0
for i in range(0,len(app),CH):
    wr(app[i:i+CH]); sent+=len(app[i:i+CH])
    print(f"\r[host] {sent}/{len(app)} B", end=""); sys.stdout.flush()
print("\n[host] gesendet. REPL (Strg-C zum Beenden):")
print("-"*50)
# interaktiv: Tastatur -> Board, Board -> Bildschirm
import termios, tty, select
old = termios.tcgetattr(sys.stdin) if sys.stdin.isatty() else None
try:
    if old: tty.setcbreak(sys.stdin.fileno())
    while True:
        r,_,_ = select.select([sys.stdin, (ser.fileno() if 'ser' in dir() else f)], [], [], 0.05)
        if sys.stdin in r:
            ch = os.read(sys.stdin.fileno(), 1); wr(ch)
        src = (ser.fileno() if 'ser' in dir() else f)
        if src in r:
            o = rd(256)
            if o: sys.stdout.write(o.decode("latin1")); sys.stdout.flush()
except KeyboardInterrupt:
    pass
finally:
    if old: termios.tcsetattr(sys.stdin, termios.TCSADRAIN, old)
