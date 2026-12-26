/* boot_sdramtest2.c - SDRAM-Datenintegritaetstest ueber die vollen 8 MB mit VARIIERTEM
   Muster (PRNG, trifft alle Zeilen/Spalten) + Random-Access-Stress (Row-Wechsel/Refresh
   wie unter Kernel-Last). Zweck: findet der echte Die unter breiter Last Bit-/Datenfehler?
   (Der simple Selbsttest nutzte nur wenige Muster.) Haengt der Linux-Boot an korruptem
   Stack (field_width in vsnprintf), ist das der wahrscheinliche Grund. Instant-Boot (kein
   SD/Kernel), M-Mode, physisch. */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
#define MTIME     0x0201BFF8u
static void pc(unsigned c){ volatile unsigned*s=(volatile unsigned*)UART_STAT; while((*s)&1u){} *(volatile unsigned*)UART_TX=c&0xFFu; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }

#define SDRAM 0x80000000u
#define WORDS (2u*1024u*1024u)          /* 8 MiB / 4 = 2M Worte */
static unsigned prng(unsigned x){ x^=x<<13; x^=x>>17; x^=x<<5; return x?x:0x1u; }

void main(void){
    volatile unsigned* m = (volatile unsigned*)SDRAM;
    volatile unsigned* mt = (volatile unsigned*)MTIME;
    ps("\r\n== SDRAM-Integritaetstest 8MB (PRNG + Random) ==\r\n");
    unsigned pass = 0u;
    for(;;){
        unsigned seed = 0x9E3779B1u + pass*0x61C88647u;
        /* 1) Sequentiell schreiben: Muster = PRNG-Kette (jede Zelle anders) */
        unsigned t0 = mt[0];
        unsigned v = seed;
        for(unsigned i=0;i<WORDS;i++){ m[i]=v; v=prng(v); }
        /* 2) Sequentiell lesen + pruefen */
        unsigned errs=0, fa=0xFFFFFFFFu, fe=0, fg=0;
        v = seed;
        for(unsigned i=0;i<WORDS;i++){ unsigned g=m[i]; if(g!=v){ if(!errs){fa=i;fe=v;fg=g;} errs++; } v=prng(v); }
        unsigned t1 = mt[0];
        ps("seq  pass="); ph(pass); ps(" errs="); ph(errs);
        if(errs){ ps("  @"); ph(SDRAM+fa*4u); ps(" exp="); ph(fe); ps(" got="); ph(fg); }
        ps("  takte="); ph(t1-t0); ps("\r\n");
        /* 3) Random-Access-Stress: wild durch die Rows springen, schreiben+sofort lesen.
              Stresst Zeilen-Aktivierung/Precharge/Refresh wie der Kernel. */
        unsigned r = seed ^ 0xDEADBEEFu, rerrs=0, rfa=0xFFFFFFFFu, rfe=0, rfg=0;
        for(unsigned k=0;k<500000u;k++){
            r = prng(r); unsigned idx = r & (WORDS-1u);   /* WORDS ist 2er-Potenz */
            unsigned val = prng(r);
            m[idx] = val;
            unsigned g = m[idx];
            if(g!=val){ if(!rerrs){rfa=idx;rfe=val;rfg=g;} rerrs++; }
        }
        ps("rnd  rerrs="); ph(rerrs);
        if(rerrs){ ps("  @"); ph(SDRAM+rfa*4u); ps(" exp="); ph(rfe); ps(" got="); ph(rfg); }
        ps("\r\n");
        pass++;
    }
}
