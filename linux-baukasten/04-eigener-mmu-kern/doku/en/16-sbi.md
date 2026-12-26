# Chapter 16 – SBI: the Firmware Interface (M8 / M9b.4)

Between our hardware and the Linux kernel sits a **firmware** – the
counterpart to a PC's BIOS/UEFI. In RISC-V, this layer is called **SBI**
(Supervisor Binary Interface). This chapter explains what the SBI is, why you need
it, and how we wrote an **own** one. Files: `test_m8.c`,
`test_sbi_linux.c`, `boot_linux.c`.

## 16.1 Why a Firmware Layer at All?

The Linux kernel runs in **S-Mode** ([Chapter 10](10-privilegien-csr-traps.md)).
Some things, however, are allowed only in **M-Mode**: setting the machine timer, shutting
the system down, low-level hardware matters. Instead of giving the kernel M rights (unsafe
and non-portable), there is a thin M-Mode firmware that offers such services.
The kernel *asks* it for them – via `ecall`. This service interface **is** the
SBI.

```
   ┌───────────────┐   ecall (Bitte)    ┌──────────────────┐
   │ Linux (S-Mode)│ ─────────────────► │ SBI-Firmware (M)  │
   │               │ ◄───────────────── │ erledigt + Antwort│
   └───────────────┘   Rückgabe          └──────────────────┘
```

The standard product for this is called **OpenSBI**. We wrote an **own, lean
SBI** that masters the same calls – for the sake of learning and because it gets by
without external dependencies.

## 16.2 How an SBI Call Proceeds

The mechanism uses exactly the trap logic from [Chapter 10](10-privilegien-csr-traps.md):

1. The kernel places arguments in registers (`a0`, `a1`, …) and the desired
   function in `a7`/`a6`, then executes **`ecall`**.
2. The hardware triggers a trap (`mcause = 9`, "ECALL from S") and jumps into
   the M-trap handler (`mtvec`).
3. The handler (our SBI) reads `a7`/`a6`, does the job, places the result
   in `a0`/`a1`, increments `mepc` by 4 (past the `ecall`), and returns with `mret`.
4. The kernel continues as if `ecall` had been a normal function.

📐 **Diagram – an SBI call (console putchar):**

```
   Kernel:  a0='H', a7=1, ecall  ──► [Trap, mcause=9]
                                        │
   SBI:     liest a7=1 → "putchar"      ▼
            schreibt 'H' auf UART-Register
            a0=0 (ok), mepc+=4, mret
                                        │
   Kernel:  läuft weiter ◄──────────────┘   (auf dem UART erscheint 'H')
```

## 16.3 The Trap Handler with Full Context

A real SBI handler must leave **all** of the kernel's registers untouched (except
for the return value). So on entry it saves the complete context and restores
it on exit. Moreover, it needs its **own M-Mode stack**
(it must not use the kernel's stack). The basic skeleton (assembly
trampoline):

```
   m_trap:
     csrrw t0, mscratch, t0     # t0 zeigt jetzt auf den Rettungsbereich
     sw ra,0(t0) ... sw sp,64(t0)   # alle Register retten
     csrr t1, mcause
     bltz t1, interrupt_pfad        # Interrupt? → anders behandeln
     li t2, 9; bne t1, t2, fault    # keine ecall-9 → unerwartet (Diagnose)
     la sp, m_stack_top             # eigener M-Stack
     call sbi_c                     # die eigentliche Arbeit in C
     csrr t1, mepc; addi t1,t1,4; csrw mepc, t1   # hinter das ecall
     lw ... (alle Register zurück) ... ; mret
```

The actual case distinction conveniently sits in **C** (`sbi_c`): it reads the
saved arguments from the save area and decides.

## 16.4 Which Services Our SBI Offers

When booting, Linux calls a manageable set of SBI functions. Our SBI can:

| Service | What it does |
|--------|------------|
| **console putchar** | one character to the UART (the **console**!) |
| **console getchar** | read one character from the UART |
| **set_timer** | set the machine timer (for the scheduler) |
| **Base/Probe** | report version, answer "can you do function X?" |
| **HSM** | hart status ("this core is running") |
| **RFENCE** | TLB/fence (with one core, a local `sfence.vma`) |
| **SRST** | shut down/restart the system |

💡 **Background – the console trick.** Linux can run its **entire console**
over the SBI via `earlycon=sbi` and `hvc0`: every character goes by
`ecall` to our SBI, which places it on the UART. The decisive advantage: our
*self-built* UART needs **no** Linux driver – Linux only "sees" the
SBI console. That is what makes the console part of the Linux boot feasible in the
first place.

## 16.5 The Timer Trick: M→S Forwarding

The kernel wants a **supervisor** timer, but only M may set the machine timer.
Our SBI bridges this:
1. Kernel calls `set_timer(time_point)`.
2. SBI sets the CLINT (`mtimecmp`) and enables the machine timer interrupt.
3. When the machine timer fires, the SBI catches it (in M), disables it, and
   **instead sets the supervisor timer bit (`STIP`)** for the kernel.
4. Thanks to delegation ([Chapter 10](10-privilegien-csr-traps.md)), the kernel gets
   a clean supervisor timer interrupt – as if it came directly from the hardware.

## 16.6 Legacy vs. v0.2 – Two SBI Generations

The SBI specification comes in two styles, and Linux uses both:
- **Legacy (v0.1):** simple calls, function in `a7` (putchar=1, getchar=2,
  set_timer=0, shutdown=8).
- **v0.2+:** structured "extensions" with `a7`=extension ID and `a6`=function ID,
  return value as `{error code, value}`. These include Base (version query, probe),
  TIME (timer), HSM, SRST, and others.

Our Linux-capable SBI (`test_sbi_linux.c`, `boot_linux.c`) masters **both**:
legacy console for the earliest booting (earlycon), plus the v0.2 extensions that the
kernel queries afterward.

## 16.7 Verification: Self-Checking under the MMU

The SBI can be elegantly self-checked: a small **S-Mode test core** (which simulates
the Linux kernel) runs **under the switched-on Sv32 MMU** and calls all
SBI functions – and checks the return values:
- version query returns "0.2",
- "can you do TIME/HSM?" returns "yes",
- the MMU translation is correct,
- a timer set via SBI triggers the supervisor timer interrupt.

Result: **8/8** (`sim_sbi_linux.sh`). This proves: our SBI provides exactly
the environment in which a Linux kernel would run – entirely from our own code.

🔧 **Practice:**
```bash
./sim_m8.sh         # Mini-SBI: M→S + Timer-Weiterleitung
./sim_sbi_linux.sh  # Linux-taugliche SBI → PASS 8/8
```

## 16.8 Summary

- The **SBI** is the M-Mode firmware that the Linux kernel (S-Mode) asks for
  services via **`ecall`** – the "BIOS" of RISC-V.
- An SBI call is a **trap** (`mcause=9`): save → decide in C → answer
  → `mret`.
- The handler uses its **own M stack** and full **context** preservation.
- Services: **console** (the driver-free console trick!), **timer** (with M→S
  forwarding), Base/Probe, HSM, RFENCE, SRST.
- Our SBI supports **legacy and v0.2** – Linux uses both.
- Verified **self-checking under the MMU: 8/8**.

Now we have hardware *and* firmware. In the next chapter we see how the
system starts and gets the Linux kernel into memory in the first place – the
**boot chain**.

---

*Continue with [Chapter 17 – The Boot Process and the Boot Chain](17-boot-chain.md).*
