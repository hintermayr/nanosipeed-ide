# G13 – What an Operating System Does: Fundamentals

So far we have built hardware: a CPU, memory, privilege levels
([G13 picks up from Chapter 10](10-privilegien-csr-traps.md)), an MMU. But
all of that is only the *stage*. The play that is performed on it is called the
**operating system** (OS). This chapter clarifies, on the
**general conceptual level**, what an operating system is and does – before
we get very concrete in [Chapter 18](18-linux-anforderungen.md) and list
what *Linux* in particular demands of our self-built system.

💡 **Scope.** G13 is the theory level: the terms found in every textbook
(process, scheduler, syscall, kernel mode). [Chapter 18](18-linux-anforderungen.md)
is the practical checklist for *our* board. We often refer there and to
the mini-kernel ([K12](K12-code-minikernel.md)) here instead of repeating ourselves.

## G13.1 Why Have an Operating System at All?

Imagine a computer **without** an operating system. That is exactly how our first
mini-kernel precursor ran, and how any bare firmware runs: *one* program that
owns the whole machine alone. It then has to do **everything itself** – drive every device
directly, divide up memory by hand, and if it crashes, the
machine stops. For a blinking LED that is enough. For a computer on which *several*
programs are supposed to run simultaneously, which **do not know each other** and **do not
trust each other**, it is not enough.

An operating system is the **management layer** between the bare hardware and
the applications. It solves four problems that every multi-program system has:

| Problem | Without an OS | With an OS |
|---------|---------|--------|
| **Several programs, one CPU** | only one runs | the scheduler hands out the CPU in turn |
| **Several programs, one memory** | they overwrite each other | each gets its own address space (MMU) |
| **Many different devices** | every program knows every device | drivers behind a uniform interface |
| **One error drags everything down** | total crash | protection/isolation, the OS survives |

The classic list of an operating system's **core tasks** is:

1. **Process management & scheduling** – who gets the CPU when? (G13.5)
2. **Memory management** – who may see which memory? (G13.6)
3. **Filesystem** – how is data stored permanently and by name? (G13.7)
4. **Devices & drivers** – how does software talk to hardware? (G13.8)
5. **Protection & isolation** – how do you prevent one from disturbing all? (G13.3)

These five run through the rest of the chapter. The common thread is a
single phrase: **managing means keeping control.** And control presupposes
that the operating system *is allowed more* than the programs it manages. That brings
us to the most important basic mechanism of all.

## G13.2 The Two Worlds: Kernel Mode and User Mode

An operating system can only fulfill its management task if it is **more powerful**
than the programs it supervises. A user program that could simply reprogram
the MMU itself or wipe the disk directly could undermine the
operating system at any time. That is why all serious processors
split operation into (at least) **two worlds**:

- **Kernel mode** (also *supervisor* or *privileged mode*): this is where the
  **core** of the operating system runs. It may do everything – all instructions, all registers, direct
  hardware access.
- **User mode**: this is where the **applications** run. They may only execute
  "harmless" instructions (compute, touch memory in *their* address space). Every attempt
  to do something privileged is **blocked** by the hardware and triggers a
  **trap** – the CPU jumps in a controlled way into the kernel ([Chapter 10](10-privilegien-csr-traps.md)).

This is not a software convention that could be bypassed, but is wired into the **CPU
itself**. A bit in the processor remembers the current level; certain
instructions check this bit and refuse to execute in user mode.

📐 **Why user programs may *not* access hardware directly.** Three reasons that
all boil down to the same thing:

- **Security:** otherwise a program could manipulate the operating system or other programs.
- **Stability:** a faulty direct access (wrong device address) could hang the
  machine.
- **Fairness:** only if the hardware is reachable solely through the OS can the OS
  divide it *fairly* among everyone.

### On RISC-V: Three Levels M / S / U

Our RISC-V is even finer than "just two worlds". It has **three**
privilege levels (in detail in [Chapter 10](10-privilegien-csr-traps.md)):

```
   M (Machine)     – volle Kontrolle; unsere Firmware/SBI. Das "BIOS".
   S (Supervisor)  – das Betriebssystem (der Linux-Kernel).
   U (User)        – Anwendungen; am wenigsten Rechte.
```

The general "kernel mode" of textbook language is level **S** for us,
"user mode" is level **U**. The additional level **M** below is a
RISC-V peculiarity: that is where the firmware (SBI, [Chapter 16](16-sbi.md)) sits, which in turn offers the
kernel basic machine services. Why Linux strictly needs the levels **S**
and **U** is explained in [Chapter 18](18-linux-anforderungen.md).

