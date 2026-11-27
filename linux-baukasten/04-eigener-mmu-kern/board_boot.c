/* board_boot.c – Boot-Firmware für soc_core_board (eigener RISC-V auf dem Tang
   Nano 20K). Zeigt den Kern live auf der Hardware:
     - UART-Banner (115200 8N1),
     - CLINT-Maschinen-Timer-IRQ treibt einen LED-Zähler (Lauflicht),
     - UART-Echo (zurückgesendetes Byte beweist den RX-Pfad).
   M-Mode, Einstieg main(). march=rv32ima_zicsr (HW-Mul/Div). */
#define GPIO_OUT  (*(volatile unsigned*)0x02000000u)
#define UART_DATA (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_RX   (*(volatile unsigned*)0x02000014u)
static void pc(char c){ while(UART_STAT&1u){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }

#define CLINT       0x02010000u
#define MTIMECMP_L  (*(volatile unsigned*)(CLINT+0x4000u))
#define MTIMECMP_H  (*(volatile unsigned*)(CLINT+0x4004u))
#define MTIME_L     (*(volatile unsigned*)(CLINT+0xBFF8u))

#define INC 6750000u          /* ~4 Hz LED-Takt bei 27 MHz */
volatile unsigned ticks=0;

#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))

void __attribute__((interrupt("machine"))) m_isr(void){
    unsigned c; __asm__ volatile("csrr %0, mcause":"=r"(c));
    if ((c & 0x80000000u) && ((c & 0xffu)==7u)) {   /* Maschinen-Timer */
        ticks++;
        GPIO_OUT = ticks & 0x3Fu;                   /* Lauflicht auf 6 LEDs */
        MTIMECMP_L = MTIME_L + INC;
    }
}

void main(void){
    ps("\r\n=== Eigener RISC-V (RV32IMA+Zicsr+Sv32) auf Tang Nano 20K ===\r\n");
    ps("CLINT-Timer treibt die LEDs, UART echot Eingaben. Los!\r\n");

    CSRW(mtvec, (unsigned)&m_isr);
    CSRS(mstatus, (1u<<3));        /* MIE */
    CSRS(mie, (1u<<7));            /* MTIE */
    MTIMECMP_H = 0u;
    MTIMECMP_L = MTIME_L + INC;

    for(;;){
        if (!(UART_STAT & 2u)) continue;   /* kein RX-Byte */
        unsigned ch = UART_RX & 0xFFu;
        pc('[');                           /* Echo sichtbar einrahmen */
        pc((char)ch);
        pc(']');
    }
}
