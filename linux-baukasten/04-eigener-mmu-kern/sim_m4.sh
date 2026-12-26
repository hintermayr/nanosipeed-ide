#!/usr/bin/env bash
# sim_m4.sh – verifiziert CSR/Trap/Privilegien (M4) selbstprüfend.
# test_priv.c prüft CSR-Semantik, ECALL/EBREAK/illegal (mcause/mepc/mtval),
# mret, M->U, Delegation U->S und S->M; erwartet "PASS 13/13".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Test (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -Os -ffreestanding -nostdlib \
    -nostartfiles -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -T "$MK/link.ld" start_main.S test_priv.c -o priv.elf
"$TC/riscv-none-elf-objcopy" -O binary priv.elf priv.bin
python3 -I "$MK/bin2hex.py" priv.bin firmware.hex >/dev/null

echo "== Sim auf eigenem rv32ima_priv_core =="
"$TC/iverilog" -g2012 -o tbp.vvp tb_priv.v rv32ima_priv_core.v
"$TC/vvp" tbp.vvp 2>/dev/null | grep -v "Not enough"