```mermaid
flowchart TB
    subgraph U["User mode (U) — fewest rights"]
        A1["Application: /init"]
        A2["Application: shell"]
        A3["Application: ..."]
    end
    subgraph S["Kernel mode (S) — the operating system core"]
        K["Linux kernel:\nscheduler · memory · filesystem · drivers"]
    end
    subgraph M["Machine mode (M) — firmware"]
        SBI["SBI / firmware:\ntimer, console, machine services"]
    end
    subgraph HW["Hardware"]
        CPU["CPU · MMU · SDRAM · UART · GPIO"]
    end
    A1 -. "ecall (syscall)" .-> K
    A2 -. "ecall (syscall)" .-> K
    A3 -. "ecall (syscall)" .-> K
    K -. "ecall (SBI call)" .-> SBI
    SBI --> CPU
    K --> CPU
```

The **dotted arrow** `ecall` is the one controlled border between the
worlds. It is so important that it gets its own section (G13.4).

## G13.3 Protection and Isolation: Why the Separation Carries Everything

The privilege separation from G13.2 is not just one task among five, but the
**foundation** on which the other four become possible in the first place. Only when the kernel
sits unassailably above the applications can it:

- **isolate memory** – give each process its own address space that the
  others cannot see into (the MMU enforces this, [Chapter 11](11-mmu-sv32.md)).
- **distribute the CPU fairly** – use a timer interrupt to allot each process its
  time slice, without the process being able to prevent it (G13.5).
- **protect devices** – keep direct hardware access to itself and offer only
  vetted services (G13.8).

⚠️ **The kernel is the "single point of trust".** Everything that runs in kernel mode
has to be correct – an error *there* can compromise the whole machine
(while an error in a user program "only" hits that one program).
That is why it is a quality mark of an operating system to run **as little as possible** in
privileged mode. This is exactly the question on which monolithic kernels and microkernels
part ways (G13.9).

## G13.4 System Calls: the Controlled Border

If a user program may not do anything privileged – how does it ever get
anything useful done? It wants to print a character, read a file,
request memory. All of these are privileged operations. The answer is the
**system call** (**syscall** for short).

A syscall is a **request to the kernel**: "Please do this for me, since you
may and I may not." The program says *what* it wants (e.g. "write these 5
bytes to the console"), but not *how* it is done – that is decided solely
by the kernel. This is exactly what makes the border **controlled**: the kernel checks every request
before executing it, and can refuse it.

### The Mechanism: `ecall`

On RISC-V, a user program triggers a syscall with the instruction **`ecall`**
(*environment call*). Technically this is a deliberately caused
**exception**: the CPU jumps – as with every trap ([Chapter 10](10-privilegien-csr-traps.md))
– in a controlled way into the kernel handler, switching to the higher privilege mode in the process,
and the handler reads from the registers *which* service is requested.

By the RISC-V/Linux convention it works like this:

| Register | Meaning for the syscall |
|----------|------------------------|
| `a7` | **syscall number** (which service? e.g. 64 = `write`, 63 = `read`) |
| `a0..a5` | the **arguments** (e.g. file descriptor, buffer address, length) |
| `a0` | after return: the **return value** (or negative error code) |

📐 **Flow of a `write()` syscall:**

```
   Benutzer-Modus (U)                        Kernel-Modus (S)
   ─────────────────                         ────────────────
   a7 = 64  (write)
   a0 = 1   (Konsole)
   a1 = &"Hallo"
   a2 = 5   (Länge)
   ecall ───────────────── Trap ──────────►  sys_write(): prüft a0/a1/a2,
        (CPU: U → S, Sprung                   gibt die 5 Bytes aus,
         zum Trap-Handler)                    setzt a0 = 5 (Anzahl)
   weiter nach ecall ◄───── sret ──────────   kehrt zur Anwendung zurück
   (a0 = 5 = geschrieben)   (CPU: S → U)
```

For the programmer this looks like an entirely ordinary function call
`write(1, "Hallo", 5)`. Behind it, though, lies this change of worlds – `write()` and
`read()` are the two classic textbook examples of syscalls.

🔧 **Project link – our `/init` makes raw `ecall` syscalls.** Normally
the C library (glibc) hides the `ecall` behind convenient functions. But for
our 8 MB board, glibc is **far too large** ([Chapter 18](18-linux-anforderungen.md)).
That is why our first user program `/init` is built **without libc** – it sets the
registers `a7`/`a0..` by hand and calls `ecall` **directly**, a few hundred bytes in size.
Anyone who wants to see the syscall boundary *raw* will find it open in our code; the
details are in the Linux build chapter [S8](S8-linux-build.md) and
[Chapter 19](19-kernel-bauen.md). That Linux itself in turn serves its console via
`ecall` (to the SBI) is the same idea one level deeper.

