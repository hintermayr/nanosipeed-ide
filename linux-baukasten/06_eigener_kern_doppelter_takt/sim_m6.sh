#!/usr/bin/env bash
# sim_m6.sh – verifiziert CLINT + PLIC (M6) selbstprüfend.
# test_m6.c prüft Maschinen-Timer-, Software- und externen (PLIC) Interrupt.
# Erwartet "PASS 3/3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Test (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S test_m6.c -o m6.elf
"$TC/riscv-none-elf-objcopy" -O binary m6.elf m6.bin
python3 -I "$MK/bin2hex.py" m6.bin firmware.hex >/dev/null

echo "== Sim: CPU + CLINT + PLIC =="
"$TC/iverilog" -g2012 -o tb6.vvp tb_m6.v rv32ima_mmu_core.v clint.v plic.v
"$TC/vvp" tb6.vvp 2>/dev/null | grep -v "Not enough"
