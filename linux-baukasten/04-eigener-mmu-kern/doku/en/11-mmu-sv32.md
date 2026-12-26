# Chapter 11 – The Sv32 MMU: Virtual Memory (M5)

Milestone M5 is technically the high point of the processor: the **Memory Management
Unit (MMU)** with **Sv32** translation. File: `rv32ima_mmu_core.v` – the
most complete core. Here every process gets its own, protected
address space. Without it, no "real" Linux.

## 11.1 Why virtual memory?

So far addresses were *physical*: address 0x1000 = memory cell 0x1000. For an
operating system that is untenable, because:
- **Protection:** process A must not write into the memory of process B or of the kernel.
- **Isolation:** each process should believe it has the entire address space to
  itself (simpler programming, loading at a fixed address).
- **Flexibility:** physical memory can be fragmented, the process still sees
  a contiguous region.

The solution: **virtual addresses** that the MMU translates into **physical** ones – for
*every* memory access, in hardware.

```
   Prozess sieht:        MMU übersetzt:        echter Speicher:
   virtuelle Adresse ──► [Seitentabellen] ──► physische Adresse
   0x0040_0000                                0x8013_7000  (irgendwo)
```

The decisive trick: because the translation runs via **tables in RAM**, the
operating system can keep a *separate* set of tables for each process. Switching
the process is then just switching the table root pointer –
the same virtual pointer `0x0040_0000` lands somewhere else for process A than for
process B. This is the basis for real multitasking.

## 11.2 Sv32: pages and two-level tables

**Sv32** is RISC-V's 32-bit translation scheme. Basic idea: memory is
divided into **pages** of **4 KB** each. For each virtual page a
**page table** says which physical page it points to and with which
rights.

A virtual 32-bit address is decomposed like this:

```
   31          22 21          12 11             0
  ┌──────────────┬──────────────┬────────────────┐
  │  VPN[1] (10) │  VPN[0] (10) │  Offset (12)   │
  └──────────────┴──────────────┴────────────────┘
     Index in       Index in        Byte in der
     Wurzeltabelle  2. Tabelle       4-KB-Seite
```

- **Offset (12 bits):** the lower 12 bits – position *within* the 4 KB page.
  They are not translated (4 KB = 2¹²).
- **VPN[1] (10 bits):** index into the **root table** (1024 entries).
- **VPN[0] (10 bits):** index into the **second table**.

Two levels, 1024 entries each – hence "two-level". Why exactly two levels of
10 bits each? Each table is thereby exactly **1024 entries × 4 bytes = 4 KB** in size,
so it fits exactly into one page itself. That is no accident, but the design goal
of Sv32: tables and pages have the same granularity, the memory manager only needs to
know *one* block size.

**Two page sizes.** Sv32 can resolve a virtual address in two ways:
- a **4 KB page** via the full two-level walk (root table → 2nd table),
- a **4 MB megapage (superpage)** if the entry of the root table is already a
  **leaf**. Then VPN[0] and offset collapse into a joint 22-bit offset into
  the 4 MB page, and the 2nd table is omitted.

A 4 MB megapage must be physically **4 MB-aligned**: the lower PPN part
(`PPN[0]`) of the leaf entry must be 0, otherwise the superpage is "misaligned" and
the MMU reports a page fault. Megapages save table space and walk effort for
large, contiguous regions (such as the kernel itself).

## 11.3 The page table walker

The MMU "walks" down the tables (hence **walker**):

```mermaid
graph TD
  VA["virtual address"] --> R["satp → root table"]
  R --> E1["read entry[VPN1]"]
  E1 -->|Leaf?| L1["4 MB megapage → done"]
  E1 -->|Pointer| T2["2nd table"]
  T2 --> E2["read entry[VPN0]"]
  E2 -->|Leaf| L2["4 KB page → physical address"]
  E2 -->|invalid| F["page fault (Page Fault)"]
```

1. The CSR **`satp`** points to the root table (and switches the MMU on).
2. Read the entry at index `VPN[1]`.
3. If it is a **leaf**, it points directly to a **4 MB megapage** – done.
4. If it is a **pointer**, follow it to the 2nd table and read index `VPN[0]` there →
   a **4 KB page** → done.
