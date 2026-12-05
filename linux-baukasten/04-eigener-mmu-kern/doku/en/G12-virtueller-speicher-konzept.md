# G12 – Virtual Memory: the Concept

Up to this point our processor knew only **one kind of address**: if a program
wanted to read the data word at address `0x8000_1000`, that access went
exactly to the memory cell `0x8000_1000` in the real RAM. Address = location. That is
simple, honest – and completely untenable for an operating system like Linux.

This chapter explains *why* a modern computer inserts a translation layer
between what a program takes to be its address and where the byte really lives:
**virtual memory**. We stay at the **concept level** here –
it is about the motivation and the big ideas. *How* our core implements this concretely in
hardware (the **Sv32** translation scheme, the page-table walker, the
PTE bits) is in [Chapter 11](11-mmu-sv32.md); a complete example translation
with real hex numbers is worked through in [Deep Dive V2](V2-mmu-walk-beispiel.md), and
the corresponding Verilog code is dissected in [K4](K4-code-mmu.md). This chapter builds
the *foundation* on which those three stand.

As always we stay honest: our RISC-V has a real, working MMU –
but a deliberately simplified one (no TLB). That is exactly what lets us show what the
concept is at its core and what is pure optimization.

## G12.1 The Basic Problem: Addresses Are Scarce and Dangerous

Imagine an operating system that runs several programs at the same time –
a web server, a text editor, the shell. All of them were translated by a compiler
and linker ([G8](G8-compiler-linker.md)), and each linker had to
decide *at which address* the code and data are placed. Without further
precautions, three tangible problems arise immediately:

| Problem | Concretely | Consequence without a solution |
|---------|---------|-------------------|
| **Collision** | Two programs both want to live at `0x1_0000` | Only one fits; the linker would have to place *every* program at a different fixed address |
| **No protection** | Program A knows the address of program B | A can overwrite B (or the kernel) – deliberately or through a bug |
| **Fragmentation** | Free RAM is scattered in many small holes | A large, contiguous program does not fit, even though enough is free overall |

All three disappear with a single idea: **decouple the address the
program sees from the place where the byte really lives.** The program computes
with *virtual* addresses; the hardware translates them into *physical* ones on access.

💡 **Core idea.** Virtual memory is an **indirection** – a
translation layer. Just as a pointer in C is not the value but points to it,
a virtual address is not the memory location but a specification
that must first be *looked up*. Almost every hard problem in computer science can be
solved with one more level of indirection – this is one of the nicest
examples of it.

## G12.2 The Three Motives in Detail

The literature names three reasons for virtual memory. They overlap, but
it is worth looking at them separately – each solves one of the problems from G12.1.

### Motive 1 – Isolation (Protection)

Every process gets its **own** set of translations. What does not appear in the mapping
of process A, A simply **cannot address** – there is no way for it
to point there. The kernel and the other processes are thereby
invisible and untouchable. A programming error in A (a wild pointer)
can no longer corrupt B; it only hits A itself, and the OS catches the error
cleanly (see G12.7, *page fault*).

⚠️ **Why this is not a nicety but a must.** Without isolation there is no
security boundary between programs. Any process could read passwords from another's
memory or manipulate the kernel. Multi-user and
multi-process operation – the essence of Linux – is unthinkable without this boundary.

### Motive 2 – Abstraction (Own, Contiguous Address Space)

Every process sees its **own, large, contiguous** address space that starts at
0 and (at 32 bits) extends to `0xFFFF_FFFF` – as if the whole
machine belonged to it alone. The compiler and linker can therefore place *every* program at the same
fixed virtual address; the collision problem from G12.1 disappears, because
A's virtual `0x1_0000` and B's virtual `0x1_0000` point to
**different** physical pages.

The physical RAM may be fragmented arbitrarily. The mapping stitches the
scattered physical pages together into a smooth virtual band – the process
notices nothing of the holes.

### Motive 3 – Management (Paging, More "Memory" than Physically Present)

Since every access runs through the translation layer anyway, the OS can mark individual
virtual pages as "currently not in RAM". If the process accesses one,
the hardware reports a **page fault**, and the OS fetches the page from
disk/SSD (**paging** / swapping). That way the sum of all virtual
address spaces can be **larger** than the physical RAM – rarely used pages sit
swapped out. The same principle makes it possible to map a file directly into the address space
(`mmap`) or to **share** pages between processes (shared memory,
a shared library only once in RAM).

