# KP1 — Kernel Programming: Fundamentals and Mindset

This chapter is the first part of a four-part **kernel programming guide**
(KP1–KP4). Before we build the first module of our own in KP2, write a character device
in KP3, and drive real hardware in KP4, we clarify the **ground rules** here:
How is an operating-system kernel structured, how does programming *inside* the
kernel differ from normal C programming, and which building blocks (lists, error codes,
`container_of`) do you meet in every kernel source.

> **Relation to the project:** Everything here applies to our self-built
> **RV32IMA+Sv32** processor on the Tang Nano 20K under **Linux 6.6.52**. Where an
> example was verified on the real board or against the host kernel, it is noted
> there; likewise where something is meant conceptually. Chapters 10
> (Privileges/CSR/Traps), 11 (MMU/Sv32), and S7 (Kernel Module) are the foundation —
> KP1 links them into the programmer's view.

## KP1.1 What Is "the Kernel" Anyway

The kernel is the one program that **always runs**, **is trusted by everything else**,
and is the only one allowed to access **the hardware directly**. All other programs —
the shell, `cat`, a web server — are *user processes*. They never see the hardware
directly; they ask the kernel for it. The kernel has three ongoing tasks:

| Task | What the kernel does | Concretely for us |
|---|---|---|
| **Distribute resources** | divide CPU time, memory, devices among processes | 8 MB SDRAM from `0x80000000`, one RV32 CPU |
| **Abstract** | turn raw hardware into uniform interfaces | our UART becomes `/dev/console`, the SD card becomes a file system |
| **Protect** | separate processes from one another and the kernel from processes | Sv32 paging separates user from kernel address space |

A kernel is not a "big program with `main()`". It is a collection of
**reactions to events**: a system call arrives, an interrupt fires, a
timer expires. Between the events the CPU sleeps or computes in user space.
This *event-driven* thinking is the most important shift in perspective compared to
normal application code.

## KP1.2 Monolith, Microkernel, Modules — Where Linux Stands

```mermaid
flowchart TB
    APP["User processes · shell · cat · web server"] --> SYS["System-call boundary · ecall"]
    SYS --> CORE["Linux kernel · monolithic in S-mode"]
    CORE --> SCHED["Scheduler"]
    CORE --> MM["Memory management · Sv32"]
    CORE --> VFS["VFS · file systems"]
    CORE --> DRV["Drivers · built in or module"]
    DRV --> HW["Hardware · UART · SD · CLINT"]
```

- **Monolithic** means: scheduler, memory management, file systems, and drivers
  all run in the same privileged address space (for us in **S-mode**). This is
  fast, but a driver bug can bring down the whole kernel.
- **Microkernel** (for comparison) would let drivers run as separate user processes
  — more robust, but slower due to many context switches.
- Linux is **monolithic with loadable modules** (`.ko`): the best compromise. A
  module is loaded at runtime into the kernel address space and then runs with full
  kernel privileges — it is *not* an isolated process. That is why care in the
  module code is not a matter of style but of system stability.

## KP1.3 Kernel Space vs. User Space

Every address space is divided into two worlds. The difference is **hardware-enforced**
— our CPU knows for this the privilege levels from Chapter 10:

| | User space (U-mode) | Kernel space (S-mode) |
|---|---|---|
| Who runs here | normal programs | the kernel and all modules |
| Privilege level (RISC-V) | **U** | **S** (our SBI runs in **M**) |
| May use privileged CSRs? | no | yes (`satp`, `stvec`, `sstatus` …) |
| Memory access | only its own mapped pages | the entire mapped kernel space |
| A crash affects | only this process | potentially the whole system |
| Standard library | full libc | **none** — only the kernel API |

The transition from U to S happens **never incidentally**, but only through two gates:
a **system call** (voluntary, via `ecall`) or a **trap/interrupt**
(forced). In both cases the CPU jumps to the address in `stvec`, switches to
S-mode, and the kernel takes over. This is exactly the mechanism that we built in Chapter 10
and V5 (Trap/IRQ) on the hardware side — here we use it from the
software side.

