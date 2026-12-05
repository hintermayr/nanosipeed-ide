# G17 – Digital Signals in Practice: Levels, Edges, Metastability, Debouncing

So far we have treated digital logic as if there were only **0** and **1** –
clean, ideal bits. In [G3](G3-boolesche-logik.md) gates computed with these two
values, in [G4](G4-flipflops-fsm.md) flip-flops stored them. That is the right way
of thinking as long as a signal runs from register to register *inside* the chip.

At the **edges** of the chip the world looks different. There a bit is not a
mathematical 0, but a **voltage** on a wire – 0.2 volts, or 3.1 volts, or, for a
brief moment, something in between. There signals arrive that **know nothing about
the chip's clock**: a button that a human presses, the receive line of a serial
interface, a sensor on a bus. This chapter is about exactly this boundary layer –
about how a real voltage becomes a reliable bit, and what goes wrong if you ignore
it.

> **Rule of thumb:** Inside the chip, a bit is a number. At the edge of the chip it
> is a voltage with propagation delay, noise and bounce. Robust digital design is
> the art of reliably turning one into the other.

G4 has already named the *rules of the game* (setup/hold) and the *tool* (the
synchronizer). G17 now puts this into practice: it explains **why** these rules
exist, **what** physically happens when they are violated, and **how** the
concrete building blocks of this project – UART receiver, I2C bus, the buttons of
the Tang Nano – deal with it.

## G17.1 Logic levels are voltages: VIL, VIH, VOL, VOH

A digital output does not drive an "ideal" value, but a voltage against ground. An
input measures this voltage and must decide: is this a 0 or a 1? For this to work
between different components, every **logic standard** defines four thresholds.
Our Tang Nano runs its normal GPIOs in the **LVCMOS33** standard – CMOS logic with
a 3.3 V supply (see the pin table in [Chapter 1b](01b-board-detail.md), column
"LVCMOS33").

| Threshold | Name | Meaning | typ. value at 3.3 V |
|-----------|------|---------|---------------------|
| **VOH** | Output High | minimum voltage an **output** delivers for a 1 | ≥ 2.4 V |
| **VOL** | Output Low | maximum voltage an **output** delivers for a 0 | ≤ 0.4 V |
| **VIH** | Input High | from this voltage on, an **input** reliably recognizes a 1 | ≥ 2.0 V |
| **VIL** | Input Low | up to this voltage, an **input** reliably recognizes a 0 | ≤ 0.8 V |

Two things stand out. First, **output and input differ**: the output must speak
"more clearly" (high above 2.4 V, low below 0.4 V) than the input needs in order
to understand (from 2.0 V or up to 0.8 V). Second, between 0.8 V and 2.0 V gapes a
**forbidden zone** – if the input measures there, the result is undefined.

📐 **Diagram – the voltage zones of a 3.3 V input:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 560 220" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="20" y="20" fill="#10233f">Voltage zones of a 3.3 V input (LVCMOS33)</text>
  <line x1="120" y1="30" x2="120" y2="200" stroke="#1a3a6b" stroke-width="1.5"/>
  <rect x="120" y="30" width="180" height="67" fill="#2e7d32" opacity="0.15"/>
  <rect x="120" y="97" width="180" height="62" fill="#b23b3b" opacity="0.18"/>
  <rect x="120" y="159" width="180" height="41" fill="#2e7d32" opacity="0.15"/>
  <line x1="120" y1="76" x2="300" y2="76" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="5 3"/>
  <line x1="120" y1="97" x2="300" y2="97" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="120" y1="159" x2="300" y2="159" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="120" y1="179" x2="300" y2="179" stroke="#3a5a8c" stroke-width="1.2" stroke-dasharray="5 3"/>
  <g fill="#10233f" text-anchor="end" font-size="11">
    <text x="114" y="34">3.3 V</text>
    <text x="114" y="80">2.4 V</text>
    <text x="114" y="101">2.0 V</text>
    <text x="114" y="163">0.8 V</text>
    <text x="114" y="183">0.4 V</text>
    <text x="114" y="203">0.0 V</text>
  </g>
  <text x="210" y="66" text-anchor="middle" fill="#2e7d32">safe HIGH (1)</text>
  <text x="210" y="132" text-anchor="middle" fill="#b23b3b">FORBIDDEN ZONE</text>
  <text x="210" y="184" text-anchor="middle" fill="#2e7d32">safe LOW (0)</text>
  <g fill="#10233f" font-size="11">
    <text x="310" y="80">VOH &#8211; output delivers at least this</text>
    <text x="310" y="101">VIH &#8211; from here the input reads 1</text>
    <text x="310" y="163">VIL &#8211; up to here the input reads 0</text>
    <text x="310" y="183">VOL &#8211; output stays below this</text>
  </g>