📐 **Rule of thumb.** *Isolation* protects processes **from each other**, *abstraction* gives
each the **illusion** of being alone, *management* lets the OS **freely allocate** the physical RAM
behind that illusion.

## G12.3 Virtual and Physical Address – the MMU as Translator

Keeping the two kinds of address cleanly apart is half the way to understanding:

| Term | Who uses it | What it designates |
|---------|-----------------|--------------------|
| **Virtual address (VA)** | the running program, the compiler, the linker | an address *in the process's address space* – an abstraction |
| **Physical address (PA)** | the memory bus, the BRAM/SDRAM | the *real* location of a memory cell on the chip/board |

Between the two sits the **MMU** (memory management unit) – a hardware unit
in the processor that, on **every** memory access, translates the virtual address into a
physical one *before* it goes onto the memory bus.

```mermaid
graph LR
  CPU["CPU / program<br/>computes with VA"] -->|"virtual address<br/>e.g. 0x4000_1234"| MMU["MMU<br/>(translator)"]
  SATP["satp register<br/>points to the<br/>page tables"] -.controls.-> MMU
  MMU -->|"physical address<br/>e.g. 0x0013_7234"| RAM["physical memory<br/>BRAM / SDRAM"]
  MMU -.->|"no valid<br/>translation"| FAULT["page fault<br/>→ operating system"]
```

Crucially: the translation happens **in hardware** and **on every access** –
transparent to the program. The program does not even "know" that it is using virtual
addresses; it simply computes with addresses, and the MMU bends them in the
background to the physical locations. Which **register** tells the MMU *where* the
translation tables are (`satp`) and when translation happens at all is a matter of the
implementation – see [Chapter 11](11-mmu-sv32.md).

## G12.4 Why Pages? Blocks Instead of Individual Bytes

Couldn't you simply note, for every virtual address individually, where its byte
lives? In theory yes – in practice the translation table would then be **exactly as large
as the memory itself** (one entry per byte). That is obviously nonsense.

The solution: you translate not bytes but **pages** – equally sized
blocks, typically **4 KB**. Only the upper half of the address (the **page number**)
is translated; the lower half (the **offset** within the page) stays
unchanged.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 620 220" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="310" y="24" text-anchor="middle" fill="#10233f">virtual address (32 bits)</text>

  <rect x="60" y="34" width="330" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="225" y="54" text-anchor="middle" fill="#10233f">page number</text>
  <text x="225" y="70" text-anchor="middle" fill="#b23b3b" font-size="10">is TRANSLATED</text>

  <rect x="390" y="34" width="170" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="475" y="54" text-anchor="middle" fill="#10233f">offset</text>
  <text x="475" y="70" text-anchor="middle" fill="#2e7d32" font-size="10">stays the same</text>

  <line x1="225" y1="78" x2="225" y2="146" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="220,146 230,146 225,156" fill="#b23b3b"/>
  <text x="235" y="116" fill="#b23b3b" font-size="10">table</text>
  <line x1="475" y1="78" x2="475" y2="146" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="470,146 480,146 475,156" fill="#2e7d32"/>
  <text x="485" y="116" fill="#2e7d32" font-size="10">1:1</text>

  <rect x="60" y="156" width="330" height="44" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="225" y="182" text-anchor="middle" fill="#10233f">physical page number</text>
  <rect x="390" y="156" width="170" height="44" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="475" y="182" text-anchor="middle" fill="#10233f">offset</text>

  <text x="310" y="214" text-anchor="middle" fill="#10233f">physical address</text>
</svg>

With a 4 KB page the offset is 12 bits wide (2¹² = 4096). Everything that lies within
the same page shares **one** translation. That has two big advantages:

- **The table shrinks dramatically.** Instead of one entry per byte, one
  per 4096 bytes suffices – a factor of 4096 less bookkeeping.
- **Locality is rewarded.** Programs mostly access neighboring addresses
  ([G9](G9-speicherhierarchie-cache.md)). If these lie in the same page, they share
  the translation – that is what makes later acceleration (TLB, G12.8) effective in the first place.

