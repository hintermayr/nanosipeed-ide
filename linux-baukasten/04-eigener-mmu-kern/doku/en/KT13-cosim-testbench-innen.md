# KT13 – The Co-Sim Testbench from the Inside

How does a C program "run" inside a Verilog simulation, and how is its result checked?
This appendix opens up `tb_soc_cnn.v` – the testbench that holds the whole CNN end-to-end against
the numpy reference – and shows the few but decisive lines.

## KT13.1 – The setup

The testbench instantiates the **real** sim SoC (`soc_pipe_top`, containing the pipeline core,
L1, CLINT/PLIC and the NPU), loads the firmware into the BRAM and lets a clock run:

```verilog
soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

initial $readmemh("cnn_test.hex", u_top.bram);   // C-Programm ins BRAM laden
always #5 clk = ~clk;                             // 100-MHz-Simulationstakt
```

`$readmemh` fills the boot BRAM with the compiled `cnn_test` – just as the real synthesis
embeds the firmware via `$readmemh` ([T3](T3-prozessor-architektur.md)). There is **no**
trick, no hardware stub: the simulated RISC-V core executes the very machine code that
would also go onto the board.

## KT13.2 – How the result comes out: `con_last`

The C program writes its packed result word (`klasse<<28 | checksum`) into a
certain console/output register; the SoC exposes its last value as `con_last`.
The testbench reads the reference from `cnn_expected.txt` (from `gen_cnn.py`,
[KT12](KT12-referenzgenerator.md)) and waits until the core is finished:

```verilog
code = $fscanf(fd, "%h", expected);         // numpy-Referenz einlesen
...
for (i = 0; i < 2000000 && !done; i = i + 1) begin
    @(posedge clk);
    if (con_last === expected) done = 1;    // Kern hat das erwartete Wort ausgegeben
end
```

At the end the comparison:

```verilog
if (con_last !== expected)
    $display("  FAIL  packed=0x%08x, erwartet 0x%08x (nach %0d Takten)", con_last, expected, i);
else
    $display("  ok    Klasse %0d, Prüfsumme über ALLE Schichten korrekt (%0d Takte)",
             con_last[31:28], i);
```

Because the word contains the FNV checksum over **all** intermediate outputs, "ok" means that
every single INT8 number in every layer agrees with numpy – not just the final class.

## KT13.3 – The built-in profiling

The same testbench measures where the clock cycles go – the source of the "~84 % orchestration"
statement from [T5](T5-npu-treiber-cosim.md). A counter observes the NPU bus signals and the
pipeline stalls:

```verilog
always @(posedge clk) if (resetn) begin
    if (u_top.u_npu.wen) npu_wr = npu_wr + 1;              // NPU-Schreibzugriffe
    if (u_top.u_npu.ren) begin
        npu_rd = npu_rd + 1;
        if (u_top.u_npu.addr[9:2] == 8'd1) npu_poll = npu_poll + 1;  // STATUS-Polls
    end
    if (!done) begin
        run_cyc = run_cyc + 1;
        if (u_top.u_core.stall)    stall_cyc   = stall_cyc + 1;   // Interlock-Bubble
        if (u_top.u_core.ex_stall) exstall_cyc = exstall_cyc + 1; // MDU/PTW-Stall
    end
end
```

From this come the `[PROF]` lines at the end:

```
[PROF] NPU-MMIO: 644 Transaktionen (… W, … R, davon … STATUS-Poll) ~ 32200 Takte (~12%);
       Rest = CPU-Orchestrierung (im2col/Pool/Argmax)
[PROF] Pipeline: … Interlock-Bubbles (~…%) + … EX-Stalls (MDU/PTW) von … Takten
```

**This is hardware introspection as it is customary in real projects:** you measure on the
living (simulated) system instead of guessing. It is precisely this measurement that delivered the
architectural insight (orchestration-bound, DMA does not pay off – [KT10](KT10-ausblick-echte-npus.md)).

## KT13.4 – Why "co"-simulation?

"Co" (together), because **two worlds are simulated together**: the **software** (compiled
C code in the BRAM) and the **hardware** (Verilog core + NPU). The alternative would be separate
tests – once the hardware with artificial bus stimuli, once the software against a
software model of the NPU. Co-simulation checks both **in interplay**: real driver,
real bus protocols, real timing dependencies. Errors that occur only at the seam
(wrong register offset, race on the `done` bit, byte order when packing)
surface only here.

## KT13.5 – The simulation workflow

```mermaid
flowchart LR
  G["gen_cnn.py<br/>→ cnn_data.h + cnn_expected.txt"] --> C["gcc: crt0.S + cnn_test.c<br/>→ cnn_test.hex"]
  C --> I["iverilog: tb_soc_cnn.v + SoC + NPU<br/>→ cosim.vvp"]
  I --> V["vvp cosim.vvp<br/>$readmemh loads firmware, clock runs"]
  V --> R{"con_last == expected?"}
  R -->|yes| OK["ok + [PROF] lines"]
  R -->|no| F["FAIL + both words"]
```

The whole run takes seconds – fast enough to repeat it a hundred times in `run_cnn_fuzz.sh`
with new random networks.

> 🦣 **The lesson of this appendix.** A co-sim testbench is surprisingly lean: firmware into
> the BRAM, let the clock run, check one result word against the reference – plus a few counters
> for the profiling. The value lies in the fact that **real software runs on real hardware logic**,
> not model against model. That is why one believes the "bit-for-bit".
