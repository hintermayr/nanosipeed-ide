# CP3 — Debugging Close to the Hardware: Finding the Cause without a Debugger

This is the **third** part of the C guide. [CP1](CP1-c-hardwarenah-grundlagen.md) was
the language, [CP2](CP2-c-compilieren-toolchain.md) the building — now comes the question
that costs the most time: **It doesn't run. Why?**

Debugging close to the hardware is different from on a PC. There is no debugger that
conveniently halts (`gdb` is usually not available on the custom SoC — see CP3.8), no
error message with a line number, often only **a single UART line** as a window to the
inside. Even so, even subtle errors can be located precisely — with the
right techniques. All examples here are **real**: the trap diagnosis and the
PC sampler come from `boot_sd.c`, with which the project's kernel hang was
narrowed down to within a few milliseconds.

## CP3.1 The Golden Rule: Simulation First

The most important debugging principle of the whole project: **you catch errors in the
simulation, not on the board.** [Chapter 4.2](04-toolchain.md) says it clearly — practically
the entire project was developed in simulation and only then brought onto the board.

The reason is the difference in **visibility** and **speed**:

| | **Simulation** (`iverilog`/`vvp`) | **Board** (Tang Nano 20K) |
|---|---|---|
| visibility | **every signal, every clock**, with `$display` | only the UART line |
| new attempt | seconds | build + flash = minute(s) |
| halt state | any time | no |
| reproducible | exactly | dependent on timing/SD/… |

That is why the order is always: **first green in the testbench, then onto the board.**
The testbench loads your `firmware.hex` via `$readmemh`, prints the UART bytes, and
stops at the sentinel `$` (0x24):

```bash
"$TC/iverilog" -g2012 -o tb.vvp tb_sd.v rv32ima_mmu_core.v clint.v ...
"$TC/vvp" tb.vvp
```

(The complete testbench mechanism with `$readmemh`/`$write`/`$finish` is in
[S12.7](S12-bare-metal-workflow.md); the "PASS n/n" principle in
[Chapter 4.3](04-toolchain.md).) If `PASS 6/6` appears in the simulation, the
way onto the board is worth it — not before.

## CP3.2 printf Debugging over the UART

Bare-metal there is **no `printf`** (no libc, CP1.11). The tool with which you
nevertheless look "into" the running program, you build yourself: a few lines that place a
byte into the UART transmit register. This `pc`/`ps`/`ph` kit sits in **every**
project firmware:

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* Bit0 = tx_busy */

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }  /* put char */
static void ps(const char*s){ while(*s) pc(*s++); }                        /* put string */
static void ph(unsigned v){ int i; ps("0x");                               /* put hex */
    for(i=28;i>=0;i-=4){ unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10); } }
```

With this you "print" intermediate values — the bare-metal form of `printf`:

```c
ps("Starte\r\n");
unsigned x = sektor[0];
ps("sektor0="); ph(x); pc('\n');     /* Wert sichtbar machen        */
if (x != erwartet) ps("!! MISMATCH\n");
```

🔧 **The scatter-point technique.** If the firmware doesn't get to where you think, you
scatter in **markers** — each section outputs a character on entry:

```c
void main(void){
    pc('A');  init_uart();
    pc('B');  sd_init();       /* bleibt es nach 'A' stumm? -> sd_init hängt */
    pc('C');  lese_sektor(0);
    pc('D');  ps("fertig\n");
}
```

If you see `AB` but never `C`, it is hanging **inside** `sd_init`. That narrows the error
down to one function without a debugger — the most direct method on the board.

💡 **Watch out for UART saturation.** Each byte over 115200 baud takes ~87 µs. If you print
in a fast loop on *every* pass, the busy wait (CP1.3) blocks the
CPU and distorts the timing. `boot_sd.c` solves this elegantly: the PC sampler prints only
**one dot** (`.`) per tick and the full line only every 1024 samples (CP3.6).

## CP3.3 Reading the Disassembly: What Did the Compiler Really Build?

Often the error lies between your C and the generated machine code — the compiler has
"optimized away" something you needed (missing `volatile`!), or inserted a
helper-routine call (libgcc trap, [CP2.7](CP2-c-compilieren-toolchain.md)).
The look at it is **`objdump -d`**:

```bash
"$TC/riscv-none-elf-objdump" -d app.elf      # Disassembly aller Funktionen
"$TC/riscv-none-elf-objdump" -d app.elf | less  # oder seitenweise
```

This is what it looks like for the send routine (abridged). On the left the address, then the raw
32-bit word, then the RISC-V instruction:

```text
00000100 <pc>:
 100: 0200c7b7   lui   a5,0x200             # Adresse 0x0200000C aufbauen ...
 104: 00c7a783   lw    a5,12(a5)            # UART_STAT LESEN (dank volatile!)
 108: 0017f793   andi  a5,a5,1              # & 1u  (tx_busy prüfen)
 10c: fe079ce3   bnez  a5,104 <pc+0x4>      # busy? -> zurück zum LESEN, nicht nur prüfen
 110: ...        sw    ...                  # UART_TX = c