🔧 **The page size is a compromise.** Large pages (e.g. 4 MB megapages) save
table entries and translation effort, but waste memory when a
process needs only a few bytes (internal fragmentation). Small pages are
fine-grained, but cost more table space. Sv32 therefore offers **both**: 4 KB pages
for the normal case and 4 MB megapages for large, contiguous regions such as the
kernel itself ([Chapter 11](11-mmu-sv32.md)).

## G12.5 Page Tables – the VA → PA Mapping

The assignment "virtual page → physical page + permissions" is stored in a data structure
in RAM: the **page table**. At first you can picture it as a big
reference book:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="90" y="100" text-anchor="middle" fill="#10233f" font-size="11">virtual</text>
  <text x="90" y="116" text-anchor="middle" fill="#10233f" font-size="11">page number</text>
  <line x1="150" y1="108" x2="196" y2="108" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="196,103 208,108 196,113" fill="#3a5a8c"/>

  <text x="340" y="22" text-anchor="middle" fill="#10233f" font-size="11">page table</text>
  <rect x="210" y="30" width="260" height="150" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="210" y1="60" x2="470" y2="60" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="90" x2="470" y2="90" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="120" x2="470" y2="120" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="210" y1="150" x2="470" y2="150" stroke="#3a5a8c" stroke-width="1"/>
  <line x1="260" y1="30" x2="260" y2="180" stroke="#3a5a8c" stroke-width="1"/>
  <text x="235" y="50" text-anchor="middle" fill="#10233f">#0</text>
  <text x="365" y="50" text-anchor="middle" fill="#10233f">phys #42, RW</text>
  <text x="235" y="80" text-anchor="middle" fill="#10233f">#1</text>
  <text x="365" y="80" text-anchor="middle" fill="#b23b3b">(invalid)</text>
  <text x="235" y="110" text-anchor="middle" fill="#10233f">#2</text>
  <text x="365" y="110" text-anchor="middle" fill="#10233f">phys #7, R-X</text>
  <text x="235" y="140" text-anchor="middle" fill="#10233f">...</text>
  <text x="365" y="140" text-anchor="middle" fill="#10233f">...</text>
  <text x="235" y="170" text-anchor="middle" fill="#10233f">#N</text>
  <text x="365" y="170" text-anchor="middle" fill="#10233f">phys #99, RW-</text>

  <line x1="470" y1="44" x2="540" y2="44" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="540,39 552,44 540,49" fill="#2e7d32"/>
  <text x="556" y="48" fill="#2e7d32" font-size="11">phys. page</text>
  <line x1="470" y1="80" x2="540" y2="80" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="540,75 552,80 540,85" fill="#b23b3b"/>
  <text x="556" y="84" fill="#b23b3b" font-size="11">page fault</text>
</svg>

Every process has its **own** page table. On a process switch the OS
simply loads a different table pointer – and the CPU instantly sees a completely different
address space. That is the technical core of *isolation* and *abstraction*.

### Why Not a Single Flat Giant Table?

A naive, flat table would have **one entry per virtual page** – with a 32-bit
address space and 4 KB pages that is 2²⁰ = **well over a million entries per process**,
each 4 bytes: **4 MB of table for every process**, even if it uses only a few
kilobytes. That is wasteful, because the vast majority of virtual pages are
unused in any real process.

The solution is a **multi-level (hierarchical)** table: a tree of small
tables. The top level has only a few entries; only where pages are really in use
is a table of the next level created. Huge empty holes in the
address space then cost **no** table space at all – the corresponding pointer in the
upper level simply says "invalid".

```mermaid
graph TD
  subgraph "flat (naive)"
    FLAT["ONE table with<br/>~1 million entries<br/>= 4 MB per process<br/>mostly empty"]
  end
  subgraph "multi-level (Sv32)"
    ROOT["root table<br/>1024 entries"]
    ROOT -->|in use| T1["2nd table<br/>1024 entries"]
    ROOT -->|in use| T2["2nd table<br/>1024 entries"]
    ROOT -.->|empty / invalid:<br/>costs nothing| X["(no table)"]
    T1 --> P1["phys. pages"]
    T2 --> P2["phys. pages"]
  end
```

