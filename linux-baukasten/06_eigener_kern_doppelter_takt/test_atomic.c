/* test_atomic.c – selbstprüfender Test der A-Extension (RV32IMA).
   Jede AMO-Operation wird per Inline-Asm ausgeführt und ihr Ergebnis (zurück-
   gegebenes altes Wort + neuer Speicherinhalt) mit einer in C gerechneten
   Referenz verglichen. Zusätzlich ein lr/sc-basierter atomarer Inkrement.
   Läuft auf dem eigenen Kern; da PicoRV32 kein A kann, ist der Test selbst-
   prüfend. Ausgabe: je Fall P/F, am Ende "PASS n/n". Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

static unsigned amoswap(volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amoswap.w %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amoadd (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amoadd.w  %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amoxor (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amoxor.w  %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amoand (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amoand.w  %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amoor  (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amoor.w   %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amomin (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amomin.w  %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amomax (volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amomax.w  %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amominu(volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amominu.w %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned amomaxu(volatile unsigned*p,unsigned v){unsigned o;__asm__ volatile("amomaxu.w %0,%2,(%1)":"=&r"(o):"r"(p),"r"(v):"memory");return o;}
static unsigned lrw(volatile unsigned*p){unsigned r;__asm__ volatile("lr.w %0,(%1)":"=r"(r):"r"(p):"memory");return r;}
static unsigned scw(volatile unsigned*p,unsigned v){unsigned r;__asm__ volatile("sc.w %0,%2,(%1)":"=&r"(r):"r"(p),"r"(v):"memory");return r;}

static volatile unsigned cell;
static int pass=0, total=0;

/* Referenz in C (einfaches read-modify-write, da Einzel-Hart) */
static void check(const char*name, unsigned old0, unsigned v,
                  unsigned got_old, unsigned got_new, unsigned exp_new){
    total++;
    int ok = (got_old==old0) && (got_new==exp_new);
    if(ok) pass++;
    ps(name); pc(' '); pc(ok?'P':'F');
    if(!ok){ ps(" old="); pd(got_old); ps(" new="); pd(got_new); ps(" exp="); pd(exp_new); }
    pc('\n');
    (void)v;
}

void main(void){
    unsigned o;
    ps("A-EXT\n");

    cell=100; o=amoswap(&cell,55); check("swap",100,55,o,cell,55);
    cell=100; o=amoadd (&cell,23); check("add", 100,23,o,cell,123);
    cell=0xF0;o=amoxor (&cell,0x0F);check("xor", 0xF0,0x0F,o,cell,0xFF);
    cell=0xFF;o=amoand (&cell,0x0F);check("and", 0xFF,0x0F,o,cell,0x0F);
    cell=0xF0;o=amoor  (&cell,0x0F);check("or",  0xF0,0x0F,o,cell,0xFF);
    cell=(unsigned)-5; o=amomin(&cell,3);  check("min", (unsigned)-5,3,o,cell,(unsigned)-5); /* signed: -5<3 */
    cell=(unsigned)-5; o=amomax(&cell,3);  check("max", (unsigned)-5,3,o,cell,3);
    cell=(unsigned)-5; o=amominu(&cell,3); check("minu",(unsigned)-5,3,o,cell,3);            /* unsigned: 3<huge */
    cell=(unsigned)-5; o=amomaxu(&cell,3); check("maxu",(unsigned)-5,3,o,cell,(unsigned)-5);

    /* lr/sc: atomarer Inkrement (5x), Ergebnis muss 42+5=47 sein */
    cell=42;
    for(int i=0;i<5;i++){ unsigned t; do { t=lrw(&cell); } while(scw(&cell,t+1)!=0); }
    total++; if(cell==47){pass++; ps("lrsc P\n");} else {ps("lrsc F val=");pd(cell);pc('\n');}

    ps("PASS "); pd(pass); pc('/'); pd(total); pc('\n');
    for(;;){}
}
