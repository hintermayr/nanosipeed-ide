# G7 – Machine Language, Assembler and the ELF Format

The processor from Part II understands exactly one thing: **32-bit numbers**
that it interprets as instructions ([Chapter 6](06-riscv-isa.md)). Nobody writes
software as a bare column of numbers, though. Between the readable source text
and what sits in the instruction RAM stands an entire translation chain. This
chapter connects the three levels that have so far been discussed separately:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 150" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="40.0" y="40.0" width="180.0" height="52.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="130.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Assembly text</text>
  <text x="130.0" y="82.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace">addi x1,x0,5</text>
  <rect x="250.0" y="40.0" width="180.0" height="52.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Machine code</text>
  <text x="340.0" y="82.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace">0x00500093</text>
  <rect x="460.0" y="40.0" width="180.0" height="52.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="550.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">ELF file</text>
  <text x="550.0" y="82.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace">bootlx.elf</text>
  <line x1="222.0" y1="66.0" x2="224.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="224.0,66.0 217.0,69.8 217.0,62.2" fill="#3a5a8c"/>
  <line x1="248.0" y1="66.0" x2="246.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="246.0,66.0 253.0,62.2 253.0,69.8" fill="#3a5a8c"/>
  <line x1="222.0" y1="66.0" x2="248.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="432.0" y1="66.0" x2="434.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="434.0,66.0 427.0,69.8 427.0,62.2" fill="#3a5a8c"/>
  <line x1="458.0" y1="66.0" x2="456.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="456.0,66.0 463.0,62.2 463.0,69.8" fill="#3a5a8c"/>
  <line x1="432.0" y1="66.0" x2="458.0" y2="66.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="340.0" y="122.0" text-anchor="middle" fill="#10233f" font-size="11">the same information &#8211; just three notations</text>
</svg>

Chapter 6 listed the **instructions**. G7 shows *how* `addi x1,x0,5` becomes the
number `0x00500093`, how the translator packs that into an `.elf` file, and how
we finally extract the `firmware.hex` that our core reads in via `$readmemh`.
The ISA table is **not** repeated here – it lives in Chapter 6 and
[Appendix A](A-befehlsreferenz.md).

## G7.1 Four levels between human and gate

On its way to the hardware, a program passes through several representations.
Each one is the same information, just written differently:

| Level | Example | Produced by |
|-------|---------|-------------|
| High-level language (C) | `x = 5;` | human |
| Assembly (text) | `addi a0, zero, 5` | compiler (`gcc -S`) |
| Machine code (numbers) | `0x00500093` | assembler (`as`) |
| Bits in RAM | `…0000 1001 0011` | loaded by `$readmemh` |

The crucial point of this chapter: **assembly is not a separate instruction set,
but merely the readable text form of machine code.** Every assembly line (apart
from the pseudo-instructions in G7.6) corresponds to *exactly one* 32-bit word.
There is no magic in between – just a different notation for the same number.

💡 **Background – why learn to read assembly at all?** For everyday work we write
C. But at the edges of the project – the boot code `bootlx.elf`, the SBI trap
handler, an "illegal instruction" crash – the last bit matters. Then we
disassemble (G7.8) and need to be able to read machine code. The MMU debugging in
[Chapter 11](11-mmu-sv32.md) would have been hopeless without `objdump`.

## G7.2 The six instruction formats as a bit construction kit

Chapter 6 showed that every RV32I instruction is **32 bits wide** and belongs to
one of six formats – R, I, S, B, U, J. The formats differ only in *where* in the
32-bit word the fields sit. Five kinds of fields appear:

- `opcode` (7 bits, always `[6:0]`) – the coarse instruction class.
- `funct3` (3 bits) and `funct7` (7 bits) – the fine distinction within a
  class.
- `rd` (5 bits) – the destination register (0–31).
- `rs1`, `rs2` (5 bits each) – the source registers.
- `imm` – a constant embedded in the instruction, assembled differently in each
  format.

