# G11 – Interrupts and Exceptions: the Concept

In [G5](G5-pipelining-timing.md) and [Chapter 5](05-prozessor-grundlagen.md) we saw
that a CPU tirelessly works through the **fetch – decode – execute** loop. This loop
is blind to the outside: it fetches instruction after instruction and knows only
what is in the program. Yet the world around the processor is full of events that
happen *at some point* – a key is pressed, a byte arrives at the serial port, a
millisecond has elapsed, an arithmetic error occurs. The central question of this
chapter is:

> **How does a CPU that doggedly works through its program find out that something
> has happened outside?**

There are exactly two answers – **keep checking** (polling) or **let yourself be
interrupted** (interrupt). This chapter explains both, the difference between an
**exception** (synchronous) and an **interrupt** (asynchronous), what happens
conceptually during an interruption, and why a dedicated hardware block – the
**interrupt controller** – is needed for it.

As always, we stay with the concept and point further down for hardware details:
the real trap path of our core, clock cycle by clock cycle, is shown in
[V5](V5-trap-irq-detail.md); the two interrupt blocks CLINT and PLIC are explained
in [Chapter 12](12-clint-plic.md) (theory) and [K5](K5-code-clint-plic.md) (code).
G11 is the map to all of that.

---

## G11.1 The basic problem: polling versus interrupt

Let's take a concrete example: the CPU is waiting for a byte to arrive over the
serial interface (UART). The hardware has a status bit for this – let's call it
`rx_valid` – which goes to 1 as soon as a byte is ready. How does the CPU get this
byte?

**Way 1 – polling (active waiting).** The CPU asks again and again in a loop: "Is
anything there yet? No. Is anything there yet? No. Is anything there yet? Yes!"
Only then does it read the byte.

```
   warte:
       lw   t0, (status)      // read the status register
       andi t0, t0, RX_VALID  // mask out the 'byte there?' bit
       beqz t0, warte         // nothing yet -> check again
       ... fetch the byte ...
```

**Way 2 – interrupt (passive waiting).** The CPU does something else (or sleeps)
and lets the hardware **nudge** it as soon as the byte is there. Only then does it
briefly jump into a handling routine, fetch the byte and carry on where it was
interrupted.

📐 **Diagram – the two ways compared:**

```mermaid
flowchart TD
    subgraph P["Polling – the CPU asks by itself"]
        P1["Main program"] --> P2{"Byte there?"}
        P2 -- "no" --> P2
        P2 -- "yes" --> P3["Fetch byte"]
        P3 --> P1
    end
    subgraph I["Interrupt – the hardware speaks up"]
        I1["Main program<br/>runs undisturbed"] --> I2["... keeps computing ..."]
        I2 --> I1
        HW["UART: byte there!"] -. "interrupts" .-> ISR["Handler:<br/>fetch byte"]
        ISR -. "returns" .-> I2
    end
```

The difference is fundamental: with **polling**, the **CPU** decides *when* to
check; with an **interrupt**, the **event** decides when the CPU reacts.

## G11.2 Pros and cons – and latency

Both ways have their place. The choice depends on how frequent and how urgent the
event is.

| Criterion | Polling | Interrupt |
|-----------|---------|-----------|
| CPU load for a rare event | high (spins in idle loops) | low (CPU is free) |
| Response time (latency) | good, *if* polled often | good and uniform |
| Program complexity | low (simple loop) | higher (handler, saving context) |
| Several sources at once | tedious (query each one) | clean (controller prioritizes) |
| Power consumption | high (CPU always active) | low (CPU can sleep) |
| Predictability (real time) | very good (deterministic) | good, but with jump overhead |

💡 **Considering latency.** Latency is the time between "event occurs" and "CPU
reacts to it". With polling it depends on *how often* the question is asked: if
the CPU polls only every 10 ms, a byte can sit for up to 10 ms – and in the
meantime perhaps be overwritten by the next byte. If it polls in a tight loop
instead, the latency is tiny, but the CPU does **nothing else** any more – it
burns 100 % of its compute time on waiting. The interrupt resolves this dilemma:
the latency is short *and* the CPU stays free, because the hardware takes over the
"checking".

