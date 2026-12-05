# G4 – Flip-Flops, Registers and Finite State Machines

In the fundamentals chapter [G3](G3-kombinatorische-logik.md) we built logic
that has **no memory**: gates, multiplexers, adders. Its output depends
*only* on what is currently at the inputs. Apply the same inputs
and you get the same result – every time, immediately. That is **combinational
logic**.

You cannot build a computer with that alone. A computer has to **remember** something: where it
currently is in the program, what value a register holds, which step of a lengthy access
the memory controller is in. It needs **state**. This chapter shows how logic becomes memory –
from a single feedback gate to the complete **finite state machine
(FSM)**, the basic pattern on which *almost every* building block of this project is
built.

> **Rule of thumb:** combinational logic answers "What is it now?". Sequential logic
> answers "What was it before?". Only memory turns a circuit
> into a machine.

## G4.1 Why Memory? Feedback

The decisive trick is called **feedback**: you route the output
of a circuit back to its input. As a result the new value depends on the
*old* value – the circuit "remembers".

The simplest example is two cross-coupled NOR gates
(NOR). Each gate drives the input of the other:

```
        ┌──────────────┐
   S ──▶│              │
        │   NOR  (A)   ├──┬──▶ Q
     ┌─▶│              │  │
     │  └──────────────┘  │
     │                    │
     │  ┌──────────────┐  │
     └──┤              │◀─┘
        │   NOR  (B)   │
   R ──▶│              ├─────▶ Q̄  (invertiertes Q)
        └──────────────┘
```

As long as the two gates "support" each other, the output `Q`
stays stable – even when you let go of the inputs again. The circuit **stores
one bit**. It is exactly this feedback that distinguishes sequential from
combinational logic.

💡 **Background – where is the memory physically here?** No capacitor, no
magnetic disk. The bit "lives" solely in the running feedback: two
groups of transistors confirming each other's state. If you remove the voltage,
the memory is lost immediately. That is why this memory is **volatile**
– like the entire SRAM/BSRAM in the FPGA from [G2](G2-fpga-grundlagen.md).

## G4.2 The SR Latch: the First Memory

The circuit from G4.1 is called an **SR latch** (set/reset). It has two inputs
and remembers one bit:

| S (Set) | R (Reset) | Q (afterwards) | Meaning                       |
|---------|-----------|------------|---------------------------------|
| 0       | 0         | Q (old)    | **Hold** – value stays put |
| 1       | 0         | 1          | **Set** – Q becomes 1           |
| 0       | 1         | 0          | **Reset** – Q becomes 0       |
| 1       | 1         | –          | **forbidden** (both 0, unstable)|

The first row is the decisive one: with `S=R=0` the latch **holds** its
old value. That is the memory. With `S` you set it to 1, with `R` to 0.

⚠️ **The forbidden state.** If you drive `S=1` *and* `R=1`, both
outputs become 0 – which contradicts the idea "`Q` and `Q̄` are opposites".
Worse: if you release both at the same time, the gates "race"
each other, and which value settles is **random**. This race
(race condition) is the ancestor of all timing problems in digital
design – and the reason why we move on to the clocked flip-flop shortly.

## G4.3 The D Latch: Level-Controlled

The raw SR latch is unwieldy (two inputs, forbidden state). More practical
is the **D latch**: it has a data input `D` and an **enable input**
`EN`.

- As long as `EN = 1`, the latch is **transparent**: `Q` follows `D`
  directly, like a wire.
- As soon as `EN = 0`, the latch **freezes** the last value and holds it.

```
   D ──┬──────────────▶│ S-Zweig ┐
       │               │          │  SR-
   EN ─┼──────────────▶│          ├─ Latch ──▶ Q
       │  ┌──────┐     │          │
       └─▶│ NICHT├────▶│ R-Zweig ┘
          └──────┘
```

