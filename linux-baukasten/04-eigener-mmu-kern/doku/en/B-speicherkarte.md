# Appendix B – Memory Card & Registers

All addresses and important register locations of the SoC in one place.

## B.1 Physical memory card

| Region | Address | Access | Description |
|---------|---------|---------|--------------|
| Boot BRAM | `0x0000_0000` … | R/W/X | on-chip RAM, the firmware runs here |
| GPIO/LEDs | `0x0200_0000` | R/W | lower 6 bits → LEDs (active-low) |
| UART send | `0x0200_0008` | W | send one byte |
| UART status | `0x0200_000C` | R | bit0 = TX busy, bit1 = RX byte available |
| UART receive | `0x0200_0014` | R | received byte |
| CLINT | `0x0201_0000` … | R/W | timer + software IRQ |
| PLIC | `0x0C00_0000` … | R/W | external interrupts |
| SDRAM | `0x8000_0000` … | R/W/X | 8 MB main memory (Linux) |

## B.2 CLINT registers (base 0x0201_0000)

| Offset | Register | Meaning |
|--------|----------|-----------|
| `+0x0000` | `msip` | software interrupt (bit0) |
| `+0x4000` | `mtimecmp` (low) | timer compare value, lower word |
| `+0x4004` | `mtimecmp` (high) | upper word (zero it after reset!) |
| `+0xBFF8` | `mtime` (low) | running time, lower word |
| `+0xBFFC` | `mtime` (high) | upper word |

## B.3 Linux load layout in SDRAM

| Address | Content |
|---------|--------|
| `0x8020_0000` | Linux kernel image (`text_offset` = 2 MB!) |
| ~`0x8071_6000` | end of kernel, free working RAM after it |
| `0x807F_0000` | device tree (DTB) |
| `0x8080_0000` | end of the 8 MB SDRAM |

## B.4 Important CSRs

**Machine mode:**

| CSR | Addr | Meaning |
|-----|-----|-----------|
| `mstatus` | 0x300 | status (MIE, MPP …) |
| `misa` | 0x301 | ISA capabilities (= RV32IMASU) |
| `medeleg` | 0x302 | delegate exceptions to S |
| `mideleg` | 0x303 | delegate interrupts to S |
| `mie` / `mip` | 0x304 / 0x344 | interrupt enable / status |
| `mtvec` | 0x305 | trap handler address |
| `mscratch` | 0x340 | free scratch register |
| `mepc` | 0x341 | trap return PC |
| `mcause` | 0x342 | trap cause |
| `mtval` | 0x343 | trap additional info |

**Supervisor mode:**

| CSR | Addr | Meaning |
|-----|-----|-----------|
| `sstatus` | 0x100 | masked view of mstatus |
| `sie` / `sip` | 0x104 / 0x144 | S interrupt enable / status |
| `stvec` | 0x105 | S trap handler |
| `sscratch` | 0x140 | free scratch register (S) |
| `sepc` | 0x141 | S trap return |
| `scause` | 0x142 | S trap cause |
| `stval` | 0x143 | S trap additional info |
| `satp` | 0x180 | MMU: mode + root page table |

**Counters (readable):**

| CSR | Addr | Meaning |
|-----|-----|-----------|
| `cycle` | 0xC00 | clock counter |
| `time` | 0xC01 | time (for `rdtime`) |
| `instret` | 0xC02 | instruction counter |

## B.5 `mcause` codes

**Exceptions (top bit = 0):**

| Code | Meaning |
|------|-----------|
| 2 | illegal instruction |
| 3 | breakpoint (EBREAK) |
| 8 / 9 / 11 | ECALL from U / S / M |
| 12 | Instruction Page Fault (fetch) |
| 13 | Load Page Fault |
| 15 | Store Page Fault |

**Interrupts (top bit = 1, i.e. 0x8000_000X):**

| Code | Meaning |
|------|-----------|
| 1 / 5 / 9 | Supervisor Software / Timer / External |
| 3 / 7 / 11 | Machine Software / Timer / External |

## B.6 PTE flags (Sv32 page table entry)

| Bit | Name | Meaning |
|-----|------|-----------|
| 0 | V | valid |
| 1 | R | readable |
| 2 | W | writable |
| 3 | X | executable |
| 4 | U | for user mode |
| 6 | A | accessed |
| 7 | D | modified (dirty) |

Pointer to the next table: R=W=X=0. Leaf: at least one of R/W/X.

---

*Back to the [table of contents](00-index.md).*
