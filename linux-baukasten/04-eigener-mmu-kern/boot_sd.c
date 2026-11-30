/* boot_sd.c – M-Mode-Boot-Firmware, die den Linux-Kernel von der microSD (FAT32)
   laedt statt ueber UART. Ablauf:
     1) SBI-Runtime einrichten (Trap/Delegation),
     2) SD-Karte (SPI) initialisieren, FAT32 mounten,
     3) Datei IMAGE -> SDRAM 0x80000000, BOARD.DTB -> 0x807F0000 lesen,
     4) per mret nach S-Mode an den Kernel springen (a0=hartid, a1=DTB).
   Robust statt der fragilen UART-Uebertragung. Laeuft im Boot-BRAM. march=rv32ima_zicsr.
   DIAGNOSE: medeleg=0 -> jede Exception landet in M-Mode, mdiag druckt mcause/mepc. */

/* ---------- UART ---------- */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
static inline void muart_putc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){}
    *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void ps(const char*s){ while(*s) muart_putc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){muart_putc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) muart_putc(b[--n]); }
static void ph(unsigned v){ int i; muart_putc('0'); muart_putc('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; muart_putc(d<10?'0'+d:'A'+d-10); } }

/* ---------- SD (sd_mac @ 0x02004000) ---------- */
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))
static int sd_init(void){ SD_CTRL=1u; unsigned t=0; while(SD_CTRL&1u){ if(++t>8000000u) return -1; } return (SD_CTRL&2u)?1:0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
static unsigned u16(unsigned char*p){ return p[0]|(p[1]<<8); }
static unsigned u32(unsigned char*p){ return p[0]|(p[1]<<8)|(p[2]<<16)|(p[3]<<24); }

unsigned char sec[512], fatbuf[512];
static unsigned bps, spc, rsvd, nfat, fatsz, rootclus, fat_start, data_start;
static unsigned fat_cached = 0xFFFFFFFFu;

static unsigned next_cluster(unsigned c){
    unsigned fatsec = fat_start + (c*4u)/bps;
    if(fatsec != fat_cached){ sd_read(fatsec, fatbuf); fat_cached = fatsec; }
    return u32(fatbuf + (c*4u)%bps) & 0x0FFFFFFFu;
}
static int nm11(unsigned char*a, const char*b){ for(int i=0;i<11;i++) if(a[i]!=(unsigned char)b[i]) return 0; return 1; }

/* FAT32 mounten: MBR->Partition->VBR->BPB. Rueckgabe 1=ok. */
static int fat_mount(void){
    sd_read(0, sec);
    unsigned part_start;
    if(sec[0]==0xEBu || sec[0]==0xE9u) part_start=0;
    else if(sec[510]==0x55u && sec[511]==0xAAu){ part_start = u32(sec + 446 + 8); sd_read(part_start, sec); }
    else { ps("kein Dateisystem\n"); return 0; }
    if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps("VBR ohne 55AA\n"); return 0; }
    bps=u16(sec+11); spc=sec[13]; rsvd=u16(sec+14); nfat=sec[16];
    fatsz=u32(sec+36); rootclus=u32(sec+44);
    fat_start  = part_start + rsvd;
    data_start = part_start + rsvd + nfat*fatsz;
    ps("FAT32: bps="); pd(bps); ps(" spc="); pd(spc); ps(" rootClus="); pd(rootclus);
    ps(" data@"); pd(data_start); muart_putc('\n');
    return (bps==512u);
}

/* Datei mit 8.3-Name name11 im Root suchen und ihre Cluster-Kette nach dst lesen.
   Rueckgabe: Dateigroesse in Byte, oder 0 wenn nicht gefunden. */
