# Chapter 20 – The Linux Boot Process from the Inside

We have built the kernel and loaded it into SDRAM. But what happens *inside* when
the kernel takes control? This chapter follows the boot process step by step –
from the first instruction to the first user program. This knowledge is crucial for
understanding the current debug status ([Chapter 21](21-debugging-ausblick.md)).

## 20.1 The image format: the header

A RISC-V Linux `Image` begins **not** with normal code, but with a fixed
**header**. The first bytes look like this:

```
   Offset  Inhalt
   0x00    code0   – ein Sprungbefehl (überspringt den Header)
   0x04    code1
   0x08    text_offset (64 Bit) – wo im RAM das Image liegen soll (meist 2 MB!)
   0x10    image_size
   0x18    flags
   ...     version, magic ("RISCV"), ...
```

💡 **Background – `text_offset` = 2 MB.** This field tells the bootloader: "Load
me at **RAM base + text_offset**." On RISC-V that is usually **2 MB**. If you load
the image to the wrong place (e.g. directly at the RAM base), the kernel later
miscalculates during RAM detection – with fatal consequences when switching the MMU.
That was exactly our "last mile" (Chapter 21).

The first instruction (`code0`) is a jump over the header to the real startup code.

## 20.2 Phase 1 – `head.S`: the bare startup sequence

The real entry point is in assembly (`arch/riscv/kernel/head.S`). It runs in
**S mode, with the MMU turned off** (physical) and does the following in order:

1. **Save registers:** `a0` = hart ID, `a1` = DTB pointer (our boot convention
   from [Chapter 17](17-boot-chain.md)) are remembered.
2. **Early trap vector:** a minimal `stvec`, so that early errors don't jump into
   the void.
3. **Zero BSS**, set up the stack.
4. **Build early page tables** (`setup_vm`): the kernel sets up the mapping
   that maps it from its **virtual** address (`PAGE_OFFSET`, 0xC000_0000 on rv32)
   to its **physical** location – plus an **identity
   mapping** (physical = physical) as a "trampoline".
5. **Turn on the MMU** (`relocate_enable_mmu`): `satp` is set, an
   `sfence.vma` is executed – from now on **virtual memory is active**.
6. **Jump into the virtual address space** and on to `start_kernel` in C.

📐 **Diagram – the critical MMU-switch moment:**

```
   vorher (physisch):   PC = 0x8020_00XX   ─┐
                                            │ satp setzen + sfence.vma
   Trampolin-Map:       0x8020_0000 → 0x8020_0000 (identisch)  ← hält den PC gültig
   Kernel-Map:          0xC000_0000 → 0x8020_0000 (virtuell)
                                            │
   nachher (virtuell):  Sprung zu 0xC000_00XX ─┘
```

⚠️ **This is exactly where our bug was.** If the load address does not match the
`text_offset`, the kernel builds these mappings incorrectly. When the MMU is turned on,
the physical PC is then **not** mapped → an **Instruction Page
Fault (mcause 12)**, only ~150 bytes after the start. This symptom, made visible by our
SBI diagnostics, led straight to the cause ([Chapter 21](21-debugging-ausblick.md)).

## 20.3 Phase 2 – `start_kernel`: the C world wakes up

Once the MMU is on and the kernel runs virtually, the big C function
`start_kernel()` begins. It initializes, in a fixed order, among other things:

1. **`setup_arch`:** reads the **device tree** (from `a1`), learns from it the
   RAM size (our `memory@80000000`, 8 MB) and the boot parameters
   (`console=hvc0 earlycon=sbi …`). Here the **earlycon** console is also
   activated – from now on the first characters *should* appear over our SBI.
2. **Memory management:** `mem_init` sets up the page allocator, counts the
   free RAM. Here it is decided whether the ~2.9 MB is enough.
3. **Scheduler, timer:** the timer is set up (via our SBI
   `set_timer`).
4. **Initialize drivers**, file systems, unpack the **initramfs**.
5. **`rest_init`:** creates the first process and at the end calls `/init`.

📐 **Diagram – the boot seen from the outside:**

```mermaid
graph TD
  H["head.S (physical)"] --> V["MMU on → virtual"]
  V --> SA["setup_arch:<br/>read DTB, earlycon=sbi"]
  SA --> MM["mem_init:<br/>count RAM (8 MB)"]
  MM --> SCH["Scheduler + timer (SBI)"]
  SCH --> IR["unpack initramfs"]
  IR --> INIT["start /init (user mode)"]
  INIT --> OK["Linux is running!"]
```

## 20.4 Phase 3 – from the kernel to the first program

At the very end the kernel jumps into **user mode (U)** and runs `/init`.
`/init` is our tiny static program ([Chapter 19](19-kernel-bauen.md)):
it makes a `write` syscall (which, via the kernel, goes to the SBI console) and prints
its sign of life. When **this** text appears, Linux is fully
booted – from the bare FPGA to the running userspace process.

## 20.5 What to expect in the boot log

A successful boot shows roughly the following over the SBI console:
```
   [    0.000000] Linux version 6.6.52 ...
   [    0.000000] Machine model: NanoSipeed Tang Nano 20K (eigener RV32IMA-Kern)
   [    0.000000] earlycon: sbi0 ... 
   [    0.000000] Zone ranges: ...
   [    0.000000] Memory: ... available
   ...
   [    x.xxxxxx] Run /init as init process
   ======================================
     Eigener RISC-V (RV32IMA+Sv32) bootet
     Linux -> /init laeuft im User-Mode!
   ======================================
```
The first line ("Linux version") is the milestone: as soon as it appears, the
kernel is running and talking over *our* SBI. Everything before it (head.S, MMU switch)
must then have run error-free.

## 20.6 Why the boot is slow

At 27 MHz **without caches**, every memory access is "expensive" (the SDRAM opens each
row anew, [Chapter 13](13-sdram.md)), and the MMU walks the
page tables on every access ([Chapter 11](11-mmu-sv32.md), no TLB). The kernel executes
millions of instructions during boot – this takes **minutes**, not seconds. Patience is
part of the experiment.

## 20.7 Summary

- The `Image` begins with a **header** including **`text_offset` (usually 2 MB)** –
  the load address must be correct.
- **Phase 1 (`head.S`, physical):** save registers, build page tables,
  **turn on the MMU** (the critical switch moment), jump into the virtual space.
- **Phase 2 (`start_kernel`, virtual):** read DTB (**earlycon=sbi**!), count RAM,
  scheduler/timer (SBI), unpack initramfs.
- **Phase 3:** `/init` in user mode – the sign of life.
- The **first "Linux version" line** is the proof that head.S + MMU switch
  worked.
- The boot is **slow** (27 MHz, no caches, no TLB).

With this it is clear how Linux boots inside – and where our journey currently stands. The
last chapter summarizes the debug status and the outlook.

---

*Continue with [Chapter 21 – Debugging, Limits and Outlook](21-debugging-ausblick.md).*
