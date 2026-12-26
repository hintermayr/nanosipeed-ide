#!/usr/bin/env python3
"""serial_cap.py - rohes Mitschneiden der Board-Konsole (UART, ttyUSB1).

Liest NUR (sendet nichts) von der seriellen Konsole des eigenen RISC-V-SoC und
schreibt alles nach stdout und optional in eine Logdatei. Damit faengt man den
kompletten Linux-Boot (SBI -> Kernel -> /init) mit, ohne ihn zu stoeren.

Nur Python-Standardbibliothek (termios/os) - keine pyserial-Installation noetig.

Beispiele:
    ./serial_cap.py 210 boot.log      # 210 s mitschneiden, nach boot.log
    ./serial_cap.py 60                # 60 s nur nach stdout
    ./serial_cap.py --dev /dev/ttyUSB1 120
"""
import sys, time, os, termios, argparse

def open_raw(dev):
    fd = os.open(dev, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(fd)
    a[0] = 0; a[1] = 0; a[3] = 0                       # iflag/oflag/lflag roh
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = termios.B115200; a[5] = termios.B115200
    a[6] = list(a[6]); a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, a)
    return fd

def main():
    ap = argparse.ArgumentParser(description="Board-Konsole (ttyUSB1) mitschneiden.")
    ap.add_argument("seconds", type=float, help="Aufnahmedauer in Sekunden")
    ap.add_argument("logfile", nargs="?", help="optionale Logdatei")
    ap.add_argument("--dev", default="/dev/ttyUSB1", help="serielles Geraet (Standard ttyUSB1)")
    args = ap.parse_args()

    fd = open_raw(args.dev)
    out = open(args.logfile, "wb") if args.logfile else None
    end = time.time() + args.seconds
    try:
        while time.time() < end:
            try:
                d = os.read(fd, 4096)
            except (BlockingIOError, OSError):
                d = b""
            if d:
                sys.stdout.buffer.write(d); sys.stdout.buffer.flush()
                if out:
                    out.write(d); out.flush()
            else:
                time.sleep(0.02)
    finally:
        os.close(fd)
        if out:
            out.close()

if __name__ == "__main__":
    main()
