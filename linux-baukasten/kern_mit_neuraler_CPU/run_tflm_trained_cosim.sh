#!/usr/bin/env bash
# run_tflm_trained_cosim.sh – ECHT TRAINIERTES Modell (numpy-SGD + Post-Training-Quant,
# OHNE TensorFlow) ueber den NPU-Offload (npu_tflm.h -> npu_fully_connected_int8) durch
# den echten Pipeline-Kern. train_quantize.py trainiert, quantisiert bit-genau nach
# TFLite-Regel und schreibt tflm_data.h + tflm_expected.txt; danach laeuft das gelernte
# Modell durch tflm_test.c/tb_soc_tflm.v und die HW wird gegen die Integer-Referenz
# geprueft. Mehrere Seeds: ./run_tflm_trained_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"
echo "== 1/4  Trainieren + Post-Training-Quantisierung (train_quantize.py) =="
python3 -I train_quantize.py
echo "== 2/4  C-Programm bauen (crt0.S + tflm_test.c, dasselbe wie synthetisch) =="
"$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S tflm_test.c -o tflm_test.elf
"$TC/riscv-none-elf-objcopy" -O binary tflm_test.elf tflm_test.bin
python3 -I "$MK/bin2hex.py" tflm_test.bin tflm_test.hex >/dev/null
echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm.v"
"$TC/iverilog" -g2012 -o tflm_trained_cosim.vvp $SRC
echo "== 4/4  Simulation (HW == Integer-Referenz des gelernten Modells?) =="
"$TC/vvp" tflm_trained_cosim.vvp
rm -f tflm_test.elf tflm_test.bin tflm_trained_cosim.vvp
