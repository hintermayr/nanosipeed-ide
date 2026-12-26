/* boot_mmutest.c - SDRAM-Datenintegritaet UEBER DIE Sv32-MMU, wie der Linux-Kernel:
   4-MB-Superpages mappen VA 0xC0000000..0xC07FFFFF -> PA 0x80000000..0x807FFFFF (8 MB
   Linear-Map). In S-MODE wird mit PRNG-Muster geschrieben + zurueckgelesen + verifiziert
   (jeder Zugriff triggert einen Superpage-Walk, wie Kernel-Stack/Daten). Findet
   Datenkorruption im UEBERSETZTEN Pfad (A_LOW-Back-to-Back-Walk+Zugriff) - der Verdacht
   fuer den korrupten vsnprintf-field_width. Report via M-Mode (ecall). Endlos, pro Pass
   eine Zeile. Instant-Boot, kein SD/Kernel. */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

#define V 1u
#define R 2u
#define W 4u
#define X 8u
#define A 64u
#define D 128u
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))

unsigned root[1024] __attribute__((aligned(4096)));
unsigned l2[1024]   __attribute__((aligned(4096)));   /* L2-Tabelle fuer 4-KB-Seiten (4 MB) */

/* Ergebnis-Uebergabe S->M (savearea in BRAM, identisch gemappt) */
volatile unsigned sv[32];   /* 0=cause 1=tval 2=cont-target ; 8=pass 9=errs 10=fa 11=fe 12=fg 13=rerrs */

extern void m_handler(void);
extern void s_test(void);
extern void cont(void);

static unsigned prng(unsigned x){ x^=x<<13; x^=x>>17; x^=x<<5; return x?x:1u; }

#define VBASE 0xC0000000u
#define WORDS (1024u*1024u)          /* 4 MiB / 4 (via 4-KB-Seiten, 2-Ebenen-Walk) */

/* ---- S-Mode: Integritaetstest ueber die uebersetzte Linear-Map ---- */
void s_test(void){
    volatile unsigned* m = (volatile unsigned*)VBASE;
    unsigned seed = 0x9E3779B1u + sv[8]*0x61C88647u;
    /* sequentiell schreiben (PRNG) */
    unsigned v=seed, i;
    for(i=0;i<WORDS;i++){ m[i]=v; v=prng(v); }
    /* sequentiell lesen + pruefen */
    unsigned errs=0, fa=0xFFFFFFFFu, fe=0, fg=0;
    v=seed;
    for(i=0;i<WORDS;i++){ unsigned g=m[i]; if(g!=v){ if(!errs){fa=i;fe=v;fg=g;} errs++; } v=prng(v); }
    /* Random-Access-Stress (write+sofort read) ueber die MMU */
    unsigned r=seed^0xDEADBEEFu, rerrs=0, k;
    for(k=0;k<200000u;k++){ r=prng(r); unsigned idx=r&(WORDS-1u); unsigned val=prng(r);
        m[idx]=val; unsigned g=m[idx]; if(g!=val) rerrs++; }
    /* AMO/LR-SC-Stress ueber die MMU (wie printk-Spinlock): amoadd + amoswap + lr/sc,
       jeweils Soll vs Ist pruefen. aerrs zaehlt Fehler im atomaren Pfad (S_AMO_LD/ST, S_SC_ST). */
    unsigned aerrs=0;
    for(k=0;k<100000u;k++){
        unsigned idx = (prng(r+k) & (WORDS-1u)) & ~0u;
        volatile unsigned* p = &m[idx];
        *p = 0x1000u;
        unsigned old; __asm__ volatile("amoadd.w %0,%2,(%1)":"=r"(old):"r"(p),"r"(7u):"memory");
        if(old!=0x1000u || *p!=0x1007u) aerrs++;
        unsigned sw; __asm__ volatile("amoswap.w %0,%2,(%1)":"=r"(sw):"r"(p),"r"(0xABCDu):"memory");
        if(sw!=0x1007u || *p!=0xABCDu) aerrs++;
        /* lr/sc */
        unsigned lv, scok;
        __asm__ volatile("lr.w %0,(%1)":"=r"(lv):"r"(p):"memory");
        __asm__ volatile("sc.w %0,%2,(%1)":"=r"(scok):"r"(p),"r"(0x5555u):"memory");
        if(lv!=0xABCDu || scok!=0u || *p!=0x5555u) aerrs++;
    }
    sv[9]=errs; sv[10]=fa; sv[11]=fe; sv[12]=fg; sv[13]=rerrs; sv[14]=aerrs;
    __asm__ volatile("ecall");       /* -> M -> cont */
}