📐 **Diagram – the six formats and their field layout:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 250" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="70.0" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">31</text>
  <text x="177.2" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">25|24</text>
  <text x="253.8" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">20|19</text>
  <text x="330.3" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">15|14</text>
  <text x="376.3" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">12|11</text>
  <text x="452.8" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">7|6</text>
  <text x="560.0" y="38.0" text-anchor="middle" fill="#3a5a8c" font-size="8">0</text>
  <text x="38.0" y="65.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">R</text>
  <rect x="70.0" y="48.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="123.6" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">funct7</text>
  <rect x="177.2" y="48.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="215.5" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">rs2</text>
  <rect x="253.8" y="48.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="292.0" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">rs1</text>
  <rect x="330.3" y="48.0" width="45.9" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="353.3" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">f3</text>
  <rect x="376.2" y="48.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">rd</text>
  <rect x="452.8" y="48.0" width="107.2" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="65.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="65.0" text-anchor="start" fill="#3a5a8c" font-size="9">ADD, SUB, AND</text>
  <text x="38.0" y="97.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">I</text>
  <rect x="70.0" y="80.0" width="183.8" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="161.9" y="97.0" text-anchor="middle" fill="#10233f" font-size="9">imm[11:0]</text>
  <rect x="253.8" y="80.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="292.0" y="97.0" text-anchor="middle" fill="#10233f" font-size="9">rs1</text>
  <rect x="330.3" y="80.0" width="45.9" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="353.3" y="97.0" text-anchor="middle" fill="#10233f" font-size="9">f3</text>
  <rect x="376.2" y="80.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="97.0" text-anchor="middle" fill="#10233f" font-size="9">rd</text>
  <rect x="452.8" y="80.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="97.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="97.0" text-anchor="start" fill="#3a5a8c" font-size="9">ADDI, LW, JALR</text>
  <text x="38.0" y="129.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">S</text>
  <rect x="70.0" y="112.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="123.6" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">imm[11:5]</text>
  <rect x="177.2" y="112.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="215.5" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">rs2</text>
  <rect x="253.8" y="112.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="292.0" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">rs1</text>
  <rect x="330.3" y="112.0" width="45.9" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="353.3" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">f3</text>
  <rect x="376.2" y="112.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">imm[4:0]</text>
  <rect x="452.8" y="112.0" width="107.2" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="129.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="129.0" text-anchor="start" fill="#3a5a8c" font-size="9">SW, SH, SB</text>
  <text x="38.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">B</text>
  <rect x="70.0" y="144.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="123.6" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">imm12|10:5</text>
  <rect x="177.2" y="144.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="215.5" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">rs2</text>
  <rect x="253.8" y="144.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="292.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">rs1</text>
  <rect x="330.3" y="144.0" width="45.9" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="353.3" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">f3</text>
  <rect x="376.2" y="144.0" width="76.6" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">imm4:1|11</text>
  <rect x="452.8" y="144.0" width="107.2" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="161.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="161.0" text-anchor="start" fill="#3a5a8c" font-size="9">BEQ, BNE (branches)</text>
  <text x="38.0" y="193.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">U</text>
  <rect x="70.0" y="176.0" width="306.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="223.1" y="193.0" text-anchor="middle" fill="#10233f" font-size="9">imm[31:12]</text>
  <rect x="376.2" y="176.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="193.0" text-anchor="middle" fill="#10233f" font-size="9">rd</text>
  <rect x="452.8" y="176.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="193.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="193.0" text-anchor="start" fill="#3a5a8c" font-size="9">LUI, AUIPC</text>
  <text x="38.0" y="225.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">J</text>
  <rect x="70.0" y="208.0" width="306.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="223.1" y="225.0" text-anchor="middle" fill="#10233f" font-size="9">imm[20|10:1|11|19:12]</text>
  <rect x="376.2" y="208.0" width="76.6" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="414.5" y="225.0" text-anchor="middle" fill="#10233f" font-size="9">rd</text>
  <rect x="452.8" y="208.0" width="107.2" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="506.4" y="225.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="566.0" y="225.0" text-anchor="start" fill="#3a5a8c" font-size="9">JAL</text>
