/* test_sbi_linux.c – Linux-taugliche SBI-Runtime (OpenSBI-Ersatz, Eigencode) auf
   dem eigenen RISC-V. Erweitert die Mini-SBI (M8/M9b.4a) um die SBI-Funktionen,
   die Linux beim Boot aufruft:
     - Legacy: console putchar (EID 1, earlycon=sbi/hvc0), getchar (2), set_timer
       (0, ABSOLUT), shutdown (8);
     - SBI v0.2: Base (EID 0x10: spec_version, impl, probe_extension, ids),
       TIME (0x54494D45: set_timer absolut), IPI (0x735049), RFENCE (0x52464E43:
       lokales sfence.vma), HSM (0x48534D: hart_get_status), SRST (0x53525354).
   M-Mode-Trap mit vollem Kontext-Trampolin + eigenem M-Stack ruft den C-Dispatcher
   `sbi_c`. Maschinen-Timer wird als Supervisor-Timer an S delegiert.

   Verifiziert durch einen S-Mode-Testkern (läuft unter Sv32-MMU), der genau diese
   SBI-Aufrufe macht und die Rückgaben prüft -> "PASS n/n" + Sentinel. Das ist die
   Firmware, auf der später der echte Linux-Kernel läuft. march=rv32ima_zicsr. */

/* ---- M-Mode-Kontext (vom Trampolin gefüllt) ----
   Reihenfolge == Byte-Offsets im Asm. */
enum { R_RA=0,R_T1,R_T2,R_A0,R_A1,R_A2,R_A3,R_A4,R_A5,R_A6,R_A7,R_T3,R_T4,R_T5,R_T6,R_T0,R_SP };
volatile unsigned mctx[20];
unsigned m_stack[512];

/* ---- SBI-Konstanten ---- */
#define EXT_BASE  0x10u
#define EXT_TIME  0x54494D45u
#define EXT_IPI   0x735049u
#define EXT_RFNC  0x52464E43u
#define EXT_HSM   0x48534Du
#define EXT_SRST  0x53525354u
#define SBI_OK          0
#define SBI_ERR_NOTSUP (-2)

#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
#define UART_RX   0x02000014u
#define MTIMECMP  0x02014000u
#define MTIME_LO  0x0201BFF8u

static inline void muart_putc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){}                       /* busy (am Board; in Sim 0) */
    *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void mset_timer(unsigned lo, unsigned hi){
    volatile unsigned *cmp=(volatile unsigned*)MTIMECMP;
    cmp[1]=0xFFFFFFFFu;                      /* hi erst all-ones (kein Fehl-IRQ) */
    cmp[0]=lo; cmp[1]=hi;
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));   /* MTIE an */
    __asm__ volatile("csrc mip,%0"::"r"(0x20u));   /* altes STIP weg */
}
static void mshutdown(void){
    muart_putc('$');                        /* Sentinel für die Testbench */
    for(;;) __asm__ volatile("wfi");
}

/* ---- C-Dispatcher: liest/schreibt mctx (a0=Fehler, a1=Wert bei v0.2) ---- */
void sbi_c(void){
    unsigned eid=mctx[R_A7], fid=mctx[R_A6];
    unsigned a0=mctx[R_A0], a1=mctx[R_A1];
    long err=SBI_OK, val=0;

    switch(eid){
    /* ---- Legacy (v0.1) ---- */
    case 1: muart_putc(a0); mctx[R_A0]=0; return;               /* console putchar */
    case 2: {                                                   /* console getchar */
        volatile unsigned *st=(volatile unsigned*)UART_STAT;
        if((*st)&2u) mctx[R_A0]=(*(volatile unsigned*)UART_RX)&0xFFu;
        else         mctx[R_A0]=(unsigned)-1;
        return; }
    case 0: mset_timer(a0,a1); mctx[R_A0]=0; return;            /* set_timer absolut */
    case 8: mshutdown(); return;                               /* shutdown */

    /* ---- v0.2 ---- */
    case EXT_BASE:
        switch(fid){
        case 0: val=0x00000002; break;      /* spec version 0.2 */
        case 1: val=0x4E53;      break;      /* impl id ("NS") */
        case 2: val=1;           break;      /* impl version */
        case 3:                              /* probe_extension(a0=ext) */
            val = (a0==EXT_TIME||a0==EXT_IPI||a0==EXT_RFNC||a0==EXT_HSM||
                   a0==EXT_SRST||a0==EXT_BASE||a0==0||a0==1||a0==2||a0==8) ? 1 : 0;
            break;
        case 4: val=0; break;                /* mvendorid */
        case 5: val=0; break;                /* marchid */
        case 6: val=0; break;                /* mimpid */
        default: err=SBI_ERR_NOTSUP; break;
        }
        break;
    case EXT_TIME:
        if(fid==0) mset_timer(a0,a1); else err=SBI_ERR_NOTSUP;
        break;
    case EXT_IPI:                            /* 1 Hart: nichts zu tun */
        break;
    case EXT_RFNC:                           /* 1 Hart: lokales sfence.vma reicht;
                                                fence.i entfällt (kein I-Cache) */
        __asm__ volatile("sfence.vma");
        break;
    case EXT_HSM:
        if(fid==2) val=0;                    /* hart_get_status(0) = STARTED */
        else err=SBI_ERR_NOTSUP;
        break;
    case EXT_SRST:
        mshutdown();
        break;
    default:
        err=SBI_ERR_NOTSUP; break;
    }
    mctx[R_A0]=(unsigned)err; mctx[R_A1]=(unsigned)val;
}

