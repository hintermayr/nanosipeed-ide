#!/usr/bin/env bash
# run_mlp_cosim.sh – Mehrschicht-Co-Simulation: erzeugt die Referenzdaten (festes
# nicht-triviales 8->4 ReLU->2 INT8-MLP mit echten Quant-Parametern pro Schicht),
# baut das C-Programm (nutzt npu.h/npu_cell), laesst es durch den echten Pipeline-
# Kern im Sim-SoC laufen und prueft die gepackte Ausgabe gegen die numpy-Referenz.
# Zum Durchspielen vieler Zufallsnetze: ./run_mlp_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/4  Referenz + Daten erzeugen (gen_mlp.py) =="
python3 -I gen_mlp.py

echo "== 2/4  C-Programm bauen (crt0.S + mlp_test.c, npu.h/npu_cell) =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S mlp_test.c -o mlp_test.elf
"$TC/riscv-none-elf-objcopy" -O binary mlp_test.elf mlp_test.bin
python3 -I "$MK/bin2hex.py" mlp_test.bin mlp_test.hex >/dev/null

echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_mlp.v"
"$TC/iverilog" -g2012 -o mlp_cosim.vvp $SRC

echo "== 4/4  Simulation =="
"$TC/vvp" mlp_cosim.vvp
rm -f mlp_test.elf mlp_test.bin mlp_cosim.vvp
