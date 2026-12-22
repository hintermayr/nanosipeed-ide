# Werkzeuge zum Nachstellen des Board-Betriebs

Kleine Python-Helfer (nur Standardbibliothek, **kein** pyserial noetig), mit denen
sich der komplette Ablauf "eigenes Linux auf dem Tang Nano 20K" reproduzieren und
automatisiert testen laesst.

| Datei             | Zweck                                                              |
|-------------------|--------------------------------------------------------------------|
| `serial_cap.py`   | Board-Konsole (ttyUSB1 @115200) roh mitschneiden (nur lesen)       |
| `serial_shell.py` | an der NanoSipeed-Shell anmelden und Befehle fernsteuern           |

Ergaenzend im Repo (nicht hier): `../linux/upload-linux.py` (Kernel per UART laden,
pyserial) und `../python/upload_mp.py` / `test_mp.py` (MicroPython).

## Serielle Schnittstellen

Der Onboard-Debugger (BL616) stellt zwei Geraete bereit:

- `/dev/ttyUSB0` = JTAG (fuer `openFPGALoader`)
- `/dev/ttyUSB1` = UART-Konsole @115200 (Linux hvc0 ueber SBI)

> **FT2232-Regel:** Nach einem JTAG-Flash (`openFPGALoader`) verstummt die
> UART-Seite oft, bis man USB-C einmal ab- und wieder ansteckt (Power-Cycle).
> Darum: Bitstream per `-f` in den SPI-Flash brennen, dann USB-C neu stecken -
> das Board laedt den Bitstream selbst aus dem Flash, und die UART lebt wieder.

## Kompletter Ablauf (von Null zur Shell)

```bash
# 1) Bitstream in den SPI-Flash (ttyUSB1 muss geschlossen sein!)
cd ..
openFPGALoader -b tangnano20k -f sd_linux.fs      # aus build_sd_linux.sh

# 2) Kernel + Device-Tree bauen
cd linux
./build-kernel.sh                                  # -> linux-6.6.52/arch/riscv/boot/Image
                                                   #    + eigenkern.dtb

# 3) Beide Dateien unter den FAT32-Namen auf die microSD
#    (Kartenleser am PC; Dateinamen GENAU 'IMAGE' und 'BOARD.DTB')
cp linux-6.6.52/arch/riscv/boot/Image  /run/media/$USER/<SD>/IMAGE
cp eigenkern.dtb                       /run/media/$USER/<SD>/BOARD.DTB
sync && udisksctl unmount -b /dev/sda1

# 4) Karte ins Board, USB-C-Power-Cycle. Boot mitschneiden:
cd ../tools
./serial_cap.py 210 boot.log

# 5) Wenn die Shell laeuft: fernsteuern / testen
./serial_shell.py "ls /mnt" "cat /proc/cpuinfo"
```

## Beispiele `serial_shell.py`

```bash
# Persistenz zeigen: Datei schreiben, sichern, zuruecklesen
./serial_shell.py "echo hallo-welt > /mnt/notiz.txt" "sync" "cat /mnt/notiz.txt"

# Karte neu einhaengen / aushaengen
./serial_shell.py "mount" "ls /mnt" "umount"

# sehr lange Zeile zeichenweise senden (schont den UART-RX-Puffer)
./serial_shell.py --pace 0.03 "cat /proc/cpuinfo"

# schon angemeldet -> Login ueberspringen
./serial_shell.py --no-login "uptime" "free"
```

Anmeldung: Benutzer `root`, Passwort `mammut` (Standardwerte, per `--user` /
`--password` aenderbar).
