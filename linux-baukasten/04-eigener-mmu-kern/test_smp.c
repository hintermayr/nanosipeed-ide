/* test_smp.c – Selbstprueftest fuer das Dual-Core-System (Variante 2).
   Prueft board-/simulationsunabhaengig die vier Kernfragen eines SMP-Systems:
     1) Eindeutige Hart-ID (mhartid)       -> jeder Kern kennt seine Nummer
     2) Spinlock-Mutex ueber amoswap       -> Atomics sind UEBER Hart-Grenzen unteilbar
                                              (Arbiter-AMO-Lock); gemeinsamer Zaehler == 2*N
     3) IPI (Inter-Processor-Interrupt)    -> Hart 0 weckt Hart 1 per Software-Interrupt
     4) per-Hart-Timer                     -> jeder Kern hat eigenes mtimecmp (eigener MTIP)
   Ausgabe nur von Hart 0 (kein verschraenkter UART-Text). Erwartet "PASS 4/4" + '$'. */

#define UART_TX    (*(volatile unsigned int*)0x02000008u)
#define UART_STAT  (*(volatile unsigned int*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; pc('0'); pc('x');
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xFu; pc(d<10?('0'+d):('a'+d-10)); } }

/* --- Multi-Hart-CLINT --- */
#define CLINT          0x02010000u
#define MSIP(h)        (*(volatile unsigned int*)(CLINT + 4u*(h)))
#define MTIMECMP_LO(h) (*(volatile unsigned int*)(CLINT + 0x4000u + 8u*(h)))
#define MTIMECMP_HI(h) (*(volatile unsigned int*)(CLINT + 0x4004u + 8u*(h)))
#define MTIME_LO       (*(volatile unsigned int*)(CLINT + 0xBFF8u))

/* --- gemeinsame Zustaende --- */
#define N 1000u
/* g_ready liegt bewusst in .data (aus dem Image mit 0 geladen), damit Hart 1
   es schon lesen kann, BEVOR Hart 0 den BSS-Bereich genullt hat. */
volatile unsigned g_ready __attribute__((section(".data"))) = 0u;
volatile unsigned g_lock       = 0u;   /* .bss, nach BSS-Clear 0 */
volatile unsigned g_counter    = 0u;
volatile unsigned g_done[2]    = {0u,0u};
volatile unsigned g_hid[2]     = {0u,0u};
volatile unsigned g_ipi_got[2] = {0u,0u};
volatile unsigned g_timer_got[2]= {0u,0u};

static inline unsigned rd_mhartid(void){ unsigned x; __asm__ volatile("csrr %0,mhartid":"=r"(x)); return x; }
static inline unsigned amoswap(volatile unsigned*p, unsigned v){
    unsigned old;
    __asm__ volatile("amoswap.w %0,%2,(%1)" : "=&r"(old) : "r"(p), "r"(v) : "memory");
    return old;
}
static inline void lock(void){ while(amoswap(&g_lock,1u)){} }
static inline void unlock(void){ __asm__ volatile("":::"memory"); g_lock=0u; }

/* Maschinen-Trap-Handler: unterscheidet Software-IPI und Timer per mcause. */
void __attribute__((interrupt("machine"), aligned(4))) trap_handler(void){
    unsigned cause; __asm__ volatile("csrr %0,mcause":"=r"(cause));
    unsigned h = rd_mhartid();
    if (cause == 0x80000003u){            /* Machine Software Interrupt = IPI */
        g_ipi_got[h] = 1u; MSIP(h) = 0u;  /* quittieren */
    } else if (cause == 0x80000007u){     /* Machine Timer Interrupt */
        g_timer_got[h] = 1u;
        MTIMECMP_HI(h) = 0xFFFFFFFFu; MTIMECMP_LO(h) = 0xFFFFFFFFu;  /* entschaerfen */
    }
}

int main(unsigned hart){
    /* ---- Barriere: Hart 1 wartet, bis Hart 0 initialisiert hat ---- */
    if (hart==0u) g_ready = 1u;
    else          while(!g_ready){}

    g_hid[hart] = rd_mhartid();

    /* ---- Interrupts scharf: mtvec, mie(MSIE|MTIE), mstatus.MIE ---- */
    __asm__ volatile("csrw mtvec,%0" :: "r"(&trap_handler));
    __asm__ volatile("csrw mie,%0"   :: "r"(0x88u));   /* MSIE(8) | MTIE(128) */
    __asm__ volatile("csrsi mstatus,8");               /* MIE */

    /* ---- (4) per-Hart-Timer: eigenes mtimecmp scharfmachen ---- */
    MTIMECMP_HI(hart) = 0u;
    MTIMECMP_LO(hart) = MTIME_LO + 1000u;
    while(!g_timer_got[hart]){}

    /* ---- (3) IPI: Hart 0 weckt Hart 1 ---- */
    if (hart==0u) MSIP(1) = 1u;
    else          while(!g_ipi_got[1]){}

    /* ---- (2) Spinlock-Mutex: gemeinsamen Zaehler N-mal erhoehen ---- */
    for (unsigned i=0;i<N;i++){ lock(); g_counter++; unlock(); }
    g_done[hart] = 1u;

    if (hart==0u){
        while(!g_done[1]){}                 /* auf Hart 1 warten */
        unsigned pass=0u;
        ps("\r\n== SMP Dual-Core Selbsttest ==\r\n");
        if (g_hid[0]==0u && g_hid[1]==1u){ ps("mhartid 0/1      OK\r\n");  pass++; } else ps("mhartid          FAIL\r\n");
        if (g_counter==2u*N){              ps("Spinlock-Mutex   OK\r\n");  pass++; } else { ps("Spinlock-Mutex   FAIL counter="); ph(g_counter); ps("\r\n"); }
        if (g_ipi_got[1]){                 ps("IPI 0 nach 1     OK\r\n");  pass++; } else ps("IPI 0 nach 1     FAIL\r\n");
        if (g_timer_got[0] && g_timer_got[1]){ ps("per-Hart-Timer   OK\r\n"); pass++; } else ps("per-Hart-Timer   FAIL\r\n");
        ps("PASS "); ph(pass); pc('/'); ph(4u); ps("\r\n");
        ps("counter="); ph(g_counter); ps("  (erwartet "); ph(2u*N); ps(")\r\n");
        pc('$');
    }
    for(;;){}
    return 0;
}
