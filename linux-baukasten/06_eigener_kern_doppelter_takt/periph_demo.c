/* periph_demo.c – Treiber + Demo für PWM, SPI, I2C, I2S auf dem eigenen RISC-V.
   Prüft SPI (Loopback: rx==tx) und I2C (ACK + Lesebyte) selbst, stellt PWM-Duty
   und streamt ein I2S-Sample (vom Testbench beobachtet). "PASS n/n". Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }

#define P 0x02003000u
#define PWM_DUTY  (*(volatile unsigned*)(P+0x00u))
#define SPI_TX    (*(volatile unsigned*)(P+0x10u))
#define SPI_STAT  (*(volatile unsigned*)(P+0x14u))
#define I2C_ADDR  (*(volatile unsigned*)(P+0x20u))
#define I2C_WDATA (*(volatile unsigned*)(P+0x24u))
#define I2C_CTRL  (*(volatile unsigned*)(P+0x28u))
#define I2C_STAT  (*(volatile unsigned*)(P+0x2Cu))
#define I2S_SAMPLE (*(volatile unsigned*)(P+0x30u))

static int pass=0, total=0;
static void chk(const char*n,int ok){ total++; if(ok){pass++; ps("  [ok] ");} else ps("  [FAIL] "); ps(n); pc('\n'); }

/* ---- SPI-Treiber ---- */
static unsigned spi_xfer(unsigned b){
    SPI_TX = b;                       /* sendet + startet */
    while (SPI_STAT & 0x100u) { }     /* warten bis !busy (Bit8) */
    return SPI_STAT & 0xFFu;          /* empfangenes Byte */
}
/* ---- I2C-Treiber ---- */
static int i2c_write(unsigned addr, unsigned data){
    I2C_ADDR = addr; I2C_WDATA = data; I2C_CTRL = 1u;   /* start_wr */
    while (I2C_STAT & 0x100u) { }                        /* busy */
    return !(I2C_STAT & 0x200u);                         /* 1 = ACK ok (kein ackerr) */
}
static unsigned i2c_read(unsigned addr){
    I2C_ADDR = addr; I2C_CTRL = 2u;                      /* start_rd */
    while (I2C_STAT & 0x100u) { }
    return I2C_STAT & 0xFFu;
}

void main(void){
    ps("\n== Peripherie-Demo (PWM/SPI/I2C/I2S) ==\n");

    /* PWM: 50% Tastgrad */
    PWM_DUTY = 0x80u; ps("PWM-Duty = 0x80 gesetzt.\n");

    /* SPI-Loopback: gesendetes Byte soll zurueckkommen */
    unsigned r1 = spi_xfer(0x3Cu); ps("SPI 0x3C -> "); ph(r1); pc('\n');
    chk("SPI-Loopback rx==tx (0x3C)", r1==0x3Cu);
    unsigned r2 = spi_xfer(0xA7u); chk("SPI-Loopback rx==tx (0xA7)", r2==0xA7u);

    /* I2C: Schreiben (ACK) + Lesen (0xA5 vom Slave-Modell) */
    int ackw = i2c_write(0x50u, 0x42u);
    chk("I2C-Write ACK (Adr 0x50)", ackw);
    unsigned rd = i2c_read(0x50u); ps("I2C-Read -> "); ph(rd); pc('\n');
    chk("I2C-Read == 0xA5", rd==0xA5u);

    /* I2S: ein Stereo-Sample streamen (Testbench prueft die Bitfolge) */
    I2S_SAMPLE = (0x5678u << 16) | 0x1234u;   /* L=0x1234, R=0x5678 */
    ps("I2S-Sample L=0x1234 R=0x5678 gestreamt.\n");

    ps("PASS "); { unsigned p=pass,t=total; char a=(char)('0'+p); char b=(char)('0'+t);
                   pc(a); pc('/'); pc(b); } pc('\n');
    ps("$");   /* Sentinel */
    for(;;){}
}
