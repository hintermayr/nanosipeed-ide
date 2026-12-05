# BR – Complete Instruction List with Encoding and Exact Semantics

## 1. Introduction

This chapter describes **every** machine instruction that the home-built core
`rv32ima_mmu_core.v` decodes and executes – with its encoding (opcode, funct3,
funct7 or funct5/funct12), its exact effect as a pseudocode formula, and the
peculiarities that this core actually implements.

The core is an **RV32IMA** processor with Zicsr and the privileged architecture:

- **RV32I** – the 32-bit base instruction set (integer).
- **M** – multiplication and division (`MUL`, `DIV`, …).
- **A** – atomic memory operations (`LR`/`SC`, `AMO…`).
- **Zicsr** – reading/writing control and status registers.
- **Privileged architecture** – three privilege levels **M** (machine),
  **S** (supervisor) and **U** (user), trap handling and delegation.
- **Sv32 MMU** – address translation via two-level page tables (`satp`).

The MISA register reports exactly this scope:
**MISA = 0x40141101** (RV32, extensions A, I, M – no C, no F/D).
There is **no** compressed extension (C) and **no** floating-point unit
(F/D). All instructions are therefore exactly 32 bits (4 bytes) wide, and the PC advances
in steps of 4 unless a jump occurs.

> Note on the tables: comparison directions are described in words within table cells
> ("signed less than", "unsigned less-or-equal") so that
> the Markdown rendering stays robust. In running text, mathematical notation is
> occasionally used as well.

---

## 2. Register Model and ABI Names

The core has **32 general-purpose registers** `x0` … `x31`, each **32 bits** wide.
`x0` is hard-wired to the value **0**: reading always yields 0, writing
is discarded. The **program counter (PC)** is a separate register of its own
and not part of the `x` file.

Each register additionally has an **ABI name** (application binary
interface) that assemblers and compilers use:

| Register | ABI name | Role (calling convention) | Preserved across calls? |
|----------|----------|---------------------------|--------------------------|
| x0  | zero      | constant 0 (not writable)               | – |
| x1  | ra        | return address                          | no (caller-saved) |
| x2  | sp        | stack pointer                           | yes (callee-saved) |
| x3  | gp        | global pointer                          | – (unchangeable) |
| x4  | tp        | thread pointer                          | – (unchangeable) |
| x5  | t0        | temporary / alternate link register     | no (caller-saved) |
| x6  | t1        | temporary                               | no (caller-saved) |
| x7  | t2        | temporary                               | no (caller-saved) |
| x8  | s0 / fp   | saved / frame pointer                   | yes (callee-saved) |
| x9  | s1        | saved                                   | yes (callee-saved) |
| x10 | a0        | argument 0 / return value 0             | no (caller-saved) |
| x11 | a1        | argument 1 / return value 1             | no (caller-saved) |
| x12 | a2        | argument 2                              | no (caller-saved) |
| x13 | a3        | argument 3                              | no (caller-saved) |
| x14 | a4        | argument 4                              | no (caller-saved) |
| x15 | a5        | argument 5                              | no (caller-saved) |
| x16 | a6        | argument 6                              | no (caller-saved) |
| x17 | a7        | argument 7 / syscall number             | no (caller-saved) |
| x18 | s2        | saved                                   | yes (callee-saved) |
| x19 | s3        | saved                                   | yes (callee-saved) |
| x20 | s4        | saved                                   | yes (callee-saved) |
| x21 | s5        | saved                                   | yes (callee-saved) |
| x22 | s6        | saved                                   | yes (callee-saved) |
| x23 | s7        | saved                                   | yes (callee-saved) |
| x24 | s8        | saved                                   | yes (callee-saved) |
| x25 | s9        | saved                                   | yes (callee-saved) |
| x26 | s10       | saved                                   | yes (callee-saved) |
| x27 | s11       | saved                                   | yes (callee-saved) |
| x28 | t3        | temporary                               | no (caller-saved) |
| x29 | t4        | temporary                               | no (caller-saved) |
| x30 | t5        | temporary                               | no (caller-saved) |
| x31 | t6        | temporary                               | no (caller-saved) |
| –   | pc        | program counter (separate register)     | – |

The column "Preserved across calls?" is a software convention (not enforced by the
hardware): a called function must return *callee-saved* registers
unchanged, whereas it may overwrite *caller-saved* ones.

