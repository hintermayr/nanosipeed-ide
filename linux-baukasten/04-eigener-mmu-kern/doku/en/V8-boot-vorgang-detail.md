# V8 – The Boot Process Clock by Clock: from Reset to S Mode

[Chapter 17](17-boot-chain.md) showed the **boot chain as a whole** – the
space problem, the serial loading, the load layout. This chapter does something
different: it follows the boot **clock by clock**, from the very first instruction after the
reset until the moment the processor runs in S mode for the first time.
We quote exclusively real project code – assembly, C and Verilog –
and name every address and every CSR by its real name.

The three files that form this path:
- `start_main.S` – the assembly startup code (stack, `.bss`, jump to C),
- `boot_linux.c` – the M-mode SBI firmware with kernel loader,
- `soc_linux_top32.v` / `rv32ima_mmu_core.v` – the hardware that fixes the reset vector
  and the address decoding.

Where V4 dissects a *single running* SBI call and V5 the trap path, V8 shows
the *commissioning before that*: how does the system even get into the state in which
V4 and V5 can begin?

## V8.1 Clock 0 – the reset

When the supply voltage is applied (or when the reset button is pressed), the
FPGA pulls the reset line `resetn` to 0. The processor core reacts to this in its
central state machine. In `rv32ima_mmu_core.v`:

```verilog
if (!resetn) begin
    state<=S_FETCH; pc<=32'd0; mem_valid<=1'b0; mem_wstrb<=4'b0; mem_instr<=1'b0;
```

Two things are fixed here – and they decide everything that follows:

1. **`pc<=32'd0`** – the program counter is set to **0x0000_0000**. That is
   our **reset vector**. There is no boot ROM indirection, no
   reset-vector trick like on large CPUs: the first instruction simply sits at
   address 0.
2. **`state<=S_FETCH`** – the machine begins in the fetch state, so it immediately fetches
   the instruction that `pc` points to.

## V8.2 Why 0x0 points to our boot code

The fact that the PC points to 0 is only useful if our code also lies at address 0. That
is handled by the **address decoding** of the SoC. In `soc_linux_top32.v` the
address space is split into slaves:

```verilog
wire is_ram   = (mem_addr < (BRAM_WORDS*4));
wire is_sdram = (mem_addr[31] == 1'b1);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_plic  = (mem_addr[31:24] == 8'h0C);
wire is_utx   = (mem_addr == 32'h0200_0008);
wire is_ustat = (mem_addr == 32'h0200_000C);
wire is_urx   = (mem_addr == 32'h0200_0014);
```

With `BRAM_WORDS = 32768`, `is_ram` covers the range **0x0000_0000 …
0x0001_FFFF** – that is, **128 KiB boot BRAM from address 0**. This BRAM is a
real block RAM in the FPGA, which is preloaded directly with our firmware image
during configuration:

```verilog
(* syn_ramstyle = "block_ram" *)
reg [31:0] bram [0:BRAM_WORDS-1];
initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
```

`$readmemh(BRAM_INIT, bram)` loads `firmware.hex` (the parameter `BRAM_INIT`) into
the block RAM already at the start of synthesis. That means: at the moment the core, after
the reset, reads from address 0, **our first instruction is already there** – it
was burned into the FPGA block memories with the bitstream. There is no
separate loading process for the firmware; it *is* the initial content of the BRAM.

> The complete picture of the address map and the bus connection is in
> [Chapter 14](14-soc-top.md) and in the deep dive V7; here only one thing matters: 0x0
> = BRAM = our code.

The first 32-bit value read (`bram[0]`) is therefore the first instruction executed.
Which one that is is determined by the linker – and that is where it continues.

## V8.3 The startup code `start_main.S` – instruction by instruction

The linker (`link_m9.ld`) ensures that the startup code lands at the very start of the BRAM:

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K }
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    ...
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

`*(.text.init)` is placed first, and exactly in this section the startup code
puts its `_start`. This guarantees: **address 0 = `_start`.** The linker also
defines `_stack_top` at the upper end of the BRAM (0x0002_0000, i.e. 128 KiB).

