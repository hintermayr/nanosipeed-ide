#!/usr/bin/env bash
# sim_m9b4.sh – M9b.4-Vorbereitung: bootfähige Runtime. M-Mode-SBI springt nach
# S-Mode unter Sv32-MMU; S-Mode macht alle I/O über SBI und empfängt den
# delegierten Supervisor-Timer. Das ist die Linux-Laufzeitumgebung, komplett aus
# Eigencode. Nutzt die SoC-Testbench aus M8 (CPU+RAM+UART+CLINT). Erwartet
# "PASS 3/3" und den Sentinel '$'.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Runtime (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S test_m9b4.c -o m9b4.elf
"$TC/riscv-none-elf-objcopy" -O binary m9b4.elf m9b4.bin
python3 -I "$MK/bin2hex.py" m9b4.bin firmware.hex >/dev/null

echo "== Sim: CPU + RAM + UART + CLINT =="
"$TC/iverilog" -g2012 -o tb9b4.vvp tb_m8.v rv32ima_mmu_core.v clint.v
"$TC/vvp" tb9b4.vvp 2>/dev/null | grep -v "Not enough"

rm -f firmware.hex m9b4.elf m9b4.bin tb9b4.vvp