</svg>

## G17.2 Noise margin: why the gap is intentional

That the output is stricter than the input is no coincidence, but the actual trick
of digital electronics. The difference is called the **noise margin** and is the
built-in immunity to interference:

- **NMH** (high side) = VOH − VIH = 2.4 V − 2.0 V = **0.4 V**
- **NML** (low side) = VIL − VOL = 0.8 V − 0.4 V = **0.4 V**

If an output sends a 1 with at least 2.4 V, the line may pick up up to 0.4 V of
interference on the way (coupled-in noise, voltage drop) before the signal slips
below the receiver's 2.0 V threshold and is misread. This very buffer makes digital
signals so robust: an analog signal would simply be 0.4 V wrong with 0.4 V of
interference; a digital one does **not become wrong at all** as long as the
interference stays within the noise margin.

💡 **Background – why digital electronics works at all.** Every time a gate passes
on a signal, it "refreshes" the levels: a slightly noisy 2.9 V one at the input is
passed on as a clean 3.3 V one at the output. The forbidden zone is thereby
"pushed away" anew each time. That is why a signal can run through thousands of
gates without degrading – unlike an analog one, which gets worse with every stage.
The noise margin is the reason why perfect logic can be built from imperfect
transistors ([G1](G1-transistor-gatter.md)).

⚠️ **Mixing voltages.** LVCMOS33 expects 3.3 V levels. If you connect a 5 V
component directly to a 3.3 V input of the FPGA, its high level exceeds the
permitted input voltage and can damage the pin. Conversely, a 3.3 V output
(2.4 V+) is usually still recognized as a 1 by a 5 V input – but you should not
rely on that. Level shifters or voltage dividers belong at every such boundary.

## G17.3 Edges: the transition is the event

A signal is not just "0" or "1", but switches between the two. This switch is
called an **edge**:

- **Rising edge**: transition 0 → 1.
- **Falling edge**: transition 1 → 0.

In [G4](G4-flipflops-fsm.md) we learned the fundamental difference between
**level-sensitive** (the D latch reacts *as long as* a level is present) and
**edge-triggered** (the D flip-flop takes over `D` only at the *moment* of the
rising clock edge). This difference is decisive in practice: nearly all signals in
our SoC are processed on the **rising edge of the 27 MHz clock** – that is the
synchronous design from G4.7.

Edges do not occur only in the clock, however. They are often themselves the
**information event**:

| Signal | relevant edge | Meaning |
|--------|---------------|---------|
| UART RX (idle = high) | **falling** edge | start bit: a byte begins ([K11](K11-code-uart.md)) |
| I2C START | **falling** edge of SDA while SCL=1 | transaction start ([K7](K7-code-periph.md)) |
| Button | **falling** edge (with pull-up) | button was pressed |
| Interrupt line | edge or level | event announces itself ([G11](G11-interrupts-konzept.md)) |

