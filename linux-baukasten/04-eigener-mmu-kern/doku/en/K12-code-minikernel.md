# K12 – The Cooperative Mini-Kernel in Code (Multitasking)

This code walkthrough covers the **simplest of the four operating-system variants**
in the construction kit: a tiny but complete **cooperative multitasking kernel**
(`../01-minikernel/`). It runs without an MMU, without atomics and without any need for a timer, directly on
the real PicoRV32 (RV32I) – and still shows everything that multitasking involves:
multiple stacks, a context switch in assembly and a scheduler in C.

Everything described here is also in the source code exactly like this. Three files make up the kernel:

| File | Role |
|-------|-------|
| `start.S` | reset entry point: set the stack pointer, zero `.bss`, call `kmain()` |
| `ctx.S` | the actual context switch `ctx_switch` (saves `ra` + `s0..s11`) |
| `kernel.c` | task table, round-robin scheduler, `yield()`, `k_sleep_ms()`, demo tasks |

## K12.1 Cooperative vs. Preemptive

Two paths lead to multitasking. With **preemptive** scheduling (which is how Linux does it,
[Chapter 15](15-scheduler.md)), a **timer interrupt** forcibly interrupts every task;
the kernel saves the full state in the IRQ handler and switches on – the task notices
nothing and does not have to do anything for it.

With **cooperative** scheduling there is **no coercion**. A task runs until it
**voluntarily gives up the CPU** – here by calling `yield()` (directly or via
`k_sleep_ms()`). This has two big advantages for a mini-kernel:

1. **No timer IRQ needed.** The generic SoC is built with `ENABLE_IRQ(0)`
   (see `tb_soc.v`, section K12.10) – the CPU does not need to support interrupts.
2. **The context is tiny.** Because the switch always happens at a *function call* boundary
   (`ctx_switch`), only the **callee-saved** registers need to be saved,
   not all 31. More on that in a moment.

The price is stated honestly in the `README.md`: a task that **never** calls `yield()`
blocks all the others. Cooperation is mandatory, not optional. The comment in
`kernel.c` names the upgrade path:

```c
/* Extensible to preemptive scheduling via PicoRV32's own timer IRQ
 * (ENABLE_IRQ=1) – see README. */
```

## K12.2 The Task Table

The entire kernel state is five static variables in `kernel.c`:

```c
#define MAXTASKS 4
#define STACKW   256            /* words per task stack (1 KiB) */

typedef void (*taskfn)(void);

static unsigned task_stack[MAXTASKS][STACKW];
static unsigned *task_sp[MAXTASKS];     /* saved stack pointer per task */
static int ntasks = 0;
static int cur = 0;
```

This is the **task table** – and it is deliberately minimal:

- `task_stack[i]` is the **own stack** of task `i` (256 words = 1 KiB). Every task
  has its own so that the call chains do not get in each other's way.
- `task_sp[i]` is the **heart**: the saved stack pointer of the task. As long as task
  `i` is not running, `task_sp[i]` holds exactly the spot on its stack where its
  saved context lies. **That is the entire "process state".** No separate struct,
  no register array – the state *lives on the stack*, and `task_sp[i]` points to it.
- `ntasks` counts the created tasks, `cur` is the index of the **running** task.

There is no task name, no priority, no `BLOCKED/READY` state. Round-robin does not need
any of that. Every created task is always runnable.

## K12.3 Creating a Task: the Forged Start Context

Now comes the first trick, and it is the key to understanding the whole
kernel. The context switch `ctx_switch` (K12.4) can only ever **return into a task** – it
restores a saved state and jumps there.
A brand-new task, however, has never been saved. The solution: we **forge** its start context
so that the first real switch "returns into it".

```c
/* Create a task: put a forged start context on the stack so that the first
 * ctx_switch "returns" to `entry`. Layout as in ctx.S: [ra, s0..s11]. */
static void task_create(taskfn entry) {
    int i = ntasks++;
    unsigned *sp = &task_stack[i][STACKW];   /* stack grows downwards */
    sp -= 13;
    sp[0] = (unsigned)entry;                 /* ra -> task entry point */
    for (int k = 1; k < 13; k++) sp[k] = 0;  /* s0..s11 = 0 */
    task_sp[i] = sp;
}
```

