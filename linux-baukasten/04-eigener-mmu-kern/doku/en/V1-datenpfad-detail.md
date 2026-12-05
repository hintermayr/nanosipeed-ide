# Deep Dive V1 – The datapath clock by clock

This chapter is the "slow motion" of the processor: we follow individual instructions
**clock by clock** through the core and see exactly which signal carries which value
when. Whoever has read [Chapter 7](07-rv32i-kern.md) gets the full detail here.

## V1.1 The signals we follow

For the traces we observe these states/signals of the core:

| Signal | Meaning |
|--------|-----------|
| `state` | the FSM state (FETCH, FWAIT, EXEC, …) |
| `pc` | program counter |
| `ir` | the currently decoded instruction word |
| `mem_valid/addr/wstrb` | bus outputs of the CPU |
| `mem_ready/rdata` | bus response of the memory |
| `regs[rd]` | the destination register |

The notation: each table shows **one clock** per row (one rising
clock edge). "→" marks what is written into a register *on* that edge.

## V1.2 Trace 1 – `ADDI x5, x0, 42` (loading a constant)

The instruction `addi x5, x0, 42` loads the number 42 into register x5. Encoding:
`0x02A00293`. Assume it sits at address 0x100 and the boot RAM responds in
one clock.

| Clock | state | pc | Action | Buses |
|------|-------|------|--------|-------|
| 1 | FETCH | 0x100 | request instruction | valid=1, addr=0x100, wstrb=0 |
| 2 | FWAIT | 0x100 | wait | ready=1, rdata=0x02A00293 → `ir` |
| 3 | EXEC | 0x100 | decode + compute: rs1=x0 (=0), imm=42 → 0+42=42 → **x5=42**; pc→0x104 | — |
| 4 | FETCH | 0x104 | next instruction … | valid=1, addr=0x104 |

Three clocks for a simple instruction (Fetch, FWait, Exec). In clock 3 the
actual work happens: decode produces `opcode=0010011 (OP-IMM)`, `funct3=000 (ADD)`,
`rd=5`, `rs1=0`, `imm=42`. The ALU computes `regs[0] + 42 = 42`, the result moves
into `regs[5]`, and `pc` jumps to 0x104.

💡 **Background – why x0+42?** `addi x5, x0, 42` uses the trick that `x0`
is always 0 ([Chapter 6](06-riscv-isa.md)): "0 + 42" is the standard way to load a
small constant into a register (the assembler writes `li x5, 42` for this).

## V1.3 Trace 2 – `LW x6, 0(x5)` (loading a word)

`lw x6, 0(x5)` loads the word from the address in x5 (=42) into x6. This requires an
*additional* memory access, hence more clocks. Encoding `0x0002A303`.

| Clock | state | Action | Buses |
|------|-------|--------|-------|
| 1 | FETCH | request instruction | valid=1, addr=pc |
| 2 | FWAIT | instruction arrives → `ir` | ready=1 |
| 3 | EXEC | compute address: x5+0 = 42; start read access | valid=1, addr=42, wstrb=0 |
| 4 | LWAIT | wait for data | ready=1, rdata=⟨memory word⟩ |
| 5 | EXEC/FETCH | datum into **x6**; pc→pc+4 | — |

Five clocks: the load instruction has its own wait phase (`LWAIT`), because it needs
*two* bus accesses – one for the instruction, one for the datum. For `lb`/`lh`
sign extension would also be added in clock 5 (from byte/halfword → 32 bit).

📐 **Diagram – the two bus accesses:**

```
   Takt:    1      2      3      4      5
   state:  FETCH  FWAIT  EXEC   LWAIT  (next)
   Bus:    [Befehl holen]      [Datum holen]
           addr=pc            addr=x5+0
```

## V1.4 Trace 3 – `SW x6, 4(x5)` (storing a word)

`sw x6, 4(x5)` writes x6 to address x5+4. Similar to LW, but with a write
byte mask.

| Clock | state | Action | Buses |
|------|-------|--------|-------|
| 3 | EXEC | address x5+4=46; data=x6; write access | valid=1, addr=46, wdata=x6, **wstrb=1111** |
| 4 | SWAIT | wait for acknowledgment | ready=1 |
| 5 | FETCH | pc→pc+4 | — |

The difference to LW: `wstrb=1111` (write all four bytes). For `sb` it would be
e.g. `0001`, for `sh` `0011`. This mask travels with the access all the way to the memory
([Chapter 7](07-rv32i-kern.md)) and, for SDRAM, down to the DQM lines
([Chapter 13](13-sdram.md)).