```

**What you check here:**

- **Is `volatile` effective?** The decisive thing is that the `lw` (loading the register) is *in
  the loop* (address `104`, the `bnez` jumps back there). Without
  `volatile`, the `lw` would be **before** the loop and `bnez` would forever check the same
  loaded value → infinite loop. The disassembly is the **proof** of whether `volatile`
  took effect.
- **Does a `call __udivsi3` show up?** Then you forgot the M extension (CP2.7).
- **Where is `_start`?** `objdump` shows the addresses — `_start` must be at `0x0`
  (otherwise the linker script is wrong, CP2.6).

🔧 **C next to assembly.** With `-S` (source mixing) it becomes even more readable — for that build with
debug info:

```bash
"$TC/riscv-none-elf-gcc" -g … app.c -o app.elf
"$TC/riscv-none-elf-objdump" -dS app.elf    # C-Zeilen ÜBER den zugehörigen Befehlen
```

## CP3.4 The Error Catalog: the Typical Bare-Metal Bugs

Five errors make up the bulk of the lost hours. They were all derived in CP1/CP2
— here bundled as a diagnosis table:

| Symptom | probable cause | check / fix |
|---------|-------------------------|------------------|
| firmware "works with -O0, hangs with -O1" | **`volatile` forgotten** on the MMIO register (CP1.3) | `objdump -d`: is the `lw` in the wait loop? |
| error only on the **board**, never in the sim; "sometimes" | **`.bss` not zeroed** (CP1.10) — in the sim BRAM is often 0 | is the startup code `start_main.S` actually linked? `_sbss`/`_ebss` in the map? |
| first function call crashes immediately | **wrong linker script** → `_stack_top` into nowhere (CP2.6) | map file: is `_stack_top` in real RAM? `LENGTH` correct? |
| only zeros/garbage read, skewed values | **wrong MMIO address** or **alignment fault** (CP1.8) | address against [B – Memory Map](B-speicherkarte.md); access divisible by 4? |
| `undefined reference to __udivsi3` at link time | **M extension missing** in the `-march` (CP2.7) | set `-march=rv32ima_zicsr` |
| CPU jumps into the trap handler / stays silent | exception (page/access fault, illegal instruction) | **print `mcause`/`mepc`** (CP3.5) |

The first five can be found **statically** (disassembly, map, `-march`). The last —
a runtime exception — needs the next technique.

## CP3.5 Trap and Fault Diagnosis: Printing `mcause`/`mepc`/`mtval`

When the CPU runs into an error (illegal instruction, access to an invalid
address, page fault under the MMU), it triggers an **exception** and jumps to the
**trap vector** (`mtvec`). Normally the firmware then simply hangs silently.
The trick: you set up your own trap handler that reads out the **three diagnostic CSRs**
and prints them over the UART:

| CSR      | content after an exception                              |
|----------|----------------------------------------------------------|
| `mcause` | **why**: code of the cause (e.g. 12 = Instruction Page-Fault, 2 = illegal instruction) |
| `mepc`   | **where**: the address of the instruction that triggered the exception |
| `mtval`  | **with what**: the affected address / the affected instruction value |

This is exactly what the diagnosis in `boot_sd.c` does (abridged to the core):

```c
volatile int fault_n = 0;

