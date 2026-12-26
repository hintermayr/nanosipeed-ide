#!/usr/bin/env bash
# sim_crypto.sh – SHA-256-Kryptoeinheit selbstpruefend simulieren.
# Baut test_sha.c (nutzt sha256_accel ueber MMIO) und prueft gegen NIST-Vektoren.
# Erwartet "PASS 0x3/0x3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Krypto-Testfirmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_main.S test_sha.c -o sha.elf
"$TC/riscv-none-elf-objcopy" -O binary sha.elf sha.bin
python3 -I "$MK/bin2hex.py" sha.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < sha.bin) Bytes"

echo "== Sim: Kern + SHA-256-Kryptoeinheit + UART =="
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbcr.vvp \
    tb_crypto.v soc_crypto_top.v rv32ima_mmu_core.v sha256_accel.v aes_accel.v \
    ../../src/cores/sha256.v ../../src/cores/aes128.v ../../src/cores/uart_tx.v
"$TC/vvp" tbcr.vvp 2>/dev/null | grep -vE "Not enough"

rm -f sha.elf sha.bin firmware.hex tbcr.vvp