</svg>

You can see the system behind it:

- `opcode`, `rd`, `rs1`, `rs2`, `funct3` sit **always in the same place** –
  regardless of the format they appear in. That is precisely why our decode in
  [K1.3](K1-code-rv32i.md) could cut the fields out *unconditionally*, before it
  is even clear which instruction is present.
- Only the **immediate bits** move around. R instructions need no constant, I/S/B
  have small (12-bit) constants, U/J large (20-bit) constants.

⚠️ **The "crooked" immediate layout.** In B and J, the immediate bits appear to
be scattered wildly across the word (`imm[12|10:5|…|11]`). This is not a mistake
but deliberate: RISC-V keeps the `rs1`, `rs2`, `rd` bits in fixed positions and
shifts the constant around them instead. Confusing for humans, but a win for the
**hardware** – the sign bit `imm[31]` is always at the top, and the decoder needs
less wiring. This very fragmentation is mirrored in the `imm_b`/`imm_j` lines of
[K1.4](K1-code-rv32i.md).

## G7.3 One instruction, worked out: `addi x1, x0, 5`

Let us take what is probably the simplest useful instruction: "Load the number 5
into register `x1`." In assembly:

```asm
    addi  x1, x0, 5      # x1 = x0 + 5 = 0 + 5 = 5
```

`addi` is an **I-format** instruction (arithmetic with a constant). We need five
values, which we read off from Chapter 6 / Appendix A:

| Field | Value | Bits | Origin |
|-------|-------|------|--------|
| `opcode` | OP-IMM | `0010011` | class "arithmetic with immediate" |
| `funct3` | ADD | `000` | distinguishes ADDI from ANDI, ORI … |
| `rd` | x1 | `00001` | destination register 1 |
| `rs1` | x0 | `00000` | source register 0 |
| `imm` | 5 | `000000000101` | the constant (12 bits, signed) |

Now we put the fields into their places (I-format from G7.2):

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 212" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="70.0" y="46.0" width="183.8" height="32.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="161.9" y="66.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">000000000101</text>
  <text x="161.9" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">imm[11:0] = 5</text>
  <rect x="253.8" y="46.0" width="76.6" height="32.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="292.0" y="66.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">00000</text>
  <text x="292.0" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">rs1 = x0</text>
  <rect x="330.3" y="46.0" width="45.9" height="32.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="353.3" y="66.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">000</text>
  <text x="353.3" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">f3</text>
  <rect x="376.2" y="46.0" width="76.6" height="32.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="414.5" y="66.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">00001</text>
  <text x="414.5" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">rd = x1</text>
  <rect x="452.8" y="46.0" width="107.2" height="32.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="506.4" y="66.0" text-anchor="middle" fill="#10233f" font-size="10" font-family="DejaVu Sans Mono,monospace">0010011</text>
  <text x="506.4" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">opcode</text>
  <text x="70.0" y="122.0" text-anchor="start" fill="#10233f" font-size="10">as one continuous 32-bit number:</text>
  <text x="340.0" y="142.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace">0000 0000 0101 0000 0000 0000 1001 0011</text>
  <text x="340.0" y="160.0" text-anchor="middle" fill="#3a5a8c" font-size="11" font-family="DejaVu Sans Mono,monospace">0&#9;&#9;0&#9;&#9;5&#9;&#9;0&#9;&#9;0&#9;&#9;0&#9;&#9;9&#9;&#9;3</text>
  <rect x="270.0" y="172.0" width="140.0" height="28.0" fill="#eaf0fa" stroke="#b23b3b" stroke-width="1.8"/>
  <text x="340.0" y="191.0" text-anchor="middle" fill="#b23b3b" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">0x00500093</text>
