/* npu_mon.c – NPU-Monitor-Firmware fuer soc_npu_board (Tang Nano 20K).
   Ein winziger serieller Kommando-Interpreter ueber die Konsolen-UART. Gegenstueck
   zum NPU-Info-Tab von NPU Studio: schickt der Host "npu?\n", antwortet die Firmware
   mit einem [NPU]-praefixierten, parsebaren Registerabzug.

   Kommandos (zeilenweise, mit \n oder \r abgeschlossen):
     npu?   -> Registerkarte des NPU auslesen und als [NPU]-Zeilen ausgeben
     npu!   -> HW-Selbsttest: bekanntes Punktprodukt rechnen (Beweis des MMIO-Pfads)
     help   -> Kommandoliste
     (sonst)-> [NPU] unbekannt: <zeile>

   Setzt einen Bitstream mit NPU @0x0200_E000 voraus (build_npu_mon.sh -> soc_npu_board).
   M-Mode, Einstieg main(). -march=rv32ima_zicsr. */

#define UART_DATA (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* bit0=tx_busy, bit1=rx_valid */
#define UART_RX   (*(volatile unsigned*)0x02000014u)

static void pc(char c){ while(UART_STAT & 1u){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void phex(unsigned v){
    pc('0'); pc('x');
    for(int i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xFu; pc(d<10 ? '0'+d : 'a'+d-10); }
}
static void pdec(int v){
    char buf[12]; int n=0; unsigned u;
    if(v<0){ pc('-'); u=(unsigned)(-v); } else u=(unsigned)v;
    if(u==0){ pc('0'); return; }
    while(u){ buf[n++]='0'+(u%10u); u/=10u; }
    while(n) pc(buf[--n]);
}

/* ---- NPU-Registerkarte (Byte-Offsets, siehe npu.h) ---- */
#define NPU_BASE  0x0200E000u
#define NPU_REG(o) (*(volatile unsigned*)(NPU_BASE+(o)))
#define NPU_CTRL      0x00u
#define NPU_STATUS    0x04u
#define NPU_NCHUNK    0x08u
#define NPU_CFG       0x0Cu
#define NPU_RESULT    0x10u
#define NPU_ACC       0x14u
#define NPU_IRQACK    0x18u
#define NPU_RESULT_RQ 0x1Cu
#define NPU_M0        0x20u
#define NPU_BIAS      0x24u
#define NPU_OUT_ZP    0x28u
#define NPU_RQSHIFT   0x2Cu
#define NPU_NBATCH    0x30u
#define NPU_A         0x100u
#define NPU_W         0x200u

static void dump_npu(void){
    /* Eine kompakte, parsebare Zeile fuer NPU Studio (Regex matcht "[NPU]"). */
    ps("[NPU] STATUS=");    phex(NPU_REG(NPU_STATUS));
    ps(" NCHUNK=");         phex(NPU_REG(NPU_NCHUNK));
    ps(" CFG=");            phex(NPU_REG(NPU_CFG));
    ps(" NBATCH=");         phex(NPU_REG(NPU_NBATCH));
    ps("\r\n[NPU] ACC=");   phex(NPU_REG(NPU_ACC));
    ps(" RESULT=");         phex(NPU_REG(NPU_RESULT));
    ps(" RESULT_RQ=");      phex(NPU_REG(NPU_RESULT_RQ));
    ps("\r\n[NPU] M0=");    phex(NPU_REG(NPU_M0));
    ps(" BIAS=");           phex(NPU_REG(NPU_BIAS));
    ps(" OUT_ZP=");         phex(NPU_REG(NPU_OUT_ZP));
    ps(" RQSHIFT=");        phex(NPU_REG(NPU_RQSHIFT));
    ps("\r\n");
}

static void selftest(void){
    /* Bekanntes Punktprodukt: A=[1,2,3,4], W=[1,1,1,1] -> acc = 1+2+3+4 = 10,
       RESULT (shift 0, kein ReLU) = 10. Beweist den NPU-MMIO-Pfad auf der HW. */
    NPU_REG(NPU_A) = 0x04030201u;   /* pack4(1,2,3,4), Lane0 in Bits[7:0] */
    NPU_REG(NPU_W) = 0x01010101u;   /* pack4(1,1,1,1) */
    NPU_REG(NPU_NCHUNK) = 1u;       /* Vektorlaenge = 1*4 = 4 */
    NPU_REG(NPU_CFG)    = 0u;       /* shift 0, relu aus */
    NPU_REG(NPU_NBATCH) = 1u;
    NPU_REG(NPU_CTRL)   = 1u;       /* start */
    unsigned guard = 0;
    while(!(NPU_REG(NPU_STATUS) & 0x2u)){ if(++guard > 100000u) break; }  /* done */
    int acc = (int)NPU_REG(NPU_ACC);
    int res = (int)NPU_REG(NPU_RESULT);
    NPU_REG(NPU_IRQACK) = 1u;       /* done/irq quittieren */
    ps("[NPU] selftest len=4 A=[1,2,3,4] W=[1,1,1,1] acc=");
    phex((unsigned)acc); ps(" (="); pdec(acc); ps(")  RESULT=");
    phex((unsigned)res); ps(" (="); pdec(res); ps(")  ");
    ps((acc==10 && res==10) ? "OK\r\n" : "FEHLER (NPU im Bitstream?)\r\n");
}

/* minimaler, nullterminierter String-Vergleich */
static int streq(const char*a, const char*b){
    while(*a && *b){ if(*a!=*b) return 0; a++; b++; }
    return *a==*b;
}

void main(void){
    ps("\r\n=== NPU-Monitor (soc_npu_board) ===\r\n");
    ps("Kommandos: npu?  npu!  help\r\n> ");

    char line[64]; int n=0;
    for(;;){
        if(!(UART_STAT & 2u)) continue;        /* kein RX-Byte */
        unsigned ch = UART_RX & 0xFFu;
        if(ch=='\r' || ch=='\n'){
            pc('\r'); pc('\n');
            line[n] = 0;
            if(n==0){ /* leere Zeile */ }
            else if(streq(line,"npu?"))      dump_npu();
            else if(streq(line,"npu!"))      selftest();
            else if(streq(line,"help") || streq(line,"?"))
                ps("[NPU] npu? = Register auslesen, npu! = Selbsttest\r\n");
            else { ps("[NPU] unbekannt: "); ps(line); ps("\r\n"); }
            n = 0;
            ps("> ");
        } else if(ch==0x08 || ch==0x7F){       /* Backspace */
            if(n>0){ n--; pc('\b'); pc(' '); pc('\b'); }
        } else if(n < (int)sizeof(line)-1){
            line[n++] = (char)ch;
            pc((char)ch);                      /* Echo */
        }
    }
}