## V1.5 Trace 4 – `BEQ x5, x6, ziel` (conditional branch)

`beq x5, x6, ziel` branches if x5 == x6. No additional bus access, but the
PC is set conditionally differently.

| Case | in EXEC | pc afterwards |
|------|---------|-----------|
| x5 == x6 | condition true | pc = pc + imm_b (branch to target) |
| x5 ≠ x6 | condition false | pc = pc + 4 (continue normally) |

Only three clocks (Fetch/FWait/Exec), no LWAIT/SWAIT. The comparison (`x5 == x6`) is
pure ALU combinatorics; the result only decides which value `pc` takes on at the
edge. `imm_b` is the signed B-format immediate
([Chapter 6](06-riscv-isa.md)), so that backward branches (loops) also work.

## V1.6 Trace 5 – `MUL x7, x5, x6` (multiplication, 1 clock)

The multiplication uses the DSP block and finishes in one clock
([Chapter 8](08-m-extension.md)):

| Clock | state | Action |
|------|-------|--------|
| 3 | EXEC | `produkt = x5 * x6`; lower 32 bits → x7; pc→pc+4 |

Just as fast as an ADD. The division, by contrast (`div`), would need here a
detour into the state `S_DIV` for **32 clocks** (iterative divider).

## V1.7 Trace 6 – `AMOADD.W x8, x9, (x10)` (atomic, several clocks)

An atomic ([Chapter 9](09-a-extension.md)) is a read-modify-write sequence:

| Clock | state | Action | Buses |
|------|-------|--------|-------|
| 3 | EXEC | AMO recognized → to S_AMO_LD | — |
| 4 | S_AMO_LD | load old word from (x10) | valid=1, addr=x10, wstrb=0 |
| 5 | S_AMO_LD | ready: old=rdata; new = old + x9 | ready=1 |
| 6 | S_AMO_ST | write new back; x8 = old | valid=1, addr=x10, wdata=new, wstrb=1111 |
| 7 | FETCH | acknowledged; pc→pc+4 | ready=1 |

The pitfall here (see [Chapter 9](09-a-extension.md)): `new` must be computed from the
*freshly* loaded `rdata` (clock 5) and provided for clock 6 – one clock
of offset and the value would be wrong.

## V1.8 Trace 7 – a trap (`ECALL`)

An `ecall` from S-mode triggers a trap ([Chapter 10](10-privilegien-csr-traps.md)):

| Clock | Action |
|------|--------|
| EXEC | `ecall` recognized; **the hardware** sets: mepc=pc, mcause=9, mstatus.MPP=S, mstatus.MIE→MPIE, priv→M; pc=mtvec |
| FETCH | the next "instruction" is the first of the trap handler (at mtvec) |

No software intervention needed for the jump itself – the core's trap logic does this
in one go. The handler then runs as normal code until it returns with `mret`
(the hardware restores priv and MIE, pc=mepc).

## V1.9 The overall calculation: how fast is the core?

From the traces you can see the clock cost:

| Instruction class | Clocks |
|---------------|-------|
| Compute (ADD, ADDI, MUL, branch) | ~3 |
| Load (LW) | ~5 |
| Store (SW) | ~5 |
| Division | ~3 + 32 |
| Atomic (AMO) | ~7 |
| with MMU (every access) | + page table walk (several clocks) |

At 27 MHz and ~3–5 clocks per instruction the core manages roughly **5–9 million instructions
per second**. A lot for a microcontroller, little for a Linux boot – hence
the minute-long boots ([Chapter 20](20-linux-boot-intern.md)). A pipeline
([Chapter 5](05-prozessor-grundlagen.md)) would drive this toward "1 instruction per clock".

## V1.10 Summary

- Every instruction runs through the FSM; **compute instructions ~3 clocks**, **load/store
  ~5**, **division ~35**, **atomics ~7**.
- Load/store instructions need a **second bus access** (their own wait phase).
- The **byte mask `wstrb`** accompanies every write access to the memory.
- **Traps** set mepc/mcause/privilege in *one* step and jump to mtvec.
- With the MMU a **page table walk** is added per access.
- Rough throughput: **5–9 MIPS** at 27 MHz – enough for the boot, but slow.

---

*Continue with [Deep Dive V2 – Sv32 translation step by step](V2-mmu-walk-beispiel.md).*
