#!/usr/bin/env python3
# test_mp.py – nicht-interaktiver Test: firmware.bin laden, ein paar Python-Zeilen
# an den REPL schicken, Ausgabe mitschneiden.
import sys, os, time, struct, serial
PORT="/dev/ttyUSB1"; BAUD=115200
BIN=os.path.join(os.path.dirname(__file__),"micropython/ports/nanosipeed/build/firmware.bin")
app=open(BIN,"rb").read()
ser=serial.Serial(PORT,BAUD,timeout=0.3)
# auf SENDPY warten (max 8s), dann senden
line=b""; t=time.time()+8
while time.time()<t:
    c=ser.read(1)
    if not c: continue
    sys.stdout.write(c.decode("latin1")); sys.stdout.flush()
    line=(line+c)[-40:]
    if b"SENDPY" in line: break
ser.write(struct.pack("<I",len(app))); ser.flush()
for i in range(0,len(app),4096):
    ser.write(app[i:i+4096]); ser.flush()
print(f"\n[host] {len(app)} B gesendet, warte auf Banner/REPL ...")
time.sleep(3)   # bss nullen + Banner
# Testbefehle schicken
for cmd in [b"print('HALLO vom eigenen RISC-V', 6*7)\r\n",
            b"print(2**32)\r\n",
            b"import sys; print(sys.implementation.name)\r\n"]:
    ser.write(cmd); ser.flush(); time.sleep(1.5)
# alles lesen was kam
time.sleep(1)
buf=ser.read(4000)
sys.stdout.write(buf.decode("latin1","replace"))
print("\n[host] --- Ende ---")
