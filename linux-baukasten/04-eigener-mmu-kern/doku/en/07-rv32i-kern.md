# Chapter 7 – RV32I: the base core (milestone M1)

Now we build the first real processor: an **RV32I core** that executes the
base integer instructions. File: `rv32i_core.v`. Everything later (M, A, CSRs,
MMU) builds on it.

## 7.1 The goal of M1

A core that correctly executes a real program – proven by having it run the **same** mini kernel as a proven reference processor (PicoRV32) and
produce the **same** output. That is the differential test: if the output matches
byte for byte, our core works correctly.

## 7.2 Architecture decision: multicycle

As explained in [Chapter 5](05-prozessor-grundlagen.md), our core is
**multicycle**: an instruction runs through several states (clocks). That is simpler
and safer than a pipeline. The core speaks the **PicoRV32 memory bus**
(`mem_valid/mem_ready/…`), so that we can swap it directly against PicoRV32 and
compare.

## 7.3 The state machine

The heart is an FSM. The most important states (later more are added for M/A/MMU):

```
   S_FETCH  → Befehl anfordern (mem_valid=1, addr=PC)
   S_FWAIT  → auf mem_ready warten, Befehl in 'ir' übernehmen
   S_EXEC   → dekodieren + ausführen (ALU, Register schreiben, PC setzen)
   S_LWAIT  → bei Lade-Befehlen: auf Daten warten
   S_SWAIT  → bei Speicher-Befehlen: auf Quittung warten
```

📐 **Diagram – the M1 FSM:**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: mem_valid
    S_FWAIT --> S_EXEC: mem_ready (ir loaded)
    S_EXEC --> S_FETCH: compute/branch instruction
    S_EXEC --> S_LWAIT: load instruction (LW/LB/...)
    S_EXEC --> S_SWAIT: store instruction (SW/SB/...)
    S_LWAIT --> S_FETCH: data arrived
    S_SWAIT --> S_FETCH: acknowledged
```

These five states are the heart of the M1 machine; in later milestones
more are added (`S_DIV` for the division, `S_AMO_LD`/`S_AMO_ST`/`S_SC_ST` for atomics,
`S_TR_L1W`/`S_TR_L2W`/`S_TR_AD` for the MMU page walk) – together the **12 states**
from Chapter KS. What is important is the basic pattern already visible here: **every
path ends back in `S_FETCH`**, and before every new instruction there is guaranteed to be a
fresh fetch cycle. This way the machine can never "get stuck".

### 7.3.1 The datapath of our core

The multicycle structure means: there is only **one** set of hardware (one ALU, one
register file, one bus connection), and the FSM switches it to a
different task each clock. The control unit is therefore the "conductor" that decides which edge
of the datapath is currently active. The following picture shows the same datapath as in
Chapter 5, but with the FSM explicitly laid over it as the clock source:

📐 **Diagram – datapath and control unit of the M1 core:**

```mermaid
flowchart LR
    FSM["Control unit · FSM · clock and enables"] -->|controls| PC["PC"]
    PC -->|address in S_FETCH| BUS["Memory bus · mem_valid to mem_ready"]
    BUS -->|instruction in S_FWAIT| IR["IR · instruction register"]
    IR --> DEC["Decoder · fields and immediates"]
    DEC -->|rs1 rs2| RF["Register file · 32 x 32"]
    RF --> ALU["ALU · ADD SUB AND OR SLT shift"]
    DEC -->|immediate| ALU
    ALU -->|result in S_EXEC| RF
    ALU -->|new PC on branch| PC
    DEC -->|load or store| BUS
    BUS -->|read data in S_LWAIT| RF
    FSM -->|starts access| BUS
```

## 7.4 FETCH – fetching the instruction

In the state `S_FETCH` the CPU places the PC as the address and requests an access:
```verilog
S_FETCH: begin
    mem_addr  <= pc;
    mem_wstrb <= 4'b0;     // 0 = Lesen
    mem_valid <= 1'b1;
    mem_instr <= 1'b1;     // "das ist ein Befehlsabruf"
    state     <= S_FWAIT;
end
```
In `S_FWAIT` it waits until `mem_ready` comes and takes over the instruction:
```verilog
S_FWAIT: if (mem_ready) begin
    ir        <= mem_rdata;   // der 32-Bit-Befehl
    mem_valid <= 1'b0;
    state     <= S_EXEC;
