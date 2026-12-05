# V9 – Clock Generation with the rPLL (and the SDRAM Phase)

[Chapter 13](13-sdram.md) mentioned briefly at the end (13.9) that a **PLL** makes two
clocks out of the crystal's 27 MHz: the system clock and a phase-shifted
SDRAM clock. Here we look at this **in the real code** – line by line through the
`rPLL` instance in the board top `soc_sdram_board.v`. We clarify *why* an FPGA design
needs a PLL at all, *how* the Gowin rPLL parameters set the clock, and we
dissect two real traps that actually snapped shut during the build: the
**VCO window trap** (gowin_pack abort) and the **180° phase** for the safe
sampling of the SDRAM read data.

## V9.1 Why a PLL at All?

The Tang Nano 20K has exactly **one** external clock: a 27 MHz crystal that arrives at the pin
`clk27`. Everything else the FPGA must generate internally from it. For our SoC
we need two things that a bare crystal does not provide:

1. **A clean system clock for the logic.** The crystal itself is stable,
   but a PLL "regenerates" it: it produces a new, edge-clean clock oscillation
   with low jitter – and, if desired, with a **multiplied or divided
   frequency**. If we later needed 54 MHz or 108 MHz, it would come from the same PLL,
   without a second crystal.

2. **A phase-shifted clock for the SDRAM.** The GW2AR's embedded SDRAM
   must be run with a clock whose edge lies *offset in time* from the
   system clock – otherwise the controller samples the read data at the wrong moment
   (see V9.5). This phase shift can be supplied **only** by a PLL; with a
   flip-flop divider it could not be cleanly defined.

The Gowin FPGAs have hard-wired **rPLL** blocks (hard macros) for this – real
analog circuits on the die, which you instantiate in Verilog as a primitive. That is exactly
what the board top does.

## V9.2 The PLL Basic Principle in One Paragraph

A **PLL** (phase-locked loop) is a control loop that
tracks an internal oscillator so that its output stands in a fixed phase and
frequency relationship to the input. Three building blocks:

- **Phase/frequency detector:** compares the edges of the reference clock (after an
  input divider) with the edges of the fed-back clock and produces an
  error signal.
- **VCO** (voltage-controlled oscillator): an oscillator whose
  frequency the error signal regulates. It oscillates **very high** (hundreds of MHz).
- **Dividers:** in the feedback path (FBDIV) and at the output (ODIV). Through clever
  division the detector "sees" a multiplied frequency and locks onto it.

📐 **Diagram – block diagram of the rPLL:**

```
                       ┌────────────┐
   clk27  ──► /IDIV ──►│   Phasen-  │
   (27 MHz)   (÷1)     │  Detektor  │──► Ladungspumpe/Filter ──┐
                   ┌──►│            │                          │
                   │   └────────────┘                         ▼
                   │                                    ┌───────────┐
                   │                                    │    VCO    │  864 MHz
                   │                                    │ (500–1250 │
                   │                                    │   MHz!)   │
                   │                                    └─────┬─────┘
                   │                                          │
                   │   ┌──────────┐                           │
                   └───┤ /FBDIV   │◄──────────────────────────┤
                       │  (÷1)    │   Rückkopplung             │
                       └──────────┘                           │
                                               ┌──────────────┴───────────┐
                                               ▼                          ▼
                                         /ODIV (÷32)                 Phasenschieber
                                               │                     (PSDA_SEL)
                                               ▼                          ▼
                                      CLKOUT = 27 MHz           CLKOUTP = 27 MHz, 180°
                                      (sysclk, Logik)           (sdramclk → O_sdram_clk)
                                               │
                                               ▼
                                            LOCK ──► Power-On-Reset
```

Crucial: the **VCO runs internally much faster** than the outputs (here 864 MHz),
and the **output divider ODIV** brings it down to the target frequency. The first real trap
hangs on exactly this internal VCO.

## V9.3 The rPLL Instance in the Real Code

This is how the PLL stands in the board top `soc_sdram_board.v` (Milestone M9b.3):

