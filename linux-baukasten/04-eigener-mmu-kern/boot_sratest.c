/* boot_sratest.c - testet die ARITHMETISCHE Rechtsverschiebung (SRAI/SRA) + die
   24-Bit-signed-Bitfeld-Vorzeichenerweiterung, die Linux' struct printf_spec.field_width
   nutzt. Verdacht: unser Core erweitert nicht vorzeichenrichtig -> field_width=-1 (0xFFFFFF
   in 24 bit) wird zu 0x00FFFFFF=16,7Mio -> vsnprintf-Riesen-Loop -> Linux-Hang. Instant-Boot. */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

/* rohe SRAI (Immediate-Shift) */
#define SRAI(x,n) ({ int _r; __asm__("srai %0,%1," #n :"=r"(_r):"r"((int)(x))); _r; })
/* rohe SRA (variabler Shift) */
static int sra(int x,unsigned n){ int r; __asm__("sra %0,%1,%2":"=r"(r):"r"(x),"r"(n)); return r; }

/* EXAKT wie Linux: 24-Bit-signed-Bitfeld bei Offset 8 */
struct spec { unsigned type:8; signed int field_width:24; };

void main(void){
    ps("\r\n== SRAI/SRA + Bitfeld-Vorzeichen-Test ==\r\n");
    /* 1) SRAI mit Bit-31 gesetzt -> muss vorzeichenerweitern */
    ps("SRAI(0xFFFFFF00,8)="); ph((unsigned)SRAI(0xFFFFFF00u,8)); ps(" (soll 0xFFFFFFFF)\r\n");
    ps("SRAI(0x80000000,8)="); ph((unsigned)SRAI(0x80000000u,8)); ps(" (soll 0xFF800000)\r\n");
    ps("SRAI(0x7FFFFF00,8)="); ph((unsigned)SRAI(0x7FFFFF00u,8)); ps(" (soll 0x007FFFFF)\r\n");
    ps("SRAI(0xFFFFFFFF,1)="); ph((unsigned)SRAI(0xFFFFFFFFu,1)); ps(" (soll 0xFFFFFFFF)\r\n");
    ps("SRA (0xFFFFFF00,8)="); ph((unsigned)sra((int)0xFFFFFF00u,8)); ps(" (soll 0xFFFFFFFF)\r\n");
    /* 2) alle Shift-Betraege 0..31 mit 0x80000000 */
    { unsigned e=0; int i; for(i=0;i<32;i++){ unsigned got=(unsigned)sra((int)0x80000000u,(unsigned)i);
        unsigned exp = (i==0)?0x80000000u : (0xFFFFFFFFu<<(31-i)); /* sign-extend */
        if(got!=exp){ e++; ps("  SRA bad n="); ph((unsigned)i); ps(" got="); ph(got); ps(" exp="); ph(exp); ps("\r\n"); } }
      ps("SRA 0x80000000 alle shifts: errs="); ph(e); ps("\r\n"); }
    /* 3) DAS 24-Bit-Bitfeld (wie Linux field_width) */
    { volatile struct spec s; s.type=0x16; s.field_width=-1;
      int fw = s.field_width;                 /* Compiler: srai-Vorzeichenerweiterung */
      ps("Bitfeld field_width=-1 gelesen als "); ph((unsigned)fw);
      ps((fw==-1)?"  OK (=-1)\r\n":"  <<< FALSCH! (sollte 0xFFFFFFFF sein)\r\n");
      s.field_width=0x7FFFFF; fw=s.field_width;
      ps("Bitfeld field_width=0x7FFFFF gelesen als "); ph((unsigned)fw); ps((fw==0x7FFFFF)?"  OK\r\n":"  FALSCH\r\n");
      s.field_width=-100; fw=s.field_width;
      ps("Bitfeld field_width=-100 gelesen als "); ph((unsigned)fw); ps((fw==-100)?"  OK\r\n":"  FALSCH\r\n"); }
    for(;;){}
}
