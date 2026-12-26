#!/usr/bin/env bash
# sim_wiz.sh – WIZnet-W5500-Anbindung (SPI-Master + Treiber) gegen W5500-Modell.
# Erwartet "PASS 0x3/0x3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_main.S test_wiz.c -o wiz.elf
"$TC/riscv-none-elf-objcopy" -O binary wiz.elf wiz.bin
python3 -I "$MK/bin2hex.py" wiz.bin firmware.hex >/dev/null
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbwiz.vvp \
    tb_wiz.v soc_wiz_top.v rv32ima_mmu_core.v w5500_model.v \
    ../../src/cores/spi_master.v ../../src/cores/uart_tx.v
"$TC/vvp" tbwiz.vvp 2>/dev/null | grep -vE "Not enough"
rm -f wiz.elf wiz.bin firmware.hex tbwiz.vvp