Because `D` controls the path to `S` and (inverted) to `R`, the forbidden
state is ruled out. The D latch is called **level-triggered**:
it reacts *as long as* the level `EN` is high – not to a moment, but
to a whole time span.

That is exactly the problem. "Transparent for a while" means: if
`D` wobbles while `EN=1`, `Q` wobbles along. For an orderly design we want
instead an **exact, sharp instant** at which the value is captured.
This wish leads directly to the flip-flop.

## G4.4 The D Flip-Flop: Edge-Triggered – the Basic Building Block

The **D flip-flop (DFF)** does not capture the value of `D` during a level,
but **at the moment of a clock edge** – usually the **rising edge**,
the transition of the clock signal from 0 to 1.

```
      Takt  __┌──┐    ┌──┐    ┌──┐
      clk  ___│  └────┘  └────┘  └──
              ▲        ▲        ▲
              │        │        │
          steigende Flanken: NUR hier wird D übernommen
```

Between the edges, the output `Q` is **completely deaf**: no matter what `D`
does, `Q` does not change. Only when the next rising edge arrives is
the `D` value present at that time captured and held until the edge after next.

| Input | On rising edge | Between edges |
|---------|-----------------------|----------------------|
| D       | is captured into Q| is ignored       |
| Q       | = D (from the edge)  | holds the value        |

The difference latch ↔ flip-flop is the core of this chapter:

| Property        | D latch (level-triggered)        | D flip-flop (edge-triggered)   |
|--------------------|---------------------------------|---------------------------------|
| Reacts to       | **level** of EN (whole duration)  | **edge** of clk (one moment) |
| Transparent        | yes, as long as EN=1                | never – only at the edge         |
| Behavior of Q    | follows D while open           | changes only at the edge      |
| Use today      | rare, special cases              | **standard** in every design    |

💡 **Background – how do you make a flip-flop from latches?** You connect two
D latches in series (master-slave), enabled with *opposite* clock levels.
The master latch captures while the clock is low; at the
moment the clock changes, it passes the value on to the slave latch, which then
holds it. The result: capture in exactly one sharp instant – the rising
edge. You do not have to build this construction yourself; the toolchain generates
DFFs from your Verilog. But it explains *why* "edge" and not "level".

📐 **Diagram – the master-slave D flip-flop.** Two D latches in series, enabled with
opposite clock levels: while the clock is low, the
master latch takes in the value; at the moment of the rising edge it passes it to the
slave latch, which holds it until the next edge. The result is the
desired **edge-exact** capture.

```mermaid
flowchart LR
    D["Input D"] --> M["Master latch · captures when clock low"]
    M --> S["Slave latch · outputs when clock high"]
    S --> Q["Output Q · held edge-exact"]
    CLK["clk"] -.->|"Clock low · master transparent"| M
    CLK -.->|"rising edge · hand-over to slave"| S
```

🔧 **In Verilog** this very D flip-flop is the clocked block
`always @(posedge clk)` from [Chapter 3](03-verilog-crashkurs.md): every `reg`
that you assign there with `<=` becomes a DFF. The sentence "all registers change
simultaneously at the edge" is nothing other than the edge control of
all DFFs on *one* common clock.

This is what a single D flip-flop looks like in Verilog – the smallest clocked
building block there is:

```verilog
// D flip-flop with synchronous reset: the basic building block of all memory.
module dff(
    input  wire clk,     // clock - only the rising edge counts
    input  wire rst,     // synchronous reset (only takes effect at the edge)
    input  wire d,       // data input
    output reg  q        // stored value
);
    // 'posedge clk' = exactly the sharp moment of the rising edge.
    always @(posedge clk) begin
        if (rst) q <= 1'b0;   // on reset: capture 0
        else     q <= d;      // otherwise: freeze the present D value
    end
endmodule
```

The assignment arrow `<=` (non-blocking) is no accident: it says "take
the value that is present *before* the edge". That is exactly why all flip-flops
can read and write their neighbors at the same time without getting in each other's way.

