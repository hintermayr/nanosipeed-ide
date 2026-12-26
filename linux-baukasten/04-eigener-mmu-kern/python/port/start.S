/* start.S – RISC-V-Startup für MicroPython (bare-metal, M-Mode).
   Wird vom Bootloader an 0x80000000 geladen und angesprungen.
   Stack setzen, .bss nullen (enthält den 2-MB-Python-Heap), main() rufen. */
    .section .text.init
    .global _start
_start:
    la   sp, _estack           /* Stackpointer ans obere SDRAM-Ende */
    la   t0, _sbss             /* .bss nullen */
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  li   a0, 0
    li   a1, 0
    call main                  /* MicroPython starten */
3:  j    3b                    /* main kehrt nicht zurück */
