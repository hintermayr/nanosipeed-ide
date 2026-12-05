# MC – Variant 2: A multicore system (dual-core SMP)

After Chapter KS showed that the single core only fills about a third of the GW2AR-18,
the question is obvious: **Does a second core fit onto the FPGA as well – and
can a real multicore system (SMP) be built from it?** The short answer: **Yes.**
This chapter shows what is needed for it, how it was implemented, how it is verified
and what it costs on the FPGA.

> SMP = *Symmetric Multiprocessing*: several equal cores (RISC-V calls them
> **harts**, "hardware threads") share a common memory.

---

## MC.1 What multicore additionally requires

Putting two cores side by side is not enough. Four things are added:

1. **Unique hart ID.** Each core must know its number (`mhartid`) in order to
   distinguish itself during boot and in data structures. For this the core got a
   parameter `HARTID` that feeds the CSR `0xF14` – backward compatible (default 0).
2. **A bus arbiter.** Both cores access *the same* memory. An arbiter
   grants the bus fairly (round-robin) to exactly one core per access.
3. **Indivisible atomics across core boundaries.** An `amoswap`/`amoadd` reads and
   writes in two bus clocks. If the other core were allowed to touch the same memory
   in between, the atomic would be broken – and spinlocks would fail. Solution: the
   core signals via the new signal `amo_hold` that it is in the middle of a
   read-modify-write; the arbiter then **holds the grant** until the atomic is done
   (**AMO lock**).
4. **Per-hart interrupts.** Each hart needs its own timer (`mtimecmp`) and a
   software interrupt (`msip`) for **IPIs** (inter-processor interrupts, with which one
   core wakes the other). For this the multi-hart CLINT `clint_mc.v` was created.

---

## MC.2 Structure of the dual-core SoC

`soc_dualcore_top.v` assembles exactly these parts:

```mermaid
flowchart TB
    C0["Kern 0 · rv32ima_mmu_core · HARTID 0"]
    C1["Kern 1 · rv32ima_mmu_core · HARTID 1"]
    ARB["Bus-Arbiter · Round-Robin · AMO-Lock via amo_hold"]
    MEM["gemeinsames Block-RAM · 32 KiB"]
    UART["UART-TX"]
    CL["Multi-Hart-CLINT · clint_mc"]
    C0 -->|Anforderung · amo_hold| ARB
    C1 -->|Anforderung · amo_hold| ARB
    ARB -->|ein Grant je Zugriff| MEM
    ARB --> UART
    ARB --> CL
    CL -->|mtip0 · msip0| C0
    CL -->|mtip1 · msip1| C1
```

- **Both cores** are exactly the same `rv32ima_mmu_core` – just instantiated with a
  different `HARTID` parameter. No core is the "master".
- The **arbiter** selects one core per access (alternating when both want it at once).
  If the selected core's `amo_hold` is asserted, the grant stays with it – this makes
  the atomic indivisible. The non-selected core waits one clock (its `mem_ready` stays
  0).
- The **multi-hart CLINT** has per hart one `msip` (at `0x0000 + 4·hart`) and one
  `mtimecmp` (at `0x4000 + 8·hart`) with *one* common `mtime`. `mtip[h]` and
  `msip[h]` go to `irq_timer`/`irq_soft` of the respective core.

**The boot (`start_smp.S`):** Both harts start at PC 0. Each reads `mhartid` and
sets its own stack (`sp = _stack_top − hartid·8 KiB`). Only hart 0 zeroes the
BSS area; hart 1 waits at a barrier (a `.data` flag loaded with 0 from the image) and
only starts running once hart 0 releases the initialization.

---

## MC.3 Verification: the SMP self-test

`test_smp.c` (driven by `sim_dualcore.sh` on the test harness `tb_dualcore.v`) checks
on its own the four core questions of a multicore system. Result:

```
== SMP Dual-Core Selbsttest ==
mhartid 0/1      OK
Spinlock-Mutex   OK
IPI 0 nach 1     OK
per-Hart-Timer   OK
PASS 0x00000004/0x00000004
counter=0x000007d0  (erwartet 0x000007d0)
```

In detail:

