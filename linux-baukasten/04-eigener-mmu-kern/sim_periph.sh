#!/usr/bin/env bash
# sim_periph.sh – PWM/SPI/I2C/I2S-Demo. Firmware prueft SPI/I2C, TB prueft PWM/I2S.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S periph_demo.c -o per.elf
"$TC/riscv-none-elf-objcopy" -O binary per.elf per.bin
python3 -I "$MK/bin2hex.py" per.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbper.vvp tb_periph.v rv32ima_mmu_core.v periph_mac.v i2c_slave_model.v \
    ../../src/cores/pwm.v ../../src/cores/spi_master.v ../../src/cores/i2c_master.v ../../src/cores/i2s_tx.v
"$TC/vvp" tbper.vvp 2>/dev/null | grep -v "Not enough"
rm -f firmware.hex per.elf per.bin tbper.vvp
