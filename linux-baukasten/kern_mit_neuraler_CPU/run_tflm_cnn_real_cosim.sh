#!/usr/bin/env bash
# run_tflm_cnn_real_cosim.sh – wie run_tflm_cnn_cosim.sh, aber das INT8-CNN kommt aus
# einem ECHTEN TensorFlow/Keras-Training (.tflite, gen_tflm_cnn_real.py). Beweist, dass
# ein von TensorFlow exportiertes CNN Operator fuer Operator (Conv/MaxPool/Conv/FC) ueber
# den NPU-Offload bit-genau durch den echten Pipeline-Kern laeuft.
# Braucht TensorFlow: Standard ~/tf-venv (per TFPY ueberschreibbar).
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
TFPY="${TFPY:-$HOME/tf-venv/bin/python}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/4  Echtes CNN-.tflite trainieren+quantisieren, Referenz erzeugen (gen_tflm_cnn_real.py) =="
"$TFPY" gen_tflm_cnn_real.py "$@"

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
"$TC/iverilog" -g2012 -o tflm_cnn_cosim.vvp $SRC

echo "== 4/4  Simulation =="
"$TC/vvp" tflm_cnn_cosim.vvp
rm -f tflm_cnn_test.elf tflm_cnn_test.bin tflm_cnn_cosim.vvp
