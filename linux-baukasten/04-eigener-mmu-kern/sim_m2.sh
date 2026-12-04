#!/usr/bin/env bash
# sim_m2.sh – verifiziert den RV32IM-Kern (M2) differenziell gegen PicoRV32.
# Baut test_muldiv.c (-march=rv32im, erzwingt jede M-Instruktion), laesst es auf
# beiden Kernen laufen und vergleicht die UART-Ausgabe (muss identisch sein).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
PICO="../../src/cores/picorv32.v"
MK="../01-minikernel"

echo "== Testfirmware (rv32im) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -Os -ffreestanding -nostdlib \
    -nostartfiles -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -T "$MK/link.ld" start_main.S test_muldiv.c -o md.elf
"$TC/riscv-none-elf-objcopy" -O binary md.elf md.bin
python3 -I "$MK/bin2hex.py" md.bin firmware.hex >/dev/null

echo "== PicoRV32 (Referenz, ENABLE_MUL/DIV) =="
"$TC/iverilog" -g2012 -o tb_pico.vvp tb_md.v "$PICO"
"$TC/vvp" tb_pico.vvp 2>/dev/null | grep -v "Not enough" > ref.txt

echo "== eigener rv32im_core =="
"$TC/iverilog" -g2012 -DCORE_MINE -o tb_mine.vvp tb_md.v rv32im_core.v
"$TC/vvp" tb_mine.vvp 2>/dev/null | grep -v "Not enough" > mine.txt

if diff -q ref.txt mine.txt >/dev/null; then
    echo "IDENTISCH  ->  M2 bestanden ($(wc -l < mine.txt) Zeilen)"
else
    echo "UNTERSCHIED:"; diff ref.txt mine.txt; exit 1
fi
