/* web_demo.c – Kleiner HTTP-Webserver auf dem eigenen RISC-V ueber ein WIZnet
   W5500 Ethernet-Modul. Das W5500 macht TCP/IP in Hardware; wir sprechen es nur
   ueber SPI an (eth_mac). Ablauf: IP/MAC setzen, Socket 0 als TCP-Server auf Port
   80 oeffnen, auf eine Verbindung warten, die HTTP-Anfrage lesen und eine kleine
   HTML-Seite zuruecksenden. Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

/* --- eth_mac (SPI-Master zum W5500) --- */
#define ETH 0x02005000u
#define ETH_DATA (*(volatile unsigned*)(ETH+0x00u))
#define ETH_CS   (*(volatile unsigned*)(ETH+0x04u))
#define ETH_STAT (*(volatile unsigned*)(ETH+0x08u))
static unsigned char spi(unsigned char b){ ETH_DATA=b; while(ETH_STAT&1u){} return (unsigned char)ETH_DATA; }
static void cs(int on){ ETH_CS = on?1u:0u; }

/* W5500-Block-Select */
#define BSB_COMMON 0
#define BSB_S0_REG 1
#define BSB_S0_TX  2
#define BSB_S0_RX  3

/* Kontrollbyte = (BSB<<3) | (RW<<2) | OM(=0, Variable Data Length) */
static void wr(int bsb, unsigned a, const unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|(1<<2));
    for(unsigned i=0;i<n;i++) spi(buf[i]);
    cs(0);
}
static void rd(int bsb, unsigned a, unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|0);
    for(unsigned i=0;i<n;i++) buf[i]=spi(0xFF);
    cs(0);
}
static void wr8(int bsb, unsigned a, unsigned char v){ wr(bsb,a,&v,1); }
static unsigned char rd8(int bsb, unsigned a){ unsigned char v; rd(bsb,a,&v,1); return v; }
static unsigned rd16(int bsb, unsigned a){ unsigned char b[2]; rd(bsb,a,b,2); return (b[0]<<8)|b[1]; }
static void wr16(int bsb, unsigned a, unsigned v){ unsigned char b[2]={(unsigned char)(v>>8),(unsigned char)v}; wr(bsb,a,b,2); }

/* Common-Register */
#define VERSIONR 0x0039u
#define GAR  0x0001u
#define SUBR 0x0005u
#define SHAR 0x0009u
#define SIPR 0x000Fu
/* Socket-0-Register */
#define Sn_MR 0x0000u
#define Sn_CR 0x0001u
#define Sn_SR 0x0003u
#define Sn_PORT 0x0004u
#define Sn_RX_RSR 0x0026u
#define Sn_RX_RD  0x0028u
#define Sn_TX_WR  0x0024u
/* Status/Kommandos */
#define SR_INIT 0x13u
#define SR_LISTEN 0x14u
#define SR_ESTAB 0x17u
#define CR_OPEN 0x01u
#define CR_LISTEN 0x02u
#define CR_RECV 0x40u
#define CR_SEND 0x20u
#define CR_DISCON 0x08u

unsigned char reqbuf[600];

/* kleine HTML-Seite */
static const char BODY[] =
    "<html><head><title>NanoSipeed</title></head><body>"
    "<h1>Hallo vom eigenen RISC-V!</h1>"
    "<p>Dieser Webserver laeuft auf einem selbst gebauten Prozessor im Tang Nano 20K,"
    " angebunden ueber ein WIZnet W5500.</p></body></html>";

unsigned char resp[768];
static unsigned build_response(void){
    unsigned n=0; const char*p;
    unsigned blen=0; while(BODY[blen]) blen++;
    p="HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: ";
    while(*p) resp[n++]=*p++;
    { char b[10]; int c=0; unsigned v=blen; if(!v) b[c++]='0'; while(v){b[c++]='0'+v%10u; v/=10u;} while(c) resp[n++]=b[--c]; }
    resp[n++]='\r'; resp[n++]='\n'; resp[n++]='\r'; resp[n++]='\n';
    for(unsigned i=0;i<blen;i++) resp[n++]=BODY[i];
    return n;
}

void main(void){
    ps("\n== Webserver auf eigenem RISC-V (W5500) ==\n");

    unsigned char ver = rd8(BSB_COMMON, VERSIONR);
    ps("W5500 VERSIONR = 0x"); pd(ver); pc('\n');
    if (ver != 0x04){ ps("W5500 nicht erkannt!\n"); pc('$'); for(;;){} }

    /* Netzwerk konfigurieren: 192.168.1.50 / 255.255.255.0 / GW .1 */
    { unsigned char mac[6]={0x00,0x08,0xDC,0x01,0x02,0x03}; wr(BSB_COMMON, SHAR, mac, 6); }
    { unsigned char gw[4] ={192,168,1,1};   wr(BSB_COMMON, GAR,  gw, 4); }
    { unsigned char sn[4] ={255,255,255,0}; wr(BSB_COMMON, SUBR, sn, 4); }
    { unsigned char ip[4] ={192,168,1,50};  wr(BSB_COMMON, SIPR, ip, 4); }
    ps("IP 192.168.1.50 gesetzt.\n");

    /* Socket 0: TCP, Port 80, oeffnen + lauschen */
    wr8 (BSB_S0_REG, Sn_MR, 0x01);        /* TCP */
    wr16(BSB_S0_REG, Sn_PORT, 80);
    wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);
    while (rd8(BSB_S0_REG, Sn_SR) != SR_INIT){}
    wr8 (BSB_S0_REG, Sn_CR, CR_LISTEN);
    while (rd8(BSB_S0_REG, Sn_SR) != SR_LISTEN){}
    ps("Socket 0 lauscht auf Port 80 ... warte auf Verbindung.\n");

    /* auf Verbindung warten */
    while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}
    ps("Verbindung hergestellt!\n");

    /* Anfrage lesen */
    unsigned rsr = rd16(BSB_S0_REG, Sn_RX_RSR);
    if (rsr){
        if (rsr > sizeof(reqbuf)) rsr = sizeof(reqbuf);
        unsigned rd_ptr = rd16(BSB_S0_REG, Sn_RX_RD);
        rd(BSB_S0_RX, rd_ptr, reqbuf, rsr);
        wr16(BSB_S0_REG, Sn_RX_RD, rd_ptr + rsr);
        wr8 (BSB_S0_REG, Sn_CR, CR_RECV);
        ps("--- HTTP-Anfrage ("); pd(rsr); ps(" Byte) ---\n");
        for (unsigned i=0;i<rsr;i++) pc(reqbuf[i]);
        ps("--- Ende Anfrage ---\n");
    }

    /* Antwort senden */
    unsigned n = build_response();
    unsigned tx_wr = rd16(BSB_S0_REG, Sn_TX_WR);
    wr(BSB_S0_TX, tx_wr, resp, n);
    wr16(BSB_S0_REG, Sn_TX_WR, tx_wr + n);
    wr8 (BSB_S0_REG, Sn_CR, CR_SEND);
    ps("HTTP-Antwort gesendet ("); pd(n); ps(" Byte).\n");

    /* Verbindung schliessen */
    wr8 (BSB_S0_REG, Sn_CR, CR_DISCON);
    ps("Verbindung geschlossen. FERTIG.\n");
    pc('$');
    for(;;){}
}
