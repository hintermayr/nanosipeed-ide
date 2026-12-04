/* kernel.c – winziger kooperativer Multitasking-Kernel für den NanoSipeed-
 * RISC-V-SoC (PicoRV32, RV32I) auf dem Tang Nano 20K.
 *
 * Kein echtes Linux (dafür fehlt dem PicoRV32 MMU/Atomics und es gibt zu wenig
 * RAM) – aber ein vollständiger, eigener Mini-Kernel: Tasks, Round-Robin-
 * Scheduler, kooperativer Kontextwechsel (ctx.S), yield() und k_sleep_ms().
 * Passt in die BRAM des generischen SoC und läuft sofort.
 *
 * Erweiterbar auf preemptives Scheduling über PicoRV32s eigenen Timer-IRQ
 * (ENABLE_IRQ=1) – siehe README.
 *
 * MMIO des generischen SoC (soc_top):
 *   0x02000000 GPIO_OUT (6 LEDs)   0x02000004 GPIO_IN (2 Taster)
 *   0x02000008 UART_TX             0x0200000C UART_STAT (Bit0=busy)
 *   0x02000010 TIMER (32-Bit-Zyklenzähler @27 MHz)   0x02000014 UART_RX
 */
#define GPIO_OUT  (*(volatile unsigned int*)0x02000000)
#define GPIO_IN   (*(volatile unsigned int*)0x02000004)
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
#define TIMER     (*(volatile unsigned int*)0x02000010)

#define CLK_HZ    27000000u

/* Takte pro Millisekunde. Für die RTL-Simulation mit -DMS_TICKS=<klein>
   überschreibbar, damit nicht Millionen Takte simuliert werden müssen. */
#ifndef MS_TICKS
#define MS_TICKS  (CLK_HZ / 1000u)
#endif

/* ---- UART ---- */
static void uart_putc(char c) { while (UART_STAT & 1) { } UART_DATA = (unsigned char)c; }
static void uart_puts(const char *s) { while (*s) uart_putc(*s++); }
/* Dezimalausgabe ohne Division/Modulo (RV32I hat keine HW-Division):
   je Zehnerpotenz die Ziffer durch wiederholte Subtraktion bestimmen. */
static void uart_dec(unsigned v) {
    static const unsigned pow10[10] = {
        1000000000u, 100000000u, 10000000u, 1000000u, 100000u,
        10000u, 1000u, 100u, 10u, 1u
    };
    int started = 0;
    for (int i = 0; i < 10; i++) {
        unsigned d = 0;
        while (v >= pow10[i]) { v -= pow10[i]; d++; }
        if (d || started || i == 9) { uart_putc('0' + d); started = 1; }
    }
}

/* ---- Scheduler ---- */
#define MAXTASKS 4
#define STACKW   256            /* Wörter pro Task-Stack (1 KiB) */

typedef void (*taskfn)(void);

static unsigned task_stack[MAXTASKS][STACKW];
static unsigned *task_sp[MAXTASKS];     /* gesicherter Stackpointer je Task */
static int ntasks = 0;
static int cur = 0;

extern void ctx_switch(unsigned **old_sp, unsigned *new_sp);

/* Task anlegen: gefälschten Startkontext auf den Stack legen, damit der erste
 * ctx_switch nach `entry` "zurückkehrt". Layout wie ctx.S: [ra, s0..s11]. */
static void task_create(taskfn entry) {
    int i = ntasks++;
    unsigned *sp = &task_stack[i][STACKW];   /* Stack wächst nach unten */
    sp -= 13;
    sp[0] = (unsigned)entry;                 /* ra -> Task-Einsprung */
    for (int k = 1; k < 13; k++) sp[k] = 0;  /* s0..s11 = 0 */
    task_sp[i] = sp;
}

/* Kooperativer Taktwechsel: zum nächsten Task im Round-Robin umschalten. */
void yield(void) {
    int prev = cur;
    cur = cur + 1;
    if (cur >= ntasks) cur = 0;              /* Round-Robin ohne Modulo */
    if (cur == prev) return;                 /* nur ein Task -> nichts zu tun */
    ctx_switch(&task_sp[prev], task_sp[cur]);
}

/* Kooperativ schlafen: gibt während der Wartezeit die CPU ab.
   Ohne Laufzeit-Multiplikation: ms-mal je 1 ms (CLK_HZ/1000 = const) warten. */
void k_sleep_ms(unsigned ms) {
    while (ms--) {
        unsigned t0 = TIMER;
        while ((TIMER - t0) < MS_TICKS) yield();
    }
}

/* Scheduler starten: in den ersten Task springen (kehrt nie zurück). */
static unsigned *boot_sp;                    /* Platz für den Boot-Kontext */
static void sched_start(void) {
    cur = 0;
    ctx_switch(&boot_sp, task_sp[0]);
}

/* ---- Demo-Tasks ---- */
static volatile unsigned leds = 0;
static void set_led(int bit, int on) {
    if (on) leds |= (1u << bit); else leds &= ~(1u << bit);
    GPIO_OUT = leds & 0x3f;
}

/* Task A: blinkt LED0 und meldet sich über UART. */
static void task_a(void) {
    int on = 0;
    for (;;) {
        on = !on; set_led(0, on);
        uart_puts("[A] blink\n");
        k_sleep_ms(200);
    }
}

/* Task B: Lauflicht auf LED1..LED3. */
static void task_b(void) {
    int p = 1;
    for (;;) {
        set_led(1, p == 1); set_led(2, p == 2); set_led(3, p == 3);
        p = (p == 3) ? 1 : p + 1;
        uart_puts("[B] run\n");
        k_sleep_ms(120);
    }
}

/* Task C: zählt und gibt den Zählerstand über UART aus. */
static void task_c(void) {
    unsigned n = 0;
    for (;;) {
        uart_puts("[C] tick "); uart_dec(n++); uart_putc('\n');
        k_sleep_ms(300);
    }
}

void kmain(void) {
    uart_puts("\nNanoSipeed Mini-Kernel (kooperativ) auf PicoRV32\n");
    uart_puts("Tasks: A=blink B=lauflicht C=zaehler\n\n");
    task_create(task_a);
    task_create(task_b);
    task_create(task_c);
    sched_start();
    for (;;) { }   /* nie erreicht */
}
