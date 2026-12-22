#!/usr/bin/env bash
# sim_sbi_linux.sh – verifiziert die Linux-taugliche SBI-Runtime (test_sbi_linux.c):
# S-Mode-Testkern unter Sv32-MMU ruft SBI Base/probe, HSM, RFENCE, TIME(absolut),
# Konsole, MMU -> "PASS 9/9" + Sentinel. Nutzt die SoC-TB aus M8.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== SBI-Runtime bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_mmu.ld start_main.S test_sbi_linux.c -o sbil.elf
"$TC/riscv-none-elf-objcopy" -O binary sbil.elf sbil.bin
python3 -I "$MK/bin2hex.py" sbil.bin firmware.hex >/dev/null

echo "== Sim: CPU + RAM + UART + CLINT =="
"$TC/iverilog" -g2012 -o tbsbil.vvp tb_m8.v rv32ima_mmu_core.v clint.v
"$TC/vvp" tbsbil.vvp 2>/dev/null | grep -v "Not enough"

rm -f firmware.hex sbil.elf sbil.bin tbsbil.vvp
