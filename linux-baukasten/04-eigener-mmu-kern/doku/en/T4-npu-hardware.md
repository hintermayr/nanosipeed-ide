# T4 – The NPU Hardware: MAC, Requantization, MMIO

[T2](T2-tflite-int8-quantisierung.md) covers the mathematics: a dot product in INT32,
then fixed-point requantization down to INT8. Now we cast exactly this mathematics into Verilog
and attach it as an MMIO device to the processor from [T3](T3-prozessor-architektur.md). The
NPU is deliberately **small and transparent** – four modules, around 350 lines together – and
nevertheless bit-exact to TensorFlow Lite.

## T4.1 – The Blueprint: Four Modules

```mermaid
flowchart TB
  CPU["RISC-V core<br/>(Linux)"] -->|MMIO bus<br/>sel/we/addr/wdata/rdata| SOC
  subgraph NPU["NPU @ 0x0200_E000"]
    SOC["npu_soc.v<br/>bus adapter"] --> MMIO["npu_mmio.v<br/>registers + scratchpads A/W/R + sequencing FSM"]
    MMIO --> MAC["npu_mac.v<br/>INT8-MAC, LANES=4 -> INT32"]
    MMIO --> RQ["npu_requant.v<br/>gemmlowp requant -> INT8"]
  end
  MMIO -->|irq| CPU
```

| Module | Task | Corresponds in [T2](T2-tflite-int8-quantisierung.md) to |
|---|---|---|
| `npu_mac.v` | Dot product of two INT8 vectors → INT32 | `acc = Σ q_w·q_in` |
| `npu_requant.v` | INT32 → INT8, TFLite-conformant | `mbqm(acc,M0q,shift) + Z_out` + clamp |
| `npu_mmio.v` | Registers, scratchpads, sequencing | the "wiring" of a layer |
| `npu_soc.v` | Bus adapter to the SoC house style | hooks everything in at `0x0200_E` |

## T4.2 – `npu_mac.v`: the Heart (Multiply-Accumulate)

The MAC arithmetic unit forms `LANES = 4` signed INT8 products per clock cycle, sums
them in an adder tree and accumulates into an INT32 register. A long vector is split into
chunks of 4 (several `vld` clock cycles); the first carries `clr` (zero the accumulator), the
last carries `last` (quantize the result and output it).

```verilog
// vier INT8·INT8-Produkte dieses Takts, aufaddiert:
always @* begin
    psum = 0;
    for (i = 0; i < LANES; i = i + 1)
        psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
end
wire signed [31:0] acc_base = clr ? 0 : acc;    // clr startet ein neues Punktprodukt
wire signed [31:0] acc_next = acc_base + psum;  // der laufende INT32-Akkumulator
```

**How to read this:** `a_data`/`w_data` are each a 32-bit word = **4 packed INT8**
(`LANES*8`). The `for` loop is entirely **combinational** – in the FPGA it becomes
four multipliers and an adder tree, not a time loop. One chunk of 4 passes through
per clock cycle; after `NCHUNK` clock cycles the whole dot product is in `acc`.

The MAC additionally has a **simple** output path (plain arithmetic shift + ReLU +
saturation), which gets by without the full gemmlowp apparatus:

```verilog
wire signed [31:0] shifted = acc_next >>> shift;                 // arithmetisch rechts
wire signed [31:0] activ   = (relu && shifted[31]) ? 0 : shifted;// ReLU
q_out <= sat8(activ);                                            // clamp auf INT8
```

This is handy for quick tests (`RESULT` register), but for true TFLite fidelity one takes
the requant path from T4.3 (`RESULT_RQ` register).

### DSP Mapping: Why This Costs Almost Nothing

A signed 8×8 product fits easily into a Gowin DSP multiplier. The synthesis maps the
four lanes at `LANES=4` onto the DSP blocks of the GW2AR – measured, the whole NPU
lands on **2×`MULT36X36` + 4×`MULT9X9`** (the four MAC lanes plus the 32×32 multiplier
of the requantization). Multiplying in **LUTs** would be many times more expensive; the DSP blocks are
there for exactly this (see [T3](T3-prozessor-architektur.md), T3.5).

