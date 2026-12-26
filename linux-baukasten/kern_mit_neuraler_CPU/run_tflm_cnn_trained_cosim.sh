#!/usr/bin/env bash
# run_tflm_cnn_trained_cosim.sh – ECHT TRAINIERTES CNN (numpy-SGD + PTQ, OHNE TF) ueber
# die TFLM-Offload-Operatoren durch den echten Pipeline-Kern. train_quantize_cnn.py
# trainiert+quantisiert und schreibt tflm_cnn_data.h + tflm_cnn_expected.txt; danach
# laeuft das gelernte Netz durch tflm_cnn_test.c/tb_soc_tflm_cnn.v, HW bit-genau gegen
# die Integer-Referenz. Mehrere Seeds: ./run_tflm_cnn_trained_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"
echo "== 1/4  CNN trainieren + Post-Training-Quant (train_quantize_cnn.py) =="
python3 -I train_quantize_cnn.py
echo "== 2/4  C bauen (crt0.S + tflm_cnn_test.c) =="
"$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S tflm_cnn_test.c -o tflm_cnn_test.elf
"$TC/riscv-none-elf-objcopy" -O binary tflm_cnn_test.elf tflm_cnn_test.bin
python3 -I "$MK/bin2hex.py" tflm_cnn_test.bin tflm_cnn_test.hex >/dev/null
echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm_cnn.v"
"$TC/iverilog" -g2012 -o tflm_cnn_trained.vvp $SRC
echo "== 4/4  Simulation (HW == Integer-Referenz des gelernten CNN?) =="
"$TC/vvp" tflm_cnn_trained.vvp
rm -f tflm_cnn_test.elf tflm_cnn_test.bin tflm_cnn_trained.vvp
