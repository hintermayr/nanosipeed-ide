/* boot_sdramloop.c - repliziert die Linux-clear_bss-Schleife EXAKT in M-Mode-Firmware,
   um zu klaeren, ob Kern+SDRAM diese sequentielle Schreibschleife durchlaufen koennen.
   clear_bss (vmlinux): a3=0x80526000(__bss_start), a4=0x8055AB88(__bss_stop),
                        { sw zero,0(a3); a3+=4; } while(a3<a4)  (~54000 Iterationen)
   Der Kernel bleibt genau hier stehen (PC 0x104/108/10C), obwohl der Code korrekt ist
   und der Wedge-Detektor KEINE langen Stalls zeigt (max 36 Takte). Hypothese: a3 kommt
   nie ans Ende ODER die Stores landen nicht. Dieser Test misst Iterationen + Takte und
   liest zurueck -> FERTIG = Kern/SDRAM ok (Kernel-Problem woanders); ABGEBROCHEN = echter
   Loop/Store-Bug auf Silizium. Sicherung bei 200000 Iter gegen echten Endlos-Hang. */
#define UART_TX   0x02000008u
#define UART_STAT 0x0200000Cu
#define MTIME     0x0201BFF8u
static void pc(unsigned c){ volatile unsigned*s=(volatile unsigned*)UART_STAT; while((*s)&1u){} *(volatile unsigned*)UART_TX=c&0xFFu; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }

#define BSS_START 0x80526000u
#define BSS_STOP  0x8055AB88u
#define GUARD     200000u          /* > 54000 erwartet; bricht echten Hang ab */

void main(void){
    volatile unsigned* mt = (volatile unsigned*)MTIME;
    ps("\r\n== SDRAM clear_bss-Replik-Test ==\r\n");
    ps("erwartete Iterationen="); ph((BSS_STOP-BSS_START)/4u); ps("\r\n");
    for(;;){
        unsigned t0 = mt[0];
        volatile unsigned* a3 = (volatile unsigned*)BSS_START;
        volatile unsigned* a4 = (volatile unsigned*)BSS_STOP;
        unsigned n = 0u;
        /* EXAKT clear_bss: 0 schreiben, a3++, bis a3>=a4 */
        while(a3 < a4){ *a3 = 0u; a3++; if(++n >= GUARD) break; }
        unsigned t1 = mt[0];
        ps("iter="); ph(n); ps(" takte="); ph(t1 - t0);
        ps((a3 >= a4) ? "  -> FERTIG" : "  -> ABGEBROCHEN (a3<a4, Hang!)");
        /* Rueckleseprobe: landeten die Nullen? (erst ein Muster schreiben, dann clear war oben) */
        ps("  rb0="); ph(((volatile unsigned*)BSS_START)[0]);
        ps(" rbE="); ph(((volatile unsigned*)(BSS_STOP-4u))[0]);
        ps("  a3End="); ph((unsigned)a3); ps("\r\n");
        { volatile unsigned i; for(i=0;i<4000000u;i++){} }   /* Pause, damit lesbar */
    }
}
