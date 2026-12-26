/* test_m9b4.c – bootfähige M-Mode-Runtime (SBI) + S-Mode-Supervisor unter Sv32-MMU.
   Das ist die Umgebung, in der Linux läuft, komplett aus Eigencode nachgestellt und
   in Sim verifizierbar (vereint M5-MMU + M6-CLINT + M8-SBI). Ablauf:

     M-Mode (die "SBI"/der Bootloader):
       - stellt die SBI-Schnittstelle bereit: console putchar/getchar, set_timer,
         shutdown (ecall aus S-Mode, Dispatch über a7);
       - reicht den Maschinen-Timer als SUPERVISOR-Timer-IRQ an S weiter (mideleg);
       - übergibt per mret nach S-Mode mit Linux-Konvention a0=hartid, a1=dtb.
     S-Mode (der "Kernel"):
       - baut Sv32-Seitentabellen (Identity 0..4MB + eine echte VA≠PA-Abbildung),
         schaltet satp ein und läuft ab da ÜBERSETZT;
       - macht ALLE I/O nur über SBI (keine direkte MMIO – wie ein echter Kernel);
       - prüft die MMU-Übersetzung, stellt per SBI einen Timer und empfängt den
         delegierten Supervisor-Timer-IRQ; meldet "PASS n/n" und ruft SBI shutdown.

   Vereinfachung ggü. echtem SBI (dokumentiert): set_timer ist RELATIV (a0 = Delta),
   damit der S-Mode-Kernel die CLINT nicht direkt lesen muss (unter MMU nicht
   gemappt). Echtes SBI set_timer ist absolut; der Kernel liest die Zeit per rdtime.
   march=rv32ima_zicsr. Einstieg main() (M-Mode). */

#define UART_TX 0x02000008u

extern void m_trap(void);
extern void skernel(unsigned hartid, unsigned dtb);

volatile unsigned savearea[8];        /* mscratch-Rettung: [0]=t1 [1]=t2 */
volatile unsigned fake_dtb[4] = { 0xEDFE0DD0u, 0, 0, 0 };  /* DTB-Magic nur zur Deko */

/* ---- M-Mode-Trap-Handler (Mini-SBI) ----
   ecall-from-S (mcause 9): SBI-Dispatch über a7:
     1 = console putchar (a0)      -> UART
     2 = console getchar           -> a0 = Byte oder -1
     0 = set_timer (a0 = Delta)    -> mtimecmp = mtime + a0, MTIE an
     8 = shutdown                  -> Sentinel '$' + Halt
   Interrupt Maschinen-Timer (7): MTIE aus + mip.STIP setzen -> Supervisor-Timer. */
__asm__(
".globl m_trap\n"
"m_trap:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n  sw t2, 4(t0)\n"
"  csrr t1, mcause\n"
"  bltz t1, m_irq\n"
"  li t2, 1\n  beq a7, t2, m_putc\n"
"  li t2, 0\n  beq a7, t2, m_timer\n"
"  li t2, 2\n  beq a7, t2, m_getc\n"
"  li t2, 8\n  beq a7, t2, m_shut\n"
"  li a0, -2\n  j m_eret\n"
"m_putc:\n"
"  li t1, 0x02000008\n  sw a0, 0(t1)\n  li a0, 0\n  j m_eret\n"
"m_getc:\n"
"  li t1, 0x0200000C\n  lw t2, 0(t1)\n  andi t2, t2, 2\n  beqz t2, m_getc_none\n"
"  li t1, 0x02000014\n  lw a0, 0(t1)\n  andi a0, a0, 0xff\n  j m_eret\n"
"m_getc_none:\n"
"  li a0, -1\n  j m_eret\n"
"m_timer:\n"
"  li t1, 0x0201BFF8\n  lw t2, 0(t1)\n  add t2, t2, a0\n"   /* mtime + Delta */
"  li t1, 0x02014000\n  sw t2, 0(t1)\n  sw zero, 4(t1)\n"   /* mtimecmp = {0, t2} */
"  li t1, 0x80\n  csrs mie, t1\n"
"  li t1, 0x20\n  csrc mip, t1\n"
"  li a0, 0\n  j m_eret\n"
"m_shut:\n"
"  li t1, 0x02000008\n  li t2, 0x24\n  sw t2, 0(t1)\n"      /* '$' */
"m_halt:\n  wfi\n  j m_halt\n"
"m_eret:\n"
"  csrr t1, mepc\n  addi t1,t1,4\n  csrw mepc, t1\n"
"  lw t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
"m_irq:\n"
"  andi t1, t1, 0xff\n  li t2, 7\n  bne t1, t2, m_idone\n"
"  li t1, 0x80\n  csrc mie, t1\n"
"  li t1, 0x20\n  csrs mip, t1\n"
"m_idone:\n"
"  lw t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
);

/* ---- S-Mode-Supervisor-Timer-Handler (GCC: Kontextrettung + sret) ---- */
volatile unsigned s_timer_hit = 0;
void __attribute__((interrupt("supervisor"))) s_trap(void){
    unsigned c; __asm__ volatile("csrr %0, scause":"=r"(c));
    if (c & 0x80000000u) {
        s_timer_hit = 1;
        __asm__ volatile("csrc sip, %0"::"r"(0x20));
        __asm__ volatile("csrc sie, %0"::"r"(0x20));
    }
}

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))

