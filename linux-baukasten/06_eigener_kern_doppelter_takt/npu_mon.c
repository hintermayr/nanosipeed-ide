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

/* ---- HW-Test-Batterie: deckt Vorzeichen, Mehr-Chunk, Shift, ReLU, Saettigung
   und den vollen gemmlowp-Requant-Pfad auf echtem Silizium ab. ---- */
static unsigned packv(const signed char*p){
    return ((unsigned)(p[0]&0xFF))        | ((unsigned)(p[1]&0xFF) << 8)
         | ((unsigned)(p[2]&0xFF) << 16)  | ((unsigned)(p[3]&0xFF) << 24);
}
/* Eine Zelle rechnen: A*W ueber len INT8 (Vielfaches von 4), Shift-Pfad-CFG. */
static void cell(const signed char*a, const signed char*w, int len, int shift, int relu){
    int nch = len >> 2;
    for(int i=0;i<nch;i++){
        NPU_REG(NPU_A + (i<<2)) = packv(a + (i<<2));
        NPU_REG(NPU_W + (i<<2)) = packv(w + (i<<2));
    }
    NPU_REG(NPU_NCHUNK) = (unsigned)nch;
    NPU_REG(NPU_CFG)    = ((unsigned)shift & 0x1Fu) | (relu ? 0x100u : 0u);
    NPU_REG(NPU_NBATCH) = 1u;
    NPU_REG(NPU_CTRL)   = 1u;
    unsigned g=0; while(!(NPU_REG(NPU_STATUS) & 0x2u)){ if(++g > 200000u) break; }
    NPU_REG(NPU_IRQACK) = 1u;
}
/* RESULT_RQ = gemmlowp-Requant des zuletzt gelatchten ACC mit diesen Parametern. */
static int rq(unsigned m0, int bias, int shift, int zp){
    NPU_REG(NPU_M0)      = m0;
    NPU_REG(NPU_BIAS)    = (unsigned)bias;
    NPU_REG(NPU_OUT_ZP)  = (unsigned)zp;
    NPU_REG(NPU_RQSHIFT) = (unsigned)shift;     /* nur [6:0] zaehlen, Vorzeichen in Bit6 */
    return (int)NPU_REG(NPU_RESULT_RQ);
}
static int g_fail;
static void chk(const char*name, int got, int exp){
    ps("[T] "); ps(name);
    ps(" got="); pdec(got); ps(" exp="); pdec(exp);
    if(got==exp) ps("  OK\r\n"); else { ps("  FAIL\r\n"); g_fail++; }
}
static void runtests(void){
    g_fail = 0;
    ps("[TEST] NPU-HW-Batterie (echtes Silizium)\r\n");
    const signed char w1[4]  = {1,1,1,1};
    const signed char w8[8]  = {1,1,1,1,1,1,1,1};

    /* --- Shift-Pfad (RESULT) --- */
    { const signed char a[4]={1,2,3,4};   cell(a,w1,4,0,0);
      chk("T1 dot=10",         (int)NPU_REG(NPU_ACC),10);
      chk("T1 RESULT",         (int)NPU_REG(NPU_RESULT),10); }
    { const signed char a[4]={-5,10,-3,2}; const signed char w[4]={2,1,1,1}; cell(a,w,4,0,0);
      chk("T2 neg acc=-1",     (int)NPU_REG(NPU_ACC),-1);
      chk("T2 RESULT=-1",      (int)NPU_REG(NPU_RESULT),-1); }
    { const signed char a[8]={1,2,3,4,5,6,7,8}; cell(a,w8,8,0,0);
      chk("T3 len8 acc=36",    (int)NPU_REG(NPU_ACC),36);
      chk("T3 RESULT=36",      (int)NPU_REG(NPU_RESULT),36); }
    { const signed char a[4]={10,10,10,10}; cell(a,w1,4,2,0);
      chk("T4 acc=40 >>2",     (int)NPU_REG(NPU_ACC),40);
      chk("T4 RESULT=10",      (int)NPU_REG(NPU_RESULT),10); }
    { const signed char a[4]={-5,0,0,0}; cell(a,w1,4,0,1);
      chk("T5 ReLU acc=-5",    (int)NPU_REG(NPU_ACC),-5);
      chk("T5 RESULT=0",       (int)NPU_REG(NPU_RESULT),0);
      cell(a,w1,4,0,0);
      chk("T5 ohne ReLU=-5",   (int)NPU_REG(NPU_RESULT),-5); }
    { const signed char a[4]={100,100,100,100}; cell(a,w1,4,0,0);
      chk("T6 sat+ acc=400",   (int)NPU_REG(NPU_ACC),400);
      chk("T6 RESULT=127",     (int)NPU_REG(NPU_RESULT),127); }
    { const signed char a[4]={-100,-100,-100,-100}; cell(a,w1,4,0,0);
      chk("T7 sat- acc=-400",  (int)NPU_REG(NPU_ACC),-400);
      chk("T7 RESULT=-128",    (int)NPU_REG(NPU_RESULT),-128); }

    /* --- gemmlowp-Requant-Pfad (RESULT_RQ), Erwartung aus TFLite-Referenz --- */
    { const signed char a[4]={1,2,3,4}; cell(a,w1,4,0,0);
      chk("RQ1 10*0.5",        rq(0x40000000u,0,0,0),5); }
    { const signed char a[4]={1,2,3,4}; cell(a,w1,4,0,0);
      chk("RQ2 10*0.5+zp7",    rq(0x40000000u,0,0,7),12); }
    { const signed char a[4]={25,25,25,25}; cell(a,w1,4,0,0);
      chk("RQ3 100 b28 r1 zp-5",rq(0x40000000u,28,-1,-5),27); }
    { const signed char a[8]={125,125,125,125,125,125,125,125}; cell(a,w8,8,0,0);
      chk("RQ4 1000*~1 >>3",   rq(0x7FFFFFFFu,0,-3,0),125); }
    { const signed char a[4]={-10,-10,-10,-10}; cell(a,w1,4,0,0);
      chk("RQ5 -40*0.5",       rq(0x40000000u,0,0,0),-20); }
    { const signed char a[8]={127,127,127,127,127,127,127,127}; const signed char w[8]={127,127,127,127,127,127,127,127};
      cell(a,w,8,0,0);
      chk("RQ6 gross -> sat",  rq(0x7FFFFFFFu,0,-2,0),127); }

    ps("[TEST] "); pdec(g_fail);
    ps(g_fail==0 ? " Fehler -> ALLE BESTANDEN\r\n" : " Fehler -> FEHLGESCHLAGEN\r\n");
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
            else if(streq(line,"test"))      runtests();
            else if(streq(line,"help") || streq(line,"?"))
                ps("[NPU] npu? = Register, npu! = Selbsttest, test = HW-Test-Batterie\r\n");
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