## G4.5 The Register: n Flip-Flops Side by Side

A single DFF stores **one** bit. If you place `n` of them side by side and
connect them all to **the same clock**, you get a **register** – a
memory for an `n`-bit word:

```
         clk ───┬──────┬──────┬──────┬───      (ein gemeinsamer Takt)
                │      │      │      │
   D[3] ──▶ ┌───┴──┐┌──┴───┐┌─┴────┐┌┴─────┐
   D[2] ──▶ │ DFF  ││ DFF  ││ DFF  ││ DFF  │
   D[1] ──▶ │  3   ││  2   ││  1   ││  0   │
   D[0] ──▶ └───┬──┘└──┬───┘└─┬────┘└┬─────┘
             Q[3]   Q[2]   Q[1]   Q[0]       → 4-Bit-Wort
```

On every rising edge all four flip-flops capture their
`D` value simultaneously. This is how flip-flops become the memory we need everywhere:

- The **32 processor registers** `x0`–`x31` are 32 such 32-bit registers
  (see [Chapter 5](05-prozessor-grundlagen.md), section 5.2).
- The **program counter (PC)** is a single 32-bit register.
- Every **pipeline/intermediate stage** in a controller is a register.

📐 **Diagram – register as a clock-edge snapshot:**

```
             │ vor Flanke │ FLANKE │ nach Flanke │
   D (Eingang)   0xABCD        ↑        0x1234     ← D darf sich ändern
   Q (gespeich.) 0x0000      0xABCD     0xABCD     ← Q = der Wert ZUR Flanke
                              └── hier übernommen, dann gehalten
```

The register is thus the hardware equivalent of a variable: it keeps
its value until a clock edge writes a new one into it.

## G4.6 Clock, Setup and Hold Time: the Rules of the Game

A flip-flop captures `D` "at the edge" – but physics is not quite that pinpoint.
For a DFF to capture a *reliable* value, `D` has to be present **stable** in a small
time window around the edge:

- **Setup time (t_su):** `D` must be settled a short while **before** the edge.
- **Hold time (t_h):** `D` must remain stable a short while **after** the edge.

```
                         Taktflanke
                             ▼
   clk ────────────────┐ ┌───────────
                       └─┘
            ┌── t_su ──┐ ┌── t_h ──┐
   D   ─────┤  stabil  │ │ stabil  ├──────  ← in diesem Fenster NICHT ändern!
            └──────────┴─┴─────────┘
```

If you violate this window – `D` changes exactly at the critical moment –
the flip-flop falls into an undecided limbo state.

⚠️ **Metastability.** That is exactly this limbo state: the DFF's output
hovers between 0 and 1 for a while instead of deciding immediately. Usually
it "tips" to a valid value after a short time – but which one is not
predictable, and rarely it takes unusually long. In a fully clocked
circuit with setup/hold times respected, this **never** happens. It only
becomes dangerous at the edges of the chip, where **asynchronous** signals come in
(a button, a signal from another clock domain). There you use a
**synchronizer**: two DFFs in series that give the signal two clocks of time
to settle before the rest of the circuit sees it.

💡 **Background – where does the maximum clock frequency come from?** Between two
registers lies combinational logic (e.g. the ALU). A signal needs time
to pass through it (gate and wire delays). This longest path is called the
**critical path**. The clock may only bring the next edge once the
signal has traversed the critical path *and* has also met the setup time of the destination register.
In short: **t_clock ≥ t_logic + t_setup**. This gives the
maximum clock frequency (27 MHz in our case) – not from an arbitrary choice,
but from the physics of the slowest path. The toolchain computes this in the
**timing report** (see [Chapter 4](04-toolchain.md)).

## G4.7 Synchronous Design: Why a Common Clock

Almost all of today's digital engineering – and every building block of this project –
follows the principle of **synchronous design**: all flip-flops hang on the **same clock**
and change their state **together** on the same edge.