💡 **Background – why you need a "clean" edge.** An ideal edge is vertical: from 0
to 1 in zero time. In reality the voltage rises over a short but finite time – the
**rise time**. During this time the signal passes through the forbidden zone from
G17.1. An input that measures exactly then can "choke". Two things help: first,
fast, steep edges (little time in the gray zone). Second – and this is the lever we
have in our hands – **not measuring constantly**, but at a time when the signal has
long been stable. This is exactly what the clock edge does: it samples the signal
once per period, and the critical path (G4.6) guarantees that everything has
settled by then.

## G17.4 Metastability and the two-flip-flop synchronizer

G4.6 made it precise: a flip-flop reliably takes over `D` only if `D` is stable in
a small window around the edge – the **setup and hold time**. Within the
synchronous design this is guaranteed. An **asynchronous** input signal knows
nothing of this, however: a button or the UART line can switch exactly in this
critical window because it does not know the chip's clock.

If this happens, the flip-flop enters **metastability**: its output hangs for a
while in the forbidden zone between 0 and 1 instead of deciding immediately. After
a short but **unpredictable** time it falls to a valid value – which one is a
matter of chance.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 244" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="250" y1="24" x2="250" y2="214" stroke="#dbe3f0" stroke-width="1"/>
  <text x="250" y="18" text-anchor="middle" fill="#b23b3b">Setup/hold violated</text>
  <text x="20" y="54" fill="#10233f">D</text>
  <polyline points="60,35 240,35 260,65 420,65" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="150" y="30" fill="#10233f" font-size="10">changes at the edge</text>
  <text x="20" y="124" fill="#10233f">clk</text>
  <polyline points="60,135 250,135 250,105 420,105" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="256" y="100" fill="#10233f" font-size="10">rising edge</text>
  <text x="20" y="194" fill="#10233f">Q</text>
  <polyline points="60,205 250,205" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <rect x="250" y="173" width="60" height="34" fill="none" stroke="#b23b3b" stroke-width="1.5" stroke-dasharray="4 3"/>
  <text x="280" y="195" text-anchor="middle" fill="#b23b3b">????</text>
  <polyline points="310,175 420,175" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="20" y="232" fill="#10233f" font-size="10">metastable: Q floats, then settles (0 or 1? duration undetermined)</text>
</svg>

⚠️ **Why this is dangerous.** The problem is not that Q hovers briefly – the
problem is that a metastable value goes to **several** downstream flip-flops at the
same time and they may interpret it **differently**: one reads 0, the other 1. The
logic thereby falls apart into a contradictory state from which it does not
recover. An FSM could jump into a state that the transition table does not provide
for at all.

The solution is the **two-flip-flop synchronizer**: you place two flip-flops in
series on the asynchronous signal before it reaches the actual logic. The first
flip-flop (`ff1`) may well become metastable – but it has a **full clock period**
to settle before the second flip-flop (`ff2`) takes over its value. Only `ff2`
feeds the logic, and its output is clean with extremely high probability.

📐 **Diagram – the two-flip-flop synchronizer:**

```mermaid
graph LR
   ASYNC["asynchronous<br/>signal<br/>(e.g. rx)"] --> FF1
   FF1["FF 1<br/>(may briefly<br/>be metastable)"] -->|one clock of settling time| FF2
   FF2["FF 2<br/>(clean)"] --> LOGIK["Logic / FSM<br/>sees only FF2"]
   CLK["clk (27 MHz)"] -.Edge.-> FF1
   CLK -.Edge.-> FF2
```

🔧 **In our project** exactly this is built into the UART receiver. In
[K11](K11-code-uart.md) the FSM never reads the receive line `rx` directly, but
via two registers `rx1` and `rx2`:

```verilog
reg rx1 = 1'b1, rx2 = 1'b1;   // synchronizer
always @(posedge clk) begin
    rx1 <= rx; rx2 <= rx1;    // two flip-flops against metastability
    ...
end
```