__asm__(
".globl m_handler\n"
"m_handler:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n sw t2, 4(t0)\n"
"  csrr t1, mcause\n sw t1, 8(t0)\n"     /* sv[0]? nein: nutze feste Slots unten via C */
"  csrr t2, mtval\n sw t2, 12(t0)\n"
"  lw t2, 16(t0)\n"                       /* t2 = cont-target (sv[4] via mscratch+16) */
"  lw t1, 0(t0)\n csrrw t0, mscratch, t0\n jr t2\n"
);

/* mscratch zeigt auf ein Mini-Save (ms[0]=t1,1=t2,2=cause,3=tval,4=cont) */
volatile unsigned ms[8];

void cont(void){
    ps("mmu  pass="); ph(sv[8]); ps(" errs="); ph(sv[9]);
    if(sv[9]){ ps(" @"); ph(VBASE+sv[10]*4u); ps(" exp="); ph(sv[11]); ps(" got="); ph(sv[12]); }
    ps(" rerrs="); ph(sv[13]); ps(" aerrs="); ph(sv[14]);
    if(ms[2]!=9u){ ps("  [S-FAULT cause="); ph(ms[2]); ps(" tval="); ph(ms[3]); ps("]"); }
    pc('\n');
    sv[8]++;
    /* erneut nach S-Mode fuer naechsten Pass */
    { unsigned m2=CSRR(mstatus); m2=(m2&~0x1800u)|0x0800u; CSRW(mstatus,m2); }
    CSRW(mepc,(unsigned)&s_test);
    __asm__ volatile("mret");
    for(;;){}
}

void main(void){
    int i;
    ps("\r\n== SDRAM-Integritaet UEBER MMU (Superpages, S-Mode) ==\r\n");
    for(i=0;i<1024;i++){ root[i]=0; l2[i]=0; }
    /* Identity 0..4MB: Code/BRAM + Page-Tables + Stack (RWX, A/D gesetzt) */
    root[0]     = LEAF(0x00000000u, V|R|W|X|A|D);
    /* Test-Region als 4-KB-SEITEN (2-Ebenen-Walk auf JEDEN Zugriff, KEIN A/D ->
       HW muss A/D rueckschreiben = intensivster Back-to-Back-Zugriffspfad, wie Kernel).
       VA 0xC0000000..0xC03FFFFF -> PA 0x80000000..0x803FFFFF, 1024 Seiten, RW ohne A/D. */
    root[0x300] = ((((unsigned)l2)>>12)<<10) | V;   /* PTR auf L2 */
    for(i=0;i<1024;i++) l2[i] = LEAF(0x80000000u + (unsigned)i*4096u, V|R|W);  /* kein A/D! */

    ms[2]=9u;                       /* Default: kein Fault */
    CSRW(mtvec,(unsigned)&m_handler);
    CSRW(mscratch,(unsigned)ms);
    ms[4]=(unsigned)&cont;          /* cont-target fuer den Handler (jr t2) */

    CSRW(satp,(1u<<31)|(((unsigned)root)>>12));
    __asm__ volatile("sfence.vma");

    sv[8]=0;                        /* pass=0 */
    { unsigned m2=CSRR(mstatus); m2=(m2&~0x1800u)|0x0800u; CSRW(mstatus,m2); }  /* MPP=S */
    CSRW(mepc,(unsigned)&s_test);
    __asm__ volatile("mret");
    for(;;){}
}