⚠️ **Polling is not bad per se.** For very frequent, very fast events (e.g. a
tightly clocked data stream), polling can even be *faster* than an interrupt –
because every interrupt itself costs time: save state, jump, return (G11.4). This
fixed cost is called **interrupt overhead**. The rule of thumb: *rare and urgent →
interrupt; constant and fast → polling.*

🔧 **In our project** we use **both**. The SBI console fetches UART bytes mostly by
polling (simple and entirely sufficient for a text console), while the **timer**
must run as an interrupt – only that way can the operating system wrest the CPU
back from a user program (G11.7). The PLIC path for UART RX as a *real* external
interrupt exists in hardware and is verified, but is hardly needed in normal
operation ([Chapter 12](12-clint-plic.md)).

## G11.3 Exception (synchronous) versus interrupt (asynchronous)

Both – exception and interrupt – lead to the same mechanism: the CPU leaves its
program and jumps into a handling routine. RISC-V groups both under the umbrella
term **trap**. The difference lies in the **trigger**:

- **Exception – synchronous.** It is caused by the **instruction currently being
  executed itself**. The same instruction, at the same place, triggers it
  reproducibly again and again. It is part of the program flow – just an
  unexpected part.
- **Interrupt – asynchronous.** It comes from **outside** and has nothing to do
  with the instruction currently running. It can arrive (almost) at any time;
  exactly when is random from the program's point of view.

The word pair **synchronous / asynchronous** means exactly that: synchronous =
"in step with the program", triggered by the instruction; asynchronous =
"independent of the program", triggered by the world.

| | Exception | Interrupt |
|---|---|---|
| Trigger | the running instruction | an external event |
| Timing | deterministic, reproducible | random, any time |
| Relation to the instruction | *this* instruction is to blame | no instruction is to blame |
| Examples | division by 0, illegal instruction, page fault, `ecall` | timer expired, UART byte, key pressed |
| Repeatable? | yes – same instruction, same trap | no – depends on timing |

📐 **Examples, side by side:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 240" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="20" y="16" width="300" height="26" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="34" text-anchor="middle" fill="#10233f">SYNCHRONOUS &#183; exception</text>

  <rect x="40" y="62" width="200" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="50" y="80" fill="#10233f" font-family="DejaVu Sans Mono, monospace">div t0, t1, zero</text>
  <line x1="240" y1="75" x2="250" y2="75" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="248,69 262,75 248,81" fill="#b23b3b"/>
  <text x="266" y="79" fill="#b23b3b" font-size="11">trap right here</text>
  <text x="50" y="106" fill="#3a5a8c" font-size="11">division by 0</text>

  <rect x="40" y="124" width="200" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="50" y="142" fill="#10233f" font-family="DejaVu Sans Mono, monospace">.word 0xFFFFFFFF</text>
  <line x1="240" y1="137" x2="250" y2="137" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="248,131 262,137 248,143" fill="#b23b3b"/>
  <text x="266" y="141" fill="#b23b3b" font-size="11">trap right here</text>
  <text x="50" y="168" fill="#3a5a8c" font-size="11">illegal instruction</text>

  <text x="40" y="202" fill="#10233f" font-size="11">The same instruction triggers the trap reproducibly.</text>

  <line x1="335" y1="16" x2="335" y2="214" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="4 3"/>

  <rect x="350" y="16" width="300" height="26" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="34" text-anchor="middle" fill="#10233f">ASYNCHRONOUS &#183; interrupt</text>

  <rect x="370" y="62" width="150" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="380" y="80" fill="#10233f" font-family="DejaVu Sans Mono, monospace">addi t0, t0, 1</text>
  <rect x="370" y="98" width="150" height="26" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="380" y="116" fill="#10233f" font-family="DejaVu Sans Mono, monospace">lw t1, (a0)</text>

  <polygon points="520,93 534,88 534,98" fill="#b23b3b"/>
  <line x1="534" y1="93" x2="630" y2="93" stroke="#b23b3b" stroke-width="1.6"/>
  <text x="536" y="82" fill="#b23b3b" font-size="11">timer fires &#8594; trap</text>
  <text x="536" y="112" fill="#3a5a8c" font-size="11">in between, anywhere</text>

  <text x="370" y="156" fill="#3a5a8c" font-size="11">[UART: byte there] &#8594; trap at the</text>
  <text x="370" y="172" fill="#3a5a8c" font-size="11">next instruction boundary</text>
  <text x="370" y="202" fill="#10233f" font-size="11">No instruction is to blame; it comes from outside.</text>