`rx` is asynchronous to the 27 MHz clock – if used directly, the first register
could "jitter" between 0 and 1. The FSM therefore works **exclusively** with the
stable `rx2`; the start bit is detected at `rx2==0`, not at `rx`. The same two
registers do double duty: they synchronize *and* filter, because a tiny glitch on
`rx` has disappeared after `rx2` at the latest.

💡 **Background – "solved" does not mean "impossible".** The synchronizer does not
make metastability impossible, only **improbable enough**. The residual probability
that `ff2` also still hovers is expressed with the figure **MTBF** (mean time
between failures). Each additional flip-flop gives another clock period of settling
time and multiplies the MTBF many times over – seconds easily become millennia. For
our levels and clock rates two flip-flops suffice with a huge safety margin; at very
high frequencies one uses three.

## G17.5 Clock domain crossings (CDC)

The synchronizer does not protect only against the *asynchronous outside world*.
Exactly the same problem arises inside the chip when a signal passes from **one
clock domain to another** – a **clock domain crossing (CDC)**. Two domains with
different (or merely independent) clocks are just as "asynchronous" to each other
as a button.

In our SoC almost everything runs on **one** 27 MHz clock (G4.7) – which is why we
deliberately avoided the CDC problem to a large extent. The one real special case
is the **SDRAM** ([Chapter 13](13-sdram.md)): it works with its own, phase-shifted
clock domain, and the crossing there must be handled cleanly.

⚠️ **The CDC trap: a multi-bit word.** A single bit is secured with the
two-flip-flop synchronizer. With a word **several bits wide** this is **not
enough**: the bits arrive over separate wires, and if several change at once, they
can drift apart by one clock at the domain boundary. You then briefly synchronize a
**mixed value** that never existed – `0111 → 1000` perhaps becomes `1111` or
`0000` for one clock.

| What crosses the domain? | correct technique |
|--------------------------|-------------------|
| single control bit / flag | two-flip-flop synchronizer |
| several bits that belong together | Gray code (only 1 bit changes per step) or handshake |
| entire data blocks | FIFO with separate read/write clocks |

The clean separation into domains is why we have so few CDC spots in this project:
**one clock for almost everything** is not only convenient (G4.7), but spares us the
hardest class of errors in digital design.

## G17.6 Button debouncing: when one press is many presses

In a schematic, a button looks like an ideal switch: open or closed. Mechanically
it is not. When the contacts slam together, they **bounce** – they jump open and
closed several times for a few milliseconds until they come to rest. To the eye
this is one single clean press; to an input running at 27 MHz it is **dozens** of
rapidly consecutive edges.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 130" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="22" fill="#10233f">One key press &#8211; mechanical bounce</text>
  <text x="20" y="58" fill="#10233f">Button</text>
  <polyline points="60,80 180,80 180,45 210,45 210,80 235,80 235,45 255,45 255,80 280,80 280,45 420,45" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="180" y1="100" x2="280" y2="100" stroke="#b23b3b" stroke-width="1.2"/>
  <text x="230" y="118" text-anchor="middle" fill="#b23b3b">bounces ~1..10 ms</text>
  <text x="350" y="38" text-anchor="middle" fill="#2e7d32">stably pressed from here</text>
</svg>

The Tang Nano has **two buttons** (reset and user button, see
[Chapter 1b](01b-board-detail.md)). In this project we deliberately use an
**internal power-on reset** for the reset and have thus sidestepped bouncing for
the most critical case. If you want to use a button as an input, however, you must
**debounce** it.

The principle is always the same: you accept a level change only when the signal
has been **stable long enough**. The typical counter solution:

1. First send the button input through a two-flip-flop synchronizer (G17.4) – it is
   asynchronous.
2. Let a counter run that **restarts** at every change of the synchronized level.
3. If the level remains unchanged for a fixed **time window** (e.g. 10 ms ≈ 270,000
   clocks at 27 MHz), it counts as **stable** and only then is taken over as the new
   button state.

