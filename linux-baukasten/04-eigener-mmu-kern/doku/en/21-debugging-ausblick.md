# Chapter 21 – Debugging, Limits, and Outlook

This final chapter is the most honest one: It shows **how to find bugs on real
hardware**, where the project currently stands, and where the journey can continue.
The debugging of the "last mile" in particular is more instructive than any success.

## 21.1 The Status: Up to Handoff to the Kernel

Let us summarize what **works and is proven**:

| Layer | Status |
|-------|--------|
| Custom RV32IMA core (ISA, M/S/U, Sv32) | ✅ Simulation M1–M5 green |
| CLINT/PLIC, SDRAM controller | ✅ M6/M7 green, SDRAM **on the board** confirmed |
| SoC top, bitstream | ✅ on the board, console + LEDs |
| Linux-capable SBI | ✅ **8/8** in simulation (under MMU) |
| Linux kernel (5.1 MB, rv32ima, without C) | ✅ built |
| Boot chain (kernel over UART into SDRAM) | ✅ on the board, complete transfer |
| Kernel handoff (mret to S-mode) | ✅ "Starting Linux …" |
| Kernel runs to the prompt | ✅ **achieved** – boot to `/init` in user mode (see Chapter 22) |

The **entire self-built stack** – every logic cell, every line of Verilog and
firmware – carries **up to handoff to the Linux kernel**. For a solo project
on 8 MB of RAM that is an extraordinary result.

## 21.2 Debugging on Real Hardware – the Basic Problem

In simulation you see every signal. On the board you see **only the UART**.
When the kernel "does nothing", you initially do not even know *whether* it runs, *where* it
hangs, or *why*. Each attempt also costs ~10 minutes (the 8-minute transfer).
So you have to gain maximum information with **few, targeted experiments**.

## 21.3 The Key Technique: the SBI as a Diagnostic Probe

The decisive idea: Our **SBI firmware runs in M-mode and sees every trap**
– including the kernel's. We retrofit the M-trap handler so that on every
**unexpected** exception (not a normal `ecall`) it outputs the diagnostic registers over
the UART:

```c
void mdiag(void){
    unsigned c, e, t;
    asm("csrr %0,mcause":"=r"(c));   // warum?
    asm("csrr %0,mepc":"=r"(e));     // wo?
    asm("csrr %0,mtval":"=r"(t));    // welche Adresse?
    puts("[M-TRAP] mcause="); puthex(c);
    puts(" mepc="); puthex(e); puts(" mtval="); puthex(t);
    for(;;) wfi;
}
```
In addition, for the diagnosis we delegate **nothing** to S-mode (`medeleg=0`),
so that *every* fault of the kernel lands in M and becomes visible. This way the
firmware makes the "mute" kernel bug speak.

## 21.4 The Finding

The diagnostic boot delivered the decisive line:
```
   [M-TRAP] mcause=0x0000000C  mepc=0x80000098  mtval=0x80000098
```
Translated:
- **mcause 0x0C = 12 = Instruction Page Fault** (error during the *instruction fetch*).
- **mepc = 0x8000_0098** – only ~150 bytes after the kernel start.
- **mtval = 0x8000_0098** – the address that was not mapped.

That is very precise information: The kernel dies **exactly when the MMU is first
switched on** in `head.S` ([Chapter 20](20-linux-boot-intern.md)). When
switching to virtual memory, the physical program counter is suddenly no
longer mapped → fetch page fault.

## 21.5 The Hypothesis: the Load Address (`text_offset`)

The most likely cause: The image has a **`text_offset` of
2 MB** in the header. The kernel expects to reside at **RAM base + 2 MB** (`0x8020_0000`), and
computes the RAM base back from it. If we loaded it at the RAM base itself
(`0x8000_0000`), this calculation is wrong – the early page tables are
built incorrectly, and the MMU switch fails exactly as observed.