static unsigned load_file(const char*name11, unsigned char*dst){
    unsigned cluster = rootclus, guard=0;
    while(cluster>=2u && cluster<0x0FFFFFF8u && guard<100000u){
        for(unsigned s=0; s<spc; s++){
            sd_read(data_start + (cluster-2u)*spc + s, sec);
            for(int e=0;e<512;e+=32){
                unsigned char*d=sec+e;
                if(d[0]==0x00u) return 0;               /* Verzeichnisende -> nicht gefunden */
                if(d[0]==0xE5u) continue;
                if((d[11]&0x0Fu)==0x0Fu) continue;      /* LFN */
                if(d[11]&0x08u) continue;               /* Volume-Label */
                if(nm11(d, name11)){
                    unsigned fclus = (u16(d+20)<<16) | u16(d+26);
                    unsigned size  = u32(d+28);
                    ps("  gefunden: "); for(int i=0;i<11;i++) muart_putc(d[i]);
                    ps("  Cluster="); pd(fclus); ps("  Groesse="); pd(size); muart_putc('\n');
                    /* Cluster-Kette nach dst lesen */
                    unsigned cl=fclus; unsigned char*p=dst; unsigned got=0;
                    while(cl>=2u && cl<0x0FFFFFF8u){
                        unsigned fsec = data_start + (cl-2u)*spc;
                        for(unsigned k=0;k<spc;k++){ sd_read(fsec+k, p); p+=512; got+=512; }
                        if((got & 0x7FFFFu)==0u){ muart_putc('.'); }  /* Fortschritt alle 512 KB */
                        cl = next_cluster(cl);
                    }
                    muart_putc('\n');
                    return size;
                }
            }
        }
        cluster = next_cluster(cluster);
        guard++;
    }
    return 0;
}

/* ---------- SBI-Runtime (wie boot_linux.c) ---------- */
enum { R_RA=0,R_T1,R_T2,R_A0,R_A1,R_A2,R_A3,R_A4,R_A5,R_A6,R_A7,R_T3,R_T4,R_T5,R_T6,R_T0,R_SP };
volatile unsigned mctx[20];
unsigned m_stack[512];
#define EXT_BASE 0x10u
#define EXT_TIME 0x54494D45u
#define EXT_RFNC 0x52464E43u
#define EXT_HSM  0x48534Du
#define EXT_SRST 0x53525354u
#define MTIMECMP 0x02014000u
static void mset_timer(unsigned lo, unsigned hi){
    volatile unsigned *cmp=(volatile unsigned*)MTIMECMP;
    cmp[1]=0xFFFFFFFFu; cmp[0]=lo; cmp[1]=hi;
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));
    __asm__ volatile("csrc mip,%0"::"r"(0x20u));
}
volatile int fault_n = 0;    /* Zaehler der in M gefangenen synchronen Exceptions */
/* Mit medeleg=0 kommen ALLE Exceptions nach M. Die ERSTE ist der erwartete
   Relocation-Trampolin-Fault (Instruction-Page-Fault @~0x80000098): den leiten wir
   von Hand nach S weiter (wie es die HW-Delegation taete), damit der Kernel seinen
   stvec-Trick ausfuehren kann. JEDE WEITERE Exception = der eigentliche Hang -> melden.
   Dieser Weg braucht KEINE Interrupts (robust, falls der Kern sonst nicht mehr fetcht). */
