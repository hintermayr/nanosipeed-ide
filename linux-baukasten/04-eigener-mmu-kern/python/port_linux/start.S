/* start.S - RV32 Linux-Userspace-Startup fuer MicroPython.
   Der Kernel laedt das statische ELF, setzt sp (argc/argv/envp liegen oben auf
   dem Stack) und springt _start an. .bss wird vom ELF-Loader nullgefuellt, also
   hier NICHT noetig. Wir rufen nur main() und beenden mit exit_group. */
    .section .text._start
    .global _start
_start:
    mv   a0, zero              /* argc/argv interessieren uns nicht */
    mv   a1, zero
    call main                  /* MicroPython starten (kehrt i.d.R. nicht zurueck) */
    /* falls main doch zurueckkehrt: exit_group(a0) */
    li   a7, 94                /* __NR_exit_group */
    ecall
1:  j    1b
