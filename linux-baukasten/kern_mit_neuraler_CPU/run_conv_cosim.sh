#!/usr/bin/env bash
# run_conv_cosim.sh – Conv-Co-Simulation: erzeugt die Referenzdaten (kleine mehrkanalige
# INT8-2D-Faltung mit Quant pro Ausgabekanal), baut das C-Programm (im2col + npu.h/
# npu_cell), laesst es durch den echten Pipeline-Kern im Sim-SoC laufen und prueft die
# FNV-1a-Pruefsumme ueber alle Ausgaben gegen die numpy-Referenz.
# Zum Durchspielen vieler Zufallsfaltungen: ./run_conv_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/4  Referenz + Daten erzeugen (gen_conv.py) =="
python3 -I gen_conv.py

echo "== 2/4  C-Programm bauen (crt0.S + conv_test.c, npu.h/npu_cell) =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S conv_test.c -o conv_test.elf
"$TC/riscv-none-elf-objcopy" -O binary conv_test.elf conv_test.bin
python3 -I "$MK/bin2hex.py" conv_test.bin conv_test.hex >/dev/null

echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_conv.v"
"$TC/iverilog" -g2012 -o conv_cosim.vvp $SRC

echo "== 4/4  Simulation =="
"$TC/vvp" conv_cosim.vvp
rm -f conv_test.elf conv_test.bin conv_cosim.vvp
