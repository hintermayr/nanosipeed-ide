#!/usr/bin/env bash
# sim_uart2.sh - iverilog-Sim der zweiten UART (uart2_mmio) im Loopback.
set -e
cd "$(dirname "$0")"
export PATH="$HOME/oss-cad-suite/bin:$PATH"
OUT=/tmp/claude-1000/s/401590512613/scratchpad/uart2_sim
mkdir -p "$(dirname "$OUT")"
iverilog -g2012 -o "$OUT" \
    tb_uart2.v uart2_mmio.v \
    ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v
vvp "$OUT"