---

## 3. Instruction Formats

All instructions are 32 bits wide. The **immediate** (the embedded constant
value) is assembled from different bits depending on the format and – except for the
U formats, which work differently – sign-extended. Sign extension
always copies the topmost immediate bit (from `ir[31]`) into all higher bits.

Common fields (where present in the format):

| Field    | Bits       | Meaning                                      |
|----------|------------|----------------------------------------------|
| opcode   | ir[6:0]    | basic class of the instruction               |
| rd       | ir[11:7]   | destination register                         |
| funct3   | ir[14:12]  | fine discrimination                          |
| rs1      | ir[19:15]  | first source register                        |
| rs2      | ir[24:20]  | second source register                       |
| funct7   | ir[31:25]  | further fine discrimination (R format)       |

### 3.1 R format (register-register)

Fields: `opcode[6:0] | rd[11:7] | funct3[14:12] | rs1[19:15] | rs2[24:20] | funct7[31:25]`.
No immediate. Two source registers, one destination register. Used by OP,
the M extension and (with special interpretation of rs2/funct7) the A extension.

### 3.2 I format (immediate / load / JALR / system)

Fields: `opcode[6:0] | rd[11:7] | funct3[14:12] | rs1[19:15] | imm[31:20]`.
The 12-bit immediate lies entirely in `ir[31:20]`:

```
imm_i = Vorzeichenerweiterung( ir[31:20] )        // 12 Bit, Bit 11 = ir[31]
```

### 3.3 S format (store)

Fields: `opcode[6:0] | imm[4:0]=ir[11:7] | funct3[14:12] | rs1[19:15] | rs2[24:20] | imm[11:5]=ir[31:25]`.
The immediate is distributed across two fields:

```
imm_s = Vorzeichenerweiterung( ir[31:25] , ir[11:7] )   // { ir[31:25], ir[11:7] }, Bit 11 = ir[31]
```

### 3.4 B format (branch)

Like the S format, but the immediate is addressed relative to the PC and is always even
(bit 0 is implicitly 0):

```
imm_b = Vorzeichenerweiterung( { ir[31], ir[7], ir[30:25], ir[11:8], 0 } )
```

Here the bit `ir[7]` supplies bit 11, and `ir[31]` the sign (bit 12).

### 3.5 U format (upper immediate)

Fields: `opcode[6:0] | rd[11:7] | imm[31:12]=ir[31:12]`.
The 20-bit field forms the **upper** bits; the lower 12 bits are 0:

```
imm_u = { ir[31:12], 12'b0 }        // keine Vorzeichenerweiterung nötig, Bits 11:0 = 0
```

### 3.6 J format (jump)

PC-relative jump with a large, even immediate:

```
imm_j = Vorzeichenerweiterung( { ir[31], ir[19:12], ir[20], ir[30:21], 0 } )
```

`ir[31]` is the sign (bit 20), bit 0 is implicitly 0.

---

## 4. Instruction Groups

In the effect formulas, `rs1`/`rs2` denote the **contents** of the respective
register, `rd` the destination register, `pc` the current program counter, `M[a]` the
memory at address `a`, and `imm_x` the immediate formed as in section 3.

### 4.1 RV32I – U format (LUI, AUIPC)

| Mnemonic             | Format | opcode   | Effect                 | Notes |
|----------------------|--------|----------|------------------------|-------|
| `lui rd, imm`        | U      | 0110111  | `rd = imm_u`           | loads constant into upper 20 bits; lower 12 bits = 0 |
| `auipc rd, imm`      | U      | 0010111  | `rd = pc + imm_u`      | PC-relative addressing; basis for building addresses/constants together with ADDI |

### 4.2 RV32I – Jumps (JAL, JALR)

| Mnemonic                 | Format | opcode / funct3 | Effect                                        | Notes |
|--------------------------|--------|------------------|-----------------------------------------------|-------|
| `jal rd, offset`         | J      | 1101111          | `rd = pc + 4; pc = pc + imm_j`                | subroutine call; `rd = ra` is usual, `jal zero, …` = plain jump |
| `jalr rd, rs1, offset`   | I      | 1100111 / 000    | `rd = pc + 4; pc = (rs1 + imm_i) & ~1`        | lowest address bit is cleared; `ret` = `jalr zero, ra, 0` |

