/* test_wiz.c – verifiziert die WIZnet-W5500-Anbindung (SPI-Master + Treiber) gegen
   das Verhaltensmodell w5500_model.v ueber das W5500-SPI-Rahmenprotokoll:
     1) VERSIONR (Common-Block 0x0039) == 0x04  -> SPI-Rahmen + Lesepfad korrekt
     2) Register schreiben + zuruecklesen        -> Schreibpfad + Adressierung
     3) 8-Byte-Puffer-Loopback (Auto-Increment)  -> Mehrbyte-Datenpfad
   Erwartet "PASS 3/3" + '$'. */
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph2(unsigned v){ pc("0123456789abcdef"[(v>>4)&15]); pc("0123456789abcdef"[v&15]); }

/* --- SPI-Master zum W5500 bei 0x0200_A000 --- */
#define SPI_DATA (*(volatile unsigned int*)0x0200A000u)
#define SPI_STAT (*(volatile unsigned int*)0x0200A004u)
#define SPI_CS   (*(volatile unsigned int*)0x0200A008u)

static unsigned spi_xfer(unsigned b){
    SPI_DATA = b & 0xFFu;
    while (SPI_STAT & 1u){}      /* busy */
    return SPI_DATA & 0xFFu;
}
static void cs(int level){ SPI_CS = level; }

/* W5500 VDM-Zugriff: [AddrHi][AddrLo][Control=(BSB<<3)|(RW<<2)][Daten...] */
static void w5500_rw(unsigned bsb, unsigned addr, int write, unsigned char* buf, int len){
    int i;
    cs(0);
    spi_xfer((addr>>8)&0xFF);
    spi_xfer(addr&0xFF);
    spi_xfer((bsb<<3) | (write?0x04:0x00));
    for (i=0;i<len;i++){ if (write) spi_xfer(buf[i]); else buf[i]=(unsigned char)spi_xfer(0); }
    cs(1);
}

int main(void){
    unsigned pass=0; int i;
    unsigned char v, wr[8], rd[8];

    /* 1) VERSIONR */
    w5500_rw(0, 0x0039, 0, &v, 1);
    ps("VERSIONR="); ph2(v); ps(v==0x04 ? "  OK\r\n":"  FAIL\r\n"); if(v==0x04) pass++;

    /* 2) Register schreiben + zuruecklesen (Scratch 0x0010) */
    v=0xA5; w5500_rw(0, 0x0010, 1, &v, 1);
    v=0x00; w5500_rw(0, 0x0010, 0, &v, 1);
    ps("Reg RW="); ph2(v); ps(v==0xA5 ? "  OK\r\n":"  FAIL\r\n"); if(v==0xA5) pass++;

    /* 3) 8-Byte-Puffer-Loopback bei 0x0080 */
    for (i=0;i<8;i++) wr[i]=(unsigned char)(0x10+i*0x11);
    w5500_rw(1, 0x0080, 1, wr, 8);
    for (i=0;i<8;i++) rd[i]=0;
    w5500_rw(1, 0x0080, 0, rd, 8);
    { int ok=1; for(i=0;i<8;i++) if(rd[i]!=wr[i]) ok=0;
      ps("Puffer wr="); for(i=0;i<8;i++) ph2(wr[i]); ps(" rd="); for(i=0;i<8;i++) ph2(rd[i]); pc('\n');
      ps("Puffer-Loopback "); ps(ok?"OK\r\n":"FAIL\r\n"); if(ok) pass++; }

    ps("PASS "); ph2(pass); pc('/'); ph2(3); ps("\r\n");
    pc('$');
    for(;;){}
    return 0;
}