</svg>

The result:

```
   addi x1, x0, 5   →   0x00500093
```

🔧 **Check it yourself.** You do not have to take this on faith – you can have
the toolchain show it to you. A single line of assembly, assembled and
disassembled again:

```bash
echo 'addi x1, x0, 5' | riscv-none-elf-as -march=rv32i -o t.o -
riscv-none-elf-objdump -d t.o
#   0:   00500093    addi    ra,zero,5
```

`objdump` shows the address on the left (`0:`), then the machine word `00500093`,
then the back-translation. (That `x1` appears as `ra` and `x0` as `zero` is the
ABI from the next section.) The number matches our hand calculation – assembly
text and machine code really are the same thing.

💡 **The 5 as a 12-bit constant.** Why can only constants from −2048 to +2047 fit
directly into an `addi`? Because the `imm` field in the I-format has only 12
bits. Larger values need two instructions (`lui` + `addi`) – which is exactly
what lies behind the pseudo-instruction `li` in G7.6.

## G7.4 The register ABI: names and roles

The hardware knows only `x0`…`x31`. Which *role* a register plays is not decided
by the processor but by the **ABI** (Application Binary Interface) – a pure
software convention ([Chapter 5.2](05-prozessor-grundlagen.md)). So that
separately compiled parts (our C code, the SBI, later the Linux kernel)
understand each other, they all follow the same names and rules:

| Register | ABI | Role | saved by |
|----------|-----|------|----------|
| x0 | `zero` | hard-wired 0 | — |
| x1 | `ra` | return address | caller |
| x2 | `sp` | stack pointer | callee |
| x3 | `gp` | global pointer | — |
| x4 | `tp` | thread pointer | — |
| x5–x7 | `t0`–`t2` | temporary | caller |
| x8 | `s0`/`fp` | saved / frame pointer | callee |
| x9 | `s1` | saved | callee |
| x10–x11 | `a0`–`a1` | arguments **and** return value | caller |
| x12–x17 | `a2`–`a7` | further arguments | caller |
| x18–x27 | `s2`–`s11` | saved | callee |
| x28–x31 | `t3`–`t6` | temporary | caller |

The **calling convention** in short:

- The **arguments** of a function go in `a0`–`a7` (up to eight; more end up on
  the stack).
- The **return value** comes back in `a0` (a second 32-bit word, if needed, in
  `a1`).
- The **return address** is in `ra` – `jal`/`jalr` store it there
  ([K1.10](K1-code-rv32i.md)), `ret` jumps back to it.
- **caller-saved** (`t*`, `a*`, `ra`): whoever calls a function must save these
  registers themselves if they need them across the call – the called function
  may overwrite them.
- **callee-saved** (`s*`, `sp`): whoever uses them must save them on the stack at
  the start and restore them at the end – the caller may rely on them coming back
  unchanged.

💡 **Where this concretely shows up.** When jumping into the Linux kernel, our SBI
passes the hart ID in `a0` and the device-tree pointer in `a1` – the fixed boot
convention ([Chapter 6.3](06-riscv-isa.md)). Had we picked a different register,
the kernel would grab at nothing. The ABI is invisible until you violate it.

## G7.5 A small program in both languages

How C code and assembly relate is shown by a function that adds two numbers. On
top the C, below what the compiler (`gcc -S`) makes of it:

```c
int add(int a, int b) {        // a arrives in a0, b in a1
    return a + b;              // the result must go to a0
}
```

```asm
add:
    add   a0, a0, a1     # a0 = a0 + a1  (return value in a0)
    ret                  # = jalr x0, 0(ra)  → back to the caller
```

