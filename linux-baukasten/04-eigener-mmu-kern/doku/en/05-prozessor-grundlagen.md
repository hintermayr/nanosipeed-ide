# Chapter 5 – How a Processor Works

Before we build our RISC-V, let us clarify the general principle: What *is* a
processor, and how does it execute instructions? This chapter is background –
whoever knows computer architecture jumps to [Chapter 6](06-riscv-isa.md).

## 5.1 The Basic Idea: Working Through Instructions from Memory

A processor (CPU) is a machine that works through **a list of instructions**. The
instructions reside as numbers in **memory**. With the **program counter (PC)** the
CPU remembers *where* in memory the next instruction is. The eternal loop reads:

```
   1. Hole den Befehl, auf den der PC zeigt       (FETCH)
   2. Entschlüssle, was er bedeutet                (DECODE)
   3. Führe ihn aus                                (EXECUTE)
   4. Setze den PC auf den nächsten Befehl
   → zurück zu 1.
```

This loop – **fetch, decode, execute** – is the heart of *every* CPU, from the
smallest microcontroller to the server processor. Our core does nothing else.

📐 **Diagram – the basic loop:**

```mermaid
graph LR
  F["FETCH<br/>Befehl @PC holen"] --> D["DECODE<br/>entschlüsseln"]
  D --> E["EXECUTE<br/>ausführen"]
  E --> U["PC = PC + 4"]
  U --> F
```

### 5.1.1 Von Neumann: Program and Data in the Same Memory

Our core follows the **von Neumann architecture**: instructions *and* data reside in
the **same** main memory and are fetched over the **same** bus interface. This is the
counter-design to the Harvard architecture, which has separate instruction and data
memories. Von Neumann is simpler to build (only one bus, only one address decoder)
and flexible (programs can load themselves – exactly what our bootloader does when it
copies the Linux kernel from the SD card into SDRAM and then jumps into it). The
price: instruction fetch and data access share the same bus and cannot run
simultaneously – a "von Neumann bottleneck", which with our multi-cycle core plays no
role anyway, because it always makes only *one* access at a time.

Internally the CPU divides into two halves: the **control unit** (the FSM with PC and
instruction register – it decides *what happens next*) and the **datapath unit** (ALU
and registers – it *does* the computing). Via control signals the control unit tells
the datapath unit which operation the ALU performs, which registers are read and
written, and when a memory access starts.

📐 **Diagram – the overall von Neumann view:**

```mermaid
flowchart TB
    subgraph CPU["Prozessor · unser RV32-Kern"]
        direction TB
        SW["Steuerwerk · FSM mit PC und IR · entscheidet was passiert"]
        RW["Rechenwerk · ALU und 32 Register · fuehrt aus"]
    end
    MEM["Hauptspeicher · Befehle und Daten gemeinsam"]
    IO["Peripherie · UART Timer SD-Karte"]
    SW -->|Steuersignale| RW
    CPU -->|Adresse und Schreibdaten| MEM
    MEM -->|Befehl oder Lesedaten| CPU
    CPU -->|Zugriff| IO
    IO -->|Statuswerte und Daten| CPU
```

## 5.2 Registers: the CPU's Desk

Computing directly in main memory would be slow. That is why the CPU has a small set
of very fast storage locations: the **registers**. RISC-V (32-bit) has **32
registers** of 32 bits each, called `x0` to `x31`. They are the "desk": almost all
instructions compute with registers.

- `x0` is special: it is **fixed at 0** and cannot be changed. This is a clever trick
  (e.g. "copy `x5` to `x6`" = "add `x5` + `x0`").
- The remaining 31 registers are freely usable. Software gives them roles and names
  (e.g. `sp` = stack pointer, `ra` = return address, `a0`–`a7` = arguments) – that is
  the **ABI** (Application Binary Interface), a convention, not a hardware property.

In Verilog the register file is simply a small array:
```verilog
reg [31:0] regs [0:31];     // 32 Register à 32 Bit
```