## T4.3 – `npu_requant.v`: the gemmlowp Chain in Logic

This module is [T2](T2-tflite-int8-quantisierung.md) in hardware – purely combinational,
bit for bit like the TFLite reference. In order:

```verilog
wire signed [31:0] x = acc + bias;                 // ① x = acc + bias

wire pos = (shift > 0);                            // ② Shift-Richtung
wire [5:0] lsh = pos ? shift[5:0] : 0;
wire [5:0] rsh = pos ? 0 : (-shift);
wire signed [31:0] a = x <<< lsh;                  //    Links-Shift (M ≥ 1)

// ③ SaturatingRoundingDoublingHighMul(a, m0):
wire ov              = (a == m0) && (a == 32'sh80000000);
wire signed [63:0] ab    = $signed(a) * $signed(m0);
wire signed [63:0] nudge = (ab >= 0) ? 64'sd1073741824 : -64'sd1073741823;  // ±2^30
wire signed [63:0] divd  = (ab + nudge) / 64'sd2147483648;                   // /2^31
wire signed [31:0] srdhm = ov ? 32'sh7FFFFFFF : divd[31:0];

// ④ RoundingDivideByPOT(srdhm, rsh):
wire signed [31:0] mask   = (1 <<< rsh) - 1;
wire signed [31:0] thr    = (mask >>> 1) + (srdhm[31] ? 1 : 0);
wire signed [31:0] scaled = (srdhm >>> rsh) + ((srdhm & mask) > thr ? 1 : 0);

// ⑤ + Output-Zero-Point, Sättigung auf INT8:
wire signed [31:0] o = scaled + out_zp;
assign q = (o > 127) ? 127 : (o < -128) ? -128 : o[7:0];
```

Each numbered stage has its counterpart in `quantize.py` from [T2](T2-tflite-int8-quantisierung.md):
`x=acc+bias`, `srdhm`, `rdbpot`, `+Z_out`, clamp. Two subtleties on which re-implementations
fail and which are correct here:

- The **64-bit intermediate product** `ab` (otherwise overflow when doubling).
- The **rounding threshold** `thr` with the `+1` for negative values (symmetric
  tie rounding) – exactly gemmlowp's `RoundingDivideByPOT`.

With the numbers from [T2](T2-tflite-int8-quantisierung.md) (`acc=12345`, `m0=1374389535`,
`shift=−6`), this module delivers the same INT8 value in simulation as the TFLite interpreter
– that is the core of the bit-exact test in [T5](T5-npu-treiber-cosim.md).

## T4.4 – `npu_mmio.v`: Registers, Scratchpads, Sequencing

Here the arithmetic units become a **device** the processor can operate. Three
on-chip memories (scratchpads) and a register file:

- **A scratchpad** (`0x40…`): the activations (input patches), each word = 4 INT8.
- **W scratchpad** (`0x80…`): the weights of one filter.
- **R scratchpad** (`0xC0…`): the results (requantized INT8, sign-extended).

### The Register Map (Word Addresses)

| Addr | Name | R/W | Meaning |
|---|---|---|---|
| `0x00` | CTRL | W | `bit0 = start` |
| `0x01` | STATUS | R | `bit0 = busy`, `bit1 = done` |
| `0x02` | NCHUNK | RW | chunks of 4 per cell → vector length `NCHUNK·4` |
| `0x03` | CFG | RW | `[4:0]`=shift (simple path), `[8]`=ReLU |
| `0x04` | RESULT | R | INT8 of the simple shift path |
| `0x05` | ACC | R | full INT32 accumulator (before requant) |
| `0x06` | IRQACK | W | clears `done`/`irq` |
| `0x07` | RESULT_RQ | R | **INT8 from TFLite requant** (the "real" output) |
| `0x08` | M0 | RW | quantized multiplier `M0q ∈ [2^30,2^31)` |
| `0x09` | BIAS | RW | INT32 bias (added to ACC before requant) |
| `0x0A` | OUT_ZP | RW | output zero-point |
| `0x0B` | RQSHIFT | RW | signed exponent (`>0` left, `≤0` right) |
| `0x0C` | NBATCH | RW | cells per `start` (batch mode, default 1) |

