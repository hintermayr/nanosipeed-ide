#define UART_TX 0x02000008u
#define UART_STAT 0x0200000Cu
#define MTIME 0x0201BFF8u
void main(void){
  volatile unsigned *st=(volatile unsigned*)UART_STAT;
  volatile unsigned *tx=(volatile unsigned*)UART_TX;
  volatile unsigned *mt=(volatile unsigned*)MTIME;
  const char*s="HALLO ";
  for(;;){
    const char*p=s; while(*p){ while((*st)&1u){} *tx=*p++; }
    unsigned t=mt[0]; while((mt[0]-t)<10000000u){}
  }
}
