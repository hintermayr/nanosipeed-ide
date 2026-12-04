/* start.S – Reset-Einstieg für den Mini-Kernel auf PicoRV32 (RV32I).
   Setzt den Stackpointer, nullt .bss und ruft kmain() auf. */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    /* .bss nullen (firmware.hex lädt nur initialisierte Abschnitte) */
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call kmain
3:  j    3b        /* kmain kehrt nie zurück */
