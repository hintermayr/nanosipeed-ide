# Chapter 3 – Digital Logic & Verilog Crash Course

We do not describe hardware by placing LUTs and DFFs individually –
that would be madness with thousands of cells. Instead, we **describe** the
*behavior* in a **hardware description language**. We use **Verilog**.
This chapter familiarizes you with exactly as much Verilog as you need to read
the rest of the code.

## 3.1 The Mistake Everyone Makes First

Verilog *looks* like a programming language (C-like). But it is **not** one.
In C, code runs line by line. In Verilog you describe **hardware that
exists simultaneously**. All blocks are active *in parallel* – always. There is no
"next", there is only "at the next clock edge all registers change
simultaneously".

> **Key takeaway:** Verilog is a *circuit-diagram description*, not a program. You
> draw hardware with words.

## 3.2 Signals: `wire` and `reg`

There are two basic types of signals:

- **`wire`** – a *line*. Has no memory; its value is always whatever is
  currently being driven into it (combinational). Like a wire.
- **`reg`** – a signal to which you assign a value *inside a block*. It *can*
  become a register (DFF), but need not – that depends on the block.

Widths are given in square brackets:
```verilog
wire        a;        // 1 Bit
wire [31:0] bus;      // 32 Bit (Bit 31 = höchstwertig, Bit 0 = niederwertig)
reg  [7:0]  zaehler;  // 8 Bit
```

## 3.3 The Combinational Block: `always @*`

Logic *without* memory (LUTs) is described with `always @*` (or
`assign`). The block "fires" whenever an input changes:

```verilog
reg [31:0] summe;
always @* begin
    summe = a + b;      // = ist "blocking": sofort, wie in Mathematik
end
```
Or more concisely with `assign` for a `wire`:
```verilog
wire [31:0] summe = a + b;
```
Both describe an **adder** made of LUTs. No clock, no register – the
output follows the inputs immediately.

## 3.4 The Clocked Block: `always @(posedge clk)` – the Heart of It

Logic *with* memory (DFFs) is described with a block that reacts to the
**rising clock edge**:

```verilog
reg [7:0] zaehler;
always @(posedge clk) begin
    zaehler <= zaehler + 1;   // <= ist "non-blocking": erst bei der Flanke
end
```

This describes an **8-bit counter**: On every clock edge `zaehler` is incremented
by 1. Every `reg` that you assign in such a block becomes a **DFF**.

⚠️ **The most important detail: `<=` vs. `=`.**
- In clocked blocks you use **`<=`** (non-blocking). Meaning: "Compute
  the right-hand side with the *old* values, and apply the result *simultaneously*
  at the edge." This corresponds exactly to DFF behavior.
- In combinational blocks you use **`=`** (blocking): immediate assignment.

A classic beginner mistake is to mix the two. As a rule of thumb:
*clocked → `<=`, combinational → `=`.*

💡 **Background – why `<=` is "simultaneous".** Imagine two registers:
```verilog
always @(posedge clk) begin
    a <= b;
    b <= a;
end
```
With `<=`, `a` and `b` swap their values on every edge (both read the *old*
values). With `=`, `a` would first get `b` and then `b` the *new* `a` – a
different, wrong circuit. This "all registers change simultaneously" is
the foundation of synchronous digital design.

## 3.5 Modules: the Building Blocks

Everything in Verilog is organized into **modules** – like functions/classes, but as
hardware blocks. A module has **ports** (inputs/outputs):

```verilog
module zaehler8 (
    input  wire       clk,
    input  wire       resetn,     // aktiv-low Reset (0 = Reset)
    output reg  [7:0] wert
);
    always @(posedge clk) begin
        if (!resetn) wert <= 8'd0;     // Reset: auf 0
        else         wert <= wert + 1; // sonst: hochzählen
    end
endmodule
```

Modules are *instantiated* (built in) into other modules:
```verilog
zaehler8 u1 (.clk(clk), .resetn(rst_n), .wert(mein_wert));
```
Our processor is one large module that instantiates smaller ones (CPU, timer,
UART …). This is exactly the "circuit diagram of boxes" from [Chapter 1](01-einleitung.md).

## 3.6 Numbers and Constants

