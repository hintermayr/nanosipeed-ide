#!/usr/bin/env bash
# build_sdram_board.sh – Bitstream für soc_sdram_board (eigener Kern + eigener
# 32-Bit-SDRAM-Controller am eingebetteten GW2AR-Die). Milestone M9b.3.
#   1) SDRAM-Selbsttest-Firmware (board_sdram.c) -> firmware.hex (ins BRAM)
#   2) yosys synth_gowin -> nextpnr-himbaechel -> gowin_pack -> soc_sdram_board.fs
# WICHTIG: KEIN --vopt ioreg_in_iob (bekannter Bug: SDRAM-Reads lesen sonst 0).
# Validierung der SDRAM-Funktion nur AM BOARD (kein Die-Modell in der Sim).
# Flashen:  openFPGALoader -b tangnano20k soc_sdram_board.fs
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  SDRAM-Selbsttest-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_sdram.c -o sdboard.elf
"$TC/riscv-none-elf-objcopy" -O binary sdboard.elf sdboard.bin
python3 -I "$MK/bin2hex.py" sdboard.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < sdboard.bin) Bytes"

SRC="soc_sdram_board.v soc_linux_top32.v rv32ima_mmu_core.v clint.v plic.v sdram32.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v"

echo "== 1/3  Synthese (yosys) =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_board -json soc_sdram_board.json"

echo "== 2/3  Place & Route (nextpnr-himbaechel, OHNE ioreg_in_iob) =="
"$TC/nextpnr-himbaechel" --json soc_sdram_board.json --write soc_sdram_board_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_board.cst 2>&1 \
    | grep -iE "Max frequency|utilisation|LUT4:|DFF:|BSRAM:|rPLL|PLL|ERROR|Warning: no" | tail -30

echo "== 3/3  Bitstream packen (gowin_pack) =="
"$TC/gowin_pack" -d "$FAMILY" -o soc_sdram_board.fs soc_sdram_board_pnr.json
echo "   Bitstream: soc_sdram_board.fs ($(wc -c < soc_sdram_board.fs) Bytes)"
echo "FERTIG. Flashen:  $TC/openFPGALoader -b tangnano20k soc_sdram_board.fs"