| Test | What it proves |
|---|---|
| **mhartid 0/1** | Both cores read their unique hart ID (0 and 1). |
| **Spinlock mutex** | Both harts increment a shared counter 1000 times each, protected by an `amoswap` spinlock. Result `0x7d0` = 2000 = exactly 2·1000 – **not** a single increment was lost to a race condition. This proves that atomics across hart boundaries are **indivisible** (the AMO lock works). |
| **IPI 0 to 1** | Hart 0 writes `msip[1]` → hart 1 takes a machine software interrupt and acknowledges it. The inter-processor interrupts work. |
| **per-hart timer** | Each hart arms its *own* `mtimecmp` and gets its own timer interrupt – the multi-hart CLINT addresses the harts correctly and separately. |

The spinlock test is the decisive one: without correct, cross-core-boundary
atomics, exactly 2000 would almost never come out of 2000 competing increments.

---

## MC.4 What it costs on the FPGA

Synthesis + place-and-route of `soc_dualcore_top` on the **GW2AR-18C** (Tang Nano 20K),
compared to the single-core design from Chapter KS:

| Resource | Single-core SoC | Dual-core SoC | Available | Dual-core utilization |
|---|---:|---:|---:|---:|
| LUT4 | 6 667 | 13 465 | 20 736 | 64 % |
| DFF (registers) | 2 192 | 2 739 | 15 552 | 17 % |
| ALU | 1 198 | 1 440 | 15 552 | 9 % |
| BSRAM | 10 | 16 | 46 | 34 % |
| DSP (MULT36X36) | 1 | 2 | 12 | 16 % |
| rPLL | 1 | 0 (clock direct) | 2 | 0 % |

Timing closure (Fmax `soc.clk`): **≈ 49 MHz**.

Note on individual rows: the single-core SoC contains an SDRAM controller, an SD
controller and a PLIC (many registers, its own PLL), the lean dual-core test SoC does
not – therefore, despite **two** cores, it has only a little more registers, no PLL
(the test clock goes directly in), but clearly more LUT4 (the two cores dominate) and
more block RAM (32 KiB of shared memory).

**Conclusion:** The second core clearly fits. With **64 % of the LUT4**, **17 % of the
registers** and **34 % of the block RAM** there is noticeable headroom left. By far the
largest item is the two cores (together ~13,500 LUT4); the peripherals contained in the
single-core SoC (SDRAM/SD/PLIC) cost only a few hundred LUT4. A **fully equipped**
dual-core with SDRAM, SD and PLIC would therefore be roughly ~70 % LUT4 – and would
thus **still fit comfortably** onto the GW2AR-18. DSP (2 of 12) and block RAM stay wide
open.

> Note: The dual-core design is deliberately lean (shared block RAM instead of SDRAM,
> only UART TX) – it demonstrates the SMP mechanics, not the full set of peripherals. A
> dual-core with SDRAM + SD + PLIC would be correspondingly higher, but would stay well
> within the scope of the chip.

---

## MC.5 Honest limit: something is still missing before SMP Linux

What is built here is a **working SMP foundation** – two cores that share
memory, synchronize via atomics and control each other via IPI/timer interrupt.
For a **Linux with two active cores** the following would still be added:

- **LR/SC across core boundaries:** Our spinlock proof uses `amoswap` (secured by the
  AMO lock). A globally correct **LR/SC reservation** that a store from the other hart
  breaks is not yet implemented – Linux uses both primitives.
- **PLIC with per-hart contexts:** External interrupts (UART, network) must be
  deliverable to a specific hart.
- **Secondary hart start via SBI (HSM):** Linux expects hart 0 to boot and the
  further harts to be woken via the SBI hart state management extension.

These steps are the logical continuation – the foundation (unique harts,
arbiter with indivisible atomics, multi-hart CLINT) stands and is proven.

---

## MC.6 Try it yourself

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_dualcore.sh        # erwartet: PASS 0x00000004/0x00000004 + '$'
```

Files involved: `soc_dualcore_top.v` (SoC + arbiter), `clint_mc.v`
(multi-hart CLINT), `rv32ima_mmu_core.v` (core, now with `HARTID` + `amo_hold`),
`start_smp.S` + `test_smp.c` (firmware of both harts), `link_smp.ld`, `tb_dualcore.v`.