The complete startup code from `start_main.S`:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main
3:  j    3b
```

Read clock by clock:

- **`la sp, _stack_top`** – the first meaningful instruction sets the **stack pointer**.
  Before that `sp` is undefined; but every C function needs a valid stack.
  It points to the upper end of the BRAM (128 KiB) and grows downward from there.
- **`la t0, _sbss` / `la t1, _ebss`** – start and end of the `.bss` region that the
  linker has marked.
- **The loop `1:` … `j 1b`** zeroes the entire `.bss` word by word (`sw zero`).
  The comment in the source explains why this is necessary: *"The zeroing is necessary,
  because firmware.hex only covers the loaded sections – uninitialized
  C globals would otherwise be undefined."* Globals like `volatile unsigned mctx[20]`
  must start defined at 0.
- **`2: call main`** – the jump into the C code. From here `main()` from
  `boot_linux.c` runs.
- **`3: j 3b`** – an infinite loop as a safety net in case `main` ever returns
  (it does not, but a RISC-V startup code never lets the PC run into the void).

💡 **Note:** The comment header mentions "PicoRV32", but it is built against our
own `rv32ima_mmu_core` – the startup code is deliberately so minimal that it fits any
RV32 core. There is **no** CSR initialization here; the core starts
implicitly in **M mode** (the highest privilege level), as the RISC-V specification
requires after reset. The privileged setup is only done by `main`.

## V8.4 `main()` – the M-mode initialization of the SBI

Now C code runs in M mode. `main()` in `boot_linux.c` sets up the
SBI runtime before anything is loaded:

```c
void main(void){
    CSRW(mscratch,(unsigned)mctx);
    CSRW(mtvec,(unsigned)&m_trap);
    CSRW(mideleg,0x222);        /* SSIP(1)+STIP(5)+SEIP(9) an S delegieren */
    CSRW(medeleg,(1u<<12)|(1u<<13)|(1u<<15)|(1u<<8)|(1u<<0)|(1u<<4)|(1u<<6));
    load_and_boot();
    for(;;){}
}
```

Each line is a building block of the firmware's basic setup:

| Instruction | Effect |
|-------------|--------|
| `CSRW(mscratch, mctx)` | `mscratch` gets the address of the save area `mctx[20]`. The trap trampoline later swaps against `mscratch` to gain a free register (see V4/V5). |
| `CSRW(mtvec, &m_trap)` | `mtvec` points to the trap handler `m_trap`. From now on **every** trap/interrupt lands in M mode at our trampoline. |
| `CSRW(mideleg, 0x222)` | **Interrupt delegation**: bits 1 (SSIP), 5 (STIP), 9 (SEIP) – supervisor software, timer and external interrupt – are passed directly to S mode. 0x222 = 0b10_0010_0010. |
| `CSRW(medeleg, …)` | **Exception delegation**: page faults (12/13/15), U-ecall (8), misaligned (0/4/6) go to S mode. |

The source comments the `medeleg` mask very precisely:

```c
/* Page Faults (12/13/15) an S delegieren -> relocate_enable_mmu-Trick des
   Kernels funktioniert (bewusster Page Fault -> stvec -> virtueller Raum).
   Plus U-ecall(8)/misaligned(0,4,6). mdiag faengt nur NICHT-delegierte
   Exceptions (illegal 2, access 1/5/7) = echte Crashes. */