This is exactly how our core works: **Sv32** is a **two-level** table with 1024
entries per level, 4 KB pages and 4 MB megapages. The path through these two levels
is called the **page-table walk**; how the hardware traverses it step by step
is shown in [Chapter 11](11-mmu-sv32.md), the complete worked calculation with hex numbers
is in [Deep Dive V2](V2-mmu-walk-beispiel.md), and the Verilog walker is dissected in
[K4](K4-code-mmu.md). Here the idea suffices: **a tree instead of a flat list, so that empty
address spaces cost nothing.**

## G12.6 Protection Bits – Who May Do What with a Page?

A translation says not only *where* a virtual page points, but also what is
**permitted** with it. Every table entry carries **permission bits** for this. Conceptually
these are two groups:

| Group | Bits | Question they answer |
|--------|------|-----------------------------|
| **Access type** | R / W / X | May the page be **read**, **written**, **executed**? |
| **Privilege** | U (user) / S (supervisor) | May the **unprivileged** user mode access it – or only the kernel? |

This lets the security rules of a modern system be built straight into the
translation:

- **Code** is mapped as `R-X`: readable and executable, but **not**
  writable. A program therefore cannot overwrite its own code by accident (or
  through an attack).
- **Data/stack** are mapped as `RW-`: readable and writable, but **not**
  executable. Data that an attacker injects cannot be started as code
  (W^X – "write XOR execute").
- **Kernel pages** have no `U` bit: a user process cannot touch them,
  even though they exist in *its* virtual address space.

💡 **The same physical byte, different permissions.** Because the permissions live in the
*mapping*, the same physical page can be writable in process A and only readable in
process B. That is the basis of tricks like **copy-on-write**
(see G12.9): after a `fork`, parent and child share the same physical
pages *read-only*; only whoever wants to write gets a copy of their own.

The concrete PTE flags of our core (V/R/W/X/U/A/D) and how the hardware checks them
are in [Chapter 11](11-mmu-sv32.md).

## G12.7 The Page Fault – When Translation Fails

What happens when the MMU finds **no valid** translation for a virtual address –
or the translation found **forbids** the requested access type?
Then the hardware cannot carry out the access. It aborts it and raises an
**exception**: the **page fault**. This is a special form of
trap ([Chapter 10](10-privilegien-csr-traps.md)): the CPU jumps into the operating system
and hands it the faulting address and the reason.

```mermaid
graph TD
  ACC["program accesses a<br/>virtual address"] --> MMU{"MMU translates:<br/>entry valid?<br/>permissions fit?"}
  MMU -->|yes| OK["access goes through<br/>→ physical address"]
  MMU -->|no| PF["page fault (trap)<br/>→ off to the operating system"]
  PF --> OS{"OS decides:<br/>what is the reason?"}
  OS -->|"legitimate: page was<br/>merely swapped out"| LOAD["fetch page from disk,<br/>update table,<br/>RETRY the access"]
  OS -->|"legitimate: copy-on-write"| COW["make own copy,<br/>switch to RW,<br/>RETRY the access"]
  OS -->|"illegal: real<br/>access violation"| KILL["terminate process<br/>(segmentation fault)"]
```

The twist: a page fault is **not** necessarily an error in the literal sense.
It is a **call for help to the OS**, which can have very different causes:

- **Page swapped out.** The page exists but currently sits on disk. The
  OS loads it, enters it into the table and lets the access be *retried* –
  the program notices only a small delay. (That is *management* / paging from
  G12.2.)
- **Copy-on-write / lazy allocation.** The OS had deliberately not yet really created the page
  and now does so "at the last second".
- **Real access violation.** The program points to an address that does not
  belong to it, or wants to write to a read-only page (the classic
  **null pointer** or a stray pointer). Then there is no legitimate reaction –
  the OS terminates the process (under Linux: *segmentation fault*, signal `SIGSEGV`).

⚠️ **This is exactly where "hardware protects" becomes a useful system.** The MMU detects
the violation, but *what happens next* is decided solely by the software in the OS.
The page fault is the **interface** at which hardware and operating system
cooperate. Without it there would be no paging, no `mmap`, no copy-on-write – and
no clean segfault instead of silent data salad. Which error codes and
CSRs our core sets in the process (`scause` 12/13/15, `stval`) is described in
[Chapter 11](11-mmu-sv32.md).

