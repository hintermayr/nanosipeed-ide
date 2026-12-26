# Deep Dive V2 – Sv32 translation step by step

In [Chapter 11](11-mmu-sv32.md) we got to know the MMU in principle. Here
we work through a **complete translation with real hex numbers** – that way you see
exactly how a virtual address becomes a physical one.

## V2.1 The scenario

We want to translate the virtual address **`0x4000_1234`** in S-mode to a physical
address. For this we build page tables that map this address onto the
physical page **`0x0013_7000`** (a 4 KB page, readable/writable).

## V2.2 Step 0 – splitting the virtual address

Sv32 splits the 32-bit address into VPN[1], VPN[0] and offset ([Chapter 11](11-mmu-sv32.md)):

```
   0x4000_1234 = 0100 0000 0000 0000 0001 0010 0011 0100
                 └──── VPN[1] ────┘└──── VPN[0] ───┘└─ Offset ─┘
                   Bits 31..22        Bits 21..12     Bits 11..0
```

Let's compute the fields:
- **VPN[1]** = bits [31:22] = `0x4000_1234 >> 22` = `0x100` = **256**
- **VPN[0]** = bits [21:12] = `(0x4000_1234 >> 12) & 0x3FF` = `0x001` = **1**
- **Offset** = bits [11:0] = `0x234` = **564**

Note: the **offset (0x234)** is *not* translated – it stays the same at the end.

## V2.3 Step 1 – satp points to the root table

The CSR `satp` contains the mode (1 = Sv32 on) and the physical page number (PPN)
of the root table. Let's assume the root table sits physically at
**`0x0010_0000`**. Then:
```
   satp = (1 << 31) | (0x00100000 >> 12)
        = 0x80000000 | 0x00000100
        = 0x8000_0100
```
The MMU recovers the root table base from `satp`: `0x100 << 12 = 0x0010_0000`.

## V2.4 Step 2 – reading the root entry (VPN[1]=256)

The MMU reads the entry at index **256** of the root table. Each entry is
4 bytes in size:
```
   Adresse des Eintrags = Wurzelbasis + VPN[1] * 4
                        = 0x0010_0000 + 256 * 4
                        = 0x0010_0000 + 0x400
                        = 0x0010_0400
```
There (as set up in our example) stands a **pointer** to the second table,
which sits physically at `0x0010_1000`:
```
   PTE = (0x00101000 >> 12) << 10 | V
       = 0x101 << 10 | 1
       = 0x0004_0401
```
The MMU checks: V=1 (valid) ✓, R=W=X=0 → it is a **pointer**, not a leaf. So
on to the next level. Next table: `(0x00040401 >> 10) << 12 = 0x0010_1000`.

## V2.5 Step 3 – reading the leaf entry (VPN[0]=1)

Now the MMU reads index **1** of the second table:
```
   Adresse = 0x0010_1000 + 1 * 4 = 0x0010_1004
```
There stands a **leaf** that points to the physical page `0x0013_7000`,
with rights R+W+A+D:
```
   PTE = (0x00137000 >> 12) << 10 | (V|R|W|A|D)
       = 0x137 << 10 | (1|2|4|64|128)
       = 0x4DC00 | 0xC7
       = 0x0004_DCC7
```
The MMU checks:
- **V=1** ✓ valid,
- at least one of R/W/X set (R=1, W=1) → it is a **leaf**,
- the **rights** fit a read/write access in S-mode ✓,
- **A=1** (Accessed) already set → no write-back needed.

The physical page number: `(0x0004DCC7 >> 10) = 0x137` → physical page
`0x137 << 12 = 0x0013_7000`.

## V2.6 Step 4 – assembling the physical address

Now the MMU combines the physical page with the **unchanged offset**:
```
   physische Adresse = (physische Seite) | Offset
                     = 0x0013_7000 | 0x234
                     = 0x0013_7234
```

**Result:** The virtual address `0x4000_1234` translates to physical
`0x0013_7234`. It is exactly this physical address that the CPU then places on the memory bus.

📐 **Diagram – the whole walk at a glance:**

```
   VA 0x4000_1234
     │ VPN[1]=256          VPN[0]=1           Offset=0x234
     ▼                                            │
   satp → Wurzel @0x100000                        │
     │ [256]*4 = +0x400                            │
     ▼                                            │
   Zeiger → 2.Tabelle @0x101000                    │
     │ [1]*4 = +0x004                              │
     ▼                                            │
   Blatt → phys. Seite 0x137000 ──────────────────┤
                                                   ▼
                        physische Adresse: 0x137000 | 0x234 = 0x0013_7234
```

## V2.7 What happens on an error

Were something wrong at any point, there would be a **page fault**
([Chapter 11](11-mmu-sv32.md)):
- **V=0** in an entry → page fault (invalid).
- Access type does not match R/W/X → page fault (e.g. writing to R-only = code 15).
- **U/privilege** does not match → page fault.

The error code (12 Fetch / 13 Load / 15 Store) ends up in `scause`, the faulting address
(`0x4000_1234`) in `stval`. The kernel (S-mode) receives the fault and decides:
real access violation (kill the program) or a reloadable page (page it in).

## V2.8 The megapage shortcut

Had the **root entry** already been a leaf (R/W/X set instead of a pointer),
the MMU would have mapped a **4 MB megapage** directly – without a second table. Then
the physical address would consist of the megapage base plus the lower **22 bits**
of the virtual address (VPN[0]+offset). The kernel saves megapages for large,
contiguous regions (e.g. the kernel itself) – fewer tables, less
walk effort.

## V2.9 Why this is slow (and what a TLB would bring)

For *every* memory access our MMU redoes this walk: two additional
memory reads (root + leaf), plus possibly A/D write-back. A single
`lw` thus becomes three memory accesses. A **TLB** ([Chapter 11](11-mmu-sv32.md))
would cache the most recent translations – for repeated accesses to the same
page the walk would be skipped entirely. This is the biggest lever to
speed up the Linux boot.

## V2.10 Summary

- The VA is split into **VPN[1], VPN[0], offset** (10/10/12 bits).
- Starting from `satp`, the MMU reads the **root entry** (index VPN[1]), follows
  the **pointer**, reads the **leaf entry** (index VPN[0]).
- The **physical address** = physical page from the leaf **|** unchanged
  offset. In the example: `0x4000_1234 → 0x0013_7234`.
- Error → **page fault** with code in `scause`, address in `stval`.
- **Megapages** (4 MB) shortcut to one level; a **TLB** would cache the walk.

---

*Continue with [Deep Dive V3 – SDRAM timing in detail](V3-sdram-timing.md).*
