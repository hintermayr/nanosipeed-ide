# S15 – The Pipelined Core in the SoC: Drop-in, the Fmax Surprise and the Hunt for the Critical Path

[Chapter S14](S14-takt-cache-sd-update.md) ended at an honest ceiling: it is not
the gates and no longer the SDRAM alone, but the **interplay of many nearly
equally long paths at ~68 MHz** that caps the CPU clock of the *multi-cycle* core.
With separate clock domains it runs reliably at **48 MHz**.

In parallel, a second core has taken shape: a **5-stage pipelined core**
(`rv32ima_mmu_pipe.v`, directory `06_eigener_kern_doppelter_takt/`). The hope
behind it is obvious – if every instruction is broken into stages, each stage
should be shorter and the clock higher. This chapter tells what actually happened
when it was dropped into the real Linux SoC. It is a lesson in how
**"pipelined" does not automatically mean "clocked faster"** – and how to use the
nextpnr timing report to find out systematically *where* things really get stuck.

## S15.1 Why a pipeline at all?

The multi-cycle core needs several clocks per instruction (Fetch, Decode, Execute,
Memory, Writeback one after another). A pipeline overlaps these phases: while
instruction *n* is in the MEM stage, *n+1* is in EX, *n+2* in ID, and so on. In the
ideal case **one instruction retires every clock** (CPI → 1) instead of one every
4–5 clocks.

The core built here is deliberately kept simple:

* **5 stages** IF/ID/EX/MEM/WB,
* **no forwarding**, but an **interlock stall**: if an instruction depends on the
  result of the one directly before it, the ID stage inserts a "bubble" until the
  value is in the register file,
* **precise page faults** in EX (the Sv32 translation happens in *one* EX clock, a
  fault is assigned exactly to the instruction that triggered it),
* **dTLB** (16 entries, direct-mapped) + a shared page-table walker on the data
  port.

> ⚠️ **The missing forwarding path costs IPC, not clock.** Without forwarding, every
> data-dependent instruction sequence produces an interlock bubble. That pushes the
> *real* instructions-per-clock rate well below 1. Keep this in mind – at the end of
> the chapter it is the decisive point.

## S15.2 Dropping it in without touching the production top

The Linux SoC from Volume 2/3 (`soc_sdlinux_top.v`) instantiates the CPU as a module
`rv32ima_mmu_core` with a fixed port list and a **single-port bus**
(`mem_valid`/`mem_ready`/`mem_addr`/…). The pipelined core, by contrast, has
separate instruction and data ports and a global `mem_wait` input for freezing. So
that not a single edit to the proven top is needed, there are two intermediate
pieces:

1. **`soc_pipe_busadapter.v`** – serializes fetch and data access onto the one
   physical port. A small FSM `S_DATA → S_FETCH → S_REL` asserts `mem_wait` as long
   as it has not yet served both sides, and releases the core by one step in state
   `S_REL`. AMO and page-walk sequences (several bus accesses) automatically fall
   out of this correctly.
2. **`soc_pipe_coreswap.v`** – a wrapper module that is **named exactly
   `rv32ima_mmu_core`** and carries the same port list, but inside wires up
   (pipelined core + adapter). If you build the SoC with this file *instead of* the
   original `rv32ima_mmu_core.v`, the pipelined core is dropped in as a **drop-in** –
   the top notices nothing.

The equivalence of the `mem_wait` freeze is backed up in simulation:
`run_tests.sh` builds **12 testbenches** from a fresh temp directory and expects
"ALLE TESTS BESTANDEN" everywhere:

```
== Kern-Funktionstests (RV32IMA + Zicsr + Sv32-MMU) ==
  a / m / csr / mmu / mmif        ==> bestanden
== SoC-Integration ==
  wait / soc(1port) / clint-irq / plic-irq / l1-sdram / l1-realsd / 2clk-cdc  ==> bestanden
== 12 bestanden, 0 fehlgeschlagen ==
```

> 💡 **"Builds cleanly" ≠ "runs".** An earlier run falsely reported green because
> `iverilog 2>/dev/null; vvp` reused an *old* `.vvp` after a compile error. Lesson:
> always build regressions from a fresh, empty directory – which is exactly what
> `run_tests.sh` does.

## S15.3 The surprise: the pipeline routes *slower*

The drop-in synthesizes and routes the complete Linux SoC without errors and packs a
flashable bitstream. Then the first routed timing report – and it is sobering:

| Core in the full SoC | routed `clk_cpu` Fmax |
|---|---|
| Multi-cycle (`rv32ima_mmu_core`) | ~68 MHz |
| **Pipeline, first version** | **44.41 MHz** |

So in the full SoC the pipeline is **slower** than the multi-cycle core. That seems
paradoxical, but it has a solid cause, which the nextpnr report (`--freq`
deliberately set high so the router pushes the real ceiling) reveals: the critical
path lies in the **dTLB lookup in the EX stage**.

