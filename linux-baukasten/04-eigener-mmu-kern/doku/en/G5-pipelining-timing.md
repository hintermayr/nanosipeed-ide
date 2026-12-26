# G5 – Clock, Timing and Pipelining

In [G4](G4-flipflop-setup-hold.md) we saw that a flip-flop only captures its
input correctly if the value is stable **before** the clock edge for long enough
(setup time) and stays put for a short while **after** it (hold time). From this
small rule follows something big: a digital design **cannot be clocked
arbitrarily fast**. This chapter explains why, and leads from there to the most
important trick in processor design – **pipelining**.

We stay honest about it: our own RISC-V core is **multi-cycle**, *not*
pipelined. It reaches only a modest maximum clock frequency, and we deliberately
clock the Tang Nano 20K at a safe 27 MHz. This real project fact is a perfect
way to show *why* one would pipeline at all – and why we (not yet) do.

## G5.1 The clock: period and frequency

A synchronous design marches to the beat of a **clock signal**. It is a square
wave that keeps switching between 0 and 1. On every **rising edge** (0 → 1), all
flip-flops take on their new value simultaneously. Between two edges, the
combinational logic does its computing.

```
   Takt    ▁▁▔▔▔▔▁▁▁▁▔▔▔▔▁▁▁▁▔▔▔▔▁▁
             ↑       ↑       ↑
           Flanke  Flanke  Flanke     ← hier übernehmen alle Flipflops
           |───── T ──────|
              Periode
```

Two numbers describe the clock:

| Quantity | Symbol | Meaning | Example |
|----------|--------|---------|---------|
| **Period** | T | Duration of one full clock cycle | 37 ns |
| **Frequency** | f | Clock cycles per second, `f = 1/T` | 27 MHz |

The two are just **two views of the same thing**: `f = 1 / T`. A faster clock
means a shorter period – and therefore **less time** for the combinational logic
between two edges.

💡 **Background – converting in your head.** 1 MHz corresponds to a period of
1000 ns (1 µs). So: 27 MHz → `1000/27 ≈ 37 ns`; 100 MHz → 10 ns; 1 GHz → 1 ns.
The higher the frequency, the more brutal the time budget. At 27 MHz we have
37 ns per clock – comfortable. A modern 4 GHz PC processor has only 0.25 ns. In
that tiny slice of time, signals have to travel through logic **and** along
wires.

## G5.2 Why a design has a maximum clock frequency

The central question is: how fast *may* I clock my design? The answer lies in the
setup rule from [G4](G4-flipflop-setup-hold.md). Let's look at the simplest
timing unit in the world: two flip-flops with some logic in between.

📐 **Diagram – the basic timing cell (register → logic → register):**

```mermaid
flowchart LR
    CLK["clk"] -.-> FFA
    CLK -.-> FFB
    FFA["FF A · source"] -->|"t_cq"| L["Combinational logic · ALU · adder · t_logic"]
    L -->|"wire t_wire"| FFB["FF B · destination"]
```

At the clock edge, flip-flop A pushes its new value out. That value must be
stable at the input of flip-flop B *before the next edge* – in fact already one
setup time `t_setup` **earlier**. Adding up all the delays along the way, the
following must hold:

```
   T  ≥  t_cq  +  t_logic  +  t_wire  +  t_setup
   │       │        │           │          │
   │       │        │           │          └─ Setup-Reserve am Ziel-FF (G4)
   │       │        │           └──────────── Leitungslaufzeit
   │       │        └──────────────────────── Verzögerung durch die Logik
   │       └───────────────────────────────── Clock-to-Q des Quell-FF
   └───────────────────────────────────────── verfügbare Taktperiode
```

This directly gives the **maximum clock frequency**:

```
   T_min  =  t_cq + t_logic + t_wire + t_setup
   f_max  =  1 / T_min
```

⚠️ **The hard limit.** If the clock becomes **faster** than `f_max`, there is no
longer enough time for the value at the destination flip-flop to settle. The
flip-flop then samples a value that is still "in motion" – it violates the setup
time. The result is either simply a **wrong** value or, even more insidiously,
**metastability**: the output hovers undecided between 0 and 1. This is not a
theoretical risk – it is *the* reason you can't just "crank up" a design.
Timing errors show up as sporadic, irreproducible crashes.

