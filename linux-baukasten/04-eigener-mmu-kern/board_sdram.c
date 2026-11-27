/* board_sdram.c – On-Board-Selbsttest des eigenen 32-Bit-SDRAM-Controllers am
   eingebetteten GW2AR-Die (soc_sdram_board). Läuft im BRAM, M-Mode. Schreibt ein
   adressabhängiges Muster über mehrere Bänke/Zeilen, liest zurück und meldet das
   Ergebnis über UART. Danach Heartbeat. march=rv32ima_zicsr. Einstieg main(). */
#define UART_DATA (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
static void ph(unsigned v){ int i; pc('0'); pc('x'); for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10); } }

#define SDRAM ((volatile unsigned*)0x80000000u)

/* Pseudozufälliges, adressabhängiges Muster (kein echter RNG nötig) */
static unsigned pat(unsigned i){ return (i*2654435761u) ^ 0xA5A5A5A5u; }

int main(void){
    unsigned i, errors=0;
    const unsigned N = 4096;                 /* sequenzieller Block (Zeilen/Spalten) */
    const unsigned STRIDE = 0x9001u;         /* dünner Sweep über Bänke/Zeilen */
    const unsigned SWEEP  = 256u;

    ps("\r\n== Eigener 32-Bit-SDRAM am GW2AR-Die: Selbsttest ==\r\n");

    /* 1) sequenzieller Block */
    for (i=0;i<N;i++) SDRAM[i] = pat(i);
    for (i=0;i<N;i++) if (SDRAM[i] != pat(i)) {
        if (errors<4){ ps("  seq Fehler @"); pd(i); ps(" ist "); ph(SDRAM[i]); ps(" soll "); ph(pat(i)); ps("\r\n"); }
        errors++;
    }

    /* 2) dünner Sweep über große Adressen (verschiedene Bänke/Zeilen) */
    for (i=0;i<SWEEP;i++) SDRAM[i*STRIDE] = pat(i) ^ 0x0F0F0F0Fu;
    for (i=0;i<SWEEP;i++) if (SDRAM[i*STRIDE] != (pat(i) ^ 0x0F0F0F0Fu)) {
        if (errors<8){ ps("  sweep Fehler @"); ph(i*STRIDE*4u); ps("\r\n"); }
        errors++;
    }

    if (!errors) ps("SDRAM OK: alle Muster korrekt zurueckgelesen.\r\n");
    else { ps("SDRAM FEHLER: "); pd(errors); ps(" Abweichungen.\r\n"); }

    ps("Fertig. Heartbeat...\r\n");
    for(;;){
        volatile unsigned d; for(d=0;d<2000000u;d++){}
        pc('.');
    }
}