</svg>

💡 **A special case: the deliberate trap.** Not every exception is an error. The
`ecall` instruction *wants* to trigger a trap – it is the controlled door from the
user program into the kernel, or from the kernel into the firmware. Technically,
`ecall` is a synchronous exception; in terms of meaning, it is a service request.
This is exactly how the Linux kernel asks our SBI for services
([Chapter 16](16-sbi.md)).

⚠️ **Why the distinction matters in hardware.** Our core detects the two at
*different places* in its state machine: exceptions arise in the execute state
(*while* the instruction runs), interrupts are checked only **at instruction
boundaries** (*before* the next instruction is fetched). The top bit of the cause
register `mcause` tells afterwards which kind it was. The exact path and the codes
are shown in [V5.2](V5-trap-irq-detail.md); for here it is enough to remember:
*exception = the instruction, interrupt = the world.*

## G11.4 What happens on a trap – the flow in concept

Whether exception or interrupt – as soon as the CPU takes a trap, the same basic
choreography always plays out. It has to guarantee that the interrupted program can
afterwards **continue seamlessly** as if nothing had happened. That is the heart of
the whole matter: an interrupt must not damage the main program.

Four steps:

1. **Where was I? – Remember the return target.** The CPU stores the address at
   which it was interrupted (in RISC-V: in `mepc` or `sepc`) so that it can pick up
   exactly there later.
2. **Why am I here? – Record the cause.** It notes the reason (in `mcause`): timer?
   illegal instruction? That way the handling routine knows what to do.
3. **Into the handler.** The CPU jumps to a predefined address – the **trap vector
   address** (`mtvec`/`stvec`). There lies the **ISR** (interrupt service routine),
   the handling routine. Further interrupts are initially blocked so that the
   handler can start in peace.
4. **Process and return.** The handler first saves the registers it is going to use
   (the **context**), does its work, restores the context and returns with a special
   instruction (`mret`/`sret`) to the remembered return target. The main program
   carries on as if nothing had happened.

📐 **Diagram – the ISR flow:**

```mermaid
sequenceDiagram
    participant MP as Main program
    participant HW as CPU hardware
    participant ISR as Handler (ISR)
    MP->>MP: executes instruction N
    Note over HW: Event arrives (timer/UART/...)
    HW->>HW: 1. Remember return (mepc <- PC)
    HW->>HW: 2. Save cause (mcause)
    HW->>HW: 3. Block interrupts, raise priv
    HW->>ISR: Jump to mtvec/stvec
    ISR->>ISR: Save context (back up registers)
    ISR->>ISR: Handle event
    ISR->>ISR: Restore context
    ISR->>HW: mret / sret
    HW->>MP: back to instruction N (from mepc)
    MP->>MP: continues seamlessly
```

💡 **The difference between exception and interrupt for the return target.** With
an interrupt, the interrupted instruction has *not yet* been executed – the return
target is exactly that instruction, and it is made up for. With an `ecall`, on the
other hand, the triggering instruction is *done*; if you jumped back right there,
it would immediately trigger the same trap again – an endless loop. That is why the
handler has to advance the return target by one instruction for `ecall`. This fine
but decisive detail – "asynchronous before the instruction, synchronous after the
instruction" – is documented clock cycle by clock cycle in
[V5.6/V5.7](V5-trap-irq-detail.md).

🔧 **Saving context – who does it?** The *hardware* saves only the bare minimum (PC,
cause, status). All working registers that the handler touches must be saved by
*software*. In our tests the GCC attribute `interrupt("machine")` conveniently
takes care of it: at the start, the compiler automatically inserts the saving of
the registers used, and at the end the `mret` ([Chapter 12.7](12-clint-plic.md)).

