#!/usr/bin/env bash
# run_tflm_fuzz.sh – Fuzz-Test des TFLite-Micro-OFFLOAD-Kernels (P4b, Software):
# erzeugt N zufaellige (seeded) zweischichtige INT8-Modelle 16->8 ReLU->4 mit
# ASYMMETRISCHER Eingabe (input_offset != 0) und PER-CHANNEL Multiplizierern und
# laesst jedes ueber npu_fully_connected_int8() (npu_tflm.h) durch den ECHTEN
# Pipeline-Kern im Sim-SoC laufen. Pro Modell wird die gepackte Ausgabe (klasse<<28 |
# FNV-1a-32) bit-genau gegen die numpy-TFLite-Referenz aus gen_tflm.py geprueft.
# Beweist, dass die input_offset-Faltung + per-channel Requant fuer BELIEBIGE
# Modelle/Parameter stimmen – der Offload ist ein bit-exakter TFLite-Micro-Ersatz.
#
# Aufruf:  ./run_tflm_fuzz.sh [ANZAHL]      (Default 16 Seeds)
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

N="${1:-16}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_tflm.v"

echo "== TFLM-Offload-Fuzz: $N zufaellige INT8-Modelle durch Kern+NPU =="
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$(python3 -I gen_tflm.py SEED "$s")"   # schreibt tflm_data.h + tflm_expected.txt
    "$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S tflm_test.c -o "$WORK/t.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/t.elf" "$WORK/t.bin"
    python3 -I "$MK/bin2hex.py" "$WORK/t.bin" tflm_test.hex >/dev/null
    "$TC/iverilog" -g2012 -o "$WORK/sim.vvp" $SRC 2>/dev/null
    out="$("$TC/vvp" "$WORK/sim.vvp" 2>/dev/null)"
    if echo "$out" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  seed %2d  OK   %s\n" "$s" "$ref"
        pass=$((pass+1))
    else
        printf "  seed %2d  FAIL %s\n" "$s" "$ref"
        echo "$out" | grep -E "con_last" || true
        fail=$((fail+1))
    fi
done
rm -f tflm_test.hex

echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then
    echo "==> ALLE $pass MODELLE BESTANDEN"
else
    echo "==> $fail von $N MODELLEN FEHLGESCHLAGEN"
    exit 1
fi
