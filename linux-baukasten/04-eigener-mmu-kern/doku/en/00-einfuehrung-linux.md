# A brief introduction to Linux

In Volume 1 we built a processor: from the logic of a transistor through
gates, flip-flops and the datapath to a complete RISC-V core with
memory management. At the end of Volume 1 a real RV32IMA processor with SDRAM, timer and interrupt controller ran on the Tang Nano 20K – but it executed only
*one* program that we placed directly into its memory.

Volume 2 turns this bare processor into a **computer in the proper sense**:
a machine on which *many* programs run simultaneously, that has a file system,
responds to input and can be operated like a small Unix computer.
The tool for this is called an **operating system**, and we port the most famous
one of all: **Linux**.

Before we do that, a step back is worthwhile. This introductory chapter explains
calmly *what* an operating system actually is, *which* tasks it handles
and *why* Linux can be brought onto such a small, self-built machine
at all. Whoever already knows what a kernel is can skip it – but
the terms from this chapter reappear throughout the whole volume.

---

## 0.1 What is an operating system?

Let us imagine the processor from Volume 1 without any software. It can execute instructions,
read and write memory, send a character over the UART. To
do anything useful on it, *every* program must itself know: where is
free memory? how do you address the UART? what happens when two things are supposed to
run at the same time? Every program would have to operate the entire hardware from the ground
up itself – and two programs could not get along, because neither knows
about the other.

Exactly this chaos is solved by an **operating system** (OS). It
is the layer of software between the bare hardware and the applications. Its
two basic tasks can be summed up in two words:

- **Multiplexing** – dividing the one physical machine so that many
  programs seem to use it *simultaneously* (the one CPU, the one
  memory, the one UART are shared).
- **Abstraction** – hiding the crude hardware behind clean, uniform interfaces. A program writes into a *file* and need not know whether
  behind it sits an SD card, a hard disk or the main memory.

```mermaid
flowchart TB
    subgraph U["Userland · unprivileged"]
        A1["Program A · shell"]
        A2["Program B · editor"]
        A3["Program C · miner"]
    end
    subgraph K["Kernel · privileged"]
        KS["Scheduler · memory · file system · drivers"]
    end
    subgraph H["Hardware"]
        HW["CPU · RAM · UART · SD card · timer"]
    end
    A1 -->|system call| KS
    A2 -->|system call| KS
    A3 -->|system call| KS
    KS --> HW
```

The graphic already shows the most important boundary of every operating system: the one between
**kernel** and **userland**.

### Kernel and userland – two worlds

The **kernel** is the heart of the operating system. It runs with full rights,
sees all the hardware and may do anything. It manages the memory, allocates the
CPU time, addresses the devices.

The **userland** is all the normal programs: the shell, editors, our
Bitcoin miner, later perhaps a web server. They run **unprivileged** –
they are *not* allowed to touch the hardware directly. If they want something from the system
(open a file, output a character, more memory), they must
politely **ask** the kernel for it. This controlled transition is called a **system call**
(*syscall* for short) – more on that in section 0.3.

Why this strict separation? For two reasons: **protection** (a crashing or
malicious program must not drag down the whole computer) and **order** (only
one instance – the kernel – decides who gets the hardware when).

### We already know this: the privilege levels from Volume 1

This separation is not a pure software idea – it is **wired into the
hardware**. In Volume 1 we built the RISC-V privilege levels into
our core in milestone M4:

| Level | Name | Who runs here | Rights |
|-------|------|----------------|--------|
| **M** | Machine | firmware (our SBI) | all, including hardware setup |
| **S** | Supervisor | the Linux kernel | may use MMU, devices, traps |
| **U** | User | normal programs | only the essentials |

The Linux kernel therefore runs in **S-mode**, the programs in **U-mode**. If
a U-mode program attempts a privileged instruction, the *hardware* raises an
exception (*trap*) and hands over to the kernel. The operating-system concept
"kernel vs. userland" is thus exactly the hardware boundary that we ourselves cast
into silicon (or into the FPGA). This is one of the reasons why one even needs the
privilege levels: without them there would be no enforceable protection.

---

## 0.2 The core tasks of a kernel

What exactly does this kernel do, then? Four big areas of responsibility – and for each
we already laid the hardware building blocks in Volume 1.

### Processes and scheduling – the CPU in time slices

A **process** is a running program together with its state (registers,
memory, open files). On our single-core processor only *one* process can compute
at *any one* point in time. That many nevertheless seem to run simultaneously,
is an illusion created by the **scheduler**: it lets process A compute for a few
milliseconds, freezes it (saves its registers), thaws process B,
lets it compute, and so on – dozens of times per second.