```verilog
    // ---- rPLL: 27 MHz -> 27 MHz (CLKOUT, Logik) + 180°-Phase (CLKOUTP, SDRAM) ----
    // Bewusst 27 MHz: der mehrzyklige Kern erreicht ~38,6 MHz fmax, 27 MHz ist
    // sicher erfüllt. Der phasenverschobene CLKOUTP taktet den SDRAM-Die, damit
    // die Lesedaten in der Mitte des gültigen Fensters abgetastet werden.
    wire sysclk, sdramclk, pll_lock;
    rPLL #(
        .FCLKIN("27"),
        .IDIV_SEL(0),       // /1
        .FBDIV_SEL(0),      // x1  -> CLKOUT = 27 MHz
        .ODIV_SEL(32),      // VCO = 27*32 = 864 MHz (gültig: 500-1250 MHz)
        .PSDA_SEL("1000"),  // CLKOUTP um 180° verschoben (SDRAM-Abtasttakt)
        .DYN_SDIV_SEL(2),
        .DEVICE("GW1N-9C")
    ) pll (
        .CLKIN(clk27), .CLKFB(1'b0),
        .RESET(1'b0), .RESET_P(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .DUTYDA(4'd0), .PSDA(4'd0), .FDLY(4'd0),
        .CLKOUT(sysclk), .CLKOUTP(sdramclk),
        .CLKOUTD(), .CLKOUTD3(), .LOCK(pll_lock));

    assign O_sdram_clk = sdramclk;
```

Let us read the ports and parameters one by one:

- **`FCLKIN("27")`** – the input frequency in MHz, as a *string*. This is only
  information for the tools (timing calculation), not a divider. The physical source is
  `CLKIN(clk27)`, the crystal pin.
- **`IDIV_SEL(0)`** – the **input divider** divides by `IDIV_SEL + 1`, here `/1`.
  The reference clock at the detector stays 27 MHz.
- **`FBDIV_SEL(0)`** – the **feedback divider** divides by `FBDIV_SEL + 1`, here
  `/1`, so multiplication **×1**. Thus `CLKOUT = FCLKIN × (FBDIV+1) / (IDIV+1)
  = 27 × 1 / 1 = 27 MHz`.
- **`ODIV_SEL(32)`** – the **output divider** and at the same time the VCO factor. It determines
  **not** the output frequency (that is already fixed via FBDIV/IDIV), but **how
  high the VCO oscillates internally**: `VCO = CLKOUT × ODIV = 27 × 32 = 864 MHz`. Here lives
  the VCO trap (V9.4).
- **`PSDA_SEL("1000")`** – the static **phase shift** for the output
  `CLKOUTP`. The code `"1000"` corresponds to **180°** (see V9.5).
- **`CLKOUT(sysclk)`** – the logic system clock. It drives the entire CPU, the
  SDRAM controller, UART, CLINT, PLIC – in short: everything in `soc_linux_top32`.
- **`CLKOUTP(sdramclk)`** – the phase-shifted clock. It goes via
  `assign O_sdram_clk = sdramclk;` directly to the **clock pin of the SDRAM die**.
- **`LOCK(pll_lock)`** – the **lock signal**. Only when it is high is the clock
  stable; before that nothing may compute. That is why the power-on reset hangs on it (V9.6).

> **Note on `DEVICE("GW1N-9C")`.** The Tang Nano 20K carries a GW2AR-18C. The
> rPLL hard macro is parameterized compatibly across the Gowin families; the
> `DEVICE` attribute selects the matching timing model in the primitive and is deliberately
> set here to the value expected by the toolchain. The configuration was validated on the die
> anyway (V9.7) – the generated clock is correct.

> **Note on the outdated comment.** The file header (line 5) still speaks of
> "27 MHz → 60 MHz system clock". That is an *earlier intention*; the delivered
> parameters (`FBDIV_SEL(0)`, i.e. ×1) yield **27 MHz**, as the comment standing immediately at the
> instance correctly says. What is authoritative is the code, not the old
> header text – why 27 instead of 60 is clarified by V9.4.

## V9.4 The VCO Trap: ODIV_SEL 16 → 32

The most instructive number in the whole block is `ODIV_SEL(32)`. Why not 16?

Every PLL has a **valid VCO range**. The VCO is an analog oscillator; outside
its window it oscillates unreliably or not at all. For the Gowin rPLL
this window lies at **500 – 1250 MHz**. The toolchain (specifically `gowin_pack` in the
Himbächel flow) checks this and **aborts** if the required combination lands the VCO
outside this window.

The obvious first choice for a 27 MHz output was `ODIV_SEL(16)`:

```
   ODIV_SEL = 16  →  VCO = 27 MHz × 16 = 432 MHz   ❌  (< 500 MHz → ungültig)
                                                        gowin_pack bricht ab
```

432 MHz lies **just below** the 500 MHz lower limit. The bitstream packer refuses
service – a hard error, not a warning. The solution is to **double** the VCO factor
without changing the output frequency:

```
   ODIV_SEL = 32  →  VCO = 27 MHz × 32 = 864 MHz   ✅  (500–1250 MHz → gültig)
                     CLKOUT bleibt 27 MHz (FBDIV/IDIV unverändert)
```

