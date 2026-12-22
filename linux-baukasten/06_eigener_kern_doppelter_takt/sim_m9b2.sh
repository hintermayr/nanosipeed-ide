#!/usr/bin/env bash
# sim_m9b2.sh – M9b.2: integrierter SoC-Top mit nativem 32-Bit-SDRAM (sdram32.v,
# für den echten GW2AR-Die). Gleiche Boot-Firmware wie M9a (test_m9soc.c), aber
# ohne 32↔16-Brücke: byte-genaue Schreibzugriffe laufen über DQM. Erwartet
# "PASS 11/11" und den Sentinel.
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
MK="../01-minikernel"

echo "== Boot-Firmware bauen =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_m9.ld start_main.S test_m9soc.c -o m9b2.elf
"$TC/riscv-none-elf-objcopy" -O binary m9b2.elf m9b2.bin
python3 -I "$MK/bin2hex.py" m9b2.bin firmware.hex >/dev/null

echo "== Sim: SoC-Top + nativer 32-Bit-SDRAM =="
"$TC/iverilog" -g2012 -o tb9b2.vvp tb_soc_linux32.v soc_linux_top32.v rv32ima_mmu_core.v \
    clint.v plic.v sdram32.v sdram32_model.v \
    ../../src/cores/uart_tx.v ../../src/cores/uart_rx.v
"$TC/vvp" tb9b2.vvp 2>/dev/null | grep -v "Not enough"

rm -f firmware.hex m9b2.elf m9b2.bin tb9b2.vvp