One recognizes the INT8 layer from [T2](T2-tflite-int8-quantisierung.md) one to one:
`M0`, `BIAS`, `OUT_ZP`, `RQSHIFT` are exactly the four requant parameters.

### The Sequencing FSM

One `start` computes `NBATCH` cells. Each cell runs over `NCHUNK` MAC clock cycles:

```mermaid
stateDiagram-v2
  [*] --> S_IDLE
  S_IDLE --> S_RUN: start && NCHUNK≠0<br/>(idx=0, cellno=0)
  S_RUN --> S_RUN: idx < NCHUNK-1<br/>(idx++)
  S_RUN --> S_WAIT: idx == NCHUNK-1<br/>(last chunk)
  S_WAIT --> S_RUN: mac_qvld && cellno<NBATCH-1<br/>(R[cellno]=requant; next patch)
  S_WAIT --> S_IDLE: mac_qvld && last cell<br/>(done=1, irq=1)
```

In `S_WAIT` the finished `mac_acc` is sent through `npu_requant` and placed into the
R scratchpad as INT8 (`rmem[cellno]`). If it is the last cell, the FSM sets `done`/`irq`;
otherwise it advances the A patch by `NCHUNK` and starts the next cell – **with
the same weights**.

### Batch Mode: One `start` for a Whole Row

In convolution all output cells of one row share the *same* filter. Instead of one
`start`+poll per cell (more expensive MMIO overhead, see the profiling further below), the
driver loads `NBATCH` patches one after another into the A scratchpad, the weights once into the
W scratchpad, and after a *single* `start` fetches all `NBATCH` results from R. Clever here:
There is **only one** requant multiplier – in `S_WAIT` it requantizes the running
`mac_acc`, otherwise (for the `RESULT_RQ` read port) the latched `res_acc`. No second DSP.

## T4.5 – `npu_soc.v`: Connection to the SoC

The bus adapter translates the SoC house style (`wen/ren/addr/wdata/rdata`) to the generic
`npu_mmio` interface. The byte address becomes a word address (`addr[9:2]`), so that registers
(`0x00…`) and scratchpads (`0x40/0x80/0xC0…`) are addressable as words. In the SoC top, exactly
one decoder and one entry in the read multiplexer are added:

```verilog
wire is_npu = (mem_addr[31:12] == 20'h0200E);
npu_soc u_npu (.clk(clk), .resetn(resetn),
               .wen(is_npu & sc_access &  is_write),
               .ren(is_npu & sc_access & !is_write),
               .addr(mem_addr), .wdata(mem_wdata),
               .rdata(npu_rdata), .irq(npu_irq));
// ...
else if (is_npu) sc_rdata <= npu_rdata;
```

No more is needed – the NPU behaves like any other peripheral module (UART, WS2812
…). That is exactly how it is hooked into the monitor board `soc_npu_board.v` from [T6](T6-modell-aufs-board.md).

## T4.6 – What This Costs (Honest Numbers)

The NPU monitor board (`soc_npu_board`) synthesizes cleanly (0 errors) and fits:

| Metric | Value |
|---|---|
| LUT4 utilization | ~48 % |
| DSP | 2×`MULT36X36` + 4×`MULT9X9` |
| Fmax (PnR) | ~35.7 MHz |
| Bitstream | ~7.3 MB |

Two honest limitations (more on this in [T6](T6-modell-aufs-board.md)):

1. **Orchestration-bound.** The profiling of small layers shows: only ~12 % of the time
   is spent in the NPU-MMIO, ~84 % in CPU-side `im2col` and orchestration. For small layers
   **no** DMA pays off; the real lever would be HW address generation for the `im2col`.
2. **NPU + pipeline forwarding do not fit together on the same FPGA.** The two together blow
   the capacity (LUT4 93 %, routing). That is why the NPU board runs with the lean
   multi-cycle core; the forwarding pipeline core is a separate experiment.

