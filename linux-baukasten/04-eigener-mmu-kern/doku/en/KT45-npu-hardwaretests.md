# KT45 – Testing the NPU on Real Hardware: Worked Examples

All chapters so far have proven the NPU in *simulation*. This appendix shows the
next level: a small **test battery that runs on the real Tang Nano 20K hardware** –
over the serial console, with numbers you can check by hand. Each example tests
exactly *one* aspect of the INT8 datapath. Whoever compares the calculations here with the
board output has the proof in hand that the silicon computes exactly what the
TFLite reference prescribes.

The firmware for it is the NPU monitor (`npu_mon.c`); the `test` command runs the whole
battery. It is flashed **volatile into SRAM** (`openFPGALoader -b tangnano20k soc_npu_board.fs`,
without `-f`), so that your permanent image stays untouched – a power-off/-on restores
it.

## KT45.1 – Two output paths, two registers

The NPU offers two ways to map an INT32 accumulator to INT8. Both are tested
here:

```mermaid
flowchart LR
  ACC["INT32 accumulator<br/>(dot product A·W)"]
  ACC --> S["Simple shift path<br/>sat8( ReLU?( acc >>> shift ) )"]
  ACC --> R["gemmlowp requant path<br/>clamp8( MBQM(acc+bias, M0, shift) + out_zp )"]
  S --> RES["register RESULT (0x10)"]
  R --> RQ["register RESULT_RQ (0x1C)"]
```

- The **shift path** (register `RESULT`) is the simple one: arithmetic right shift, optionally
  ReLU, then saturation to [-128, 127]. Good for checking basic arithmetic, sign and saturation.
- The **requant path** (register `RESULT_RQ`) is the bit-exact TFLite/gemmlowp way from
  [KT15](KT15-tflite-referenz-kernel.md) and [KT5](KT5-festkomma-arithmetik.md):
  `MultiplyByQuantizedMultiplier` with `M0`/`shift`, then zero-point and saturation.

## KT45.2 – Shift path: seven examples

Each row is a dot product of two INT8 vectors A·W, followed by the shift-path output.
"Shift" is the arithmetic right shift from the `CFG` register, "ReLU" is its bit 8.

| # | A | W | Shift | ReLU | ACC = ΣA·W | RESULT |
|---|---|---|-------|------|-----------:|-------:|
| T1 | [1,2,3,4] | [1,1,1,1] | 0 | – | 10 | **10** |
| T2 | [-5,10,-3,2] | [2,1,1,1] | 0 | – | -10+10-3+2 = -1 | **-1** |
| T3 | [1..8] | [1,…,1] | 0 | – | 36 | **36** |
| T4 | [10,10,10,10] | [1,1,1,1] | 2 | – | 40 → 40≫2 | **10** |
| T5 | [-5,0,0,0] | [1,1,1,1] | 0 | yes | -5 → ReLU | **0** |
| T6 | [100,100,100,100] | [1,1,1,1] | 0 | – | 400 → sat | **127** |
| T7 | [-100,…] | [1,1,1,1] | 0 | – | -400 → sat | **-128** |

What the individual cases aim at:

- **T1** – the basic calculation (the same as `npu!`): 1+2+3+4 = 10.
- **T2** – **sign**: negative activations *and* a weight ≠ 1. −10+10−3+2 = −1.
- **T3** – **more than one chunk**: 8 elements = 2 chunks of 4 lanes, 1+2+…+8 = 36.
- **T4** – **shift**: 40 shifted arithmetically right by 2 = 10 (the simple scaling path).
- **T5** – **ReLU**: −5 becomes 0; without ReLU it would stay −5 (the firmware checks both).
- **T6/T7** – **saturation**: 400 and −400 respectively do not fit into INT8 and are clamped to +127/−128.

## KT45.3 – Requant path: six examples (bit-exact TFLite)

