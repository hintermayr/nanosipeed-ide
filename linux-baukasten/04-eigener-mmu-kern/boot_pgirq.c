/* boot_pgirq.c – entscheidender Silizium-Test: feuert der M-Timer-IRQ, waehrend der
   Hart in S-Mode mit AKTIVEM Paging (satp) laeuft? (In Sim bewiesen JA; am Board
   bisher nur BARE getestet.) Wenn JA -> der stumme Linux-Kernel ist FESTGEFAHREN
   (Wedge). Wenn NEIN -> Silizium-Bug beim Interrupt unter Paging.
   M-Phase druckt 'M'+'!MP=3', dann Paging an + S-Mode -> erwartet 's'+'!MP=1'. */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
static inline void putc_(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){} *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void ps(const char*s){ while(*s) putc_(*s++); }

#define MTIME    0x0201BFF8u
#define MTIMECMP 0x02014000u
#define STEP     8000000u

volatile unsigned mctx[20];
unsigned m_stack[512];
unsigned root[1024] __attribute__((aligned(4096)));

static void rearm(void){
    volatile unsigned *mt=(volatile unsigned*)MTIME;
    volatile unsigned *mc=(volatile unsigned*)MTIMECMP;
    unsigned now=mt[0]; mc[1]=0xFFFFFFFFu; mc[0]=now+STEP; mc[1]=0;
}
void m_irq(void){
    unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
    putc_('!'); putc_('M'); putc_('P'); putc_('='); putc_('0'+((ms>>11)&3u));
    rearm();
}
void m_sync(void){
    unsigned c,e; __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    ps("\r\n[SYNC c="); putc_('0'+(c&7u)); ps("]\r\n"); for(;;){}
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

static void s_forever(void){
    volatile unsigned *mt=(volatile unsigned*)MTIME;
    for(;;){ unsigned t=mt[0]; while((mt[0]-t)<6000000u){} putc_('s'); }
}
static void mdly(unsigned ticks){
    volatile unsigned *mt=(volatile unsigned*)MTIME; unsigned t=mt[0];
    while((mt[0]-t)<ticks){}
}

void main(void){
    ps("\r\n== M-Timer unter PAGING (Silizium) ==\r\n");
    CSRW(mscratch,(unsigned)mctx); CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0); CSRW(medeleg,0);
    /* Identity-Megapage 0..4MB (deckt Code/Stack/mctx/UART-Zugriff? UART ist MMIO
       bei 0x0200_0008 -> NICHT in 0..4MB! Also zweite Megapage fuer 0x0200_0000). */
    for(int i=0;i<1024;i++) root[i]=0;
    root[0] = (0u<<10)|0xCFu;              /* VA 0..4MB -> PA 0..4MB, V R W X A D */
    root[1] = ((0x00400000u>>12)<<10)|0xCFu;/* VA 4..8MB identity (Reserve) */
    /* MMIO 0x02000000: VPN1 = 0x02000000>>22 = 8 -> root[8] Megapage auf 0x02000000 */
    root[8] = ((0x02000000u>>12)<<10)|0xCFu;
    root[0x80] = ((0x02000000u>>12)<<10)|0xCFu; /* Sicherheit: 0x20000000-Bereich nicht noetig */

    rearm();
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));
    __asm__ volatile("csrs mstatus,%0"::"r"(0x8u));   /* M-mode MIE fuer M-Phase */
    ps("M-Phase (bare): erwarte M + !MP=3\r\n");
    for(unsigned i=0;i<24;i++){ mdly(5000000u); putc_('M'); }

    ps("\r\n>>> Paging AN + S-Mode: erwarte s + !MP=1 (feuert M-Timer unter Paging?) <<<\r\n");
    CSRW(satp, (1u<<31)|(((unsigned)root)>>12));
    __asm__ volatile("sfence.vma");
    { unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
      ms=(ms&~0x1800u)|0x0800u; __asm__ volatile("csrw mstatus,%0"::"r"(ms)); }
    CSRW(mepc,(unsigned)&s_forever);
    __asm__ volatile("mret");
    for(;;){}
}
