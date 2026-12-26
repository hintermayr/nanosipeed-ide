# Chapter 17 – The Boot Process and the Boot Chain

We have hardware and firmware. But how does a **5 MB Linux kernel** get into memory
and into execution when the boot RAM is only 16 KB in size? This chapter explains
the **boot chain** – the path from power-on to the jump into the kernel. Files:
`boot_linux.c`, `linux/upload-linux.py`.

## 17.1 The Space Problem

```
   Boot-BRAM:  16 KB   ← hier läuft die Firmware, zu klein für den Kernel
   SDRAM:       8 MB   ← hier muss der Kernel hin
   Kernel:    ~5 MB    ← passt ins SDRAM, aber wie kommt er dorthin?
```

The kernel resides on the PC as a file. There is no storage medium on the board
from which the firmware could load it (no hard disk). So we need a way to get the
kernel **from the PC into SDRAM**.

## 17.2 The Chosen Path: Loading over the Serial Line

The simplest solution without new hardware: the firmware **receives the kernel over
the UART** (the same serial line as the console) and writes it into SDRAM. No
additional SPI flash reader needed – just firmware plus a small host script on the
PC.

📐 **Diagram – the boot chain:**

```
   PC (upload-linux.py)                Board (boot_linux.c)
   ───────────────────                 ────────────────────
   1. öffnet /dev/ttyUSB1
                                        [Reset] Firmware startet im BRAM
                        ◄── "SENDKERNEL" (Board ist bereit)
   2. sendet [Größe Kernel]
             [Größe DTB]      ──►       liest Größen
   3. sendet Kernel-Bytes     ──►       schreibt sie ins SDRAM @0x80000000
   4. sendet DTB-Bytes        ──►       schreibt DTB  @0x807F0000
                                        5. springt per mret nach S-Mode
                                           in den Kernel (a0=hartid, a1=DTB)
                        ◄── Linux-Boot-Log
```

## 17.3 The Load Layout in SDRAM

Where in SDRAM does what go? An important design decision:
```
   0x8000_0000  ┌─────────────────────┐
                │  Linux-Kernel-Image  │  (~5 MB)
                │                      │
   ~0x8051_6000 ├─────────────────────┤
                │  freier Arbeits-RAM  │  ← für Linux (~2,9 MB)
   0x807F_0000  ├─────────────────────┤
                │  Device-Tree (DTB)   │  (797 Bytes, ganz oben)
   0x8080_0000  └─────────────────────┘  (8 MB Ende)
```
Because our SBI sits in **BRAM** (not in SDRAM), the **entire** SDRAM is free for
Linux – the kernel comes directly to the start of RAM `0x8000_0000`. The DTB goes
all the way to the top, where the kernel does not overwrite it.

## 17.4 The Handover Moment: mret into the Kernel

After loading, the firmware makes the decisive jump – from M mode (firmware) to
S mode (kernel):
```c
// MPP = S (bei mret nach S-Mode wechseln), mepc = Kernel-Einsprung
mstatus = (mstatus & ~0x1800) | 0x0800;
mepc = 0x80000000;                 // Kernel-Image-Anfang
// Linux-Boot-Konvention: a0 = Hart-ID, a1 = Zeiger auf den DTB
register unsigned a0 asm("a0") = 0;
register unsigned a1 asm("a1") = 0x807F0000;
asm volatile("mret");              // Sprung in den Kernel!
```
From here on the Linux kernel runs in S mode, and our SBI serves its `ecall`s in
the background (console, timer …). That is the seamless transition from "our code"
to "foreign code on our computer".

💡 **Background – the a0/a1 boot convention.** RISC-V Linux expects fixed values
when jumping into the kernel: `a0` = the hart ID (processor number, 0 for us) and
`a1` = the physical address of the **device tree**. The kernel reads from the DTB
how much RAM there is, which peripherals exist, and which boot parameters apply.
Without a valid DTB at `a1`, the kernel does not start.

## 17.5 The Device Tree (DTB)

How does the kernel "know" what our hardware looks like? From the **device tree** –
a compact description format of the hardware. Our `eigenkern.dts` tells the kernel:
```dts
cpu { riscv,isa = "rv32ima"; mmu-type = "riscv,sv32"; };   // CPU-Fähigkeiten
memory@80000000 { reg = <0x80000000 0x00800000>; };        // 8 MB RAM ab 0x8000_0000
chosen { bootargs = "console=hvc0 earlycon=sbi rdinit=/init"; };  // Boot-Parameter
```
This text is translated with `dtc` (device tree compiler) into the binary **DTB**
that the firmware loads into SDRAM. More on this in [Chapter 19](19-kernel-bauen.md).

## 17.6 Two Traps in Serial Loading

⚠️ **Trap 1 – no FIFO, send nothing during reception.** Our UART has no buffer
(FIFO). If the firmware were to *send* a character during reception (e.g. a progress
dot), it would block for ~87 µs doing so – and miss incoming bytes during that time.
Result: a corrupted kernel. Solution: during reception **send absolutely nothing**;
the host script shows the progress.

⚠️ **Trap 2 – the SENDKERNEL race.** The board sends "SENDKERNEL" **once** at
startup. If the PC opens the serial interface a moment too late, it misses this
message – and both wait for each other forever. Solution: the host script listens
only briefly and **then sends anyway** (the board has long been waiting for the
data).

## 17.7 The Transfer Duration – Patience

5 MB over 115200 baud (≈ 11.5 KB/s) takes **about 7–8 minutes**. That is the price
for the simple serial path. It would be faster via SPI flash (write the kernel into
flash permanently once and load it from there) – that would be the next expansion
step ([Chapter 21](21-debugging-ausblick.md)).

## 17.8 What Actually Works

On the real board the boot chain runs **completely up to the handover**:
- The firmware reports in ("NSBI ready", "SENDKERNEL"),
- receives the complete 5 MB kernel + DTB error-free into SDRAM,
- and jumps to S mode ("Starting Linux …").

This proves: the entire self-built hardware and firmware stack carries up to the
kernel. What the kernel does after that (and why it currently still stays silent)
is the topic of [Chapter 21](21-debugging-ausblick.md).

## 17.9 Summary

- The 5 MB kernel does not fit into the 16 KB BRAM → it is **loaded over the UART
  into SDRAM** (no extra hardware needed).
- Load layout: kernel at `0x8000_0000`, DTB at the very top – the full SDRAM is
  free because the SBI sits in BRAM.
- The handover is an **`mret` to S mode** with `a0`=hart ID, `a1`=DTB (Linux boot
  convention).
- The **device tree** describes the hardware to the kernel (CPU, RAM, boot
  parameters).
- Two traps: **send nothing during reception** (no FIFO) and the **SENDKERNEL
  race** (send anyway).
- The transfer takes ~8 minutes; the chain carries on the board **up to the
  handover**.

With that, Part III is complete. In Part IV we devote ourselves entirely to the
operating system: what Linux demands, how to build the kernel, how it boots – and
where we stand.

---

*Continue with [Chapter 18 – What Linux demands of the system](18-linux-anforderungen.md).*
