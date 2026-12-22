/* boot_wdtest.c – KONTINUIERLICHER Test des M-Timer-Interrupts auf dem Board.
   Laeuft endlos, damit jederzeit einfangbar. Hauptschleife druckt '.', der
   M-Timer-IRQ-Handler druckt '!' und re-armt. Phase 2: springt nach S-Mode und
   prueft, ob der M-Timer AUCH in S-Mode feuert ('S' aus S-Mode via ecall-Marker).
   Beweist, ob der M-Timer-Interrupt-Pfad auf echtem Silizium funktioniert. */

#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
static inline void putc_(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){} *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void ps(const char*s){ while(*s) putc_(*s++); }
static void ph(unsigned v){ int i; putc_('0'); putc_('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; putc_(d<10?'0'+d:'A'+d-10); } }

#define MTIMECMP 0x02014000u
#define MTIME    0x0201BFF8u
#define STEP     8000000u      /* ~0,3s bei 27 MHz */

volatile unsigned mctx[20];
unsigned m_stack[512];
volatile unsigned fires=0;

static void rearm(void){
    volatile unsigned *mt=(volatile unsigned*)MTIME;
    volatile unsigned *mc=(volatile unsigned*)MTIMECMP;
    unsigned now=mt[0];
    mc[1]=0xFFFFFFFFu; mc[0]=now+STEP; mc[1]=0;
}
void m_irq(void){            /* vom Trap-Trampolin bei M-Timer gerufen */
    unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
    putc_('!'); putc_('M'); putc_('P'); putc_('='); putc_('0'+((ms>>11)&3u)); /* MPP: 0=U 1=S 3=M */
    fires++; rearm();
}
void m_sync(void){           /* unerwarteter synchroner M-Trap */
    unsigned c,e; __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    ps("\r\n[SYNC] mcause="); ph(c); ps(" mepc="); ph(e); ps("\r\n");
    for(;;){}
}
__asm__(
".globl m_trap\n""m_trap:\n"
"  csrrw t0, mscratch, t0\n"
"  sw ra,0(t0)\n sw t1,4(t0)\n sw t2,8(t0)\n sw a0,12(t0)\n sw a1,16(t0)\n"
"  sw a2,20(t0)\n sw a3,24(t0)\n sw a4,28(t0)\n sw a5,32(t0)\n sw a6,36(t0)\n"
"  sw a7,40(t0)\n sw sp,64(t0)\n"
"  csrr t1, mscratch\n sw t1,60(t0)\n csrw mscratch, t0\n"
"  csrr t1, mcause\n bgez t1, 1f\n"
"  andi t1, t1, 0xff\n li t2, 7\n bne t1, t2, 2f\n"
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n call m_irq\n j 2f\n"
"1:\n  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n call m_sync\n"
"2:\n  la t0, mctx\n"
"  lw ra,0(t0)\n lw t1,4(t0)\n lw t2,8(t0)\n lw a0,12(t0)\n lw a1,16(t0)\n"
"  lw a2,20(t0)\n lw a3,24(t0)\n lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n"
"  lw a7,40(t0)\n lw sp,64(t0)\n lw t0,60(t0)\n mret\n");
extern void m_trap(void);
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

/* S-Mode-Schleife: druckt selbst 's' (MMIO geht in S-Mode bare) -> beweist, dass
   S-Mode laeuft. Feuert der M-Timer hier, mischt der Handler '!' dazwischen. */
static void s_forever(void){
    volatile unsigned *mt=(volatile unsigned*)MTIME;
    for(;;){ unsigned t=mt[0]; while((mt[0]-t)<6000000u){} putc_('s'); }
}

static void mdly(unsigned ticks){
    volatile unsigned *mt=(volatile unsigned*)MTIME; unsigned t=mt[0];
    while((mt[0]-t)<ticks){}
}
void main(void){
    volatile unsigned *mt=(volatile unsigned*)MTIME;
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0); CSRW(medeleg,0);
    rearm();
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));          /* MTIE */
    __asm__ volatile("csrs mstatus,%0"::"r"(0x8u));       /* M-mode MIE=1 (nur fuer M-Phase) */
    /* M-Phase ~8s: 'M'-Herzschlag; M-Timer-IRQ mischt '!MP=3' dazwischen.
       Lang genug, dass ich den Port oeffnen und den Uebergang live sehen kann. */
    for(unsigned i=0;i<40;i++){ mdly(5000000u); putc_('M'); }
    ps("\r\n>>> JETZT nach S-Mode (erwarte 's' + bei funktionierendem S-IRQ '!MP=1') <<<\r\n");
    { unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
      ms=(ms&~0x1800u)|0x0800u;                           /* MPP=S */
      __asm__ volatile("csrw mstatus,%0"::"r"(ms)); }
    CSRW(mepc,(unsigned)&s_forever);
    __asm__ volatile("mret");
    for(;;){}
}
