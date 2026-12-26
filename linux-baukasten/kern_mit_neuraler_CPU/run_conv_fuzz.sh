#!/usr/bin/env bash
# run_conv_fuzz.sh – Fuzz-Test der Conv-Datenkette C-Treiber (im2col) -> RISC-V-Kern ->
# NPU -> gemmlowp/TFLite-Requant. Erzeugt N zufaellige (seeded) mehrkanalige INT8-
# Faltungen mit je eigenen Quant-Parametern pro Ausgabekanal und laesst jede Ende-zu-
# Ende durch den ECHTEN Pipeline-Kern laufen; pro Faltung wird die FNV-1a-Pruefsumme
# ueber alle Ausgaben gegen die bit-genaue numpy-Referenz geprueft.
#
# Aufruf:  ./run_conv_fuzz.sh [ANZAHL]      (Default 12 Seeds)
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

N="${1:-12}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_conv.v"

echo "== Conv-Fuzz: $N zufaellige INT8-Faltungen durch Kern+NPU =="
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$(python3 -I gen_conv.py SEED "$s")"   # schreibt conv_data.h + conv_expected.txt
    "$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S conv_test.c -o "$WORK/conv.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/conv.elf" "$WORK/conv.bin"
    python3 -I "$MK/bin2hex.py" "$WORK/conv.bin" conv_test.hex >/dev/null
    "$TC/iverilog" -g2012 -o "$WORK/sim.vvp" $SRC 2>/dev/null
    out="$("$TC/vvp" "$WORK/sim.vvp" 2>/dev/null)"
    if echo "$out" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  seed %2d  OK   %s\n" "$s" "$ref"
        pass=$((pass+1))
    else
        printf "  seed %2d  FAIL %s\n" "$s" "$ref"
        echo "$out" | grep -E "checksum" || true
        fail=$((fail+1))
    fi
done
rm -f conv_test.hex

echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then
    echo "==> ALLE $pass FALTUNGEN BESTANDEN"
else
    echo "==> $fail von $N FALTUNGEN FEHLGESCHLAGEN"
    exit 1
fi
