#!/usr/bin/env bash
# run_cnn_cosim.sh – End-zu-Ende-CNN-Co-Simulation: erzeugt Referenzdaten (komplettes
# winziges INT8-CNN), baut das C-Programm (orchestriert Conv/Pool/FC ueber npu.h),
# laesst es durch den echten Pipeline-Kern laufen und prueft Argmax-Klasse + Pruefsumme
# ueber alle Schichten gegen die numpy-Referenz.
# Zum Durchspielen vieler Zufallsnetze: ./run_cnn_fuzz.sh
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/4  Referenz + Daten erzeugen (gen_cnn.py) =="
python3 -I gen_cnn.py

# -march=rv32im: der Kern ist RV32IMA, nutzt also den HW-Multiplizierer fuer die
# Index-Arithmetik (sonst braeuchte rv32i libgcc-__mulsi3, das mit -nostdlib fehlt).
echo "== 2/4  C-Programm bauen (crt0.S + cnn_test.c, npu.h/npu_cell) =="
"$TC/riscv-none-elf-gcc" -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Ttext=0 -I"$D" \
    crt0.S cnn_test.c -o cnn_test.elf
"$TC/riscv-none-elf-objcopy" -O binary cnn_test.elf cnn_test.bin
python3 -I "$MK/bin2hex.py" cnn_test.bin cnn_test.hex >/dev/null

echo "== 3/4  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_cnn.v"
"$TC/iverilog" -g2012 -o cnn_cosim.vvp $SRC

echo "== 4/4  Simulation =="
"$TC/vvp" cnn_cosim.vvp
rm -f cnn_test.elf cnn_test.bin cnn_cosim.vvp