void mdiag(void){
    unsigned c,e,t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    __asm__ volatile("csrr %0,mtval":"=r"(t));
    fault_n++;
    if(fault_n==1 && c==12u){
        /* Relocation-Fault von Hand nach S delegieren */
        unsigned stv, ss, ms, sie;
        __asm__ volatile("csrw sepc,%0"::"r"(e));
        __asm__ volatile("csrw scause,%0"::"r"(12u));
        __asm__ volatile("csrw stval,%0"::"r"(t));
        __asm__ volatile("csrr %0,sstatus":"=r"(ss));
        sie=(ss>>1)&1u;
        ss |= (1u<<8);                      /* SPP=S */
        ss = (ss & ~(1u<<5)) | (sie<<5);    /* SPIE=SIE */
        ss &= ~(1u<<1);                     /* SIE=0 */
        __asm__ volatile("csrw sstatus,%0"::"r"(ss));
        __asm__ volatile("csrr %0,stvec":"=r"(stv));
        __asm__ volatile("csrr %0,mstatus":"=r"(ms));
        ms=(ms&~0x1800u)|0x0800u;           /* MPP=S */
        __asm__ volatile("csrw mstatus,%0"::"r"(ms));
        __asm__ volatile("csrw mepc,%0"::"r"(stv & ~3u));
        ps(" [reloc->S]\r\n");
        __asm__ volatile("mret");
        return;
    }
    /* Jede weitere Exception = Hang-Ursache: voll melden. */
    unsigned s; __asm__ volatile("csrr %0,satp":"=r"(s));
    ps("\r\n[M-TRAP #"); pd(fault_n); ps("] mcause="); ph(c);
    ps(" mepc="); ph(e); ps(" mtval="); ph(t); ps(" satp="); ph(s);
    if((c==12u||c==13u||c==15u) && (s&0x80000000u)){   /* Page-Fault: Tabelle zeigen */
        unsigned root=(s&0x3FFFFFu)<<12, vpn1=(t>>22)&0x3FFu;
        unsigned p1a=root+vpn1*4u, p1=*(volatile unsigned*)p1a;
        ps("\r\n  rootPT="); ph(root); ps(" PTE1@"); ph(p1a); ps("="); ph(p1);
        if((p1&1u)&&!(p1&0xAu)){
            unsigned l0=((p1>>10)&0x3FFFFFu)<<12, vpn0=(t>>12)&0x3FFu;
            unsigned p0a=l0+vpn0*4u;
            ps(" PTE0@"); ph(p0a); ps("="); ph(*(volatile unsigned*)p0a);
        } else if(!(p1&1u)) ps(" (VA UNGEMAPPT)");
    }
    ps("\r\n");
    for(;;) __asm__ volatile("wfi");
}
volatile int sbi_seen = 0;   /* vom Watchdog gelesen: hat der Kernel je SBI gerufen? */
volatile unsigned sample_n = 0;   /* Zaehler der PC-Samples */
volatile unsigned last_toc = 0;   /* zuletzt gesehener SDRAM-Timeout-Zaehler */
volatile unsigned last_pc = 0xFFFFFFFFu;  /* zuletzt gedruckter PC (Dedup) */
volatile unsigned quiet_n = 0;    /* Zaehler ungeaenderter Samples (fuer Heartbeat) */
volatile unsigned last_wedge = 0; /* zuletzt gesehener Wedge-Max (Dedup) */
/* M-Timer-Behandlung: Watchdog, solange der Kernel noch nichts ueber SBI gesagt hat.
   M-Interrupts greifen in S-Mode immer -> faengt einen stummen Hang und zeigt, WO. */
/* PC-Sampler: bei jedem M-Timer-Tick den unterbrochenen S-Mode-mepc drucken + neu
   armen. Zeigt direkt, WO der Kernel laeuft: fortschreitende PCs = er arbeitet;
   immer dieselben = Schleife (dann ist das die Hang-Stelle); KEINE Samples = Kern
   kommt nicht in S_FETCH (echter Wedge). Erste paar Samples zeigen satp mit. */