## G12.8 The TLB – Translation Accelerator (Which We Leave Out)

Translation has a price: to resolve a single virtual address, the MMU must
walk the tables in RAM – with Sv32 that means **two additional
memory reads** (root table, then second table) *before* the actual
access even takes place. One `lw` thus becomes three memory accesses. That
is expensive, especially without a cache ([G9](G9-speicherhierarchie-cache.md)).

Real processors solve this with a **TLB** (translation lookaside buffer) – a
small, very fast buffer **inside the processor** that remembers the most recently used
translations:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="70" y="52" text-anchor="middle" fill="#10233f" font-size="11">virtual</text>
  <text x="70" y="68" text-anchor="middle" fill="#10233f" font-size="11">page</text>
  <line x1="120" y1="60" x2="166" y2="60" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="166,55 178,60 166,65" fill="#3a5a8c"/>

  <text x="300" y="22" text-anchor="middle" fill="#10233f" font-size="11">TLB (inside the processor)</text>
  <rect x="180" y="30" width="240" height="64" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="180" y1="62" x2="420" y2="62" stroke="#3a5a8c" stroke-width="1"/>
  <text x="300" y="51" text-anchor="middle" fill="#10233f">virt #42 &#8594; phys #99 (RW)</text>
  <text x="300" y="83" text-anchor="middle" fill="#10233f">virt #7 &#8594; phys #13 (R-X)</text>

  <line x1="420" y1="51" x2="470" y2="51" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="470,46 482,51 470,56" fill="#2e7d32"/>
  <text x="486" y="48" fill="#2e7d32" font-size="10">Hit:</text>
  <text x="486" y="62" fill="#2e7d32" font-size="10">done in 1 cycle</text>

  <line x1="300" y1="94" x2="300" y2="134" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="295,134 305,134 300,144" fill="#b23b3b"/>
  <text x="310" y="118" fill="#b23b3b" font-size="10">no hit (miss)</text>

  <rect x="170" y="144" width="300" height="46" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="320" y="164" text-anchor="middle" fill="#10233f" font-size="11">full page-table walk in RAM</text>
  <text x="320" y="181" text-anchor="middle" fill="#10233f" font-size="11">(2 extra accesses) &#8594; result into the TLB</text>
</svg>

Because programs, thanks to **locality** ([G9](G9-speicherhierarchie-cache.md)), keep
accessing the same pages, the TLB is almost always a hit – the expensive
walk is then skipped entirely. For translation, the TLB is thus what the cache is for
data access.

🔧 **Project note (real): our core has NO TLB.** Every translated address runs
through the RAM as a **full page-table walk** – anew each time, with no
buffer. That is noticeably slower, but:

- It is **simpler** and easier to verify – a TLB would have to be flushed correctly on every
  change to the page tables (`sfence.vma`), a classic
  source of bugs.
- It is **functionally completely correct**: every access yields the right
  physical address, just more slowly.
- For our **learning goal** and the modest **27 MHz** of our FPGA core, that is
  perfectly fine. We want to show *that* and *how* virtual memory
  works – not set a record.

A TLB would be the most obvious later optimization – the biggest single lever to speed up,
say, the Linux boot. It is deliberately parked in the outlook
([Chapter 21](21-debugging-ausblick.md)), not forgotten.

## G12.9 Why Linux Absolutely Needs an MMU

Some small operating systems (and our mini kernel from [K12](K12-code-minikernel.md))
run without virtual memory entirely – directly on physical addresses. That works as long as
you run only **one** task or completely trusted code. A full-fledged
**Linux**, on the other hand, *depends* on the MMU – three of its
basic mechanisms cannot be implemented without it:

| Linux mechanism | Needs from the MMU | Without MMU |
|-------------------|---------------------|----------|
| **Process isolation** | separate address spaces + protection bits | one bug in one program takes down the whole system |
| **`fork()`** | per-process tables, copy-on-write | no cheap duplication of a process possible |
| **`mmap()`** | bring pages in on access (demand paging) | no file- or demand-driven mapping |

- **Process isolation** is the basis of the multi-user system (G12.2, motive 1).
  Without the separation enforced by page tables there would be no boundary between
  processes and no security.
