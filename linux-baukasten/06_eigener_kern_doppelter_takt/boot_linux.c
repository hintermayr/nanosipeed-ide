/* boot_linux.c – M-Mode-Boot-Firmware fuer den echten Linux-Boot (M9b.4d).
   = Linux-taugliche SBI (wie test_sbi_linux.c) + UART-Kernel-Loader.
   Laeuft im Boot-BRAM. Ablauf:
     1) SBI-Runtime einrichten (Trap-Handler, Delegation),
     2) Kernel-Image + DTB ueber UART ins SDRAM laden (Host schickt sie),
     3) per mret nach S-Mode an den Kernel-Eintrittspunkt springen
        (a0 = hartid, a1 = DTB-Adresse) – Linux-Boot-Konvention.
   Danach bedient die SBI die ecalls des laufenden Kernels (Konsole/Timer/...).

   Lade-Layout im 8-MB-SDRAM (0x80000000..0x807FFFFF): die SBI sitzt im BRAM
   (nicht im SDRAM), darum ist das komplette SDRAM frei fuer Linux. Kernel-Image
   an den RAM-Anfang 0x80000000 (2 MB-aligned), DTB ganz oben @ 0x807F0000.
   march=rv32ima_zicsr. Einstieg main() (M-Mode). */

enum { R_RA=0,R_T1,R_T2,R_A0,R_A1,R_A2,R_A3,R_A4,R_A5,R_A6,R_A7,R_T3,R_T4,R_T5,R_T6,R_T0,R_SP };
volatile unsigned mctx[20];
unsigned m_stack[512];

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

#define KERNEL_LOAD 0x80000000u   /* 4-MB-ausgerichtet (setup_vm verlangt PMD-Align) */
#define DTB_LOAD    0x807F0000u

static inline void muart_putc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){}
    *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void muart_puts(const char*s){ while(*s) muart_putc(*s++); }
static void muart_puthex(unsigned v){ int i; muart_putc('0'); muart_putc('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; muart_putc(d<10?'0'+d:'A'+d-10); } }

/* DIAGNOSE: unerwartete M-Mode-Exception sichtbar machen (statt still mepc+=4). */
void mdiag(void){
    unsigned c,e,t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    __asm__ volatile("csrr %0,mtval":"=r"(t));
    muart_puts("\r\n[M-TRAP] mcause="); muart_puthex(c);
    muart_puts(" mepc="); muart_puthex(e);
    muart_puts(" mtval="); muart_puthex(t);
    muart_puts("\r\n");
    for(;;) __asm__ volatile("wfi");
}
static unsigned muart_getc(void){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while(!((*st)&2u)){}
    return (*(volatile unsigned*)UART_RX)&0xFFu;
}
static void mset_timer(unsigned lo, unsigned hi){
    volatile unsigned *cmp=(volatile unsigned*)MTIMECMP;
    cmp[1]=0xFFFFFFFFu; cmp[0]=lo; cmp[1]=hi;
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));
    __asm__ volatile("csrc mip,%0"::"r"(0x20u));
}

/* ---- SBI-Dispatcher (identisch zu test_sbi_linux.c) ---- */
void sbi_c(void){
    unsigned eid=mctx[R_A7], fid=mctx[R_A6];
    unsigned a0=mctx[R_A0], a1=mctx[R_A1];
    long err=SBI_OK, val=0;
    /* DIAGNOSE: beim allerersten ecall einmalig melden, dass der Kernel die SBI
       erreicht hat (zeigt, ob er bis zur Konsolen-Init kommt). */
    static int first = 1;
    if (first) { first = 0;
        muart_puts("\r\n[SBI: erster ecall eid="); muart_puthex(eid); muart_puts("]\r\n"); }
    switch(eid){
    case 1: muart_putc(a0); mctx[R_A0]=0; return;
    case 2: { volatile unsigned *st=(volatile unsigned*)UART_STAT;
        if((*st)&2u) mctx[R_A0]=(*(volatile unsigned*)UART_RX)&0xFFu;
        else mctx[R_A0]=(unsigned)-1; return; }
    case 0: mset_timer(a0,a1); mctx[R_A0]=0; return;
    case 8: muart_putc('$'); for(;;) __asm__ volatile("wfi");
    case EXT_BASE:
        switch(fid){
        case 0: val=0x00000002; break;
        case 1: val=0x4E53; break;
        case 2: val=1; break;
        case 3: val=(a0==EXT_TIME||a0==EXT_IPI||a0==EXT_RFNC||a0==EXT_HSM||
                     a0==EXT_SRST||a0==EXT_BASE||a0==0||a0==1||a0==2||a0==8)?1:0; break;
        default: val=0; break;
        } break;
    case EXT_TIME: if(fid==0) mset_timer(a0,a1); else err=SBI_ERR_NOTSUP; break;
    case EXT_IPI: break;
    case EXT_RFNC: __asm__ volatile("sfence.vma"); break;
    case EXT_HSM: if(fid==2) val=0; else err=SBI_ERR_NOTSUP; break;
    case EXT_SRST: muart_putc('$'); for(;;) __asm__ volatile("wfi");
    default: err=SBI_ERR_NOTSUP; break;
    }
    mctx[R_A0]=(unsigned)err; mctx[R_A1]=(unsigned)val;
}

