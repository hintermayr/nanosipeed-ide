#!/usr/bin/env bash
# build_testcard.sh - Bitstream fuer das HDMI-Diagnose-Testbild (hdmi_testcard).
# Reines Video ueber denselben Pfad wie die Textkonsole (PLL/TMDS/oser10x).
# Flashen (ttyUSB1 egal, keine UART noetig):
#   ~/oss-cad-suite/bin/openFPGALoader -b tangnano20k hdmi_testcard.fs
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"

SRC="hdmi_testcard.v testcard_gen.v ../../src/cores/tmds_encoder.v ../../src/cores/oser10x.v"

echo "== 1/3  Synthese =="
"$TC/yosys" -q -p "read_verilog -sv $SRC; synth_gowin -top hdmi_testcard -json testcard.json"

echo "== 2/3  Place & Route =="
"$TC/nextpnr-himbaechel" --json testcard.json --write testcard_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=hdmi_testcard.cst

echo "== 3/3  Bitstream packen =="
"$TC/gowin_pack" -d "$FAMILY" -o hdmi_testcard.fs testcard_pnr.json
echo "FERTIG -> hdmi_testcard.fs"