### 4.3 RV32I – Branches

opcode = **1100011** (B format). The target is `pc + imm_b` if the condition is
true, otherwise `pc + 4`.

| Mnemonic                | funct3 | Condition (then branch)       | Comparison |
|-------------------------|--------|-------------------------------|------------|
| `beq rs1, rs2, offset`  | 000    | `rs1 == rs2`                  | equal |
| `bne rs1, rs2, offset`  | 001    | `rs1 != rs2`                  | not equal |
| `blt rs1, rs2, offset`  | 100    | `rs1` signed less than `rs2`  | signed |
| `bge rs1, rs2, offset`  | 101    | `rs1` signed greater-or-equal `rs2` | signed |
| `bltu rs1, rs2, offset` | 110    | `rs1` unsigned less than `rs2`  | unsigned |
| `bgeu rs1, rs2, offset` | 111    | `rs1` unsigned greater-or-equal `rs2` | unsigned |

### 4.4 RV32I – Load instructions (loads)

opcode = **0000011** (I format). Address = `rs1 + imm_i`. `LB`/`LH` sign-extend
the loaded byte/halfword to 32 bits, `LBU`/`LHU`
zero-extend (unsigned-extend) it.

| Mnemonic              | funct3 | Effect                                             | Width / extension |
|-----------------------|--------|----------------------------------------------------|-------------------|
| `lb rd, off(rs1)`     | 000    | `rd = sext8( M[rs1 + imm_i] )`                     | 1 byte, signed |
| `lh rd, off(rs1)`     | 001    | `rd = sext16( M[rs1 + imm_i] )`                    | 2 bytes, signed |
| `lw rd, off(rs1)`     | 010    | `rd = M[rs1 + imm_i]`                              | 4 bytes |
| `lbu rd, off(rs1)`    | 100    | `rd = zext8( M[rs1 + imm_i] )`                     | 1 byte, zero |
| `lhu rd, off(rs1)`    | 101    | `rd = zext16( M[rs1 + imm_i] )`                    | 2 bytes, zero |

### 4.5 RV32I – Store instructions (stores)

opcode = **0100011** (S format). Address = `rs1 + imm_s`. The low-order bytes
of `rs2` are stored.

| Mnemonic              | funct3 | Effect                                  | Width |
|-----------------------|--------|-----------------------------------------|-------|
| `sb rs2, off(rs1)`    | 000    | `M[rs1 + imm_s] = rs2[7:0]`             | 1 byte |
| `sh rs2, off(rs1)`    | 001    | `M[rs1 + imm_s] = rs2[15:0]`            | 2 bytes |
| `sw rs2, off(rs1)`    | 010    | `M[rs1 + imm_s] = rs2[31:0]`            | 4 bytes |

### 4.6 RV32I – OP-IMM (register with immediate)

opcode = **0010011** (I format). The shift instructions use `funct7` for
discrimination and `shamt = imm[4:0]` as the shift amount.

| Mnemonic               | funct3 | funct7    | Effect                                    | Notes |
|------------------------|--------|-----------|-------------------------------------------|-------|
| `addi rd, rs1, imm`    | 000    | –         | `rd = rs1 + imm_i`                        | `mv rd,rs1` = `addi rd,rs1,0`; `nop` = `addi x0,x0,0` |
| `slti rd, rs1, imm`    | 010    | –         | `rd = (rs1 signed less than imm_i) ? 1 : 0` | signed |
| `sltiu rd, rs1, imm`   | 011    | –         | `rd = (rs1 unsigned less than imm_i) ? 1 : 0` | imm_i is sign-extended before the comparison, then compared unsigned |
| `xori rd, rs1, imm`    | 100    | –         | `rd = rs1 ^ imm_i`                        | `not rd,rs1` = `xori rd,rs1,-1` |
| `ori rd, rs1, imm`     | 110    | –         | `rd = rs1 | imm_i`                        | |
| `andi rd, rs1, imm`    | 111    | –         | `rd = rs1 & imm_i`                        | |
| `slli rd, rs1, shamt`  | 001    | 0000000   | `rd = rs1 << shamt`                       | shamt = imm[4:0] (0..31) |
| `srli rd, rs1, shamt`  | 101    | 0000000   | `rd = rs1 >> shamt` (logical)             | fills with 0 |
| `srai rd, rs1, shamt`  | 101    | 0100000   | `rd = rs1 >>> shamt` (arithmetic)         | fills with the sign bit |

