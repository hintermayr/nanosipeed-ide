/* test_ps2.c – verifiziert die PS/2-Schnittstelle: liest die vom Tastaturmodell
   gesendete Scancode-Folge (A=0x1C, B=0x32, C=0x21) ueber MMIO und prueft sie.
   Erwartet "PASS 3/3" + '$'. */
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph2(unsigned v){ pc("0123456789abcdef"[(v>>4)&15]); pc("0123456789abcdef"[v&15]); }

#define PS2_DATA (*(volatile unsigned int*)0x0200B000u)
#define PS2_STAT (*(volatile unsigned int*)0x0200B004u)   /* Bit0=avail, Bit1=perr */
#define PS2_ACK  (*(volatile unsigned int*)0x0200B008u)

static unsigned ps2_get(unsigned* perr){
    while(!(PS2_STAT & 1u)){}       /* auf neuen Scancode warten */
    unsigned s = PS2_STAT, code = PS2_DATA & 0xFFu;
    *perr = (s>>1)&1u;
    PS2_ACK = 1u;                   /* quittieren */
    return code;
}

int main(void){
    static const unsigned exp[3] = {0x1C, 0x32, 0x21};
    unsigned pass=0, perr, i, c;
    ps("== PS/2-Tastatur-Test ==\r\n");
    for(i=0;i<3;i++){
        c = ps2_get(&perr);
        ps("Scancode="); ph2(c); ps(perr?" PARITY!":"");
        if(c==exp[i] && !perr){ ps("  OK\r\n"); pass++; } else ps("  FAIL\r\n");
    }
    ps("PASS "); ph2(pass); pc('/'); ph2(3); ps("\r\n");
    pc('$');
    for(;;){}
    return 0;
}
