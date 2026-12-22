/* test_m6.c – selbstprüfender Test für CLINT + PLIC (M6).
   Prüft Maschinen-Timer-Interrupt (mcause 0x80000007), Software-Interrupt
   (0x80000003) und externen Interrupt über PLIC-Claim/Complete (0x8000000b).
   ISR als C-Funktion mit interrupt("machine")-Attribut (GCC erzeugt Kontext-
   rettung + mret). Ausgabe "PASS n/n". Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

#define CLINT       0x02010000u
#define MSIP        (*(volatile unsigned*)(CLINT+0x0000u))
#define MTIMECMP_L  (*(volatile unsigned*)(CLINT+0x4000u))
#define MTIMECMP_H  (*(volatile unsigned*)(CLINT+0x4004u))
#define MTIME_L     (*(volatile unsigned*)(CLINT+0xBFF8u))
#define PLIC        0x0C000000u
#define PLIC_PRIO1  (*(volatile unsigned*)(PLIC+0x000004u))
#define PLIC_ENABLE (*(volatile unsigned*)(PLIC+0x002000u))
#define PLIC_THRESH (*(volatile unsigned*)(PLIC+0x200000u))
#define PLIC_CLAIM  (*(volatile unsigned*)(PLIC+0x200004u))
#define TRIG        (*(volatile unsigned*)0x02030000u)   /* TB: externe Quelle 1 auslösen */

#define INC 400u
volatile unsigned tcount=0, sflag=0, eok=0;
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); pd(total);} }while(0)

#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))
#define CSRC(csr,v) __asm__ volatile("csrc "#csr",%0"::"r"(v))
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

void __attribute__((interrupt("machine"))) m_isr(void){
    unsigned c; __asm__ volatile("csrr %0, mcause":"=r"(c));
    if (c & 0x80000000u) {
        unsigned code = c & 0xffu;
        if (code==7u) {                       /* Maschinen-Timer */
            tcount++;
            MTIMECMP_L = MTIME_L + INC;        /* neu scharf stellen */
        } else if (code==3u) {                 /* Maschinen-Software */
            MSIP = 0u; sflag = 1u;
            CSRC(mie, (1u<<3));                /* MSIE aus */
        } else if (code==11u) {                /* extern (PLIC) */
            unsigned id = PLIC_CLAIM;
            if (id==1u) eok = 1u;
            PLIC_CLAIM = id;                   /* complete */
            CSRC(mie, (1u<<11));               /* MEIE aus */
        }
    }
}

void main(void){
    ps("M6\n");
    CSRW(mtvec, (unsigned)&m_isr);
    CSRS(mstatus, (1u<<3));                    /* globales MIE */

    /* --- Timer-Interrupt --- */
    CSRS(mie, (1u<<7));                        /* MTIE */
    MTIMECMP_H = 0u;                           /* oberes Wort nullen (Init = all-ones!) */
    MTIMECMP_L = MTIME_L + INC;
    while (tcount < 3u) { }
    CSRC(mie, (1u<<7));                        /* Timer aus */
    CHK(tcount >= 3u);

    /* --- Software-Interrupt --- */
    CSRS(mie, (1u<<3));                        /* MSIE */
    MSIP = 1u;
    while (!sflag) { }
    CHK(sflag == 1u);

    /* --- externer Interrupt über PLIC --- */
    PLIC_PRIO1  = 1u;
    PLIC_THRESH = 0u;
    PLIC_ENABLE = (1u<<1);                     /* Quelle 1 freigeben */
    CSRS(mie, (1u<<11));                       /* MEIE */
    TRIG = 1u;                                 /* Quelle 1 auslösen (TB) */
    while (!eok) { }
    CHK(eok == 1u);

    ps("PASS "); pd(pass); pc('/'); pd(total); pc('\n');
    for(;;){}
}
