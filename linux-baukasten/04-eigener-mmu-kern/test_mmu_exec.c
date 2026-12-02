/* test_mmu_exec.c – Sv32-MMU-Test fuer GENAU die Pfade, die Linux nutzt, der M5-
   Test aber NICHT abdeckt:
     (1) Instruction-Fetch durch den 2-Ebenen-4-KB-Walk an einer High-VA (0xC0000000),
     (2) A/D-Bit-Rueckschreiben: PTEs werden OHNE A/D angelegt -> Hardware muss sie
         beim Zugriff setzen (Fetch->A, Load->A, Store->A+D).
   Verdacht: der stumme Linux-Hang nach early_pg_dir ist ein Fehler in einem dieser
   Pfade. Ausgabe "PASS n/n". Einstieg main(). Laeuft in iverilog (tb_mmu.v, 512K). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

volatile unsigned savearea[32];   /* 0=t1 1=t2 3=cause 4=tval 8=cont; 20=Fetch-Marker */
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); ph(total); } }while(0)

extern void m_handler(void);
extern void s_entry(void);
extern void cont(void);

unsigned root[1024]   __attribute__((aligned(4096)));
unsigned l2exec[1024] __attribute__((aligned(4096)));
unsigned l2data[1024] __attribute__((aligned(4096)));

#define V 1u
#define R 2u
#define W 4u
#define X 8u
#define A 64u
#define D 128u
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))
#define PTR(phys)     ((((phys)>>12)<<10) | V)

/* Diese Funktion wird ueber eine 4-KB-High-VA (0xC00.....) ausgefuehrt. Sie schreibt
   einen Marker ueber eine ABSOLUTE (niedrige, identisch gemappte) Adresse. */
void __attribute__((noinline,aligned(4))) target(void){ savearea[20]=0x1234ABCDu; }

__asm__(
".globl m_handler\n"
"m_handler:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n  sw t2, 4(t0)\n"
"  csrr t1, mcause\n sw t1, 12(t0)\n"
"  csrr t2, mtval\n  sw t2, 16(t0)\n"
"  li   t2, 9\n      beq t1, t2, m_esc\n"      /* ecall-from-S -> cont */
"  li   t2, 12\n     beq t1, t2, m_esc\n"      /* Instruction-Page-Fault -> cont (abbrechen) */
"  csrr t2, mepc\n   addi t2,t2,4\n csrw mepc, t2\n"  /* sonstiger Fault: Befehl ueberspringen */
"  lw   t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
"m_esc:\n"
"  lw   t2, 32(t0)\n lw t1, 0(t0)\n  csrrw t0, mscratch, t0\n  jr t2\n"
);

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

static unsigned exec_va;

void s_entry(void){
    /* (A) Store an 4-KB-Daten-VA 0x900000 OHNE A/D -> Hardware muss A+D setzen */
    *(volatile unsigned*)0x00900000u = 0xCAFEBABEu;
    savearea[21] = *(volatile unsigned*)0x00020000u;   /* Ruecklesen ueber Identity PA */
    /* (B) Load an derselben Seite -> A bleibt gesetzt */
    savearea[22] = *(volatile unsigned*)0x00900000u;
    /* (C) Fetch: target ueber High-VA aufrufen (4-KB-Walk + A-Rueckschreiben) */
    savearea[20]=0;
    { void (*f)(void) = (void(*)(void))exec_va; f(); }
    /* (D) Punkt 4: Load fuellt TLB mit A (ohne D); Store ist TLB-Treffer ohne D
       -> direktes D-Rueckschreiben aus dem gecachten Eintrag (kein erneuter Walk). */
    savearea[23] = *(volatile unsigned*)0x00901000u;    /* Load -> Walk setzt A, TLB-Eintrag ohne D */
    *(volatile unsigned*)0x00901000u = 0x5A5AA5A5u;     /* Store -> Treffer ohne D -> D-Writeback */
    savearea[24] = *(volatile unsigned*)0x00021000u;    /* Ruecklesen ueber Identity-PA */
    __asm__ volatile("ecall");                          /* -> M -> cont */
}

