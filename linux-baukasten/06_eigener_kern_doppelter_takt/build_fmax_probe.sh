#!/usr/bin/env bash
# build_fmax_probe.sh – misst den gerouteten Fmax von rv32i_pipe ISOLIERT.
# Nur Synthese + Place&Route + Timing-Report (kein Bitstream).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
DEVICE="GW2AR-LV18QN88C8/I7"
FAMILY="GW2A-18C"
TARGET="${1:-150}"   # Timing-Ziel in MHz (Report zeigt den echten Fmax unabhaengig davon)

echo "== Synthese (yosys synth_gowin) =="
"$TC/yosys" -q -p "read_verilog -sv rv32i_pipe.v fmax_probe.v; synth_gowin -top fmax_probe -json fmax_probe.json" 2>&1 | tail -5

echo "== Place & Route (nextpnr-himbaechel, Ziel ${TARGET} MHz) =="
"$TC/nextpnr-himbaechel" --json fmax_probe.json --write fmax_probe_pnr.json \
    --device "$DEVICE" --vopt family="$FAMILY" --vopt cst=fmax_probe.cst \
    --freq "$TARGET" 2>&1 | tee pnr_probe.log | grep -iE "Max frequency|Device utilisation|Info: Logic|LUT4|DFF|ALU|Warning: unconstrained" | tail -25

echo
echo "== ERGEBNIS =="
grep -E "Max frequency for clock" pnr_probe.log | tail -4
