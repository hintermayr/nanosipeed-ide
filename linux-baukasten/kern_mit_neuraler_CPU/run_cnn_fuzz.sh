#!/usr/bin/env bash
# run_cnn_fuzz.sh – Fuzz-Test der kompletten CNN-Inferenzkette: N zufaellige (seeded)
# winzige INT8-CNNs werden Ende-zu-Ende durch den ECHTEN Pipeline-Kern gerechnet
# (Conv->ReLU->Pool->Conv->ReLU->FC->Argmax, MAC-Teil auf der NPU); pro Netz werden
# Argmax-Klasse und die Pruefsumme ueber ALLE Schichtausgaben gegen die bit-genaue
# numpy-Referenz aus gen_cnn.py geprueft. (~216 NPU-Zellen/Netz -> je einige Sekunden.)
#
# Aufruf:  ./run_cnn_fuzz.sh [ANZAHL]      (Default 8 Seeds)
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

N="${1:-8}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_cnn.v"

echo "== CNN-Fuzz: $N zufaellige INT8-CNNs Ende-zu-Ende durch Kern+NPU =="
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$(python3 -I gen_cnn.py SEED "$s")"   # schreibt cnn_data.h + cnn_expected.txt
    "$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S cnn_test.c -o "$WORK/cnn.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/cnn.elf" "$WORK/cnn.bin"
    python3 -I "$MK/bin2hex.py" "$WORK/cnn.bin" cnn_test.hex >/dev/null
    "$TC/iverilog" -g2012 -o "$WORK/sim.vvp" $SRC 2>/dev/null
    out="$("$TC/vvp" "$WORK/sim.vvp" 2>/dev/null)"
    if echo "$out" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  seed %2d  OK   %s\n" "$s" "$ref"
        pass=$((pass+1))
    else
        printf "  seed %2d  FAIL %s\n" "$s" "$ref"
        echo "$out" | grep -E "packed" || true
        fail=$((fail+1))
    fi
done
rm -f cnn_test.hex

echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then
    echo "==> ALLE $pass CNN-INFERENZEN BESTANDEN"
else
    echo "==> $fail von $N CNN-INFERENZEN FEHLGESCHLAGEN"
    exit 1
fi