### 4.7 RV32I – OP (register-register)

opcode = **0110011** (R format), `funct7 = 0000000` or `0100000`.

| Mnemonic               | funct3 | funct7    | Effect                                    | Notes |
|------------------------|--------|-----------|-------------------------------------------|-------|
| `add rd, rs1, rs2`     | 000    | 0000000   | `rd = rs1 + rs2`                          | overflow is ignored (modulo 2^32) |
| `sub rd, rs1, rs2`     | 000    | 0100000   | `rd = rs1 - rs2`                          | |
| `sll rd, rs1, rs2`     | 001    | 0000000   | `rd = rs1 << rs2[4:0]`                     | only the lower 5 bits of rs2 |
| `slt rd, rs1, rs2`     | 010    | 0000000   | `rd = (rs1 signed less than rs2) ? 1 : 0` | signed |
| `sltu rd, rs1, rs2`    | 011    | 0000000   | `rd = (rs1 unsigned less than rs2) ? 1 : 0` | unsigned; `snez rd,rs2` = `sltu rd,x0,rs2` |
| `xor rd, rs1, rs2`     | 100    | 0000000   | `rd = rs1 ^ rs2`                          | |
| `srl rd, rs1, rs2`     | 101    | 0000000   | `rd = rs1 >> rs2[4:0]` (logical)          | |
| `sra rd, rs1, rs2`     | 101    | 0100000   | `rd = rs1 >>> rs2[4:0]` (arithmetic)      | |
| `or rd, rs1, rs2`      | 110    | 0000000   | `rd = rs1 | rs2`                          | |
| `and rd, rs1, rs2`     | 111    | 0000000   | `rd = rs1 & rs2`                          | |

### 4.8 RV32I – FENCE / FENCE.I

opcode = **0001111**.

| Mnemonic    | funct3 | Effect in the core | Notes |
|-------------|--------|--------------------|-------|
| `fence`     | 000    | **no effect (NOP)** | the core has no caches and no pipeline reordering, so no explicit ordering is needed; all memory accesses are already strictly ordered |
| `fence.i`   | 001    | **no effect (NOP)** | there is no separate instruction cache; after self-modifying code no synchronization is required |

Both instructions are decoded but change no state apart from the
PC advance (`pc = pc + 4`). They are therefore architecturally valid, but in the
concrete core functionally empty.

---

### 4.9 M extension (multiplication and division)

opcode = **0110011** (R format), `funct7 = 0000001`. All results are 32 bits.

| Mnemonic               | funct3 | Effect                                           | Notes |
|------------------------|--------|--------------------------------------------------|-------|
| `mul rd, rs1, rs2`     | 000    | `rd = (rs1 * rs2)[31:0]`                          | lower 32 bits of the product (sign irrelevant for the lower half) |
| `mulh rd, rs1, rs2`    | 001    | `rd = (rs1 * rs2)[63:32]`, signed × signed       | upper 32 bits |
| `mulhsu rd, rs1, rs2`  | 010    | `rd = (rs1 * rs2)[63:32]`, signed × unsigned      | rs1 signed, rs2 unsigned |
| `mulhu rd, rs1, rs2`   | 011    | `rd = (rs1 * rs2)[63:32]`, unsigned × unsigned    | upper 32 bits |
| `div rd, rs1, rs2`     | 100    | `rd = rs1 / rs2` (signed, rounding toward 0)      | special cases see below |
| `divu rd, rs1, rs2`    | 101    | `rd = rs1 / rs2` (unsigned)                        | special cases see below |
| `rem rd, rs1, rs2`     | 110    | `rd = rs1 % rs2` (signed)                          | sign of the remainder = sign of the dividend |
| `remu rd, rs1, rs2`    | 111    | `rd = rs1 % rs2` (unsigned)                         | |

**RISC-V special cases (as implemented by the core):**

| Situation                              | DIV / DIVU         | REM / REMU            |
|----------------------------------------|--------------------|------------------------|
| Division by 0 (`rs2 == 0`)             | quotient = all ones (= -1, i.e. 0xFFFFFFFF) | remainder = dividend (`rs1`) |
| Signed overflow (`rs1 = minint`, `rs2 = -1`) | quotient = `minint` (0x80000000) | remainder = 0 |

