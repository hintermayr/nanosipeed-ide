#!/usr/bin/env bash
# measure_fmax_pipe.sh – reiner Fmax-Messlauf des VOLLEN Linux-SoC mit Pipeline-Kern.
# Synthese + Place&Route (KEIN gowin_pack), Timing-Ziel bewusst hoch (Default 70 MHz),
# damit nextpnr den echten gerouteten clk_cpu-Fmax ausreizt und in der
# "Max frequency for clock"-Zeile meldet. Nutzt vorhandene firmware.hex/coproc_fw.hex.
#
# ACHTUNG (2026-12-22): soc_sdlinux_top bindet jetzt die NPU ein, daher sind unten die
# npu_*-Quellen im SRC (sonst Elaboration-Fehler "Unknown module npu_soc"). MIT echter NPU
# + Forwarding-Kern placed der Full-SoC NICHT mehr (LUT4 93 %, RAM16SDP4 83 %, dtlb_tag
# findet keinen Platz). Um die REINE Forwarding-Fmax NPU-frei zu messen (vergleichbar zur
# 50,21-MHz-Baseline), mit leerem npu_soc-Stub bauen -> siehe NOTES-forwarding.md
# (Messung ergab clk_cpu 38,47 MHz). NPU vs. Forwarding ist ein Board-Flächen-Konflikt.
set -euo pipefail
D04="$(cd "$(dirname "$0")/../04-eigener-mmu-kern" && pwd)"
D06="$(cd "$(dirname "$0")" && pwd)"
cd "$D04"
TC="${TC:-$HOME/oss-cad-suite/bin}"
DEVICE="GW2AR-LV18QN88C8/I7"; FAMILY="GW2A-18C"
FREQ="${FREQ:-70}"             # hohes Ziel -> Router reizt den echten Fmax aus
LOG="${LOG:-pnr_pipe_meas.log}"

SRC="$D06/soc_sdram_sd_board_pipe.v soc_sdlinux_top.v uart2_mmio.v sd_mac.v \
     $D06/soc_pipe_coreswap.v $D06/rv32ima_mmu_pipe.v $D06/soc_pipe_busadapter.v \
     ../kern_mit_neuraler_CPU/npu_soc.v ../kern_mit_neuraler_CPU/npu_mmio.v \
     ../kern_mit_neuraler_CPU/npu_mac.v ../kern_mit_neuraler_CPU/npu_requant.v \
     clint.v plic.v sdram32.v l1cache.v cdc_sdram.v \
     console_hdmi.v eth_mac.v coproc_soc.v coproc.v rv32i_core.v \
     ws2812_mmio.v onewire_mmio.v quad_mmio.v irnec_mmio.v \
     ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v ../../src/cores/sd_spi.v \
     ../../src/cores/text_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v \
     ../../src/cores/ps2_host.v"

echo "== Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top soc_sdram_sd_board_pipe -json sdlinux_meas.json"
echo "== Place & Route (Ziel ${FREQ} MHz) -> $LOG =="
set +e
"$TC/nextpnr-himbaechel" --json sdlinux_meas.json --write sdlinux_meas_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=soc_sdram_sd_board.cst --freq "$FREQ" \
    >"$LOG" 2>&1
set -e
echo "---- gerouteter Fmax (maßgeblich: clk_cpu) ----"
grep -iE "Max frequency for clock" "$LOG"