/* DIAGNOSE: autonomer PC-Sampler. Der M-Timer feuert periodisch; bei jedem Tick
   drucken wir die S-Mode-Adresse (mepc), an der der Kernel gerade war, und machen
   den Timer neu scharf. Loopt der Kernel, zeigt der Strom immer dieselbe(n)
   Adresse(n) -> die Schleife ist im vmlinux sofort auffindbar. mepc wird NICHT
   veraendert -> der Kernel laeuft nach dem mret genau weiter. */
#define MTIME_ADDR 0x0201BFF8u
#define SD_DBG_ADDR 0x02000018u   /* {fetch, 7'b0, timeout_count[23:0]} */
#define SD_TOA_ADDR 0x0200001Cu   /* letzte Timeout-Zieladresse (voll, 0x8..) */
void msample(void){
    static unsigned last_to = 0u;     /* .bss (von start_main genullt) */
    unsigned pc; __asm__ volatile("csrr %0,mepc":"=r"(pc));
    muart_puthex(pc); muart_putc(' ');
    /* SDRAM-Timeout-Diagnose: nur bei AENDERUNG drucken (kein Flood) -> zeigt, DASS
       und WO ein Zugriff festhing und per Zwangsabschluss aufgebrochen wurde. */
    { unsigned d = *(volatile unsigned*)SD_DBG_ADDR;
      unsigned cnt = d & 0x00FFFFFFu;
      if (cnt != last_to){
          last_to = cnt;
          muart_puts("[TO n="); muart_puthex(cnt);
          muart_puts((d & 0x80000000u) ? " F@" : " D@");   /* Fetch oder Daten */
          muart_puthex(*(volatile unsigned*)SD_TOA_ADDR);
          muart_puts("]\r\n");
      }
    }
    { volatile unsigned* mt=(volatile unsigned*)MTIME_ADDR; mset_timer(mt[0]+50000u, 0u); }
}

__asm__(
".globl m_trap\n"
"m_trap:\n"
"  csrrw t0, mscratch, t0\n"
"  sw ra,0(t0)\n sw t1,4(t0)\n sw t2,8(t0)\n"
"  sw a0,12(t0)\n sw a1,16(t0)\n sw a2,20(t0)\n sw a3,24(t0)\n"
"  sw a4,28(t0)\n sw a5,32(t0)\n sw a6,36(t0)\n sw a7,40(t0)\n"
"  sw t3,44(t0)\n sw t4,48(t0)\n sw t5,52(t0)\n sw t6,56(t0)\n sw sp,64(t0)\n"
"  csrr t1, mscratch\n sw t1,60(t0)\n csrw mscratch, t0\n"
"  csrr t1, mcause\n bltz t1, mt_irq\n"
"  li t2, 9\n bne t1, t2, mt_diag\n"          /* nur ecall-from-S -> SBI; sonst Diagnose */
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n"
"  call sbi_c\n la t0, mctx\n"
"  csrr t1, mepc\n addi t1,t1,4\n csrw mepc, t1\n"
"  lw ra,0(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t1,4(t0)\n lw t0,60(t0)\n mret\n"
"mt_diag:\n"
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n"
"  call mdiag\n"                               /* druckt cause/epc/tval, haelt */
"mt_irq:\n"
"  andi t1, t1, 0xff\n li t2, 7\n bne t1, t2, mt_idone\n"
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n"
"  call msample\n"                               /* DIAGNOSE: S-Mode-PC drucken + Timer neu */
"mt_idone:\n"
"  la t0, mctx\n"
"  lw ra,0(t0)\n lw t1,4(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t0,60(t0)\n mret\n"
);
extern void m_trap(void);

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

/* 4-Byte-Laengenwort (little-endian) ueber UART lesen */
static unsigned read_u32(void){
    unsigned b0=muart_getc(), b1=muart_getc(), b2=muart_getc(), b3=muart_getc();
    return b0 | (b1<<8) | (b2<<16) | (b3<<24);
}
/* n Bytes ueber UART an dst empfangen (direkt ins SDRAM), mit Flow-Control:
   Nach jedem 4096-Byte-Block (und dem letzten Teilblock) senden wir EIN Quittungs-
   byte '.'. Der Host wartet darauf, bevor er den naechsten Block schickt -> es ist
   nie RX in Flug, waehrend wir das '.' senden (der 16-tiefe RX-FIFO reicht locker).
   So kann kein Byte ueberlaufen, und ein Desync faellt sofort als fehlende Quittung
   auf (statt in stummem Haenger zu enden).

   WICHTIG (Bugfix Kernel-Boot): Es werden AUSSCHLIESSLICH 32-Bit-WORTSCHREIBZUGRIFFE
   ins SDRAM gemacht. Byteweises Schreiben (dst[i]=byte) erzeugt DQM-maskierte
   Teilwort-Writes; auf dem eingebetteten Die landen dabei die oberen Byte-Lanes
   NICHT (Timing der DQM-Maske) -> das Image wird korrupt (z.B. Kernel-Erstbefehl
   0x0d40006f -> 0x0000006f = "j ." -> CPU klebt bei 0x80000000). Loesung: 4 Bytes
   little-endian in ein Wort puffern und als volles Wort (DQM=0000) schreiben.
   Voraussetzung: dst ist wort-ausgerichtet (KERNEL_LOAD, DTB_LOAD sind es). */