These special cases raise **no** exception – the processor delivers
defined values. Software must check for 0 itself before dividing if it wants to
report an error.

---

### 4.10 A extension (atomic memory operations)

opcode = **0101111**, `funct3 = 010` (only `.W`, 32-bit word). The type is in
`funct5 = ir[31:27]`. The bits `aq`/`rl` (`ir[26:25]`, acquire/release ordering)
are **ignored** by the core, since memory accesses proceed in strict order anyway.

All `AMO…` instructions perform a **read-modify-write**: they read the old
memory value into `rd`, compute a new value from the old value and `rs2`, and
write it back – indivisibly (atomically) in one access.

| Mnemonic                     | funct5 | Effect                                                               | Notes |
|------------------------------|--------|---------------------------------------------------------------------|-------|
| `lr.w rd, (rs1)`             | 00010  | `rd = M[rs1]`; places a **reservation** on this address              | load-reserved; partner of SC.W |
| `sc.w rd, rs2, (rs1)`        | 00011  | if reservation valid: `M[rs1] = rs2`, `rd = 0` (success); otherwise `rd = 1` (failure), no write | store-conditional; `rd = 0` means success |
| `amoswap.w rd, rs2, (rs1)`   | 00001  | `rd = M[rs1]; M[rs1] = rs2`                                          | plain swap |
| `amoadd.w rd, rs2, (rs1)`    | 00000  | `rd = M[rs1]; M[rs1] = old + rs2`                                    | |
| `amoxor.w rd, rs2, (rs1)`    | 00100  | `rd = M[rs1]; M[rs1] = old ^ rs2`                                    | |
| `amoand.w rd, rs2, (rs1)`    | 01100  | `rd = M[rs1]; M[rs1] = old & rs2`                                    | |
| `amoor.w rd, rs2, (rs1)`     | 01000  | `rd = M[rs1]; M[rs1] = old | rs2`                                    | |
| `amomin.w rd, rs2, (rs1)`    | 10000  | `rd = M[rs1]; M[rs1] = min(old, rs2)` signed                         | signed minimum |
| `amomax.w rd, rs2, (rs1)`    | 10100  | `rd = M[rs1]; M[rs1] = max(old, rs2)` signed                         | signed maximum |
| `amominu.w rd, rs2, (rs1)`   | 11000  | `rd = M[rs1]; M[rs1] = min(old, rs2)` unsigned                       | unsigned minimum |
| `amomaxu.w rd, rs2, (rs1)`   | 11100  | `rd = M[rs1]; M[rs1] = max(old, rs2)` unsigned                       | unsigned maximum |

In all `AMO…` cases: `rd` receives the **old** memory value (before the
operation), and memory receives `f(old, rs2)`. This lets you, for example, use
`amoadd.w` to increment a counter atomically while reading its previous value.

Typical spinlock pattern with `LR`/`SC`: read with `lr.w`, check the condition, write back with
`sc.w`; if `sc.w` fails (`rd = 1`, because a write happened in the meantime),
the loop repeats the attempt.

---

### 4.11 Zicsr (control and status registers)

opcode = **1110011**. The CSR address is in the immediate field `ir[31:20]`. Each
of these instructions reads the old CSR value into `rd` **and** modifies the CSR –
both atomically. The `*I` variants use a
5-bit constant `zimm` from the `rs1` field (`ir[19:15]`) instead of a register content (zero-extended
to 32 bits).

| Mnemonic                  | funct3 | Effect                                           | Notes |
|---------------------------|--------|--------------------------------------------------|-------|
| `csrrw rd, csr, rs1`      | 001    | `rd = csr; csr = rs1` (swap)                     | if `rd = x0`: the CSR is only written, not read |
| `csrrs rd, csr, rs1`      | 010    | `rd = csr; csr = csr | rs1` (set bits)           | if `rs1 = x0`: the CSR is only read, not modified |
| `csrrc rd, csr, rs1`      | 011    | `rd = csr; csr = csr & ~rs1` (clear bits)        | if `rs1 = x0`: pure read |
| `csrrwi rd, csr, zimm`    | 101    | `rd = csr; csr = zimm` (5-bit constant)          | `zimm` = `ir[19:15]`, zero-extended |
| `csrrsi rd, csr, zimm`    | 110    | `rd = csr; csr = csr | zimm`                      | sets the bits marked by `zimm` |
| `csrrci rd, csr, zimm`    | 111    | `rd = csr; csr = csr & ~zimm`                      | clears the bits marked by `zimm` |