That sounds restrictive but is a breakthrough:

| Without a common clock (asynchronous) | With a common clock (synchronous)      |
|-----------------------------------|--------------------------------------|
| Every part ticks on its own         | Everything in lockstep               |
| Races between paths        | No races: one fixed moment      |
| Timing extremely hard to prove  | Timing = one setup/hold check per path|
| Hardly checkable by tools       | Tools compute f_max automatically   |

The gain: you only have to guarantee that **every** path between two flip-flops
finishes within one clock period. Then the whole design "fits together"
automatically, no matter how complex it is. That is why our SoC has exactly **one
27 MHz clock** running through everything (only a few special cases such as the SDRAM have
their own derived clock domain with a clean crossing).

> **Rule of thumb:** synchronous design trades a little speed for a great deal of
> predictability. It is the reason large chips can be mastered at all.

## G4.8 Two Classic Register Circuits: Counter and Shift Register

Before we get to the general FSM, two simple, ubiquitous
register circuits – both are sequential building blocks made of flip-flops.

### The Counter

A **counter** is a register whose new value is the old value increased by 1.
Feedback in its purest form: `Q_new = Q_old + 1` on every edge.

```
   ┌──────────────────────────────┐
   │   Register (n DFFs)   Q ─────┼──┬──▶ Ausgang
   └──────────▲───────────────────┘  │
              │        ┌──────┐       │
              └────────┤  +1  │◀──────┘
                       └──────┘   (kombinatorischer Addierer)
```

The blinking LED from [Chapter 3](03-verilog-crashkurs.md) was exactly that: a
25-bit counter whose top bit is brought out as the LED. Counters are everywhere:
clock dividers, timeouts, baud rate generators (see the UART in
[K5](05-prozessor-grundlagen.md) and the timer).

### The Shift Register

A **shift register** is a chain of flip-flops in which each passes its value
on to its neighbor. On every edge the bit pattern "moves" by one
position:

```
   seriell ──▶┌───┐──▶┌───┐──▶┌───┐──▶┌───┐──▶ seriell
     rein     │DFF│   │DFF│   │DFF│   │DFF│      raus
              └───┘   └───┘   └───┘   └───┘
               ▲       ▲       ▲       ▲
               └───────┴── clk ┴───────┘
```

This converts **serial** (bit by bit over *one* line) to **parallel**
(a whole word on many lines) and back. That is the heart of every serial
interface: **SPI** shifts a byte out bit by bit over one line and
simultaneously one in. Our SD card and W5500 Ethernet access does exactly
that (see [K8](K8-spi-sd.md) and [K9](K9-ethernet-w5500.md)).

## G4.9 The Finite State Machine (FSM)

Counters and shift registers follow a **fixed** rule. Often we need more:
a circuit that continues **differently** depending on the situation – first
fetch, then compute, then store; or wait until a handshake arrives. This is
what the **finite state machine** (FSM) does.

An FSM consists of three parts:

1. **State storage** – a register that holds the current **state**
   (e.g. `FETCH`, `EXEC`, `WAIT`). This is the sequential part (DFFs).
2. **Transition function** – combinational logic that computes the **next state** from the *current
   state* + *inputs*.
3. **Output function** – combinational logic that produces the **output signals** (control signals) from the state (and
   possibly the inputs).

📐 **Diagram – the structure of every FSM:**

```mermaid
flowchart LR
    E["Inputs"] --> UE["Transition function · combinational"]
    ZR["State register · DFFs"] --> UE
    UE -->|"next state"| ZR
    ZR --> AF["Output function · combinational"]
    AF --> A["Outputs"]
    CLK["clk"] -.->|"edge"| ZR
```

You can see the three parts and the central feedback: the state register
feeds the transition function, whose result becomes the new
state at the next edge. **An FSM is nothing other than a register with clever
feedback** – exactly the pattern from G4.1, just in general form.

## G4.10 Moore vs. Mealy: Two Ways to Form the Output