```

💡 This is a deliberate design decision: everything that Linux can handle itself
(page faults, user ecalls) is **not** trapped in M mode, but delivered to the
kernel via `stvec`. Only real catastrophes – illegal instructions,
access faults – are trapped by the firmware (`mdiag`), to make them visible instead of
quietly swallowing them. This delegation framework is exactly what V5 assumes in the
running trap path.

Notable: compared to the related `test_sbi_linux.c`, `main()` here does
**not yet** set `mstatus.MPP` and `mepc` – that happens only after loading, in
`load_and_boot()`. Because the entry point is only fixed once the kernel is in the
SDRAM.

## V8.5 `load_and_boot()` – first load, then hand over

```c
void load_and_boot(void){
    unsigned ksz, dsz;
    muart_puts("\r\nNSBI (eigene SBI) bereit.\r\n");
    muart_puts("SENDKERNEL\r\n");            /* Host wartet auf diese Zeile */

    ksz = read_u32();                        /* Kernel-Groesse */
    dsz = read_u32();                        /* DTB-Groesse */
    recv((unsigned char*)KERNEL_LOAD, ksz);
    recv((unsigned char*)DTB_LOAD,    dsz);

    muart_puts("\r\nGeladen. Starte Linux (S-Mode)...\r\n");
    ...
}
```

The flow of the **SENDKERNEL protocol** (cf. Chapter 17):

1. The firmware reports `NSBI (eigene SBI) bereit.` and then the line
   **`SENDKERNEL`** – the start signal for the host script on the PC.
2. It reads two 32-bit length words (little-endian) – kernel and DTB size:
   ```c
   static unsigned read_u32(void){
       unsigned b0=muart_getc(), b1=muart_getc(), b2=muart_getc(), b3=muart_getc();
       return b0 | (b1<<8) | (b2<<16) | (b3<<24);
   }
   ```
3. It receives `ksz` bytes **directly into the SDRAM** at `KERNEL_LOAD` and `dsz` bytes at
   `DTB_LOAD`. The target addresses are fixed constants:
   ```c
   #define KERNEL_LOAD 0x80000000u   /* 4-MB-ausgerichtet (setup_vm verlangt PMD-Align) */
   #define DTB_LOAD    0x807F0000u
   ```
   The kernel lands at the **RAM start 0x8000_0000**, the DTB at **0x807F_0000** right
   at the top of the 8 MiB SDRAM. Because the SBI sits in BRAM, the entire SDRAM is free.

### ⚠️ The real trap: send nothing in `recv()`

The receive loop is deliberately kept minimal – and the source explains
mercilessly why:

```c
/* n Bytes ueber UART an dst empfangen (direkt ins SDRAM).
   WICHTIG: hier NICHTS senden – der Custom-UART hat kein FIFO, ein TX-putc wuerde
   waehrend seiner ~87 us ankommende RX-Bytes verschlucken. Fortschritt zeigt der
   Host. Reine, moeglichst enge Empfangsschleife. */
static void recv(unsigned char *dst, unsigned n){
    unsigned i;
    for(i=0;i<n;i++) dst[i]=(unsigned char)muart_getc();
}
```

If the firmware were to **send** even a single progress dot during reception,
`muart_putc` would block for the duration of one TX character (≈ 87 µs at
115200 baud) – and in this time incoming RX bytes would be lost. Result:
a corrupt kernel image. That is why the firmware sends **absolutely nothing** in `recv()`;
the progress bar is shown solely by the host script. This is the same
trap that Chapter 17 describes as "Trap 1 – no FIFO", here in the concrete code.

## V8.6 The handoff: `mret` to S mode

Now the decisive moment – the switch from "our" M-mode code into the
"foreign" S-mode kernel. From `load_and_boot()`:

```c
/* nach S-Mode: MPP=S, mepc=Kernel, a0=hartid, a1=DTB */
{ unsigned ms=CSRR(mstatus); ms=(ms&~0x1800u)|0x0800u; CSRW(mstatus,ms); }
CSRW(mepc, KERNEL_LOAD);
{ register unsigned a0r __asm__("a0")=0u;            /* hartid */
  register unsigned a1r __asm__("a1")=DTB_LOAD;      /* dtb phys */
  __asm__ volatile("mret"::"r"(a0r),"r"(a1r)); }
