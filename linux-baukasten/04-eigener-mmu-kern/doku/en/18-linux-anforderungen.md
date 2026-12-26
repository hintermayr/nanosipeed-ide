# Chapter 18 – What Linux Requires of the System

Before we build the kernel (Chapter 19) and boot it (Chapter 20), let us clarify: What
exactly does Linux need to be able to run at all on our self-built system? This chapter is the
"Linux-readiness checklist" – and explains
why we went to so much effort (MMU, SBI, SDRAM) in the first place.

## 18.1 The Hard Lower Bound: ISA, MMU, Memory

Linux is not a small program. It demands of the processor:

| Requirement | Why | On our system |
|-------------|-------|---------|
| **M + A** (Mul/Div, Atomics) | kernel & glibc use both | ✅ M2/M3 |
| **Privilege levels S + U** | kernel runs in S, programs in U | ✅ M4 |
| **Sv32 MMU** | virtual memory, process protection | ✅ M5 |
| **Timer** | scheduler clock | ✅ M6/SBI |
| **several MB of RAM** | kernel + processes | ⚠️ only 8 MB |
| **Console** | output/input | ✅ SBI console |
| **Firmware (SBI)** | M-mode services | ✅ M8/M9b.4 |

We built the first six rows in milestones M1–M8. The critical
row is **RAM**: 8 MB is very tight.

## 18.2 The Readiness Check of the Core

Before attempting a real kernel boot (every attempt takes a long time because of the
8-minute transfer), a **readiness check** on the core code is worthwhile: Does it
really have everything that Linux touches during early boot? Three points were checked:

1. **Time CSR (`rdtime`).** Linux reads the time via the `rdtime` instruction (CSR
   `time`, 0xC01). Our core implements `time`/`cycle`/`instret` (they deliver
   the clock counter). ✅ – otherwise Linux would crash on the first time access.

2. **`misa` reports RV32IMASU.** Linux reads `misa` to learn the capabilities.
   Our value `0x40141101` correctly encodes **I, M, A, S, U** (32-bit). ✅ – if
   the S or U bit were missing, Linux would refuse MMU/user operation.

3. **Leniency toward unknown CSRs.** During boot Linux probes many optional CSRs.
   For unknown CSRs our core returns `0` and ignores writes
   (instead of "illegal instruction"). ✅ – this leniency ([Chapter 10](10-privilegien-csr-traps.md))
   prevents early crashes.

All three green → the core is **Linux-capable on the ISA side**. This cheap check on the
code saved potentially hours-long failed attempts on the board.

## 18.3 The Console: the Driver We Do Not Have

A surprising problem: Our UART is self-built – Linux has **no
driver** for it. Normally you would need a kernel-known UART (e.g. "ns16550"
or "liteuart") and would have to replicate its registers exactly. That would be a lot of work.

The elegant solution: **console over the SBI** ([Chapter 16](16-sbi.md)). With the
boot parameters `earlycon=sbi` and `console=hvc0`, Linux sends each character via
`ecall` to our SBI. Linux only "sees" the SBI console, not our UART. This way
we bypass the driver problem entirely – a big advantage of the SBI layer.

## 18.4 The Userspace Problem: glibc Does Not Fit in 8 MB

A kernel alone is useless – it needs a **userspace**, at least a first
program `/init`. Normally you build that with **Buildroot** (a tool that
produces kernel + userspace). But here a nasty surprise lurked:

⚠️ **Pitfall (real, fundamental).** For **RISC-V 32-bit**, Buildroot offers only
**glibc** as a C library – the smaller alternatives **musl** and **uClibc**
are only cleared there for RISC-V **64-bit**. glibc is several MB in size and, together
with the kernel, **never fits in 8 MB**. The full Buildroot userspace path simply is
**not viable** on this hardware.

The consequence: Instead of a libc userspace we build a **tiny static
`/init` without libc** – a program a few hundred bytes in size that uses the
Linux system calls directly. Details in [Chapter 19](19-kernel-bauen.md).

## 18.5 The RAM Calculation

Let us make the 8-MB calculation concrete:
```
   8192 KB   gesamtes SDRAM
  −5268 KB   Linux-Kernel-Image
  ───────
  ≈2900 KB   frei für ALLES andere:
             - Kernel-Seitentabellen, Slab-Caches, Stacks
             - das initramfs (entpackt)
             - jeden laufenden Prozess
```
Around 2.9 MB of free working memory for a Linux 6.6 kernel – that is **below the
comfort range**. Linux 6.6 rather expects ≥ 16 MB. Whether it reaches the first
program in 2.9 MB is open – "Out of memory" can also occur. This limit is the
project's toughest adversary (see [Chapter 21](21-debugging-ausblick.md)).

## 18.6 "Without C" All the Way into the Kernel

Because our core cannot do **compressed instructions** ([Chapter 6](06-riscv-isa.md)),
**the kernel too must be compiled without C**. A kernel *with* C instructions would
trigger "illegal instruction" on the first compressed instruction and crash immediately.
Enforcing that is surprisingly tricky in the kernel configuration (Chapter 19).

## 18.7 The Tooling Question: Which Toolchain?

The kernel needs a **Linux-oriented** RISC-V toolchain – the bare-metal
toolchain (`riscv-none-elf-gcc`) cannot build one kernel component (the "vDSO").
We use `riscv64-linux-gnu-gcc` (installable via `apt`), which compiles rv32.
The `/init`, by contrast, is still built with the bare-metal toolchain (it needs
no libc). Chapter 19 goes deeper into this as well.

## 18.8 Summary

- Linux requires **M, A, S/U, Sv32 MMU, timer, console, SBI** – all built
  (M1–M8) – and **enough RAM**: here the bottleneck.
- A **readiness check** (rdtime ✅, misa=RV32IMASU ✅, lenient CSRs ✅)
  confirmed the ISA capability before an expensive boot attempt started.
- The **console runs over the SBI** – our UART needs no Linux driver.
- **Userspace pitfall:** Buildroot offers only glibc (too large) for RV32 → we build a
  **tiny static `/init` without libc**.
- **RAM calculation:** ~2.9 MB free – below Linux's comfort range.
- **Without C** must be carried all the way into the kernel.

Now we know *what* Linux needs. In the next chapter we really build the kernel
– with all the configuration pitfalls.

---

*Continue with [Chapter 19 – Building the Linux Kernel](19-kernel-bauen.md).*