void mdiag(void){
    unsigned c, e, t;
    __asm__ volatile("csrr %0,mcause":"=r"(c));   /* WARUM */
    __asm__ volatile("csrr %0,mepc"  :"=r"(e));   /* WO    */
    __asm__ volatile("csrr %0,mtval" :"=r"(t));   /* WOMIT */
    fault_n++;
    unsigned s; __asm__ volatile("csrr %0,satp":"=r"(s));
    ps("\r\n[M-TRAP #"); pd(fault_n);
    ps("] mcause="); ph(c);
    ps(" mepc=");     ph(e);
    ps(" mtval=");    ph(t);
    ps(" satp=");     ph(s);
    /* ... bei Page-Fault zusätzlich die Seitentabelle ausgeben ... */
}
```

On the console there then appears, e.g.:

```text
[M-TRAP #1] mcause=0x0000000C mepc=0x80000098 mtval=0x80000098 satp=0x80080000
```

This is **precise diagnosis without a debugger**: `mcause=0xC` (=12) is an
instruction page fault, `mepc=0x80000098` tells the exact instruction, `mtval` the address
that could not be translated. This is how the relocation fault of the
kernel head was located in the project to **within one instruction**. The list of all `mcause` codes
is in [Chapter 10 – Privileges, CSR, Traps](10-privilegien-csr-traps.md).

> **Setting up the trap handler.** You point `mtvec` at your own routine and let
> all exceptions be caught in M mode. In `board_boot.c` the basic pattern looks like this
> (there for the timer IRQ, CP3.6):
> ```c
> #define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
> CSRW(mtvec, (unsigned)&mein_handler);
> ```

## CP3.6 The PC-Sampler Trick: Where Is the Kernel Running Right Now?

The project's most powerful technique solves a problem that otherwise seems unsolvable: **a
large program (e.g. the Linux kernel) "hangs" somewhere — but where?** There is no
breakpoint, the code runs in another privilege mode, and simply scattering in `printf`
is not possible (you don't have the source, or every print distorts the
timing).

The idea: a **machine timer interrupt** fires periodically and interrupts the
running program. In the interrupt routine you read **`mepc`** — that is the address
at which the interrupted program *just* was. If you print this address, you get a
**sampling profile** of the program counter without touching the code itself. That is exactly
the PC sampler from `boot_sd.c`:

```c
volatile unsigned sample_n = 0;

/* PC-Sampler: bei jedem M-Timer-Tick den unterbrochenen mepc drucken + neu armen. */
void m_timer(void){
    unsigned e, s;
    __asm__ volatile("csrr %0,mepc":"=r"(e));   /* WO lief das Programm beim Tick? */
    __asm__ volatile("csrr %0,satp":"=r"(s));
    sample_n++;
    if ((sample_n & 0x3FFu) == 0u) {            /* nur alle 1024 Ticks die volle Zeile */
        ps("\r\n["); ph(sample_n); pc(':'); ph(e); pc(s?'p':'b'); ps("]");
    } else {
        pc('.');                                /* sonst nur ein Heartbeat-Punkt       */
    }
    MTIMECMP_L = MTIME_L + INC;                 /* Timer neu scharfschalten            */
}
```

The **analysis** of the printed `mepc` values is the actual trick (as written in the
comment of the real file):

- **advancing PCs** → the program is **working** (it is making progress).
- **always the same address** → an **infinite loop** — and that is *exactly* the
  hang location.
- **no samples at all** (only silence) → the program doesn't even get to the
  fetch step → a real "wedge" (the CPU itself is stuck).

In addition, the **heartbeat** (the `.` stream) tells: if it keeps running over the whole
recording, the timer is firing, so the CPU is running. If it stops, it is a real standstill.
This is how the project's kernel hang was narrowed down to **~3 ms after the relocation** — and
in doing so it immediately exposed that an earlier "stop" was only **UART saturation** (too much
printed, CP3.2), not a real hang.

```mermaid
flowchart TB
    T["M-Timer feuert periodisch"]
    H["ISR liest mepc — Adresse des unterbrochenen Codes"]
    P["mepc drucken bzw. Heartbeat-Punkt"]
    A["mepc-Folge auswerten"]
    T --> H
    H --> P
    P --> A
    A --> R1["fortschreitend — Programm arbeitet"]
    A --> R2["immer gleich — HIER ist der Hang"]
    A --> R3["keine Samples — echter Wedge"]
```

## CP3.7 Comparison against a Reference: Differential Debugging

Some errors you only see when you compare the result with a **known-correct** one.
Two strategies, both lived in the project ([Chapter 4.3](04-toolchain.md)):

- **Differentially against a reference core.** Our core **and** a proven
  reference processor (PicoRV32) run the same program; their UART outputs must be
  **byte for byte** equal. If something diverges from byte N on, the instruction that produces byte N
  is the error source. This is how the M and A extension building blocks (M1, M2) were
  verified.
- **Self-checking against the known model.** The test program knows the expected
  values itself and counts hits:

```c
static int pass=0, total=0;
static void chk(const char*n,int ok){
    total++;
    if(ok){ pass++; ps("  [ok] "); } else ps("  [FAIL] ");
    ps(n); pc('\n');
}
/* ... am Ende: */
ps("PASS "); pd(pass); pc('/'); pd(total);   /* "PASS 6/6" = alles grün */
```

If `PASS 6/6` stands at the end, all checks are correct. If `PASS 5/6` with `[FAIL]` stands, you know
**exactly which** case is stuck — that is differential debugging in miniature. Every
building-block chapter in Part II names such numbers.

## CP3.8 And `gdb`? — Briefly Mentioned

On a finished board with JTAG debug support, you could connect `gdb` with a
remote stub and set real breakpoints. **In this project, that usually doesn't
work**, and for a good reason:

- The SoC is **self-built** and has no built-in debug logic (no debug module
  per the RISC-V Debug spec).
- The JTAG line (`ttyUSB0`) serves **openFPGALoader** for flashing, not a
  debugger.
- For the simulation, a waveform viewer (`$dumpvars` → `.vcd` → GTKWave) is anyway
  more powerful than `gdb`, because you see **every hardware signal**, not only
  C variables.

In practice, the combination of **simulation + UART printing + `objdump` +
mcause/mepc + PC sampler** fully replaces the debugger — and is even superior for the hang of an
operating-system kernel, because it works across privilege-mode boundaries. If you
still want a `.vcd` trace from the simulation:

```verilog
initial begin $dumpfile("trace.vcd"); $dumpvars(0, tb); end
```

```bash
"$TC/gtkwave" trace.vcd   # jedes Signal Takt für Takt ansehen
```

## CP3.9 Summary

- **Simulation first** (`iverilog`/`vvp`): every signal visible, seconds per attempt.
  Only when the testbench shows `PASS n/n` is the board worth it.
- **printf debugging self-built**: `pc`/`ps`/`ph` over `UART_TX`/`UART_STAT`.
  Scatter-point markers (`pc('A')`, `pc('B')`…) narrow the hang down to one function. Watch out
  for UART saturation.
- **`objdump -d`** shows the generated machine code — the proof of whether `volatile` took effect
  (`lw` in the loop) and whether a libgcc call (`__udivsi3`) crept in.
- **Error catalog**: `volatile` forgotten (hangs with -O1), `.bss` not zeroed (only on the
  board), wrong linker script (stack into nowhere), wrong MMIO address/alignment,
  M extension missing (`__udivsi3`), exception (print mcause).
- **Trap diagnosis**: own handler prints `mcause` (why), `mepc` (where), `mtval`
  (with what) — this is how the fault was located to within one instruction.
- **PC sampler**: M-timer IRQ periodically reads `mepc`; advancing PCs = working,
  same PC = hang location, no samples = wedge. The heartbeat dot exposes
  UART saturation.
- **Differentially** compare against a reference core (PicoRV32, byte for byte) or
  **self-checking** (`PASS n/n`).
- **`gdb`** usually not available on the custom SoC — the above combination replaces it;
  for hardware signals a `.vcd` trace is more powerful.

The firmware is built and checked. The last step brings it onto the real silicon:
**[CP4 — Transfer to the Target System](CP4-c-uebertragung-zielsystem.md).**

---

*See also: [Chapter 4 – The Toolchain](04-toolchain.md),
[S12 – Bare-Metal Workflow](S12-bare-metal-workflow.md),
[Chapter 10 – Privileges, CSR, Traps](10-privilegien-csr-traps.md),
[C – Error Catalog](C-fehlerkatalog.md).*