You can read the ABI directly: the two arguments *are already in* `a0` and `a1`
(that is how the caller put them there), the result must go to `a0`, and `ret`
jumps back to the address in `ra`. An `add a0,a0,a1` is R-format and becomes
`0x00b50533` – a single 32-bit number for the whole computation.

⚠️ **Compiler output is not 1:1 our handwriting.** With optimization (`-O1`, as
our boot code uses it) `gcc` reorders instructions, keeps values in registers
and drops what is superfluous. The *generated* assembly can therefore look
different from what you expect – equivalent, but not literal. If you want to know
exactly what runs, disassemble the finished `.elf` (G7.8), not the source.

## G7.6 Pseudo-instructions: convenience for humans

Some things one writes constantly, but they have no machine instruction of their
own. For these there are **pseudo-instructions**: readable shorthands that the
assembler maps to one or more *real* instructions. They exist only in the text –
the machine code always contains a regular RV32I instruction.

| Pseudo-instruction | Meaning | becomes | Trick |
|--------------------|---------|---------|-------|
| `nop` | do nothing | `addi x0, x0, 0` | result to `x0` = discarded |
| `mv rd, rs` | copy | `addi rd, rs, 0` | plus 0 |
| `li rd, 5` | load small number | `addi rd, x0, 5` | from `x0`=0 |
| `li rd, 0x12345` | load large number | `lui rd, …` + `addi rd, rd, …` | upper + lower part |
| `j target` | jump | `jal x0, target` | return address to `x0` = discarded |
| `ret` | return | `jalr x0, 0(ra)` | jump to `ra` |
| `not rd, rs` | bitwise NOT | `xori rd, rs, -1` | XOR with all ones |
| `beqz rs, target` | jump if 0 | `beq rs, x0, target` | compare with `x0` |

Almost all of these tricks use the special register `x0`: writing to `x0`
**discards** the result (that is why `j` is a `jal` whose return address nobody
stores), and reading from `x0` **yields 0** (that is why `li rd, 5` is an
`addi rd, x0, 5`). The `x0` trick from [Chapter 5.2](05-prozessor-grundlagen.md)
pays off twice here.

💡 **`li` with large numbers – two instructions.** Because an `addi` can hold only
12 bits of constant (G7.3), the assembler splits a 32-bit number: `lui` loads the
upper 20 bits, `addi` adds the lower 12. One line of text thus becomes **two**
machine words – the rare case where an assembly line does *not* correspond 1:1 to
a 32-bit word.

## G7.7 The ELF format: the packaging of machine code

The assembler does not simply produce a stream of numbers but a structured file
in **ELF format** (*Executable and Linkable Format*) – the standard for
executable files on Linux and in the embedded world. Our `riscv-none-elf-gcc`
produces `bootlx.elf`, the Linux kernel is an ELF, and every compiled C program
is one. An ELF file consists of three parts:

📐 **Diagram – structure of an ELF file:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 430" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="128.0" y="24.0" text-anchor="start" fill="#10233f" font-size="12" font-weight="bold">bootlx.elf</text>
  <rect x="120.0" y="30.0" width="440.0" height="380.0" fill="none" stroke="#1a3a6b" stroke-width="1.8"/>
  <rect x="150.0" y="56.0" width="380.0" height="52.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="76.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">ELF-Header</text>
  <text x="340.0" y="94.0" text-anchor="middle" fill="#10233f" font-size="9">Magic 0x7F 'ELF', 32-bit, RISC-V, entry point</text>
  <line x1="340.0" y1="110.0" x2="340.0" y2="122.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,122.0 336.2,115.0 343.8,115.0" fill="#3a5a8c"/>
  <rect x="150.0" y="124.0" width="380.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="142.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Program header table</text>
  <text x="340.0" y="158.0" text-anchor="middle" fill="#10233f" font-size="9">Segments: what gets loaded where</text>
  <line x1="340.0" y1="170.0" x2="340.0" y2="182.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,182.0 336.2,175.0 343.8,175.0" fill="#3a5a8c"/>
  <rect x="150.0" y="184.0" width="380.0" height="150.0" fill="#ffffff" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="202.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Sections</text>
  <rect x="166.0" y="212.0" width="348.0" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="340.0" y="229.0" text-anchor="middle" fill="#10233f" font-size="10">.text &#8212; program code</text>
  <rect x="166.0" y="242.0" width="348.0" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="340.0" y="259.0" text-anchor="middle" fill="#10233f" font-size="10">.rodata &#8212; constants</text>
  <rect x="166.0" y="272.0" width="348.0" height="26.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="340.0" y="289.0" text-anchor="middle" fill="#10233f" font-size="10">.data &#8212; initialized variables</text>
  <rect x="166.0" y="302.0" width="348.0" height="26.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="340.0" y="319.0" text-anchor="middle" fill="#10233f" font-size="10">.bss &#8212; zero variables (size only)</text>
  <line x1="340.0" y1="336.0" x2="340.0" y2="348.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,348.0 336.2,341.0 343.8,341.0" fill="#3a5a8c"/>
  <rect x="150.0" y="350.0" width="380.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="368.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Section header table</text>
  <text x="340.0" y="384.0" text-anchor="middle" fill="#10233f" font-size="9">for linker &amp; tools</text>
</svg>

The most important components:

- **ELF header** (right at the front): begins with the identifier
  `0x7F 'E' 'L' 'F'` (the "magic number"), followed by the architecture (RISC-V),
  bit width (32), endianness – and the **entry point** (`entry`), i.e. the
  address at which execution begins.
- **Sections** – the structuring by content:

| Section | Content | in RAM |
|---------|---------|--------|
| `.text` | the machine code (the instructions) | yes, read-only |
| `.rodata` | constant data (`const`, strings) | yes, read-only |
| `.data` | variables preset with values | yes, writable |
| `.bss` | variables that start at 0 | yes – takes up space, but is **not** in the file (only the size) |

- **Segments** / program headers: whereas sections are meant for the *linker*,
  **segments** summarize what the *loader* has to copy where at run time (e.g.
  "load 0x2000 bytes to address 0x80000000, of which executable"). Several
  sections can sit in one segment.

💡 **Why `.bss` is not in the file.** An array of a thousand zeros does not need to
be stored as a thousand zero bytes – a note saying "reserve a thousand bytes and
set them to 0" is enough. That keeps ELF files small. The startup code (or the
loader) zeroes the `.bss` region before `main` runs.

## G7.8 From the `.elf` to `firmware.hex` – our path

Our FPGA core cannot read an ELF file. At startup it simply wants to find **raw
32-bit words** in the instruction RAM ([K1.9](K1-code-rv32i.md) starts at PC 0).
The ELF structure – headers, section tables, symbol names – is mere ballast to
the hardware. So we peel out the pure machine code. Exactly this three-step
process is done by our build script `build_boot_linux.sh`:

