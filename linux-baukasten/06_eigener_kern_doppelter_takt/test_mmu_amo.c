/* test_mmu_amo.c – testet board-unabhaengig den NIE geprueften Pfad:
   Atomics (AMO + LR/SC) an einer UEBERSETZTEN 4-KB-Seite unter aktivem Sv32-Paging.
   M3 (Atomics) und M5 (MMU) wurden nie kombiniert. Der Linux-Kernel nutzt Spinlocks/
   atomic_* sehr frueh (nach early_pg_dir) -> wenn unser Kern translatierte Atomics
   falsch macht oder im FSM haengt, erklaert das den stummen Kernel-Hang (Kern faehrt
   fest, kein Fault, kein Interrupt mehr genommen). Harness tb_mmu.v. "PASS n/n". */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

volatile unsigned savearea[16];
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); ph(total); } }while(0)

extern void m_handler(void);
extern void s_entry(void);
extern void cont(void);

unsigned root[1024] __attribute__((aligned(4096)));
unsigned l2[1024]   __attribute__((aligned(4096)));
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))
#define PTR(phys)     ((((phys)>>12)<<10) | 1u)

__asm__(
".globl m_handler\n""m_handler:\n"
"  csrrw t0, mscratch, t0\n  sw t1,0(t0)\n sw t2,4(t0)\n"
"  csrr t1, mcause\n sw t1,12(t0)\n csrr t2, mepc\n sw t2,16(t0)\n"
"  li t2, 9\n beq t1, t2, m_esc\n"
"  csrr t2,mepc\n addi t2,t2,4\n csrw mepc,t2\n"
"  lw t1,0(t0)\n lw t2,4(t0)\n csrrw t0,mscratch,t0\n mret\n"
"m_esc:\n  lw t2,32(t0)\n lw t1,0(t0)\n csrrw t0,mscratch,t0\n jr t2\n");

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

/* VA 0x900000 -> PA 0x20000 (4-KB, RW, OHNE A/D -> HW muss setzen) */
#define VA 0x00900000u

void s_entry(void){
    volatile unsigned *p = (volatile unsigned*)VA;
    unsigned r;
    *p = 100u;                                     /* Store (A+D rueckschreiben) */
    /* amoadd.w: *p += 10, liefert alten Wert */
    __asm__ volatile("amoadd.w %0, %2, (%1)" : "=r"(r) : "r"(p), "r"(10u) : "memory");
    savearea[10]=r;                                /* alt=100 erwartet */
    savearea[11]=*p;                               /* neu=110 erwartet */
    /* amoor.w / amoswap.w */
    __asm__ volatile("amoswap.w %0, %2, (%1)" : "=r"(r) : "r"(p), "r"(0x55u) : "memory");
    savearea[12]=r;                                /* alt=110 */
    savearea[13]=*p;                               /* neu=0x55 */
    /* LR/SC: erfolgreiches SC auf dieselbe Zeile */
    { unsigned ok;
      __asm__ volatile(
        "lr.w   %0, (%1)\n"
        "sc.w   %0, %2, (%1)\n" : "=&r"(ok) : "r"(p), "r"(0xABCDu) : "memory");
      savearea[14]=ok;                             /* 0 = SC erfolgreich */
      savearea[15]=*p;                             /* 0xABCD erwartet */
    }
    __asm__ volatile("ecall");
}

void cont(void){
    CHK(savearea[10]==100u);        /* amoadd alt */
    CHK(savearea[11]==110u);        /* amoadd neu */
    CHK(savearea[12]==110u);        /* amoswap alt */
    CHK(savearea[13]==0x55u);       /* amoswap neu */
    CHK(savearea[14]==0u);          /* SC erfolgreich */
    CHK(savearea[15]==0xABCDu);     /* SC-Wert */
    CHK((l2[0x100]&64u)!=0u);       /* A von HW gesetzt */
    CHK((l2[0x100]&128u)!=0u);      /* D von HW gesetzt */
    ps("PASS "); ph(pass); pc('/'); ph(total); pc('\n');
    ps("add="); ph(savearea[10]); pc('/'); ph(savearea[11]);
    ps(" swap="); ph(savearea[12]); pc('/'); ph(savearea[13]);
    ps(" lrsc="); ph(savearea[14]); pc('/'); ph(savearea[15]);
    ps(" pte="); ph(l2[0x100]); pc('\n');
    for(;;){}
}

void main(void){
    int i; unsigned ms;
    ps("MMU-AMO\n");
    for(i=0;i<1024;i++){ root[i]=0; l2[i]=0; }
    root[0]      = LEAF(0x00000000u, 1u|2u|4u|8u|64u|128u);  /* Identity RWX AD */
    root[2]      = PTR((unsigned)l2);                        /* VA 0x800000.. */
    l2[0x100]    = LEAF(0x00020000u, 1u|2u|4u);              /* VA 0x900000 RW, kein A/D */

    CSRW(mtvec,(unsigned)&m_handler); CSRW(mscratch,(unsigned)savearea);
    savearea[8]=(unsigned)&cont;
    CSRW(satp, (1u<<31)|(((unsigned)root)>>12));
    __asm__ volatile("sfence.vma");
    ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms);
    CSRW(mepc,(unsigned)&s_entry);
    __asm__ volatile("mret");
    for(;;){}
}
