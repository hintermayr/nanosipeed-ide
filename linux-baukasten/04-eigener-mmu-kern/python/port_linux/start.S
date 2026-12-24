/* start.S - RV32 Linux-Userspace-Startup fuer MicroPython.
   Der Kernel laedt das statische ELF, setzt sp (argc/argv/envp liegen oben auf
   dem Stack) und springt _start an. .bss wird vom ELF-Loader nullgefuellt, also
   hier NICHT noetig. Wir rufen nur main() und beenden mit exit_group. */
    .section .text._start
    .global _start
_start:
    /* gp (global pointer) setzen: das Standard-Linkerskript relaxt Daten-Zugriffe
       auf gp-relativ. Ohne gesetztes gp landen .sdata/.sbss/Tabellen-Zugriffe an
       falschen Adressen -> Absturz. norelax, damit 'la gp' nicht selbst gp nutzt. */
.option push
.option norelax
    la   gp, __global_pointer$
.option pop
    /* argc/argv vom Stack holen: der Kernel legt bei _start sp auf argc, danach
       folgen argv[0..argc-1], NULL, envp... (32-bit, 4 Byte je Eintrag). main()
       erwartet (int argc, char**argv). */
    lw   a0, 0(sp)             /* a0 = argc           */
    addi a1, sp, 4             /* a1 = &argv[0]        */
    call main                  /* MicroPython starten (kehrt i.d.R. nicht zurueck) */
    /* falls main doch zurueckkehrt: exit_group(a0) */
    li   a7, 94                /* __NR_exit_group */
    ecall
1:  j    1b
