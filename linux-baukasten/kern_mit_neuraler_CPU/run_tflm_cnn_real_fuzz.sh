#!/usr/bin/env bash
# run_tflm_cnn_real_fuzz.sh – wie run_tflm_cnn_fuzz.sh, aber jedes CNN stammt aus einem
# ECHTEN TensorFlow/Keras-Training + TFLite-Full-Integer-Quantisierung (gen_tflm_cnn_real.py).
# Jeder Seed trainiert ein eigenes CNN auf erfundenen Bildern, exportiert ein .tflite, zieht
# die INT8-Parameter (Gegenprobe gegen den TFLite-Interpreter) und laesst das ganze Netz
# Operator fuer Operator (Conv/MaxPool/Conv/FC) ueber npu_tflm.h durch den ECHTEN
# Pipeline-Kern laufen – bit-genau geprueft.
# Braucht TensorFlow: ~/tf-venv (per TFPY ueberschreibbar). Training ist langsam -> Default 5.
#
# Aufruf:  ./run_tflm_cnn_real_fuzz.sh [ANZAHL]
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
TFPY="${TFPY:-$HOME/tf-venv/bin/python}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

N="${1:-5}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm_cnn.v"

echo "== Echte-CNN-.tflite-Fuzz: $N TensorFlow-CNNs durch Kern+NPU =="
"$TC/iverilog" -g2012 -o "$WORK/sim.vvp" $SRC 2>/dev/null
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$("$TFPY" gen_tflm_cnn_real.py SEED "$s" 2>/dev/null | grep -E '^\[echtes|^checksum')"
    "$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S tflm_cnn_test.c -o "$WORK/t.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/t.elf" "$WORK/t.bin"
    python3 -I "$MK/bin2hex.py" "$WORK/t.bin" tflm_cnn_test.hex >/dev/null
    out="$("$TC/vvp" "$WORK/sim.vvp" 2>/dev/null)"
    if echo "$out" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  seed %2d  OK\n" "$s"; pass=$((pass+1))
    else
        printf "  seed %2d  FAIL\n" "$s"; echo "$out" | grep -E "con_last" || true; fail=$((fail+1))
    fi
done
rm -f tflm_cnn_test.hex

echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then
    echo "==> ALLE $pass ECHTEN CNN-.tflite-MODELLE BESTANDEN"
else
    echo "==> $fail von $N MODELLEN FEHLGESCHLAGEN"; exit 1
fi
