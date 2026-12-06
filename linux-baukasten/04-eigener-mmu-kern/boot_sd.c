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
static void con_putc(unsigned c);           /* HDMI-Textkonsole (unten definiert) */
static inline void muart_putc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){}
    *(volatile unsigned*)UART_TX = c&0xFFu;
    con_putc(c);                            /* Ausgabe zusaetzlich auf den HDMI-Schirm */
}
static void ps(const char*s){ while(*s) muart_putc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){muart_putc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) muart_putc(b[--n]); }
/* Spalten-Ausgabe: psw = String linksbuendig auf Breite w, pdw = Dezimal rechtsbuendig. */
static void psw(const char*s,int w){ int n=0; while(*s){ muart_putc((unsigned)*s++); n++; } while(n<w){ muart_putc(' '); n++; } }
static void pdw(unsigned v,int w){ unsigned t=v; int n=1; while(t>=10u){ t/=10u; n++; } while(n<w){ muart_putc(' '); n++; } pd(v); }
static void ph(unsigned v){ int i; muart_putc('0'); muart_putc('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; muart_putc(d<10?'0'+d:'A'+d-10); } }

/* ---------- HDMI-Textkonsole + PS/2 (console_hdmi @ 0x02008000) ----------
   80x60 Zeichen, gruen auf schwarz. Gescrollt wird in HARDWARE: die Firmware
   verschiebt nur den Lese-Offset (SCROLL-Register = physische Zeile ganz oben)
   und leert die neu freigewordene unterste Zeile (80 Writes). Dadurch entfaellt
   das Vollbild-Neuschreiben (~4800 Writes/Zeile), das beim Scrollen mit dem
   Video-Leseport kollidierte und den Text verwischte (Read-during-Write). Das
   Text-RAM ist ein Ringpuffer: die logische Zeile r liegt physisch bei
   (con_base+r) mod 60. Jede UART-Ausgabe wird per con_putc gespiegelt -> die
   komplette hvc0-Konsole steht am Monitor. PS/2-Scancodes (Set 2) werden zu
   ASCII und als Tastatureingabe an den SBI-getchar-Pfad gegeben. */
#define CON 0x02008000u
#define CON_ADDR   (*(volatile unsigned*)(CON+0x00u))
#define CON_CHAR   (*(volatile unsigned*)(CON+0x04u))
#define CON_ATTR   (*(volatile unsigned*)(CON+0x08u))
#define CON_KEY    (*(volatile unsigned*)(CON+0x0Cu))
#define CON_SCROLL (*(volatile unsigned*)(CON+0x10u))   /* Hardware-Scroll-Offset */
#define CON_COLS  80
#define CON_ROWS  60
#define CON_CELLS 4800
static int con_row, con_col, con_ready;
static int con_base;                        /* physische Zeile ganz oben (Ring, 0..59) */

/* logische Zelle (r,c) -> physische Ring-Zelle */
static int con_phys(int r, int c){
    int pr = con_base + r;
    if(pr >= CON_ROWS) pr -= CON_ROWS;
    return pr*CON_COLS + c;
}
static void con_cell(int cell, unsigned ch){ CON_ADDR=(unsigned)cell; CON_CHAR=ch&0xFFu; }
static void con_clear(void){
    int i;
    CON_ATTR=0x03u;                                 /* gruen auf schwarz */
    con_base=0; CON_SCROLL=0;                        /* Ring zuruecksetzen */
    CON_ADDR=0; for(i=0;i<CON_CELLS;i++) CON_CHAR=' ';   /* Auto-Inkrement der HW */
    con_row=0; con_col=0; con_ready=1;
}
static void con_scroll(void){
    int c, clr=con_base;                     /* alte oberste phys. Zeile -> neue unterste */
    CON_ADDR=(unsigned)(clr*CON_COLS);               /* nur diese eine Zeile leeren */
    for(c=0;c<CON_COLS;c++) CON_CHAR=' ';            /* 80 Writes statt 4800 */
    con_base++; if(con_base>=CON_ROWS) con_base=0;
    CON_SCROLL=(unsigned)con_base;                   /* Lese-Offset verschieben (HW-Scroll) */
}
static void con_newline(void){
    con_col=0; con_row++;
    if(con_row>=CON_ROWS){ con_scroll(); con_row=CON_ROWS-1; }
}
static void con_putc(unsigned c){
    if(!con_ready) return;
    c&=0xFFu;
    if(c=='\n'){ con_newline(); return; }
    if(c=='\r'){ con_col=0; return; }
    if(c=='\b'){ if(con_col>0){ con_col--; con_cell(con_phys(con_row,con_col),' '); } return; }
    if(c=='\t'){ int n=8-(con_col&7); while(n-->0) con_putc(' '); return; }
    if(c<0x20u||c>0x7Eu) return;                    /* Steuerzeichen ignorieren */
    { con_cell(con_phys(con_row,con_col), c);
      if(++con_col>=CON_COLS) con_newline(); }
}

/* PS/2-Set-2-Scancode -> ASCII (Make-Codes). 0 = keine Taste. Shift-Varianten
   nur fuer Symbole/Ziffern; Buchstaben werden per Grossschreibung abgeleitet. */
static const unsigned char sc2[256] = {
    [0x1C]='a',[0x32]='b',[0x21]='c',[0x23]='d',[0x24]='e',[0x2B]='f',[0x34]='g',
    [0x33]='h',[0x43]='i',[0x3B]='j',[0x42]='k',[0x4B]='l',[0x3A]='m',[0x31]='n',
    [0x44]='o',[0x4D]='p',[0x15]='q',[0x2D]='r',[0x1B]='s',[0x2C]='t',[0x3C]='u',
    [0x2A]='v',[0x1D]='w',[0x22]='x',[0x35]='y',[0x1A]='z',
    [0x16]='1',[0x1E]='2',[0x26]='3',[0x25]='4',[0x2E]='5',[0x36]='6',[0x3D]='7',
    [0x3E]='8',[0x46]='9',[0x45]='0',
    [0x4E]='-',[0x55]='=',[0x5D]='\\',[0x54]='[',[0x5B]=']',[0x4C]=';',[0x52]='\'',
    [0x41]=',',[0x49]='.',[0x4A]='/',[0x0E]='`',
    [0x29]=' ',[0x5A]='\r',[0x66]='\b',[0x0D]='\t',[0x76]=27
};
static const unsigned char sc2s[256] = {
    [0x16]='!',[0x1E]='@',[0x26]='#',[0x25]='$',[0x2E]='%',[0x36]='^',[0x3D]='&',
    [0x3E]='*',[0x46]='(',[0x45]=')',
    [0x4E]='_',[0x55]='+',[0x5D]='|',[0x54]='{',[0x5B]='}',[0x4C]=':',[0x52]='"',
    [0x41]='<',[0x49]='>',[0x4A]='?',[0x0E]='~'
};
static int ps2_shift, ps2_brk, ps2_ext;   /* BSS, genullt */
static int con_getkey(void){
    unsigned k=CON_KEY;
    if(!(k&0x80000000u)) return -1;               /* keine Taste anstehend */
    unsigned sc=k&0xFFu;
    if(sc==0xE0u){ ps2_ext=1; return -1; }         /* Extended-Prefix (Pfeile) ignorieren */
    if(sc==0xF0u){ ps2_brk=1; return -1; }          /* Break-Prefix */
    if(ps2_brk){ ps2_brk=0; ps2_ext=0;
        if(sc==0x12u||sc==0x59u) ps2_shift=0;        /* Shift losgelassen */
        return -1; }
    if(ps2_ext){ ps2_ext=0; return -1; }            /* Extended-Make verwerfen */
    if(sc==0x12u||sc==0x59u){ ps2_shift=1; return -1; }  /* Shift gedrueckt */
    int a=sc2[sc];
    if(!a) return -1;
    if(ps2_shift){
        if(a>='a'&&a<='z') a=a-'a'+'A';
        else { int s=sc2s[sc]; if(s) a=s; }
    }
    return a;
}
/* Kombinierte Eingabe fuer SBI-getchar: zuerst UART, dann PS/2-Tastatur. */
static int con_getchar(void){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    /* Konsolen-Capture (0x02000018 bit0): wenn nsh die UART-RX-FIFO exklusiv
       braucht (rx-Deploy), hier NICHT poppen -> der Kernel (hvc0/khvcd via SBI
       getchar bzw. DBCN) stiehlt keine Bytes mehr, alle bleiben fuer nsh. PS/2
       bleibt erlaubt (eigene Quelle). */
    if(!(*(volatile unsigned*)0x02000018u & 1u)){
        if((*st)&2u) return (*(volatile unsigned*)0x02000014u)&0xFFu;
    }
    return con_getkey();
}

/* ---------- SD (sd_mac @ 0x02004000) ---------- */
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))
#define SD_DIV  (*(volatile unsigned*)(SD+0x14u))
/* SPI-Halbbit-Teiler: Reset=34 (langsam, Init-tauglich <=400kHz-Klasse). NACH der
   Karten-Init auf 4 umschalten -> SPI-Takt sysclk/8 (~5 MHz @40,5 MHz) -> der
   5,2-MB-Kernel laedt in ~15s statt ~2min. Nur Datenphase, Init bleibt langsam. */