## G13.5 Processes, Threads and Scheduling

A **process** is a running program *with its whole environment*: its code,
its data, its own memory address space, its open files, its
privilege state. The operating system gives each process the **illusion** of having the
machine to itself – although in reality many processes share one
(or a few) CPUs.

A **thread** is a **thread of execution *within*** a process. Several
threads of the same process share **the same address space** (the same memory,
the same open files), but each has **its own stack and its own
registers**. The difference in one sentence:

| | Process | Thread |
|---|---------|--------|
| Address space | **own**, isolated | **shared** with sibling threads |
| Stack / registers | own | own |
| Isolation | high (MMU-protected) | low (share everything) |
| Analogy | own apartment | a room in a shared flat |

💡 **The common core.** However different processes and threads sound – what
the operating system actually does when switching is the same in both cases:
**save one context and load another** (registers + stack pointer). Exactly
this centerpiece is shown by the mini-kernel in [K12](K12-code-minikernel.md) in the tightest
space: its `ctx_switch` saves `ra` + `s0..s11` onto the old stack and fetches the
new one – a "task switch" is no more than that at its core.

### Scheduling: Who Gets the CPU?

The decision **which** runnable process gets the CPU next is made
by the **scheduler**. There are two fundamentally different philosophies here:

- **Cooperative scheduling:** a process runs **until it voluntarily gives up
  the CPU** (e.g. by calling `yield()`). The scheduler has *no power*
  to interrupt a process. Advantage: extremely simple, no timer interrupt needed.
  Disadvantage: a process that **never** yields blocks all the others.
- **Preemptive scheduling:** a **timer interrupt** interrupts every process
  **forcibly** after its time slice. The process notices nothing; the kernel
  saves the full state in the interrupt handler and switches on. Advantage:
  fairness and robustness – a hung process cannot cripple the system.
  Price: you need a timer and must be able to save the **complete** state.

| | Cooperative | Preemptive |
|---|-----------|-----------|
| Switch triggered by | the process itself (`yield`) | timer interrupt (coercion) |
| Timer needed? | no | **yes** |
| saved context | only callee-saved (13 registers) | **full** trap frame |
| a hung process | blocks all | is simply interrupted |
| **Example in the book** | **mini-kernel [K12](K12-code-minikernel.md)** | **Linux [Chapter 15](15-scheduler.md)** |

🔧 **Project link – cooperative vs. preemptive, both in the book.** Our **mini-kernel**
([K12](K12-code-minikernel.md)) is deliberately **cooperative**: the tasks call `yield()`
(usually via `k_sleep_ms()`), and because the switch always happens at a *function boundary*,
`ctx_switch` only has to save 13 registers instead of all 31 – no timer IRQ
needed. **Linux**, on the other hand, is **preemptive**: it needs a timer (provided in our case
via the SBI) to take time slices away from processes by force. Exactly
this difference is one of the reasons why the step from the mini-kernel to Linux
demands so much more hardware (G13.10).

📐 **Process states.** A process is not always "computing". The scheduler
manages it in one of a few **states**:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Bereit: created (fork/exec)
    Bereit --> Laufend: scheduler picks it (dispatch)
    Laufend --> Bereit: time slice expired (preemption)
    Laufend --> Blockiert: waits for I/O (e.g. read())
    Blockiert --> Bereit: event arrived (data came in)
    Laufend --> [*]: terminated (exit)
    note right of Blockiert
        Blocked processes
        cost no CPU –
        the scheduler simply
        skips them.
    end note
