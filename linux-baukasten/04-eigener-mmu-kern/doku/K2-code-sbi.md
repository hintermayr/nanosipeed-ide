# K2 – Code-Durchgang: die SBI-Firmware (`boot_linux.c`)

Die SBI ist die M-Mode-Firmware, auf der Linux läuft ([Kapitel 16](16-sbi.md)). Hier
sehen wir ihren Kern im echten Code: den Trap-Dispatcher, das Assembler-Trampolin und
den Kernel-Loader.

## K2.1 Der Kontext-Speicher

```c
enum { R_RA=0,R_T1,R_T2,R_A0,R_A1,R_A2,R_A3,R_A4,R_A5,R_A6,R_A7,R_T3,R_T4,R_T5,R_T6,R_T0,R_SP };
volatile unsigned mctx[20];     // geretteter Kontext (vom Trampolin gefüllt)
unsigned m_stack[512];          // eigener M-Mode-Stack
```
Das Trampolin (unten) rettet alle Register des Kernels in `mctx[]`, damit die SBI sie
nicht zerstört. `m_stack[]` ist der eigene Stack der Firmware ([Kapitel 16](16-sbi.md),
[Vertiefung V4](V4-sbi-aufruf-detail.md)).

## K2.2 Zeichen senden und Timer stellen

```c
static inline void muart_putc(unsigned c){
    volatile unsigned *st=(volatile unsigned*)UART_STAT;
    while((*st)&1u){}                       // busy abwarten
    *(volatile unsigned*)UART_TX = c&0xFFu;
}
static void mset_timer(unsigned lo, unsigned hi){
    volatile unsigned *cmp=(volatile unsigned*)MTIMECMP;
    cmp[1]=0xFFFFFFFFu;                      // hi erst all-ones (kein Fehl-IRQ)
    cmp[0]=lo; cmp[1]=hi;
    __asm__ volatile("csrs mie,%0"::"r"(0x80u));   // MTIE an
    __asm__ volatile("csrc mip,%0"::"r"(0x20u));   // altes STIP weg
}
```
`muart_putc` ist die Hardware-Kenntnis, die der Kernel *nicht* braucht – die SBI
kapselt sie. `mset_timer` stellt die CLINT und schaltet den Maschinen-Timer frei
(der Timer-Trick aus [Kapitel 16](16-sbi.md)). Beachte das „hi erst all-ones" – genau
die Falle aus [Kapitel 12](12-clint-plic.md).

## K2.3 Der C-Dispatcher

```c
void sbi_c(void){
    unsigned eid=mctx[R_A7], fid=mctx[R_A6];
    unsigned a0=mctx[R_A0], a1=mctx[R_A1];
    long err=SBI_OK, val=0;
    switch(eid){
    case 1: muart_putc(a0); mctx[R_A0]=0; return;              // console putchar
    case 2: { /* getchar: UART-RX oder -1 */ } return;
    case 0: mset_timer(a0,a1); mctx[R_A0]=0; return;          // set_timer (legacy)
    case 8: muart_putc('$'); for(;;) __asm__ volatile("wfi"); // shutdown
    case EXT_BASE:
        switch(fid){
        case 0: val=0x00000002; break;       // spec version 0.2
        case 3: val= /* probe_extension: 1 wenn unterstützt */ ; break;
        default: val=0; break;
        } break;
    case EXT_TIME: if(fid==0) mset_timer(a0,a1); break;        // TIME-Extension
    case EXT_RFNC: __asm__ volatile("sfence.vma"); break;      // RFENCE (1 Hart)
    case EXT_HSM:  if(fid==2) val=0; break;                    // hart STARTED
    case EXT_SRST: muart_putc('$'); for(;;) __asm__ volatile("wfi"); // Reset
    default: err=SBI_ERR_NOTSUP; break;
    }
    mctx[R_A0]=(unsigned)err; mctx[R_A1]=(unsigned)val;
}
```
Der **Dispatcher** liest die geretteten Argumente (`a7`=Extension, `a6`=Funktion) und
erledigt die Bitte. Er beherrscht **Legacy** (putchar/getchar/set_timer/shutdown) und
**SBI v0.2** (Base/probe, TIME, RFENCE, HSM, SRST) – genau das, was Linux beim Boot
aufruft ([Kapitel 16](16-sbi.md)).

