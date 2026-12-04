/* boot_mp.c – M-Mode-Loader für MicroPython. Empfängt firmware.bin über UART ins
   SDRAM (0x80000000) und springt direkt hinein (bare-metal, M-Mode, kein S-Mode/
   DTB nötig). Protokoll: Board druckt "SENDPY", Host schickt [size u32 LE][bytes].
   march=rv32ima_zicsr. Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_RX   (*(volatile unsigned*)0x02000014u)
#define APP_LOAD  0x80000000u

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static unsigned gc(void){ while(!(UART_STAT&2u)){} return UART_RX&0xFFu; }
static unsigned u32(void){ unsigned a=gc(),b=gc(),c=gc(),d=gc(); return a|(b<<8)|(c<<16)|(d<<24); }

void main(void){
    ps("\r\nNanoSipeed MicroPython-Loader bereit.\r\nSENDPY\r\n");
    unsigned n = u32();                       /* Groesse von firmware.bin */
    unsigned char *dst = (unsigned char*)APP_LOAD;
    for (unsigned i=0;i<n;i++) dst[i]=(unsigned char)gc();  /* NICHTS senden (kein FIFO) */
    ps("\r\nGeladen. Starte MicroPython...\r\n");
    ((void(*)(void))APP_LOAD)();              /* Sprung ins SDRAM (M-Mode) */
    for(;;){}
}