Step by step:

- `sp = &task_stack[i][STACKW]` points to the **top end** of the stack (one word past the
  last element) – because on RISC-V the stack grows **downwards**.
- `sp -= 13` moves the pointer down by exactly 13 words. 13, because `ctx_switch`
  saves exactly 13 registers: `ra` plus `s0..s11` (K12.4).
- `sp[0] = (unsigned)entry` stores the **task function as the return address** `ra`.
  When `ctx_switch` later loads this `ra` and executes `ret`, the CPU lands at the
  start of `task_a` / `task_b` / `task_c`.
- The remaining 12 words (`s0..s11`) are set to 0 – a fresh task does not need
  any preserved registers.

This is what the forged frame looks like in memory, right after `task_create`:

```
   höhere Adressen
   &task_stack[i][STACKW] ─►  ┌───────────────┐  ← oberes Stack-Ende
                              │   (frei, der   │
                              │   echte Stack  │
                              │   des Tasks)   │
                              ├───────────────┤
                   sp+48  ──► │  s11  =  0     │
                   sp+44  ──► │  s10  =  0     │
                     ...      │   ...  =  0    │   12 Wörter s0..s11
                   sp+ 4  ──► │  s0   =  0     │
   task_sp[i]  ──►  sp+ 0  ──► │  ra = &entry  │  ← hierhin "kehrt" ctx_switch zurück
                              └───────────────┘
   niedrigere Adressen        (gefälschter Kontext, 13 Wörter = 52 Byte)
```

`task_sp[i]` therefore points to the lowest word of this block – exactly where
`ctx_switch` will start reading.

## K12.4 The Context Switch `ctx_switch` (ctx.S)

Now the assembly core. `ctx_switch` swaps two tasks: it saves the current
state onto the old stack and restores the saved state from the new stack.
Its signature is an entirely ordinary C function:

```c
extern void ctx_switch(unsigned **old_sp, unsigned *new_sp);
```

- `a0` = `old_sp`: pointer to the `sp` field of the **old** task (the new
  stack pointer is stored there).
- `a1` = `new_sp`: the saved `sp` of the **new** task.

### Which Registers – and Why Only These?

Here the cooperative idea from K12.1 works directly in the code. The comment in `ctx.S`
says it verbatim:

```asm
/* Only the callee-saved registers (ra + s0..s11) are saved, because
 * ctx_switch acts like a normal function call: the caller-save registers
 * (t*, a*) may be assumed destroyed by the compiler anyway.
 * Context layout on the stack (13 words): [ra, s0, s1, ..., s11].
 */
```

Because the switch always happens **in the middle of a function call** (somebody called
`yield()`, which calls `ctx_switch`), the RISC-V calling convention applies: the
**temporary** registers (`t0..t6`) and the **argument registers** (`a0..a7`) may be overwritten by a
called function anyway. If they were still needed, the compiler has long since put them on the stack itself. Only these
remain to be saved:

- `ra` – the return address (so that the task continues where it called `yield`),
- `s0..s11` – the 12 **callee-saved** registers.

That makes 13 words. A preemptive kernel would have to save **all** 31 registers plus the
program counter here (the IRQ strikes at an arbitrary point). Cooperation saves exactly
this effort.

### The First Half: Saving the Old Context

```asm
ctx_switch:
    addi sp, sp, -52
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    ...
    sw   s10,44(sp)
    sw   s11,48(sp)

    sw   sp, 0(a0)      /* *old_sp = current sp (with saved context) */
```

`addi sp, sp, -52` makes room for 52 bytes (13 words); the 13 `sw` instructions write `ra`
and `s0..s11` there – **exactly the layout that `task_create` forged by hand**.
Then the decisive line: `sw sp, 0(a0)` stores the current stack pointer
in `*old_sp`, i.e. in `task_sp[prev]`. From now on the kernel knows where the old task
lies "frozen".

