#!/usr/bin/env bash
# sim_eth.sh – WIZnet-W5500-Socket-Treiber (open/send/recv) gegen Socket-Modell.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_main.S test_eth.c -o eth.elf
"$TC/riscv-none-elf-objcopy" -O binary eth.elf eth.bin
python3 -I "$MK/bin2hex.py" eth.bin firmware.hex >/dev/null
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbeth.vvp tb_eth.v soc_wiz_top.v rv32ima_mmu_core.v \
    w5500_sock_model.v ../../src/cores/spi_master.v ../../src/cores/uart_tx.v
"$TC/vvp" tbeth.vvp 2>/dev/null | grep -vE "Not enough"
rm -f eth.elf eth.bin firmware.hex tbeth.vvp