📐 **Diagram – the toolchain from C into the RAM:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 390" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="50.0" y="30.0" width="230.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="165.0" y="51.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">bootlx.c</text>
  <text x="165.0" y="68.0" text-anchor="middle" fill="#10233f" font-size="9">(C source)</text>
  <rect x="50.0" y="104.0" width="230.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="165.0" y="125.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">bootlx.elf</text>
  <text x="165.0" y="142.0" text-anchor="middle" fill="#10233f" font-size="9">(header + sections)</text>
  <rect x="50.0" y="178.0" width="230.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="165.0" y="199.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">bootlx.bin</text>
  <text x="165.0" y="216.0" text-anchor="middle" fill="#10233f" font-size="9">(raw bytes, no header)</text>
  <rect x="50.0" y="252.0" width="230.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="165.0" y="273.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">firmware.hex</text>
  <text x="165.0" y="290.0" text-anchor="middle" fill="#10233f" font-size="9">(ASCII hex, one word/line)</text>
  <rect x="50.0" y="326.0" width="230.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="165.0" y="347.0" text-anchor="middle" fill="#10233f" font-size="12" font-family="DejaVu Sans Mono,monospace" font-weight="bold">Befehls-RAM</text>
  <text x="165.0" y="364.0" text-anchor="middle" fill="#10233f" font-size="9">(in the FPGA)</text>
  <line x1="165.0" y1="78.0" x2="165.0" y2="104.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="165.0,104.0 161.2,97.0 168.8,97.0" fill="#3a5a8c"/>
  <text x="300.0" y="95.0" text-anchor="start" fill="#3a5a8c" font-size="10" font-family="DejaVu Sans Mono,monospace">riscv-none-elf-gcc  (-march=rv32ima_zicsr -mabi=ilp32)</text>
  <line x1="165.0" y1="152.0" x2="165.0" y2="178.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="165.0,178.0 161.2,171.0 168.8,171.0" fill="#3a5a8c"/>
  <text x="300.0" y="169.0" text-anchor="start" fill="#3a5a8c" font-size="10" font-family="DejaVu Sans Mono,monospace">riscv-none-elf-objcopy -O binary</text>
  <line x1="165.0" y1="226.0" x2="165.0" y2="252.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="165.0,252.0 161.2,245.0 168.8,245.0" fill="#3a5a8c"/>
  <text x="300.0" y="243.0" text-anchor="start" fill="#3a5a8c" font-size="10" font-family="DejaVu Sans Mono,monospace">python3 bin2hex.py</text>
  <line x1="165.0" y1="300.0" x2="165.0" y2="326.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="165.0,326.0 161.2,319.0 168.8,319.0" fill="#3a5a8c"/>
  <text x="300.0" y="317.0" text-anchor="start" fill="#3a5a8c" font-size="10" font-family="DejaVu Sans Mono,monospace">$readmemh</text>
</svg>

Step by step – the real commands from the project:

```bash
# 1) Compile + link:  C  →  ELF
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    ... -o bootlx.elf  bootlx.c

# 2) Extract only the machine code:  ELF  →  raw binary image
riscv-none-elf-objcopy -O binary bootlx.elf bootlx.bin

# 3) Convert to ASCII hex (one word per line):  BIN  →  HEX
python3 -I bin2hex.py bootlx.bin firmware.hex
```

What happens here:

1. **`riscv-none-elf-gcc`** compiles the C code and links it into `bootlx.elf`.
   `-march=rv32ima_zicsr` selects exactly our instruction set (RV32IMA + Zicsr,
   **without C**, see [Chapter 6.9](06-riscv-isa.md)!), `-mabi=ilp32` the calling
   convention from G7.4.
2. **`objcopy -O binary`** throws away the entire ELF packaging – headers,
   section tables, symbols – and writes **only** the loaded sections (`.text`,
   `.rodata`, `.data`) as a bare byte sequence into `bootlx.bin`. That is exactly
   what should sit in RAM starting at address 0.
3. **`bin2hex.py`** splits the bytes into 32-bit words and writes them as
   hexadecimal lines into `firmware.hex`.

The `firmware.hex` looks like this – and here the circle closes back to G7.3:

```
00500093
...
```

4. In the Verilog simulation (and in the bitstream), **`$readmemh`** loads this
   file into the instruction-RAM array at startup:

```verilog
   reg [31:0] mem [0:N-1];
   initial $readmemh("firmware.hex", mem);   // fills the RAM before clock 1
```

From then on the PC points to 0, the core fetches the first word `0x00500093`,
decodes it as `addi x1,x0,5` – and the journey from transistor to software is
continuous in both directions.

