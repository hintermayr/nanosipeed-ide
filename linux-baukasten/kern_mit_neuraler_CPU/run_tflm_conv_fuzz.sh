#!/usr/bin/env bash
# run_tflm_conv_fuzz.sh – Fuzz des TFLM-CONV_2D-Offload-Kernels (P4b, SW): N zufaellige
# (seeded) mehrkanalige INT8-Faltungen mit asymmetrischer Eingabe + per-channel Mult +
# ReLU ueber npu_conv_per_channel_int8() durch den echten Pipeline-Kern, je bit-genau
# gegen numpy-TFLite (gen_tflm_conv.py).  Aufruf: ./run_tflm_conv_fuzz.sh [ANZAHL]
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"
N="${1:-16}"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm_conv.v"
echo "== TFLM-CONV-Offload-Fuzz: $N zufaellige Faltungen durch Kern+NPU =="
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$(python3 -I gen_tflm_conv.py SEED "$s")"
    "$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S tflm_conv_test.c -o "$WORK/t.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/t.elf" "$WORK/t.bin"
    python3 -I "$MK/bin2hex.py" "$WORK/t.bin" tflm_conv_test.hex >/dev/null
    "$TC/iverilog" -g2012 -o "$WORK/sim.vvp" $SRC 2>/dev/null
    out="$("$TC/vvp" "$WORK/sim.vvp" 2>/dev/null)"
    if echo "$out" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  seed %2d  OK   %s\n" "$s" "$ref"; pass=$((pass+1))
    else
        printf "  seed %2d  FAIL %s\n" "$s" "$ref"; echo "$out" | grep -E "con_last" || true; fail=$((fail+1))
    fi
done
rm -f tflm_conv_test.hex
echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then echo "==> ALLE $pass FALTUNGEN BESTANDEN"; else echo "==> $fail von $N FEHLGESCHLAGEN"; exit 1; fi
