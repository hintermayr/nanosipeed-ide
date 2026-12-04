#!/usr/bin/env bash
# sim.sh – baut den Kernel mit kleiner ms-Konstante und simuliert ihn auf dem
# echten PicoRV32 (iverilog). Zeigt die interleavte UART-Ausgabe der Tasks.
set -euo pipefail
cd "$(dirname "$0")"

TC="${TC:-$HOME/oss-cad-suite/bin}"
GCC="$TC/riscv-none-elf-gcc"
OBJCOPY="$TC/riscv-none-elf-objcopy"
PICORV32="../../src/cores/picorv32.v"

CFLAGS="-march=rv32i -mabi=ilp32 -Os -ffreestanding -nostdlib -nostartfiles"
CFLAGS="$CFLAGS -ffunction-sections -fdata-sections -Wl,--gc-sections -DMS_TICKS=100"

echo "== Kernel fuer Sim bauen (MS_TICKS=100) =="
"$GCC" $CFLAGS -T link.ld start.S ctx.S kernel.c -o kernel_sim.elf
"$OBJCOPY" -O binary kernel_sim.elf kernel_sim.bin
python3 -I bin2hex.py kernel_sim.bin firmware.hex

echo "== iverilog =="
"$TC/iverilog" -g2012 -o tb_soc.vvp tb_soc.v "$PICORV32"
echo "== Simulation =="
"$TC/vvp" tb_soc.vvp