⚠️ **`objcopy` arranges nothing – the linker does.** That `.text` lands at address
0 (and not, say, `.data`) is determined by the **linker script** in the gcc call,
not by `objcopy`. `objcopy -O binary` copies the sections stubbornly in the order
of their load addresses. If the layout is wrong, the core starts in nothingness.
The linker script and the startup code are therefore project files that one
rarely turns, but only with care (see [S5 – Building Linux yourself](S5-linux-selbst-bauen.md)
and [S8](S8-linux-build-make-detail.md)).

## G7.9 The tools for looking inside

The `riscv-none-elf` toolchain includes programs that make ELF files *readable*.
They produce nothing – they show what is inside, and are invaluable when
debugging:

| Tool | Purpose | typical invocation |
|------|---------|--------------------|
| `objdump -d` | **Disassemble**: machine code → assembly (with addresses) | `riscv-none-elf-objdump -d bootlx.elf` |
| `nm` | **Symbol table**: which functions/variables sit at which address | `riscv-none-elf-nm bootlx.elf` |
| `readelf -a` | **ELF internals**: header, sections, segments, entry point | `riscv-none-elf-readelf -a bootlx.elf` |
| `size` | Size of `.text`/`.data`/`.bss` – does it fit in RAM? | `riscv-none-elf-size bootlx.elf` |

When do you need which?

- **`objdump -d`** is the most important tool of this chapter: it translates
  machine code back into assembly – exactly the reverse direction of G7.3. With
  an "illegal instruction" trap you find out *which* word the core disliked
  (often a C instruction that crept in by accident, see
  [Chapter 6.9](06-riscv-isa.md)).
- **`nm`** answers "where is `main`?" or "why is the symbol duplicated?".
- **`readelf`** shows the entry point and the segment layout – useful to check
  that `.text` really begins at the expected address before `objcopy` strikes.
- **`size`** tells you in one line whether the code still fits into our scarce
  boot RAM.

🔧 **The reflex for every hardware-software puzzle.** When the core "goes
haywire", the first question is almost always: *Is the code I think I am running
really running?* An `objdump -d` on the `.elf` and a look into `firmware.hex`
settle that in seconds – the number in RAM does not lie.

## G7.10 Summary

- **Assembly** is just the readable **text form of machine code** – every line
  (except some pseudo-instructions) is exactly one 32-bit word.
- The six formats **R/I/S/B/U/J** determine *where* `opcode`, `funct`, `rd`,
  `rs1`, `rs2` and `imm` sit in the word. Register and function fields are always
  in the same place – only the constant moves. That makes the decode in
  [K1.3](K1-code-rv32i.md) so simple.
- Worked out: `addi x1,x0,5` → **`0x00500093`**; the fields can be assembled bit
  by bit and verified with `objdump`.
- The **ABI** (`zero/ra/sp/a0…`, arguments in `a0`–`a7`, return in `a0`,
  caller-/callee-saved) is a software convention, not a hardware constraint – but
  binding as soon as separately compiled parts work together.
- **Pseudo-instructions** (`li, mv, j, nop, ret`) are convenient shorthands that
  are mapped to real instructions – mostly using the `x0` trick.
- The **ELF format** packages the code into a header, sections (`.text/.rodata/
  .data/.bss`) and segments with an entry point.
- Our path: `riscv-none-elf-gcc` → `bootlx.elf`, then **`objcopy -O binary`** →
  raw image, **`bin2hex`** → `firmware.hex`, which **`$readmemh`** loads into
  RAM. `objdump`, `nm`, `readelf` can look inside at any time.

With that, the bridge between the ISA from [Chapter 6](06-riscv-isa.md) and real
software is built: we can encode an instruction by hand, disassemble it and
follow it all the way into the instruction RAM. This understanding carries
through the entire code walkthrough in [Part VIII](K1-code-rv32i.md) and the
Linux build in [S5](S5-linux-selbst-bauen.md)/[S8](S8-linux-build-make-detail.md).

---

*Continue with [G8 – From the C Program to the Running Process](G8-c-zum-prozess.md).*