## 5.3 The ALU: the Datapath Unit

The computing itself is done by the **ALU** (Arithmetic Logic Unit). It receives two
numbers and an operation (add, subtract, AND, OR, shift, compare …) and delivers a
result. In Verilog this is often just one big `case`:
```verilog
case (operation)
  ADD: ergebnis = a + b;
  SUB: ergebnis = a - b;
  AND: ergebnis = a & b;
  OR : ergebnis = a | b;
  // ... Schieben, Vergleichen ...
endcase
```
The ALU is **combinational** (no clocks): the result follows the inputs immediately.

## 5.4 The Memory Bus: Talking to the Outside World

The CPU has to fetch instructions and load/store data. For this it has a **memory
bus** – a bundle of signals over which it talks to RAM and peripherals. Our core
uses a simple bus in the style of PicoRV32:

| Signal | Direction | Meaning |
|--------|----------|-----------|
| `mem_valid` | CPU → | "I want an access now" |
| `mem_addr` | CPU → | the address (32 bits) |
| `mem_wdata` | CPU → | data to be written |
| `mem_wstrb` | CPU → | which bytes to write (0 = read) |
| `mem_ready` | → CPU | "access done" (from memory) |
| `mem_rdata` | → CPU | read data |

The sequence (a **handshake**): the CPU applies the address and sets `mem_valid=1`.
The memory (or the peripheral) carries out the access and reports `mem_ready=1`, with
the data in `mem_rdata`. The CPU takes it and continues.

📐 **Diagram – a read access:**

```
  Takt    1     2     3
  valid   ▔▔▔▔▔▔▔▔▔▔▔╲___
  addr    ⟨  0x1000       ⟩
  ready   ______▔▔▔▔╲_____   ← Speicher braucht hier 1 Takt
  rdata   ──────⟨ 0x42 ⟩──   ← gültig, wenn ready=1
```

💡 **Background – why a handshake?** Not every access is equally fast. The boot RAM
responds in 1 clock, the SDRAM needs many clocks (open row, read column …). The
`ready` handshake makes the CPU **wait** until the data is present – no matter how
long that takes. This is how the same CPU works with fast and slow memory.

### 5.4.1 The Datapath as a Whole

We have now seen all the building blocks individually: PC and instruction register,
decoder, register file, ALU, and memory bus. Plugged together, they form the
**datapath** – the path the bits take through the CPU while an instruction is worked
through. It is best read from left to right and back again:

1. The **PC** names the address of the next instruction; over the bus the 32-bit
   instruction comes into the **instruction register (IR)**.
2. The **decoder** cuts the instruction into its fields (`opcode`, `funct3`,
   `funct7`, register numbers) and builds the appropriate **immediate** value.
3. From the fields `rs1`/`rs2` the **register file** delivers the two operands.
4. The **ALU** computes – with two registers or with register plus immediate – and
   produces a result or a branch target.
5. The result goes either **back into register `rd`**, or (for load and store) is
   placed **as an address on the bus**; for branches it flows **back into the PC**.

This feedback into the register file and into the PC is what makes the CPU run "in a
circle". Each edge in the following figure is a real signal bundle in Verilog; the
control unit from 5.1.1 opens and closes these paths clock by clock.

📐 **Diagram – the datapath overview:**

```mermaid
flowchart LR
    PC["PC · Programmzaehler"] -->|Adresse| IR["IR · Befehlsregister"]
    IR -->|32 Bit Befehl| DEC["Dekoder · opcode f3 f7 · Immediates"]
    DEC -->|Nummern rs1 rs2 rd| RF["Registerfile · 32 x 32 Bit"]
    RF -->|Operand A| ALU["ALU · kombinatorisch"]
    RF -->|Operand B| ALU
    DEC -->|Immediate| ALU
    ALU -->|Ergebnis| RF
    ALU -->|Sprungziel| PC
    DEC -->|Load oder Store| BUS["Speicherbus · mem_valid bis mem_ready"]
    BUS -->|Lesedaten| RF
```