/* ---- M-Mode-Trap-Trampolin (voller Kontext + M-Stack) ---- */
__asm__(
".globl m_trap\n"
"m_trap:\n"
"  csrrw t0, mscratch, t0\n"                 /* t0=&mctx, mscratch=caller_t0 */
"  sw ra,0(t0)\n  sw t1,4(t0)\n  sw t2,8(t0)\n"
"  sw a0,12(t0)\n sw a1,16(t0)\n sw a2,20(t0)\n sw a3,24(t0)\n"
"  sw a4,28(t0)\n sw a5,32(t0)\n sw a6,36(t0)\n sw a7,40(t0)\n"
"  sw t3,44(t0)\n sw t4,48(t0)\n sw t5,52(t0)\n sw t6,56(t0)\n"
"  sw sp,64(t0)\n"
"  csrr t1, mscratch\n sw t1,60(t0)\n"       /* caller_t0 sichern */
"  csrw mscratch, t0\n"                       /* mscratch bleibt &mctx */
"  csrr t1, mcause\n"
"  bltz t1, mt_irq\n"
"  la sp, m_stack\n  li t1, 2048\n  add sp, sp, t1\n"  /* M-Stack-Top */
"  call sbi_c\n"
"  la t0, mctx\n"
"  csrr t1, mepc\n addi t1,t1,4\n csrw mepc, t1\n"      /* ecall: Befehl überspringen */
"  lw ra,0(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t1,4(t0)\n lw t0,60(t0)\n"
"  mret\n"
"mt_irq:\n"                                   /* Maschinen-Timer -> Supervisor-Timer */
"  andi t1, t1, 0xff\n li t2, 7\n bne t1, t2, mt_idone\n"
"  li t1, 0x80\n csrc mie, t1\n"
"  li t1, 0x20\n csrs mip, t1\n"
"mt_idone:\n"
"  la t0, mctx\n"
"  lw ra,0(t0)\n lw t1,4(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t0,60(t0)\n"
"  mret\n"
);
extern void m_trap(void);

/* =================== S-Mode-Testkern (unter Sv32-MMU) =================== */
#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))

struct sbiret { long error; long value; };
static struct sbiret sbi_ecall(unsigned ext, unsigned fid, unsigned a0, unsigned a1){
    register unsigned r0 __asm__("a0")=a0; register unsigned r1 __asm__("a1")=a1;
    register unsigned r6 __asm__("a6")=fid; register unsigned r7 __asm__("a7")=ext;
    __asm__ volatile("ecall":"+r"(r0),"+r"(r1):"r"(r6),"r"(r7):"memory");
    struct sbiret ret; ret.error=(long)r0; ret.value=(long)r1; return ret;
}
static void sbi_putc(char c){ sbi_ecall(1,0,(unsigned char)c,0); }
static void sbi_puts(const char*s){ while(*s) sbi_putc(*s++); }
static void sbi_putd(unsigned v){ char b[10]; int n=0; if(!v){sbi_putc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) sbi_putc(b[--n]); }
static unsigned rdtime(void){ return CSRR(time); }