for(;;){}
```

Step by step:

- **`ms=(ms&~0x1800u)|0x0800u`** – the two bits `mstatus.MPP` (bits 12:11, mask
  0x1800) are cleared and set to `0b01` = **S mode** (0x0800). `MPP` tells
  the hardware which mode `mret` returns to.
- **`CSRW(mepc, KERNEL_LOAD)`** – `mepc` = 0x8000_0000, the kernel entry point.
  `mret` loads the PC from `mepc`.
- **`a0 = 0`, `a1 = 0x807F_0000`** – the **Linux boot convention**: `a0` carries the
  **hart ID** (processor number, 0 for us), `a1` the **physical address of the
  DTB**. These two registers are explicitly set and must not be
  changed by `mret` – hence the `register __asm__("a0")` bindings and the
  input constraints `::"r"(a0r),"r"(a1r)`.
- **`mret`** – the hardware sets `priv` to S, loads `pc` from `mepc` and restores
  `mstatus.SIE` from `MPIE`. The core executes the first kernel instruction from
  0x8000_0000.

That `mret` does exactly this in hardware can be read in the core
(`rv32ima_mmu_core.v`, MRET path):

```verilog
csr_mstatus<=ms_n; pc<=csr_mepc; state<=S_FETCH;
```

From this clock on, the processor runs in S mode and fetches its next instruction from
the kernel. Our code now only runs "in the background": every `ecall` of the kernel lands
via `mtvec`/`m_trap` back with us – that is the mechanism V4 follows in detail.

## V8.7 The whole boot in one sequence diagram

```mermaid
sequenceDiagram
    participant HW as Hardware (core + SoC)
    participant S as start_main.S
    participant M as main() / loader (M mode)
    participant PC as Host (PC)
    participant K as Kernel (S mode)
    HW->>HW: resetn=0 -> pc=0, state=S_FETCH
    HW->>S: fetch bram[0] = _start
    S->>S: sp=_stack_top, zero .bss
    S->>M: call main
    M->>M: set mscratch, mtvec, mideleg, medeleg
    M->>PC: "NSBI ready" / "SENDKERNEL"
    PC-->>M: sizes + kernel + DTB
    M->>M: recv() -> SDRAM @0x80000000 / @0x807F0000
    M->>M: MPP=S, mepc=0x80000000, a0=0, a1=DTB
    M->>HW: mret
    HW->>K: priv->S, pc=0x80000000
    K-->>M: (later) ecall -> mtvec -> m_trap
```

## V8.8 The boot chain and the privilege/address transition

The boot is at the same time a journey through the **privilege levels** and through the
**address space**. The following overview holds both side by side:

```
   Stufe      wo läuft Code        aktiver Speicher          Übergang
   ─────────  ──────────────────   ───────────────────────   ──────────────
   [Reset]    Hardware             pc = 0x0000_0000          (resetn)
      │
   M-Mode     _start, main()       BRAM 0x0 … 0x1_FFFF       call / normal
      │       Loader               (+ SDRAM als Datenziel)
      │                                                       ── mret ──►
   S-Mode     Linux-Kernel         SDRAM ab 0x8000_0000       (später MMU/Sv32 an)
      │       (Runtime)            DTB @ 0x807F_0000
      │                                                       ── sret ──►
   U-Mode     Init / Userspace     virtuell (Sv32)           (noch offen)
```

As a state diagram of the privilege switches:

```mermaid
stateDiagram-v2
    [*] --> M_Mode: reset (pc=0)
    M_Mode --> S_Mode: mret (MPP=S, mepc=kernel)
    S_Mode --> M_Mode: ecall / trap (mtvec) -> V4/V5
    M_Mode --> S_Mode: mret (back into the kernel)
    S_Mode --> U_Mode: sret (userspace, still open)
    U_Mode --> S_Mode: ecall / trap (stvec)