📐 **Diagram – timing of a debounced button input:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 190" font-family="DejaVu Sans, Arial" font-size="11">
  <text x="20" y="20" fill="#10233f">Debouncing: output switches only after a stable time window</text>
  <text x="20" y="54" fill="#10233f">raw</text>
  <text x="20" y="67" fill="#10233f" font-size="10">(sync)</text>
  <polyline points="60,65 140,65 140,35 158,35 158,65 176,65 176,35 320,35 320,65 338,65 338,35 356,35 356,65 420,65" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="150" y="96" text-anchor="middle" fill="#b23b3b" font-size="10">bounces</text>
  <text x="248" y="30" text-anchor="middle" fill="#2e7d32" font-size="10">stably pressed</text>
  <text x="347" y="96" text-anchor="middle" fill="#b23b3b" font-size="10">bounces</text>
  <text x="20" y="139" fill="#10233f">debounced</text>
  <g stroke="#dbe3f0" stroke-width="1">
    <line x1="210" y1="110" x2="210" y2="162"/>
    <line x1="390" y1="110" x2="390" y2="162"/>
  </g>
  <polyline points="60,150 210,150 210,120 390,120 390,150 420,150" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="235" y="182" text-anchor="middle" fill="#10233f" font-size="10">counter resets at every edge &#183; when it overflows, the output switches</text>
</svg>

The debounced output makes **exactly one** clean edge per real key press – no
matter how wildly the contacts bounced. Only this signal is worthy of triggering an
FSM or an interrupt.

💡 **Hardware instead of software.** Debouncing can also be done purely
mechanically/analog (an RC element plus a Schmitt-trigger input smooths the
bounce). In an FPGA, however, the counter variant is more natural: it costs a
register and a comparator, is exactly adjustable and needs no additional
component. It is the same "first stable, then believe" principle as the
mid-bit sampling of the UART in [K11](K11-code-uart.md), only over a much longer
time window.

## G17.7 Glitches in combinational logic

Metastability and bounce come from **outside**. But there is also a home-made
source of brief wrong values: the **glitch** (also *hazard*) in purely
combinational logic. [G3](G3-boolesche-logik.md), section G3.9, showed it in
detail; here is the connection with the edges of this chapter.

A glitch arises because signals run through gate and wire paths of different
lengths. If two inputs change "simultaneously", the change arrives earlier via the
short path than via the long one – and for this tiny time span the logic computes a
**wrong intermediate value** before it settles on the correct result.

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 470 140" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="40" y1="45" x2="90" y2="45" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="40" y1="85" x2="90" y2="85" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="34" y="49" text-anchor="end" fill="#10233f">A</text>
  <text x="34" y="89" text-anchor="end" fill="#10233f">B</text>
  <rect x="90" y="35" width="90" height="60" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="135" y="69" text-anchor="middle" fill="#10233f">Logic</text>
  <line x1="180" y1="65" x2="230" y2="65" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M230,61 L241,65 L230,69 Z" fill="#3a5a8c"/>
  <text x="250" y="69" fill="#10233f">Y</text>
  <text x="355" y="42" text-anchor="middle" fill="#10233f" font-size="10">expected: constant 1</text>
  <polyline points="270,55 330,55 330,85 350,85 350,55 440,55" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="340" y="108" text-anchor="middle" fill="#b23b3b" font-size="10">short dip = GLITCH</text>
  <text x="340" y="122" text-anchor="middle" fill="#10233f" font-size="10">paths of different length</text>
</svg>

The good news is already in G3.9: in a **synchronous design, glitches are mostly
harmless**. The output of the combinational logic is only taken into a register at
the next clock edge – and by then (that is what the critical path is for, G4.6)
everything has settled. The register sees only the stable final value, never the
twitching in between.

⚠️ **When a glitch does bite.** It becomes dangerous only if a combinational signal
is **not** "caught" by a clock edge, but directly controls something clock-like or
asynchronous: if you use, say, a combinational expression as a clock or as the
asynchronous reset of a flip-flop, every glitch triggers a real, unwanted edge.
Hence the iron rule of synchronous design: **clocks and asynchronous resets come
from a clean source, never from combinational logic.** Mealy outputs (G4.10) that
can glitch are routed through a register before a critical consumer.

