# KT24 – How the MMU Makes Linux Possible

Our NPU also runs bare-metal – but the real appeal is using it *under Linux*
([T6](T6-modell-aufs-board.md), `/dev/mem`). Linux in turn exists only because the
core has an **MMU**. This appendix explains why virtual memory is the prerequisite for
an operating system – and what Sv32 ([T3.9](T3-prozessor-architektur.md)) delivers for it.

## KT24.1 – The problem without an MMU

Without memory management all programs see the **same** physical addresses. From that it follows:

- A program can (accidentally or maliciously) overwrite the memory of another.
- Two programs cannot both have "their" address `0x1000`.
- The kernel has no protection against applications.

A multi-process operating system like Linux cannot be built that way. The MMU solves this through
**virtual memory**: each process gets its *own* address space, which is only mapped onto real
physical memory through translation.

## KT24.2 – Virtual vs. physical

```mermaid
flowchart LR
  subgraph P1["Process A (own address space)"]
    VA1["virtual 0x1000"]
  end
  subgraph P2["Process B (own address space)"]
    VA2["virtual 0x1000"]
  end
  VA1 -->|MMU/satp_A| PA1["physical 0x8020_0000"]
  VA2 -->|MMU/satp_B| PA2["physical 0x8041_0000"]
```

Both processes use "address `0x1000`", but the MMU maps them via **different
page tables** (different `satp`) onto **different** physical memory. They cannot
get in each other's way – that is **isolation**.

## KT24.3 – The page-table switch on a context switch

When Linux switches from process A to B, it simply loads a different `satp` (the root of
B's page table). From the next instruction on, the MMU translates through B's tables – B's address space
is active. The TLB ([T3.2](T3-prozessor-architektur.md)) is (partly) flushed in the process, so that
no old translations from A remain. Thus the illusion arises that each process has
the computer to itself.

## KT24.4 – Page rights and protection

Each page-table entry (PTE) carries, besides the physical address, **rights bits**:

| Bit | Meaning |
|---|---|
| `V` | valid (entry usable) |
| `R`/`W`/`X` | readable / writable / executable |
| `U` | accessible in user mode |
| `A`/`D` | accessed / dirty (for paging) |

If a program tries to access a page without the matching right (e.g. writing into read-only
code), the MMU raises a **page fault** – a precise exception
([T3.8](T3-prozessor-architektur.md)) that the kernel handles. This is the mechanism behind
"segmentation fault" and behind the reloading of swapped-out pages.

## KT24.5 – Demand paging and `mmap`

The MMU makes it possible to set up pages **only on demand**. An `mmap` first lays down only an
entry "this virtual region belongs to file X"; only on the first access does a
page fault load the real data. It is exactly this `mmap` mechanism that makes the NPU
visible under Linux:

```c
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
```

Here the **physical** MMIO region of the NPU (`0x0200E000`) is mapped into the virtual address space of the
program. The MMU then translates the driver's accesses onto the real
NPU registers. Without the MMU there would be no such clean "map peripherals into the process".

## KT24.6 – Why Sv32 is enough for this project

Sv32 addresses 4 GiB virtually with 4-KiB pages (and 4-MiB superpages), two-level
([T3.9](T3-prozessor-architektur.md)). Our board has 8 MiB SDRAM – so Sv32 is more than
enough. Larger systems use Sv39/Sv48 (more levels, more address space), but for a
32-bit Linux computer with a few MiB of RAM, Sv32 is the fitting, lean choice. More levels
would only have brought more logic and slower walks, without benefit.

> 🦣 **The lesson of this appendix.** The MMU is not an accessory, but the foundation of an
> operating system: it gives each process an isolated address space, protects memory via
> rights bits and makes it possible to map peripherals (like the NPU) cleanly via `mmap`. Without it
> there would be no Linux on the board – and thus no "NPU under Linux".
