# Appendix A – RISC-V Instruction Reference (the essentials)

A compact reference of the instructions that our RV32IMA core executes. For the full
specification see the official RISC-V documents; here is what appears in the project.

## A.1 RV32I – base

**Compute (register × register):**

| Instruction | Effect |
|--------|---------|
| `add rd, rs1, rs2` | rd = rs1 + rs2 |
| `sub rd, rs1, rs2` | rd = rs1 − rs2 |
| `and / or / xor` | bitwise AND / OR / XOR |
| `sll / srl / sra` | shift left / right (logical / arithmetic) |
| `slt / sltu` | rd = (rs1 < rs2) ? 1 : 0 (signed / unsigned) |

**Compute with constant (immediate):**

| Instruction | Effect |
|--------|---------|
| `addi rd, rs1, imm` | rd = rs1 + imm |
| `andi / ori / xori` | with constant |
| `slli / srli / srai` | shift by constant |
| `slti / sltiu` | compare with constant |

**Load constants:**

| Instruction | Effect |
|--------|---------|
| `lui rd, imm` | rd = imm << 12 (upper 20 bits) |
| `auipc rd, imm` | rd = PC + (imm << 12) |

**Memory:**

| Instruction | Effect |
|--------|---------|
| `lw / lh / lhu / lb / lbu` | load: word / half-word / byte (u = unsigned) |
| `sw / sh / sb` | store: word / half-word / byte |

**Branches/jumps:**

| Instruction | Effect |
|--------|---------|
| `jal rd, target` | jump, rd = return address (PC+4) |
| `jalr rd, rs1, imm` | jump to rs1+imm, rd = PC+4 |
| `beq / bne` | branch if equal / not equal |
| `blt / bge / bltu / bgeu` | branch if less / ≥ (signed/unsigned) |

**System:**

| Instruction | Effect |
|--------|---------|
| `ecall` | call to the higher level (syscall / SBI) |
| `ebreak` | breakpoint |
| `fence` | memory ordering (largely a no-op here) |

## A.2 M-Extension

| Instruction | Effect |
|--------|---------|
| `mul` | lower 32 bits of rs1 × rs2 |
| `mulh / mulhu / mulhsu` | upper 32 bits (signed/unsigned/mixed) |
| `div / divu` | division (signed/unsigned) |
| `rem / remu` | remainder (signed/unsigned) |

Special cases: division by 0 → −1 (div) or the dividend (rem); INT_MIN/−1 → INT_MIN
(div) or 0 (rem).

## A.3 A-Extension

| Instruction | Effect |
|--------|---------|
| `lr.w rd, (rs1)` | load + set reservation |
| `sc.w rd, rs2, (rs1)` | store if reservation holds; rd = 0 (ok) / 1 (fail) |
| `amoswap.w` | atomic swap |
| `amoadd.w` | atomic add |
| `amoand/or/xor.w` | atomic bitwise |
| `amomin/max/minu/maxu.w` | atomic minimum/maximum |

All AMOs: rd = old value, memory = operation(old, rs2).

## A.4 Zicsr – CSR instructions

| Instruction | Effect |
|--------|---------|
| `csrrw rd, csr, rs1` | rd = csr; csr = rs1 (write) |
| `csrrs rd, csr, rs1` | rd = csr; csr |= rs1 (set bits) |
| `csrrc rd, csr, rs1` | rd = csr; csr &= ~rs1 (clear bits) |
| `csrrwi/si/ci` | as above, but with a 5-bit constant instead of a register |

Trap return: `mret` (from M), `sret` (from S), `wfi` (wait for interrupt).

## A.5 Useful pseudo-instructions (assembler convenience)

| Pseudo | real implementation |
|--------|-----------------|
| `nop` | `addi x0, x0, 0` |
| `mv rd, rs` | `addi rd, rs, 0` |
| `li rd, const` | `lui`+`addi` (large constant) |
| `la rd, symbol` | `auipc`+`addi` (load address) |
| `j target` | `jal x0, target` |
| `ret` | `jalr x0, ra, 0` |
| `csrr rd, csr` | `csrrs rd, csr, x0` (read only) |
| `csrw csr, rs` | `csrrw x0, csr, rs` (write only) |

---

*Back to the [table of contents](00-index.md).*
