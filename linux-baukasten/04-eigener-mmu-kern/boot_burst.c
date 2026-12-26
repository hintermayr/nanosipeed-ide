/* boot_burst.c – kernel-unabhaengiger Test: ein ANHALTENDER Vollgas-SDRAM-Schreibburst
   (wie die BSS-Clear-Schleife des Kernels), mit Heartbeat. Hypothese: der rPLL verliert
   unter dem Dauerburst den Lock -> sysclk stirbt -> SoC friert ein (sieht aus wie Wedge).
   Friert der Heartbeat mittendrin ein -> bestaetigt. Laeuft "BURST OK" durch -> der
   Kernel-Hang liegt woanders. Laeuft aus dem BRAM, kein SD, kein Paging. */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
static inline void pc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){} *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; pc('0'); pc('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10); } }

#define SDRAM ((volatile unsigned*)0x80000000u)
#define NW    0x180000u      /* 1.5M Worte = 6 MiB (wie Kernel+BSS-Bereich) */

void main(void){
    unsigned i, errs=0;
    ps("\r\n== SDRAM Dauerburst-Test (6 MiB, Heartbeat je 256 KiB) ==\r\n");
    /* Phase 1: anhaltender Vollgas-Schreibburst ueber 6 MiB */
    for(i=0;i<NW;i++){
        SDRAM[i] = i*2654435761u;
        if((i & 0xFFFFu)==0u) pc('.');    /* Heartbeat alle 64K Worte = 256 KiB */
    }
    ps("\r\nSchreibburst fertig. Lese+pruefe ...\r\n");
    /* Phase 2: zuruecklesen + pruefen (deckt Datenkorruption auf) */
    for(i=0;i<NW;i++){
        if(SDRAM[i] != i*2654435761u) errs++;
        if((i & 0xFFFFu)==0u) pc(',');
    }
    ps("\r\nBURST OK  errs="); ph(errs); ps("  (0 = SDRAM haelt Dauerlast)\r\n");
    pc('$');
    for(;;){}
}