void m_timer(void){
    unsigned e,s; __asm__ volatile("csrr %0,mepc":"=r"(e));
    __asm__ volatile("csrr %0,satp":"=r"(s));
    sample_n++;
    /* DEDUP-SAMPLER (kein '.'-Flood -> FT2232 bleibt wach): PC nur drucken, wenn er sich
       gegenueber dem zuletzt gedruckten AENDERT (+satp-Flag b/p). Bleibt der PC stehen
       (Hang), wird nur selten ein Heartbeat '.' gedruckt -> zeigt, dass der M-Timer noch
       feuert (Kern fetcht noch) vs. echte Stille (Kern kommt nicht mehr in S_FETCH).
       SDRAM-Timeout-Zaehler/Adresse nur bei AENDERUNG -> "T#<n>@<addr>". So ist die
       zuletzt gedruckte PC-Zeile die Hang-Stelle, und T# zeigt, ob/wo der Wedge-Breaker griff. */
    if(e != last_pc){
        last_pc = e; quiet_n = 0;
        ps("\r\n"); ph(e); muart_putc(s?'p':'b');
    } else {
        if(((++quiet_n) & 0xFFu) == 0u) muart_putc('.');   /* ~alle 256 ungeaenderten: 1 Heartbeat */
    }
    { unsigned toc=*(volatile unsigned*)0x02006000u;
      if(toc != last_toc){ last_toc=toc; ps(" T#"); ph(toc);
                           ps("@"); ph(*(volatile unsigned*)0x02006004u); } }
    /* Wedge-Detektor: laengstes "kein-Fetch"-Intervall + FSM-Zustand + PC. Nur bei neuem
       Maximum drucken. State 0..11 = S_FETCH/FWAIT/EXEC/LWAIT/SWAIT/DIV/AMO_LD/AMO_ST/
       SC_ST/TR_L1W/TR_L2W/TR_AD. Zeigt, WO der Kern am laengsten festhing (= warum der
       Adapter-Timeout evtl. nicht griff). */
    { unsigned w=*(volatile unsigned*)0x02007000u;   /* {state[31:28], max[27:0]} */
      if(w != last_wedge){ last_wedge=w;
          ps(" W st="); ph(w>>28); ps(" max="); ph(w & 0x0FFFFFFFu);
          ps("@"); ph(*(volatile unsigned*)0x02007004u); } }
    /* neu armen: ~1,85 ms (50000 Takte @27MHz) -> kein Flood, feine genug fuer die
       Boot-Phasen (clear_bss ~90ms, Relocation, Hang). */
    { volatile unsigned *mt=(volatile unsigned*)0x0201BFF8u;
      volatile unsigned *mc=(volatile unsigned*)MTIMECMP;
      unsigned lo,hi,hi2; do{hi=mt[1];lo=mt[0];hi2=mt[1];}while(hi!=hi2);
      unsigned nlo=lo+8100000u, nhi=hi+(nlo<lo?1u:0u);   /* ~300ms: stoert clear_bss nicht */
      mc[1]=0xFFFFFFFFu; mc[0]=nlo; mc[1]=nhi; }
}
void sbi_c(void){
    unsigned eid=mctx[R_A7], fid=mctx[R_A6];
    unsigned a0=mctx[R_A0], a1=mctx[R_A1];
    long err=0, val=0;
    static int first=1;
    sbi_seen=1;
    if(first){ first=0; ps("\r\n[SBI: erster ecall eid="); ph(eid); ps("]\r\n"); }
    switch(eid){
    case 1: muart_putc(a0); mctx[R_A0]=0; return;
    case 2: { volatile unsigned *st=(volatile unsigned*)UART_STAT;
        if((*st)&2u) mctx[R_A0]=(*(volatile unsigned*)0x02000014u)&0xFFu; else mctx[R_A0]=(unsigned)-1; return; }
    case 0: mset_timer(a0,a1); mctx[R_A0]=0; return;
    case 8: muart_putc('$'); for(;;) __asm__ volatile("wfi");
    case EXT_BASE:
        switch(fid){ case 0: val=0x2; break; case 1: val=0x4E53; break; case 2: val=1; break;
            case 3: val=(a0==EXT_TIME||a0==EXT_RFNC||a0==EXT_HSM||a0==EXT_SRST||a0==EXT_BASE||a0==0||a0==1||a0==2||a0==8)?1:0; break;
            default: val=0; } break;
    case EXT_TIME: if(fid==0) mset_timer(a0,a1); else err=-2; break;
    case EXT_RFNC: __asm__ volatile("sfence.vma"); break;
    case EXT_HSM: if(fid==2) val=0; else err=-2; break;
    case EXT_SRST: muart_putc('$'); for(;;) __asm__ volatile("wfi");
    default: err=-2; break;
    }
    mctx[R_A0]=(unsigned)err; mctx[R_A1]=(unsigned)val;
}
__asm__(
".globl m_trap\n""m_trap:\n"
"  csrrw t0, mscratch, t0\n"
"  sw ra,0(t0)\n sw t1,4(t0)\n sw t2,8(t0)\n"
"  sw a0,12(t0)\n sw a1,16(t0)\n sw a2,20(t0)\n sw a3,24(t0)\n"
"  sw a4,28(t0)\n sw a5,32(t0)\n sw a6,36(t0)\n sw a7,40(t0)\n"
"  sw t3,44(t0)\n sw t4,48(t0)\n sw t5,52(t0)\n sw t6,56(t0)\n sw sp,64(t0)\n"
"  csrr t1, mscratch\n sw t1,60(t0)\n csrw mscratch, t0\n"
"  csrr t1, mcause\n bltz t1, mt_irq\n"
"  li t2, 9\n bne t1, t2, mt_diag\n"
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n"
"  call sbi_c\n la t0, mctx\n"
"  csrr t1, mepc\n addi t1,t1,4\n csrw mepc, t1\n"
"  lw ra,0(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t1,4(t0)\n lw t0,60(t0)\n mret\n"
"mt_diag:\n""  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n  call mdiag\n"
"mt_irq:\n""  andi t1, t1, 0xff\n li t2, 7\n bne t1, t2, mt_idone\n"
"  la sp, m_stack\n li t1, 2048\n add sp, sp, t1\n  call m_timer\n"
"mt_idone:\n""  la t0, mctx\n"
"  lw ra,0(t0)\n lw t1,4(t0)\n lw t2,8(t0)\n"
"  lw a0,12(t0)\n lw a1,16(t0)\n lw a2,20(t0)\n lw a3,24(t0)\n"
"  lw a4,28(t0)\n lw a5,32(t0)\n lw a6,36(t0)\n lw a7,40(t0)\n"
"  lw t3,44(t0)\n lw t4,48(t0)\n lw t5,52(t0)\n lw t6,56(t0)\n"
"  lw sp,64(t0)\n lw t0,60(t0)\n mret\n");
extern void m_trap(void);
#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

