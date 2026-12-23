#!/usr/bin/env python3
"""run_npu_board_selftest.py - On-Board-Bring-up fuer die NPU (Tang Nano 20K).

Laedt den NPU-Monitor-Bitstream (soc_npu_board.fs) FLUECHTIG ins SRAM des FPGA
(openFPGALoader OHNE -f, also kein Schreiben in den SPI-Flash -> ein Power-Cycle
stellt das permanente Image wieder her), oeffnet die Konsolen-UART und faehrt den
HW-Selbsttest des npu_mon.c-Monitors:

    npu?  -> Live-Registerabzug der NPU
    npu!  -> A=[1,2,3,4]-W=[1,1,1,1] -> acc=10, RESULT=10  (Beweis des MMIO-Pfads)

Exit 0 nur, wenn die Firmware "OK" meldet (acc==10 && RESULT==10) - der Beweis,
dass der INT8-MMIO-Datenpfad auf echtem Silizium rechnet.

Nutzung:
    python3 run_npu_board_selftest.py                 # flash SRAM + Selbsttest
    python3 run_npu_board_selftest.py --no-flash      # nur UART-Test (schon geflasht)
    python3 run_npu_board_selftest.py --port /dev/ttyUSB1 --baud 115200

Es wird NIE der SPI-Flash beschrieben (kein -f). Das permanente Image bleibt unberuehrt.
"""
import argparse, os, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
FS   = os.path.join(HERE, "soc_npu_board.fs")
LOADER = os.path.expanduser("~/oss-cad-suite/bin/openFPGALoader")


def flash_sram(fs):
    if not os.path.isfile(fs):
        sys.exit(f"Bitstream nicht gefunden: {fs}  (zuerst ./build_npu_mon.sh)")
    # OHNE -f  => nur SRAM, fluechtig, kein SPI-Flash-Schreiben.
    cmd = [LOADER, "-b", "tangnano20k", fs]
    print("[flash] SRAM (fluechtig):", " ".join(cmd))
    r = subprocess.run(cmd)
    if r.returncode != 0:
        sys.exit(f"[flash] openFPGALoader exit {r.returncode}")
    print("[flash] OK - Bitstream im SRAM. (Power-Cycle stellt permanentes Image wieder her.)")


def drive_uart(port, baud, timeout):
    import serial
    print(f"[uart] oeffne {port} @ {baud} 8N1")
    ser = serial.Serial(port, baud, timeout=0.3)
    time.sleep(0.3)
    ser.reset_input_buffer()

    def send(line):
        ser.write((line + "\n").encode())
        ser.flush()

    def drain(seconds):
        end = time.time() + seconds
        buf = b""
        while time.time() < end:
            data = ser.read(256)
            if data:
                buf += data
                end = time.time() + 0.4   # verlaengere, solange Bytes kommen
        return buf.decode("latin1", "replace")

    send("")              # Prompt wecken
    drain(0.5)
    send("npu?")
    regs = drain(1.0)
    send("npu!")
    test = drain(1.5)
    ser.close()

    out = regs + test
    print("---- Board-Ausgabe ----")
    print(out.strip())
    print("-----------------------")
    ok = ("OK" in test) and ("FEHLER" not in test) and ("=10)" in test)
    return ok, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", default="/dev/ttyUSB1")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--no-flash", action="store_true")
    ap.add_argument("--fs", default=FS)
    args = ap.parse_args()

    if not args.no_flash:
        flash_sram(args.fs)
        time.sleep(0.8)   # Core-Reset/Boot abwarten

    try:
        ok, _ = drive_uart(args.port, args.baud, 2.0)
    except Exception as e:
        # Fallback: andere FT2232-Schnittstelle probieren
        alt = "/dev/ttyUSB0" if args.port != "/dev/ttyUSB0" else "/dev/ttyUSB1"
        print(f"[uart] {args.port} fehlgeschlagen ({e}); versuche {alt}")
        ok, _ = drive_uart(alt, args.baud, 2.0)

    print("\nERGEBNIS:", "NPU-Selbsttest OK (acc=10, RESULT=10) auf echtem Silizium."
          if ok else "NPU-Selbsttest NICHT bestaetigt (siehe Ausgabe oben).")
    sys.exit(0 if ok else 2)


if __name__ == "__main__":
    main()
