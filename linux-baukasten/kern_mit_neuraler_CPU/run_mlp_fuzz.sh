#!/usr/bin/env bash
# run_mlp_fuzz.sh – Fuzz-Test der kompletten Datenkette C-Treiber -> RISC-V-Kern ->
# NPU -> gemmlowp/TFLite-Requant. Erzeugt N zufaellige (seeded, reproduzierbare)
# zweischichtige INT8-MLPs der Topologie 8->4 ReLU->2 mit jeweils eigenen,
# NICHT-trivialen Quant-Parametern pro Schicht (eigener M0, Shift != 0, Zero-Point
# != 0, Bias != 0) und laesst jedes Ende-zu-Ende durch den ECHTEN Pipeline-Kern im
# Sim-SoC laufen. Pro Netz wird die gepackte Kern-Ausgabe gegen die bit-genaue
# numpy-Referenz aus gen_mlp.py geprueft. Beweist, dass Treiber + Kern + NPU +
# Requant fuer BELIEBIGE Netze/Parameter stimmen (nicht nur fuer einen Handfall) –
# die direkte Vorbereitung auf ein echtes TFLite-Modell (P4b).
#
# Aufruf:  ./run_mlp_fuzz.sh [ANZAHL]      (Default 16 Seeds)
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
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_mlp.v"

echo "== MLP-Fuzz: $N zufaellige INT8-MLPs durch Kern+NPU =="
pass=0; fail=0
for ((s=1; s<=N; s++)); do
    ref="$(python3 -I gen_mlp.py SEED "$s")"   # schreibt mlp_data.h + mlp_expected.txt
    "$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
        -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
        crt0.S mlp_test.c -o "$WORK/mlp.elf" 2>/dev/null
    "$TC/riscv-none-elf-objcopy" -O binary "$WORK/mlp.elf" "$WORK/mlp.bin"
    # bin2hex schreibt mlp_test.hex ins CWD (vom Testbench-$readmemh erwartet)
    python3 -I "$MK/bin2hex.py" "$WORK/mlp.bin" mlp_test.hex >/dev/null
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
rm -f mlp_test.hex

echo "-----------------------------------------------------------"
if [ "$fail" -eq 0 ]; then
    echo "==> ALLE $pass NETZE BESTANDEN"
else
    echo "==> $fail von $N NETZEN FEHLGESCHLAGEN"
    exit 1
fi