5. If an entry is **invalid** or the **rights** do not match → **page fault**.

Important: these table read accesses are **physical** (the tables lie in
real RAM). The walker is completely in hardware – that is the core of M5.

## 11.4 The page walk in detail: where does each address come from?

The appeal of the walker is that every intermediate address arises from a fixed recipe:
**table base plus index times 4**. The following diagram shows the
complete data flow of a 4 KB translation – from the virtual address through the
two PTEs to the finished physical address:

```mermaid
flowchart LR
  VA["virtual address · VPN1 · VPN0 · Offset"] --> S["satp · MODE 1 · root PPN"]
  S --> B1["root table · base equals root PPN times 4096"]
  VA -->|VPN1 times 4 as byte index| B1
  B1 --> P1["PTE level 1 · pointer · R W X all 0"]
  P1 --> B2["second table · base equals PTE1 PPN times 4096"]
  VA -->|VPN0 times 4 as byte index| B2
  B2 --> P2["PTE level 2 · leaf · at least one R W X"]
  P2 --> PP["physical page · leaf PPN times 4096"]
  VA -->|Offset unchanged| PP
  PP --> PA["physical address · page plus offset"]
```

Two things can be seen here:
- The **virtual address feeds in three times**: VPN[1] selects the entry of the
  root table, VPN[0] the entry of the 2nd table, the offset passes through unchanged.
- From each PTE the **physical page number (PPN)** is read and multiplied by 4096
  (i.e. shifted 12 places to the left) in order to get the next base address.
  This is exactly what the macros `LEAF`/`PTR` from section 11.5 do –
  only read backwards.

## 11.5 The page table entry (PTE)

Each entry (Page Table Entry, 32 bit) contains the physical page number plus
**flag bits**. The full Sv32 layout:

```
   31                20 19        10 9   8 7 6 5 4 3 2 1 0
  ┌────────────────────┬────────────┬─────┬─┬─┬─┬─┬─┬─┬─┬─┐
  │     PPN[1] (12)     │  PPN[0](10)│ RSW │D│A│G│U│X│W│R│V│
  └────────────────────┴────────────┴─────┴─┴─┴─┴─┴─┴─┴─┴─┘
```

| Bit | Name | Meaning |
|-----|------|-----------|
| V | Valid | entry valid? |
| R/W/X | Read/Write/eXecute | read right / write right / execute right |
| U | User | may U-mode access? |
| G | Global | mapping valid in all address spaces (TLB hint only) |
| A | Accessed | has been accessed (set by HW) |
| D | Dirty | has been written (set by HW) |
| RSW | reserved for SW | freely usable by the software |
| PPN[1:0] | Physical Page Number | physical page number (22 bit, for the 34-bit physics of Sv32) |

A **leaf** has at least one of R/W/X set; a **pointer** has R=W=X=0
(and points with its PPN to the next table). In our code:
```verilog
`define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))   // Blatt: Seitennr + Flags
`define PTR(phys)     ((((phys)>>12)<<10) | V)       // Zeiger auf nächste Tabelle
```
You read the macros like this: `phys >> 12` throws away the 12-bit offset (the
page number remains), `<< 10` shifts it to its place starting at bit 10 in the PTE, and the flags
(`fl` or just `V`) go into the lower bits. Exactly this form is what the MMU expects
when reading back.

The CSR **`satp`** also has its own format that carries the same idea:
```
   31     30        22 21                          0
  ┌──┬──────────────┬──────────────────────────────┐
  │MD│  ASID (9)     │        Wurzel-PPN (22)        │
  └──┴──────────────┴──────────────────────────────┘
```
`MD` (MODE) = 1 switches Sv32 on, the **root PPN** points (times 4096) to the
root table. `ASID` (Address Space ID) remains unused in our core, but belongs
to the format.

## 11.6 A worked address example

Let us take the virtual address **`0x0040_1234`** and translate it by hand – exactly
as the hardware does. Assume a `satp` with MODE=1 whose root table lies
physically at **`0x8020_0000`**.

