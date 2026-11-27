// uart_core.c – stdin/stdout von MicroPython auf den eigenen UART des SoC.
//   TX    = 0x02000008 (Byte schreiben)
//   STAT  = 0x0200000C (Bit0 = TX busy, Bit1 = RX-Byte da)
//   RX    = 0x02000014 (empfangenes Byte)
#include "py/mpconfig.h"

#define UART_TX   (*(volatile unsigned int *)0x02000008u)
#define UART_STAT (*(volatile unsigned int *)0x0200000Cu)
#define UART_RX   (*(volatile unsigned int *)0x02000014u)

// ein Zeichen empfangen (blockierend)
int mp_hal_stdin_rx_chr(void) {
    while (!(UART_STAT & 2u)) { }        // warten bis RX-Byte da
    return (int)(UART_RX & 0xFFu);
}

// Zeichenkette senden
mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len) {
    mp_uint_t n = len;
    while (n--) {
        while (UART_STAT & 1u) { }       // warten bis TX frei
        UART_TX = (unsigned char)*str++;
    }
    return len;
}
