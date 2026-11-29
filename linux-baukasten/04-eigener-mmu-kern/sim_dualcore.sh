#!/usr/bin/env bash
# sim_dualcore.sh – Variante 2: Dual-Core-SMP-System selbstpruefend simulieren.
# Baut test_smp.c (beide Harts, start_smp.S) und faehrt es auf soc_dualcore_top
# (2 Kerne + Arbiter mit AMO-Lock + Multi-Hart-CLINT). Erwartet "PASS 0x4/0x4".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== SMP-Firmware (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_smp.S test_smp.c -o smp.elf
"$TC/riscv-none-elf-objcopy" -O binary smp.elf smp.bin
python3 -I "$MK/bin2hex.py" smp.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < smp.bin) Bytes"

echo "== Sim: 2x rv32ima_mmu_core + Arbiter + Multi-Hart-CLINT + UART =="
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbdc.vvp \
    tb_dualcore.v soc_dualcore_top.v rv32ima_mmu_core.v clint_mc.v \
    ../../src/cores/uart_tx.v
"$TC/vvp" tbdc.vvp 2>/dev/null | grep -vE "Not enough"

rm -f smp.elf smp.bin firmware.hex tbdc.vvp