## KP1.4 Privilege Levels Concretely on Our RISC-V

Our SoC implements the three classic RISC-V modes. This is not theory,
but exactly what our Verilog core can do:

| Mode | Abbr. | Who | For us |
|---|---|---|---|
| Machine | M | lowest firmware | **SBI** (`boot_sd`, CLINT timer, `ecall` handler) |
| Supervisor | S | operating-system kernel | **Linux kernel** (Sv32 paging active) |
| User | U | applications | `/init` and later processes |

Why three levels? Because each level **distrusts** the one below it. The kernel (S)
is not allowed to do everything — e.g. arming physical timers goes through an `ecall` to
the SBI (M). A user process (U) is allowed even less — every access to kernel memory
triggers a **page fault**. This gradation is the hardware basis for ensuring that
a crashed user program does not bring down the kernel.

> **Key takeaway:** Privilege is not a convenience but a *wall*. Every transition
> upward costs a defined, controlled trap — and exactly this control is
> the security gain.

## KP1.5 System Calls — the Only Legal Door

A user program that wants to read a file cannot address the SD card
itself. It issues a **system call** (syscall): places a number and arguments
in registers and executes `ecall`. The CPU traps to S-mode, the kernel reads the
number, does the work, and returns. We already did this by hand in the mini `init` (Chapter
S8):

```c
/* So setzt ein libc-freies Nutzerprogramm einen write()-Syscall ab.
   RISC-V-Konvention: a7 = Syscall-Nummer, a0..a5 = Argumente, a0 = Rückgabe. */
static long sys_write(int fd, const void *buf, long n)
{
    register long a0 asm("a0") = fd;
    register long a1 asm("a1") = (long)buf;
    register long a2 asm("a2") = n;
    register long a7 asm("a7") = 64;      /* __NR_write auf RISC-V */
    asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
    return a0;                            /* >=0: geschriebene Bytes, <0: -errno */
}
```

On the **kernel side**, this `ecall` finally ends up in a function with the
naming scheme `SYSCALL_DEFINEn`. Strongly simplified, the kernel side of `write` looks
like this:

```c
/* Prinzip (nicht wörtlich aus dem Baum) — zeigt den Kontrollfluss im Kern. */
SYSCALL_DEFINE3(write, unsigned int, fd, const char __user *, buf, size_t, count)
{
    struct fd f = fdget_pos(fd);         /* fd -> struct file nachschlagen */
    ssize_t ret = -EBADF;
    if (f.file) {
        ret = vfs_write(f.file, buf, count, &f.file->f_pos);
        fdput_pos(f);
    }
    return ret;                          /* landet wieder in a0 des Nutzerraums */
}
```

Two things are central here and recur in **every** driver:

1. The pointer `buf` is marked with `__user` — it points into the **user address space**
   and must *never* be dereferenced directly in the kernel (more in KP1.9 and KP3).
2. The return value is a number: `>= 0` means success, a **negative**
   error code (`-EBADF`, `-EFAULT` …) means failure. This convention runs
   through the entire kernel.

## KP1.6 Physical vs. Virtual Memory from the Kernel's View

In Chapters 11 and 12 (K4/K5 code) we built the Sv32 MMU in hardware. As a
kernel programmer, we encounter from it **three** kinds of address that must be strictly
kept apart:

| Address kind | Meaning | May it be dereferenced? |
|---|---|---|
| **virtual kernel address** | what pointers in the kernel normally are | yes, directly |
| **physical address** | real SDRAM/register address (e.g. `0x80000000`, `0x02000008`) | **no** — map it first |
| **user-virtual address** (`__user`) | valid only in the address space *of the calling process* | **no** — only via `copy_*_user` |

From this follow the kernel's most important translation tools:

| From → To | Function | Purpose |
|---|---|---|
| physical RAM → virtual | `phys_to_virt()` / `__va()` | access normal RAM |
| virtual → physical RAM | `virt_to_phys()` / `__pa()` | give an address to DMA/hardware |
| physical MMIO → virtual | `ioremap()` | address **device registers** (KP4) |
| user buffer ↔ kernel buffer | `copy_to_user` / `copy_from_user` | safe data exchange (KP3) |

