/* test_eth.c – verifiziert den WIZnet-W5500-SOCKET-Treiber gegen das Socket-Modell:
   Socket 0 oeffnen (TCP) -> SOCK_INIT, Nutzdaten senden, per Loopback empfangen und
   vergleichen. Zeigt den realen open/send/recv-Ablauf. Erwartet "PASS 3/3" + '$'. */
#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph2(unsigned v){ pc("0123456789abcdef"[(v>>4)&15]); pc("0123456789abcdef"[v&15]); }

#define SPI_DATA (*(volatile unsigned int*)0x0200A000u)
#define SPI_STAT (*(volatile unsigned int*)0x0200A004u)
#define SPI_CS   (*(volatile unsigned int*)0x0200A008u)
static unsigned spi_xfer(unsigned b){ SPI_DATA=b&0xFFu; while(SPI_STAT&1u){} return SPI_DATA&0xFFu; }
static void cs(int l){ SPI_CS=l; }

/* W5500-VDM-Zugriff: bsb=Block, write=1 schreiben */
static void w5500_rw(unsigned bsb, unsigned addr, int write, unsigned char* buf, int len){
    int i; cs(0);
    spi_xfer((addr>>8)&0xFF); spi_xfer(addr&0xFF); spi_xfer((bsb<<3)|(write?0x04:0));
    for(i=0;i<len;i++){ if(write) spi_xfer(buf[i]); else buf[i]=(unsigned char)spi_xfer(0); }
    cs(1);
}
static void w1(unsigned bsb, unsigned addr, unsigned val){ unsigned char b=val; w5500_rw(bsb,addr,1,&b,1); }
static unsigned r1(unsigned bsb, unsigned addr){ unsigned char b=0; w5500_rw(bsb,addr,0,&b,1); return b; }

/* Socket-0-Register (BSB=1) */
#define Sn_MR 0x0000
#define Sn_CR 0x0001
#define Sn_SR 0x0003
#define Sn_TXWR_H 0x0024
#define Sn_TXWR_L 0x0025
#define Sn_RXRSR_H 0x0026
#define Sn_RXRSR_L 0x0027

int main(void){
    unsigned pass=0; int i;
    static unsigned char msg[7] = {'H','i','5','5','0','0','!'};
    unsigned char rx[7];

    /* 0) Chip da? */
    if (r1(0,0x0039)==0x04) ps("W5500 erkannt (VERSIONR=04)\r\n");

    /* 1) Socket 0 im TCP-Modus oeffnen */
    w1(1, Sn_MR, 0x01);            /* TCP */
    w1(1, Sn_CR, 0x01);            /* OPEN */
    { unsigned sr=r1(1,Sn_SR);
      ps("Sn_SR="); ph2(sr); ps(sr==0x13?" (SOCK_INIT) OK\r\n":" FAIL\r\n"); if(sr==0x13) pass++; }

    /* 2) 7 Byte in den TX-Puffer, TX_WR setzen, SEND */
    w5500_rw(2, 0x0000, 1, msg, 7);
    w1(1, Sn_TXWR_H, 0x00); w1(1, Sn_TXWR_L, 7);
    w1(1, Sn_CR, 0x20);           /* SEND */

    /* 3) Empfang per Loopback: RX_RSR pruefen, RX-Puffer lesen, vergleichen */
    { unsigned rsr=(r1(1,Sn_RXRSR_H)<<8)|r1(1,Sn_RXRSR_L);
      ps("RX_RSR="); ph2(rsr); ps(rsr==7?" OK\r\n":" FAIL\r\n"); if(rsr==7) pass++; }
    w5500_rw(3, 0x0000, 0, rx, 7);
    { int ok=1; for(i=0;i<7;i++) if(rx[i]!=msg[i]) ok=0;
      ps("Empfangen=\""); for(i=0;i<7;i++) pc(rx[i]); ps(ok?"\" OK\r\n":"\" FAIL\r\n"); if(ok) pass++; }
    w1(1, Sn_CR, 0x40);           /* RECV */

    ps("PASS "); ph2(pass); pc('/'); ph2(3); ps("\r\n");
    pc('$'); for(;;){}
    return 0;
}