### The Second Half: Loading the New Context

```asm
    mv   sp, a1         /* switch to the stack of the new task */

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    ...
    lw   s11,48(sp)
    addi sp, sp, 52
    ret                 /* jumps into the new task (or its entry point) */
```

`mv sp, a1` is the **actual stack switch** – a single instruction exchanges the
entire identity: we are now working on the stack of the new task. The 13 `lw` instructions
fetch its `ra` and `s0..s11` back, `addi sp, sp, 52` frees the context space, and
`ret` jumps to the loaded `ra`.

For a *running* task, this `ra` is the spot after its last `yield`. For a
**fresh** task it is the task function itself – because `task_create` put it there.
The same `ret` instruction handles both.

```
   ZWEI STACKS, EIN TAUSCH
   ───────────────────────

   Task prev (gibt ab)              Task cur (übernimmt)
   ┌──────────────┐                 ┌──────────────┐
   │   ...Stack   │                 │   ...Stack   │
   ├──────────────┤                 ├──────────────┤
   │ s11 ... s0   │  ← sw (retten)  │ s11 ... s0   │  ← lw (laden)
   │ ra = @yield  │                 │ ra = @yield  │
   └──────────────┘                 └──────────────┘
          ▲                                ▲
          │ sw sp,0(a0)                    │ mv sp,a1
     task_sp[prev]                    task_sp[cur]  ───►  ret springt hierhin
```

## K12.5 The Scheduler: `yield()` and Round-Robin

The scheduler is astonishingly short because `ctx_switch` does all the heavy lifting:

```c
/* Cooperative switch: switch to the next task in round-robin order. */
void yield(void) {
    int prev = cur;
    cur = cur + 1;
    if (cur >= ntasks) cur = 0;              /* round-robin without modulo */
    if (cur == prev) return;                 /* only one task -> nothing to do */
    ctx_switch(&task_sp[prev], task_sp[cur]);
}
```

**Round-robin** means "taking turns": `cur` advances one step and jumps back to 0 at the end of the
table. Note `if (cur >= ntasks) cur = 0` instead of `cur % ntasks` – that is
**not a stylistic choice but a necessity** (see the project trap in K12.9: RV32I has
no hardware division, and `%` would be exactly that). The line `if (cur == prev) return`
handles the case "only a single task", so that `ctx_switch` does not swap a stack with itself.

The rest is the call `ctx_switch(&task_sp[prev], task_sp[cur])`: save the current
task at `task_sp[prev]`, load the task at `task_sp[cur]`. From the point of view of the yielding task,
*`yield()` simply returns at some point* – namely when it is its turn again in the next
round-robin cycle.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> A: sched_start (cur=0)
    A --> B: yield (cur=1)
    B --> C: yield (cur=2)
    C --> A: yield, cur>=ntasks -> cur=0
    note right of C
        3 tasks, ntasks=3
        In turn, always +1,
        on overflow back to 0
    end note