💡 **Background – what does the synthesis toolflow do?** After place & route, the
tool (in our case `nextpnr`) analyzes **every single one** of these paths and
computes its delay from the FPGA's data (propagation through LUTs, through the
routing matrix, wire lengths). At the end it reports the computed `f_max`.
This number is a **guarantee from the tool**: "this fast is allowed, this slow is
required."

## G5.3 The critical path determines f_max

A real design does not have *one* path between flip-flops, but **thousands**.
Each has its own delay. But for the maximum clock frequency only **one** counts:
the **slowest**. It is called the **critical path**.

The logic is simple and unforgiving: all flip-flops share *the same* clock. The
period must therefore be long enough for the **slowest** path – otherwise exactly
that one fails. The fastest path doesn't help; a chain is only as strong as its
weakest link.

```
   Pfad 1:  FF ─[kurze Logik]────────────── FF    12 ns   ✓ locker
   Pfad 2:  FF ─[mittlere Logik]─────────── FF    19 ns   ✓
   Pfad 3:  FF ─[LANGE Logik-Kette]──────── FF    26 ns   ← KRITISCHER PFAD
   Pfad 4:  FF ─[kurze Logik]────────────── FF     9 ns   ✓
                                              │
            T_min = 26 ns  →  f_max = 1/26 ns ≈ 38 MHz
```

The same thing as a graph: between the source and destination flip-flops lie
many parallel paths. For the clock, only the **longest** counts – it drags the
whole circuit down, just as the slowest link sets the pace of a chain.

```mermaid
flowchart LR
    FFQ["Source flip-flops"] --> P1["Path 1 · short logic · 12 ns"]
    FFQ --> P2["Path 2 · medium logic · 19 ns"]
    FFQ --> P3["Path 3 · long chain · 26 ns · CRITICAL"]
    FFQ --> P4["Path 4 · short logic · 9 ns"]
    P1 --> FFZ["Destination flip-flops"]
    P2 --> FFZ
    P3 --> FFZ
    P4 --> FFZ
    FFZ --> FMAX["T_min equals 26 ns · f_max about 38 MHz"]
```

📐 **Formula – from the critical path to the frequency:**

```
   f_max  =  1 / T_kritisch
          =  1 / ( t_cq + t_logic,max + t_wire + t_setup )
                            ▲
                            └── die längste kombinatorische Kette im Design
```

🔧 **Hands-on – finding the critical path.** The timing report of `nextpnr`
names the critical path cell by cell. Here is how to read it:

```bash
# search the build log for the timing summary:
nextpnr-himbaechel ... 2>&1 | grep -A2 "Max frequency"
# example output (abridged):
#   Info: Max frequency for clock '$glbnet$clk': 38.xx MHz (PASS at 27.00 MHz)
```

The line says two things: the design computationally **achieves** about 38 MHz,
and at the requested 27 MHz it passes timing (`PASS`) with margin to spare.

💡 **Background – why our critical path is so long.** In a multi-cycle core,
quite a lot happens *combinationally* in sequence within a single state
(`S_EXEC`, see [Chapter 7](07-rv32i-kern.md)): assembling the immediate, reading
operands from the register file, computing through the ALU, evaluating the
comparison for branches, determining the next PC. This entire chain hangs –
undivided – between two clock edges. The more you pack into *one* clock cycle,
the longer the critical path and the lower `f_max`.

## G5.4 Throughput vs. latency

Two terms that are easily confused but mean different things:

| Term | Question | Unit |
|------|----------|------|
| **Latency** | How long until *one* instruction is done? | Clock cycles (or ns) |
| **Throughput** | How many instructions finish *per unit of time*? | Instructions/cycle, MIPS |

The analogy: a car factory. The **latency** is the time *one* car takes from the
first to the last assembly step (say 8 hours). The **throughput** is how many
cars *per hour* leave the line. The two are *not* necessarily linked: an assembly
line can spend 8 hours building each car and still finish one every 5 minutes –
because **many are on the line at the same time**.