```

Only **one** process per CPU is *Running* (Laufend) at a time; all other runnable
ones wait in the *Ready* (Bereit) state, and one waiting for data is *Blocked* (Blockiert) and
consumes no computing time. The mini-kernel, by the way, does **not** know this subtlety
– there every created task is always runnable (no `BLOCKED`/`READY`), which is
honestly noted in [K12](K12-code-minikernel.md). That is exactly the
jump in complexity that "real" scheduling brings.

## G13.6 Memory Management: Everyone Gets Their Own Space

Several processes share **one** physical memory (8 MB of SDRAM in our case).
If they could all use the same addresses directly, they would overwrite each other.
The solution is called **virtual memory**: the operating system gives
each process its **own, private address space**. The **MMU** (memory management
unit) translates the process's *virtual* address into a
*physical* address in real memory on every access – controlled by **page tables** that the
kernel maintains.

That brings three things at once:

- **Isolation:** process A cannot even *address* the addresses of process B –
  they do not exist in its address space.
- **Convenience:** every process may believe it starts at the same address and has
  the whole address space to itself.
- **Protection:** pages can be marked "read only" or "not executable"; a
  violation triggers a **page fault** (trap).

The concrete implementation on our RISC-V is the **Sv32 MMU**, to which an entire
chapter of its own is devoted ([Chapter 11](11-mmu-sv32.md)). For G13 the insight is enough:
**without an MMU, no real processes.** That is exactly why the mini-kernel from
[K12](K12-code-minikernel.md) has none – its tasks share *one* address space
and are not protected from each other. Only the MMU lifts a system from "multitasking"
to "protected processes".

## G13.7 The Filesystem: Naming Data and Storing It Permanently

Memory (RAM) is volatile and addressed by addresses. People and
programs, however, want to store data **permanently** and find it again by **name** –
`/etc/hosts`, `/init`, `/home/mammut/datei.txt`. This abstraction is provided by the
**filesystem**: it maps a tree-like structure of **directories** and
**files** onto the raw blocks of a storage medium and maintains
management data for that (which blocks belong to which file, who may read it).

💡 **"Everything is a file."** Under Unix/Linux the filesystem concept goes far
beyond real files: devices (`/dev/...`), kernel state (`/proc/...`)
and the console also appear as *files*. As a result, the same syscalls
`read()`/`write()` (G13.4) work for almost everything – "writing" a character to the console
is the same mechanism as writing to a file. This uniformity is one
of the most elegant features of Unix.

🔧 **Project link.** Our minimal Linux does not need a large filesystem on a
storage medium: it gets a tiny **initramfs** (a mini filesystem unpacked in RAM)
in which essentially only the program `/init` lives. Anything more would not fit
into the scarce ~2.9 MB of free RAM anyway ([Chapter 18](18-linux-anforderungen.md)).
The filesystem is thus shrunk to the absolute minimum here – but the concept
(a named `/init` entry point that the kernel looks for and starts) is fully there.

## G13.8 Devices and Drivers

Every piece of hardware – UART, timer, mass storage, network – speaks its **own
language** of registers and protocols. It would be absurd if every application program
had to know these details. That is why the operating system inserts a layer in between:
the **driver**.

A driver is the piece of kernel code that **serves one particular device** and hides it
behind a **uniform, abstract interface**. The application
only says "read from this device" (`read()`), and the driver translates that into the
concrete register accesses of *this* chip. If you swap the device for another,
you only swap the driver – the applications notice nothing.

⚠️ **Project trap – the driver we do *not* have.** Here lurks a real
hurdle of our project: our UART is **self-built** – Linux has no driver for it,
and replicating a kernel-known UART (e.g. "ns16550") exactly would be
a lot of work. The elegant solution: Linux gets **no** UART driver at all but
talks via the **SBI console** – every character goes via `ecall` to our firmware
([Chapter 16](16-sbi.md)). The driver problem and its way out are covered in detail
in [Chapter 18](18-linux-anforderungen.md). G13 only shows the principle: *drivers are
the translators between abstract syscall and concrete chip* – and sometimes you
save yourself one by delegating the task one level deeper (SBI).

## G13.9 Monolithic Kernel vs. Microkernel

We saw (G13.3) that everything running in kernel mode has to be absolutely correct.
This gives rise to one of the big architectural questions of the
operating-system world: **how much** should run in privileged kernel mode at all?

- **Monolithic kernel:** *everything* essential to the operating system – scheduler,
  memory management, filesystems **and** drivers – runs together in kernel mode,
  as one big block. Advantage: fast (no world switch between the parts).
  Disadvantage: a driver bug sits in the kernel and can drag everything down.
- **Microkernel:** only a **tiny core** runs in kernel mode (scheduling,
  memory, message passing). Drivers, filesystems etc. run as **ordinary
  user processes**. Advantage: a driver crash only hits that one process,
  not the kernel. Disadvantage: every cooperation costs a world switch
  (message instead of function call) – tendentially slower.

| | Monolithic | Microkernel |
|---|-------------|-------------|
| in kernel mode | almost everything | only the bare minimum |
| Drivers run | in the kernel | as user processes |
| Speed | high | lower (many messages) |
| Robustness against driver bugs | low | high |
| Examples | **Linux**, BSD | Minix, QNX, seL4 |

🔧 **Project link – Linux is monolithic, but modular.** Linux clearly belongs to the
**monolithic** kernels: drivers and filesystems live in the kernel. It mitigates the
biggest drawback – the rigid giant block – through **loadable modules**: kernel parts
that can be **loaded at runtime** without rebuilding the kernel. They still run
in kernel mode (so it does not become a microkernel), but the structure
stays flexible. How to build and load such a module is shown in the chapter on the
kernel module ([S7](S7-kernel-modul.md)). For our minimal Linux this means in practice:
we only compile in what we really need – after all, every module costs
scarce RAM.

## G13.10 The Path in This Book: Four OS Stages

This book approaches the operating system not in one leap but in **four
stages** of growing completeness – from toy to real Linux. Each stage adds
exactly one of the capabilities we discussed in this chapter:

| Stage | What runs | Scheduling | MMU / protection | Privileges |
|-------|-----------|------------|--------------|-------------|
| **D – Mini-kernel** ([K12](K12-code-minikernel.md)) | 3 own tasks | **cooperative** (`yield`) | **none** (one address space) | none (M only) |
| **C – Buildkit** (`../02-buildkit`) | ready-made building blocks combined | — | partly | — |
| **B – VexRiscv** (`../03-vexriscv`) | OS on a third-party MMU core | preemptive | yes | S/U |
| **A – own MMU core** (`../04-...`) | **real Linux** | **preemptive** | **Sv32 MMU** | **M/S/U** |

💡 **The common thread.** Read the table from top to bottom – it is the list of
concepts from G13, switched on line by line:

- Stage **D** shows the **bare core** of multitasking: several stacks and a
  context switch ([K12](K12-code-minikernel.md)). Cooperative, without an MMU, without
  privilege separation – but complete multitasking.
- The middle stages introduce **preemptive** scheduling and **memory protection**.
- Stage **A** crowns the whole thing with **real Linux** on our self-built
  MMU core.

### Why Linux Demands So Much More

The jump from stage D (mini-kernel) to stage A (Linux) is exactly the jump from "a
few hundred lines" to "millions of lines" – and it entails concrete
**hardware requirements**, each of which mirrors a conceptual level from G13:

| Linux needs … | … because (concept from G13) | Chapter |
|-----------------|--------------------------|---------|
| **Privilege levels S + U** | kernel/user separation (G13.2) | [10](10-privilegien-csr-traps.md) |
| **Sv32 MMU** | own address space per process (G13.6) | [11](11-mmu-sv32.md) |
| **Timer** | preemptive scheduling (G13.5) | [15](15-scheduler.md) |
| **SBI / firmware** | machine services + console without a driver of its own (G13.8) | [16](16-sbi.md) |
| **enough RAM** | kernel + processes + filesystem simultaneously | [18](18-linux-anforderungen.md) |

The mini-kernel gets by without any of these lines – that is the reason why it runs on
the bare PicoRV32 (RV32I, no MMU, no timer coercion). Linux **cannot** do that, and that is exactly why we built
milestones M4 (privileges), M5 (MMU),
M6/SBI (timer/console) in the first place. The complete "checklist of
Linux suitability" – with all the traps, from glibc to the scarce RAM – is the subject
of [Chapter 18](18-linux-anforderungen.md), which this fundamentals chapter
leads up to.

## G13.11 Summary

- An **operating system** is the management layer between hardware and
  applications. Its **core tasks**: processes/scheduling, memory management,
  filesystem, devices/drivers, protection/isolation.
- Everything rests on the **privilege separation** between **kernel mode** and
  **user mode** – on RISC-V the levels **M/S/U** ([Chapter 10](10-privilegien-csr-traps.md)).
  User programs may not access hardware directly, for reasons of security,
  stability and fairness.
- **System calls** (`ecall`) are the *one controlled border* through which a
  user program requests a service from the kernel (`write()`/`read()`). Our
  `/init` makes these syscalls **raw**, without libc ([S8](S8-linux-build.md)).
- **Processes** have their own address spaces, **threads** share them. Scheduling is
  either **cooperative** (mini-kernel [K12](K12-code-minikernel.md)) or
  **preemptive** (Linux [Chapter 15](15-scheduler.md)).
- **Monolithic** kernels (Linux) put everything into the core; **microkernels** move
  drivers out. Linux is monolithic, but flexible through **modules**
  ([S7](S7-kernel-modul.md)).
- The book goes through **four OS stages** from the cooperative mini-kernel to real
  Linux – and Linux demands exactly for that reason **MMU + privileges + timer + SBI**.

With these terms in hand we can get very concrete in [Chapter 18](18-linux-anforderungen.md):
*What does Linux in particular need from our 8 MB board – and
where does it get tight?*

---

*Continue with [Chapter 18 – What Linux Demands of the System](18-linux-anforderungen.md).*
