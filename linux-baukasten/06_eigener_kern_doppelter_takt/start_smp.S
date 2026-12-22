/* start_smp.S – Multicore-Startup. BEIDE Harts starten bei _start (PC=0).
   Jeder setzt seinen EIGENEN Stack anhand mhartid (8 KiB je Hart):
       sp = _stack_top - hartid * 0x2000
   Nur Hart 0 nullt den BSS-Bereich (Hart 1 wartet in main() auf das
   .data-Flag g_ready, das Hart 0 NACH dem BSS-Nullen setzt). main() bekommt
   die Hart-ID in a0. */
    .section .text.init
    .global _start
_start:
    csrr a0, mhartid
    la   sp, _stack_top
    slli t3, a0, 13          /* hartid * 8 KiB */
    sub  sp, sp, t3
    bnez a0, callmain        /* Hart != 0 ueberspringt BSS-Nullen */
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, callmain
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
callmain:
    call main                /* a0 = hartid */
2:  j 2b