This very difference is the key to pipelining: pipelining does **not** reduce the
latency of a single instruction (if anything it increases it slightly), but it
raises the **throughput** dramatically.

## G5.5 Three execution models of a processor

The same fetch-decode-execute loop ([Chapter 5](05-prozessor-grundlagen.md)) can
be cast into hardware in three fundamentally different ways. Each is a different
compromise between `f_max`, cycles per instruction and complexity.

### Single-cycle – one instruction, one clock

The entire instruction – fetch, decode, compute, memory, write back – runs in
**a single** clock cycle, purely combinationally, between two edges.

```
   Befehl 1:  [ F D E M W ]
   Befehl 2:              [ F D E M W ]
   Befehl 3:                          [ F D E M W ]
              |─── 1 Takt ───|
```

- ✅ Easy to understand, 1 instruction per clock (CPI = 1).
- ❌ The critical path is **the entire instruction execution** – gigantic. The
  clock frequency has to follow the slowest instruction (usually `LW`: computing
  the address *and* reading memory in one cycle). → **very low `f_max`**.

### Multi-cycle – one instruction, several clocks

The instruction is split into **several states** (FETCH, FWAIT, EXEC, …), and each
state is its own clock cycle. This is exactly **how our core works**.

```
   Befehl 1:  [F][W][E]
   Befehl 2:           [F][W][E]
   Befehl 3:                    [F][W][E]
              je Kästchen = 1 Takt; Befehle NACHEINANDER
```

- ✅ The critical path per cycle is **much shorter** (just one sub-step) →
  **higher `f_max`** than single-cycle. Expensive hardware (ALU, bus port) is
  **reused** across several states → few LUTs.
- ❌ Every instruction needs *several* cycles (about 3 to 5 for us, see
  [deep dive V1](V1-datenpfad-detail.md)) → CPI clearly > 1, lower throughput.
  At any moment **only one** instruction is "in flight".

### Pipeline – many instructions overlapping

The sub-steps still run in separate clock cycles, but **different instructions**
occupy different stages at the same time. Like an assembly line.

```
   Befehl 1:  [F][D][E][M][W]
   Befehl 2:     [F][D][E][M][W]
   Befehl 3:        [F][D][E][M][W]
   Befehl 4:           [F][D][E][M][W]
              im eingeschwungenen Zustand: 1 Befehl FERTIG pro Takt
```

- ✅ Short critical path per stage → **high `f_max`** – *and*, ideally,
  **1 instruction per clock** (CPI → 1). The best throughput of the three.
- ❌ Significantly **more complex**: pipeline registers between the stages, and
  above all **hazards** (G5.8) that need extra logic.

📐 **Comparison table of the three models:**

| Model | Cycles/instruction | Critical path | `f_max` | Throughput | Complexity |
|-------|--------------------|---------------|---------|------------|------------|
| Single-cycle | 1 | very long (whole instruction) | low | medium | low |
| **Multi-cycle (us)** | several (~3–5) | short (one step) | higher | **low** | low |
| Pipeline | 1 (steady state) | short (one stage) | high | **high** | high |

## G5.6 Honest project context: our core is multi-cycle

Now the truth about our own processor, with no sugar-coating:

**Our RISC-V core is multi-cycle – not pipelined.** Each instruction passes
through the FSM states from [Chapter 7](07-rv32i-kern.md) one after another, and
at any moment exactly *one* instruction is being processed. Two numbers follow
from this, and they come straight from the real build:

| Fact | Value | Source |
|------|-------|--------|
| achievable `f_max` | **~38 MHz** | `nextpnr` timing report |
| chosen board clock | **27 MHz** | set deliberately, with margin |

⚠️ **Why only ~38 MHz?** Because our `S_EXEC` state contains a *long*
combinational chain (immediate + register read + ALU + branch logic + next PC,
see G5.3). This one state is our critical path. It drags `f_max` down to about
38 MHz. That is not a weakness of the FPGA but a property of *our* design: we did
not distribute the work finely enough across short clock cycles.