The trick: `ODIV_SEL` determines only **how high the VCO oscillates** and is divided back out
at the output. If you double it, only the internal
VCO frequency doubles (432 → 864 MHz), the frequency appearing at the pin stays **unchanged
27 MHz**. 864 MHz lies comfortably in the middle of the window.

⚠️ **Trap (real, gowin_pack abort).** This is a classic "number lies just
outside" trap: the logic is correct, the output clock would be right – but the
*internal* VCO falls below the window limit, and the build fails only late at
packing, not already at synthesis. Rule of thumb: **First calculate the VCO
(`output × ODIV`), then check whether it fits into the 500–1250 MHz window** – and if need be
choose ODIV so that it does, because the output divider costs nothing except a
higher internal VCO frequency.

## V9.5 The 180° Phase: Why the SDRAM Clock Must Be Offset

Now to the second output, `CLKOUTP`, and its parameter `PSDA_SEL("1000")` = 180°.

The problem is a **timing race on the way back**. The controller (in the SoC) runs
on `sysclk` (`CLKOUT`). The SDRAM die runs on `O_sdram_clk` (`CLKOUTP`). On a read:

1. The controller applies the column address / the READ command with the `sysclk` edge.
2. The SDRAM drives the read data onto the `IO_sdram_dq` lines `CL` clocks later.
3. The controller must **sample** this data with a `sysclk` edge.

If SDRAM and controller worked with the **same clock edge**, the sampling would
coincide exactly with the moment when the SDRAM is just **switching** its data – the
lines are then unstable (setup/hold violation), you read garbage. The way out:
you clock the SDRAM with a clock **offset by 180°**. Then its
data-switching edge lies exactly **between** two sampling edges of the controller – the data
is picked up in the **middle of its valid window**, where it is most stable.

📐 **Diagram – clock/phase diagram at the SDRAM pickup (180° offset):**

```
            │◄── ein sysclk-Takt (≈37 ns bei 27 MHz) ──►│

   sysclk     ┌──────────┐          ┌──────────┐          ┌────────
   (CLKOUT)  ─┘          └──────────┘          └──────────┘
              ▲                      ▲                      ▲
              │ Controller tastet    │ ...und hier          │
              │ hier ab (Flanke)     │                      │

   O_sdram_clk           ┌──────────┐          ┌──────────┐
   (CLKOUTP, 180°)  ─────┘          └──────────┘          └───────
                         ▲                      ▲
                         │ SDRAM schaltet Daten │ um (Flanke)

   IO_sdram_dq   ════╳═════⟨  gültige Daten  ⟩═══╳═════⟨  Daten  ⟩
                     │     └──────┬───────┘
                     │            │
                 Umschalten   stabiles Fenster — und GENAU in dessen
                              Mitte liegt die sysclk-Abtastflanke ↑↑
```

You can see: the rising `sysclk` edge (sampling) falls into the **middle** of the stable
data window, because `O_sdram_clk` is offset by half a clock (180°). That is the
whole purpose of `CLKOUTP` and `PSDA_SEL("1000")`.

**`CLKOUT` vs. `CLKOUTP` – the division of roles:**

| Output | Phase | drives | signal name | Purpose |
|---------|-------|--------|------------|-------|
| `CLKOUT` | 0° | entire SoC logic | `sysclk` | CPU, controller, peripherals compute here |
| `CLKOUTP` | 180° | SDRAM die clock | `sdramclk` → `O_sdram_clk` | stable sampling of the read data |

Both clocks have the **same frequency** (27 MHz) and are phase-rigidly coupled – they
come from the same PLL, so they never drift apart. Only their **phase** differs
by half a clock. It is precisely this rigid coupling that makes the PLL solution clean:
two independent oscillators would run against each other.

## V9.6 First LOCK, Then Reset – the PLL Must Be Locked

After power-on, a PLL needs a few microseconds until its control loop is
**locked** (lock). Before that the output clock is unusable – wrong frequency,
jittering phase. Therefore the logic may only start **after** locking. The
board top couples the power-on reset directly to `pll_lock`:

```verilog
    // ---- Power-On-Reset (erst wenn die PLL eingerastet ist) ----
    reg [7:0] por = 8'd0;
    reg       resetn = 1'b0;
    always @(posedge sysclk) begin
        if (!pll_lock) begin por <= 8'd0; resetn <= 1'b0; end
        else if (por != 8'hFF) begin por <= por + 8'd1; resetn <= 1'b0; end
        else resetn <= 1'b1;
    end
```

The logic line by line:

- As long as `pll_lock == 0`, the counter `por` is held at 0 and `resetn` stays
  **active** (reset pressed, active-low). Nothing computes.
- As soon as the PLL locks (`pll_lock == 1`), `por` counts up from 0 to `0xFF` – 255
  further clocks as a safety buffer, during which the reset is still held.
