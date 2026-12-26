#!/usr/bin/env python3
"""run_mp_npu_board.py – MicroPython+NPU auf dem Board automatisch testen.

Flasht den MicroPython-SoC (mp_board.fs, mit NPU @0x0200E) FLUECHTIG ins SRAM
(openFPGALoader OHNE -f -> SPI-Flash unberuehrt, Power-Cycle stellt alles wieder
her), laedt MicroPython (firmware.bin) ueber den boot_mp-Loader ins SDRAM und
fuehrt dann im Python-REPL eine kleine NPU-Testfolge aus:

    import npu
    npu.selftest()                              -> True
    npu.acc([1,2,3,4],[1,1,1,1])                -> 10
    npu.dot([10,10,10,10],[1,1,1,1],2)          -> 10   (40 >> 2)
    npu.cell([1,2,3,4],[1,1,1,1],0x40000000,0)  -> 5    (10 * 0.5, gemmlowp)

Nutzung:
    python3 run_mp_npu_board.py                 # flash + upload + REPL-Test
    python3 run_mp_npu_board.py --no-flash      # SoC schon geflasht
    python3 run_mp_npu_board.py --port /dev/ttyUSB1
"""
import argparse, os, struct, subprocess, sys, time

HERE   = os.path.dirname(os.path.abspath(__file__))
FS     = os.path.join(HERE, "mp_board.fs")
FWBIN  = os.path.join(HERE, "..", "04-eigener-mmu-kern", "python",
                      "micropython", "ports", "nanosipeed", "build", "firmware.bin")
LOADER = os.path.expanduser("~/oss-cad-suite/bin/openFPGALoader")

# (Python-Zeile, erwartetes Teilstueck in der Antwort) – None = nur ausfuehren
REPL_STEPS = [
    ("import npu", None),
    ("npu.selftest()", "True"),
    ("npu.acc([1,2,3,4],[1,1,1,1])", "10"),
    ("npu.dot([10,10,10,10],[1,1,1,1],2)", "10"),
    ("npu.cell([1,2,3,4],[1,1,1,1],0x40000000,0)", "5"),
    ("npu.cell([1,2,3,4],[1,1,1,1],0x40000000,0,0,7)", "12"),
]


def flash(fs):
    if not os.path.isfile(fs):
        sys.exit(f"Bitstream fehlt: {fs}  (zuerst ./build_mp_board.sh)")
    print("[flash] SRAM (fluechtig):", fs)
    if subprocess.run([LOADER, "-b", "tangnano20k", fs]).returncode != 0:
        sys.exit("[flash] openFPGALoader fehlgeschlagen")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="/dev/ttyUSB1")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--no-flash", action="store_true")
    args = ap.parse_args()

    if not os.path.isfile(FWBIN):
        sys.exit(f"firmware.bin fehlt: {FWBIN}  (zuerst ../04-.../python/build-micropython.sh)")
    app = open(FWBIN, "rb").read()

    if not args.no_flash:
        flash(FS); time.sleep(1.0)

    import serial
    ser = serial.Serial(args.port, args.baud, timeout=0.3)

    def drain(sec, echo=True):
        end = time.time() + sec; buf = b""
        while time.time() < end:
            d = ser.read(256)
            if d:
                buf += d; end = time.time() + 0.4
                if echo: sys.stdout.write(d.decode("latin1", "replace")); sys.stdout.flush()
        return buf.decode("latin1", "replace")

    # 1) auf SENDPY warten (Loader)
    print("[host] warte auf SENDPY ...")
    line = b""; t = time.time() + 8
    got = False
    while time.time() < t:
        c = ser.read(1)
        if not c: continue
        line = (line + c)[-40:]
        if b"SENDPY" in line: got = True; break
    print("[host] SENDPY erkannt." if got else "[host] kein SENDPY – sende trotzdem.")

    # 2) firmware.bin schicken
    ser.write(struct.pack("<I", len(app))); ser.flush()
    for i in range(0, len(app), 4096):
        ser.write(app[i:i+4096]); ser.flush()
    print(f"[host] {len(app)} B gesendet, warte auf MicroPython-Banner ...")
    drain(3.0)                       # Banner + erster Prompt

    # 3) REPL-Testfolge
    results = []
    for code, expect in REPL_STEPS:
        ser.reset_input_buffer()
        ser.write((code + "\r\n").encode()); ser.flush()
        out = drain(2.0)
        ok = (expect is None) or (expect in out)
        results.append((code, expect, ok))

    ser.close()
    print("\n" + "=" * 56)
    allok = True
    for code, expect, ok in results:
        if expect is None:
            print(f"  {code}")
        else:
            print(f"  {'OK  ' if ok else 'FAIL'} {code}  -> erwartet {expect}")
            allok = allok and ok
    print("=" * 56)
    print("ERGEBNIS: MicroPython spricht mit der NPU auf echter HW."
          if allok else "ERGEBNIS: mindestens ein Schritt FEHLGESCHLAGEN (siehe oben).")
    sys.exit(0 if allok else 2)


if __name__ == "__main__":
    main()