Verilog numbers carry the bit width before the apostrophe:
```verilog
8'd42       // 42 dezimal, 8 Bit
8'hFF       // 0xFF, 8 Bit
1'b0        // ein einzelnes 0-Bit
32'h0200_0008  // 32-Bit-Hex; Unterstriche sind nur zur Lesbarkeit
```

## 3.7 The State Machine (FSM) – the Be-All and End-All of Our Processor

Our processor is a **multi-cycle design**: An instruction needs several clocks,
and in each clock the CPU is in a certain **state** (Fetch, Execute,
Load-Wait …). Such **finite state machines (FSM)** are the
basic pattern. Schema:

```verilog
localparam S_FETCH=0, S_EXEC=1, S_LOAD=2;   // Zustandsnamen = Zahlen
reg [1:0] state;

always @(posedge clk) begin
    if (!resetn) state <= S_FETCH;
    else case (state)
        S_FETCH: begin /* Befehl holen */ state <= S_EXEC;  end
        S_EXEC:  begin /* ausführen   */ state <= S_FETCH; end
        S_LOAD:  begin /* ...         */ state <= S_FETCH; end
    endcase
end
```

📐 **Diagram – a simple CPU FSM:**

```mermaid
stateDiagram-v2
    [*] --> FETCH
    FETCH --> EXEC: Instruction fetched
    EXEC --> FETCH: normal instruction
    EXEC --> LOAD: load instruction
    LOAD --> FETCH: data ready
```

Almost every building block in this project is at its core such an FSM: the processor, the
SDRAM controller, the bus bridge. If you can read FSMs, you can read all the
code.

## 3.8 Memory (Arrays)

A memory is an array of `reg`:
```verilog
reg [31:0] ram [0:16383];        // 16384 Worte à 32 Bit = 64 KB
// Lesen/Schreiben mit Index:
daten <= ram[adresse];
ram[adresse] <= neue_daten;
```
The tools map such arrays – under the right conditions – onto
**BSRAM** (see [Chapter 2](02-fpga-grundlagen.md) and the BSRAM pitfall).

## 3.9 A Complete Mini Example: Blinking LED

So that everything comes together – a real, runnable module that makes an LED blink
at ~1 Hz (at a 27 MHz clock):

```verilog
module blink (
    input  wire clk27,
    output wire led
);
    reg [24:0] zaehler = 0;           // 25 Bit zählt bis ~33 Mio
    always @(posedge clk27)
        zaehler <= zaehler + 1;       // läuft über bei 2^25 ≈ 33,5 Mio
    assign led = zaehler[24];         // oberstes Bit wechselt ~ alle 0,6 s
endmodule
```
The top counter bit changes every 2²⁴ clocks ≈ 0.6 s → the LED blinks. With 30
lines of Verilog we have described hardware that consists of a counter (25 DFFs) and
a bit of logic. This is exactly how – only much larger – a processor comes about.

## 3.10 Simulation: Checking Behavior Before It Becomes Hardware

Before a design goes onto the board, we let it run in a **simulation** (the
program `iverilog`/`vvp`). There we write a **testbench** – a
Verilog module *without* ports that instantiates our design, generates clock and stimuli,
and checks results:

```verilog
module tb;
    reg clk = 0;
    always #5 clk = ~clk;           // Takt: alle 5 ns umschalten = 100 MHz (Sim)
    // ... Design instanziieren, Signale setzen, mit $display prüfen ...
    initial begin
        // Stimuli ...
        $display("Ergebnis = %d", wert);
        $finish;
    end
endmodule
```
`$display` prints (like `printf`), `$finish` ends the simulation. With such
testbenches we checked *every* milestone – often against a self-written
test program that outputs "PASS n/n". More on that in the next chapter.

## 3.11 Summary

- Verilog *describes hardware*, not a program; all blocks run **in parallel**.
- **`wire`** = line (combinational), **`reg`** = assignable signal (often DFF).
- **`always @*`** = logic without a clock (`=`), **`always @(posedge clk)`** = register
  (`<=`, "all simultaneously at the edge").
- **Modules** with **ports** are the building blocks; you instantiate them within one another.
- **State machines (FSMs)** are the basic pattern of almost every building block here.
- **Simulation + testbench** check the behavior before it becomes hardware.

Now we know what we describe hardware with. In the next chapter we see
which **tools** turn it into a bitstream (and a running chip).

---

*Continue with [Chapter 4 – The Open-Source FPGA Toolchain](04-toolchain.md).*