void cont(void){
    CHK(savearea[20]==0x1234ABCDu);   /* (C) Instruction-Fetch ueber 4-KB-High-VA lief */
    CHK(savearea[21]==0xCAFEBABEu);   /* (A) Store ueber 4-KB-Seite + Rueckschreiben */
    CHK(savearea[22]==0xCAFEBABEu);   /* (B) Load ueber 4-KB-Seite */
    CHK((l2data[0x100]&A)!=0u);       /* A im Daten-PTE von HW gesetzt */
    CHK((l2data[0x100]&D)!=0u);       /* D im Daten-PTE von HW gesetzt (Store) */
    CHK((l2exec[0]&A)!=0u || (l2exec[(exec_va>>12)&0x3FFu]&A)!=0u); /* A im Exec-PTE gesetzt */
    /* (D) Punkt 4: Store landete + D wurde aus dem TLB-Treffer zurueckgeschrieben */
    CHK(savearea[23]==0x11112222u);   /* Load las Startwert (fuellte TLB mit A) */
    CHK(savearea[24]==0x5A5AA5A5u);   /* Store landete (Treffer-Dispatch korrekt) */
    CHK((l2data[0x101]&A)!=0u);       /* A vom Load-Walk */
    CHK((l2data[0x101]&D)!=0u);       /* D aus dem TLB-Treffer-Rueckschreiben (Punkt 4) */
    ps("PASS "); ph(pass); pc('/'); ph(total); pc('\n');
    ps("fetch="); ph(savearea[20]); ps(" dataPTE="); ph(l2data[0x100]);
    ps(" execPTE0="); ph(l2exec[0]); pc('\n');
    for(;;){}
}

void main(void){
    int i; unsigned ms, tpa;
    ps("MMU-EXEC\n");
    for (i=0;i<1024;i++){ root[i]=0; l2exec[i]=0; l2data[i]=0; }

    root[0] = LEAF(0x00000000u, V|R|W|X|A|D);   /* Identity 0..4MB (Harness) */

    /* Daten-4-KB-Seite OHNE A/D: VA 0x900000 -> PA 0x20000, RW */
    root[2]       = PTR((unsigned)l2data);      /* VA 0x800000..0xBFFFFF -> l2data */
    l2data[0x100] = LEAF(0x00020000u, V|R|W);   /* VA 0x900000 -> 0x20000, RW, kein A/D */
    /* (D) Load-dann-Store-Seite OHNE A/D: VA 0x901000 -> PA 0x21000, RW (Punkt-4-Pfad) */
    l2data[0x101] = LEAF(0x00021000u, V|R|W);   /* kein A/D */
    *(volatile unsigned*)0x00021000u = 0x11112222u;  /* Startwert (identisch gemappt) */

    /* Exec-4-KB-Seiten OHNE A/D an High-VA 0xC0000000 (VPN1=0x300) -> target-Seite(n) */
    tpa = ((unsigned)&target) & ~0xFFFu;
    root[0x300]   = PTR((unsigned)l2exec);
    l2exec[0]     = LEAF(tpa,          V|R|X);   /* VA 0xC0000000 -> tpa,       RX, kein A/D */
    l2exec[1]     = LEAF(tpa+0x1000u,  V|R|X);   /* VA 0xC0001000 -> tpa+4K,    RX, kein A/D */
    exec_va = 0xC0000000u | (((unsigned)&target) & 0xFFFu);

    CSRW(mtvec, (unsigned)&m_handler);
    CSRW(mscratch, (unsigned)savearea);
    savearea[8] = (unsigned)&cont;

    CSRW(satp, (1u<<31) | (((unsigned)root)>>12));
    __asm__ volatile("sfence.vma");

    ms = CSRR(mstatus); ms = (ms & ~0x1800u) | 0x0800u; CSRW(mstatus, ms);  /* MPP=S */
    CSRW(mepc, (unsigned)&s_entry);
    __asm__ volatile("mret");
    for(;;){}
}
