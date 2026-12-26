#!/usr/bin/env bash
# sim_m5.sh – verifiziert die Sv32-MMU (M5) selbstprüfend.
# test_mmu.c baut Seitentabellen, schaltet satp ein, wechselt nach S-Mode und
# prüft Übersetzung, Store-Page-Fault (RO) und Load-Page-Fault (ungemappt).
# Erwartet "PASS 00000008/00000008" (inkl. TLB-Treffer + sfence-Flush).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Test (rv32ima_zicsr, 512K) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S test_mmu.c -o mmu.elf
"$TC/riscv-none-elf-objcopy" -O binary mmu.elf mmu.bin
python3 -I "$MK/bin2hex.py" mmu.bin firmware.hex >/dev/null

echo "== Sim auf eigenem rv32ima_mmu_core =="
"$TC/iverilog" -g2012 -o tbm.vvp tb_mmu.v rv32ima_mmu_core.v
"$TC/vvp" tbm.vvp 2>/dev/null | grep -v "Not enough"
