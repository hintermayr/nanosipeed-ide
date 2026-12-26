/* test_m8.c – Mini-SBI (M-Mode-Runtime) auf dem eigenen RISC-V-SoC (M8).
   Weist denselben Mechanismus wie OpenSBI nach: eine M-Mode-Firmware stellt die
   SBI-Schnittstelle bereit (ecall aus S-Mode) und reicht Interrupts an S weiter.
   Ablauf: M-Mode richtet Trap-Handler + Delegation ein und springt per mret nach
   S-Mode. Der S-Mode-"Kernel" gibt über SBI-Konsole aus (S->M ecall -> UART) und
   stellt per SBI set_timer einen Timer; der Maschinen-Timer-IRQ wird von der
   Mini-SBI als SUPERVISOR-Timer-IRQ an S weitergereicht. Erwartete UART-Ausgabe
   endet mit Sentinel '$'. Einstieg main() (M-Mode). */

#define UART 0x02000008u
#define CLINT_MTIMECMP 0x02014000u
#define CLINT_MTIME_LO (*(volatile unsigned*)0x0201BFF8u)

extern void m_trap(void);
extern void s_trap(void);
extern void skernel(void);

volatile unsigned savearea[8];        /* mscratch-Rettung: [0]=t1 [1]=t2 */
volatile unsigned s_timer_hit = 0;

/* ---- Mini-SBI M-Mode-Trap-Handler (Asm) ----
   Exception ecall-from-S (9): SBI-Dispatch über a7 (1=putchar, 0=set_timer).
   Interrupt Maschinen-Timer (7): MTIE aus + mip.STIP setzen -> Supervisor-Timer. */
__asm__(
".globl m_trap\n"
"m_trap:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n  sw t2, 4(t0)\n"
"  csrr t1, mcause\n"
"  bltz t1, m_irq\n"                 /* mcause<0 => Interrupt */
"  li t2, 1\n  beq a7, t2, m_putc\n" /* SBI console putchar */
"  li t2, 0\n  beq a7, t2, m_timer\n"/* SBI set_timer */
"  li a0, -2\n  j m_eret\n"
"m_putc:\n"
"  li t1, 0x02000008\n  sw a0, 0(t1)\n  li a0, 0\n  j m_eret\n"
"m_timer:\n"
"  li t1, 0x02014000\n  sw a0, 0(t1)\n  sw a1, 4(t1)\n"  /* mtimecmp = {a1,a0} */
"  li t1, 0x80\n  csrs mie, t1\n"     /* MTIE einschalten */
"  li t1, 0x20\n  csrc mip, t1\n"     /* evtl. altes STIP löschen */
"  li a0, 0\n  j m_eret\n"
"m_eret:\n"                           /* Exception: mepc += 4 */
"  csrr t1, mepc\n  addi t1,t1,4\n  csrw mepc, t1\n"
"  lw t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
"m_irq:\n"                            /* Maschinen-Timer -> Supervisor-Timer */
"  andi t1, t1, 0xff\n  li t2, 7\n  bne t1, t2, m_idone\n"
"  li t1, 0x80\n  csrc mie, t1\n"     /* MTIE aus (quittieren) */
"  li t1, 0x20\n  csrs mip, t1\n"     /* mip.STIP setzen */
"m_idone:\n"
"  lw t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"  /* kein mepc+=4 */
);

/* ---- S-Mode-Supervisor-Timer-Handler (GCC erzeugt Kontextrettung + sret) ---- */
void __attribute__((interrupt("supervisor"))) s_trap(void){
    unsigned c; __asm__ volatile("csrr %0, scause":"=r"(c));
    if (c & 0x80000000u) {
        s_timer_hit = 1;
        __asm__ volatile("csrc sip, %0"::"r"(0x20));  /* STIP löschen */
        __asm__ volatile("csrc sie, %0"::"r"(0x20));  /* STIE aus (kein Refire) */
    }
}

#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))

static long sbi_call(long eid, long a0, long a1){
    register long r0 __asm__("a0")=a0; register long r1 __asm__("a1")=a1;
    register long r7 __asm__("a7")=eid;
    __asm__ volatile("ecall":"+r"(r0):"r"(r1),"r"(r7):"memory");
    return r0;
}
static void sbi_putc(char ch){ sbi_call(1, (unsigned char)ch, 0); }
static void sbi_puts(const char*s){ while(*s) sbi_putc(*s++); }
static void sbi_set_timer(unsigned lo, unsigned hi){ sbi_call(0, lo, hi); }

/* ---- S-Mode-"Kernel" ---- */
void skernel(void){
    CSRW(stvec, (unsigned)&s_trap);
    CSRS(sie, 0x20);        /* STIE */
    CSRS(sstatus, 0x2);     /* SIE */
    sbi_puts("Mini-SBI: Hallo aus S-Mode ueber SBI-Konsole!\n");
    sbi_set_timer(CLINT_MTIME_LO + 2000u, 0u);
    while (!s_timer_hit) { __asm__ volatile("wfi"); }
    sbi_puts("S-Mode: Supervisor-Timer-IRQ ueber Mini-SBI empfangen.\n");
    sbi_putc('$');          /* Sentinel fuer die Testbench */
    for(;;){ __asm__ volatile("wfi"); }
}

void main(void){
    CSRW(mscratch, (unsigned)savearea);
    CSRW(mtvec, (unsigned)&m_trap);
    CSRW(mideleg, 0x20);    /* Supervisor-Timer (STIP) an S delegieren */
    /* M -> S wechseln: MPP=S, mepc=skernel, mret */
    { unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
      ms = (ms & ~0x1800u) | 0x0800u; CSRW(mstatus, ms); }
    CSRW(mepc, (unsigned)&skernel);
    __asm__ volatile("mret");
    for(;;){}
}