The beat for this is delivered by the **timer interrupt**: in Volume 1 (M6) we built the CLINT,
which regularly triggers a timer interrupt. Every such interrupt is
for the scheduler the opportunity to switch processes. This switching
is called a **context switch** – exactly what our small mini kernel from Volume 1
(`ctx.S`) already demonstrated by hand, only that Linux does it a thousand times more complex
and fairer.

### Virtual memory – every process alone in the house

The second big task: every process should believe the memory belongs to it
alone, from address 0 on. In truth all processes share the same
physical RAM. The bridge between the **virtual** address that a program
sees and the **physical** address in the real memory is built by the **MMU**
(Memory Management Unit) with the help of **page tables**.

```mermaid
flowchart LR
    subgraph P["virtual view"]
        VA["process sees · address 0x1000"]
    end
    subgraph M["MMU · Sv32 page tables"]
        W["page table walk · VPN1 then VPN0"]
    end
    subgraph R["physical RAM"]
        PA["actually sits at · 0x80231000"]
    end
    VA --> W
    W --> PA
```

This is no longer an abstract concept: it is our **Sv32 MMU** from Volume 1 (M5),
bit by bit. The kernel builds its own set of page tables for every process
and switches the register `satp` when switching. As a result the memory of a
process is **invisible** to others – the protection that the operating system
promises is enforced by our hardware. Because every memory access
has to go through this translation, it was also the great speed killer that we later
([Chapter 24](24-tempo-tlb-takt.md)) tackle with a TLB.

### File systems and the VFS – everything is a file

The third task: ordering persistent data. A **file system** defines how
files and directories with names are made from the raw sectors of a storage medium
(FAT, ext4, …). Linux lays a common layer over all file systems,
the **VFS** (*Virtual File System*): a program always calls the same operations
– `open`, `read`, `write`, `close` – regardless of whether behind it sits an SD card with FAT
or a RAM disk.

Famous is the Unix motto *"everything is a file"*: not only files, but also
devices (`/dev/...`), kernel states (`/proc/...`) and configuration
(`/sys/...`) appear as files in the same tree. We will see this live
when our shell reads out `/proc/cpuinfo` or mounts the microSD under `/mnt`.

### Drivers and devices – addressing the hardware

The fourth task: talking to concrete hardware. For this the kernel has **drivers**
– small modules that know exactly how to operate a particular device. A
UART driver knows the registers of the UART; a block driver knows the registers of the
SD controller. Through the driver the hardware then becomes visible as a clean VFS object
(e.g. as block device `/dev/nsd`). We build our *own* first such
driver later for the self-built SD controller.

---

## 0.3 System calls – the door into the kernel

We said: userland programs may not touch the hardware directly,
they must ask the kernel. This request is the **system call**. Technically it
is a deliberately triggered, controlled jump from the unprivileged U-mode into
the privileged S-mode.

On RISC-V this happens with the instruction **`ecall`** (*environment call*). The
program places the desired function and its arguments into registers, executes
`ecall` – and the hardware jumps into the kernel's trap handler. The
kernel handles the request (checks rights, does the work), places the result into a
register and returns with `sret`.

```mermaid
sequenceDiagram
    participant P as Program · U-mode
    participant K as Kernel · S-mode
    participant HW as Hardware
    P->>P: number and arguments into registers a7 a0..a5
    P->>K: ecall · trap into S-mode
    K->>K: check rights · execute call
    K->>HW: operate device if needed
    HW-->>K: result
    K-->>P: return value in a0 · sret
    P->>P: continues normally
```

This is no theory: our tiny `/init` and the shell `nsh.c` call Linux
**exactly this way** – with raw `ecall` syscalls, without a C library. The numbers
are written directly in the code, such as `write = 64`, `read = 63`, `openat = 56`,
`mount = 40`. Every line of our shell that outputs a character or opens a file
is a system call through this door.

For context: we already built the same mechanics one level *lower*. The
**SBI** ([Chapter 16](16-sbi.md)) is the system-call mechanism from the
S-mode kernel into the M-mode firmware – likewise via `ecall`, only one
privilege level higher. The pattern "ask a level higher for a service via ecall"
runs through the whole system.

---

## 0.4 The boot process – from power-on to the shell

How does this whole edifice come about at power-on? In a fixed chain,
in which each stage loads the next and hands it control.

```mermaid
flowchart TB
    S0["power-on · reset"]
    S1["firmware · M-mode · our SBI in the BRAM"]
    S2["kernel · S-mode · Linux initializes itself"]
    S3["/init · first userland program · PID 1"]
    S4["shell · nanosipeed:/#"]
    S0 --> S1
    S1 --> S2
    S2 --> S3
    S3 --> S4
```

