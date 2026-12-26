/* boot_mulhutest.c - testet MULHU (und MUL/MULH/MULHSU/DIV) AUF DEM BOARD. Verdacht:
   iverilog rechnet `*` exakt, aber die Gowin-DSP-Inferenz (32x32->64) koennte MULHU auf
   Silizium verfaelschen -> put_dec (`q=(r*(u64)0x28f5c29)>>32` = MULHU) zaehlt Dezimal-
   stellen falsch -> vsnprintf field_width korrupt -> Linux-Boot-Hang. Instant-Boot. */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

static unsigned mulhu(unsigned a,unsigned b){ unsigned h; __asm__("mulhu %0,%1,%2":"=r"(h):"r"(a),"r"(b)); return h; }
static unsigned mul  (unsigned a,unsigned b){ unsigned l; __asm__("mul   %0,%1,%2":"=r"(l):"r"(a),"r"(b)); return l; }
static int      mulh (int a,int b){ int h; __asm__("mulh  %0,%1,%2":"=r"(h):"r"(a),"r"(b)); return h; }

/* 64-bit High-Produkt per 16-Bit-Schulbuch (nur MUL-low 16x16, immer exakt) als Referenz */
static unsigned ref_mulhu(unsigned a,unsigned b){
    unsigned al=a&0xFFFFu, ah=a>>16, bl=b&0xFFFFu, bh=b>>16;
    unsigned ll=al*bl, lh=al*bh, hl=ah*bl, hh=ah*bh;
    unsigned mid = (ll>>16) + (lh&0xFFFFu) + (hl&0xFFFFu);
    return hh + (lh>>16) + (hl>>16) + (mid>>16);
}

void main(void){
    ps("\r\n== MULHU-Board-Test ==\r\n");
    unsigned pass=0;
    for(;;){
        /* 1) MULHU vs 16-Bit-Referenz ueber viele Werte (PRNG) */
        unsigned e1=0, fa=0,fb=0,fg=0,fe=0, r=0x12345678u+pass;
        for(unsigned k=0;k<2000000u;k++){
            r = r*1664525u + 1013904223u;
            unsigned a=r, b=r*2654435761u;
            unsigned g=mulhu(a,b), e=ref_mulhu(a,b);
            if(g!=e){ if(!e1){fa=a;fb=b;fg=g;fe=e;} e1++; }
        }
        ps("mulhu-vs-ref errs="); ph(e1);
        if(e1){ ps(" @a="); ph(fa); ps(" b="); ph(fb); ps(" got="); ph(fg); ps(" exp="); ph(fe); }
        ps("\r\n");
        /* 2) put_dec-Reziprok /100: q=MULHU(r,0x28f5c29) muss floor(r/100) sein.
              Pruefung q*100<=r<(q+1)*100 (nur MUL-low). Exhaustiv [0,300000) + gesampelt. */
        unsigned e2=0, pr=0, pq=0;
        for(unsigned x=0;x<300000u;x++){
            unsigned q=mulhu(x,0x28f5c29u);
            if(mul(q,100u)>x || x>=mul(q+1u,100u)){ if(!e2){pr=x;pq=q;} e2++; }
        }
        for(unsigned x=0;x<100000000u;x+=277u){
            unsigned q=mulhu(x,0x28f5c29u);
            if(mul(q,100u)>x || x>=mul(q+1u,100u)){ if(!e2){pr=x;pq=q;} e2++; }
        }
        ps("recip/100 errs="); ph(e2);
        if(e2){ ps(" @r="); ph(pr); ps(" q="); ph(pq); }
        ps("\r\n");
        /* 3) kleine Sanity: bekannte Werte */
        ps("chk MULHU(0xFFFFFFFF,0xFFFFFFFF)="); ph(mulhu(0xFFFFFFFFu,0xFFFFFFFFu)); ps(" (soll 0xFFFFFFFE)\r\n");
        ps("chk MULHU(0x28f5c29,100)="); ph(mulhu(0x28f5c29u,100u)); ps(" (soll ~0 fuer /100-Reziprok)\r\n");
        pass++;
        { volatile unsigned i; for(i=0;i<3000000u;i++){} }
    }
}
