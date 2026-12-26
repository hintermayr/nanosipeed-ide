#!/usr/bin/env bash
# build_sd_board.sh – Bitstream fuer den FAT32-Board-Test: eigener Kern + SD-Controller
# (soc_sd_board) mit fat32_demo.c als BRAM-Firmware. Danach flashen (openFPGALoader
# -b tangnano20k) und Konsole auf ttyUSB1 @115200 oeffnen.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  Firmware (FAT32) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S fat32_demo.c -o fat32.elf
"$TC/riscv-none-elf-objcopy" -O binary fat32.elf fat32.bin
python3 -I "$MK/bin2hex.py" fat32.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < fat32.bin) Bytes (muss < 16384 fuer BRAM)"

SRC="soc_sd_board.v sd_mac.v rv32ima_mmu_core.v clint.v plic.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v"

echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sd_board -json sd_board.json"
echo "== 2/3  Place & Route =="
"$TC/nextpnr-himbaechel" --json sd_board.json --write sd_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sd_board.cst 2>&1 \
    | grep -iE "Max frequency|LUT4:|BSRAM:|ERROR" | tail -8
echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o sd_board.fs sd_board_pnr.json
echo "   Bitstream: sd_board.fs"
