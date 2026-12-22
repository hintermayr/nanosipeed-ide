#!/usr/bin/env bash
# sim_web.sh – HTTP-Webserver (W5500) auf dem eigenen RISC-V, in Simulation.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== Firmware =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S web_demo.c -o web.elf
"$TC/riscv-none-elf-objcopy" -O binary web.elf web.bin
python3 -I "$MK/bin2hex.py" web.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbweb.vvp tb_web.v rv32ima_mmu_core.v eth_mac.v w5500_model.v
"$TC/vvp" tbweb.vvp 2>/dev/null | grep -av "Not enough"
rm -f firmware.hex web.elf web.bin tbweb.vvp
