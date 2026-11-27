#!/usr/bin/env bash
# sim_fat.sh – SD-Karte mounten (FAT12) + HELLO.TXT lesen, in Simulation.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== FAT12-Image bauen =="
python3 -I mkfatimg.py
echo "== Firmware =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S fat_demo.c -o fat.elf
"$TC/riscv-none-elf-objcopy" -O binary fat.elf fat.bin
python3 -I "$MK/bin2hex.py" fat.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbfat.vvp tb_fat.v rv32ima_mmu_core.v sd_mac.v sd_model_multi.v ../../src/cores/sd_spi.v
"$TC/vvp" tbfat.vvp 2>/dev/null | grep -v "Not enough"
rm -f firmware.hex fat.elf fat.bin tbfat.vvp sdcard.bin sdcard.hex
