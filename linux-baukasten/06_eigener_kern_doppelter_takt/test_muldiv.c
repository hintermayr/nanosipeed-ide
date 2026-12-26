/* test_muldiv.c – erzwingt jede RV32M-Instruktion per Inline-Asm und gibt die
   Ergebnisse als Hex über UART aus. Operanden kommen aus volatile-Arrays, damit
   der Compiler nichts vorab ausrechnet. Für den Differenzialtest eigener Kern
   vs. PicoRV32 (beide müssen identisch ausgeben). Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10)); } pc('\n'); }

static unsigned mul_   (unsigned a,unsigned b){ unsigned r; __asm__("mul    %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }
static unsigned mulh_  (int a,int b){ unsigned r; __asm__("mulh   %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }
static unsigned mulhsu_(int a,unsigned b){ unsigned r; __asm__("mulhsu %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }
static unsigned mulhu_ (unsigned a,unsigned b){ unsigned r; __asm__("mulhu  %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }
static unsigned div_   (int a,int b){ int r; __asm__("div    %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return (unsigned)r; }
static unsigned divu_  (unsigned a,unsigned b){ unsigned r; __asm__("divu   %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }
static unsigned rem_   (int a,int b){ int r; __asm__("rem    %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return (unsigned)r; }
static unsigned remu_  (unsigned a,unsigned b){ unsigned r; __asm__("remu   %0,%1,%2":"=r"(r):"r"(a),"r"(b)); return r; }

volatile unsigned A[8] = {1000u, 0xfffffc18u, 123456u, 0xfffffff9u, 0x7fffffffu, 0x80000000u, 65535u, 0x80000000u};
volatile unsigned B[8] = {7u,    33u,        0xffffff9du, 0u,         3u,         0xffffffffu, 256u,  0u};

void main(void){
    int i;
    pc('M'); pc('2'); pc('\n');
    for(i=0;i<8;i++){
        unsigned a=A[i], b=B[i];
        ph(mul_(a,b));
        ph(mulh_((int)a,(int)b));
        ph(mulhsu_((int)a,b));
        ph(mulhu_(a,b));
        ph(div_((int)a,(int)b));
        ph(divu_(a,b));
        ph(rem_((int)a,(int)b));
        ph(remu_(a,b));
    }
    pc('O'); pc('K'); pc('\n');
    for(;;){}
}