- **`fork()`** creates a new process as a copy of the old one. Thanks to **copy-on-write**
  (G12.6), nothing is copied at first – parent and child share the physical
  pages read-only, and only on the first write access does a page fault (G12.7)
  create a private copy. Without an MMU and permission bits this trick is impossible.
- **`mmap()`** maps files or fresh memory into the address space without
  loading them immediately – the pages arrive only when they are really accessed (demand
  paging, G12.2 motive 3). The whole concept lives off the page fault as its trigger.

That is why the RISC-V specification demands a translation scheme like **Sv32** for a
Linux-capable core, and why the MMU (milestone M5) was the
technical high point of our processor. Which **further** building blocks Linux demands beyond the
MMU – privileged modes, timer, interrupts – is covered by
[Chapter 18 – Linux Requirements](18-linux-anforderungen.md) in Part IV.

## G12.10 Two Processes, One RAM – the Big Picture

Let us put it all together. Two processes run at the same time. Both use *the same*
virtual address `0x1_0000` – and both mean something completely different by it, because
each has its own page table. The MMU bends their accesses to different
physical pages. They share only a single page (a shared library)
physically – and even there with read-only permissions.

```mermaid
graph TD
  subgraph "Process A (own address space)"
    VA1["VA 0x01_0000 (code)"]
    VA2["VA 0x40_0000 (data)"]
    VA3["VA 0x70_0000 (libc)"]
  end
  subgraph "Process B (own address space)"
    VB1["VA 0x01_0000 (code)"]
    VB2["VA 0x40_0000 (data)"]
    VB3["VA 0x70_0000 (libc)"]
  end
  MMU["MMU + a separate<br/>page table per process"]
  VA1 --> MMU
  VA2 --> MMU
  VA3 --> MMU
  VB1 --> MMU
  VB2 --> MMU
  VB3 --> MMU
  subgraph "physical RAM (ONE, shared)"
    PA1["phys. page #12<br/>A code"]
    PA2["phys. page #55<br/>A data"]
    PB1["phys. page #30<br/>B code"]
    PB2["phys. page #71<br/>B data"]
    SHARED["phys. page #99<br/>libc (shared, R-X)"]
  end
  MMU -->|A| PA1
  MMU -->|A| PA2
  MMU -->|B| PB1
  MMU -->|B| PB2
  MMU -->|A reads| SHARED
  MMU -->|B reads| SHARED
```

All the key statements of the chapter can be read off this picture:

- **Same VA, different PA** (A and B with `0x01_0000`) → *abstraction*: each
  believes it is alone.
- **A cannot address B**, because A's table has no entry for B's pages
  → *isolation*.
- **One physical page, used by both** (the `libc`) → *management*: the RAM
  is shared efficiently, and read-only, so that neither disturbs the other.

## G12.11 Summary

- **Virtual memory** separates the address a program sees (**virtual**)
  from the real memory location (**physical**). In between, the **MMU** translates – on every
  access, in hardware.
- Three motives: **isolation** (protecting processes from each other), **abstraction** (each
  process sees its own, contiguous address space), **management** (paging,
  sharing, more "memory" than physically present).
- Translation happens in **pages** (blocks, 4 KB for us), not bytes – otherwise the
  table would be as large as the memory. **Page tables** map virtual to physical
  pages; they are **multi-level** (a tree) so that empty address spaces cost nothing.
- **Protection bits** (R/W/X, user/supervisor) govern who may do what with a page. If
  something does not fit, there is a **page fault** – a trap the OS
  reacts to: load the page, resolve copy-on-write, or terminate the process.
- A **TLB** would cache translations; our core has **none** – every access is
  a full walk. Fine for the learning goal and 27 MHz, noted as an optimization.
- **Linux absolutely needs the MMU** – for process isolation, `fork` (copy-on-write)
  and `mmap`. That is why it was the technical high point of our core.
- The **implementation** is next door: translation scheme and walker in
  [Chapter 11](11-mmu-sv32.md), a complete example translation in
  [Deep Dive V2](V2-mmu-walk-beispiel.md), the Verilog code in [K4](K4-code-mmu.md).

---

*This chapter supplies the concept level; for the hardware implementation, continue with
[Chapter 11 – The Sv32 MMU](11-mmu-sv32.md).*