The correction (loading the kernel at **`0x8020_0000`**) did indeed bring the kernel
**much further**: The fault moved from `relocate_enable_mmu` (0x98) to
**`setup_vm`** (~3.7 MB into the kernel) and became a **`BUG_ON`** (mcause 3,
ebreak). The diagnostic probe resolved the address via the `System.map`:

```
   [M-TRAP] mcause=0x00000003  mepc=0x8059081C  →  setup_vm +0x78  (BUG_ON)
```

This `BUG_ON` reveals the next condition: **`setup_vm` requires a
4-MB-aligned load address** (PMD_SIZE under Sv32). `0x8020_0000` is only
2-MB-aligned → BUG. So the load address must be **4-MB-aligned**
(`0x8000_0000` or `0x8040_0000`). With `0x8000_0000` (4-MB-aligned), in turn,
`relocate_enable_mmu` faults when switching satp – an MMU trampoline detail. The
A/D-bit handling of the MMU was **ruled out** as a cause (it writes A/D
back correctly). The next step is to check `relocate_enable_mmu` and the
trampoline mapping of the kernel against the behavior of our MMU – several
board iterations.

This is how the diagnosis works its way forward fault by fault: Each solved bug exposes the
next, and each is, thanks to the probe, named exactly instead of "it does nothing".

💡 **Background – the actual lesson.** The value of this chapter lies not
in the one fix, but in the **method**: From "it does nothing" a
self-built diagnostic probe produced an exact diagnosis (`cause/epc/tval`). This
ability – to build the necessary visibility yourself – is the most important tool of all
in hardware-near debugging.

## 21.6 The Big Limit: 8 MB RAM

Even if the kernel gets through the MMU switch, the toughest hurdle awaits:
**2.9 MB of free RAM** ([Chapter 18](18-linux-anforderungen.md)). Linux 6.6 could report "Out of
memory" in `mem_init` or when unpacking the initramfs. A first success
could therefore also be "kernel boots up to the memory shortage" – likewise a
valuable proof that head.S, MMU, and SBI console work.

## 21.7 Outlook: How It Could Continue

The project is a foundation, not an endpoint. Sensible next steps:

- **Shrink the kernel further.** Build up from `tinyconfig` instead of `rv32_defconfig`;
  strip every non-essential option. Every MB saved helps against the
  RAM limit.
- **Higher clock.** The core manages ~38 MHz. With a clean PLL configuration the
  clock could be raised → faster boot.
- **TLB in the MMU.** A small translation cache ([Chapter 11](11-mmu-sv32.md))
  would save the many page-table walks – noticeably faster.
- **Caches.** An instruction/data cache in front of the SDRAM would be the biggest
  speed gain (and a large subproject of its own).
- **Pipeline.** Pipelining the multi-cycle core ([Chapter 5](05-prozessor-grundlagen.md))
  raises the instructions-per-clock considerably – demanding, but the "supreme discipline".
- **SPI flash boot.** Write the kernel once permanently into the SPI flash and load
  from there, instead of 8 minutes over UART each time – more comfortable for iterations.

## 21.8 What You Take Away from This Project

Beyond Linux booting or not – the project conveys a rare,
end-to-end understanding:

- **From the bottom up:** from the logic cell (LUT/DFF) through the processor and the
  MMU up to the operating system – without a "magical black box" in between.
- **Test-driven discipline:** every building block proven individually before the next
  came. That is the reason why the hardware ultimately worked *on the first try*.
- **Debugging as construction:** building the necessary visibility yourself
  (differential tests, "PASS n/n", the SBI diagnostic probe).
- **Honesty about limits:** 8 MB are 8 MB; the limit is named, not
  concealed.

A complete computer, from the logic cell to the kernel handoff, self-built
and understood. The "last mile" to the prompt is clearly outlined – and the path there
has touched every layer of computer technology.

---

*Back to the [Table of Contents](00-index.md) · continue to the
[Appendices](A-befehlsreferenz.md).*
