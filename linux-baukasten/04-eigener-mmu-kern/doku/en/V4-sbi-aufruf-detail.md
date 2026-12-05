# Deep Dive V4 – An SBI call clock by clock

[Chapter 16](16-sbi.md) explained the SBI in principle. Here we trace a
**concrete SBI call** – `console putchar('H')` – without gaps from the kernel to the
UART and back. This ties trap logic ([Chapter 10](10-privilegien-csr-traps.md)),
privilege switching, and firmware into one overall picture.

## V4.1 Starting point

The Linux kernel runs in **S-Mode** (virtual, MMU on) and wants to output the character `'H'`
to the console. It uses the legacy SBI call "console putchar":
- function in `a7` = 1 (putchar),
- character in `a0` = `'H'` = 0x48.

The M-Mode SBI firmware lives in BRAM; `mtvec` points to its trap handler
`m_trap`, `mscratch` to the save area.

## V4.2 Phase 1 – the kernel calls (`ecall`)

```
   Kernel (S-Mode):
     li a7, 1          # Funktion: console putchar
     li a0, 0x48       # 'H'
     ecall             # Bitte an die SBI
```
On `ecall`, the **hardware** raises a trap ([Chapter 10](10-privilegien-csr-traps.md)):

| what | value |
|-----|------|
| `mcause` | 9 (ECALL from S-Mode) |
| `mepc` | address of the `ecall` (return-1) |
| `mstatus.MPP` | S (previous level saved) |
| privilege | → M |
| `pc` | → `mtvec` (= `m_trap`) |

From now on the SBI firmware runs in M-Mode.

## V4.3 Phase 2 – the trap trampoline saves the context

`m_trap` (assembly) must not destroy any kernel registers. It first swaps out a
working register via `mscratch` and then saves everything:

```
   m_trap:
     csrrw t0, mscratch, t0   # t0 = Rettungsbereich, alter t0 nach mscratch
     sw ra,0(t0) ... sw sp,64(t0)   # ra, t1..t6, a0..a7, sp sichern
     csrr t1, mscratch; sw t1,60(t0)   # auch den alten t0 sichern
     csrr t1, mcause
     li t2, 9; bne t1, t2, ...  # == 9? → SBI-Pfad
     la sp, m_stack_top         # eigenen M-Stack setzen
     call sbi_c                 # C-Dispatcher
```

💡 **Why a separate M-stack?** The kernel stack pointer (`sp`) points into
S-Mode memory; the firmware must not use it (and under the MMU it might not
be M-valid at all). So it switches to its own small stack in
BRAM – just like OpenSBI.

## V4.4 Phase 3 – the C dispatcher does the work

`sbi_c` reads the saved arguments and decides:
```c
void sbi_c(void){
    unsigned eid = mctx[R_A7];   // = 1
    unsigned a0  = mctx[R_A0];   // = 0x48 ('H')
    if (eid == 1) {              // console putchar
        while (UART_STAT & 1) {} // warten bis Sender frei
        UART_TX = a0;            // 'H' auf die UART!
        mctx[R_A0] = 0;          // Rückgabe: ok
        return;
    }
    ...
}
```
At this moment `'H'` appears physically on the serial line – and thus in the
terminal on the PC. The return value (0 = ok) is written into the saved `a0`.

## V4.5 Phase 4 – back to the kernel (`mret`)

The trampoline restores the context, skips over the `ecall`, and returns:
```
     la t0, mctx
     csrr t1, mepc; addi t1,t1,4; csrw mepc, t1   # hinter das ecall
     lw ra,0(t0) ... lw sp,64(t0)                 # alle Register zurück
     lw a0,12(t0)                                 # inkl. Rückgabewert a0=0
     lw t0,60(t0)
     mret
```
`mret` ([Chapter 10](10-privilegien-csr-traps.md)): the hardware restores privilege (→ S)
and interrupt state from `mstatus` and jumps to `mepc` (past the
`ecall`). The kernel continues as if nothing had happened – except that `'H'` is now on
the console and `a0=0` (success) came back.

## V4.6 The whole flow at a glance

```mermaid
sequenceDiagram
    participant K as Kernel (S-Mode)
    participant HW as Hardware (trap logic)
    participant SBI as SBI (M-Mode)
    participant U as UART
    K->>HW: ecall (a7=1, a0='H')
    HW->>SBI: mcause=9, pc=mtvec, Priv→M
    SBI->>SBI: save context, M-stack
    SBI->>U: UART_TX = 'H'
    U-->>SBI: (character sent)
    SBI->>HW: mepc+=4, mret
    HW->>K: Priv→S, pc=mepc (continue)
```

## V4.7 The timer case – a bit more complex

With the SBI call `set_timer`, an **interrupt forwarding** additionally happens
([Chapter 16](16-sbi.md)): the SBI sets the CLINT (`mtimecmp`) and enables the
machine timer. When it fires *later*, a **second** trap comes – this time
an interrupt (mcause 0x8000_0007). The trampoline's interrupt path (`mt_irq`)
disables the machine timer and instead sets the **supervisor timer bit
(STIP)** for the kernel. Thanks to delegation ([Chapter 10](10-privilegien-csr-traps.md))
the kernel then gets a clean supervisor timer interrupt – as if it had come
directly from the hardware.

## V4.8 Why this makes the console "driverless"

The decisive point: the kernel only calls `ecall` with `a7=1` – it needs to know **nothing**
about our concrete UART. All the hardware knowledge (the UART address,
the busy bit) sits in the SBI. With `earlycon=sbi`/`hvc0`, Linux's entire
console runs over this one mechanism – and our self-built UART needs
no Linux driver ([Chapter 18](18-linux-anforderungen.md)).

## V4.9 Summary

- An SBI call is an **`ecall`** (trap, mcause 9): hardware switches to M,
  jumps to `mtvec`.
- The **trampoline** saves the context and switches to a **separate M-stack**.
- The **C dispatcher** does the job (here: `'H'` to the UART), sets the
  return value.
- **`mret`** restores privilege/status and returns past the `ecall`.
- The **timer case** additionally forwards the machine timer as a supervisor timer.
- This mechanism makes the **console driverless** – the heart of this project.

---

*Back to the [table of contents](00-index.md).*