"Set bits"/"clear bits" is meant bitwise: each 1 bit in the mask
(`rs1` or `zimm`) is set or cleared in the CSR; 0 bits leave the
corresponding CSR bit unchanged. Which CSR addresses the core knows is shown in
section 5.

---

### 4.12 SYSTEM instructions

opcode = **1110011**, `funct3 = 000`. They are distinguished via the
immediate/`funct12` field (`ir[31:20]`) or via `funct7` for `SFENCE.VMA`.

| Mnemonic       | funct12 / funct7 | Effect in the core                                                           | Notes |
|----------------|-------------------|------------------------------------------------------------------------------|-------|
| `ecall`        | funct12 = 0x000   | raises a trap; `mcause = 11` (from M), `9` (from S), `8` (from U)            | environment call (syscall); target via mtvec/stvec |
| `ebreak`       | funct12 = 0x001   | raises a trap; `mcause = 3` (breakpoint), `mtval = pc`                        | debugger breakpoint |
| `mret`         | funct12 = 0x302   | return from M trap: `pc = mepc`, restores mode and MIE from `mstatus`         | valid only in M-mode |
| `sret`         | funct12 = 0x102   | return from S trap: `pc = sepc`, restores mode and SIE from `sstatus`         | valid only in S-mode (or M) |
| `wfi`          | funct12 = 0x105   | **NOP** – the core does not really wait, continues immediately with `pc + 4`  | "wait for interrupt" has no effect here |
| `sfence.vma`   | funct7 = 0001001  | **NOP** – the core has **no TLB**; every access redoes the page walk          | no buffer invalidation needed |

Since the core has no TLB (translation lookaside buffer), every single
memory access translates the virtual address anew via the page tables.
`SFENCE.VMA` therefore has nothing to invalidate and is consequently a NOP – the
instruction remains decodable, however, so that portable code runs.

---

## 5. CSR Registers Known to the Core

The following table lists all control and status registers that
`rv32ima_mmu_core.v` decodes, with their 12-bit address.

### 5.1 Machine mode (M)

| Address | Name     | Purpose |
|---------|----------|---------|
| 0x300   | mstatus  | global status: interrupt enables (MIE/SIE/MPIE/SPIE), previous mode (MPP/SPP), MMU access mode (MPRV, SUM, MXR) |
| 0x301   | misa     | reported ISA scope, **read-only** = RV32IMA (0x40141101) |
| 0x302   | medeleg  | machine exception delegation: which exceptions are delegated to S-mode |
| 0x303   | mideleg  | machine interrupt delegation: which interrupts are delegated to S-mode |
| 0x304   | mie      | interrupt enable bits (machine/supervisor software/timer/external) |
| 0x305   | mtvec    | base address of the trap handler in M-mode |
| 0x340   | mscratch | free scratch register for the M trap handler |
| 0x341   | mepc     | saved return address (PC) of an M trap |
| 0x342   | mcause   | cause of the last M trap (code + interrupt bit) |
| 0x343   | mtval    | additional trap info (e.g. faulting address or instruction word) |
| 0x344   | mip      | pending interrupts (machine/supervisor …) |
| 0xF14   | mhartid  | hart ID = HARTID parameter of the core (default 0), **read-only** |

### 5.2 Supervisor mode (S)

| Address | Name     | Purpose |
|---------|----------|---------|
| 0x100   | sstatus  | masked view of `mstatus` (only the S-relevant bits: SIE, SPIE, SPP, SUM, MXR) |
| 0x104   | sie      | interrupt enables in S-mode (masked view of `mie`) |
| 0x105   | stvec    | base address of the trap handler in S-mode |
| 0x140   | sscratch | free scratch register for the S trap handler |
| 0x141   | sepc     | saved return address (PC) of an S trap |
| 0x142   | scause   | cause of the last S trap (code + interrupt bit) |
| 0x143   | stval    | additional info on the S trap (e.g. faulting address) |
| 0x144   | sip      | pending interrupts in S-mode (masked view of `mip`) |
| 0x180   | satp     | address translation and protection: MODE, ASID, PPN of the root page table; here **MODE = 1 → Sv32** (MODE = 0 turns the MMU off) |

