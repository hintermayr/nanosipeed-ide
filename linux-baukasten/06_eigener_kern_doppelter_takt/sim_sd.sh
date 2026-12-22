#!/usr/bin/env bash
# sim_sd.sh – SD-Block-I/O (sd_mac + sd_model). Erwartet "PASS 2/2".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== Firmware =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S sd_demo.c -o sd.elf
"$TC/riscv-none-elf-objcopy" -O binary sd.elf sd.bin
python3 -I "$MK/bin2hex.py" sd.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbsd.vvp tb_sd.v rv32ima_mmu_core.v sd_mac.v ../../src/cores/sd_spi.v ../../src/cores/sd_model.v
"$TC/vvp" tbsd.vvp 2>/dev/null | grep -v "Not enough"
rm -f firmware.hex sd.elf sd.bin tbsd.vvp