## K2.4 Das Assembler-Trampolin

```asm
m_trap:
  csrrw t0, mscratch, t0          # t0 = &mctx, alter t0 nach mscratch
  sw ra,0(t0) ... sw sp,64(t0)    # alle Register retten
  csrr t1, mscratch; sw t1,60(t0) # auch den alten t0 sichern
  csrr t1, mcause
  bltz t1, mt_irq                 # Interrupt? -> anderer Pfad
  li t2, 9; bne t1, t2, mt_diag   # nur ecall-from-S -> SBI; sonst Diagnose
  la sp, m_stack; li t1,2048; add sp,sp,t1   # eigener M-Stack
  call sbi_c                      # C-Dispatcher
  la t0, mctx
  csrr t1,mepc; addi t1,t1,4; csrw mepc,t1   # hinter das ecall
  lw ra,0(t0) ... lw t0,60(t0)    # Kontext zurück
  mret
```
Das **Trampolin** ist der kritische Klebstoff: Es rettet den Kontext, schaltet auf
den eigenen Stack, ruft `sbi_c` in C, stellt alles wieder her, überspringt das
`ecall` (mepc+=4) und kehrt mit `mret` zurück. Die Register-Offsets entsprechen dem
`mctx[]`-Array aus K2.1. Siehe die Takt-für-Takt-Erklärung in [Vertiefung V4](V4-sbi-aufruf-detail.md).

## K2.5 Der Interrupt-Pfad (Timer-Weiterleitung)

```asm
mt_irq:
  andi t1, t1, 0xff; li t2, 7; bne t1, t2, mt_idone  # Maschinen-Timer?
  li t1, 0x80; csrc mie, t1       # MTIE aus (quittieren)
  li t1, 0x20; csrs mip, t1       # mip.STIP setzen -> Supervisor-Timer
mt_idone:
  ... Kontext zurück ... mret
```
Feuert der **Maschinen-Timer**, schaltet die SBI ihn ab und setzt stattdessen das
**Supervisor-Timer-Bit (STIP)** – so bekommt der Kernel (dank Delegation) einen
sauberen S-Timer-Interrupt ([Kapitel 16](16-sbi.md)).

## K2.6 Der Kernel-Loader

```c
void load_and_boot(void){
    muart_puts("\r\nNSBI bereit.\r\nSENDKERNEL\r\n");
    unsigned ksz = read_u32(), dsz = read_u32();   // Groessen
    recv((unsigned char*)KERNEL_LOAD, ksz);        // Kernel ins SDRAM
    recv((unsigned char*)DTB_LOAD,    dsz);        // DTB ins SDRAM
    muart_puts("\r\nGeladen. Starte Linux (S-Mode)...\r\n");
    // nach S-Mode: MPP=S, mepc=Kernel, a0=hartid, a1=DTB
    { unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
    CSRW(mepc, KERNEL_LOAD);
    { register unsigned a0r __asm__("a0")=0u;
      register unsigned a1r __asm__("a1")=DTB_LOAD;
      __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
}
```
Der **Loader** empfängt Kernel+DTB über UART ins SDRAM ([Kapitel 17](17-boot-chain.md))
und springt per `mret` nach S-Mode an den Kernel – mit der Linux-Boot-Konvention
`a0`=Hart-ID, `a1`=DTB. Ab hier läuft Linux auf *deinem* Prozessor, und die SBI
bedient im Hintergrund seine `ecall`s.

## K2.7 Zusammenfassung

- `mctx[]` + `m_stack[]` tragen den geretteten Kontext und den eigenen M-Stack.
- `sbi_c` ist der **Dispatcher** (Legacy + v0.2); `muart_putc`/`mset_timer` kapseln
  die Hardware.
- Das **Trampolin** rettet/stellt den Kontext her und ruft C; der **IRQ-Pfad** leitet
  den Timer an S weiter.
- Der **Loader** holt Kernel+DTB ins SDRAM und springt nach S-Mode.

---

*Weiter mit [K3 – Code-Durchgang: der CANopen-Slave](K3-code-canopen.md).*
