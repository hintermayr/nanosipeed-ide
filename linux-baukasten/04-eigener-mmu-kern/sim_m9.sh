#!/usr/bin/env bash
# sim_m9.sh – M9, Teil 1: integrierter SoC-Top in Simulation. Baut die Boot-
# Firmware (test_m9soc.c) ins BRAM und prüft End-zu-End: UART-Konsole, SDRAM über
# die 32<->16-Brücke (Vollwort + Byte-RMW) und CLINT-Timer-Interrupt. Erwartet
# "PASS 11/11" und den Sentinel.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Boot-Firmware (rv32ima_zicsr) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_m9.ld start_main.S test_m9soc.c -o m9.elf
"$TC/riscv-none-elf-objcopy" -O binary m9.elf m9.bin
python3 -I "$MK/bin2hex.py" m9.bin firmware.hex >/dev/null

echo "== Sim: SoC-Top (CPU+BRAM+UART+CLINT+PLIC+SDRAM+Brücke) =="
"$TC/iverilog" -g2012 -o tb9.vvp tb_soc_linux.v soc_linux_top.v rv32ima_mmu_core.v \
    clint.v plic.v sdram.v sdram_model.v \
    ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v
"$TC/vvp" tb9.vvp 2>/dev/null | grep -v "Not enough"