```
data_va = idex_rv1 + idex_imm      ← 32-Bit-Carry-Kette
   → dti = data_va[15:12]
   → dt_hit  (dTLB-Tag-Vergleich, braucht data_va[31:12])
   → dt_perm / dt_adok  (Rechte- und A/D-Prüfung)
   → dt_usable → need_walk → ex_stall
   → Fan-out auf viele Register-Enables (idex_freeze, exmem_*, mdu_busy …)
```

The multi-cycle core spreads the MMU translation over **several** clocks; the
pipeline squeezes address computation, TLB lookup, permission check *and* the
walk decision into **one** EX clock. It is precisely this compression – the actual
point of a pipeline – that makes the EX path the bottleneck here.

## S15.4 First cut: pull the address computation one stage forward

The safest, provably neutral optimization sits right at the front of the path: the
32-bit addition `rs1 + imm`. So far it lives in EX (after the ID/EX register), but
its operands `rv1` and `imm` are already fixed in **ID**. So you compute the
load/store address *one stage earlier* and register it:

```verilog
reg [31:0] idex_data_va;   // in ID vorberechnete Lade/Speicher/AMO-Adresse
...
end else if (!idex_freeze) begin
    idex_rv1 <= rv1;  idex_imm <= imm;
    idex_data_va <= rv1 + imm;     // == idex_rv1 + idex_imm, aber Addition in ID
end
...
wire [31:0] data_va = idex_data_va;   // Alias -> alle Downstream-Nutzer unverändert
```

The trick with the **alias** `data_va` is important: because `data_va` survives as a
name, nothing changes at *any* of the seven usage sites (`dti`, `dt_hit`, `dt_pa`,
`mem_pa`, `ptw_startva`, `addr_ls`, …). And the transformation is
**bit-identical**: `idex_data_va` is written under the *same* latch conditions as
`idex_rv1`/`idex_imm`, so in every clock it is exactly `idex_rv1 + idex_imm`. Only the
addition moves from EX to ID – where there is still slack. All 12 tests stay green
(including `mmu`, which covers the tricky load-then-store A/D walk).

**The result, measured on the full SoC:**

| | routed `clk_cpu` Fmax |
|---|---|
| before | 44.41 MHz |
| **after** | **50.21 MHz** (**+13 %**) |

So the adder *was* in the critical path – and after this the dTLB lookup is **no
longer** the limiter.

## S15.5 The ceiling moves: the new critical path

Instead of a single long adder, the report now shows a **diffuse,
routing-dominated control cone** (abbreviated):

```
clk-to-q  Source idex_valid
 → exmem_alu  (ALU-SUM/COUT – die 32-Bit-ALU-Carry-Kette)
 → idex_reg_write → memwb_reg_write → idex_f3
 → mdu_busy      (MUL/DIV-Start-Logik)
 → ifault_pend   (Instruction-Page-Fault-Marke)
 → ptw_is_fetch  (läuft gerade ein Fetch-Walk?)
 → id_pc         (nächster Programmzähler / Redirect)
≈ 19,9 ns gesamt, davon ~7 ns reines Routing
Platzierung springt quer über den Die: (38,37)→(40,39)→(36,17)→(39,12)→(33,15)→(32,20)
```

This is **no longer** a single logic path that is too long, but exactly the
"many-nearly-equally-long-paths" effect from S14 – only in the pipeline variant: the
EX stage decides in *one* clock about the ALU result, the register-write enable,
the MDU start, the fault and walk status *and* the next PC (branch/trap redirect).
The placer drags these high-fan-out control signals across half the chip; the logic
depth is moderate (~10 LUT levels), but the **routing** makes the length.

> 🧭 **Why the easy wins stop here.** To get above 66 MHz would now mean breaking up
> this control cone – e.g. registering the branch resolution (costs a pipeline bubble
> per jump) or rebuilding the flush/trap logic. These are real microarchitectural
> interventions in the *precise* fault handling, with real correctness risk and
> uncertain gain (the path is routing-, not logic-depth-dominated). The effort per
> MHz gained rises steeply here – the same honest limit as in S14, one level deeper.

## S15.6 An honest balance: clock is not the lever

Side by side, the numbers expose the initial hope:

| Core | routed Fmax | safely runnable clock | real performance |
|---|---|---|---|
| Multi-cycle | ~68 MHz | 48 MHz | CPI high (several clocks/instruction) |
| Pipeline (optimized) | 50.21 MHz | ~44 MHz | CPI ~1, but interlock bubbles |

The pipelined core does **not** win on clock – on the contrary, its ceiling lies
*below* that of the multi-cycle core, because it packs so much into the EX clock. Its
advantage is the **lower CPI**. And the largest performance jump still untapped
therefore lies *not* in more MHz, but in:

1. **Forwarding** – eliminates the interlock bubbles, pushes CPI toward 1.
2. **Write-back cache, separate for I and D** – the 8 MB SDRAM is the real wall at
   ~36 MHz (S14); with the current write-through L1, every store hits the slow
   memory *immediately*. The abundant block RAM (~103 KB) is the capital with which
   you hide the SDRAM latency.