The most common beginner mistake is: "I do have the physical address
`0x02000008` of the UART — I'll just write `*(volatile unsigned*)0x02000008`." That
works **bare metal** (that is how our `board_boot.c` does it), but **not in the Linux kernel**:
there paging is active, `0x02000008` is no longer a valid virtual address, and the
access ends in an Oops. The correct way is `ioremap()` — exactly what KP4 shows.

## KP1.7 Why There Is No libc in the Kernel

Normal C lives on `printf`, `malloc`, `strcpy`, `fopen`. In the kernel **none of that**
is present. This is not harassment but follows inevitably from the situation:

- **`printf` would need a `write` syscall** — but *we are* the place that
  serves syscalls. There is no one left to ask. Replacement: `printk`/`pr_info`,
  which write directly into the kernel ring buffer (visible via `dmesg`).
- **`malloc` would need a heap from the operating system** — there is none for the kernel.
  The kernel *is* the memory management. Replacement: `kmalloc`/`kfree`, `vmalloc`,
  `kzalloc`.
- **`fopen`/`FILE*`** are user-space concepts. In the kernel you work with
  `struct file`, `struct inode`, and the VFS functions.
- **Floating point** is taboo in the kernel (the FPU registers are not automatically
  saved on a trap). Our core is in any case an **RV32IMA without F/D** — floating point does not
  exist in hardware at all.

| User space (libc) | In the kernel | Header |
|---|---|---|
| `printf` | `printk`, `pr_info`, `pr_err`, `dev_info` | `linux/printk.h` |
| `malloc`/`free` | `kmalloc`/`kfree`, `kzalloc` | `linux/slab.h` |
| `memcpy`/`memset` | `memcpy`/`memset` (own kernel variants) | `linux/string.h` |
| direct pointer into user buffer | `copy_to_user`/`copy_from_user` | `linux/uaccess.h` |
| `errno` as a global variable | **negative return value** `-EINVAL` … | `linux/errno.h` |
| `assert` | `WARN_ON`, `BUG_ON` (very sparingly!) | `linux/bug.h` |

> **Consequence for building:** Exactly for this reason a module is **not** linked with bare `gcc`
> against the libc, but built via **Kbuild** against the kernel (see S7 and
> KP2). There is no standard library to link against — only the kernel symbols.

## KP1.8 Kernel Data Structures You See Daily

The kernel has a small repertoire of idioms that appears in practically every source
file. Whoever knows these three reads kernel code much more fluently.

### a) Linked Lists (`struct list_head`)

The kernel uses **doubly linked circular lists** everywhere (processes, open files,
driver lists). The trick: The list is embedded **inside** your own structure,
instead of putting the payload data into list nodes.

```c
#include <linux/list.h>

struct messung {
    int wert;
    struct list_head liste;      /* Einbettung: der Knoten liegt IN der Struktur */
};

static LIST_HEAD(alle_messungen);    /* leerer Listenkopf */

void hinzufuegen(int w)
{
    struct messung *m = kmalloc(sizeof(*m), GFP_KERNEL);
    if (!m) return;                  /* kmalloc kann scheitern -> immer prüfen! */
    m->wert = w;
    INIT_LIST_HEAD(&m->liste);
    list_add_tail(&m->liste, &alle_messungen);   /* ans Ende hängen */
}

void alle_ausgeben(void)
{
    struct messung *m;
    list_for_each_entry(m, &alle_messungen, liste)   /* bequem iterieren */
        pr_info("messung = %d\n", m->wert);
}
```

The iteration macros (`list_for_each_entry`) take the pointer arithmetic off your hands —
and they work only because there is `container_of` (see c).

### b) Error Codes — the Negative Convention

The kernel throws no exceptions. Success and failure travel via **int/long**:

- `0` (or a positive value such as "bytes read") = success.
- **negative** value = error, specifically `-E...` from `linux/errno.h`.