## G11.5 Why an interrupt controller? Ordering many sources

A single event could still be routed into the CPU over a single line. But a real
system has *many* interrupt sources: timer, UART, network, keyboard, disk … This
creates three problems that a CPU alone cannot solve cleanly:

- **Bundling:** The CPU has only a few interrupt inputs, but there are dozens of
  sources. Somebody has to combine them.
- **Priority:** What if two sources report *at the same time*? A ranking is needed
  – a network packet is more urgent than a slow console print.
- **Masking:** Sometimes you want to **silence** certain sources temporarily
  (*mask* them) without switching them off entirely – for example during a delicate
  operation.

This is exactly what the **interrupt controller** is for: a small hardware block
that sits *between* the sources and the CPU, collects all reports, filters them by
priority and enable, and finally presents *one* processed interrupt to the CPU.

📐 **Diagram – the controller as a funnel:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 200" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="65" y="14" text-anchor="middle" fill="#10233f" font-size="11">Sources</text>
  <text x="325" y="14" text-anchor="middle" fill="#10233f" font-size="11">Interrupt controller</text>
  <text x="580" y="14" text-anchor="middle" fill="#10233f" font-size="11">CPU</text>

  <rect x="20" y="24" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="40" text-anchor="middle" fill="#10233f" font-size="11">Timer</text>
  <rect x="20" y="54" width="90" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="70" text-anchor="middle" fill="#10233f" font-size="11">UART-RX</text>
  <rect x="20" y="84" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="100" text-anchor="middle" fill="#10233f" font-size="11">Network</text>
  <rect x="20" y="114" width="90" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="130" text-anchor="middle" fill="#10233f" font-size="11">SPI</text>
  <rect x="20" y="144" width="90" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="65" y="160" text-anchor="middle" fill="#10233f" font-size="11">Key</text>

  <line x1="110" y1="36" x2="225" y2="96" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="66" x2="225" y2="100" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="96" x2="225" y2="104" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="126" x2="225" y2="108" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="110" y1="156" x2="225" y2="112" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="225" cy="104" r="3" fill="#3a5a8c"/>

  <rect x="230" y="56" width="190" height="96" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="325" y="80" text-anchor="middle" fill="#10233f">Enable</text>
  <text x="325" y="100" text-anchor="middle" fill="#10233f">Priority</text>
  <text x="325" y="120" text-anchor="middle" fill="#10233f">Threshold / mask</text>
  <text x="325" y="142" text-anchor="middle" fill="#3a5a8c" font-size="10">collect &#183; filter &#183; order</text>

  <line x1="420" y1="104" x2="516" y2="104" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="516,99 528,104 516,109" fill="#3a5a8c"/>
  <text x="470" y="96" text-anchor="middle" fill="#3a5a8c" font-size="10">one line</text>

  <rect x="530" y="82" width="100" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="580" y="108" text-anchor="middle" fill="#10233f">Trap</text>
</svg>

In the RISC-V world – and thus in our project – this job is split across **two**
blocks:

| Block | Full name | Responsible for | Sources |
|-------|-----------|-----------------|---------|
| **CLINT** | Core-Local Interruptor | timer + software interrupt | `mtime`/`mtimecmp`, `msip` |
| **PLIC**  | Platform-Level Interrupt Controller | external devices | UART RX, (later) network, SPI … |

The **CLINT** is there for the *core-local* interrupts (timer and the software
interrupt triggered by the CPU itself); the **PLIC** prioritizes and bundles the
*external* device sources and passes the most important one on as a single line.
How both are built internally is shown in [Chapter 12](12-clint-plic.md) and
[K5](K5-code-clint-plic.md) – for here it is enough: the timer comes from the
CLINT, devices come from the PLIC.

## G11.6 The four terms: priority, masking, nesting, latency

The same four concepts always revolve around interrupts. Once you can keep them
cleanly apart, you understand every interrupt system.

