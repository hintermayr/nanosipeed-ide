#!/usr/bin/env bash
# build_npu_mon.sh – baut den flashbaren NPU-Monitor-Bitstream fuer soc_npu_board
# (minimaler Kern + UART + CLINT/PLIC + INT8-NPU @0x0200E) samt Monitor-Firmware.
#   1) npu_mon.c -> firmware.hex (ins BRAM)   [serieller 'npu?'/'npu!'-Interpreter]
#   2) yosys -> nextpnr -> gowin_pack -> soc_npu_board.fs
# Flashen:  openFPGALoader -b tangnano20k soc_npu_board.fs        (SRAM, fluechtig)
#      oder: openFPGALoader -b tangnano20k -f soc_npu_board.fs    (SPI-Flash)
# Danach im NPU-Studio-Konsolen-Tab verbinden und 'npu?' senden.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
NPU="../kern_mit_neuraler_CPU"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  Monitor-Firmware bauen (npu_mon.c) =="
# -msmall-data-limit=0: keine Small-Data-Sektionen -> keine gp-relative Adressierung
# (start_main.S initialisiert gp NICHT; sonst laendeten const-Arrays bei Adresse 0).
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -msmall-data-limit=0 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S npu_mon.c -o npu_mon.elf
"$TC/riscv-none-elf-objcopy" -O binary npu_mon.elf npu_mon.bin
python3 -I "$MK/bin2hex.py" npu_mon.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < npu_mon.bin) Bytes"

SRC="soc_npu_board.v rv32ima_mmu_core.v clint.v plic.v \
     $NPU/npu_soc.v $NPU/npu_mmio.v $NPU/npu_mac.v $NPU/npu_requant.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v"

echo "== 1/3  Synthese (yosys) =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_npu_board -json soc_npu_board.json"

echo "== 2/3  Place & Route (nextpnr-himbaechel) =="
"$TC/nextpnr-himbaechel" --json soc_npu_board.json --write soc_npu_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_core_board.cst 2>&1 \
    | grep -iE "Info: Max frequency|Device utilisation|LUT4|DFF|BSRAM|DSP|MULT|Packing|Routing|PASS|ERROR" | tail -30 \
    || true   # grep darf 1 liefern (kein Treffer), ohne das Skript (pipefail) abzubrechen

echo "== 3/3  Bitstream packen (gowin_pack) =="
"$TC/gowin_pack" -d "$FAMILY" -o soc_npu_board.fs soc_npu_board_pnr.json
echo "   Bitstream: soc_npu_board.fs ($(wc -c < soc_npu_board.fs) Bytes)"
echo "FERTIG. Flashen:  $TC/openFPGALoader -b tangnano20k soc_npu_board.fs"
echo "Dann: NPU Studio -> Konsole verbinden (115200) -> 'npu?' / 'npu!'."