end
```

## 7.5 DECODE – splitting the instruction

Decoding is pure bit selection (see [Chapter 6](06-riscv-isa.md)):
```verilog
wire [6:0] opcode = ir[6:0];
wire [4:0] rd     = ir[11:7];
wire [2:0] funct3 = ir[14:12];
wire [4:0] rs1    = ir[19:15];
wire [4:0] rs2    = ir[24:20];
wire [6:0] funct7 = ir[31:25];
```
In addition, the **immediate values** are assembled depending on the format (I/S/B/U/J).
Example I-format (sign-extended to 32 bits):
```verilog
wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
```
`{20{ir[31]}}` repeats the sign bit 20 times – thus 12 bits become a
correct signed 32-bit number.

The beauty of RISC-V is that the **positions** of `rd`, `rs1`, `rs2`, `funct3`
and `opcode` lie the same in *all* formats. The decoder therefore never has to "search" for them
– it always cuts out the same bits, and only the **immediate formation** depends
on the format (I, S, B, U, J). The following picture shows how a 32-bit instruction in the IR
splits into its fields and how the one immediate value is formed from it:

📐 **Diagram – processing of the instruction fields:**

```mermaid
flowchart LR
    IR["IR · 32-bit instruction"] -->|bits 6 to 0| OP["opcode · instruction class"]
    IR -->|bits 11 to 7| RD["rd · destination register"]
    IR -->|bits 14 to 12| F3["funct3 · subtype"]
    IR -->|bits 19 to 15| RS1["rs1 · source 1"]
    IR -->|bits 24 to 20| RS2["rs2 · source 2"]
    IR -->|bits 31 to 25| F7["funct7 · ALU variant"]
    IR -->|depending on format| IMM["Immediate formation · I S B U J · sign-extended"]
    OP --> STEUER["Control · which operation which source"]
    F3 --> STEUER
    F7 --> STEUER
