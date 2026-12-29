# KT6 – The DSP Blocks of the GW2AR and How the MAC Maps onto Them

Our NPU computes its dot product not in LUTs, but in the **DSP blocks** of the FPGA.
This appendix explains what these blocks are, which ones the Gowin GW2AR-18C has, and how the
synthesis maps our INT8 MAC onto them – including the measured utilization.

## KT6.1 – What is a DSP block?

An FPGA consists of LUT4 (arbitrary logic) and DFF (registers) – but a multiplier made of
LUTs is huge and slow (an 18×18 product costs hundreds of LUTs and many logic levels).
That is why there are **hard-wired** compute blocks: **DSP** (Digital Signal Processing). A
DSP block contains a fast multiplier, an adder/accumulator and
pipeline registers – all in silicon, not built from fabric. It computes a product in
*one* short stage, where LUTs would need many.

## KT6.2 – The DSP primitives of the GW2A-18C family

The GW2AR-18C offers (simplified) these DSP primitive cells:

| Primitive | Width | Purpose |
|---|---|---|
| `MULT9X9` | 9×9 bit signed | smallest multiplication – ideal for INT8 (`8×8` + sign) |
| `MULT18X18` | 18×18 bit | medium products |
| `MULT36X36` | 36×36 bit (assembled from several) | wide products, e.g. 32×32 |
| `ALU54D` | 54-bit adder/accumulator | sums, accumulation |
| `PADD` | pre-adder | `(a+b)·c` in one block |

In total the chip has around **48** such DSP resources (depending on how the
assembled blocks are counted) – enough for our little NPU and much more.

## KT6.3 – How yosys maps `a*b` onto DSP

If you write in Verilog `$signed(a)*$signed(b)` with a matching width, the synthesis
(`yosys synth_gowin`) recognizes it as a multiplication and **infers**
a DSP block automatically, instead of building LUTs. Our MAC ([T4](T4-npu-hardware.md), KT7) does exactly
that:

```verilog
for (i = 0; i < LANES; i = i + 1)
    psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
```

The `LANES=4` signed 8×8 products each fit into one `MULT9X9` (8 bit + sign = 9 bit).
The adder tree (`psum`) lands in fabric logic or in the DSP adder. The 32×32 multiplier
of the requantization (`$signed(a)*$signed(m0)` in `npu_requant.v`) needs a wide
block – it lands on `MULT36X36`.

## KT6.4 – The measured DSP utilization of the NPU

After synthesis + place & route of the monitor board (`soc_npu_board`, [T6](T6-modell-aufs-board.md)):

```
DSP-Nutzung: 2 × MULT36X36  +  4 × MULT9X9
             └─ Requant (32×32) ─┘  └─ 4 MAC-Spuren (8×8) ─┘
LUT4: ~48 %   ·   Fmax ~35,7 MHz   ·   0 Synthesefehler
```

The four `MULT9X9` are the four MAC lanes, the two `MULT36X36` carry the wide
requant multiplier (gemmlowp's `SaturatingRoundingDoublingHighMul` needs a
64-bit product, assembled from 36×36 blocks). **This is the real reason why
the NPU is so cheap:** the computing costs almost no LUTs, because it happens in DSP silicon.

## KT6.5 – More throughput: increase LANES

The parallelism is a parameter (`LANES`). With `LANES=8` the MAC would form eight INT8 products
per clock cycle (8 `MULT9X9`), so the dot product would need half as many clock cycles. The
DSP budget (≈48) carries that easily. Why `LANES=4` nonetheless? Because the bottleneck is **not**
the computing, but the CPU orchestration (~84 %, [T5](T5-npu-treiber-cosim.md)): more
lanes would halve the 12 % MAC time and change almost nothing in the overall picture. A fine
example of the fact that you have to enlarge the **right** resource, not the biggest.

## KT6.6 – Pipelining in the DSP

DSP blocks have optional registers at the input and output. If you switch them on, the
critical path gets shorter (higher Fmax), but the result arrives one clock cycle later. For our
NPU this is not needed so far (35.7 MHz is enough, and the MAC is not the
bottleneck anyway). With a wider MAC or a higher target clock, DSP pipelining would be the first lever –
the same lesson as with the CPU core in Volume 3 (more stages = higher clock, more latency).

> 🦣 **The lesson of this appendix.** DSP blocks are hard-wired multipliers – exactly
> what an INT8 network needs en masse. The synthesis maps `a*b` onto them automatically; our
> NPU occupies only `2×MULT36X36 + 4×MULT9X9` and thereby stays tiny in LUTs. And because the
> compute time is not the bottleneck, `LANES=4` remains the sensible choice – put resources where
> they take effect.