### 5.3 Counters (read-only)

| Address | Name    | Purpose |
|---------|---------|---------|
| 0xC00   | cycle   | cycle counter – in the core a free-running cycle counter |
| 0xC01   | time    | time counter – in the core the same free-running cycle counter |
| 0xC02   | instret | "retired instructions" – in the core likewise the same free-running cycle counter |

In the concrete core, `cycle`, `time` and `instret` deliver the **same value**: one
shared, free-running cycle counter. They are therefore usable only as a rough
time base, not as an exact instruction count.

---

## 6. Trap and Privilege Model

The core knows three privilege levels:

- **M (machine)** – highest level, has access to all CSRs; active after reset.
- **S (supervisor)** – operating-system kernel; uses the MMU (`satp`) and the
  S-mode CSRs.
- **U (user)** – application programs, least privileged.

### 6.1 Traps and how they proceed

A **trap** interrupts normal execution. It is triggered by a
synchronous **exception** (e.g. illegal instruction, page fault, ECALL)
or an asynchronous **interrupt** (timer, software, external). On a trap:

1. The return address is saved in `mepc` (or `sepc`).
2. The cause is in `mcause` (or `scause`); the **top bit (bit 31)**
   distinguishes interrupt (1) from exception (0).
3. Additional information (faulting address, instruction word) is in `mtval`/`stval`.
4. The PC jumps to the handler address stored in `mtvec` (or `stvec`).
5. The previous mode and the interrupt enable are saved in `mstatus`.

With `MRET` or `SRET` the handler returns: the PC is loaded from `mepc`/`sepc`
and the earlier mode together with the interrupt enable is restored from `mstatus`/`sstatus`.

### 6.2 Delegation

By default all traps land in **M-mode**. Via `medeleg` (for exceptions)
and `mideleg` (for interrupts), selected causes can be delegated directly to
**S-mode**: if the bit belonging to the cause is set in `medeleg`/`mideleg`
and the trap occurs below M, it is handled via `stvec` and uses `sepc`/`scause`/`stval` instead of the M counterparts. This allows
an operating system in S-mode to handle its own traps without passing through
M-mode every time.

### 6.3 Exception causes (`mcause`, interrupt bit = 0)

| mcause | Meaning                       | `mtval`/`stval` |
|--------|-------------------------------|------------------|
| 2      | illegal instruction           | the instruction word |
| 3      | breakpoint (`ebreak`)         | the PC |
| 8      | ECALL from U-mode             | – |
| 9      | ECALL from S-mode             | – |
| 11     | ECALL from M-mode             | – |
| 12     | instruction page fault        | faulting virtual address |
| 13     | load page fault               | faulting virtual address |
| 15     | store/AMO page fault          | faulting virtual address |

The page-fault causes (12/13/15) arise in the Sv32 page walk when a
virtual address cannot be translated validly or the access rights
(read/write/execute, U/S bit) do not match.

### 6.4 Interrupt causes (`mcause`, interrupt bit = 1, i.e. bit 31 set)

| mcause (without bit 31) | Meaning                   |
|-------------------------|---------------------------|
| 1                       | supervisor software interrupt |
| 5                       | supervisor timer interrupt    |
| 9                       | supervisor external interrupt |
| 3                       | machine software interrupt    |
| 7                       | machine timer interrupt       |
| 11                      | machine external interrupt    |

In the `mcause` register, bit 31 = 1 additionally holds for interrupts; the actual
code is in the lower bits. `mtvec`/`stvec` thus determine the
entry address of the handler, `mepc`/`sepc` the address at which execution
resumes after `MRET`/`SRET`.

---

## 7. Conclusion

This is **exactly** the instruction set that the core `rv32ima_mmu_core.v`
decodes and executes: RV32I + M + A + Zicsr + privileged M/S/U architecture
with Sv32 MMU, reported via MISA = 0x40141101. There are no further
hidden instructions, no compressed and no floating-point extension; the instructions marked as
NOP (`FENCE`, `FENCE.I`, `WFI`, `SFENCE.VMA`) are valid,
but in the core change no state apart from the PC.

A compact short version of this instruction list – for quick lookup while
programming – can be found in **Appendix A**.
