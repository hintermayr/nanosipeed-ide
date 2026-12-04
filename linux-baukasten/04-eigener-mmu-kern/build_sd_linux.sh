#!/usr/bin/env bash
# build_sd_linux.sh – Bitstream fuer "Kernel von SD laden": kombinierter SoC
# (eigener Kern + 32-Bit-SDRAM + SD-Controller, soc_sdram_sd_board) mit boot_sd.c
# als BRAM-Firmware. Die Firmware liest IMAGE + BOARD.DTB von der FAT32-microSD ins
# SDRAM (0x80000000 / 0x807F0000) und springt nach S-Mode an den Linux-Kernel.
# WICHTIG: KEIN --vopt ioreg_in_iob (SDRAM-Reads lesen sonst 0).
# Flashen (ttyUSB1 GESCHLOSSEN!):  openFPGALoader -b tangnano20k sd_linux.fs
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

echo "== 0/3  Boot-Firmware (SD/FAT32-Kernel-Lader + SBI) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_sd.c -o boot_sd.elf
"$TC/riscv-none-elf-objcopy" -O binary boot_sd.elf boot_sd.bin
python3 -I "$MK/bin2hex.py" boot_sd.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < boot_sd.bin) Bytes (muss < 16384 fuer BRAM)"

echo "== 0b/3  Co-Prozessor-Firmware (coproc_fw.S) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -nostdlib -nostartfiles \
    -Wl,-Ttext=0 coproc_fw.S -o coproc_fw.elf
"$TC/riscv-none-elf-objcopy" -O binary coproc_fw.elf coproc_fw.bin
python3 -I "$MK/bin2hex.py" coproc_fw.bin coproc_fw.hex >/dev/null
echo "   Co-Prozessor-Firmware: $(wc -c < coproc_fw.bin) Bytes"

SRC="soc_sdram_sd_board.v soc_sdlinux_top.v sd_mac.v rv32ima_mmu_core.v clint.v plic.v sdram32.v \
     console_hdmi.v eth_mac.v coproc_soc.v coproc.v rv32i_core.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v \
     ../../src/cores/text_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v \
     ../../src/cores/ps2_host.v"

echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_sd_board -json sd_linux.json"
echo "== 2/3  Place & Route (OHNE ioreg_in_iob, Timing-Ziel 45 MHz fuer 40,5-MHz-Takt) =="
"$TC/nextpnr-himbaechel" --json sd_linux.json --write sd_linux_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_sd_board.cst --freq 45 2>&1 \
    | grep -iE "Max frequency|utilisation|LUT4:|DFF:|BSRAM:|rPLL|PLL|ERROR" | tail -12
echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o sd_linux.fs sd_linux_pnr.json
echo "   Bitstream: sd_linux.fs ($(wc -c < sd_linux.fs) Bytes)"
echo "FERTIG. Flashen (ttyUSB1 schliessen!):  $TC/openFPGALoader -b tangnano20k sd_linux.fs"
echo "Dann Konsole:  picocom -b 115200 /dev/ttyUSB1"
