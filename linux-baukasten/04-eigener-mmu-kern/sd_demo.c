/* sd_demo.c – SD-Block-I/O-Test auf dem eigenen RISC-V. Initialisiert die Karte,
   schreibt ein Muster in Block 0, liest es zurück und vergleicht. "PASS n/n".
   Grundlage für den FAT-Treiber (Mounten). Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }

#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int pass=0,total=0;
static void chk(const char*n,int ok){ total++; if(ok){pass++; ps("  [ok] ");} else ps("  [FAIL] "); ps(n); pc('\n'); }

static int sd_init(void){
    SD_CTRL = 1u;                      /* init_start */
    while (SD_CTRL & 1u) { }           /* busy */
    return (SD_CTRL & 2u) != 0;        /* ready */
}
static void sd_write_block(unsigned blk, const unsigned char*buf){
    SD_BLK = blk; SD_PTR = 0;
    for (int i=0;i<512;i++) SD_BUF = buf[i];   /* Schreibpuffer füllen */
    SD_CTRL = 4u;                              /* write_start */
    while (SD_CTRL & 1u) { }
}
static void sd_read_block(unsigned blk, unsigned char*buf){
    SD_BLK = blk;
    SD_CTRL = 2u;                              /* read_start (setzt Ptr=0) */
    while (SD_CTRL & 1u) { }
    SD_PTR = 0;
    for (int i=0;i<512;i++) buf[i] = SD_BUF;   /* Lesepuffer auslesen */
}

unsigned char wbuf[512], rbuf[512];

void main(void){
    ps("\n== SD-Block-I/O-Test ==\n");
    chk("Karte initialisiert", sd_init());

    for (int i=0;i<512;i++) wbuf[i] = (unsigned char)(i*7 + 3);
    sd_write_block(0, wbuf);
    sd_read_block(0, rbuf);

    int ok=1; for (int i=0;i<512;i++) if (rbuf[i]!=wbuf[i]) { ok=0; break; }
    chk("Block 0 Schreiben/Lesen stimmt ueberein", ok);

    ps("PASS "); pc('0'+pass); pc('/'); pc('0'+total); pc('\n');
    pc('$');
    for(;;){}
}
