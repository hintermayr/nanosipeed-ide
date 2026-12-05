# K2 – Code Walkthrough: the SBI Firmware (`boot_linux.c`)

The SBI is the M-mode firmware on which Linux runs ([Chapter 16](16-sbi.md)). Here
we see its core in real code: the trap dispatcher, the assembly trampoline and
the kernel loader.

## K2.1 The context storage

```c
enum { R_RA=0,R_T1,R_T2,R_A0,R_A1,R_A2,R_A3,R_A4,R_A5,R_A6,R_A7,R_T3,R_T4,R_T5,R_T6,R_T0,R_SP };
volatile unsigned mctx[20];     // geretteter Kontext (vom Trampolin gefüllt)
unsigned m_stack[512];          // eigener M-Mode-Stack
```
The trampoline (below) saves all of the kernel's registers into `mctx[]` so that the SBI does
not destroy them. `m_stack[]` is the firmware's own stack ([Chapter 16](16-sbi.md),
[Deep Dive V4](V4-sbi-aufruf-detail.md)).

## K2.2 Sending a character and setting the timer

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
`muart_putc` is the hardware knowledge that the kernel does *not* need – the SBI
encapsulates it. `mset_timer` sets the CLINT and enables the machine timer
(the timer trick from [Chapter 16](16-sbi.md)). Note the "hi all-ones first" – exactly
the trap from [Chapter 12](12-clint-plic.md).

## K2.3 The C dispatcher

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
The **dispatcher** reads the saved arguments (`a7`=extension, `a6`=function) and
carries out the request. It handles **legacy** (putchar/getchar/set_timer/shutdown) and
**SBI v0.2** (Base/probe, TIME, RFENCE, HSM, SRST) – exactly what Linux calls during
boot ([Chapter 16](16-sbi.md)).

## K2.4 The assembly trampoline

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
The **trampoline** is the critical glue: it saves the context, switches to
its own stack, calls `sbi_c` in C, restores everything, skips the
`ecall` (mepc+=4) and returns with `mret`. The register offsets correspond to the
`mctx[]` array from K2.1. See the clock-by-clock explanation in [Deep Dive V4](V4-sbi-aufruf-detail.md).

## K2.5 The interrupt path (timer forwarding)

```asm
mt_irq:
  andi t1, t1, 0xff; li t2, 7; bne t1, t2, mt_idone  # Maschinen-Timer?
  li t1, 0x80; csrc mie, t1       # MTIE aus (quittieren)
  li t1, 0x20; csrs mip, t1       # mip.STIP setzen -> Supervisor-Timer
mt_idone:
  ... Kontext zurück ... mret
```
When the **machine timer** fires, the SBI turns it off and instead sets the
**supervisor timer bit (STIP)** – this way the kernel (thanks to delegation) gets a
clean S timer interrupt ([Chapter 16](16-sbi.md)).

## K2.6 The kernel loader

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
The **loader** receives kernel+DTB over UART into SDRAM ([Chapter 17](17-boot-chain.md))
and jumps via `mret` into S-mode at the kernel – with the Linux boot convention
`a0`=hart ID, `a1`=DTB. From here on Linux runs on *your* processor, and the SBI
services its `ecall`s in the background.

## K2.7 Summary

- `mctx[]` + `m_stack[]` carry the saved context and the firmware's own M stack.
- `sbi_c` is the **dispatcher** (legacy + v0.2); `muart_putc`/`mset_timer` encapsulate
  the hardware.
- The **trampoline** saves/restores the context and calls C; the **IRQ path** forwards
  the timer to S.
- The **loader** fetches kernel+DTB into SDRAM and jumps to S-mode.

---

*Continue with [K3 – Code Walkthrough: the CANopen Slave](K3-code-canopen.md).*