There are two variants, depending on *what* the output signals are
formed from:

- **Moore machine:** the output depends **only on the state**. Every state has
  its fixed output. The outputs change only when the state changes –
  i.e. synchronously with the clock, nicely "clean".
- **Mealy machine:** the output depends on **the state *and* the inputs**.
  As a result the output can react to an input change already *within* a
  state – faster, but the outputs can wobble briefly
  (they are combinationally coupled to the inputs).

| Property        | Moore                       | Mealy                          |
|--------------------|-----------------------------|--------------------------------|
| Output depends on | state only               | state **and** inputs       |
| Reaction           | one clock later (synchronous)| immediate (within the same clock)   |
| Outputs           | smooth, edge-clean       | can "glitch"              |
| Number of states  | often somewhat more              | often somewhat fewer             |
| Good for            | clean control signals       | fast reaction, handshakes  |

📐 **Diagram – where the output is tapped:**

```
   MOORE:   Eingänge ─▶[Übergang]─▶(Zustand)─▶[Ausgabe]─▶ Ausgänge
                                        └── nur der Zustand zählt

   MEALY:   Eingänge ─┬─▶[Übergang]─▶(Zustand)─┐
                      └──────────────────────▶[Ausgabe]─▶ Ausgänge
                                        Zustand UND Eingänge
```

💡 **In practice** you mix both freely. Our processor, the
SDRAM controller and the SPI logic are **Moore-like** at their core (the
control signals hang on the state), but use Mealy-like transitions at the handshake points
(the *next* state depends on `mem_ready`,
`spi_done` etc.). You do not have to separate the two terms dogmatically –
what matters is understanding *where* an output signal gets its value from.

## G4.11 A Worked Example: the Traffic Light FSM

Nothing explains an FSM better than a complete small example. We build
a **pedestrian traffic light** with four states. It is a **Moore machine**: every
state directly determines the lamps.

**The states and their output (Moore – output depends only on the state):**

| State   | Red | Yellow | Green | Meaning                 | Duration     |
|-----------|-----|------|------|---------------------------|-----------|
| `ROT`     | 1   | 0    | 0    | cars stop              | long      |
| `ROTGELB` | 1   | 1    | 0    | "green soon"             | short     |
| `GRUEN`   | 0   | 0    | 1    | cars go              | long      |
| `GELB`    | 0   | 1    | 0    | "red soon"              | short     |

The transitions are controlled by a **timer** (a counter from G4.8): when the state's time
runs out, it reports `t_abgelaufen = 1`, and the FSM moves to the next
state. In addition there is a **request button** `anf` (a pedestrian
presses it): it only allows the change from `GRUEN` once somebody wants to wait –
that makes one transition **Mealy-like** (it depends on the input `anf`).

📐 **Diagram – the traffic light as a state machine:**

```mermaid
flowchart LR
    START(["Start"]) --> ROT["ROT · red is 1"]
    ROT -->|"t_abgelaufen"| ROTGELB["ROT and GELB · red is 1 · yellow is 1"]
    ROTGELB -->|"t_abgelaufen"| GRUEN["GRUEN · green is 1"]
    GRUEN -->|"t_abgelaufen and anf"| GELB["GELB · yellow is 1"]
    GELB -->|"t_abgelaufen"| ROT
```

**The state transition table** – for every combination of current
state and inputs it lists the next state. This is the complete, formal
description of the transition function:

| Current state | `t_abgelaufen` | `anf` | Next state |
|-------------------|----------------|-------|------------------|
| `ROT`             | 0              | –     | `ROT`  (wait)  |
| `ROT`             | 1              | –     | `ROTGELB`        |
| `ROTGELB`         | 0              | –     | `ROTGELB`        |
| `ROTGELB`         | 1              | –     | `GRUEN`          |
| `GRUEN`           | 0              | –     | `GRUEN`          |
| `GRUEN`           | 1              | 0     | `GRUEN` (nobody waiting) |
| `GRUEN`           | 1              | 1     | `GELB`           |
| `GELB`            | 0              | –     | `GELB`           |
| `GELB`            | 1              | –     | `ROT`            |