**Priority.** If several interrupts are pending at the same time, a ranking must
decide which one goes first. RISC-V defines a fixed order for the core-local
interrupts (roughly: external before software before timer, machine before
supervisor); the PLIC additionally assigns an *adjustable* priority per device
source. That way an important device can overtake an unimportant one.

**Masking (enabling).** Not every interrupt should always get through. With
**enable bits** (`mie`) you arm or silence individual sources; a **global switch**
(`mstatus.MIE`) blocks *all* interrupts at once. You need this e.g. when the code is
just working on shared data (see below).

**Nesting (nested interrupts).** May a *more urgent* interrupt interrupt a handler
that is already running? If so, we speak of **nested** interrupts. This shortens
the response time for important events but makes the handlers more complicated
(each one must be interruptible). On trap entry the hardware first blocks all
interrupts; a handler that *wants* nesting deliberately re-enables them.

> ⚠️ **In our core:** After trap entry, `mstatus.MIE` is 0 – further interrupts are
> **blocked** for the time being. Our handlers are short and do *not* re-enable
> interrupts; they therefore run **non-nested**. For a manageable system that is
> the safe, simple choice. The hardware view of the blocking (`MPIE <- MIE`,
> `MIE <- 0`) is in [V5.5](V5-trap-irq-detail.md).

**Interrupt latency.** The time from the arrival of the event to the first useful
instruction in the handler. It is made up of: *(a)* possibly waiting until the
current instruction is done (our core accepts interrupts only at instruction
boundaries), *(b)* the hardware entry (saving, jumping) and *(c)* the context
saving in the ISR. Anyone who needs low latency keeps handlers short and masks
interrupts rarely.

| Term | Question it answers | Adjusting knob |
|------|---------------------|----------------|
| Priority | Who goes first when there are several? | fixed ranking + PLIC `priority` |
| Masking | Which sources are armed? | `mie` (individual), `mstatus.MIE` (global) |
| Nesting | May a handler be interrupted? | re-enable interrupts in the handler? |
| Latency | How fast does the CPU react? | keep handlers short, mask rarely |

## G11.7 The problem of shared data

Interrupts bring a subtle danger: a handler can burst **into the middle of** an
operation of the main program. If both share a variable, chaos can ensue. The
classic example is a counter that both increment – "increment" is *not* a single
instruction in RISC-V but three (load, +1, store back). If the interrupt fires
exactly between "load" and "store back", the handler works with a stale value and
an increment is lost. Sections like this that have to run "in one piece" are called
**critical sections**.

There are two tools against it:

- **Briefly block interrupts.** For the critical section you set `mstatus.MIE` to 0
  – then no interrupt can butt in. Suitable only for very short sections, because
  during that time the latency of all other interrupts rises.
- **Atomic instructions / spinlocks.** The RISC-V A extension offers instructions
  that do "load–modify–store" **in one indivisible step**, or build a **spinlock**
  that coordinates several participants. This is the scalable way, especially with
  several cores.

💡 This topic has its own chapter: the *why* and the instructions are in
[V6 – Atomic instructions](V6-atomics-detail.md); how a Linux kernel module secures
such concurrency in practice is touched on in [S7](S7-kernel-modul.md). The insight
that suffices here: *interrupts make concurrency real – and concurrency needs
protection.*

## G11.8 Project link: timer and external IRQ in our core

Let's put the concepts together into what our RISC-V actually does. Three interrupt
lines go into the core – we built and verified all three in this book:

| Line | Source | `mip` bit | Purpose in our design |
|------|--------|-----------|-----------------------|
| `irq_timer` | CLINT (`mtime ≥ mtimecmp`) | 7 (MTIP) | heartbeat of the operating system |
| `irq_soft`  | CLINT (`msip`) | 3 (MSIP) | triggered by the CPU itself (e.g. core to core) |
| `irq_ext`   | PLIC (external source) | 11 (MEIP) | devices, in our case UART RX (`src` bit 1) |

