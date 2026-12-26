#!/usr/bin/env bash
# run_npu_tests.sh – NPU-Regression aus frischem tmpdir (keine stale-.vvp-Falle).
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
cd "$D"                                   # requant_vectors.txt + $fopen laufen in diesem Verz.
python3 -I gen_requant_vectors.py >/dev/null
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fail=0
run() {  # name  "quellen..."
    local name="$1"; shift
    local srcs=""; for f in "$@"; do srcs="$srcs $D/$f"; done
    if "$TC/iverilog" -g2012 -o "$TMP/$name.vvp" $srcs 2>"$TMP/$name.clog" \
        && "$TC/vvp" "$TMP/$name.vvp" | tee "$TMP/$name.log" | grep -q "ALLE TESTS BESTANDEN"; then
        printf "  %-12s ==> BESTANDEN\n" "$name"
    else
        printf "  %-12s ==> FEHLGESCHLAGEN\n" "$name"; sed 's/^/      /' "$TMP/$name.clog" 2>/dev/null || true; fail=1
    fi
}
echo "== NPU-Tests (INT8-MAC) =="
run npu_mac     npu_mac.v tb_npu_mac.v
run npu_requant npu_requant.v tb_npu_requant.v
run npu_mmio    npu_mac.v npu_requant.v npu_requant_pipe.v npu_mmio.v tb_npu_mmio.v
run npu_soc     npu_mac.v npu_requant.v npu_requant_pipe.v npu_mmio.v npu_soc.v tb_npu_soc.v
run npu_batch   npu_mac.v npu_requant.v npu_requant_pipe.v npu_mmio.v tb_npu_batch.v
[ "$fail" -eq 0 ] && echo "== alles bestanden ==" || { echo "== FEHLER =="; exit 1; }