💡 **Why do we then clock at a safe 27 MHz instead of 38?** For three reasons:

1. **Margin.** 38 MHz is the computed upper limit *under ideal assumptions*.
   Temperature, manufacturing variation and supply voltage eat into the margin.
   Anyone who clocks right at the limit builds in sporadic setup errors
   (G5.2). 27 MHz leaves about 30 % headroom.
2. **A clean divider.** 27 MHz is a convenient frequency from which UART baud
   rates and other clocks can be derived neatly.
3. **It is enough.** For our purposes (mini-kernel, later the Linux boot) the
   clock frequency is not the bottleneck, but the **cycles per instruction**.
   More on that in a moment.

🔧 **The real brake is the cycles per instruction, not the MHz.** Let's work it
out ([deep dive V1](V1-datenpfad-detail.md)): at 27 MHz and ~3–5 cycles per
instruction, the core manages roughly **5–9 million instructions per second**. A
pipeline would push that toward "1 instruction per clock" – i.e. roughly **27
million instructions per second** at the *same* clock frequency. That is the
factor of 3–5 that pipelining would bring here. This is exactly why it is worth
understanding the principle – even though we do not (yet) implement it.

## G5.7 The pipelining principle: the assembly line

The idea comes straight from the assembly line: instead of pushing each
instruction through from start to finish and *then* starting the next, you split
the work into **stages** and let a *different* instruction work at each stage
simultaneously. Between the stages sit **pipeline registers** (flip-flops) that
pass the intermediate result on, one clock cycle at a time.

The classic textbook pipeline has **five stages**:

| Abbr. | Stage | Task |
|-------|-------|------|
| **IF** | Instruction Fetch | fetch the instruction from memory (@PC) |
| **ID** | Instruction Decode | decode + read registers |
| **EX** | Execute | ALU computation / branch condition / address |
| **MEM** | Memory | read/write data memory (`LW`/`SW`) |
| **WB** | Write Back | write the result back to the destination register |

📐 **Diagram – the datapath with pipeline registers.** Between each pair of
stages sits a flip-flop register that passes the intermediate results on for
exactly one clock cycle. This cuts the long combinational path into five short
pieces – and it is precisely this chopping that raises `f_max`.

```mermaid
flowchart LR
    IF["IF · fetch instruction"] --> R1["Pipeline register"]
    R1 --> ID["ID · decode plus read registers"]
    ID --> R2["Pipeline register"]
    R2 --> EX["EX · ALU computation"]
    EX --> R3["Pipeline register"]
    R3 --> MEM["MEM · read or write memory"]
    MEM --> R4["Pipeline register"]
    R4 --> WB["WB · write back result"]
    CLK["clk"] -.->|"drives all pipeline registers"| R1
```

📐 **Diagram – pipeline occupancy over the clock cycles:**

```mermaid
flowchart TB
  subgraph T5["Cycle 5"]
    direction LR
    A5["Instr1: WB"] --- B5["Instr2: MEM"] --- C5["Instr3: EX"] --- D5["Instr4: ID"] --- E5["Instr5: IF"]
  end
  subgraph T4["Cycle 4"]
    direction LR
    A4["Instr1: MEM"] --- B4["Instr2: EX"] --- C4["Instr3: ID"] --- D4["Instr4: IF"]
  end
  subgraph T3["Cycle 3"]
    direction LR
    A3["Instr1: EX"] --- B3["Instr2: ID"] --- C3["Instr3: IF"]
  end
  subgraph T2["Cycle 2"]
    direction LR
    A2["Instr1: ID"] --- B2["Instr2: IF"]
  end
  subgraph T1["Cycle 1"]
    direction LR
    A1["Instr1: IF"]
  end
  T1 --> T2 --> T3 --> T4 --> T5
```

The same occupancy as a classic pipeline diagram (time to the right, each row one
instruction):