#define SD_FAST_DIV 4u
static int sd_init(void){ SD_CTRL=1u; unsigned t=0; while(SD_CTRL&1u){ if(++t>8000000u) return -1; } return (SD_CTRL&2u)?1:0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
/* Block DIREKT ins SDRAM lesen, aber als ausgerichtete 32-Bit-WORTE schreiben
   (je 4 Bytes zu einem Wort zusammengesetzt), NICHT byteweise. Grund: byteweise
   Schreibzugriffe ins SDRAM laufen ueber den DQM-maskierten Schreibpfad, der am
   GW2AR-Die bei 40,5 MHz marginal ist -> einzelne Bytes kippen -> Muell im Image
   -> illegal-instruction-Trap (z.B. mepc~0x8038xxxx, mtval=0xCC..). Vollwort-
   Schreibzugriffe (wstrb=0xF, DQM=0) umgehen das. dst muss wortausgerichtet sein. */
static void sd_read_word(unsigned blk, volatile unsigned *dst){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0;
    for(int i=0;i<128;i++){
        unsigned b0=SD_BUF, b1=SD_BUF, b2=SD_BUF, b3=SD_BUF;
        dst[i] = b0 | (b1<<8) | (b2<<16) | (b3<<24);
    }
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
    return (bps==512u);   /* FAT-Details nicht mehr ausgeben (haelt den Boot-Screen tabellarisch) */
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
                    /* Fundmeldung je Datei entfaellt -> Dateiname/Groesse/Adresse stehen
                       gesammelt in der Lade-Tabelle in main (tabellarischer Boot-Screen). */
                    /* Cluster-Kette nach dst lesen. Ziel ist SDRAM (wortausgerichtet)
                       -> als 32-Bit-WORTE schreiben (umgeht den DQM-Byte-Pfad). */
                    unsigned cl=fclus; volatile unsigned *p=(volatile unsigned*)dst; unsigned got=0;
                    while(cl>=2u && cl<0x0FFFFFF8u){
                        unsigned fsec = data_start + (cl-2u)*spc;
                        for(unsigned k=0;k<spc;k++){ sd_read_word(fsec+k, p); p+=128; got+=512; }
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
#define EXT_DBCN 0x4442434Eu   /* "DBCN" Debug Console (moderne Kernel-Konsole) */
#define MTIMECMP 0x02014000u
#define MTIME    0x0201BFF8u
/* Mindestabstand zwischen zwei Timer-IRQs. Fordert der Kernel (z.B. beim
   clocksource-Wechsel, wenn der hrtimer verpasste Ticks aufholen will) Deadlines in der
   Vergangenheit/sofort an, entsteht sonst ein Catch-up-Interrupt-Sturm (Hang bei
   timekeeping_notify+0xc8). Wir kappen daher die IRQ-Rate auf <= ~1/100ms. Die Uhr selbst
   (rdtime) bleibt exakt - nur die Tick-Granularitaet wird grob. Als Sicherheitsnetz auch
   mit TLB + 40,5 MHz beibehalten (triggert jetzt aber praktisch nie). */
#define MIN_DELTA 4050000ull   /* ~100 ms @ 40.5 MHz (sysclk-skaliert; ~10 IRQ/s) */
static unsigned long long rd_mtime(void){
    volatile unsigned *t=(volatile unsigned*)MTIME; unsigned hi,lo,hi2;
    do{ hi=t[1]; lo=t[0]; hi2=t[1]; }while(hi!=hi2);
    return ((unsigned long long)hi<<32)|lo;
}
static int clamp_shown=0;
static void mset_timer(unsigned lo, unsigned hi){
    volatile unsigned *cmp=(volatile unsigned*)MTIMECMP;
    unsigned long long req=((unsigned long long)hi<<32)|lo;
    unsigned long long floor=rd_mtime()+MIN_DELTA;
    if(req<floor){ req=floor;
        if(!clamp_shown){ clamp_shown=1; ps("\r\n[Timer-Clamp aktiv: Deadline war Vergangenheit -> +100ms]\r\n"); } }
    cmp[1]=0xFFFFFFFFu; cmp[0]=(unsigned)req; cmp[1]=(unsigned)(req>>32);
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
    /* ECHTER BOOT: M-Timer-IRQ als Supervisor-Timer-IRQ an S weiterreichen (SBI-Timer):
       MTIE aus, mip.STIP an (mideleg delegiert STIP an S). Kein Sampling. */
    sbi_seen = 1;
    __asm__ volatile("csrc mie,%0"::"r"(0x80u));
    __asm__ volatile("csrs mip,%0"::"r"(0x20u));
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
    case 2: { int ch=con_getchar(); mctx[R_A0]=(ch<0)?(unsigned)-1:(unsigned)ch; return; }
    case 0: mset_timer(a0,a1); mctx[R_A0]=0; return;
    case 8: muart_putc('$'); for(;;) __asm__ volatile("wfi");
    case EXT_BASE:
        switch(fid){ case 0: val=0x3; break; /* SBI-Spec 0.3: erst ab 0.3 registriert der
            Kernel den SRST-Restart-Handler (arch/riscv/kernel/sbi.c: spec>=0.3 && probe SRST)
            -> noetig, damit 'reboot' unseren EXT_SRST-Handler (Warm-Reboot) ausloest. */
            case 1: val=0x4E53; break; case 2: val=1; break;
            case 3: val=(a0==EXT_TIME||a0==EXT_RFNC||a0==EXT_HSM||a0==EXT_SRST||a0==EXT_DBCN||a0==EXT_BASE||a0==0||a0==1||a0==2||a0==8)?1:0; break;
            default: val=0; } break;
    case EXT_DBCN: {   /* Debug Console: fid0=write(len=a0,addr_lo=a1,addr_hi=a2), fid2=write_byte(a0) */
        unsigned a2=mctx[R_A2];
        if(fid==0){ unsigned addr=a1; if(addr>=0xC0000000u) addr-=0x40000000u; (void)a2;
            volatile unsigned char* p=(volatile unsigned char*)addr;
            for(unsigned i=0;i<a0;i++) muart_putc(p[i]); val=a0; }
        else if(fid==2){ muart_putc(a0); }
        else if(fid==1){                 /* console_read: UART + PS/2 in Puffer fuellen */
            unsigned addr=a1; if(addr>=0xC0000000u) addr-=0x40000000u;
            volatile unsigned char* p=(volatile unsigned char*)addr;
            unsigned n=0; int ch;
            while(n<a0 && (ch=con_getchar())>=0){ p[n++]=(unsigned char)ch; }
            val=n; }
        else err=-2;
        break; }
    case EXT_TIME: if(fid==0) mset_timer(a0,a1); else err=-2; break;
    case EXT_RFNC: __asm__ volatile("sfence.vma"); break;
    case EXT_HSM: if(fid==2) val=0; else err=-2; break;
    case EXT_SRST:
        muart_putc('$');
        if(a0==0){ for(;;) __asm__ volatile("wfi"); }   /* a0=0: SHUTDOWN -> anhalten */
        /* a0=1/2: COLD/WARM_REBOOT -> Firmware neu starten. Das laedt IMAGE frisch
           von SD (also ein evtl. per 'rx' neu deploytes) und bootet es. M-Stack
           zuruecksetzen und nach main springen; der Trap-Frame wird verworfen. */
        ps("\r\n[SRST: Reboot -> Firmware neu laden]\r\n");
        __asm__ volatile("la sp, m_stack\n li t0, 2048\n add sp, sp, t0\n j main\n");
        for(;;){}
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

/* ---- Peripherie-Power-On-Selbsttest (eigene MMIO-Module 0x0200A..0x0200D) ----
   Laeuft in M-Mode mit direktem MMIO (kein MMU), bevor Linux startet. Prueft die
   Registerlogik der 4 Zusatzmodule im echten Bitstream und meldet je eine Zeile.
   Mit angeschlossener Hardware zeigen NeoPixel/DS18B20/Encoder/IR echtes Verhalten. */
static void periph_post(void){
    volatile unsigned *WS=(volatile unsigned*)0x0200A000u;
    volatile unsigned *OW=(volatile unsigned*)0x0200B000u;
    volatile unsigned *QD=(volatile unsigned*)0x0200C000u;
    volatile unsigned *IR=(volatile unsigned*)0x0200D000u;
    int all=1, ok; unsigned s;
    ps("\r\n== Peripherie-POST (0x0200A..D) ==\r\n");
    ps(" "); psw("Modul",9); psw("Status",8); psw("STAT",12); ps("Detail\r\n");
    WS[0x10/4]=7; ok=((WS[0x14/4]&0xF)==7); all&=ok;
    ps(" "); psw("WS2812",9); ps(ok?"[ OK ]  ":"[ -- ]  "); ph(WS[0x0C/4]); ps("  COUNT=7\r\n");
    WS[0x04/4]=0; WS[0x00/4]=0x00001000u; WS[0x10/4]=1; WS[0x08/4]=1;  /* Pixel0 schwaches Gruen, START */
    QD[0x08/4]=1; ok=(QD[0x00/4]==0); all&=ok;
    ps(" "); psw("Encoder",9); ps(ok?"[ OK ]  ":"[ -- ]  "); ph(QD[0x04/4]); ps("  POS=0 nach Reset\r\n");
    s=IR[0x04/4]; ok=((s&1)==0)&&((s&4)==0); all&=ok;
    ps(" "); psw("IR-NEC",9); ps(ok?"[ OK ]  ":"[ -- ]  "); ph(s); ps("  ready/err=0\r\n");
    OW[0x00/4]=0; for(volatile unsigned i=0;i<200000u;i++){}            /* RESET, ~7ms warten */
    s=OW[0x04/4]; ok=((s&1)==0); all&=ok;
    ps(" "); psw("1-Wire",9); ps(ok?"[ OK ]  ":"[ -- ]  "); ph(s); ps("  busy=0 (bit1=presence)\r\n");
    ps(all?" POST: alle Registertests OK\r\n":" POST: FEHLER\r\n");
}

void main(void){
    /* satp=0 (Bare-Mode): beim Kaltstart ohnehin 0, aber nach einem Warm-Reboot
       (SRST -> j main) haelt satp noch die alte Linux-Seitentabelle. Der RISC-V-
       Kernel-Entry erwartet S-Translation AUS -> hier sauber zuruecksetzen. */
    CSRW(satp,0);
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

    con_clear();                          /* HDMI-Textkonsole aktivieren (con_ready=1) */
    periph_post();                        /* Zusatz-Peripherie (0x0200A..D) im Bitstream pruefen */
    ps("\r\n== SD / Kernel laden (FAT32) ==\r\n");
    { int r=-1; for(int t=0;t<8 && r!=1;t++) r=sd_init();
      if(r!=1){ ps(" SD         [FEHLER] CTRL="); ph(SD_CTRL); ps("\r\n"); for(;;){} } }
    SD_DIV = SD_FAST_DIV;                 /* nach Init: SPI auf schnell umschalten */
    ps(" SD         [ OK ]  SPI-Teiler="); pd(SD_FAST_DIV); ps("\r\n");
    if(!fat_mount()){ ps(" FAT32      [FEHLER] Mount\r\n"); for(;;){} }

    ps(" Lade IMAGE     ");
    unsigned ksz = load_file("IMAGE      ", (unsigned char*)KERNEL_LOAD);
    if(!ksz){ ps(" IMAGE nicht gefunden auf der Karte!\r\n"); for(;;){} }
    ps(" Lade BOARD.DTB ");
    unsigned dsz = load_file("BOARD   DTB", (unsigned char*)DTB_LOAD);
    if(!dsz){ ps(" BOARD.DTB nicht gefunden!\r\n"); for(;;){} }

    /* Lade-Tabelle: Datei | Groesse (Bytes, rechtsbuendig) | Ziel-Adresse */
    ps("\r\n Datei       Groesse    Adresse\r\n");
    ps(" "); psw("IMAGE",11);     pdw(ksz,8); ps(" B   0x80000000\r\n");
    ps(" "); psw("BOARD.DTB",11); pdw(dsz,8); ps(" B   0x807F0000\r\n");
    /* Integritaets-Pruefsumme (Vollwortsumme/-XOR): gleicher Build -> gleiche Summe,
       zeigt ob der SD->SDRAM-Transfer byte-genau war. */
    { volatile unsigned *kw=(volatile unsigned*)KERNEL_LOAD; unsigned nw=ksz>>2;
      unsigned sum=0, xr=0; for(unsigned i=0;i<nw;i++){ unsigned v=kw[i]; sum+=v; xr^=v; }
      ps(" Pruefsumme  sum="); ph(sum); ps(" xor="); ph(xr); ps("\r\n"); }
    ps("\r\nStarte Linux (S-Mode)...\r\n");

    /* Boot: Kernel armt Timer selbst per SBI; m_timer reicht ihn an S weiter.
       DBCN-Konsole gibt die Boot-Meldungen aus. */
    ps(" [Boot: DBCN + Timer-Forwarding]\r\n");

    { unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
    CSRW(mepc, KERNEL_LOAD);
    { register unsigned a0r __asm__("a0")=0u;
      register unsigned a1r __asm__("a1")=DTB_LOAD;
      __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
    for(;;){}
}
