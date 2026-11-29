#!/usr/bin/env bash
# sim_ecat.sh – EtherCAT-ESC-Grundgeruest selbstpruefend simulieren. Erwartet "ECAT PASS 3/3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
"$TC/iverilog" -g2012 -o tbecat.vvp tb_ecat.v ../../src/cores/ecat_esc.v
"$TC/vvp" tbecat.vvp 2>/dev/null
rm -f tbecat.vvp
