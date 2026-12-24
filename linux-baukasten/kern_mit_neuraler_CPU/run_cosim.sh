#!/usr/bin/env bash
# run_cosim.sh – CPU+NPU-Co-Simulation: baut npu_test.hex, kompiliert den Sim-SoC
# (Pipeline-Kern + Adapter + Peripherie + NPU) und prüft, dass der Kern das
# NPU-Dot-Produkt korrekt an die Konsole liefert.
set -euo pipefail
TC="${TC:-$HOME/oss-cad-suite/bin}"
D="$(cd "$(dirname "$0")" && pwd)"
D06="$(cd "$D/../06_eigener_kern_doppelter_takt" && pwd)"
D04="$(cd "$D/../04-eigener-mmu-kern" && pwd)"
MK="$D/../01-minikernel"
cd "$D"

echo "== 1/3  RISC-V-Testprogramm bauen (npu_test.hex) =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles -Ttext=0 \
    -o npu_test.elf npu_test.S
"$TC/riscv-none-elf-objcopy" -O binary npu_test.elf npu_test.bin
python3 -I "$MK/bin2hex.py" npu_test.bin npu_test.hex >/dev/null

echo "== 2/3  Sim-SoC + NPU kompilieren =="
SRC="$D06/soc_pipe_top.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v $D06/sdram_stub.v \
     $D04/clint.v $D04/plic.v $D04/l1cache.v \
     $D/npu_mac.v $D/npu_requant.v $D/npu_requant_pipe.v $D/npu_mmio.v $D/npu_soc.v $D/tb_soc_npu.v"
"$TC/iverilog" -g2012 -o npu_cosim.vvp $SRC

echo "== 3/3  Simulation =="
"$TC/vvp" npu_cosim.vvp