This is how you read the table: "If I am in state `ROT` and the timer has not
yet expired (`t_abgelaufen=0`), I stay in `ROT`." Every row is an
arrow in the diagram. Together they describe the traffic light's behavior **completely**
– there is no case left open. This completeness is the value
of a transition table: it forces you to consider *every* situation.

🔧 **As Verilog** this would be exactly the `case` scheme from
[Chapter 3](03-verilog-crashkurs.md), section 3.7: a `reg [1:0] state` for
the four states, an `always @(posedge clk)` with `case (state)`, and in each
branch the assignment of the next state according to the table above. The lamps `rot`,
`gelb`, `gruen` would come from a combinational `always @*` that depends only on
`state` (Moore). More states, more inputs – the pattern stays
identical.

🔧 **The whole traffic light as Verilog.** Here you see the three FSM parts from G4.9
cleanly separated: a `reg` as the **state register**, a clocked `case` as the
**transition function** and a combinational `always @*` as the
**output function**:

```verilog
module ampel(
    input  wire clk,
    input  wire t_abgelaufen,   // timer reports: state time is over
    input  wire anf,            // pedestrian request
    output reg  rot, gelb, gruen
);
    // State encoding - 2 bits suffice for 4 states
    localparam ROT = 2'd0, ROTGELB = 2'd1, GRUEN = 2'd2, GELB = 2'd3;
    reg [1:0] state = ROT;      // the state register (DFFs)

    // 1) Transition function: sequential, clocked -> next state
    always @(posedge clk) begin
        case (state)
            ROT:     if (t_abgelaufen)        state <= ROTGELB;
            ROTGELB: if (t_abgelaufen)        state <= GRUEN;
            GRUEN:   if (t_abgelaufen && anf) state <= GELB;  // Mealy-like condition
            GELB:    if (t_abgelaufen)        state <= ROT;
        endcase
    end

    // 2) Output function: purely combinational, depends ONLY on the state -> Moore
    always @* begin
        rot   = (state == ROT) || (state == ROTGELB);
        gelb  = (state == ROTGELB) || (state == GELB);
        gruen = (state == GRUEN);
    end
endmodule
```

Compare line by line with the state transition table above: every
`case` branch is a table row, every arrow in the diagram a `state <=`
assignment. This mechanical correspondence is what makes FSMs so reliable –
you can read the behavior straight off the table.

## G4.12 A Second Example: a Handshake Protocol

Traffic lights are illustrative, but our hardware mostly speaks **protocols**.
Recall the `ready` handshake of the memory bus from
[Chapter 5](05-prozessor-grundlagen.md), section 5.4. The **master side**
of such an access is also a small FSM:

```mermaid
flowchart LR
    START(["Start"]) --> IDLE["IDLE · valid is 0"]
    IDLE -->|"access wanted"| REQ["REQUEST · valid is 1"]
    REQ -->|"ready is 0 · wait"| REQ
    REQ -->|"ready is 1"| DONE["CAPTURE · read data"]
    DONE -->|"done"| IDLE
```

The interesting transition is `REQ --> REQ` at `ready=0`: the FSM **waits on
itself**, stays in the same state as long as the memory does not yet report `ready`.
This is exactly the mechanism by which the CPU waits for slow memory. And this is how
the signals look over time:

```
   Takt       1     2     3     4     5
   Zustand  IDLE   REQ   REQ   DONE  IDLE
   valid    __┌──────────────┐________
             _│              │        
   ready    ___________┌─────┐________    ← Speicher antwortet erst in Takt 4
             __________│     │        
   rdata    ──────────⟨ gültig ⟩──────    ← übernehmen, wenn ready=1
```

