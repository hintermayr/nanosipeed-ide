#!/usr/bin/env bash
# sim_ps2.sh – PS/2-Schnittstelle selbstpruefend simulieren. Erwartet "PASS 3/3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_main.S test_ps2.c -o ps2.elf
"$TC/riscv-none-elf-objcopy" -O binary ps2.elf ps2.bin
python3 -I "$MK/bin2hex.py" ps2.bin firmware.hex >/dev/null
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbps2.vvp tb_ps2.v soc_ps2_top.v rv32ima_mmu_core.v \
    ps2_kbd_model.v ../../src/cores/ps2_rx.v ../../src/cores/uart_tx.v
"$TC/vvp" tbps2.vvp 2>/dev/null | grep -vE "Not enough"
rm -f ps2.elf ps2.bin firmware.hex tbps2.vvp
