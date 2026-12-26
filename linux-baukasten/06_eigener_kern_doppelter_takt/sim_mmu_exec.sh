#!/usr/bin/env bash
# sim_mmu_exec.sh – prueft die Sv32-MMU fuer GENAU die Pfade, die Linux nutzt und
# die der M5-Test (sim_m5.sh) nicht abdeckt:
#   (1) Instruction-Fetch durch den 2-Ebenen-4-KB-Walk an einer High-VA (0xC0000000),
#   (2) A/D-Bit-Rueckschreiben (PTEs ohne A/D angelegt -> Hardware setzt sie).
# Board-unabhaengig (iverilog). Erwartet "PASS 00000006/00000006".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S test_mmu_exec.c -o mmuexec.elf
"$TC/riscv-none-elf-objcopy" -O binary mmuexec.elf mmuexec.bin
python3 -I "$MK/bin2hex.py" mmuexec.bin firmware.hex >/dev/null

"$TC/iverilog" -g2012 -o tbmx.vvp tb_mmu.v rv32ima_mmu_core.v
"$TC/vvp" tbmx.vvp 2>/dev/null | grep -iE "PASS|FAIL|fetch="
