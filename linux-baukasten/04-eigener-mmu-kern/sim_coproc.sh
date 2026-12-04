#!/usr/bin/env bash
# sim_coproc.sh - baut die Co-Prozessor-Firmware und laeuft den Selbsttest
# (zweiter rv32i-Kern + Mailbox) in Icarus Verilog.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Co-Prozessor-Firmware bauen (rv32i, freistehend, SHA-256 in C) =="
"$TC/riscv-none-elf-gcc" -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-Ttext=0 \
    -o coproc_fw.elf coproc_crt0.S coproc_fw.c
"$TC/riscv-none-elf-objcopy" -O binary coproc_fw.elf coproc_fw.bin
python3 -I "$MK/bin2hex.py" coproc_fw.bin coproc_fw.hex >/dev/null
echo "   Firmware: $(wc -c < coproc_fw.bin) Bytes"

echo "== Simulation =="
"$TC/iverilog" -g2012 -o /tmp/coproc_sim.vvp tb_coproc.v coproc.v rv32i_core.v
"$TC/vvp" /tmp/coproc_sim.vvp
