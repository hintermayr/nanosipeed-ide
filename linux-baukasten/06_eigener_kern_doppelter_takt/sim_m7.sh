#!/usr/bin/env bash
# sim_m7.sh – verifiziert den eigenen SDRAM-Controller (M7) funktional gegen ein
# SDR-SDRAM-Verhaltensmodell: Init, Schreiben/Rücklesen über Bänke/Zeilen/
# Spalten, Überschreiben, mit laufendem Auto-Refresh. Erwartet "PASS".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
"$TC/iverilog" -g2012 -o tb7.vvp tb_m7.v sdram.v sdram_model.v
"$TC/vvp" tb7.vvp