```

💡 **Background – why not all fields are always valid.** An `ADDI` has no
`rs2`, a `LUI` has neither `rs2` nor `funct3`/`funct7`. The decoder cuts out the fields
*unconditionally* anyway – they are simply only used where the `opcode`
provides for it. This is typical for hardware: it is cheaper to always decode everything and
ignore the useless parts afterward than to work selectively.

## 7.6 The register file

```verilog
reg [31:0] regs [0:31];
wire [31:0] x_rs1 = regs[rs1];
wire [31:0] x_rs2 = regs[rs2];
```
On writing, `x0` is protected (stays 0):
```verilog
if (rd != 5'd0) regs[rd] <= ergebnis;
```

## 7.7 EXECUTE – executing

In `S_EXEC` action is taken depending on the `opcode`. Four examples:

**Compute with a constant (ADDI etc., opcode 0010011):**
```verilog
case (funct3)
  3'b000: ergebnis = x_rs1 + imm_i;              // ADDI
  3'b111: ergebnis = x_rs1 & imm_i;              // ANDI
  3'b110: ergebnis = x_rs1 | imm_i;              // ORI
  // ... Schieben, Vergleichen ...
endcase
regs[rd] <= ergebnis;
pc <= pc + 4;
```

**Compute register-register (ADD/SUB/… , opcode 0110011):** Here the second
operand comes from `rs2` instead of the immediate, and `funct7` distinguishes variants (e.g.
`ADD` vs. `SUB`, `SRL` vs. `SRA`). A commented excerpt of the ALU shows the
interplay of `funct3` (base operation) and `funct7` (variant):

```verilog
// op_b ist bei Register-Register x_rs2, bei ADDI/... der Immediate-Wert.
// bit30 = ir[30] trennt ADD/SUB und SRL/SRA (steckt in funct7).
case (funct3)
  3'b000: ergebnis = bit30 ? (x_rs1 - op_b)        // SUB  (nur bei R-Typ)
                            : (x_rs1 + op_b);       // ADD / ADDI
  3'b001: ergebnis = x_rs1 << op_b[4:0];           // SLL  / SLLI (nur 5 Bit Schub)
  3'b010: ergebnis = ($signed(x_rs1) < $signed(op_b)) ? 1 : 0; // SLT  (vorzeichenbehaftet)
  3'b011: ergebnis = (x_rs1 < op_b) ? 1 : 0;       // SLTU (vorzeichenlos)
  3'b100: ergebnis = x_rs1 ^ op_b;                 // XOR / XORI
  3'b101: ergebnis = bit30 ? ($signed(x_rs1) >>> op_b[4:0]) // SRA (arithmetisch)
                           : (x_rs1 >> op_b[4:0]); // SRL (logisch)
  3'b110: ergebnis = x_rs1 | op_b;                 // OR  / ORI
  3'b111: ergebnis = x_rs1 & op_b;                 // AND / ANDI
endcase
```

Two details are worth a look: first, `op_b[4:0]` limits the shift amount to
0–31 – more makes no sense for a 32-bit word, and the RISC-V specification
prescribes exactly these five bits. Second, `$signed(...)` forces the **signed**
interpretation for `SLT` and `SRA`; without this cast Verilog would compute
unsigned and answer, say, `-1 < 0` incorrectly. Exactly the same `case`
logic serves the I-type (`ADDI` & co.) and the R-type – only the source `op_b` and the two
`funct7` variants distinguish them.

**Conditional branch (BEQ etc., opcode 1100011):**
```verilog
if (bedingung_erfüllt) pc <= pc + imm_b;   // springen
else                   pc <= pc + 4;       // normal weiter
```

**Load (LW etc., opcode 0000011):** compute the address, start the access, take over the data in
`S_LWAIT` (and sign-extend appropriately for LB/LH).

**Store (SW etc., opcode 0100011):** place address + data + byte mask,
start the access, wait for the acknowledgment in `S_SWAIT`.

💡 **Background – the byte mask (`mem_wstrb`).** When storing a single
byte (`SB`), only *one* of four bytes in the 32-bit word should be written.
`mem_wstrb` is a 4-bit mask: bit *i* = "write byte *i*". For `SW` it is
`1111`, for `SB` e.g. `0001`. This mask accompanies us all the way to the SDRAM controller,
which translates it into "DQM" signals ([Chapter 13](13-sdram.md)).

## 7.8 The reset

On reset (active-low `resetn=0`) everything is brought into a defined initial state:
```verilog
if (!resetn) begin
    pc    <= 32'd0;        // Programm startet bei Adresse 0
    state <= S_FETCH;
    // Register auf 0 ...
end
```
This way the CPU is guaranteed to start after power-on at address 0 in the fetch.

## 7.9 Verification: differential against PicoRV32

The test (`tb_rv32i.v`): load the same mini kernel (`firmware.hex`) into our
core *and* mentally into PicoRV32, let both run, compare the UART output. The
mini kernel is a small cooperative multitasking program that prints `[A]`, `[B]`,
`[C]` interleaved. If our core produces **exactly** the same character sequence as
PicoRV32, it executes all occurring RV32I instructions correctly.

🔧 **Practice – reproducing M1:**
```bash
iverilog -g2012 -o tb tb_rv32i.v rv32i_core.v && vvp tb
# erwartet: [A]/[B]/[C]-Multitasking, identisch zu PicoRV32
```

## 7.10 A typical pitfall: runtime multiplication without M

The mini kernel for M1 must **not** use multiplication/division at runtime –
because M1 does not yet have the M extension, and without a standard library there is also
no software emulation (`__mulsi3` & co.). That is why the mini kernel was
written so that it prints decimal numbers via powers-of-ten subtraction and replaces modulo
with "counting up with wrap-around". This is typical bare-metal: you have to be
aware of what the hardware *cannot* do.

## 7.11 Summary

- M1 is a **multicycle RV32I core** (`rv32i_core.v`) with a PicoRV32 memory bus.
- Core FSM: **FETCH → FWAIT → EXEC (→ LWAIT/SWAIT) → FETCH**.
- **Decode** is just bit selection; **immediates** are assembled with correct sign;
  `x0` stays 0.
- **EXECUTE** handles compute, branches, load/store; `mem_wstrb` is the
  byte mask.
- Verified **differentially against PicoRV32** (identical mini-kernel output).
- Bare-metal pitfall: without the M extension no runtime multiplication.

M1 is the foundation. In the next chapter we give the core the ability to compute with
multiplication and division – the **M extension**.

---

*Continue with [Chapter 8 – The M extension (M2)](08-m-extension.md).*
