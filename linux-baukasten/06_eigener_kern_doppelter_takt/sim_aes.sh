#!/usr/bin/env bash
# sim_aes.sh – AES-128-Kryptoeinheit selbstpruefend simulieren.
# Baut test_aes.c (nutzt aes_accel ueber MMIO) und prueft gegen FIPS-197/SP800-38A.
# Erwartet "PASS 0x3/0x3".
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== AES-Testfirmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_smp.ld start_main.S test_aes.c -o aes.elf
"$TC/riscv-none-elf-objcopy" -O binary aes.elf aes.bin
python3 -I "$MK/bin2hex.py" aes.bin firmware.hex >/dev/null
echo "   Firmware: $(wc -c < aes.bin) Bytes"

echo "== Sim: Kern + AES-128-Kryptoeinheit + UART =="
"$TC/iverilog" -g2012 -DSIM_UART_TAP -o tbaes.vvp \
    tb_aes.v soc_crypto_top.v rv32ima_mmu_core.v sha256_accel.v aes_accel.v \
    ../../src/cores/sha256.v ../../src/cores/aes128.v ../../src/cores/uart_tx.v
"$TC/vvp" tbaes.vvp 2>/dev/null | grep -vE "Not enough"

rm -f aes.elf aes.bin firmware.hex tbaes.vvp