- Once `por == 0xFF`, `resetn` goes free to 1: from now on the SoC runs with a clean,
  stable clock.

The `pll_lock` is also routed to the status LED, as a visible sign of life:

```verilog
    assign led = ~{5'b0, pll_lock};   // LED0 an, sobald die PLL läuft (aktiv-low)
```

If LED0 lights up, the PLL is locked – a first, immediately visible proof on the real
board that the clock generation works.

## V9.7 Why 27 MHz – and Not 60 or More?

Technically, the PLL could effortlessly deliver higher clocks (just increase `FBDIV_SEL`).
Why does the SoC stay at a modest 27 MHz?

⚠️ **Fact (real, timing).** The limiter is **not** the PLL, but the **critical
path in the CPU core**. According to the timing analysis, the multi-cycle RISC-V core reaches only
**≈38.6 MHz fmax** (see [Fundamentals G5](G5-timing-fmax.md) on the fmax derivation). A
multi-cycle core handles each instruction in several clocks over a long
combinational chain (decoder → ALU → memory access → writeback); this chain
is the critical path and caps the clock.

At 38.6 MHz fmax, 27 MHz would be safely met with a **comfortable margin** (around 30%) – 60
MHz, by contrast, would lie **far above** fmax and would produce sporadic, hard-to-find
timing errors. Hence the deliberate, conservative choice: **27 MHz with
margin** instead of clock bragging. The comment standing at the instance records exactly
that:

```
    // Bewusst 27 MHz: der mehrzyklige Kern erreicht ~38,6 MHz fmax, 27 MHz ist
    // sicher erfüllt. [...] (Höherer Takt später möglich, wenn der kritische Pfad
    // des Kerns gepipelined ist; die rPLL-Teiler dann anpassen.)
```

The path to more clock thus leads not via the PLL, but via **pipelining** of the
core (breaking the critical path into shorter stages). Only *then* is it worth
turning `FBDIV_SEL` up. The PLL is ready – the core is not yet.

## V9.8 Confirmed on the Real Die

The embedded SDRAM **cannot be simulated** (there is no die model in the
testbench). Clock phase and CAS latency are thus *exactly* the parameters that can only be
proven on real hardware. The proof came on the GW2AR silicon:

- The PLL locked (LED0 lit, `pll_lock = 1`).
- With `CL = 2` and the **180° phase** (`PSDA_SEL("1000")`) the sampling of the
  read data was correct **right away** – no re-adjustment of the phase needed.
- The SDRAM self-test wrote patterns across various banks/rows and read them
  back correctly; the UART reported "SDRAM OK".

This confirms the calculation of the whole chain: 27 MHz crystal → VCO 864 MHz → 27 MHz
`CLKOUT` for the logic, 27 MHz `CLKOUTP` with 180° for the SDRAM – and both phases
fit together on the real device.

## V9.9 Summary

- From **one** 27 MHz crystal, the **rPLL** generates two phase-rigidly coupled clocks:
  `CLKOUT` (system clock, logic) and `CLKOUTP` (SDRAM, offset by 180°).
- A PLL consists of **phase detector, VCO, and dividers**; the output frequency is set by
  **IDIV/FBDIV** (`27 × 1 / 1 = 27 MHz`), the **VCO factor** is **ODIV**.
- ⚠️ **VCO trap:** `ODIV_SEL=16` → VCO 432 MHz → **invalid** (< 500 MHz),
  gowin_pack aborts. `ODIV_SEL=32` → VCO 864 MHz → **valid**, output stays 27 MHz.
- The **180° phase** (`PSDA_SEL("1000")`) ensures that the `sysclk` sampling edge
  falls into the **middle** of the valid SDRAM data window – stable reading.
- **`CLKOUT` (0°)** drives the logic, **`CLKOUTP` (180°)** the SDRAM die; same
  frequency, half a clock offset.
- The **power-on reset** waits for `pll_lock` – only with the PLL locked does the
  SoC start.
- ⚠️ **27 instead of 60 MHz:** not the PLL, but the **multi-cycle core** (~38.6 MHz
  fmax, [G5](G5-timing-fmax.md)) is the limiter; 27 MHz deliberately leaves margin.
- **Validated on the real GW2AR die:** PLL lock, `CL=2`, and 180° phase were correct
  right away.

---

*Sources: the `rPLL` instance in [`soc_sdram_board.v`](../soc_sdram_board.v). See also
[Chapter 13 – SDRAM](13-sdram.md) (13.9 PLL with phase shift) and
[Deep Dive V3 – SDRAM Timing in Detail](V3-sdram-timing.md) (CAS latency and
sampling window).*
