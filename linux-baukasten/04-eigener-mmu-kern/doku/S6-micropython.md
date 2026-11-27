# S6 – MicroPython bauen und aufspielen

Python auf dem eigenen RISC-V – ohne Linux. Ein volles CPython bräuchte ein
Betriebssystem und viele MB; **MicroPython** dagegen läuft bare-metal und passt
bestens in unsere 8 MB. Am Ende hast du einen **Python-REPL über die serielle
Konsole**.

## S6.1 Die Idee

MicroPython ist eine schlanke Python-3-Implementierung für Mikrocontroller. Wir
bauen einen **eigenen Port** für unseren SoC: Ein-/Ausgabe über unseren UART, der
Python-Heap (2 MB) im SDRAM, kein Betriebssystem darunter. Der Interpreter
(~470 KB) läuft direkt aus dem SDRAM.

```
   M-Mode:  MicroPython-Interpreter (im SDRAM)
              │  liest/schreibt Zeichen
   Hardware: unser RISC-V-SoC + UART  ◄──► PC (REPL)
```

## S6.2 Den Port holen und bauen

Der Port liegt im Projekt unter `python/port/` (abgeleitet vom MicroPython-
`minimal`-Port):
```bash
cd python
# MicroPython-Quelle (einmalig):
git clone --depth 1 https://github.com/micropython/micropython
./build-micropython.sh        # kopiert port/ hinein und baut firmware.bin
```
Ergebnis: `micropython/ports/nanosipeed/build/firmware.bin` (~470 KB).

## S6.3 Was der Port enthält

| Datei | Zweck |
|-------|-------|
| `uart_core.c` | REPL-I/O über unseren UART (0x02000008/0C/14) |
| `start.S` | RISC-V-Startup (Stack, BSS nullen, `main`) |
| `link_mp.ld` | läuft komplett im SDRAM ab `0x80000000` |
| `mpconfigport.h` | minimal + Compiler/REPL/GC, **2 MB Heap**, ohne Float (keine FPU) |
| `main.c` | Banner + `pyexec_friendly_repl()` |

💡 **Ohne libc:** Der Port baut mit `riscv-none-elf-gcc -nostdlib` plus
MicroPythons eigenem `string0.c`/`printf.c` – keine C-Bibliothek nötig.

## S6.4 Aufs Board bringen

Wie beim Linux-Kernel: ein **M-Mode-Loader** empfängt `firmware.bin` über UART ins
SDRAM und springt hinein.
```bash
cd ..                            # 04-eigener-mmu-kern/
./build_mp_board.sh              # Loader-Bitstream mp_board.fs
openFPGALoader -b tangnano20k mp_board.fs
# Board druckt "SENDPY", dann:
python3 python/upload_mp.py      # sendet firmware.bin, dann interaktiver REPL
```
Der Transfer der 470 KB dauert nur **~40 s** (viel schneller als der Linux-Kernel).

## S6.5 Der REPL

Nach dem Laden erscheint:
```
   MicroPython ... NanoSipeed RV32IMA with eigener-riscv
   >>> x = [i*i for i in range(6)]
   >>> print(x)
   [0, 1, 4, 9, 16, 25]
```
Python rechnet auf deinem selbst gebauten Prozessor. Listen, Schleifen, ganze
Zahlen beliebiger Größe (`2**100`) – alles da (Fließkomma ist aus, da keine FPU).

## S6.6 Die UART-FIFO-Falle

⚠️ **Real beobachtet:** Bei schneller Eingabe gehen Zeichen verloren – der REPL
*echot* jedes Zeichen (TX ~87 µs), und währenddessen kann ein ankommendes
RX-Zeichen verloren gehen, weil unser UART **kein FIFO** hat. Workaround: langsam
tippen. **Richtige Lösung:** einen kleinen **RX-FIFO** (z. B. 16 Byte) im SoC vor
den CPU-Leseport setzen – dann entkoppelt der Puffer Empfang und Echo. Das ist eine
lohnende kleine Hardware-Erweiterung.

## S6.7 Erweitern: SD-Karte als Dateisystem

MicroPython kann ein Dateisystem einbinden. Mit dem vorhandenen `sd_spi.v`-Core
([E3](E3-grafik-tastatur-sd.md)) ließe sich ein **FAT-Dateisystem** auf der microSD
andocken (MicroPython-VFS) – dann `import` von und `open()`/`write()` auf die Karte.
Ebenso könnte man die Peripherien (PWM/SPI/I2C) als `machine`-Module anbinden.

## S6.8 Zusammenfassung

- **MicroPython** gibt Python bare-metal auf dem eigenen RISC-V – ein eigener Port
  (`python/port/`) mit UART-REPL, 2-MB-Heap im SDRAM, ohne libc.
- Bauen: `build-micropython.sh` → `firmware.bin` (~470 KB).
- Aufs Board: `build_mp_board.sh` + `upload_mp.py` (~40 s Transfer) → **REPL**.
- Python **rechnet korrekt** (Listen, Schleifen, Bignums) auf dem eigenen Kern.
- Für zuverlässige Eingabe fehlt nur ein **RX-FIFO** im UART.
- Erweiterbar: **SD-Karte (FAT)** und **Peripherie-Module**.

---

*Weiter mit [E1 – CAN-Bus & CANopen-Stack](E1-can-canopen.md).*
