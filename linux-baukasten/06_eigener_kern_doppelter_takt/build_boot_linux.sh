#!/usr/bin/env bash
# build_boot_linux.sh – Bitstream fuer den echten Linux-Boot (M9b.4d): gleiche
# SoC-RTL wie soc_sdram_board, aber mit boot_linux.c (SBI + UART-Kernel-Loader)
# als BRAM-Firmware. Danach: flashen, dann linux/upload-linux.py den Kernel schicken.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  Boot-Firmware (SBI + Kernel-Loader) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_linux.c -o bootlx.elf
"$TC/riscv-none-elf-objcopy" -O binary bootlx.elf bootlx.bin
python3 -I "$MK/bin2hex.py" bootlx.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < bootlx.bin) Bytes"

SRC="soc_sdram_board.v soc_linux_top32.v rv32ima_mmu_core.v clint.v plic.v sdram32.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v"

echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_board -json boot_linux.json"
echo "== 2/3  Place & Route (OHNE ioreg_in_iob) =="
"$TC/nextpnr-himbaechel" --json boot_linux.json --write boot_linux_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_board.cst 2>&1 \
    | grep -iE "Max frequency|utilisation|LUT4:|BSRAM:|ERROR" | tail -8
echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o boot_linux.fs boot_linux_pnr.json
echo "   Bitstream: boot_linux.fs"
echo "FERTIG. Flashen:   $TC/openFPGALoader -b tangnano20k boot_linux.fs"
echo "Dann Kernel senden: python3 linux/upload-linux.py"