1. **Firmware (M-mode).** Directly after the reset our SBI runs in the boot BRAM. It
   sets up the machine, loads the kernel image (from SD card or over UART)
   into the SDRAM and jumps via `mret` into S-mode.
2. **Kernel (S-mode).** Linux initializes itself: memory, MMU, drivers, the
   console. At the end it looks for its first program.
3. **/init (PID 1).** The very first userland program. In our case it is a tiny
   self-written program that mounts the basic scaffolding and starts the shell. It is the forefather of all further processes.
4. **Shell.** From here on a human can type commands. The computer is "up".

This chain is the common thread of Volume 2. Each stage gets its own
chapter.

---

## 0.5 And now specifically: Linux

So much for the general theory – it applies to every operating system. Why now
**Linux** of all things?

### A brief look into history

In 1991 the Finnish student **Linus Torvalds** published a hobby kernel
for his PC and asked in Usenet for collaborators. From this "won't be big and
professional" grew over three decades what is probably the most widely distributed piece of
software in the world: Linux today drives supercomputers, nearly all internet servers,
every Android phone, routers, cars, refrigerators – and, as this book shows,
also a self-built processor on a 20-euro FPGA.

Decisive is the **license**: Linux is under the **GPL** (*General Public
License*). The source code is freely available, may be modified and passed
on. Only because of this can we take the kernel in hand at all, configure it for
our own core and compile it ourselves – which is what happens in Volume 2.

### A monolithic kernel with modules

Linux is a **monolithic kernel**: scheduler, memory management,
file systems and drivers all run together in the privileged S-mode, in one
address space. (The counter-design, the *microkernel*, moves as much as possible out into the
userland – Linux deliberately took the other path, which is faster but
"bigger".)

So that this monolith does not become huge for every piece of hardware, it is **modular**:
drivers and functions can be added or omitted as **loadable modules** (*kernel modules*) at
runtime. Above all, however, Linux can be boiled down to the essentials via a
**configuration** (`.config`) – and that is exactly what we
need, because a complete Linux does not fit into our 8 MB of RAM. Which switches we
flip is shown in [Chapter 19](19-kernel-bauen.md).

### The enormous portability

Linux runs on dozens of **processor architectures**: x86 and x86-64 (PC),
ARM (phones), MIPS, PowerPC, SPARC – and for a few years now **RISC-V**. The
core code is written architecture-independently; everything machine-specific sits
in its own directory (`arch/`). For RISC-V it is `arch/riscv/` there.

This clean separation is the reason why our undertaking is promising
at all. We do not have to reinvent Linux – we "only" have to ensure that
our machine looks like what the RISC-V branch of Linux expects:

```mermaid
flowchart LR
    subgraph L["Linux kernel"]
        AI["architecture-independent · scheduler · VFS · memory"]
        AR["arch/riscv · machine-specific"]
    end
    subgraph Uns["our self-built system"]
        C["RV32IMA core · S and U · Sv32 MMU"]
        F["SBI firmware · M-mode"]
        D["device tree · describes the hardware"]
    end
    AI --- AR
    AR --> C
    AR --> F
    AR --> D
```

Concretely the RISC-V Linux branch demands: the instruction-set extensions **M** and
**A**, the privilege levels **S** and **U**, an **Sv32 MMU**, a **timer**,
a firmware interface (**SBI**) and a description of the hardware (the
**device tree**). Every single one of these parts we built in Volume 1 or
build it in Volume 2. The checklist for this is [Chapter 18](18-linux-anforderungen.md).

---

## 0.6 The roadmap of Volume 2

With that the arc is stretched. All the abstract terms of this chapter – kernel,
userland, syscall, scheduler, virtual memory, file system, drivers, boot –
become running code on our own processor in Volume 2:

| Chapter | Topic | Which OS concept |
|---------|-------|--------------------|
| [16](16-sbi.md) | SBI firmware | the system call one level lower |
| [17](17-boot-chain.md) | boot chain | the boot process |
| [18](18-linux-anforderungen.md) | Linux requirements | what the kernel demands of the hardware |
| [19](19-kernel-bauen.md) | building the kernel | monolithic, configurable, portable |
| [20](20-linux-boot-intern.md) | boot from the inside | kernel initialization |
| [22](22-linux-boot-geschafft.md) | boot accomplished | up to `/init` |
| [23](23-interaktive-shell.md) | own shell | userland, system calls |
| [24](24-tempo-tlb-takt.md) | speed (TLB) | virtual memory, scheduling beat |

We start at the very bottom – with the firmware that the kernel expects beneath it –
and work our way up stage by stage, until at the end a blinking prompt answers on a
processor that we assembled ourselves from logic gates. That
is, in short, the plan: **an operating system for our own CPU.**
