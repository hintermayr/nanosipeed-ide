# Chapter 6 – The RISC-V architecture in detail

Now it gets concrete: which instructions does our processor understand? That is defined by
the **RISC-V instruction set architecture (ISA)**. This chapter is the reference that
all building-block chapters of Part II rely on.

## 6.1 What "RISC" means and why RISC-V is open

**RISC** = *Reduced Instruction Set Computer*: few, simple, uniform
instructions instead of many complex ones. That makes the hardware small and fast – ideal
for a DIY project. **RISC-V** (pronounced "risk-five") is an *open* RISC
architecture: freely usable, modular, without license fees. That is why we are even
allowed to build a RISC-V processor legally and for free.

## 6.2 Modular structure: base + extensions

RISC-V consists of a **base** plus optional **extensions**. The
combination is called e.g. "RV32IMA":

- `RV32` – 32-bit registers and addresses.
- `I` – **base integer instructions** (the mandatory part).
- `M` – multiplication/division.
- `A` – atomics (atomic memory operations).
- `Zicsr` – control-and-status-register instructions.
- (`C` – Compressed; **we deliberately do not have this**.)

Our core is **RV32IMA + Zicsr** and – with MMU/privileges – fully
Linux-capable. Each extension is its own milestone (M1=I, M2=M, M3=A,
M4=Zicsr/privilege).

## 6.3 The registers (recap with ABI names)

32 registers of 32 bits each. `x0` is fixed at 0. The ABI names (software convention):

| Register | ABI | Role |
|----------|-----|-------|
| x0 | zero | always 0 |
| x1 | ra | return address |
| x2 | sp | stack pointer |
| x5–x7 | t0–t2 | temporary |
| x8–x9 | s0–s1 | saved (callee-saved) |
| x10–x17 | a0–a7 | arguments/return value |
| x18–x27 | s2–s11 | saved |
| x28–x31 | t3–t6 | temporary |

💡 **Background – why this matters for us.** The ABI is a pure software
convention, but it shows up everywhere in our firmware. Example: when
jumping into the Linux kernel we pass the hart ID in `a0` and the
pointer to the device tree in `a1` – that is the fixed boot convention.

## 6.4 Instruction formats: all 32 bits wide

A big advantage of RV32I (without C): **every instruction is exactly 32 bits wide**.
This makes fetching and decoding simple. There are six basic formats
that differ only in where register numbers and constants ("immediate")
sit within the 32-bit word:

```
   31        25 24   20 19   15 14 12 11    7 6      0
  ┌───────────┬───────┬───────┬─────┬────────┬────────┐
R │  funct7   │  rs2  │  rs1  │ fn3 │   rd   │ opcode │  Register-Register (ADD…)
  ├───────────┴───────┼───────┼─────┼────────┼────────┤
I │   imm[11:0]       │  rs1  │ fn3 │   rd   │ opcode │  Immediate (ADDI, LW, JALR)
  ├───────────┬───────┼───────┼─────┼────────┼────────┤
S │ imm[11:5] │  rs2  │  rs1  │ fn3 │imm[4:0]│ opcode │  Store (SW…)
  ├───────────┴───────┴───────┴─────┴────────┼────────┤
U │           imm[31:12]                     │   rd   │ opcode │  (LUI, AUIPC)
  └──────────────────────────────────────────┴────────┘
     (B-Format wie S, J-Format wie U – nur andere imm-Verteilung für Sprünge)
```

- `opcode` (7 bits) – the coarse instruction class.
- `fn3`/`funct3` (3 bits) and `funct7` (7 bits) – the fine distinction.
- `rd` – destination register; `rs1`, `rs2` – source registers.
- `imm` – a constant embedded in the instruction (assembled differently).

In Verilog you split an instruction `ir` simply by bit selection:
```verilog
wire [6:0] opcode = ir[6:0];
wire [4:0] rd     = ir[11:7];
wire [2:0] funct3 = ir[14:12];
wire [4:0] rs1    = ir[19:15];
wire [4:0] rs2    = ir[24:20];
wire [6:0] funct7 = ir[31:25];
```
That is the **decode**. In the core it is no more than this.

## 6.5 The most important instructions (RV32I)

A selection – the complete list is in [Appendix A](A-befehlsreferenz.md):

**Compute (register-register, R-format):**
`ADD, SUB, AND, OR, XOR, SLL` (shift left), `SRL/SRA` (shift right),
`SLT` (set-less-than, comparison).

