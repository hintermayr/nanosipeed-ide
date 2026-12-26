/* init.c – winziges statisches /init für das initramfs (OHNE libc).
   Rohe Linux-RISC-V-Syscalls per ecall (asm-generic unistd: write=64, read=63,
   exit_group=94, nanosleep=101). Als statisches ELF gebaut mit riscv-none-elf-gcc
   -nostdlib; wenige KB -> passt problemlos neben den Kernel in 8 MB RAM.
   Gibt eine Lebenszeichen-Meldung über die (SBI-)Konsole aus und läuft dann
   weiter (init darf nicht enden, sonst paniced der Kernel). */

static long sys3(long n, long a, long b, long c){
    register long r7 __asm__("a7")=n;
    register long r0 __asm__("a0")=a;
    register long r1 __asm__("a1")=b;
    register long r2 __asm__("a2")=c;
    __asm__ volatile("ecall":"+r"(r0):"r"(r1),"r"(r2),"r"(r7):"memory");
    return r0;
}
static unsigned slen(const char*s){ unsigned n=0; while(s[n]) n++; return n; }
static void put(const char*s){ sys3(64, 1, (long)s, slen(s)); }   /* write(1,s,len) */

void _start(void){
    put("\n");
    put("========================================\n");
    put("  Eigener RISC-V (RV32IMA+Sv32) bootet\n");
    put("  Linux -> /init laeuft im User-Mode!\n");
    put("========================================\n");

    /* Heartbeat: alle ~2 s ein Punkt, damit man sieht, dass es lebt. */
    struct { long sec; long nsec; } ts = { 2, 0 };
    for(;;){
        sys3(101, (long)&ts, 0, 0);   /* clock_nanosleep/nanosleep(&ts) */
        put(".");
    }
}
