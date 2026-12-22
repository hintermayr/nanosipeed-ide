#!/usr/bin/env python3
# sdput.py – schiebt Dateien ueber die serielle Konsole auf die microSD im Board,
# wenn dort der "Seriell -> SD"-Writer-Bitstream laeuft (build_sdwrite.sh / sdwrite.fs).
# So lassen sich IMAGE (Kernel) und BOARD.DTB aktualisieren, OHNE die Karte umzustecken.
#
# Die Firmware ueberschreibt die VORHANDENE Datei an Ort und Stelle (Cluster-Kette),
# daher muss die Zieldatei bereits auf der Karte existieren und darf nicht groesser
# werden als ihre aktuelle Belegung.
#
# Aufruf:
#   ./sdput.py [PORT] [BAUD] SPEC [SPEC ...]
#   SPEC = FATNAME=localpath   (z.B. BOARD.DTB=linux/eigenkern.dtb)
#        | localpath           (FAT-Name = Grossbuchstaben-Basename, 8.3)
#   Default PORT=/dev/ttyUSB1  BAUD=1000000  (Konsole: CON_DIV=27 -> 1 Mbaud @27 MHz)
#
# Beispiele:
#   ./sdput.py BOARD.DTB=linux/eigenkern.dtb
#   ./sdput.py /dev/ttyUSB1 1000000 BOARD.DTB=linux/eigenkern.dtb \
#              IMAGE=linux/linux-6.6.52/arch/riscv/boot/Image
import sys, os, time

SYNC=0x7E; ACK=0x06; NAK=0x15; EOT=0x04

def fatname(n):
    n=n.upper()
    base,_,ext = n.partition('.')
    b=base[:8].ljust(8); e=ext[:3].ljust(3)
    return (b+e).encode('ascii')          # genau 11 Byte, space-gepaddet

def parse_spec(spec):
    if '=' in spec:
        name,path = spec.split('=',1)
    else:
        path=spec; name=os.path.basename(spec)
    return fatname(name), path

def main():
    args=sys.argv[1:]
    port="/dev/ttyUSB1"; baud=1000000
    if args and args[0].startswith("/dev/"): port=args.pop(0)
    if args and args[0].isdigit():           baud=int(args.pop(0))
    if not args:
        print(__doc__); sys.exit(2)
    specs=[parse_spec(a) for a in args]

    try:
        import serial
    except ImportError:
        print("FEHLER: pyserial fehlt -> pip install pyserial"); sys.exit(1)
    ser=serial.Serial(port, baud, timeout=10)
    print(f"[host] Port={port} Baud={baud}")

    # Ready-Byte (0x06) abwarten; Banner-Text wird ignoriert. Kommt es nicht, nach
    # 3 s trotzdem weiter (Board lief evtl. schon vor dem Oeffnen des Ports).
    ser.timeout=0.2; t0=time.time(); ready=False
    while time.time()-t0 < 3.0:
        b=ser.read(1)
        if b and b[0]==ACK: ready=True; break
    print("[host] Board bereit." if ready else "[host] kein Ready-Byte – sende trotzdem.")
    ser.reset_input_buffer()
    ser.timeout=15

    def rd1(what):
        b=ser.read(1)
        if not b: sys.exit(f"FEHLER: Timeout beim Warten auf {what}.")
        return b[0]

    rc=0
    for name11,path in specs:
        try:
            data=open(path,"rb").read()
        except OSError as e:
            print(f"[{path}] FEHLER: {e}"); rc=1; continue
        size=len(data)
        disp=name11.decode('ascii')
        print(f"[{disp!r}] <- {path}  ({size} Byte) ... ", end="", flush=True)

        # Header: 0x7E + Name(11) + Groesse(4 LE)
        ser.write(bytes([SYNC])+name11+size.to_bytes(4,"little")); ser.flush()
        a=rd1("Header-ACK")
        if a==NAK:
            print("ABGELEHNT (nicht gefunden oder zu gross).")
            # evtl. folgenden Fehlertext der Firmware kurz mitnehmen
            time.sleep(0.2); msg=ser.read(ser.in_waiting or 0)
            if msg: print("   Board:", msg.decode('latin1','replace').strip())
            rc=1; continue
        if a!=ACK:
            print(f"unerwartete Antwort 0x{a:02X}."); rc=1; continue

        # Bloecke senden, Stop-and-Wait (pro Block 1 ACK)
        nblk=(size+511)//512
        for bi in range(nblk):
            chunk=data[bi*512:(bi+1)*512]
            if len(chunk)<512: chunk=chunk+bytes(512-len(chunk))
            ser.write(chunk); ser.flush()
            a=rd1(f"Block-ACK {bi+1}/{nblk}")
            if a!=ACK:
                print(f"\n   FEHLER: Block {bi+1} 0x{a:02X}"); rc=1; break
            if (bi+1)%64==0 or bi+1==nblk:
                print(f"\r[{disp!r}] <- {path}  {bi+1}/{nblk} Bloecke", end="", flush=True)
        else:
            e=rd1("EOT")
            if e==EOT: print("  OK.")
            else: print(f"  (kein EOT, 0x{e:02X})"); rc=1
    ser.close()
    sys.exit(rc)

if __name__=="__main__":
    main()
