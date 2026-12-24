#!/usr/bin/env bash
# build_sd_linux_npu.sh – wie build_sd_linux.sh, aber OHNE den Co-Prozessor
# (2. rv32i-Kern/SHA-Offload). Macht LUTs frei, damit die INT8-NPU @0x0200_E000
# in den Linux-SoC passt (Standard-Build ist bei 89% LUT -> Registerfile des
# Hauptkerns nicht mehr platzierbar). Schaltet den 2. Kern per `-DNO_COPROC` im
# Top ab und laesst coproc_soc/coproc/rv32i_core aus der Quellliste.
# Standard-Linux (build_sd_linux.sh / sd_linux.fs) bleibt davon unberuehrt.
# Flashen (ttyUSB1 GESCHLOSSEN!):  openFPGALoader -b tangnano20k sd_linux_npu.fs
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

# Co-Prozessor-Firmware (Schritt 0b) entfaellt: der 2. Kern wird nicht instanziiert.

# OHNE coproc_soc.v coproc.v rv32i_core.v (2. CPU-Kern) gegenueber build_sd_linux.sh.
SRC="soc_sdram_sd_board.v soc_sdlinux_top.v uart2_mmio.v sd_mac.v rv32ima_mmu_core.v clint.v plic.v sdram32.v l1cache.v cdc_sdram.v \
     console_hdmi.v eth_mac.v \
     ws2812_mmio.v onewire_mmio.v quad_mmio.v irnec_mmio.v \
     ../kern_mit_neuraler_CPU/npu_mac.v ../kern_mit_neuraler_CPU/npu_requant.v ../kern_mit_neuraler_CPU/npu_requant_pipe.v ../kern_mit_neuraler_CPU/npu_mmio.v ../kern_mit_neuraler_CPU/npu_soc.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v \
     ../../src/cores/text_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v \
     ../../src/cores/ps2_host.v"

echo "== 1/3  Synthese (NO_COPROC, NPU_DEPTH=32) =="
"$TC/yosys" -q -p "read_verilog -sv -DNO_COPROC -DNPU_DEPTH=32 $SRC; synth_gowin -top soc_sdram_sd_board -json sd_linux_npu.json"
echo "== 2/3  Place & Route (OHNE ioreg_in_iob, Timing-Ziel 45 MHz) =="
set +e
"$TC/nextpnr-himbaechel" --json sd_linux_npu.json --write sd_linux_npu_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_sd_board.cst --freq 45 \
    >pnr_npu.log 2>&1
PNR_RC=$?
set -e
grep -iE "Max frequency|utilisation|LUT4:|DFF:|BSRAM:|rPLL|Hold/min" pnr_npu.log | tail -14
if [ "$PNR_RC" -ne 0 ]; then
    NERR=$(grep -c "^ERROR:" pnr_npu.log || true)
    NHOLD=$(grep -c "^ERROR: Hold/min time violation" pnr_npu.log || true)
    if grep -qi "FAIL at" pnr_npu.log; then echo "ABBRUCH: Setup-Timing verfehlt."; exit 1; fi
    if [ ! -s sd_linux_npu_pnr.json ] || [ "$NHOLD" -eq 0 ] || [ "$NERR" -ne "$NHOLD" ]; then
        echo "ABBRUCH: echter PnR-Fehler (nicht nur Hold-Fehlalarm). Siehe pnr_npu.log:"; tail -20 pnr_npu.log; exit 1
    fi
    echo "HINWEIS: nur $NHOLD Hold-Fehlalarm(e) toleriert, Setup haelt."
fi
echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o sd_linux_npu.fs sd_linux_npu_pnr.json
echo "   Bitstream: sd_linux_npu.fs ($(wc -c < sd_linux_npu.fs) Bytes)"
echo "FERTIG. Flashen (ttyUSB1 schliessen!):  $TC/openFPGALoader -b tangnano20k sd_linux_npu.fs"
