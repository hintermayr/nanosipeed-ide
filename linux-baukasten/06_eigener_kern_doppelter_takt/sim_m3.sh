#!/usr/bin/env bash
# sim_m3.sh – verifiziert die A-Extension des RV32IMA-Kerns (M3) selbstprüfend.
# test_atomic.c vergleicht jedes AMO/lr-sc-Ergebnis mit einer C-Referenz und
# gibt am Ende "PASS n/n" aus. (PicoRV32 kann kein A -> kein Differenzialtest.)
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Test (rv32ima) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima -mabi=ilp32 -Os -ffreestanding -nostdlib \
    -nostartfiles -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -T "$MK/link.ld" start_main.S test_atomic.c -o atom.elf
"$TC/riscv-none-elf-objcopy" -O binary atom.elf atom.bin
python3 -I "$MK/bin2hex.py" atom.bin firmware.hex >/dev/null

echo "== Sim auf eigenem rv32ima_core =="
"$TC/iverilog" -g2012 -o tba.vvp tb_atomic.v rv32ima_core.v
"$TC/vvp" tba.vvp 2>/dev/null | grep -v "Not enough"
