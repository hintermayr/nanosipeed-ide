#!/usr/bin/env bash
# build_mp_board.sh – Bitstream mit dem MicroPython-Loader (boot_mp.c) als BRAM-
# Firmware. Gleiche SoC-RTL wie soc_sdram_board. Danach: flashen, dann
# python/upload_mp.py firmware.bin schicken -> Python-REPL ueber UART.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"; FAMILY="GW2A-18C"

echo "== 0/3  Loader-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_mp.c -o bootmp.elf
"$TC/riscv-none-elf-objcopy" -O binary bootmp.elf bootmp.bin
python3 -I "$MK/bin2hex.py" bootmp.bin firmware.hex >/dev/null
echo "   Loader: $(wc -c < bootmp.bin) Bytes"

NPU="../kern_mit_neuraler_CPU"
SRC="soc_sdram_board.v soc_linux_top32.v rv32ima_mmu_core.v clint.v plic.v sdram32.v \
     $NPU/npu_soc.v $NPU/npu_mmio.v $NPU/npu_mac.v $NPU/npu_requant.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v"
echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_board -json mp.json"
echo "== 2/3  Place & Route =="
"$TC/nextpnr-himbaechel" --json mp.json --write mp_pnr.json --device "$DEVICE" \
    --vopt family="$FAMILY" --vopt cst=soc_sdram_board.cst 2>&1 | grep -iE "Max frequency|LUT4:|BSRAM:|ERROR" | tail -5
echo "== 3/3  Bitstream =="
"$TC/gowin_pack" -d "$FAMILY" -o mp_board.fs mp_pnr.json
echo "FERTIG: mp_board.fs"