## G17.8 Pull-up, pull-down and open-drain

One last practical topic at the chip boundary: what actually is present at an input
when **nobody** drives it? The answer: an **undefined**, floating level. The line
acts like a small antenna, picks up noise and wanders through the forbidden zone
from G17.1 – the input reads 0 one time and 1 the next. This must be prevented.

For this there are **resistors** that gently pull an undefined line to a defined
idle level:

- **Pull-up:** a resistor to 3.3 V. If nobody drives actively, the line sits at
  **1**. A switch to ground pulls it to 0 when operated.
- **Pull-down:** a resistor to ground. Idle state **0**; a switch to 3.3 V pulls to
  1.

These resistors are so high-impedance that an *active* driver effortlessly
"outvotes" them – they act only when nobody else drives. The FPGA of the Tang Nano
has such resistors **built in and switchable**: in the pin table in
[Chapter 1b](01b-board-detail.md), `uart_rx_pin` (pin 70) and the PS/2 lines carry
the note **"(Pullup)"** – their idle level is high, exactly as UART (idle = 1) and
PS/2 expect.

📐 **Diagram – pull-up against a floating input:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 440 240" font-family="DejaVu Sans, Arial" font-size="11">
  <line x1="120" y1="20" x2="220" y2="20" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="15" text-anchor="middle" fill="#10233f">3.3 V</text>
  <line x1="170" y1="20" x2="170" y2="45" stroke="#3a5a8c" stroke-width="1.8"/>
  <polyline points="170,45 160,52 180,59 160,66 180,73 160,80 170,87" fill="none" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="195" y="70" fill="#10233f">Pull-up (high impedance)</text>
  <line x1="170" y1="87" x2="170" y2="130" stroke="#3a5a8c" stroke-width="1.8"/>
  <circle cx="170" cy="110" r="3" fill="#1a3a6b"/>
  <line x1="170" y1="110" x2="300" y2="110" stroke="#3a5a8c" stroke-width="1.8"/>
  <path d="M300,106 L311,110 L300,114 Z" fill="#3a5a8c"/>
  <text x="315" y="114" fill="#10233f">to the input</text>
  <text x="315" y="128" fill="#2e7d32" font-size="10">idle: held at 1</text>
  <text x="178" y="148" fill="#10233f" font-size="10">button / open-drain</text>
  <line x1="170" y1="130" x2="170" y2="160" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="170" y1="160" x2="192" y2="147" stroke="#3a5a8c" stroke-width="1.8"/>
  <line x1="170" y1="175" x2="170" y2="195" stroke="#3a5a8c" stroke-width="1.8"/>
  <text x="200" y="179" fill="#b23b3b" font-size="10">pulls to 0 when pressed</text>
  <line x1="150" y1="195" x2="190" y2="195" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="157" y1="201" x2="183" y2="201" stroke="#1a3a6b" stroke-width="1.5"/>
  <line x1="164" y1="207" x2="176" y2="207" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="170" y="225" text-anchor="middle" fill="#10233f">Ground</text>
</svg>

### Open-drain: many may share one line

A powerful wiring principle follows from this. A normal output drives **actively**
both 1 and 0 (push-pull). If two such outputs drive the same line oppositely – one
1, one 0 – there is a **short circuit**. Therefore only **one** may speak at a time
on a push-pull net.

With **open-drain** (or open-collector), an output can do only one thing: **actively
pull the line to 0** or **release** it (high impedance, tri-state). Nobody actively
drives a 1 – a common **pull-up** takes care of that. Now **any number** of
participants may share the same line: as long as all release, the pull-up holds it
at 1; if even one pulls to 0, it becomes 0. This is a wired AND (*wired-AND*) and
cannot create a short circuit.

