#!/usr/bin/env bash
# sim_trng.sh - Interface-Simulation des TRNG (Entropie-Rundherum, NICHT die Qualitaet).
# tb_trng.v definiert `SIM und wird ZUERST uebergeben, damit trng.v den LFSR-Ersatz
# statt des (im Simulator haengenden) Ring-Oszillators nimmt.
set -euo pipefail
cd "$(dirname "$0")"
OSS="${OSS:-$HOME/oss-cad-suite}"
export PATH="$OSS/bin:$PATH"
iverilog -g2012 -o /tmp/trng.vvp tb_trng.v trng.v
vvp /tmp/trng.vvp