```
             Takt →   1    2    3    4    5    6    7    8    9
   Befehl 1          IF │ ID │ EX │MEM │ WB │
   Befehl 2               IF │ ID │ EX │MEM │ WB │
   Befehl 3                    IF │ ID │ EX │MEM │ WB │
   Befehl 4                         IF │ ID │ EX │MEM │ WB │
   Befehl 5                              IF │ ID │ EX │MEM │ WB │
                                         ↑
                            ab Takt 5: jeden Takt wird einer FERTIG
```

You can see both metrics from G5.4 at a glance:

- **Latency** of a single instruction: 5 cycles (it has to pass through all
  stages).
- **Throughput** in steady state: **1 instruction per clock** – because five
  instructions are on the line at the same time.

🔧 **What a pipeline register looks like in Verilog.** It is just a clocked
register (G4.5) that passes the signals of one stage on to the next – with two
extra switches, `stall` and `flush`, which we will need for the hazards in G5.8:

```verilog
// Pipeline register between IF and ID: passes PC and instruction on by one cycle.
module if_id_reg(
    input  wire        clk,
    input  wire        stall,    // 1 = halt (bubble): hold the old value
    input  wire        flush,    // 1 = discard (after a wrong branch)
    input  wire [31:0] if_pc,    // PC from the IF stage
    input  wire [31:0] if_instr, // fetched instruction
    output reg  [31:0] id_pc,    // passed on to the ID stage
    output reg  [31:0] id_instr
);
    always @(posedge clk) begin
        if (flush)        id_instr <= 32'h0000_0013; // inject a NOP (addi x0,x0,0)
        else if (stall)   id_instr <= id_instr;      // leave everything as is (bubble)
        else begin
            id_instr <= if_instr;                    // normal case: one stage further
            id_pc    <= if_pc;
        end
    end
endmodule
```

Four such registers (IF/ID, ID/EX, EX/MEM, MEM/WB) separate the five stages.
They are the entire "memory overhead" that pipelining costs – and the reason why
five instructions can be in flight at once without overwriting each other.

💡 **Why does `f_max` rise as a result?** Each stage now does only *one fifth* of
the work. The critical path is now the longest *single* stage instead of the
entire instruction execution. Shorter path → shorter possible period → higher
clock frequency. Pipelining thus improves **both** levers at once: throughput
*and* `f_max`.

## G5.8 The price: pipeline hazards

The assembly line has a catch: the instructions on the line are not independent.
There are situations in which an instruction **may not simply proceed** – or it
would compute with wrong data or in the wrong place. These situations are called
**hazards**. There are three kinds.

### 1. Data hazard

An instruction needs a result that a **previous** instruction has not yet written
back.

```
   Befehl 1:  ADD x5, x1, x2     IF │ ID │ EX │MEM │ WB │   ← x5 erst in WB fertig
   Befehl 2:  SUB x6, x5, x3          IF │ ID │ EX │ ...
                                           ↑
                      Befehl 2 will x5 in seiner ID/EX-Phase lesen –
                      aber da steht das neue x5 noch gar nicht drin!
```

**Solutions:**
- **Forwarding (bypassing):** The result is "passed across the line" directly
  from the output of the EX stage before it lands in WB – a small shortcut that
  hands the fresh value on early. Solves most data hazards *without* losing any
  time.
- **Stall (bubble):** If forwarding doesn't work (classically: a `LW` whose value
  is only available after MEM), the following instruction has to **wait**. A
  "bubble" (an idle cycle) is inserted.

### 2. Structural hazard

Two instructions want **the same hardware** in the **same cycle** – for example IF
(fetching an instruction) and MEM (loading data) using the same memory port at
once.

**Solution:** Duplicate the hardware (separate instruction and data memories, a
**Harvard structure**) so that both stages can access at the same time.

### 3. Control hazard

A **branch** (`BEQ`, `JAL`) only decides in the EX stage *where* execution goes
next. By then, however, the pipeline has already fetched and decoded the
*following* (possibly wrong) instructions.