volatile unsigned s_timer_hit=0;
void __attribute__((interrupt("supervisor"))) s_trap(void){
    unsigned c=CSRR(scause);
    if(c&0x80000000u){ s_timer_hit=1; __asm__ volatile("csrc sip,%0"::"r"(0x20));
                       __asm__ volatile("csrc sie,%0"::"r"(0x20)); }
}

#define V 1u
#define R 2u
#define W 4u
#define X 8u
#define A 64u
#define D 128u
#define LEAF(phys,fl) ((((phys)>>12)<<10)|(fl))
#define PTR(phys)     ((((phys)>>12)<<10)|V)
unsigned root[1024] __attribute__((aligned(4096)));
unsigned l2b[1024]  __attribute__((aligned(4096)));
volatile unsigned probe[1024] __attribute__((aligned(4096)));

static int pass=0,total=0;
static void chk(const char*n,int ok){ total++; if(ok){pass++; sbi_puts("  [ok] ");} else sbi_puts("  [FAIL] "); sbi_puts(n); sbi_putc('\n'); }

void skernel(unsigned hartid, unsigned dtb){
    int i; struct sbiret r;

    for(i=0;i<1024;i++){ root[i]=0; l2b[i]=0; }
    root[0]   = LEAF(0x00000000u, V|R|W|X|A|D);
    root[256] = PTR((unsigned)l2b);
    l2b[0]    = LEAF((unsigned)probe, V|R|W|A|D);
    CSRW(stvec,(unsigned)&s_trap);
    CSRW(satp,(1u<<31)|(((unsigned)root)>>12));
    __asm__ volatile("sfence.vma");

    sbi_puts("\n== Linux-taugliche SBI (Eigencode) + S-Mode unter Sv32-MMU ==\n");
    sbi_puts("hartid="); sbi_putd(hartid); sbi_puts(" dtb=0x");
    { int k; for(k=28;k>=0;k-=4){unsigned d=(dtb>>k)&0xF; sbi_putc(d<10?'0'+d:'A'+d-10);} }
    sbi_putc('\n');

    /* SBI Base: spec_version, probe_extension */
    r = sbi_ecall(EXT_BASE,0,0,0);   chk("Base get_spec_version == 0.2", r.error==0 && r.value==0x2);
    r = sbi_ecall(EXT_BASE,3,EXT_TIME,0); chk("probe TIME == 1", r.error==0 && r.value==1);
    r = sbi_ecall(EXT_BASE,3,EXT_HSM,0);  chk("probe HSM  == 1", r.error==0 && r.value==1);
    r = sbi_ecall(EXT_BASE,3,0x99999u,0); chk("probe unbekannt == 0", r.error==0 && r.value==0);

    /* HSM: hart 0 ist STARTED(0) */
    r = sbi_ecall(EXT_HSM,2,0,0);    chk("HSM hart_get_status(0)==STARTED", r.error==0 && r.value==0);

    /* RFENCE: lokal, Erfolg */
    r = sbi_ecall(EXT_RFNC,0,0,0);   chk("RFENCE ok", r.error==0);

    /* MMU-Übersetzung */
    probe[0]=0xC0FFEE11u;
    chk("MMU VA 0x40000000 -> PA &probe", *(volatile unsigned*)0x40000000u==0xC0FFEE11u);

    /* TIME: absoluter Timer (now = rdtime) -> Supervisor-Timer-IRQ */
    CSRS(sie,0x20); CSRS(sstatus,0x2);
    { unsigned now=rdtime(); sbi_ecall(EXT_TIME,0,now+3000u,0); }
    while(!s_timer_hit) __asm__ volatile("wfi");
    chk("TIME set_timer(absolut) -> S-Timer-IRQ", s_timer_hit==1u);

    sbi_puts("PASS "); sbi_putd(pass); sbi_putc('/'); sbi_putd(total); sbi_putc('\n');
    sbi_ecall(EXT_SRST,0,0,0);        /* system reset -> M druckt Sentinel */
    for(;;) __asm__ volatile("wfi");
}

void main(void){
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0x20);
    CSRW(medeleg,(1u<<12)|(1u<<13)|(1u<<15)|(1u<<8));
    { unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
    CSRW(mepc,(unsigned)&skernel);
    { register unsigned a0r __asm__("a0")=0u;
      register unsigned a1r __asm__("a1")=(unsigned)0x81000000u;  /* dtb-Zeiger (Deko) */
      __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
    for(;;){}
}