Here the same accumulator is sent through the **gemmlowp requantization**. `M0` is the
normalized "quantized multiplier", `shift` its exponent (>0 left, ≤0 right), `bias` is added before
scaling, `out_zp` afterwards. `M0 = 0x4000_0000` = 2³⁰ means "×0.5";
`M0 = 0x7FFF_FFFF` ≈ 2³¹ means "×1.0".

| # | ACC | bias | M0 | shift | out_zp | RESULT_RQ |
|---|----:|-----:|----|------:|-------:|----------:|
| RQ1 | 10 | 0 | 0x40000000 (×0,5) | 0 | 0 | **5** |
| RQ2 | 10 | 0 | 0x40000000 | 0 | 7 | **12** |
| RQ3 | 100 | 28 | 0x40000000 | -1 | -5 | **27** |
| RQ4 | 1000 | 0 | 0x7FFFFFFF (×1,0) | -3 | 0 | **125** |
| RQ5 | -40 | 0 | 0x40000000 | 0 | 0 | **-20** |
| RQ6 | groß | 0 | 0x7FFFFFFF | -2 | 0 | **127** (sat) |

**RQ1 step by step** (×0.5 on 10):

1. `x = acc + bias = 10 + 0 = 10`.
2. `MultiplyByQuantizedMultiplier(10, 2³⁰, 0)`: no left shift. `SRDHM(10, 2³⁰)` =
   `round( 10·2³⁰ / 2³¹ )` = `round(10/2)` = **5**. Right shift 0 changes nothing.
3. `+ out_zp (0)` → 5, fits in INT8 → **5**. ✔

**RQ3 step by step** (the "full" row with bias, right shift and zero-point):

1. `x = 100 + 28 = 128`.
2. `SRDHM(128, 2³⁰)` = `round(128/2)` = 64.
3. `RoundingDivideByPOT(64, 1)` (shift = −1 → one right shift) = `round(64/2)` = 32.
4. `+ out_zp (-5)` = 27 → **27**. ✔

RQ4 checks the **rounding** right shift (1000 ≈ ×1.0, ≫3 = 125), RQ5 the scaling
of **negative** values (−40 → −20), RQ6 the **saturation** after requantization.

> **Exercise.** Work out RQ2 yourself (same way as RQ1, but `out_zp = 7`) and RQ4
> (`SRDHM(1000, 0x7FFFFFFF) ≈ 1000`, then `RoundingDivideByPOT(1000, 3)`). The solutions are in
> the table. The exact integer rules (`SRDHM`, `RoundingDivideByPOT`) are derived in
> [KT5](KT5-festkomma-arithmetik.md).

## KT45.4 – What a real run looks like

After flashing the monitor reports in over `/dev/ttyUSB1` @ 115200. `test` delivers, line by
line, `got`/`exp` and at the end the error count:

```
> test
[TEST] NPU-HW-Batterie (echtes Silizium)
[T] T1 dot=10 got=10 exp=10  OK
[T] T1 RESULT got=10 exp=10  OK
[T] T2 neg acc=-1 got=-1 exp=-1  OK
...
[T] RQ6 gross -> sat got=127 exp=127  OK
[TEST] 0 Fehler -> ALLE BESTANDEN
```

Each line is one of the calculations above – on the FPGA, not in the simulator. Because the
expected values were computed by hand (or with the numpy reference from [KT12](KT12-referenzgenerator.md)),
an `ALLE BESTANDEN` is the direct proof: the INT8 MMIO path of the NPU computes on
real silicon exactly according to the TFLite rule.

> 🦣 **The lesson of this appendix.** A good test consists of numbers you know *beforehand*.
> The battery above covers every part of the datapath separately – sign, multi-chunk,
> shift, ReLU, saturation and the full gemmlowp requant – with expectations you can check
> by hand. Only when the silicon delivers the same thing digit for digit as the calculator
> is the hardware really verified. That is the difference between "it runs" and "it is
> proven".
