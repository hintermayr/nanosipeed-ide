#!/usr/bin/env bash
# sim_m8.sh – verifiziert die Mini-SBI (M8): M-Mode-Runtime stellt die SBI-
# Schnittstelle bereit (Konsole + Timer), wechselt nach S-Mode und reicht den
# Maschinen-Timer als Supervisor-Timer-IRQ weiter. Endet mit Sentinel '$'.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Mini-SBI (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S test_m8.c -o m8.elf
"$TC/riscv-none-elf-objcopy" -O binary m8.elf m8.bin
python3 -I "$MK/bin2hex.py" m8.bin firmware.hex >/dev/null

echo "== Sim: CPU + RAM + UART + CLINT =="
"$TC/iverilog" -g2012 -o tb8.vvp tb_m8.v rv32ima_mmu_core.v clint.v
"$TC/vvp" tb8.vvp 2>/dev/null | grep -v "Not enough"