🔧 **In our project** the **I2C bus** uses exactly this. I2C has only two lines –
SCL (clock) and SDA (data) – shared by master and several slaves; both are
open-drain (see [G14](G14-serielle-busse.md) and the code walkthrough
[K7](K7-code-periph.md)). Our `i2c_master.v` therefore never drives SDA actively to
1, but only pulls to 0 or releases:

```verilog
reg sda_oe = 1'b0;                  // 1 => actively pull SDA to 0
assign sda = sda_oe ? 1'b0 : 1'bz;  // otherwise high impedance (tri-state)
```

`1'bz` is the high-impedance state: the driver is "gone", and the external pull-up
takes over. This is exactly what open-drain requires. The same signal pattern
underlies the I2C **START** (G17.3): SDA falls from 1 to 0 while SCL is high – a
falling edge, produced by the master actively *pulling down* SDA instead of
releasing it.

💡 **Open-drain and edges.** An open-drain net has a peculiarity: the **falling**
edge (someone pulls to 0) is nice and steep, because a transistor pulls hard. The
**rising** edge (everyone releases) is slower, because only the high-impedance
pull-up pulls the line up – it first has to "charge" the line capacitance. This is
the reason I2C buses have an upper limit on their clock rate: with too large a bus
capacitance, the rising edge does not get above VIH in time.

## G17.9 Summary

- At the edge of the chip a bit is a **voltage**, not an ideal value. Four
  thresholds govern the conversion: **VOH/VOL** (what an output delivers),
  **VIH/VIL** (what an input recognizes as 1/0). Our Tang Nano works in
  **LVCMOS33** (3.3 V).
- Between VIL and VIH lies a **forbidden zone**. The **noise margin** (VOH−VIH and
  VIL−VOL) is the built-in interference buffer – the reason digital signals are
  robust and can run through many gates.
- **Edges** (rising/falling) are often themselves the event: the UART start bit and
  the I2C START are falling edges. **Edge-triggered vs. level-sensitive** was
  clarified in [G4](G4-flipflops-fsm.md); a "clean" edge matters because you sample
  at the stable moment.
- An **asynchronous** signal can violate setup/hold (G4.6) and drive a flip-flop
  into **metastability** – a floating, undecided output. The **two-flip-flop
  synchronizer** gives it one clock period of settling time; this is how our UART
  receiver does it with `rx1`/`rx2` ([K11](K11-code-uart.md)).
- **Clock domain crossings (CDC)** are the same problem inside the chip. Multi-bit
  words need Gray code, handshake or FIFO. Our "one clock for almost everything"
  (G4.7) largely avoids this; the special case is the SDRAM.
- Mechanical **buttons bounce**: one press produces many edges. **Debouncing**
  accepts a level only after a stable **time window** (counter solution). The Tang
  Nano has two buttons; for reset we use the internal power-on reset.
- **Glitches** in combinational logic ([G3](G3-boolesche-logik.md), G3.9) are
  mostly harmless in synchronous design – the clock edge catches only the stable
  final value. Dangerous only if a combinational signal directly controls a clock
  or asynchronous reset.
- **Pull-up/pull-down** give an otherwise floating line a defined idle level
  (switchable inside the FPGA, e.g. on the UART RX pin). **Open-drain** lets an
  output only pull to 0 or release; a common pull-up makes the 1. This is how
  master and slaves share two lines in **I2C** without a short circuit
  ([K7](K7-code-periph.md)).

> **Rule of thumb:** The logic inside is mathematically perfect. All the effort of
> this chapter goes into the narrow border strip where perfect logic meets the
> imperfect physical world – and turns it back into perfect bits through levels,
> synchronizers, debouncing and pull-ups.

With that the circle closes back to [G3](G3-boolesche-logik.md) and
[G4](G4-flipflops-fsm.md): there we built the ideal logic and its memory, here we
have learned to operate it in the real world without it breaking down.

---

*Continue with the next fundamentals chapter.*