```

## K12.6 Sleeping Cooperatively: `k_sleep_ms()`

Almost all tasks prefer to wait rather than call `yield` constantly. That is what `k_sleep_ms` is for,
and it is the model for "proper" behavior in a cooperative system:

```c
/* Sleep cooperatively: gives up the CPU while waiting. */
void k_sleep_ms(unsigned ms) {
    while (ms--) {
        unsigned t0 = TIMER;
        while ((TIMER - t0) < MS_TICKS) yield();
    }
}
```

`TIMER` is the SoC's 32-bit cycle counter (MMIO `0x02000010`, @27 MHz). `MS_TICKS` is
the number of clock cycles per millisecond. The key is the inner loop: as long as the millisecond
is not over yet, the task calls **`yield()` on every iteration** – so it does not wait
*blockingly* but gives up the CPU again and again. All other tasks therefore get their
turn regularly. Only when `MS_TICKS` cycles have elapsed does the outer loop
count one millisecond down.

Two subtleties from the real code: `(TIMER - t0)` also works correctly across a
**counter overflow**, because unsigned subtraction computes modulo 2³². And `MS_TICKS` can be overridden – in simulation with `-DMS_TICKS=100` (`sim.sh`),
so that millions of cycles do not have to be simulated; on the board `CLK_HZ / 1000` applies:

```c
#ifndef MS_TICKS
#define MS_TICKS  (CLK_HZ / 1000u)
#endif
```

## K12.7 Starting the Scheduler: the First Jump

At startup there is no "previous task" yet. `sched_start` solves this elegantly
by treating the boot context (that of `kmain`) exactly like a task:

```c
static unsigned *boot_sp;                    /* space for the boot context */
static void sched_start(void) {
    cur = 0;
    ctx_switch(&boot_sp, task_sp[0]);
}
```

`ctx_switch(&boot_sp, task_sp[0])` saves the current (boot) state into `boot_sp` –
it is never needed again – and loads the **forged** context of task 0. Its
`ra` is `task_a`, so the final `ret` of `ctx_switch` jumps into real task code for the first time. From here on the kernel is running. `kmain` itself only calls this and
then hangs in an infinite loop that is "never reached":

```c
void kmain(void) {
    uart_puts("\nNanoSipeed Mini-Kernel (kooperativ) auf PicoRV32\n");
    uart_puts("Tasks: A=blink B=lauflicht C=zaehler\n\n");
    task_create(task_a);
    task_create(task_b);
    task_create(task_c);
    sched_start();
    for (;;) { }   /* never reached */
}
```

## K12.8 The Startup Code `start.S`

Right at the beginning, immediately after reset, there is no C but assembly. `start.S` creates
the foundation on which C can run at all:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    /* zero .bss (firmware.hex only loads initialized sections) */
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call kmain
3:  j    3b        /* kmain never returns */
```

Three jobs:

1. **Set the stack pointer:** `la sp, _stack_top`. `_stack_top` is provided by the linker
   (`link.ld`) as `ORIGIN(RAM) + LENGTH(RAM)`, i.e. the top end of RAM. This is the
   **boot stack** on which `kmain` and `sched_start` initially run (until `ctx_switch` switches to
   the task stacks).
2. **Zero `.bss`:** the loop from `_sbss` to `_ebss` writes 0 everywhere. Necessary because
   `firmware.hex` only loads *initialized* sections – uninitialized global variables
   (such as `ntasks`, `cur`, the task stacks) have to be zeroed by hand.
3. **Call `kmain`.** Should it ever return, `j 3b` traps the CPU in a safe
   infinite loop.

The section is deliberately called `.text.init` and is placed first by the linker script,
so that `_start` lies at reset address 0:

```
.text   : { *(.text.init) *(.text*) } > RAM
```

## K12.9 ⚠️ Project Trap: RV32I Cannot Divide

This is the most instructive spot in the whole kernel – a real trap that trips up everyone
who builds for bare RV32I.

The SoC is a **pure RV32I** without the M extension: `tb_soc.v` instantiates
the PicoRV32 with `.ENABLE_MUL(0), .ENABLE_DIV(0)`, and it is built with `-march=rv32i`,
**`-nostdlib -nostartfiles`** (`build.sh`). That means **no hardware multiplication
or division** – and because `-nostdlib` also leaves out the helper library libgcc, even
the software fallback routines (`__divsi3`, `__udivsi3`, `__umodsi3`) are missing. Any `/` or
`%` on runtime values in the C code would make the linker fail with "undefined reference" –
or, worse, run into a trap at runtime.

That is why the kernel avoids division **everywhere**. You can see it directly in two places:

- The scheduler has `if (cur >= ntasks) cur = 0` instead of `cur % ntasks` (K12.5).
- The **decimal output** for task C must not use `v % 10` / `v / 10`. Instead,
  `uart_dec` determines each digit by **repeated subtraction of powers of ten**:

```c
/* Decimal output without division/modulo (RV32I has no HW division):
   determine the digit for each power of ten by repeated subtraction. */
static void uart_dec(unsigned v) {
    static const unsigned pow10[10] = {
        1000000000u, 100000000u, 10000000u, 1000000u, 100000u,
        10000u, 1000u, 100u, 10u, 1u
    };
    int started = 0;
    for (int i = 0; i < 10; i++) {
        unsigned d = 0;
        while (v >= pow10[i]) { v -= pow10[i]; d++; }
        if (d || started || i == 9) { uart_putc('0' + d); started = 1; }
    }
}
```