**Compute with a constant (I-format):**
`ADDI, ANDI, ORI, XORI, SLLI, SRLI, SLTI`.

**Memory:**
- Load (I-format): `LW` (word), `LH/LHU` (halfword), `LB/LBU` (byte).
- Store (S-format): `SW, SH, SB`.

**Constants into a register:**
- `LUI` (Load Upper Immediate) – loads the upper 20 bits.
- `AUIPC` (Add Upper Immediate to PC) – for PC-relative addresses.

**Branches/jumps:**
- `JAL/JALR` – function call (jumps, stores the return address in `rd`).
- `BEQ, BNE, BLT, BGE, BLTU, BGEU` – conditional branches (compare + branch).

**System:**
- `ECALL` – calls the next higher level (e.g. kernel or SBI). This is the
  "system call".
- `EBREAK` – breakpoint (for debuggers).

## 6.6 The extensions in brief

- **M (Chapter 8):** `MUL, MULH, DIV, DIVU, REM, REMU` – multiplication (also of the
  high half) and division/remainder, with/without sign.
- **A (Chapter 9):** `LR.W/SC.W` (Load-Reserved/Store-Conditional, for locks)
  and `AMO*` (atomic read-modify-write operations: swap, add, and, or, min,
  max …). Important for multicore/operating systems.
- **Zicsr (Chapter 10):** `CSRRW, CSRRS, CSRRC` – reading/writing the
  control-and-status registers.

## 6.7 The CSRs: control and status

Besides the 32 normal registers there are **control-and-status registers (CSRs)** –
special registers for system control. Each has a 12-bit address. The ones most
important for us:

| CSR | Purpose |
|-----|-------|
| `mstatus`/`sstatus` | global status (interrupts on/off, privilege) |
| `mtvec`/`stvec` | address of the trap handler |
| `mepc`/`sepc` | where a trap interrupted (return point) |
| `mcause`/`scause` | *why* a trap happened |
| `mie`/`mip` | interrupt enable/status |
| `satp` | MMU control (page table root) |
| `mtval`/`stval` | additional info about the trap (e.g. the faulting address) |
| `time`,`cycle`,`instret` | counters (time, clocks, instructions) |

CSRs are the nervous system for traps, privileges and the MMU – Part II, Chapter 10/11
covers them in detail.

## 6.8 Privilege levels

RISC-V knows three privilege levels, from low to high:

```
   U (User)        ← Nutzerprogramme, am wenigsten Rechte
   S (Supervisor)  ← das Betriebssystem (Linux-Kernel)
   M (Machine)     ← die Firmware (unsere SBI), volle Kontrolle
```

The processor remembers the current level. Certain instructions/CSRs are only allowed in
higher levels. Transitions happen in a controlled way: *upward* via `ECALL`
or a trap, *downward* via `mret`/`sret`. This is the basis of protection and
operating systems (Chapter 10).

## 6.9 Why "without C" is important for us

The C extension allows **16-bit instructions** (mixed with 32-bit). That saves
space but complicates the fetch/decode enormously (instructions can lie at odd
halfword boundaries). Our core decodes **only 32-bit instructions**. Consequence: the
*software* too (including the Linux kernel) must be compiled **without C**, otherwise there would be
"illegal instruction" errors. This reaches all the way into the kernel configuration
([Chapter 19](19-kernel-bauen.md)) – one of the trickiest pitfalls of the project.

## 6.10 `misa` – the processor introduces itself

There is a CSR called `misa` in which the processor *reports* which extensions
it has. Our core reports `RV32IMASU` there (base I, plus M, A, supervisor mode
S, user mode U). Linux reads this out to know what it can work with. That
our `misa` correctly reports the supervisor and user levels was a prerequisite
for Linux to start at all.

## 6.11 Summary

- RISC-V is an **open, modular RISC architecture**: base `I` plus
  extensions (`M, A, Zicsr, C …`). We build **RV32IMA + Zicsr**, without `C`.
- **32 registers** (`x0`=0) with ABI roles; all instructions are **32 bits wide** in
  one of six formats – that makes decode simple (just bit selection).
- There are compute, memory, branch and system instructions; `ECALL` is the
  system call.
- **CSRs** control traps, interrupts, privileges and the MMU.
- Three **privilege levels** M/S/U are the basis for operating systems.
- **"Without C"** is a pervasive design decision – all the way into the kernel build.

With that the foundation is laid. In **Part II** we now really build the processor
– starting with the RV32I base core.

---

*Continue with [Chapter 7 – RV32I: the base core (M1)](07-rv32i-kern.md).*