**Step 0 – build satp.** Root PPN = `0x8020_0000 >> 12 = 0x80200`. With
MODE bit 31 set: `satp = 0x8000_0000 | 0x0008_0200 = 0x8008_0200`.

**Step 1 – decompose the virtual address.** `0x0040_1234` into the three fields:

| Field | Calculation | Value |
|------|----------|------|
| VPN[1] | `(0x0040_1234 >> 22) & 0x3FF` | `0x001` (= 1) |
| VPN[0] | `(0x0040_1234 >> 12) & 0x3FF` | `0x001` (= 1) |
| Offset | `0x0040_1234 & 0xFFF` | `0x234` |

**Step 2 – read the entry of the root table.** Address = table base + VPN[1]·4
= `0x8020_0000 + 1·4 = 0x8020_0004`. There stands a **pointer** PTE that refers to the 2nd
table at physical `0x8020_1000`:
`PTR = (0x8020_1000 >> 12) << 10 | V = (0x80201 << 10) | 1 = 0x2008_0401`.
Because R=W=X=0, the MMU knows: not a leaf, so keep walking.

**Step 3 – read the entry of the 2nd table.** Address = `0x8020_1000 + 1·4 =
0x8020_1004`. There stands a **leaf** PTE to the physical page `0x8013_7000`,
with flags V+R+W+X+U+A+D (= `0xDF`):
`LEAF = (0x8013_7000 >> 12) << 10 | 0xDF = (0x80137 << 10) | 0xDF = 0x2004_DCDF`.
At least one R/W/X is set → this is the leaf we were looking for.

**Step 4 – assemble the physical address.** Page base = leaf PPN · 4096 =
`0x8013_7000`, plus the unchanged offset `0x234`:

```
   physische Adresse = 0x8013_7000 | 0x234 = 0x8013_7234
```

So the virtual `0x0040_1234` points to the physical `0x8013_7234`. In C you build
the two tables for this example like this (commented):
```c
// Zwei je 4 KB große, 4-KB-ausgerichtete Tabellen (im BSS, vorher genullt!)
static uint32_t root[1024] __attribute__((aligned(4096)));
static uint32_t l2  [1024] __attribute__((aligned(4096)));

#define V 0x001
#define LEAF(phys,fl) ((((phys)>>12)<<10) | (fl))   // Blatt
#define PTR(phys)     ((((phys)>>12)<<10) | V)       // Zeiger

void map_example(void) {
    // Wurzeltabelle[VPN1=1] zeigt auf die 2. Tabelle
    root[1] = PTR((uint32_t)l2);
    // 2. Tabelle[VPN0=1] ist ein Blatt auf 0x80137000, Rechte R+W+X+U, A+D
    l2[1]   = LEAF(0x80137000, V | 0x2 | 0x4 | 0x8 | 0x10 | 0x40 | 0x80);
    // satp auf die Wurzel setzen und Sv32 einschalten (MODE=1)
    uint32_t satp = (1u << 31) | (((uint32_t)root) >> 12);
    asm volatile("csrw satp, %0; sfence.vma" :: "r"(satp));
}
```

## 11.7 Permission checking, A/D bits and faults

On every access the MMU checks the rights according to the access type:
- **Fetch** needs `X`, **Load** needs `R` (or `X` with MXR), **Store** needs
  `W`.
- The `U` bit + the `SUM` switch govern whether S-mode may access U-pages.

The two `mstatus` switches in detail:
- **SUM** (permit Supervisor User Memory): if it is 0, S-mode may not access
  U-pages (U=1) at all – a protection against the kernel accidentally touching
  user memory. With SUM=1 it may (for real copies between kernel and
  user).
- **MXR** (Make eXecutable Readable): if it is 1, pure X-pages also count as
  readable – a load on an X-only page is then allowed.

If something does not match, a **page fault** arises with the right code and the
faulting address in `stval`:

| Access type | needs right | error code (exception) |
|-------------|---------------|------------------------|
| Instruction Fetch | `X` | **12** (Instruction Page Fault) |
| Load | `R` (or `X` with MXR) | **13** (Load Page Fault) |
| Store / AMO | `W` | **15** (Store/AMO Page Fault) |