🔧 **The timer as heartbeat.** The most important interrupt is the **timer**.
Without it, a user program could occupy the CPU forever – the operating system
would never get it back. The CLINT fires as soon as its free-running counter
`mtime` reaches the comparison value `mtimecmp` set by software. The handler simply
moves `mtimecmp` forward by one interval – and the next tick arrives after exactly
that time. This is the "periodic tick" pattern with which every operating system
switches between processes (**scheduling**). The hardware details: [Chapter
12.2](12-clint-plic.md) and [K5.4](K5-code-clint-plic.md).

💡 **How Linux gets its clock – via the supervisor timer interrupt.** Here it gets
interesting: the Linux kernel runs in **S-mode** and wants to receive its timer tick
*directly*. But the *machine* timer (CLINT) can only be set by **M-mode**. The
solution is the interplay of hardware and our SBI firmware:

1. The kernel asks, via `ecall` (SBI call), for a timer at a particular point in
   time.
2. The M-mode firmware programs the CLINT (`mtimecmp`) and, via **delegation**,
   passes the arriving machine timer interrupt on to S-mode as a **supervisor timer
   interrupt** (`STIP`, `mcause` 0x8000_0005).
3. To the kernel it looks like its own perfectly normal timer – even though our SBI
   does the work underneath. It returns with `sret` itself, without any further
   detour through the firmware.

This is how our plain counter becomes the **scheduler clock of Linux**. The
delegation mechanism and why the timer in particular is delegated are shown in
[Chapter 12.6](12-clint-plic.md), [16 – SBI](16-sbi.md) and – clock cycle by clock
cycle – [V5.8](V5-trap-irq-detail.md).

🔧 **The external path (PLIC → UART).** The only occupied PLIC source in our design
is UART reception: as soon as a byte is present, the PLIC sets `irq_ext` and the CPU
can fetch it by interrupt (instead of polling). The remaining six PLIC sources are
reserved – Ethernet or SPI could be attached there later. This path is built and
**verified** in the self-test `test_m6.c` (3/3: timer, software, external), but is
rarely used in normal SBI console operation ([Chapter 12.7](12-clint-plic.md)).

## G11.9 Summary

- A CPU learns about external events in two ways: **polling** (the CPU asks by
  itself) or **interrupt** (the hardware nudges the CPU). Rule of thumb: *rare and
  urgent → interrupt; constant and fast → polling.*
- Polling costs CPU time and power; the interrupt keeps the CPU free but costs a
  fixed **overhead** per event. In both cases **latency** determines the quality of
  the response.
- **Exception (synchronous)** comes from the running instruction (division by 0,
  illegal instruction, `ecall`); **interrupt (asynchronous)** comes from outside
  (timer, UART). RISC-V groups both as a **trap**; the top `mcause` bit tells them
  apart.
- On a trap the same choreography always runs: **remember the return → save the
  cause → jump into the handler (ISR) → process → return** – in such a way that the
  main program carries on seamlessly. The real path is in [V5](V5-trap-irq-detail.md).
- The **interrupt controller** bundles many sources, **prioritizes** and **masks**
  them. In RISC-V: **CLINT** (timer + software) and **PLIC** (external devices) –
  see [Chapter 12](12-clint-plic.md) / [K5](K5-code-clint-plic.md).
- The four key terms: **priority** (who first), **masking** (who is armed),
  **nesting** (handler interruptible?), **latency** (how fast). Our handlers
  deliberately run **non-nested**.
- Interrupts create **concurrency** and thereby the problem of **shared data** –
  solved by brief blocking or **atomic instructions/spinlocks** ([V6](V6-atomics-detail.md)).
- In our core: `irq_timer` (CLINT, bit 7), `irq_soft` (CLINT, bit 3), `irq_ext`
  (PLIC/UART, bit 11), all verified. **Linux** is clocked via the delegated
  **supervisor timer interrupt** that our SBI provides ([16](16-sbi.md)).

---

*The principle of privileges, CSRs and traps is deepened in [Chapter 10](10-privilegien-csr-traps.md);
the trap path clock cycle by clock cycle is shown in [V5](V5-trap-irq-detail.md); the two
interrupt blocks are explained in [Chapter 12](12-clint-plic.md) (theory) and
[K5](K5-code-clint-plic.md) (code).*