static void recv(unsigned char *dst, unsigned n){
    volatile unsigned *w = (volatile unsigned*)dst;  /* wort-ausgerichtetes Ziel */
    unsigned i, acc=0u, shift=0u, widx=0u;
    for(i=0;i<n;i++){
        unsigned byte = muart_getc() & 0xFFu;
        acc |= byte << shift;                         /* little-endian einsammeln */
        shift += 8u;
        if(shift==32u){ w[widx++]=acc; acc=0u; shift=0u; }  /* volles Wort schreiben */
        if(((i+1)&0xFFFu)==0u) muart_putc('.');       /* ACK je 4096 Byte */
    }
    if(shift) w[widx]=acc;                            /* letztes Teilwort, 0-gepadded */
    if(n & 0xFFFu) muart_putc('.');                  /* ACK fuer den letzten Teilblock */
}

/* ---- M-Mode: Kernel+DTB laden, dann nach S-Mode springen ---- */
void load_and_boot(void){
    unsigned ksz, dsz;
    muart_puts("\r\nNSBI (eigene SBI) bereit.\r\n");
    muart_puts("SENDKERNEL\r\n");            /* Host wartet auf diese Zeile */

    ksz = read_u32();                        /* Kernel-Groesse */
    dsz = read_u32();                        /* DTB-Groesse */
    recv((unsigned char*)KERNEL_LOAD, ksz);
    recv((unsigned char*)DTB_LOAD,    dsz);

    muart_puts("\r\nGeladen.\r\n");
    /* DIAGNOSE: Lade-Integritaet pruefen. Kernel-Image beginnt mit j-Befehl
       (Opcode 0x..6f); DTB-Magic ist d00dfeed (als LE-Wort: 0xEDFE0DD0). */
    muart_puts("K[0..7]:");
    { int i; for(i=0;i<8;i++){ muart_putc(' '); muart_puthex(((volatile unsigned*)KERNEL_LOAD)[i]); } }
    muart_puts("\r\nDTB0=");  muart_puthex(((volatile unsigned*)DTB_LOAD)[0]);
    muart_puts(" ksz=");      muart_puthex(ksz);
    muart_puts(" dsz=");      muart_puthex(dsz);
    muart_puts("\r\nStarte Linux (S-Mode)... PC-Sampler:\r\n");

    /* DIAGNOSE: autonomen M-Timer-PC-Sampler scharf machen (feuert erst nach dem mret
       in S-Mode; M-Interrupts sind dort immer aktiv, da priv < M). */
    { volatile unsigned* mt=(volatile unsigned*)MTIME_ADDR; mset_timer(mt[0]+50000u, 0u); }

    /* nach S-Mode: MPP=S, mepc=Kernel, a0=hartid, a1=DTB */
    { unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
    CSRW(mepc, KERNEL_LOAD);
    { register unsigned a0r __asm__("a0")=0u;            /* hartid */
      register unsigned a1r __asm__("a1")=DTB_LOAD;      /* dtb phys */
      __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
    for(;;){}
}

void main(void){
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0x222);        /* SSIP(1)+STIP(5)+SEIP(9) an S delegieren */
    /* Page Faults (12/13/15) an S delegieren -> relocate_enable_mmu-Trick des
       Kernels funktioniert (bewusster Page Fault -> stvec -> virtueller Raum).
       Plus U-ecall(8)/misaligned(0,4,6). mdiag faengt nur NICHT-delegierte
       Exceptions (illegal 2, access 1/5/7) = echte Crashes. */
    /* NORMAL (echter Boot): Page-Faults (12/13/15) an S delegieren -> relocate_enable_mmu
       laeuft; Misaligned (0/4/6) + U-ecall (8) ebenfalls an S. NICHT delegiert (bleiben in
       M -> mdiag/[M-TRAP]): Breakpoint (3, = SDRAM-Timeout-ebreak zeigt Haenge-PC), Illegal (2),
       Access-Faults (1/5/7), S-ecall (9 = unsere SBI). Fuer Einmal-Diagnose "wo faultet der
       Kernel zuerst" stattdessen CSRW(medeleg,0u) (mdiag druckt 1. Exception + haelt). */
    CSRW(medeleg,(1u<<12)|(1u<<13)|(1u<<15)|(1u<<8)|(1u<<0)|(1u<<4)|(1u<<6));
    load_and_boot();
    for(;;){}
}
