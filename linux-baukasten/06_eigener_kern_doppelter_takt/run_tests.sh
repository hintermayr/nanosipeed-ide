#!/usr/bin/env bash
# run_tests.sh – komplette Simulations-Regression fuer rv32ima_mmu_pipe + SoC.
# Erzeugt zuerst die Programm-Hex (asm_*.py), compiliert + laeuft alle 12 Tests.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="${TC:-$HOME/oss-cad-suite/bin}:$PATH"
R4=../04-eigener-mmu-kern
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
python3 -I asm_clint.py >/dev/null
python3 -I asm_plic.py  >/dev/null
python3 -I asm_sdram.py >/dev/null
pass=0; fail=0
run(){ nm="$1"; shift; r=$(vvp "$@" 2>&1 | grep -E "BESTANDEN|FEHLER"|head -1); printf "  %-11s %s\n" "$nm" "$r"; echo "$r"|grep -q BESTANDEN && pass=$((pass+1))||fail=$((fail+1)); }
echo "== Kern-Funktionstests (RV32IMA + Zicsr + Sv32-MMU) =="
for t in a m csr mmu mmif; do iverilog -g2012 -o "$TMP/$t.vvp" rv32ima_mmu_pipe.v tb_pipe_$t.v; run "$t" "$TMP/$t.vvp"; done
echo "== SoC-Integration =="
iverilog -g2012 -o "$TMP/wait.vvp" rv32ima_mmu_pipe.v tb_pipe_wait.v;                       run "wait"       "$TMP/wait.vvp" +THR=5
iverilog -g2012 -o "$TMP/soc.vvp"  rv32ima_mmu_pipe.v soc_pipe_busadapter.v tb_pipe_soc.v;   run "soc(1port)" "$TMP/soc.vvp"
NPU="../kern_mit_neuraler_CPU/npu_soc.v ../kern_mit_neuraler_CPU/npu_mmio.v ../kern_mit_neuraler_CPU/npu_mac.v ../kern_mit_neuraler_CPU/npu_requant.v"
SOC="rv32ima_mmu_pipe.v soc_pipe_busadapter.v soc_pipe_top.v $R4/clint.v $R4/plic.v $R4/l1cache.v sdram_stub.v $R4/sdram32.v $R4/sdram32_model.v $NPU"
iverilog -g2012 -o "$TMP/socp.vvp"   $SOC tb_soc_pipe.v;   run "clint-irq" "$TMP/socp.vvp"
iverilog -g2012 -o "$TMP/socplic.vvp" $SOC tb_soc_plic.v;  run "plic-irq"  "$TMP/socplic.vvp"
iverilog -g2012 -o "$TMP/socsd.vvp"  $SOC tb_soc_sdram.v;  run "l1-sdram"  "$TMP/socsd.vvp"
iverilog -g2012 -o "$TMP/socrsd.vvp" $SOC tb_soc_rsdram.v; run "l1-realsd" "$TMP/socrsd.vvp"
iverilog -g2012 -o "$TMP/soc2.vvp" rv32ima_mmu_pipe.v soc_pipe_busadapter.v soc_pipe_2clk_top.v $R4/clint.v $R4/plic.v $R4/l1cache.v $R4/cdc_sdram.v $R4/sdram32.v $R4/sdram32_model.v tb_soc_2clk.v; run "2clk-cdc" "$TMP/soc2.vvp"
echo "== $pass bestanden, $fail fehlgeschlagen =="
[ "$fail" -eq 0 ]
