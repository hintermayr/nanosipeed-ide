# G16 – Computer Architecture: Von Neumann, Harvard and the Instruction Cycle

In [Chapter 5](05-prozessor-grundlagen.md) we saw *how* a CPU
processes instructions, and in [Chapter 7](07-rv32i-kern.md) *how* our core casts that
concretely into states. This fundamentals chapter steps back
and places the big picture: **which basic designs of computers are there?**
Where does the term "von Neumann computer" come from, why does everyone talk about the
"bottleneck", and where does our little SoC stand in this scheme?

G16 does not repeat Chapters 5 and 7, but sorts the terms into place and
refers back for reading. Whoever is looking for the FSM details is right in Chapter 7; whoever
wants the memory bus in detail, in [V7/14](#) (bus & SoC wiring).

## G16.1 Two basic ideas: one memory or two?

Every digital computer must keep two things: the **program** (the list
of instructions) and the **data** (the numbers it computes with). The
decisive architecture question is: do you put both in the **same** memory
or in **two separate** ones?

- **Von Neumann architecture:** instructions and data lie in the **shared**
  memory and share **one** bus to the CPU. Named after John von Neumann,
  who in 1945 in the "First Draft of a Report on the EDVAC" described the concept of the
  stored program (*stored program*). The spark of an idea:
  **instructions are also just numbers in memory.** This way a program can be loaded like
  data, copied – and in principle even modified.
- **Harvard architecture:** instructions and data lie in **separate** memories
  with **separate** buses. The name comes from the Harvard Mark I, an early
  relay computer that read its program from punched tape and kept data separately.

💡 **Background – the stored-program idea.** Before von Neumann, machines were
often "rewired" to execute a different program (ENIAC: replugging cables).
The insight of storing the program as numbers *in the same memory*
first turned the computer into the universal, freely programmable machine. Almost
every computer we use today is a von Neumann computer.

## G16.2 The von Neumann block diagram

Von Neumann described the machine as the interplay of a few components. In
today's language:

| Component | German | Task |
|------------|---------|---------|
| ALU (Arithmetic Logic Unit) | arithmetic unit | computes (add, AND, shift …) |
| Control Unit | control unit | directs the sequence (the FSM) |
| Register / Accumulator | registers | fast scratch storage in the CPU |
| Memory | memory | holds instructions **and** data together |
| Input / Output | input/output | connection to the outside world (UART, GPIO …) |

Arithmetic unit and control unit together form the actual **CPU** (in von
Neumann's terms the "Central Arithmetic/Control Unit"). The clever part and at the same time the
weak point: **a single bus** connects CPU and memory.

📐 **Diagram – the classic von Neumann block diagram:**

```mermaid
graph TB
  subgraph CPU
    SW["Control unit<br/>(Control Unit / FSM)"]
    ALU["Arithmetic unit<br/>(ALU)"]
    REG["Registers<br/>(x0..x31, PC, IR)"]
  end
  MEM["Memory<br/>instructions + data<br/>(shared!)"]
  IO["Input/output<br/>(UART, GPIO, ...)"]

  SW --- ALU
  SW --- REG
  ALU --- REG
  CPU <== "ONE bus<br/>(address/data)" ==> MEM
  CPU <== "Bus" ==> IO
```

For comparison the Harvard variant with two separate paths:

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 230" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="150" y="22" text-anchor="middle" fill="#10233f" font-size="13">Harvard</text>
  <rect x="20" y="40" width="110" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="64" text-anchor="middle" fill="#10233f">Instruction memory</text>
  <rect x="20" y="150" width="110" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="174" text-anchor="middle" fill="#10233f">Data memory</text>
  <rect x="200" y="95" width="80" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="240" y="119" text-anchor="middle" fill="#10233f">CPU</text>
  <line x1="130" y1="60" x2="200" y2="105" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="130" y1="170" x2="200" y2="125" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="138" y="78" fill="#10233f" font-size="11">Instruction bus</text>
  <text x="138" y="160" fill="#10233f" font-size="11">Data bus</text>
  <text x="150" y="214" text-anchor="middle" fill="#2e7d32" font-size="11">two buses &#8594; simultaneous</text>
  <line x1="330" y1="20" x2="330" y2="210" stroke="#dbe3f0" stroke-width="1.5"/>
  <text x="500" y="22" text-anchor="middle" fill="#10233f" font-size="13">Von Neumann</text>
  <rect x="460" y="40" width="80" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="64" text-anchor="middle" fill="#10233f">CPU</text>
  <rect x="420" y="150" width="160" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500" y="167" text-anchor="middle" fill="#10233f">Memory</text>
  <text x="500" y="182" text-anchor="middle" fill="#10233f" font-size="11">Code + Data</text>
  <line x1="500" y1="80" x2="500" y2="150" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="508" y="118" fill="#10233f" font-size="11">ONE bus</text>
  <text x="500" y="214" text-anchor="middle" fill="#b23b3b" font-size="11">one bus &#8594; sequential</text>
</svg>

## G16.3 Pros and cons – and the bottleneck

Both designs have their justification. The choice is a compromise:

| Aspect | Von Neumann | Harvard |
|--------|-------------|---------|
| Buses/memory | one (shared) | two (separate) |
| Hardware effort | low, simple | higher (doubled paths) |
| Flexibility | high (code = data) | lower (separation rigid) |
| Throughput | instruction & data sequentially | possible simultaneously |
| typical for | PCs, servers, many SoCs | DSPs, many microcontrollers (AVR) |

⚠️ **The von Neumann bottleneck.** Because instructions and data share **one** bus,
the CPU cannot fetch the next instruction *and* load a datum at the same time.
It has to alternate. The faster processors became, the
more this one bus became the limiting factor: the arithmetic unit waits for
memory. That is the famous **von Neumann bottleneck**.

💡 **Background – how the bottleneck is eased today.** Modern CPUs
are von Neumann on the outside, but tricky on the inside: **separate caches** for
instructions (I-cache) and data (D-cache) form a *modified Harvard* structure
close to the CPU, while the main memory stays shared. This way you get the
flexibility of von Neumann and (mostly) the throughput of Harvard. Our
little core does **not** have such caches – it lives with the bottleneck, more
on that in a moment.

## G16.4 Our SoC: honestly von Neumann-like

🔧 **Project reference.** Our RISC-V SoC is **von Neumann-like**: instructions and
data lie in the **shared** address space and are fetched over **one** memory bus
– the PicoRV32 bus with `mem_valid`/`mem_ready` (see
[Chapter 5.4](05-prozessor-grundlagen.md) and the bus/SoC wiring in
[V7/14](#)). The same bus leads to the boot RAM, to the SDRAM and to the peripheral
registers. There is **no** second, separate instruction bus.

A small detail makes this visible: our core sets a signal `mem_instr = 1`
on an instruction fetch (see [Chapter 7.4](07-rv32i-kern.md)). But that is
only a **hint** ("this access is an instruction") over the **same** bus –
not a physically separate line. The separation is informative, not structural.

Concretely this means for us:

- **Code and data in the same memory:** the program (`firmware.hex`) lands in the
  address space, stack and variables likewise. The PC points to code addresses, load/
  store instructions access data addresses – both over the same bus.
- **Accesses in sequence:** per instruction first **fetch** (fetch instruction), on load/
  store instructions later another **data** access – never simultaneously. Exactly the
  von Neumann bottleneck, but here uncritical: our multicycle core is
  not trimmed for maximum throughput anyway (see
  [Chapter 5.5](05-prozessor-grundlagen.md)).
- **Flexibility included:** because code is also just data in memory, the
  bootloader can load programs like data – exactly what we use when flashing and
  booting.

⚠️ **Staying honest.** We deliberately say "von Neumann-like": there is no
I-cache/D-cache and no real Harvard separation. The term "modified
Harvard" does **not** apply to us – we are simply and leanly a
shared bus for everything.

## G16.5 The classic components in detail

Let us assign the building blocks from G16.2 to our Verilog parts (details in each
mentioned chapter):

- **Arithmetic unit (ALU):** combinational, one large `case`
  (see [Chapter 5.3](05-prozessor-grundlagen.md)). Gets two operands +
  operation, delivers the result immediately.
- **Control unit:** for us the **FSM** with the states
  `S_FETCH → S_FWAIT → S_EXEC (→ S_LWAIT/S_SWAIT)`
  (see [Chapter 7.3](07-rv32i-kern.md)). It decides what happens in which clock.
- **Registers:** 32 registers `x0..x31` of 32 bits each, `x0` fixed at 0
  (see [Chapter 5.2](05-prozessor-grundlagen.md)), plus special registers like PC
  and IR (G16.7).
- **Memory:** shared address space (boot RAM, SDRAM …), addressed over the
  bus with a `ready` handshake (see [Chapter 5.4](05-prozessor-grundlagen.md)).
- **Input/output:** UART, GPIO & co. hang as **memory-mapped** registers on the
  same bus – from the CPU's point of view "memory addresses" that do something special.

💡 **Background – memory-mapped I/O.** In a von Neumann world you need
no separate "I/O instructions": you simply map the peripheral registers into the
address space. An `SW` to the UART data address sends a character; an `LW`
to a GPIO register reads inputs. For the CPU this is indistinguishable from
normal memory – only the address decoder in the SoC routes the access to the right
place.

## G16.6 The instruction cycle: Fetch – Decode – Execute

The heart of **every** von Neumann CPU is the always-same **instruction cycle**.
Classically textbook-style in five phases:

| Phase | German | What happens |
|-------|---------|--------------|
| **Fetch** | fetch | fetch instruction from address PC, put in IR |
| **Decode** | decode | read opcode/operands from the instruction word |
| **Execute** | execute | ALU computes, determine condition/branch |
| **Memory** | memory access | only on load/store instructions: load/write data |
| **Writeback** | write back | store result in target register `rd` |

Not every instruction goes through all five phases: a pure compute instruction needs
no **memory**, a store instruction no **writeback**. But every instruction has the three core phases
**fetch–decode–execute**.

📐 **Diagram – the instruction cycle loop:**

```mermaid
graph LR
  F["FETCH<br/>fetch instruction @PC<br/>→ IR"] --> D["DECODE<br/>opcode, rs1/rs2,<br/>imm, funct3/7"]
  D --> E["EXECUTE<br/>ALU computes,<br/>check branch"]
  E -->|"Load/Store"| M["MEMORY<br/>load/<br/>store data"]
  E -->|"compute instruction"| W["WRITEBACK<br/>result → rd,<br/>set PC"]
  M --> W
  W --> F
```

## G16.7 Program counter and instruction register

Two special registers steer the cycle:

- **Program counter (PC, Program Counter):** holds the address of the **next**
  instruction. After a normal instruction: `PC = PC + 4` (RV32 instructions are 4 bytes
  long). The PC is the memory of *where in the program we currently are*.
- **Instruction register (IR, Instruction Register):** takes up the 32-bit
  instruction word fetched in the fetch. In our core it is called `ir` and is
  filled in `S_FWAIT` (see [Chapter 7.4](07-rv32i-kern.md)). From `ir` decode then
  pulls all fields.

**How a jump changes the PC.** Straight-line programs simply count the PC up by
4. A **jump** or **conditional branch** overwrites the
PC instead with a **target**:

```
  normal:        PC ← PC + 4

  Branch (BEQ):  wenn Bedingung erfüllt:  PC ← PC + imm_b   (springen)
                 sonst:                   PC ← PC + 4        (weiter)

  Jump (JAL):    PC ← PC + imm_j          (immer springen)
```

This can be seen as Verilog in [Chapter 7.7](07-rv32i-kern.md). The mechanism
is simple but powerful: **because the PC is a writable register,
loops, conditions and function calls become possible in the first place.** Without the
changeable PC there would be only straight chains of instructions.

💡 **Background – the PC is not an ordinary register.** In RISC-V the
PC does *not* belong to the 32 `x` registers; it is separate. You can read it indirectly
(e.g. `JAL` puts the return address `PC+4` into a register), but "normal"
instructions do not compute directly with it. That keeps the architecture clean.

## G16.8 How our multicycle core maps the cycle

The textbook phases fetch/decode/execute/memory/writeback are a **model**.
In real hardware you have to decide *how many clocks* you spend on them.
Here the architecture choice from [Chapter 5.5](05-prozessor-grundlagen.md) and
[V1/G5](#) comes into play:

- **Multicycle (our core):** the phases are distributed over **several clocks = FSM
  states**. An instruction is only finished when it has gone through all necessary states.
  Simple and correct, but several clocks per instruction.
- **Pipeline (not in our case):** the phases run **overlapping** for different instructions
  (assembly line). Faster, but significantly more complex – a project of its
  own (see [Chapter 21](21-debugging-ausblick.md)).

This is how the textbook phases fall onto our FSM states (cf.
[Chapter 7.3](07-rv32i-kern.md)):

| Textbook phase | FSM state in our case | Note |
|----------------|---------------------|-----------|
| Fetch | `S_FETCH` + `S_FWAIT` | request, then wait for `mem_ready` |
| Decode | (in `S_EXEC`) | pure bit selection, combinational |
| Execute | `S_EXEC` | ALU, branch, address calculation |
| Memory | `S_LWAIT` / `S_SWAIT` | only on load/store instructions |
| Writeback | (in `S_EXEC` or after LWAIT) | `regs[rd] ← result`, set `PC` |

📐 **Diagram – textbook cycle mapped onto our FSM:**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: FETCH (mem_valid, addr=PC)
    S_FWAIT --> S_EXEC: ir loaded (DECODE follows)
    S_EXEC --> S_FETCH: compute/branch instruction<br/>(EXEC + WRITEBACK)
    S_EXEC --> S_LWAIT: load instruction (MEMORY)
    S_EXEC --> S_SWAIT: store instruction (MEMORY)
    S_LWAIT --> S_FETCH: data ready → WRITEBACK
    S_SWAIT --> S_FETCH: acknowledged
```

⚠️ **Note – decode has no clock of its own in our case.** Because decoding is pure
combinational bit selection (see [Chapter 7.5](07-rv32i-kern.md)), our core spends
**no** separate state on it – it happens "on the side" in
`S_EXEC`. The classic 5-phase presentation is a didactic model, not a
one-to-one prescription for every hardware.

🔧 **Practice – observing the bottleneck on your own core.** You do not have to
believe in the von Neumann bottleneck, you can count it. A pure
compute instruction (e.g. `ADDI`) goes through `S_FETCH → S_FWAIT → S_EXEC` in our case –
plus the wait clocks that the memory inserts in the `ready` handshake. A
load instruction (`LW`) additionally appends `S_LWAIT` and **a second memory access**
over the same bus. Exactly this second access is the bottleneck in action:
first fetch the instruction, then – over the same line – fetch the datum. Whoever
counts the clocks per instruction type in the simulation log (`vvp`) sees load/store clearly
more expensive than compute instructions. On a Harvard core with a separate data bus,
the data access could be partly overlapped with the next fetch – not in our case.

## G16.8a One round step by step (example `LW`)

To anchor it, a complete run using the example `LW x5, 0(x6)` ("load the
word at address `x6+0` into `x5`"):

| # | Phase | State | What happens |
|---|-------|---------|---------------|
| 1 | Fetch | `S_FETCH` | `mem_addr ← PC`, `mem_valid=1`, `mem_instr=1` |
| 2 | Fetch | `S_FWAIT` | wait for `mem_ready`, then `ir ← mem_rdata` |
| 3 | Decode/Exec | `S_EXEC` | read fields from `ir`; ALU computes address `x6 + imm_i` |
| 4 | Memory | `S_LWAIT` | second bus access: fetch datum from computed address |
| 5 | Writeback | (after LWAIT) | `regs[5] ← loaded word`, `PC ← PC + 4` |

After that the round begins anew at `S_FETCH` with the new PC. You can see
nicely: **fetch (#1/#2) and memory (#4) are two separate accesses over
the same bus** – one after the other, never simultaneously. That is the von Neumann everyday
of our core in a single instruction.

## G16.9 CISC vs. RISC – why RISC-V looks the way it does

The instruction cycle also explains an older fundamental debate: **how complex may
a single instruction be?**

- **CISC (Complex Instruction Set Computer):** *many*, partly very powerful
  instructions of **different length**. A single instruction can e.g. load memory,
  compute and write back. Typical: x86. Advantage: few instructions per
  program. Disadvantage: elaborate decode, instructions of different length and different
  speed.
- **RISC (Reduced Instruction Set Computer):** *few*, **simple**,
  **equal-length** instructions. Memory is only touched with dedicated load/store instructions
  (**load/store architecture**), computation happens only between registers.
  Typical: ARM, MIPS, RISC-V. Advantage: simple, fast, regular decode.

| Feature | CISC | RISC / RISC-V |
|---------|------|---------------|
| Instruction count | large | small |
| Instruction length | variable | fixed (RV32I: 4 bytes) |
| Memory access | in many instructions | only load/store |
| Decode | complex | simple, regular |
| Registers | few | many (RISC-V: 32) |

🔧 **Project reference.** The fact that RV32I has **equal-length 32-bit instructions** is exactly
the reason why our fetch may be so dumb: `PC = PC + 4`, always. And the fact that
decode is pure bit selection (`opcode = ir[6:0]` etc., see
[Chapter 7.5](07-rv32i-kern.md)) we owe to the regular RISC format. A
CISC fetch would first have to find out *how long* the instruction even is before it can
fetch the next one. The RISC philosophy is what makes our lean core
practicable in the first place. The formats in detail are in
[G7](#) or [Chapter 6](06-riscv-isa.md).

💡 **Background – the boundary is fluid today.** Modern x86 processors are
CISC on the outside, but internally decompose the complex instructions into simple RISC-like
"micro-operations". The pure doctrine yields to practice. For a *self-built*
core, however, RISC remains the clearly simpler choice – simplicity beats
everything here.

## G16.10 Summary

- **Von Neumann** = one shared memory and **one** bus for code *and* data
  (stored-program idea: instructions are also just numbers). **Harvard** = separate
  memories/buses for code and data.
- The **von Neumann bottleneck**: because one bus is shared, the CPU
  cannot fetch instruction and datum at the same time. Modern CPUs mitigate this with
  separate I-/D-caches ("modified Harvard").
- **Our SoC is honestly von Neumann-like:** shared address space, one
  PicoRV32 bus (`mem_valid/mem_ready`), no cache, no real separation – the
  `mem_instr` signal is only a hint (reference [V7/14](#),
  [Chapter 5.4](05-prozessor-grundlagen.md)).
- The classic components **ALU, control unit, registers, memory, I/O** find
  themselves one to one in our Verilog; peripherals are **memory-mapped**.
- The **instruction cycle** fetch–decode–execute(–memory–writeback) is the heart of every
  CPU; **PC** remembers the next instruction, **IR** holds the current one. A
  **jump** changes the PC – this is how loops and functions arise.
- Our **multicycle** core distributes the phases over FSM states
  (`S_FETCH → S_FWAIT → S_EXEC → S_LWAIT/S_SWAIT`), decode without its own clock
  (reference [V1/G5](#), [Chapter 7.3](07-rv32i-kern.md)).
- **RISC-V** is RISC: few, simple, **equal-length** instructions,
  load/store architecture. That is what makes fetch (`PC+4`) and decode (bit selection) so
  simple in the first place (reference [G7](#)/[Chapter 6](06-riscv-isa.md)).

With this the big map is drawn: we now know *in which
architecture family* our core stands and *why* it is built the way it is.
The concrete build steps for it are in the code chapters.

---

*Cross-references: [Chapter 5 – How a Processor Works](05-prozessor-grundlagen.md),
[Chapter 6 – The RISC-V Architecture](06-riscv-isa.md),
[Chapter 7 – RV32I Base Core](07-rv32i-kern.md).*
