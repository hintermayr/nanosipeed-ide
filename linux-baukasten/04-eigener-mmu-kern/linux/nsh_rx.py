#!/usr/bin/env python3
# nsh_rx.py - Datei ueber die Konsolen-UART an das NanoSipeed-Board schicken.
#
# Gegenstelle zum nsh-Builtin 'rx' (siehe linux/nsh.c). Ermoeglicht ein neues
# Kernel-IMAGE (oder beliebige Datei) ohne Karten-Umstecken aufs Board zu
# deployen: Bytes laufen ueber die schon vorhandene Konsolenleitung (ttyUSB1).
#
# Ablauf: ggf. einloggen -> 'rx <ziel>' ausloesen -> auf NSH-RX-READY warten ->
# Header [groesse:4][crc32:4] + Bloecke [len:2][payload][crc32:4] senden, je Block
# auf ACK 0x06 warten (0x15 = NAK -> Block neu). CRC32 = zlib (passt zu crc_upd).
#
# Aufruf:
#   python3 -I nsh_rx.py <port> <lokale_datei> [zielpfad] [--reboot]
#   z.B.  python3 -I nsh_rx.py /dev/ttyUSB1 linux-6.6.52/arch/riscv/boot/Image /mnt/IMAGE --reboot
#
# Login-Daten: root / mammut (anpassbar per --user/--pass).
import sys, time, zlib, struct, argparse
import serial

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port")
    ap.add_argument("file")
    ap.add_argument("dest", nargs="?", default="/mnt/IMAGE")
    ap.add_argument("--chunk", type=int, default=4096)
    ap.add_argument("--user", default="root")
    ap.add_argument("--pw", default="mammut")
    ap.add_argument("--reboot", action="store_true")
    ap.add_argument("--baud", type=int, default=1000000)  # Konsole laeuft mit 1 Mbaud (CON_DIV=27)
    a = ap.parse_args()

    data = open(a.file, "rb").read()
    size = len(data)
    fcrc = zlib.crc32(data) & 0xFFFFFFFF
    p = serial.Serial(a.port, a.baud, timeout=0.3)

    def read_for(tok, secs):
        buf = b""; end = time.time() + secs
        while time.time() < end:
            d = p.read(4096)
            if d: buf += d
            if tok in buf: return buf
        return None

    # --- an die Shell kommen (Login nur falls noetig) ---
    p.write(b"\r"); time.sleep(0.5)
    buf = p.read(4096)
    if b"login:" in buf or not read_for(b"nanosipeed:/#", 2):
        # Boot/Login abwarten
        if b"login:" not in buf:
            read_for(b"login:", 40)
        p.write(a.user.encode() + b"\r"); read_for(b"Password", 5)
        p.write(a.pw.encode() + b"\r")
        got = read_for(b"nanosipeed:/#", 12)       # frischer Boot kann traege sein
        if not got:
            p.write(b"\r"); got = read_for(b"nanosipeed:/#", 6)   # Prompt-Redraw anstossen
        if not got:
            print("FEHLER: kein Shell-Prompt nach Login "
                  "(Port frei? Seriell-Monitor getrennt? Board fertig gebootet?)")
            sys.exit(2)

    # --- rx ausloesen und auf READY warten ---
    p.write(b"rx " + a.dest.encode() + b"\r")
    if not read_for(b"NSH-RX-READY", 10):
        print("FEHLER: keine NSH-RX-READY-Marke vom Board"); sys.exit(2)
    time.sleep(0.2); p.reset_input_buffer()

    # --- Header + Bloecke senden ---
    p.timeout = 0.2

    def wait_ack(timeout=120.0):
        # grosszuegig: das Board kann bei vollen Dirty-Pages (8 MB RAM) einen
        # synchronen SD-Writeback (langsames SPI) einschieben und solange nicht acken.
        # read(1) kehrt SOFORT beim ACK-Byte zurueck (read(64) wuerde je Aufruf die
        # volle Porttimeout abwarten -> ~0,2 s Latenz pro Block).
        end = time.time() + timeout
        while time.time() < end:
            b = p.read(1)
            if not b: continue
            if b[0] == 0x06: return True
            if b[0] == 0x15: return False
        return None  # Timeout

    def send_framed(payload, label, max_tries=60):
        for _ in range(max_tries):
            p.write(payload); p.flush()
            ack = wait_ack()
            if ack is True: return
            if ack is None:
                print("\nFEHLER: kein ACK (%s)" % label); sys.exit(3)
            time.sleep(0.02)   # NAK -> Board hat FIFO geleert, kurz warten, neu senden
        print("\nFEHLER: zu viele NAK (%s)" % label); sys.exit(3)

    # Header [size:4][fcrc:4][hcrc:4]
    hbase = struct.pack("<II", size, fcrc)
    header = hbase + struct.pack("<I", zlib.crc32(hbase) & 0xFFFFFFFF)
    send_framed(header, "Header")

    t0 = time.time(); sent = 0; off = 0
    while off < size:
        chunk = data[off:off + a.chunk]
        frame = struct.pack("<H", len(chunk)) + chunk + struct.pack("<I", zlib.crc32(chunk) & 0xFFFFFFFF)
        send_framed(frame, "Offset %d" % off)
        off += len(chunk); sent += 1
        if sent % 50 == 0 or off == size:
            pct = 100.0 * off / size; rate = off / max(time.time() - t0, 1e-3) / 1024.0
            print("\r  %d/%d Bytes (%.1f%%, %.1f KiB/s)" % (off, size, pct, rate), end="", flush=True)
    print()

    # --- Abschlussmeldung des Boards lesen ---
    # Nach dem letzten Block flusht das Board die restlichen Dirty-Pages (sync)
    # auf die langsame SPI-SD, bevor es NSH-RX-OK meldet -> grosszuegig warten.
    p.timeout = 0.3
    res = read_for(b"NSH-RX-OK", 90) or read_for(b"NSH-RX-FAIL", 2)
    tail = p.read(4096)
    text = ((res or b"") + tail).decode("utf-8", "replace")
    line = ""
    for ln in text.splitlines():
        if "NSH-RX-OK" in ln or "NSH-RX-FAIL" in ln: line = ln.strip()
    print("Board:", line or "(keine Abschlussmeldung)")
    ok = "NSH-RX-OK" in text
    if ok:
        print("OK  host-crc=0x%08x  bytes=%d" % (fcrc, size))
        if a.reboot:
            print("-> reboot")
            p.write(b"reboot\r"); p.flush(); time.sleep(1)
    else:
        print("FEHLGESCHLAGEN - IMAGE NICHT uebernehmen!")
    p.close()
    sys.exit(0 if ok else 4)

if __name__ == "__main__":
    main()