```

The path is thus: **reset → firmware (M) → kernel/runtime (S) → (U)**. Each
downward step in privilege happens via `mret` or `sret`; each trap back up
runs via `mtvec`/`stvec`. The firmware stays present in M mode the whole time
– after the handoff it is not "gone", but waits as the SBI for the
`ecall`s of the kernel (that is the path V4 and V5 illuminate in detail).

## V8.9 Reality on the board: what runs, what still stays silent

Honestly and without sugar-coating – this is how the code behaves on the real board:

- ✅ **Reset and startup code run.** The firmware starts from the BRAM, the stack
  stands, `.bss` is zeroed.
- ✅ **The M-mode setup runs.** `mscratch`, `mtvec`, `mideleg`, `medeleg`
  are set; the SBI runtime is ready.
- ✅ **The loader works.** The firmware reports `NSBI (eigene SBI) bereit.`
  and `SENDKERNEL`, receives the kernel image and DTB error-free into the SDRAM (thanks to the
  "send nothing in recv()" rule) and reports `Geladen. Starte Linux (S-Mode)...`.
- ✅ **The handoff runs.** The `mret` to S mode with `a0`=hartid and `a1`=DTB is
  executed – the processor jumps to 0x8000_0000.
- ⚠️ **After that the kernel (still) stays silent.** Firmware and handoff carry through to the
  kernel entry, but no Linux boot log appears. That is the currently
  **open debug point**.

Infrastructure for diagnosis is already built in. `sbi_c` reports the very first
`ecall` of the kernel:

```c
static int first = 1;
if (first) { first = 0;
    muart_puts("\r\n[SBI: erster ecall eid="); muart_puthex(eid); muart_puts("]\r\n"); }
```

And `mdiag` makes every **non**-delegated M-mode exception visible, instead of
quietly skipping it:

```c
void mdiag(void){
    unsigned c,e,t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));
    __asm__ volatile("csrr %0,mepc":"=r"(e));
    __asm__ volatile("csrr %0,mtval":"=r"(t));
    muart_puts("\r\n[M-TRAP] mcause="); muart_puthex(c);
    ...
    for(;;) __asm__ volatile("wfi");
}
```

If the kernel stays silent without `[SBI: erster ecall …]` or `[M-TRAP …]`
appearing, then the kernel does not even get to its first `ecall` – so it
hangs in its own early boot phase (decompression,
`relocate_enable_mmu`, console init) before it even needs the SBI. If, by contrast,
`[M-TRAP …]` appears, `mcause`/`mepc`/`mtval` reveal the crash location. This
caveat is deliberately documented; the next step is to observe on the real board
which of the two messages (if any) comes.

## V8.10 Summary

- The **reset** sets `pc=0` (`rv32ima_mmu_core.v`); address 0 is the
  **boot BRAM** preloaded with `firmware.hex` (`is_ram`, `BRAM_WORDS=32768` = 128 KiB).
  The first instruction read *is* our code.
- The **startup code** `start_main.S` sets the stack pointer, zeroes `.bss` and calls
  `main()` – minimal, CSR-free, the core is in M mode after reset anyway.
- **`main()`** sets up the SBI: `mscratch`, `mtvec=m_trap`, `mideleg=0x222`,
  `medeleg` (page faults + U-ecall + misaligned to S). That is the delegation framework
  that V5 assumes.
- **`load_and_boot()`** reports `SENDKERNEL`, reads sizes and receives the kernel
  (@0x8000_0000) and DTB (@0x807F_0000) into the SDRAM – in `recv()` **nothing
  is sent**, because the UART has no FIFO.
- The **handoff** is an `mret` to S mode: `MPP=S` (0x0800 in `mstatus`),
  `mepc=0x8000_0000`, `a0`=hartid, `a1`=DTB – the Linux boot convention.
- The chain **reset → M → S → (U)** carries on the board **up to the handoff**; after that
  the kernel currently stays silent – an honestly named, with `[SBI …]`/`[M-TRAP …]`
  instrumented open debug point.

---

*See also the boot chain as an overview in [Chapter 17](17-boot-chain.md), the
SoC structure and the address map in [Chapter 14](14-soc-top.md) (and deep dive V7),
the running SBI call in [V4](V4-sbi-aufruf-detail.md) as well as the trap/IRQ path
in [V5](V5-trap-irq-detail.md). Back to the [table of contents](00-index.md).*