In addition, on access the hardware sets the **A/D bits** (Accessed/Dirty) in the PTE:
`A` on the very first access, `D` additionally on the first *writing* access.
Linux uses them for swapping (which page has not been used for a long time, which must
be written back before being discarded). Our MMU **writes them back into the
PTE itself** – some implementations would instead throw a fault and let the
software set the bits; we take the direct path in hardware.

```mermaid
flowchart TB
  ZUG["access · type and virtual address"] --> WALK["walker runs · PTE found"]
  WALK -->|V equals 0| FAULT["page fault · code 12 or 13 or 15 · stval set"]
  WALK -->|V equals 1| RIGHTS["check rights · R W X and U with SUM and MXR"]
  RIGHTS -->|right missing| FAULT
  RIGHTS -->|right present| AD["set A · on store also set D"]
  AD --> OK["access allowed · physical address available"]
```

## 11.8 Translate only when it makes sense

The MMU is not always active:
```verilog
wire trans = csr_satp[31] && (priv != M);   // nur wenn satp.MODE=1 und nicht M-Mode
```
- `satp.MODE=1` switches Sv32 on (0 = "bare", no translation).
- In **M-mode** no translation applies (the firmware works physically).

So our SBI (M-mode) runs physically, while the Linux kernel (S-mode) works with
the MMU switched on and translating – exactly as intended.

## 11.9 No TLB – an honest simplification

Real MMUs cache translations in a **TLB** (Translation Lookaside Buffer),
so that not every access has to walk the tables. Our MMU has **no TLB**:
it walks the tables anew on *every* translated access. That is slower,
but simpler and correct. For a learning project the right choice; a TLB would be a
sensible later optimization ([Chapter 21](21-debugging-ausblick.md)).

A practical side effect: because there is no TLB, we hardly need to worry about its
invalidation. Linux calls `sfence.vma` after every table change
to discard old TLB entries – for us that is largely a no-op, because
no entry was ever cached. It stays correct nonetheless, just without
acceleration.

## 11.10 Verification: self-checking, 5/5

The test (`test_mmu.c`, `link_mmu.ld`) builds real page tables and checks in
S-mode:
- a **4 KB translation** (write via a virtual address, read back via the
  physical one – value matches),
- a **4 MB megapage** (identity mapping),
- a **store page fault** on a read-only page (cause 15 + `stval`),
- a **load page fault** on an unmapped page (cause 13 + `stval`).

⚠️ **Pitfall (real).** The page tables lie in the BSS. In simulation memory the
BSS is initially *undefined* (it is not in the `firmware.hex`). Solution: fill the tables
explicitly with 0 in `main()` before using them – otherwise the walker "reads"
random values.

🔧 **Practice:**
```bash
./sim_m5.sh      # erwartet: PASS 5/5
```

## 11.11 With this the ISA is Linux-complete

With M5 the core masters **RV32IMA + Zicsr + M/S/U + Sv32** – that is the
complete ISA that Linux demands. What is still missing now is no longer the
processor itself, but its **environment**: timer and interrupts (M6), memory
(M7), firmware (M8) and the assembly (M9).

## 11.12 Summary

- M5 brings the **Sv32 MMU**: virtual memory via **two-level
  page tables** (4 KB pages, 4 MB megapages).
- Each table is itself **4 KB** in size (1024 entries × 4 bytes) – tables and
  pages have the same granularity.
- A hardware **page table walker** translates every address: base + index·4,
  twice; **PTE flags** (V/R/W/X/U/G/A/D) control validity and rights.
- A **worked example** shows `0x0040_1234` → `0x8013_7234`.
- Permission violations → **page faults** (12/13/15) with `stval`; A/D bits are
  set; `SUM`/`MXR` refine the check.
- Translation happens only with `satp.MODE=1` and **not in M-mode**.
- **No TLB** (a deliberate simplification).
- Verified **self-checking: 5/5**. With this the **ISA is Linux-complete**.

---

*Continue with [Chapter 12 – CLINT & PLIC: Timer and Interrupts (M6)](12-clint-plic.md).*
