/* test_mmu_irq.c – testet board-unabhaengig den NIE geprueften Pfad:
   Wird ein M-Timer-Interrupt genommen, waehrend der Hart in S-Mode mit AKTIVEM
   Paging (satp.MODE=1) laeuft?  (M8/M9b.4 testeten S-Mode nur BARE.)
   Wenn NEIN -> genau das erklaert, warum der Watchdog den Linux-Kernel (Paging an)
   nicht fangen kann. Harness: tb_m8.v (Kern + CLINT + RAM512K + UART). "PASS n/n".
   Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

#define MTIME    0x0201BFF8u
#define MTIMECMP 0x02014000u

/* savearea: 0=t1(0) 1=t2(4) cause(12) mepc(16) mstatus(20) cont(32) counter(40) */
volatile unsigned savearea[16];
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); ph(total); } }while(0)

extern void m_handler(void);
extern void s_entry(void);
extern void cont(void);

unsigned root[1024] __attribute__((aligned(4096)));
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))

__asm__(
".globl m_handler\n"
"m_handler:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n  sw t2, 4(t0)\n"
"  csrr t1, mcause\n"
"  bltz t1, m_int\n"                 /* Interrupt (mcause<0) -> aufzeichnen + cont */
"  li   t2, 9\n  beq t1, t2, m_esc\n"
"  csrr t2, mepc\n addi t2,t2,4\n csrw mepc,t2\n"   /* Fault: ueberspringen */
"  lw t1,0(t0)\n lw t2,4(t0)\n csrrw t0,mscratch,t0\n mret\n"
"m_int:\n"
"  sw t1, 12(t0)\n"                  /* mcause (mit Interrupt-Bit) */
"  csrr t2, mepc\n     sw t2, 16(t0)\n"
"  csrr t2, mstatus\n  sw t2, 20(t0)\n"
"m_esc:\n"
"  lw t2, 32(t0)\n  lw t1, 0(t0)\n  csrrw t0, mscratch, t0\n  jr t2\n"
);

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

void s_entry(void){
    /* Endlosschleife in S-Mode unter Paging; der M-Timer soll hier hineinfeuern. */
    for(;;){ savearea[10]++; }
}

void cont(void){
    CHK((savearea[3] & 0x80000000u) != 0u);          /* war ein Interrupt */
    CHK((savearea[3] & 0xffu) == 7u);                 /* M-Timer (cause 7) */
    CHK(((savearea[5] >> 11) & 3u) == 1u);            /* MPP=S: wir waren in S-Mode */
    CHK(savearea[10] != 0u);                          /* S-Schleife lief wirklich */
    ps("cause="); ph(savearea[3]); ps(" mepc="); ph(savearea[4]);
    ps(" mstatus="); ph(savearea[5]); ps(" cnt="); ph(savearea[10]); pc('\n');
    ps("PASS "); ph(pass); pc('/'); ph(total); pc('\n');
    for(;;){}
}

void main(void){
    int i; unsigned ms;
    ps("MMU-IRQ\n");
    for (i=0;i<1024;i++) root[i]=0;
    root[0] = LEAF(0x00000000u, 1u|2u|4u|8u|64u|128u);   /* Identity 0..4MB RWX A D */

    CSRW(mtvec, (unsigned)&m_handler);
    CSRW(mscratch, (unsigned)savearea);
    savearea[8] = (unsigned)&cont;

    /* M-Timer scharf: in ~3000 Takten (kurz genug fuer die Sim) */
    { volatile unsigned *mt=(volatile unsigned*)MTIME;
      volatile unsigned *mc=(volatile unsigned*)MTIMECMP;
      unsigned now=mt[0];
      mc[1]=0xFFFFFFFFu; mc[0]=now+3000u; mc[1]=0;
      __asm__ volatile("csrs mie,%0"::"r"(0x80u)); }     /* MTIE */

    CSRW(satp, (1u<<31) | (((unsigned)root)>>12));        /* Sv32 AN */
    __asm__ volatile("sfence.vma");

    ms = CSRR(mstatus); ms = (ms & ~0x1800u) | 0x0800u;   /* MPP=S */
    CSRW(mstatus, ms);
    CSRW(mepc, (unsigned)&s_entry);
    __asm__ volatile("mret");                              /* -> S-Mode (Paging an) */
    for(;;){}
}
