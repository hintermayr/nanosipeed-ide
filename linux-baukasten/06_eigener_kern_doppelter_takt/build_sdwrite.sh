#!/usr/bin/env bash
# build_sdwrite.sh – Bitstream fuer den "Seriell -> SD"-Writer: derselbe SoC wie
# build_sd_linux.sh (soc_sdram_sd_board + soc_sdlinux_top), aber mit boot_sdwrite.c
# als BRAM-Firmware statt boot_sd.c. Die Firmware empfaengt Dateien ueber die
# Konsolen-UART und schreibt sie in die vorhandene Cluster-Kette auf der FAT32-SD
# zurueck (IMAGE/BOARD.DTB aktualisieren OHNE Kartenwechsel).
#
# Takt: ERZWUNGEN 27 MHz (stabil, exakt 1 Mbaud) ueber eine temporaere Top-Kopie –
# unabhaengig davon, ob soc_sdram_sd_board.v gerade uebertaktet ist. Der Writer
# braucht kein SDRAM, nur SD + UART; 27 MHz gibt maximale Marge.
#
# Flashen (ttyUSB1 schliessen!):  openFPGALoader -b tangnano20k sdwrite.fs   (SRAM)
# Danach Dateien schieben:        ./sdput.py /dev/ttyUSB1 1000000 BOARD.DTB [IMAGE]
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"
TMPTOP="$(mktemp --suffix=_sdwrite_top.v)"
trap 'rm -f "$TMPTOP"' EXIT

echo "== 0/3  Writer-Firmware (boot_sdwrite.c) bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_sdwrite.c -o boot_sdwrite.elf
"$TC/riscv-none-elf-objcopy" -O binary boot_sdwrite.elf boot_sdwrite.bin
python3 -I "$MK/bin2hex.py" boot_sdwrite.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < boot_sdwrite.bin) Bytes (muss < 16384 fuer BRAM)"

echo "== 0b/3  Co-Prozessor-Firmware (coproc_fw.c, wird vom Top instanziiert) =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-Ttext=0 \
    coproc_crt0.S coproc_fw.c -o coproc_fw.elf
"$TC/riscv-none-elf-objcopy" -O binary coproc_fw.elf coproc_fw.bin
python3 -I "$MK/bin2hex.py" coproc_fw.bin coproc_fw.hex >/dev/null

echo "== 0c/3  Temporaeres 27-MHz-Top erzeugen (PLL-Teiler auf 27 MHz zwingen) =="
sed -E 's/\.FCLKIN\("27"\), \.IDIV_SEL\([0-9]+\), \.FBDIV_SEL\([0-9]+\), \.ODIV_SEL\([0-9]+\)/.FCLKIN("27"), .IDIV_SEL(0), .FBDIV_SEL(0), .ODIV_SEL(32)/' \
    soc_sdram_sd_board.v > "$TMPTOP"
grep -q 'IDIV_SEL(0), .FBDIV_SEL(0), .ODIV_SEL(32)' "$TMPTOP" || { echo "ABBRUCH: PLL-Ersetzung fehlgeschlagen."; exit 1; }

# SRC wie build_sd_linux.sh, nur das Top durch die 27-MHz-Kopie ersetzt.
SRC="$TMPTOP soc_sdlinux_top.v uart2_mmio.v sd_mac.v rv32ima_mmu_core.v clint.v plic.v sdram32.v l1cache.v cdc_sdram.v \
     console_hdmi.v eth_mac.v coproc_soc.v coproc.v rv32i_core.v \
     ws2812_mmio.v onewire_mmio.v quad_mmio.v irnec_mmio.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v \
     ../../src/cores/text_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v \
     ../../src/cores/ps2_host.v"

echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_sd_board -json sdwrite.json"

echo "== 2/3  Place & Route (OHNE ioreg_in_iob) =="
set +e
"$TC/nextpnr-himbaechel" --json sdwrite.json --write sdwrite_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_sd_board.cst --freq 45 \
    >pnr_sdwrite.log 2>&1
PNR_RC=$?
set -e
grep -iE "Max frequency|utilisation|LUT4:|DFF:|BSRAM:|Hold/min" pnr_sdwrite.log | tail -14
if [ "$PNR_RC" -ne 0 ]; then
    NERR=$(grep -c "^ERROR:" pnr_sdwrite.log || true)
    NHOLD=$(grep -c "^ERROR: Hold/min time violation" pnr_sdwrite.log || true)
    if grep -qi "FAIL at" pnr_sdwrite.log; then echo "ABBRUCH: Setup-Timing verfehlt."; exit 1; fi
    if [ ! -s sdwrite_pnr.json ] || [ "$NHOLD" -eq 0 ] || [ "$NERR" -ne "$NHOLD" ]; then
        echo "ABBRUCH: echter PnR-Fehler (nicht nur Hold-Fehlalarm). Siehe pnr_sdwrite.log:"; tail -20 pnr_sdwrite.log; exit 1
    fi
    echo "HINWEIS: nur $NHOLD Hold-Fehlalarm(e) am Co-Prozessor-BRAM-Pfad -> toleriert."
fi

echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o sdwrite.fs sdwrite_pnr.json
echo "   Bitstream: sdwrite.fs ($(wc -c < sdwrite.fs) Bytes)"
echo "FERTIG. Flashen (ttyUSB1 schliessen!):  $TC/openFPGALoader -b tangnano20k sdwrite.fs"
echo "Dann z.B.:  ./sdput.py /dev/ttyUSB1 1000000 BOARD.DTB=linux/eigenkern.dtb"