## T4.7 – An MMIO Transaction, Clock by Clock

What happens when the core writes `*npu_reg(base, NPU_CTRL)=1`? The SoC bus sets
`sel & we`, `addr=0x00`, `wdata=1` for one clock cycle. The FSM sees `start` and takes off:

```
Takt:     | t0     | t1    | t2    | t3    | ... | tN   | tN+1
Bus:      | CTRL=1 |       |       |       |     |      | STATUS lesen
FSM:      | S_IDLE | S_RUN | S_RUN | S_RUN | ... |S_WAIT| S_IDLE(done)
MAC idx:  |   -    |   0   |   1   |   2   | ... | last |
busy:     |   0    |   1   |   1   |   1   | ... |  1   |  0
done:     |   0    |   0   |   0   |   0   | ... |  0   |  1
```

In the meantime the core polls `STATUS` (`while(!(… & 0x2))`). For a dot product of
length `NCHUNK·4` the computation takes `NCHUNK + 1` clock cycles – tiny compared to the time the core
needs to fill the scratchpads (that is why polling is negligible,
[T5](T5-npu-treiber-cosim.md)).

## T4.8 – Batch Mode in Numbers

Suppose a conv lane: one filter (`NCHUNK=2`, i.e. length 8) over `NBATCH=3` patches.
The driver places the three patches one after another into the A scratchpad:

```
A-Scratchpad:  [Patch0_w0][Patch0_w1] [Patch1_w0][Patch1_w1] [Patch2_w0][Patch2_w1]
                 abase=0                 abase=2                 abase=4
W-Scratchpad:  [W_w0][W_w1]   (einmal, für alle drei)
```

The FSM computes cell 0 (`idx 0→1`, `S_WAIT` → `rmem[0]`), advances `abase+=2`, computes cell 1
(`rmem[1]`), then cell 2 (`rmem[2]`), and only then reports `done`. **One** `start`, **one**
poll, three results in `R`. That saves two `start`/poll rounds – measured, however, it brings
almost nothing, because the bottleneck is the CPU-side `im2col`, not the MMIO rounds
([T5](T5-npu-treiber-cosim.md)). An instructive "built right, at the wrong bottleneck".

## T4.9 – Simple Path vs. Requant Path

The NPU offers two outputs for the same accumulator:

| Register | Path | When |
|---|---|---|
| `RESULT (0x10)` | `sat8(relu? max(0, acc>>shift) : acc>>shift)` | quick tests, simple nets |
| `RESULT_RQ (0x1C)` | full gemmlowp requant (`npu_requant.v`) | **true TFLite fidelity** |

The simple path lives in the MAC itself (just an arithmetic shift), the requant path is the
separate module `npu_requant.v`. For a bit-exact `.tflite` result **always** take `RESULT_RQ`
– the simple shift rounds differently from gemmlowp and would only be "approximately" right.

## T4.10 – How the Hardware Is Verified

Each module has its own testbench that runs in seconds in `iverilog`:

| Bench | checks |
|---|---|
| `tb_npu_mac.v` | dot products of various lengths, signs, `clr`/`last` timing |
| `tb_npu_requant.v` | the gemmlowp chain against numpy reference vectors (87/87) |
| `tb_npu_mmio.v` | register write/read, FSM sequencing, `done`/`irq` |
| `tb_npu_soc.v` | bus adapter, byte→word addressing |
| `tb_npu_batch.v` | batch mode (`NBATCH>1`), R scratchpad |

Only when all are green does it move into the end-to-end co-simulation
([T5](T5-npu-treiber-cosim.md)). This layering – unit benches, then system co-sim, then
fuzzing – is the same discipline a real chip project uses, only in miniature.

> 🦣 **The lesson of this chapter.** An "NPU" is no sorcery: a MAC adder tree on
> DSP blocks, a combinational gemmlowp chain, a register file with three scratchpads and
> a small FSM. Every line has its counterpart in the mathematics from
> [T2](T2-tflite-int8-quantisierung.md). Expensive is not the computing but the feeding –
> a lesson the driver chapter deepens.
