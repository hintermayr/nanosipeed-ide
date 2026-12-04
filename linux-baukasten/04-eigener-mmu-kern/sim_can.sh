#!/usr/bin/env bash
# sim_can.sh – CANopen-Slave (eigener RISC-V + can_mac) am Bus mit TB-Master.
# Erwartet "CANopen PASS 5/5".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== CANopen-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S canopen.c -o can.elf
"$TC/riscv-none-elf-objcopy" -O binary can.elf can.bin
python3 -I "$MK/bin2hex.py" can.bin firmware.hex >/dev/null

echo "== Sim: CPU + can_mac + TB-Master =="
"$TC/iverilog" -g2012 -o tbcan.vvp tb_canopen.v rv32ima_mmu_core.v can_mac.v \
    ../../src/cores/can_tx.v ../../src/cores/can_rx.v
"$TC/vvp" tbcan.vvp 2>/dev/null | grep -vE "Not enough|\[BUS\]" ; echo "(BUS-Zeilen gefiltert)"

rm -f firmware.hex can.elf can.bin tbcan.vvp