| Code | Meaning | Typical occasion |
|---|---|---|
| `-ENOMEM` | out of memory | `kmalloc` failed |
| `-EINVAL` | invalid argument | nonsensical parameter |
| `-EFAULT` | bad address | `copy_*_user` failed |
| `-ENODEV` | no such device | hardware not found |
| `-EBUSY` | device busy | resource already taken |
| `-EAGAIN` | try again | nothing available right now (non-blocking) |

For pointer returns there is the `ERR_PTR` family, so that a single return value
can carry both "valid pointer" and "error code":

```c
void *p = irgendwas_anlegen();
if (IS_ERR(p))                       /* kodierter Fehler im Zeiger? */
    return PTR_ERR(p);               /* -> negativen errno-Wert zurückgeben */
/* ab hier ist p ein gültiger Zeiger */
```

### c) `container_of` — from Member to Structure

The kernel's most-used macro. It computes from a pointer to a **field** back
to the **enclosing structure** — the basis for embedded lists,
`file->private_data` patterns, and `platform_get_drvdata`.

```c
#include <linux/kernel.h>   /* container_of */

struct geraet {
    int reg_a;
    struct list_head knoten;    /* irgendwo IN der Struktur */
    int reg_b;
};

/* Wir haben nur einen Zeiger auf das Feld 'knoten' (z. B. aus einer Liste)
   und wollen das ganze 'struct geraet' zurück: */
struct list_head *n = ...;
struct geraet *g = container_of(n, struct geraet, knoten);
/* g zeigt jetzt auf den Anfang der Struktur — unabhängig davon,
   an welcher Stelle 'knoten' eingebettet ist. */
```

Under the hood it is just: "take the address of the field, subtract the known offset
of the field within the structure". But this one macro explains **why** in the
kernel lists are embedded *inside* structures (instead of the other way around): You can get from any
embedded field back to the overall structure at any time.

## KP1.9 The Four Iron Rules in Kernel Space

These rules are not "good style" but the dividing line between a stable system
and an Oops. They accompany us through KP2–KP4:

1. **Never touch user pointers (`__user`) directly.** Always `copy_to_user` /
   `copy_from_user`. They check validity and catch page faults. Direct access
   is a security hole and can crash the kernel (see S7 and KP3).
2. **Every allocation can fail, and every error path must clean up.** `kmalloc`
   can return `NULL`; `request_irq` can return `-EBUSY`. Whatever was allocated in `init`
   must be freed again in `exit` (or in the error path) in exactly the reverse order
   — otherwise the kernel leaks resources until the next restart.
3. **Know where you run.** In **interrupt context** (an ISR) you must *not
   sleep*: no `kmalloc(GFP_KERNEL)`, no blocking functions, no
   `copy_*_user`. Only in **process context** (e.g. in a driver's `read`/`write`)
   is sleeping allowed. KP4 goes deeper into this with `request_irq`.
4. **Concurrency is the normal case.** Two CPUs — or an interrupt in the middle of the
   code — can touch the same data structure. That is why `atomic_t`, spinlocks, and
   mutexes. Our `hello_nanosipeed` uses `atomic_t` for the counter for exactly this reason.

## KP1.10 Summary and Outlook

- The kernel is **event-driven**, runs **privileged** (for us in **S-mode**),
  and is the **only** instance with direct hardware access.
- User and kernel space are **hardware-separated**; the only legal transition is the
  **system call** (`ecall`) or a **trap/interrupt** — exactly the mechanics from
  Chapter 10 and V5.
- There are **three kinds of address** (virtual-kernel, physical, `__user`); each has its own
  translation tools. Physical device addresses like `0x02000008` need in the kernel
  **`ioremap`**, not a bare pointer.
- **No libc:** `printk` instead of `printf`, `kmalloc` instead of `malloc`, negative
  **error codes** instead of `errno`.
- The idioms **`list_head`**, the **error-code convention**, and **`container_of`** appear
  in every driver.

With this foundation we build in **KP2** the first module of our own (hello and
counter example, module parameters, host and cross build), in **KP3** a real
character device `/dev`, and in **KP4** a hardware-near driver for our
memory-mapped peripherals.
