#!/usr/bin/env bash
# run_tflm_conv_cosim.sh – TFLite-Micro-Offload-Co-Sim fuer INT8-CONV_2D (P4b, SW):
# erzeugt die Referenz (feste mehrkanalige Faltung, asymmetrische Eingabe + per-channel
# Mult + ReLU), baut tflm_conv_test.c (nutzt npu_tflm.h), laesst es durch den echten
# Pipeline-Kern laufen und prueft die FNV-Pruefsumme bit-genau gegen numpy-TFLite.
# Viele Zufallsfaltungen: ./run_tflm_conv_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/4  Referenz + Daten erzeugen (gen_tflm_conv.py) =="
python3 -I gen_tflm_conv.py

echo "== 2/4  C-Programm bauen (crt0.S + tflm_conv_test.c) =="
"$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S tflm_conv_test.c -o tflm_conv_test.elf
"$TC/riscv-none-elf-objcopy" -O binary tflm_conv_test.elf tflm_conv_test.bin
python3 -I "$MK/bin2hex.py" tflm_conv_test.bin tflm_conv_test.hex >/dev/null

echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm_conv.v"
"$TC/iverilog" -g2012 -o tflm_conv_cosim.vvp $SRC

echo "== 4/4  Simulation =="
"$TC/vvp" tflm_conv_cosim.vvp
rm -f tflm_conv_test.elf tflm_conv_test.bin tflm_conv_cosim.vvp
