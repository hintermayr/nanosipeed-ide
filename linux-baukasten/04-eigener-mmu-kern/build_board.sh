#!/usr/bin/env bash
# build_board.sh – baut den flashbaren Bitstream für soc_core_board (eigener
# RISC-V-Kern auf dem Tang Nano 20K). Schritte:
#   1) Boot-Firmware (board_boot.c) -> firmware.hex (ins BRAM)
#   2) yosys synth_gowin -> nextpnr-himbaechel -> gowin_pack -> soc_core_board.fs
# Flashen separat:  openFPGALoader -b tangnano20k soc_core_board.fs   (SRAM)
#              oder: openFPGALoader -b tangnano20k -f soc_core_board.fs (SPI-Flash)
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  Boot-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_boot.c -o board.elf
"$TC/riscv-none-elf-objcopy" -O binary board.elf board.bin
python3 -I "$MK/bin2hex.py" board.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < board.bin) Bytes"

SRC="soc_core_board.v rv32ima_mmu_core.v clint.v plic.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v"

echo "== 1/3  Synthese (yosys) =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_core_board -json soc_core_board.json"

echo "== 2/3  Place & Route (nextpnr-himbaechel) =="
"$TC/nextpnr-himbaechel" --json soc_core_board.json --write soc_core_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst 2>&1 \
    | grep -iE "Info: Max frequency|Device utilisation|LUT4|DFF|BSRAM|Packing|Routing|PASS|ERROR" | tail -30

echo "== 3/3  Bitstream packen (gowin_pack) =="
"$TC/gowin_pack" -d "$FAMILY" -o soc_core_board.fs soc_core_board_pnr.json
echo "   Bitstream: soc_core_board.fs ($(wc -c < soc_core_board.fs) Bytes)"
echo "FERTIG. Flashen:  $TC/openFPGALoader -b tangnano20k soc_core_board.fs"
