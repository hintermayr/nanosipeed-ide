/* test_m9soc.c – Boot-Firmware zum End-zu-End-Test des integrierten SoC-Tops (M9,
   Teil 1). Läuft im BRAM in M-Mode und prüft den gesamten Bus-Verbund:
     1) UART-Konsole (Banner),
     2) SDRAM über die 32<->16-Brücke: Vollwort-Schreiben/Lesen,
     3) SDRAM Read-Modify-Write: byte-genaues Schreiben,
     4) CLINT-Maschinen-Timer-Interrupt.
   Gibt "PASS n/n" aus und sendet den Sentinel '$'. Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
static void ph(unsigned v){ int i; pc('0'); pc('x'); for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10); } }

#define CLINT       0x02010000u
#define MTIMECMP_L  (*(volatile unsigned*)(CLINT+0x4000u))
#define MTIMECMP_H  (*(volatile unsigned*)(CLINT+0x4004u))
#define MTIME_L     (*(volatile unsigned*)(CLINT+0xBFF8u))
#define SDRAM       ((volatile unsigned*)0x80000000u)   /* 32-Bit-Sicht */
#define SDRAM_B     ((volatile unsigned char*)0x80000000u)

#define INC 400u
volatile unsigned tcount=0;
static int pass=0, total=0;
static void chk(int c){ total++; if(c) pass++; else { ps(" FAIL#"); pd(total); pc('\n'); } }

#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))
#define CSRC(csr,v) __asm__ volatile("csrc "#csr",%0"::"r"(v))
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

void __attribute__((interrupt("machine"))) m_isr(void){
    unsigned c; __asm__ volatile("csrr %0, mcause":"=r"(c));
    if ((c & 0x80000000u) && ((c & 0xffu)==7u)) {   /* Maschinen-Timer */
        tcount++;
        MTIMECMP_L = MTIME_L + INC;
    }
}

void main(void){
    unsigned i, a, b;
    ps("\n== SoC-Top M9 (CPU+BRAM+UART+CLINT+PLIC+SDRAM) ==\n");

    /* --- 2) SDRAM Vollwort-Schreiben/Lesen über die 32<->16-Brücke --- */
    ps("SDRAM Vollwort...\n");
    for (i=0;i<8u;i++) SDRAM[i] = 0x1000u*(i+1u) + 0xABCDu;
    for (i=0;i<8u;i++) {
        a = SDRAM[i];
        b = 0x1000u*(i+1u) + 0xABCDu;
        if (a != b) { ps("  idx "); pd(i); ps(" ist "); ph(a); ps(" soll "); ph(b); pc('\n'); }
        chk(a == b);
    }

    /* --- 3) SDRAM Read-Modify-Write: byte-genaues Schreiben --- */
    ps("SDRAM Byte-RMW...\n");
    SDRAM[10] = 0x11223344u;          /* Vollwort als Basis */
    SDRAM_B[10*4 + 0] = 0xAAu;        /* nur unterstes Byte ersetzen */
    a = SDRAM[10];
    chk(a == 0x112233AAu);
    if (a != 0x112233AAu) { ps("  RMW ist "); ph(a); pc('\n'); }

    SDRAM_B[10*4 + 2] = 0x55u;        /* Byte 2 ersetzen -> 0x1155 33AA */
    a = SDRAM[10];
    chk(a == 0x115533AAu);
    if (a != 0x115533AAu) { ps("  RMW2 ist "); ph(a); pc('\n'); }

    /* --- 4) CLINT-Maschinen-Timer-Interrupt --- */
    ps("CLINT-Timer...\n");
    CSRW(mtvec, (unsigned)&m_isr);
    CSRS(mstatus, (1u<<3));           /* globales MIE */
    CSRS(mie, (1u<<7));               /* MTIE */
    MTIMECMP_H = 0u;                  /* oberes Wort nullen (Init = all-ones!) */
    MTIMECMP_L = MTIME_L + INC;
    while (tcount < 3u) { }
    CSRC(mie, (1u<<7));
    chk(tcount >= 3u);

    ps("PASS "); pd(pass); pc('/'); pd(total); pc('\n');
    pc('$');                          /* Sentinel */
    for(;;){}
}