The idea: for the billions digit you subtract `1000000000` as often as possible – the
number of subtractions **is** the digit. Then the hundred-millions digit, and so on
down to the ones digit. The `started` variable suppresses leading zeros, `i == 9`
forces at least one `0` to be output when `v == 0`. Only comparisons,
subtractions, a table lookup – nothing that RV32I cannot handle.

`k_sleep_ms` is also deliberately written so that it needs **no runtime multiplication**:
instead of computing `ms * MS_TICKS`, it counts down `ms` times one fixed millisecond
each (the comment in the code points this out specifically).

## K12.10 Verified – in Simulation and on Real Hardware

The kernel is not a paper model. It runs on the **same** PicoRV32 core that also carries
the firmware of the generic SoC.

**In simulation**, `sim.sh` builds the kernel with a small time constant and runs it in
`tb_soc.v` on the real `picorv32.v`. The testbench taps the UART TX
(`0x02000008`) and counts the output lines:

```verilog
end else if (mem_addr == 32'h0200_0008) begin
    $write("%c", mem_wdata[7:0]);        // UART-TX
    if (mem_wdata[7:0] == 8'h0A) lines = lines + 1;
end
...
if (lines >= 20) begin
    $display("\n--- %0d Zeilen UART-Ausgabe, Multitasking bestaetigt ---", lines);
    $finish;
end
```

The expected output shows the decisive feature – the **interleaving** of the three
tasks `[A]`, `[B]`, `[C]`, which, because of their different sleep times (200 / 120 / 300 ms),
report in a different rhythm, mixed together:

```
NanoSipeed Mini-Kernel (kooperativ) auf PicoRV32
[A] blink
[B] run
[C] tick 0
[B] run
[A] blink
...
```

If the tasks were not truly independent and the context switch did not work cleanly,
you would only see a single prefix in an endless loop. The interleaved
`[A]`/`[B]`/`[C]` **is** the proof that three stacks, `ctx_switch` and the round-robin
work together.

**On real hardware** (Tang Nano 20K, generic SoC) the same kernel is likewise
verified: `build.sh` produces `firmware.hex`, LEDs 0–3 show blinking and a chaser light,
and the same interleaved `[A]`/`[B]`/`[C]` output appears over UART (115200 baud).

## K12.11 Classification: the Simplest of the Four OS Variants

This mini-kernel is **variant D** of the Linux construction kit and deliberately the
*simplest* entry into the topic of operating systems. It shows the hard core of
multitasking – multiple stacks and a context switch – in the tightest space and entirely without
the big chunks that real Linux demands:

- **No MMU, no memory protection.** All tasks share the same address space; the
  PicoRV32 has no memory management unit. It is exactly *this* gap that the "own MMU core"
  variant ([Chapter 7](07-rv32i-kern.md) ff.) fills, and which is what makes real
  processes possible in the first place.
- **Cooperative instead of preemptive.** Real Linux forcibly interrupts tasks via timer IRQ
  ([Chapter 15](15-scheduler.md)). The upgrade path – PicoRV32 with `ENABLE_IRQ=1` and
  `yield()` from the IRQ handler – is sketched in the `README.md`.
- **13 registers instead of a full trap frame.** The lean context from K12.4 is only possible
  because the switch sits at a function boundary. The SBI trap frame from
  [K2](K2-code-sbi.md), by contrast, has to save the *complete* state at an arbitrary point –
  that is the difference between cooperative and preemptive, laid side by side once in assembly.

Anyone who has understood `ctx_switch`, the task table and the forged start context here
will recognize them in every large kernel – just surrounded by an MMU, interrupts and
scheduler classes. The next step towards real Linux is exactly these extensions;
the sibling variants (`../02-buildkit`, `../03-vexriscv`, `../04-eigener-mmu-kern`)
take it.