```
   BEQ x5,x6,ziel   IF │ ID │ EX │ ...        ← erst hier steht fest: Sprung oder nicht?
   (nächster?)           IF │ ID │ ...        ← schon geholt – aber richtig?
   (übernächster?)            IF │ ...        ← schon geholt – aber richtig?
                                  ↑
                   stimmt die Richtung nicht, müssen diese Befehle verworfen werden
```

**Solutions:**
- **Stall:** Halt after every branch until the target is known (simple, but costs
  cycles every time).
- **Branch prediction:** The hardware **guesses** whether and where the branch
  goes, and fetches on suspicion. If it guesses right (almost always for loops),
  the branch costs nothing; if it guesses wrong, the wrongly fetched instructions
  are discarded (pipeline flush) and it costs a few cycles. Modern processors put
  enormous effort in here – correct prediction is one of the biggest performance
  levers of all.

⚠️ **The key lesson.** All of this extra logic – forwarding paths, stall control,
branch prediction, flush mechanism – simply does **not exist** in the multi-cycle
core, and does not need to: since only *one* instruction is ever in flight, there
can be no overlap and hence no hazard. This simplicity is the real reason why a
multi-cycle core is so much easier to build *correctly*.

## G5.9 Why we do (not yet) pipeline

Now the project decision can be justified cleanly. Pipelining would bring us a
factor of 3–5 in throughput (G5.6) – that is a lot. But the price is the entire
hazard machinery from G5.8. The trade-off:

| Pro pipeline | Con pipeline (for us) |
|--------------|-----------------------|
| ~1 instruction/cycle instead of ~3–5 | forwarding logic needed |
| higher `f_max` possible | hazard detection + stalls needed |
| "proper" CPU architecture | branch prediction/flush needed |
| | **massively harder to get right** |
| | differential testing against PicoRV32 much trickier |

💡 **The project decision.** Our guiding principle is *simplicity and correctness
before speed* ([Chapter 7](07-rv32i-kern.md)). At 27 MHz the clock frequency is
not the bottleneck anyway; and even the factor of 3–5 would speed up the Linux
boot but not change it fundamentally. Against that stands **many times the design
and verification effort** – plus the very real risk of subtle hazard bugs, which
produce exactly the kind of sporadic bugs that are hardest to find. For a
teaching and tinkering project whose value lies in **understanding and a
demonstrably correct** result, the multi-cycle core is the right choice.

🔧 **Outlook.** A pipeline would be a big project in its own right – an appealing
one at that, precisely because the multi-cycle core provides a clean, verified
reference against which a pipelined variant could be tested differentially. More
on that in the [outlook, Chapter 21](21-debugging-ausblick.md).

## G5.10 Summary

- The **clock** has period `T` and frequency `f = 1/T`. A faster clock leaves the
  combinational logic **less time** between two edges.
- From the **setup rule** ([G4](G4-flipflop-setup-hold.md)) follows the limit
  `T_min = t_cq + t_logic + t_wire + t_setup`, hence `f_max = 1/T_min`.
  Clocking faster means violating setup → wrong values / metastability.
- The **critical path** (the longest combinational chain between two flip-flops)
  alone determines `f_max` – a chain is only as strong as its weakest link.
- **Latency** (time for *one* instruction) and **throughput** (instructions *per
  unit of time*) are different things; pipelining raises throughput, not latency.
- Three models: **single-cycle** (low `f_max`), **multi-cycle** (our core: short
  path, but several cycles/instruction), **pipeline** (high `f_max` *and* ~1
  instruction/cycle, but complex).
- **Project fact:** Our core is **multi-cycle**, reaches **~38 MHz** `f_max` and
  is clocked at a **safe 27 MHz** (margin, clean divider, sufficient).
- **Pipelining** = an assembly line with five stages (**IF/ID/EX/MEM/WB**) and
  pipeline registers; the price is **hazards** (data, structural, control),
  fought with **forwarding, stalls, branch prediction**.
- We do (not yet) pipeline: at 27 MHz the enormous complexity and verification
  effort outweighs the benefit – simplicity and correctness come first
  ([outlook, Chapter 21](21-debugging-ausblick.md)).

---

*Continue with [Chapter 2 – How an FPGA works](02-fpga-grundlagen.md).*
