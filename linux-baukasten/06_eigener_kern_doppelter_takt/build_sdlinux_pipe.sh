#!/usr/bin/env bash
# build_sdlinux_pipe.sh – Linux-SoC-Bitstream MIT dem Pipeline-Kern statt des
# Multi-Cycle-Kerns. Identisch zu 04-eigener-mmu-kern/build_sd_linux.sh, aber die
# CPU ist (Pipeline-Kern + Ein-Port-Bus-Adapter) via Drop-in `soc_pipe_coreswap.v`
# (Modul heisst `rv32ima_mmu_core` -> KEIN Edit am produktiven Top noetig).
#
# WICHTIG – CPU-TAKT: der Pipeline-Kern schliesst im Full-SoC bei ~44,4 MHz
# (Limiter: dTLB-Lookup, s. NOTES-fmax-pipeline.md). Daher Timing-Ziel 44 MHz und
# die rPLL in soc_sdram_sd_board MUSS den CPU-Takt auf <=44 MHz stellen (sonst
# Setup-Verletzung -> Fehlfunktion). Entweder (a) PLL auf ~44 MHz, oder (b) zuerst
# den dTLB-Pfad optimieren (dann 48 MHz moeglich). Der SDRAM-Takt bleibt wie gehabt.
set -euo pipefail
D04="$(cd "$(dirname "$0")/../04-eigener-mmu-kern" && pwd)"
D06="$(cd "$(dirname "$0")" && pwd)"
cd "$D04"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"
DEVICE="GW2AR-LV18QN88C8/I7"; FAMILY="GW2A-18C"
FREQ="${FREQ:-44}"   # CPU-Timing-Ziel (Pipeline-Kern schliesst ~44,4 MHz)

echo "== 0/3  Boot- + Co-Prozessor-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_sd.c -o boot_sd.elf
"$TC/riscv-none-elf-objcopy" -O binary boot_sd.elf boot_sd.bin
python3 -I "$MK/bin2hex.py" boot_sd.bin firmware.hex >/dev/null
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-Ttext=0 coproc_crt0.S coproc_fw.c -o coproc_fw.elf
"$TC/riscv-none-elf-objcopy" -O binary coproc_fw.elf coproc_fw.bin
python3 -I "$MK/bin2hex.py" coproc_fw.bin coproc_fw.hex >/dev/null

# SRC wie build_sd_linux.sh, aber: Board-Top = _pipe (CPU-PLL 43,875 MHz) und
# rv32ima_mmu_core.v ERSETZT durch den Pipeline-Drop-in (soc_pipe_coreswap.v):
SRC="$D06/soc_sdram_sd_board_pipe.v soc_sdlinux_top.v uart2_mmio.v sd_mac.v \
     $D06/soc_pipe_coreswap.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v \
     clint.v plic.v sdram32.v l1cache.v cdc_sdram.v \
     console_hdmi.v eth_mac.v coproc_soc.v coproc.v rv32i_core.v \
     ws2812_mmio.v onewire_mmio.v quad_mmio.v irnec_mmio.v \
     ../kern_mit_neuraler_CPU/npu_mac.v ../kern_mit_neuraler_CPU/npu_requant.v ../kern_mit_neuraler_CPU/npu_mmio.v ../kern_mit_neuraler_CPU/npu_soc.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v \
     ../../src/cores/text_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v \
     ../../src/cores/ps2_host.v"

echo "== 1/3  Synthese (Pipeline-Kern, Board-Top _pipe @43,875 MHz CPU) =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_sd_board_pipe -json sdlinux_pipe.json"
echo "== 2/3  Place & Route (Ziel ${FREQ} MHz CPU; Coproc-HOLD-Fehlalarme toleriert) =="
set +e
# .cst bindet Port-NAMEN -> soc_sdram_sd_board.cst passt (gleiche Ports wie _pipe).
"$TC/nextpnr-himbaechel" --json sdlinux_pipe.json --write sdlinux_pipe_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_sd_board.cst --freq "$FREQ" \
    >pnr_pipe.log 2>&1
PNR_RC=$?; set -e
grep -iE "Max frequency|utilisation|Hold/min" pnr_pipe.log | tail -12
if [ "$PNR_RC" -ne 0 ]; then
    NERR=$(grep -c "^ERROR:" pnr_pipe.log || true)
    NHOLD=$(grep -c "^ERROR: Hold/min time violation" pnr_pipe.log || true)
    if grep -qi "FAIL at" pnr_pipe.log; then echo "ABBRUCH: Setup-Timing verfehlt (CPU-Takt zu hoch?)."; exit 1; fi
    if [ ! -s sdlinux_pipe_pnr.json ] || [ "$NHOLD" -eq 0 ] || [ "$NERR" -ne "$NHOLD" ]; then
        echo "ABBRUCH: echter PnR-Fehler. Siehe pnr_pipe.log:"; tail -20 pnr_pipe.log; exit 1
    fi
    echo "HINWEIS: nur Coproc-BRAM-HOLD-Fehlalarme -> toleriert, Setup haelt."
fi
echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o sdlinux_pipe.fs sdlinux_pipe_pnr.json
echo "   Bitstream: sdlinux_pipe.fs ($(wc -c < sdlinux_pipe.fs) Bytes)  CPU=43,875 MHz, SDRAM=36 MHz"
echo "WICHTIG vor dem Boot: BOARD.DTB auf der SD-Karte braucht timebase-/clock-frequency=43875000!"
echo "Flashen (ttyUSB1 schliessen!):  $TC/openFPGALoader -b tangnano20k sdlinux_pipe.fs"
echo "Konsole (Baud = 43875000/27 = 1625000):  picocom -b 1625000 /dev/ttyUSB1"