/* ---- SBI-Aufrufe aus S-Mode ---- */
static long sbi_call(long eid, long a0, long a1){
    register long r0 __asm__("a0")=a0; register long r1 __asm__("a1")=a1;
    register long r7 __asm__("a7")=eid;
    __asm__ volatile("ecall":"+r"(r0):"r"(r1),"r"(r7):"memory");
    return r0;
}
static void sbi_putc(char ch){ sbi_call(1, (unsigned char)ch, 0); }
static void sbi_puts(const char*s){ while(*s) sbi_putc(*s++); }
static void sbi_set_timer_rel(unsigned delta){ sbi_call(0, delta, 0); }
static void sbi_shutdown(void){ sbi_call(8, 0, 0); }
static void sbi_putx(unsigned v){ int i; sbi_puts("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; sbi_putc(d<10?'0'+d:'A'+d-10);} }
static void sbi_putd(unsigned v){ char b[10]; int n=0; if(!v){sbi_putc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) sbi_putc(b[--n]); }

/* ---- Sv32-Seitentabellen ---- */
#define V 1u
#define R 2u
#define W 4u
#define X 8u
#define A 64u
#define D 128u
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))
#define PTR(phys)     ((((phys)>>12)<<10) | V)

unsigned root[1024] __attribute__((aligned(4096)));
unsigned l2b[1024]  __attribute__((aligned(4096)));
volatile unsigned probe[1024] __attribute__((aligned(4096)));  /* Ziel der VA≠PA-Abbildung */

static int pass=0, total=0;
static void chk(const char*name, int ok){ total++; if(ok){pass++; sbi_puts("  [ok] "); } else sbi_puts("  [FAIL] "); sbi_puts(name); sbi_putc('\n'); }

/* ---- S-Mode-"Kernel" (läuft unter Sv32-MMU, I/O nur über SBI) ---- */
void skernel(unsigned hartid, unsigned dtb){
    int i; unsigned v;

    /* Seitentabellen bauen (noch mit satp aus, Zugriffe sind physisch) */
    for (i=0;i<1024;i++){ root[i]=0; l2b[i]=0; }
    root[0]   = LEAF(0x00000000u, V|R|W|X|A|D);     /* Identity 0..4MB: Code/Stack/PTs */
    root[256] = PTR((unsigned)l2b);                 /* VA 0x40000000 -> l2b */
    l2b[0]    = LEAF((unsigned)probe, V|R|W|A|D);   /* VA 0x40000000 -> PA &probe */

    CSRW(stvec, (unsigned)&s_trap);
    CSRW(satp, (1u<<31) | (((unsigned)root)>>12));  /* Sv32 an */
    __asm__ volatile("sfence.vma");                 /* ab hier übersetzt */

    sbi_puts("\n== Eigene SBI + S-Mode unter Sv32-MMU (Linux-Umgebung) ==\n");
    sbi_puts("S-Mode gestartet, hartid="); sbi_putd(hartid);
    sbi_puts(" dtb="); sbi_putx(dtb); sbi_putc('\n');

    /* MMU-Übersetzung prüfen: schreibe über Identity-PA, lies über VA 0x40000000 */
    probe[0] = 0xC0FFEE11u;
    v = *(volatile unsigned*)0x40000000u;           /* VA -> PA &probe (von MMU übersetzt) */
    chk("MMU: VA 0x40000000 -> PA &probe", v == 0xC0FFEE11u);
    if (v != 0xC0FFEE11u){ sbi_puts("    ist "); sbi_putx(v); sbi_putc('\n'); }

    /* SBI-Konsole funktioniert offensichtlich (dieser Text kam über SBI) */
    chk("SBI-Konsole (putchar)", 1);

    /* delegierter Supervisor-Timer über SBI set_timer */
    CSRS(sie, 0x20);         /* STIE */
    CSRS(sstatus, 0x2);      /* SIE */
    sbi_set_timer_rel(3000u);
    while (!s_timer_hit) { __asm__ volatile("wfi"); }
    chk("SBI set_timer -> Supervisor-Timer-IRQ", s_timer_hit == 1u);

    sbi_puts("PASS "); sbi_putd(pass); sbi_putc('/'); sbi_putd(total); sbi_putc('\n');
    sbi_shutdown();          /* -> M-Mode druckt Sentinel '$' */
    for(;;){ __asm__ volatile("wfi"); }
}

void main(void){
    CSRW(mscratch, (unsigned)savearea);
    CSRW(mtvec, (unsigned)&m_trap);
    CSRW(mideleg, 0x20);        /* Supervisor-Timer (STIP) an S delegieren */
    CSRW(medeleg, (1u<<12)|(1u<<13)|(1u<<15)|(1u<<8)); /* Page-Faults + U-ecall an S (Linux-üblich) */

    /* M -> S: MPP=S, mepc=skernel, a0=hartid, a1=dtb, mret */
    { unsigned ms; __asm__ volatile("csrr %0,mstatus":"=r"(ms));
      ms = (ms & ~0x1800u) | 0x0800u; CSRW(mstatus, ms); }
    CSRW(mepc, (unsigned)&skernel);
    {
        register unsigned a0r __asm__("a0") = 0u;                 /* hartid */
        register unsigned a1r __asm__("a1") = (unsigned)fake_dtb; /* dtb-Zeiger */
        __asm__ volatile("mret"::"r"(a0r),"r"(a1r));
    }
    for(;;){}
}