In clock 2 the FSM sets `valid=1` and waits. The memory needs until clock 4,
then reports `ready=1`, the FSM reads `rdata` and goes via `DONE` back to
`IDLE`. The same FSM works with 1-clock RAM and with multi-cycle SDRAM –
it **simply waits as long as necessary**. That is the strength of the
state machine: sequence and time cleanly separated.

## G4.13 The Common Thread: Everything Is an FSM

Now the connection that carries this whole book. Once you have understood the FSM,
you understand the **architecture of every single building block** of this project.
They are all built on the same pattern: state register + transition table +
output.

| Building block                 | Chapter | States (simplified)                         |
|--------------------------|---------|------------------------------------------------|
| Processor core (CPU)     | [K4](K4-prozessor.md) | `FETCH → DECODE → EXEC → MEM → WB`  |
| SDRAM controller         | [K6](K6-sdram.md)     | `INIT → IDLE → ACTIVE → READ/WRITE → PRECHARGE` |
| SPI / SD card           | [K8](K8-spi-sd.md)    | `IDLE → CMD → SHIFT(8×) → RESP → DONE`     |
| Ethernet (W5500)         | [K9](K9-ethernet-w5500.md) | `IDLE → OPCODE → ADDR → DATA → DONE`  |

Look at them side by side: four completely different tasks – executing instructions,
refreshing DRAM, shifting a byte serially, reading an Ethernet register
– and yet **the same skeleton**. Each has a state register, a
handful of states, transitions that often wait for a `ready`/`done` signal, and
output signals that depend on the state.

> **Rule of thumb:** there is not a single big "trick" in this project. There is
> only the same principle again and again – a register that hangs on to its own
> output – in ever new guises. Whoever reads *one* FSM reads
> *all* of them.

💡 **Background – why is this so universal?** Every task that consists of
**steps in a sequence** and has to **wait** for events along the way
is at its core an FSM. That applies to practically every hardware controller.
Software solves such sequences with a loop and variables; hardware solves them
with a state register and a transition table. It is the same thinking,
once in time (software) and once in space made of gates (hardware).

## G4.14 Summary

- **Feedback** – routing the output back to the input – creates
  **memory**. That is the step from combinational to **sequential**
  logic.
- The **SR latch** stores one bit but has a forbidden state; the
  **D latch** is **level-triggered** (transparent as long as `EN=1`).
- The **D flip-flop** is **edge-triggered**: it captures `D` only in a
  sharp instant – the **rising clock edge**. It is the **basic building block**
  of all memory.
- `n` flip-flops on a common clock form a **register** (an `n`-bit word):
  PC, the 32 CPU registers, every intermediate stage.
- **Setup/hold time** are the rules of the game around the clock window; violating them
  leads to **metastability**. The **critical path** determines the maximum
  clock frequency.
- **Synchronous design** (one common clock for everything) trades some speed
  for a great deal of **predictability** – that is why it is the standard.
- **Counters** and **shift registers** are the simplest sequential
  building blocks (clock dividers, serial interfaces).
- A **finite state machine (FSM)** = state register + transition function
  + output function. **Moore** (output from the state only) vs. **Mealy** (also from
  inputs).
- A **state transition table** describes the behavior completely – every
  row is an arrow in the state diagram.
- **The common thread:** processor, SDRAM controller, SPI/SD and W5500
  ([K4](K4-prozessor.md), [K6](K6-sdram.md), [K8](K8-spi-sd.md),
  [K9](K9-ethernet-w5500.md)) are **all** FSMs. Whoever understands FSMs understands the
  whole hardware of this book.

That completes the toolbox of digital engineering: from [G3](G3-kombinatorische-logik.md)
the computing logic, from G4 the memory and the sequencing control. Everything that
follows in the code walkthrough chapters is a composition of exactly these
two ingredients.

---

*Continue with [G5 – From Logic Gate to Memory Word: RAM, ROM and Buses](G5-speicher-busse.md).*