A concrete side benefit that counts immediately: the board-ready build runs the CPU
via a second rPLL at **43.875 MHz** (`soc_sdram_sd_board_pipe.v`,
`IDIV_SEL 7 / FBDIV_SEL 12 / ODIV_SEL 16`, VCO 702 MHz). At the old ceiling of 44.41,
this frequency was razor-thin (margin 1.01 – risky); thanks to the dTLB optimization
to 50.21, the **margin is now 1.14** – i.e. lifted from "risky" to "solid". The SDRAM
stays independently at 36 MHz. (Device-tree trap as always: `timebase-` /
`clock-frequency` of the DTB must be set to **43 875 000**, the CLINT `mtime` ticks in
the CPU domain.)

> 🏁 **The lesson of this chapter.** A pipeline is no clock turbo. On a
> memory-bound system with a 36 MHz SDRAM wall, **performance = IPC × clock**, and on
> this chip you get more out of **IPC** (forwarding, caches) than out of the MHz hunt.
> The pipelined core is the right *foundation* for that – but the next step is called
> forwarding and write-back cache, not "a few more MHz".

## S15.x – Forwarding: built, measured, and an uncomfortable truth

The last section ended with a prediction: forwarding is the broadest lever. This
prediction was redeemed – and the result is more instructive than a smooth success,
because it makes *both* sides of the equation "performance = IPC × clock" visible.

**First, measuring the problem.** A profiling counter on the core's `stall` signal,
run over a complete INT8 CNN inference (the NPU benchmark from Volume 3), showed:
**97,276 of 216,128 clocks – almost half – are pure interlock bubbles.** Not
estimated, counted. Precisely the data hazards that a pipeline *without* forwarding
bridges with waiting.

**Then the rebuild (variant 2).** Instead of stalling for every dependency, the core
forwards the result from the MEM and WB stages via multiplexer directly to the ALU
inputs. Deliberately *not* for memory operations: their address `rs1+imm` is already
(from an earlier Fmax trick) computed one stage earlier in ID, and this path must not
get a second mux. Load/store instructions therefore keep the full interlock;
everything else forwards.

**A bug that shows the subtlety of microarchitecture.** The first version passed
eleven of thirteen multiplication tests – and failed on exactly two: `MULH` and
`REMovf`. Both the *second* instruction of a chain of two multi-cycle
multiply/divide instructions. The cause was not a forwarding bug, but a
*read-during-write*: the long MDU before it holds the consumer so long that its
operand is written back into the register file in exactly the clock in which the
consumer reads it – it catches the old value (0), and the producer has by then
already run out of the forward window. In `REMovf`, the 0 falsely triggered the
"division by zero" path. The solution is a classic *write-first bypass* at the
register file: if the WB stage writes the register just being read, deliver the new
value instead of the old. Twelve benches green, CNN bit-exact – only *after* this
bypass.

**The IPC gain is real:** the CNN inference drops from **216,128 to 154,560 clocks
(−28.5 %)**, the interlock bubbles from 97,276 to 33,404 (−66 %). The measurement was
right, the lever was genuine.

**And now the uncomfortable truth – the clock.** The expectation was that variant 2
would remain *Fmax-neutral*, because the address adder stayed in ID after all. That
was **wrong**. The 3:1 multiplexer *in front of* the 32-bit ALU – "take the value from
MEM, from WB or from the register" – becomes the new critical path. Cleanly measured
against on the same test rig:

| Core | routed Fmax | LUT4 |
|---|---|---|
| Interlock (without forwarding) | **63.8 MHz** | 6025 |
| with forwarding (variant 2) | **47.1 MHz** | 6277 |

So forwarding is *area-cheap* (a mere 252 LUTs more), but *timing-expensive*
(−26 %). In the full Linux SoC the CPU clock drops from **50.21 to 38.47 MHz
(−23 %)** – below the 43.875 MHz board target. With that, the distinction "variant 1
vs. 2" is moot: the mux costs the clock either way. Exactly the warning with which
Volume 3 opened the forwarding question in the first place ("a usable core with
forwarding pulls any pipeline back to ~70–75 MHz") confirms itself – just one level
deeper.

**The balance, honestly computed.** Throughput = clock × (1/CPI):

$$\frac{38{,}47}{43{,}875}\times\frac{216\,128}{154\,560} \approx 0{,}88 \times 1{,}40 \approx \mathbf{+23\,\%}$$

The CPI gain (−28.5 %) is *larger* than the clock loss (−23 %), so net there remains
a plus of a good 15–23 % throughput. But the price is the clock headroom: the CPU
moves down from its 43.875 MHz toward the vicinity of the 36 MHz SDRAM wall – exactly
the gap that the two clock domains from S14 had created in the first place melts away.

> 🏁 **The real lesson.** "Performance = IPC × clock" is no fair-weather formula in
> which you improve one factor for free. Forwarding *buys* IPC with clock. On this
> memory-bound system the trade pays off narrowly – but only because half the
> runtime was previously stuck in bubbles. Whoever needs the top clock takes the
> interlock core; whoever needs throughput and can live with a lower CPU clock takes
> the forwarding. There is no "better" here, there is a **deliberate choice** – and
> the art of the microarchitect is to make it *measured* rather than guessed.