Here you can see clearly why `x0` *can* be a register even though it is always 0: it
sits physically in the same register file, only its write path is suppressed on the
hardware side. And you can see that the ALU performs two tasks at once – pure
computing (result to `rd`) and address computing (result to the bus) – which is why
we never need it "twice" in any instruction.

## 5.5 Multi-cycle vs. Pipeline

There are two basic architectures for how to cast fetch/decode/execute into
hardware:

- **Multi-cycle:** an instruction passes *sequentially* through several states
  (clocks). Simple to build, but several clocks per instruction → slower.
- **Pipeline:** several instructions are processed *in an overlapping manner* (like
  an assembly line: while instruction 1 is executed, instruction 2 is decoded and
  instruction 3 is fetched). Faster (ideally 1 instruction/clock), but considerably
  more complex (data dependencies, branches …).

**Our core is multi-cycle.** This is deliberate: simplicity and correctness come
before speed. Each instruction needs a few clocks, the CPU runs at 27 MHz. For Linux
this is slow (the boot takes minutes), but it *works* and is manageable. A pipeline
would be its own large project (see the outlook, [Chapter 21](21-debugging-ausblick.md)).

📐 **Diagram – the difference:**

```
  Mehrzyklen:   [F D E]      [F D E]      [F D E]
                 Befehl1      Befehl2      Befehl3     (nacheinander)

  Pipeline:     [F][D][E]
                   [F][D][E]
                      [F][D][E]                        (überlappend)
```

## 5.6 What Else the CPU Needs: Branches, Exceptions, Privileges

The basic loop "PC+4" is enough for straight-line programs. Real software needs
more:

- **Branches/jumps:** the PC is set not to PC+4 but to a different address (for
  loops, functions, conditions).
- **Exceptions & interrupts (traps):** something unexpected happens (illegal
  instruction, page fault) or something external reports in (timer, button). The CPU
  jumps into a **handler** and returns afterwards. For this there are dedicated
  registers (CSRs) and mechanisms (see [Chapter 10](10-privilegien-csr-traps.md)).
- **Privilege levels (M/S/U):** operating systems need protection: the kernel may do
  more than a user program. For this RISC-V has three levels (Machine, Supervisor,
  User). More on this also in Chapter 10.
- **Virtual memory (MMU):** so that each process has its own protected address space,
  a **memory management unit** translates virtual into physical addresses (see
  [Chapter 11](11-mmu-sv32.md)).

All of this our core builds up step by step – these are exactly the milestones M1 to
M5.

## 5.7 How Much Hardware Is a CPU?

Amazingly little, at its core: a register file (32 DFF groups), an ALU (a few hundred
LUTs), a PC register, an FSM for the states, and the decode logic. Our complete core
– with M, A, CSRs, traps *and* MMU – needs only about **5,600 LUT4**. This shows: a
processor is not witchcraft, but a manageable, well-structured state machine. The art
lies in the **detail and in correctness**, not in sheer size.

## 5.8 Summary

- A CPU eternally works through the loop **fetch – decode – execute**, guided by the
  **program counter (PC)**.
- **32 registers** (`x0`=0) are the fast desk; the **ALU** computes.
- Over a **memory bus with a `ready` handshake** the CPU talks to RAM and
  peripherals – fast or slow, no matter.
- Our core is **multi-cycle** (simple, correct, 27 MHz) instead of pipelined.
- For real software, **branches, traps, privileges, and MMU** are added – the
  milestones M1–M5.
- A complete CPU is surprisingly compact (~5,600 LUT4).

Now all that is missing is *which* instructions our CPU should understand exactly.
That is defined by the **RISC-V architecture** – the topic of the next chapter.

---

*Continue with [Chapter 6 – The RISC-V architecture in detail](06-riscv-isa.md).*
