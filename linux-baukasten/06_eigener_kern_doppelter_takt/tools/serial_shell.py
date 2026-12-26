#!/usr/bin/env python3
"""serial_shell.py - die NanoSipeed-Shell ueber die serielle Konsole fernsteuern.

Meldet sich an der laufenden Shell an (Benutzer root, Passwort "mammut") und
schickt dann eine Liste von Befehlen; die Antworten werden mitgelesen und
ausgegeben. Praktisch zum automatisierten Testen (ls /mnt, peek, echo >DATEI ...)
ohne Terminalprogramm.

Nur Python-Standardbibliothek (termios/os) - keine pyserial-Installation noetig.

Hinweis zum langsamen, TLB-losen Kern: der Kernel holt Eingabe-Bytes per
SBI-getchar einzeln ab. Sehr lange Zeilen am Stueck koennen den UART-RX-Puffer
ueberlaufen; --pace sendet jedes Zeichen mit kleiner Pause (so wie ein Mensch
tippt). Fuer normale Befehle ist das nicht noetig.

Beispiele:
    ./serial_shell.py "ls /mnt" "cat /mnt/notiz.txt"
    ./serial_shell.py --pace 0.03 "echo hallo > /mnt/notiz.txt" "sync" "cat /mnt/notiz.txt"
    ./serial_shell.py --no-login "uptime"      # schon angemeldet
"""
import sys, time, os, termios, argparse

def open_raw(dev):
    fd = os.open(dev, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    a = termios.tcgetattr(fd)
    a[0] = 0; a[1] = 0; a[3] = 0
    a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    a[4] = termios.B115200; a[5] = termios.B115200
    a[6] = list(a[6]); a[6][termios.VMIN] = 0; a[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, a)
    return fd

def drain(fd, secs):
    """Alles lesen, was innerhalb von secs Sekunden hereinkommt."""
    end = time.time() + secs; out = b""
    while time.time() < end:
        try:
            d = os.read(fd, 4096)
        except (BlockingIOError, OSError):
            d = b""
        if d:
            out += d
        else:
            time.sleep(0.02)
    return out

def wait_for(fd, marker, timeout):
    """Lesen, bis das Markerwort erscheint oder Timeout. Gibt (gefunden, bytes)."""
    end = time.time() + timeout; buf = b""
    while time.time() < end:
        try:
            d = os.read(fd, 4096)
        except (BlockingIOError, OSError):
            d = b""
        if d:
            buf += d
            if marker in buf:
                return True, buf
        else:
            time.sleep(0.02)
    return False, buf

def send(fd, text, pace):
    data = text.encode()
    if pace > 0:
        for b in data:
            os.write(fd, bytes([b])); time.sleep(pace)
    else:
        os.write(fd, data)

def main():
    ap = argparse.ArgumentParser(description="NanoSipeed-Shell fernsteuern.")
    ap.add_argument("commands", nargs="*", help="Shell-Befehle (je ein Argument)")
    ap.add_argument("--dev", default="/dev/ttyUSB1")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default="mammut")
    ap.add_argument("--no-login", action="store_true", help="Anmeldung ueberspringen")
    ap.add_argument("--pace", type=float, default=0.0,
                    help="Sekunden Pause pro gesendetem Zeichen (fuer sehr lange Zeilen)")
    ap.add_argument("--wait", type=float, default=1.5, help="Lesefenster pro Befehl (s)")
    ap.add_argument("--login-timeout", type=float, default=30.0)
    args = ap.parse_args()

    fd = open_raw(args.dev)
    try:
        if not args.no_login:
            send(fd, "\n", 0)                               # evtl. Login-Prompt wecken
            ok, _ = wait_for(fd, b"login:", args.login_timeout)
            if not ok:
                print("[serial_shell] kein Login-Prompt - evtl. schon angemeldet?", file=sys.stderr)
            send(fd, args.user + "\n", args.pace)
            wait_for(fd, b"Password", 5.0)
            send(fd, args.password + "\n", args.pace)
            r = drain(fd, 2.0)
            sys.stdout.write(r.decode("utf-8", "replace"))
        else:
            drain(fd, 0.4)

        for c in args.commands:
            send(fd, c + "\n", args.pace)
            time.sleep(0.1)
            r = drain(fd, args.wait)
            sys.stdout.write("\n===== CMD: %s =====\n" % c)
            sys.stdout.write(r.decode("utf-8", "replace"))
            sys.stdout.flush()
    finally:
        os.close(fd)

if __name__ == "__main__":
    main()
