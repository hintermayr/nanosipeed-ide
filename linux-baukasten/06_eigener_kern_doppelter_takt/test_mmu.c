/* test_mmu.c – selbstprüfender Test der Sv32-MMU (M5).
   Baut Seitentabellen: Identity-Megapage (VA 0..4MB = PA, RWX, S-Mode),
   4-KB-Remap (VA 0x800000 -> PA 0x10000, RW), RO-Seite (VA 0x801000 -> 0x11000,
   R), und lässt VA 0xC00000 ungemappt. Schaltet satp ein, wechselt per mret nach
   S-Mode und prüft dort: Übersetzung (Rücklesen über Identity), Store-Page-Fault
   (RO), Load-Page-Fault (ungemappt). Faults werden vom M-Handler protokolliert.
   Ausgabe "PASS n/n". Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

/* savearea: 0=t1 1=t2 3=cause(off12) 4=tval(off16) 8=cont(off32); 10..=Records */
volatile unsigned savearea[16];
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); ph(total); } }while(0)

extern void m_handler(void);
extern void s_entry(void);
extern void cont(void);

/* 4-KB-ausgerichtete Seitentabellen (Sv32: 1024 Einträge je 4 Byte = 4 KiB) */
unsigned root[1024] __attribute__((aligned(4096)));
unsigned l2[1024]   __attribute__((aligned(4096)));

/* PTE-Flags */
#define V 1u
#define R 2u
#define W 4u
#define X 8u
#define U 16u
#define A 64u
#define D 128u
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))
#define PTR(phys)     ((((phys)>>12)<<10) | V)

__asm__(
".globl m_handler\n"
"m_handler:\n"
"  csrrw t0, mscratch, t0\n"
"  sw t1, 0(t0)\n  sw t2, 4(t0)\n"
"  csrr t1, mcause\n sw t1, 12(t0)\n"
"  csrr t2, mtval\n  sw t2, 16(t0)\n"
"  li   t2, 9\n      beq t1, t2, m_esc\n"      /* ecall-from-S -> cont */
"  csrr t2, mepc\n   addi t2,t2,4\n csrw mepc, t2\n"  /* Fault: Befehl überspringen */
"  lw   t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
"m_esc:\n"
"  lw   t2, 32(t0)\n lw t1, 0(t0)\n  csrrw t0, mscratch, t0\n  jr t2\n"
);

#define CSRR(csr)   ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

void s_entry(void){
    volatile unsigned *rw = (volatile unsigned*)0x00800000u;
    *rw = 0xCAFEBABEu;                                  /* -> PA 0x10000 */
    savearea[10] = *(volatile unsigned*)0x00010000u;    /* Rücklesen über Identity */
    savearea[3]=0;
    *(volatile unsigned*)0x00801000u = 1u;              /* RO -> Store-Page-Fault (15) */
    savearea[11]=savearea[3]; savearea[12]=savearea[4];
    savearea[3]=0;
    { volatile unsigned z = *(volatile unsigned*)0x00C00000u; (void)z; } /* ungemappt -> Load-Fault (13) */
    savearea[13]=savearea[3]; savearea[14]=savearea[4];

    /* --- TLB: Treffer + sfence-Flush --- */
    savearea[5] = *(volatile unsigned*)0x0081F000u;     /* 1. Zugriff -> fuellt TLB (alte Seite) */
    l2[31] = LEAF(0x00015000u, V|R|W|A|D);              /* PTE im Speicher auf NEUE Seite aendern */
    savearea[6] = *(volatile unsigned*)0x0081F000u;     /* OHNE sfence -> TLB-Treffer: alte Seite */
    __asm__ volatile("sfence.vma");                     /* TLB leeren */
    savearea[7] = *(volatile unsigned*)0x0081F000u;     /* MIT sfence -> neue Seite */

    __asm__ volatile("ecall");                          /* -> M -> cont */
}

void cont(void){
    CHK(savearea[10]==0xCAFEBABEu);   /* 4-KB-Übersetzung + Rücklesen */
    CHK(savearea[11]==15u);           /* Store-Page-Fault-Ursache */
    CHK(savearea[12]==0x00801000u);   /* stval */
    CHK(savearea[13]==13u);           /* Load-Page-Fault-Ursache */
    CHK(savearea[14]==0x00C00000u);   /* stval */
    CHK(savearea[5]==0xAAAA0000u);    /* TLB: Erstzugriff liefert alte Seite */
    CHK(savearea[6]==0xAAAA0000u);    /* TLB-Treffer: alte Seite trotz geaenderter PTE (ohne sfence) */
    CHK(savearea[7]==0xBBBB1111u);    /* nach sfence.vma: neue Seite sichtbar (Flush ok) */
    ps("PASS "); ph(pass); pc('/'); ph(total); pc('\n');
    for(;;){}
}

void main(void){
    int i; unsigned ms;
    ps("M5\n");
    if (((unsigned)root & 0xFFFu) || ((unsigned)l2 & 0xFFFu)) { ps("ALIGN-FAIL\n"); for(;;){} }
    for (i=0;i<1024;i++){ root[i]=0; l2[i]=0; }

    root[0] = LEAF(0x00000000u, V|R|W|X|A|D);   /* Identity 0..4MB (S-Mode, kein U) */
    root[2] = PTR((unsigned)l2);                /* VA 0x800000.. -> l2 */
    l2[0]   = LEAF(0x00010000u, V|R|W|A|D);     /* VA 0x800000 -> 0x10000 RW */
    l2[1]   = LEAF(0x00011000u, V|R|A);         /* VA 0x801000 -> 0x11000 RO */
    /* root[3] (VA 0xC00000) bleibt 0 = ungemappt */

    /* TLB-Test: VA 0x81F000 (l2-Index 31, TLB-Index 31 -> keine Kollision mit den
       niedrig liegenden Code-/Tabellen-Seiten). Start: -> PA 0x14000. */
    l2[31]  = LEAF(0x00014000u, V|R|W|A|D);
    *(volatile unsigned*)0x00014000u = 0xAAAA0000u;   /* Wert der ALTEN Seite */
    *(volatile unsigned*)0x00015000u = 0xBBBB1111u;   /* Wert der NEUEN Seite */

    CSRW(mtvec, (unsigned)&m_handler);
    CSRW(mscratch, (unsigned)savearea);
    savearea[8] = (unsigned)&cont;

    CSRW(satp, (1u<<31) | (((unsigned)root)>>12));   /* Sv32 an */
    __asm__ volatile("sfence.vma");

    ms = CSRR(mstatus); ms = (ms & ~0x1800u) | 0x0800u; CSRW(mstatus, ms); /* MPP=S */
    CSRW(mepc, (unsigned)&s_entry);
    __asm__ volatile("mret");                         /* -> S-Mode, Übersetzung aktiv */
    for(;;){}
}