#define KERNEL_LOAD 0x80000000u
#define DTB_LOAD    0x807F0000u

void main(void){
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0x222);
    /* medeleg: Exceptions nach S-Mode delegieren, die Linux selbst behandelt.
       ENTSCHEIDEND: Bit 12 (Instruction Page Fault) MUSS delegiert sein, sonst
       stiehlt M-Mode den Relocation-Trap des Kernel-Head (stvec->virtuelle Adresse).
       0xB1FB = Bits 0,1,3,4,5,6,7,8,12,13,15. NICHT delegiert: Bit 2 (Illegal Instr,
       als M-Diagnosenetz), Bit 9 (S-ecall -> unser SBI), Bit 11 (M-ecall).
       KORREKT: medeleg=0xB1FB -> HW delegiert den Relocation-Fault sauber nach S
       (Register bleiben erhalten!). Die frueher genutzte Hand-Weiterleitung via
       C-mdiag (medeleg=0) zerstoerte a2 -> Kernel lud Garbage-satp -> kuenstlicher
       Wedge. Jetzt sauber + PC-Sampler zeigt den ECHTEN Hang. */
    CSRW(medeleg, 0xB1FBu);

    ps("\r\n== Kernel von SD laden (FAT32) ==\r\n");
    { int r=-1; for(int t=0;t<8 && r!=1;t++) r=sd_init();
      if(r!=1){ ps("SD nicht bereit (CTRL="); ph(SD_CTRL); ps(")\r\n"); for(;;){} } }
    ps("SD bereit.\r\n");
    if(!fat_mount()){ ps("FAT32-Mount fehlgeschlagen\r\n"); for(;;){} }

    ps("Lade IMAGE -> 0x80000000 ...\r\n");
    unsigned ksz = load_file("IMAGE      ", (unsigned char*)KERNEL_LOAD);
    if(!ksz){ ps("IMAGE nicht gefunden auf der Karte!\r\n"); for(;;){} }
    ps("Lade BOARD.DTB -> 0x807F0000 ...\r\n");
    unsigned dsz = load_file("BOARD   DTB", (unsigned char*)DTB_LOAD);
    if(!dsz){ ps("BOARD.DTB nicht gefunden!\r\n"); for(;;){} }

    ps("Geladen. ksz="); pd(ksz); ps(" dsz="); pd(dsz); ps("\r\nK[0..3]:");
    for(int i=0;i<4;i++){ muart_putc(' '); ph(((volatile unsigned*)KERNEL_LOAD)[i]); }
    ps(" DTB0="); ph(((volatile unsigned*)DTB_LOAD)[0]);
    ps("\r\nStarte Linux (S-Mode)...\r\n");

    /* PC-Sampler AUS (MTIE bleibt 0). Der A_LOW-Deadlock ist gefixt -> der Kernel
       bootet durch MMU+Relocation+SBI-Init bis in printk/number(). Ohne Sampler-IRQs
       (die Store-Schleifen stoeren koennen) soll der Kernel die erste Meldung ueber die
       SBI-Konsole ausgeben -> echte Linux-Boot-Ausgabe. */
    ps(" [Sampler AUS - echte Linux-Konsole erwartet]\r\n");

    { unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
    CSRW(mepc, KERNEL_LOAD);
    { register unsigned a0r __asm__("a0")=0u;
      register unsigned a1r __asm__("a1")=DTB_LOAD;
      __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
    for(;;){}
}
