/* test_sdram_stress.c – board-unabhaengiger Stresstest des SDRAM-Pfades (sdram32 +
   Adapter in soc_linux_top32) unter ANHALTENDER Last ueber viele Refresh-Intervalle.
   Verdacht: der Linux-Kernel faehrt den Kern fest, weil ein Refresh-vs-Zugriff-
   Deadlock auftritt, der im kurzen M9b.2-Test nie getriggert wurde (zu wenige
   Zugriffe). Hier: tausende Schreib/Lese-Zugriffe quer ueber Baenke/Zeilen.
   Verklemmt es -> Sim laeuft in TIMEOUT (kein PASS, kein '$'). Sonst PASS + '$'. */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xf; pc(d<10?('0'+d):('a'+d-10));} }

#define SDRAM ((volatile unsigned*)0x80000000u)

void main(void){
    unsigned i, errs=0, words=256u;   /* 256 Worte quer ueber Baenke/Zeilen */
    ps("SDRAM-STRESS\n");
    /* Phase 1: anhaltende Schreib+Lese-Runden (jede Runde >> REF_INTERVAL Takte) */
    for(unsigned round=0; round<250u; round++){
        for(i=0;i<words;i++) SDRAM[i] = (i*2654435761u) ^ (round<<16);  /* streut Baenke/Zeilen */
        for(i=0;i<words;i++){
            unsigned exp = (i*2654435761u) ^ (round<<16);
            if(SDRAM[i]!=exp) errs++;
        }
        if((round & 0x1Fu)==0u) pc('.');    /* Fortschritt alle 32 Runden */
    }
    ps("\nFertig. errs="); ph(errs); ps(" runden=250 worte=256\n");
    if(errs==0u) ps("PASS\n"); else ps("FAIL\n");
    pc('$');                                /* Sentinel -> tb beendet */
    for(;;){}
}
