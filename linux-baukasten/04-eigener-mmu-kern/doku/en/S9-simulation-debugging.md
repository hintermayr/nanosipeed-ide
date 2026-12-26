# S9 – Simulating, Testing and Finding Bugs (Methodology)

[S3](S3-kern-simulieren.md) showed *that* we simulate every milestone before
anything goes onto the board. This chapter shows the **methodology behind it**: how a
simulation runs at all, how a testbench is built as the CPU's counterpart,
how a test checks itself – and how to find a real bug. All
examples are real files from this project; we invent nothing.

The common thread is simple: **never build on a hunch.** Every extension of the core,
every new peripheral controller and every firmware program first goes green in
simulation before a bitstream is produced.

## S9.1 Why simulate instead of going straight to the board?

You *could* synthesize every idea right away, flash it and try it on the real board.
But that is a poor way of working, for two reasons:

| Criterion            | Simulation (Icarus)        | Board (Himbächel flow)              |
|----------------------|----------------------------|-------------------------------------|
| Iteration time       | **seconds** (compile+run)  | **~10 min** (synthesis→P&R→flash)   |
| Visibility           | **every signal, every clock** | only UART + a few LEDs           |
| Narrowing down bugs  | `$display`, waveform       | guess, hook up a logic analyzer     |
| Determinism          | fully reproducible         | timing/temperature effects possible |
| Cost per attempt     | 0                          | flash cycles, waiting time          |

💡 Do the math: whoever narrows down a bug in 30 runs needs a few minutes in
simulation – on the board half a day. And on the board you don't even
*see* the error, you only see that the output is wrong.

That is why the order in the project is: **first sim green, then bitstream.** The board
is the last step, not the first.

## S9.2 The tool: Icarus Verilog

Simulation is done with **Icarus Verilog** from the `oss-cad-suite`. Two programs suffice:

| Program    | Task                                                           |
|------------|---------------------------------------------------------------|
| `iverilog` | **Compiler**: Verilog sources → executable sim program (`.vvp`) |
| `vvp`      | **Runtime**: runs the `.vvp`, produces the UART output         |

The procedure is always the same:

```bash
export PATH="$HOME/oss-cad-suite/bin:$PATH"
iverilog -g2012 -o sim.vvp  tb_xxx.v  <dut>.v  <modelle>.v   # compile
vvp sim.vvp                                                   # run
```

`-g2012` selects the SystemVerilog-2012 language standard (which the cores use). As
inputs, `iverilog` receives **the testbench** (`tb_*.v`), the **core under test**
(the *device under test*, DUT) and all **behavioral models** of the peripherals.

## S9.3 A real sim script, line by line

Every `sim_*.sh` joins two worlds: it builds the **C firmware** and starts
the **simulation**. Here is `sim_fat.sh` in full – it mounts an SD card (FAT12)
and reads `HELLO.TXT`:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"; MK="../01-minikernel"
echo "== FAT12-Image bauen =="
python3 -I mkfatimg.py                               # erzeugt sdcard.hex (Kartenabbild)
echo "== Firmware =="
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S fat_demo.c -o fat.elf
"$TC/riscv-none-elf-objcopy" -O binary fat.elf fat.bin
python3 -I "$MK/bin2hex.py" fat.bin firmware.hex >/dev/null
echo "== Sim =="
"$TC/iverilog" -g2012 -o tbfat.vvp tb_fat.v rv32ima_mmu_core.v sd_mac.v sd_model_multi.v ../../src/cores/sd_spi.v
"$TC/vvp" tbfat.vvp 2>/dev/null | grep -v "Not enough"
rm -f firmware.hex fat.elf fat.bin tbfat.vvp sdcard.bin sdcard.hex
```

The stations that each of these scripts goes through:

```mermaid
graph LR
  C["fat_demo.c<br/>test firmware"] -->|riscv-none-elf-gcc| E["fat.elf"]
  E -->|objcopy -O binary| B["fat.bin"]
  B -->|bin2hex.py| H["firmware.hex"]
  TB["tb_fat.v + rv32ima_mmu_core.v<br/>+ sd_mac.v + sd_model_multi.v"] -->|iverilog| V["tbfat.vvp"]
  H -->|$readmemh| V
  V -->|vvp| O["UART output<br/>(file content + '$')"]
```

📐 Remember this **sim pipeline** – it is the same for *every* `sim_*.sh`:
`gcc → objcopy → bin2hex → iverilog → vvp`. The firmware becomes `firmware.hex`,
which the testbench loads into its simulated RAM via `$readmemh`. From there, real
RISC-V code runs on the simulated core.

💡 `python3 -I` starts the interpreter **isolated** (no `sys.path[0]`, no
environment packages). That way no planted `json.py` or similar from the
working directory can run along – a small but good habit for
helper scripts.

## S9.4 The testbench as counterpart

The testbench (`tb_*.v`) is not part of the hardware – it is the **environment** in
which the CPU runs. It generates clock and reset, attaches the core to a simulated
memory bus, plays the peripherals and writes the UART output to the terminal.
Let's look at `tb_fat.v` in its components.

**1) Generating clock and reset.** A free-running 100 MHz clock and a reset that is
released after 20 clocks:

```verilog
reg clk=0; always #5 clk=~clk;                         // Periode 10 ns
reg resetn=0; initial begin repeat(20) @(posedge clk); resetn=1; end
```

**2) Instantiating the DUT.** The own core is attached to the testbench with its
PicoRV32-style memory bus (`mem_valid/addr/wdata/wstrb` → DUT, `mem_ready/rdata` ← testbench);
interrupts are tied to 0 here:

```verilog
rv32ima_mmu_core cpu(.clk(clk),.resetn(resetn),
    .mem_valid(mem_valid),.mem_instr(mem_instr),.mem_addr(mem_addr),
    .mem_wdata(mem_wdata),.mem_wstrb(mem_wstrb),
    .mem_ready(mem_ready),.mem_rdata(mem_rdata),
    .irq_timer(1'b0),.irq_soft(1'b0),.irq_ext(1'b0));
```

**3) Stimuli: address decoding and memory.** The testbench is a tiny SoC
made of address windows: RAM, a UART transmit window and the SD peripheral. The RAM is loaded
from `firmware.hex`:

```verilog
wire access = mem_valid && !mem_ready;  wire we = (mem_wstrb!=4'b0);
wire is_ram = (mem_addr < 32'h0008_0000);
wire is_utx = (mem_addr == 32'h0200_0008);     // UART-Sendefenster
wire is_sd  = (mem_addr[31:12] == 20'h02004);  // SD-Controller
reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
```

**4) Output with `$write`/`$display` and the abort on `$`.** If the firmware writes
a byte into the UART window, the testbench prints it. The **sentinel character `$`**
(ASCII `0x24`) is the agreement "I'm done" – it sets `done` and ends the
simulation with `$finish`:

```verilog
end else if (is_utx) begin
    if (mem_wdata[7:0]==8'h24) done=1;          // '$' = Firmware signalisiert Ende
    else $write("%c", mem_wdata[7:0]);          // sonst Zeichen ausgeben
end
...
if (done) $finish;
```

**5) A timeout as a ripcord.** If the firmware hangs (endless loop, `$` never
sent), the simulation must not run forever. An `initial` block aborts
after a fixed time with a visible message:

```verilog
initial begin #80000000; $display("TIMEOUT"); $finish; end
```

⚠️ **Without a timeout there is no usable test.** A hang without a ripcord blocks the
entire run and in automation looks like "still running" rather than "broken".
Every testbench in the project therefore has its `#…; $display("TIMEOUT"); $finish;`.

## S9.5 Self-checking tests: PASS instead of eyeballing

Looking at an output and saying "looks good" is not a test. In the project,
**every run checks itself** and prints an unambiguous verdict. There are
two flavors of this.

**a) The firmware checks itself.** The C test program recomputes each case,
compares it with the expected value and prints `PASS n/n` (or `FAIL#k`) at the end, before
it sends the sentinel `$`. This is how the verdicts from [S3](S3-kern-simulieren.md) come about:

```
./sim_m4.sh   →  PASS 13/13     (CSRs/Traps/Privileg)
./sim_m5.sh   →  PASS  5/5      (Sv32-MMU)
./sim_m7.sh   →  PASS 26/26     (SDRAM-Controller)
```

**b) The testbench checks the hardware directly.** Some tests check signals that the
firmware doesn't see at all (e.g. PWM duty cycle). Then the *testbench*
itself counts – as in `tb_periph.v` with a small check task:

```verilog
task tchk(input c, input [127:0] n); begin
    ttot=ttot+1;
    if(c) begin tpass=tpass+1; $display("  [ok] %0s",n); end
    else  $display("  [FAIL] %0s",n);
end endtask
...
$display("TB-PASS %0d/%0d", tpass, ttot);
```

💡 The pattern is always the same: **one counter for cases checked, one counter for
cases passed, at the end a line `PASS n/n`.** This one line – not
gut feeling – is the proof.

## S9.6 Differential testing against PicoRV32

For the core itself there is an even stricter check: **against a second,
independent implementation.** For the M instruction set (mul/div), the proven
**PicoRV32** is the reference. `sim_m2.sh` runs the *same* firmware on both cores
and demands **identical** UART output:

```bash
echo "== PicoRV32 (Referenz, ENABLE_MUL/DIV) =="
"$TC/iverilog" -g2012 -o tb_pico.vvp tb_md.v "$PICO"
"$TC/vvp" tb_pico.vvp 2>/dev/null | grep -v "Not enough" > ref.txt

echo "== eigener rv32im_core =="
"$TC/iverilog" -g2012 -DCORE_MINE -o tb_mine.vvp tb_md.v rv32im_core.v
"$TC/vvp" tb_mine.vvp 2>/dev/null | grep -v "Not enough" > mine.txt

if diff -q ref.txt mine.txt >/dev/null; then
    echo "IDENTISCH  ->  M2 bestanden ($(wc -l < mine.txt) Zeilen)"
else
    echo "UNTERSCHIED:"; diff ref.txt mine.txt; exit 1
fi
```

📐 The clou: the same `tb_md.v` serves both, switched via `-DCORE_MINE`. Any
deviation – a wrong sign treatment in `DIV`, a rounding error in
`MULH` – shows up immediately as a `diff` line. You don't need to know the "right" answer
yourself; the reference core supplies it. This method underpins the
I and M extensions (see [K1](K1-code-rv32i.md) and the M extension from
[Chapter 8](08-m-extension.md)).

## S9.7 Model-based testing: SD, W5500, SDRAM

Peripherals are not tested against real chips, but against
**behavioral models** – small Verilog modules that replicate the protocol of the real
component. The project includes, among others:

| Model                | replicates                           | used by                 |
|----------------------|--------------------------------------|-------------------------|
| `sd_model.v`         | SD card (SPI, single block)          | `tb_sd.v` / `sim_sd.sh` |
| `sd_model_multi.v`   | SD card with FAT12 image, multi-block | `tb_fat.v` / `sim_fat.sh` |
| `w5500_model.v`      | W5500 Ethernet chip (TCP states)     | `tb_web.v` / `sim_web.sh` |

The model answers like the real chip on the SPI bus. `sd_model_multi.v`, for example,
answers `CMD17` (read block) by delivering 512 bytes from its card image:

```verilog
8'd17: begin                                       // CMD17: Single-Block lesen
    rbuf[0]=8'h00; rbuf[1]=8'hFF; rbuf[2]=8'hFE;    // R1 + Start-Token
    for (k=0;k<512;k=k+1) rbuf[3+k]=cardmem[(cmd_arg*512)+k];   // Block cmd_arg
    rbuf[515]=8'hFF; rbuf[516]=8'hFF; rlen=517;     // Dummy-CRC
end
```

This lets you play through the **entire stack** – firmware → `sd_mac` controller → SPI → card –
in simulation without ever plugging in a real card. But it is precisely in these
models that the trickiest bugs hide, because they replicate someone else's protocol.
The two case studies that follow are real bugs from this project.

## S9.8 Debugging technique 1: `$display` instrumentation

The most important tool is unspectacular: **targeted print statements in the right
place.** When a self-checking test reports `FAIL` but you don't know *why*,
you temporarily sprinkle `$display` into the suspect logic and read along, clock by clock, to see
what really happens:

```verilog
// temporär, zum Mitlesen des SD-Protokolls:
8'd17: begin
    $display("[sd] CMD17 arg=%h -> block %0d @%0t", cmd_arg, cmd_arg, $time);
    ...
end
```

The output immediately shows whether the model reads the **right block**, whether the
command arrives at all and *when*. Once the bug is found and fixed,
the lines come out again. That sounds simple, but in practice it is faster than any
waveform – because you print exactly what matters.

## S9.9 Debugging technique 2: waveforms with GTKWave

Where the bug lies in the *timing* (handshake, clock relationships), you see more in a
**waveform**. Every testbench can write a VCD file via `$dumpfile`/`$dumpvars`:

```verilog
initial begin
    $dumpfile("sim.vcd");
    $dumpvars(0, tb_fat);   // 0 = alle Hierarchieebenen ab tb_fat
end
```

Afterwards:

```bash
iverilog -g2012 -o sim.vvp tb_fat.v rv32ima_mmu_core.v sd_mac.v sd_model_multi.v ../../src/cores/sd_spi.v
vvp sim.vvp
gtkwave sim.vcd    # aus der oss-cad-suite
```

In GTKWave you follow `sd_sck`, `sd_mosi`, `sd_miso` and `mem_addr` side by side
and *see* at which clock edge the protocol falls out of step – just like in
the traces from [V1](V1-datenpfad-detail.md) and [V3](V3-sdram-timing.md). For
the quick "which value is wrong", `$display` is usually the better tool; for
the "at which edge does it tip over", it is the waveform.

## S9.10 Case study: the `cmd_arg` bug in the SD model

**Symptom.** `sim_fat.sh` read the SD card but got garbage instead of the expected
file content of `HELLO.TXT`. The firmware itself was above suspicion – the same one
ran correctly against the single-block model (`sim_sd.sh`).

**Narrowing down.** A `$display` in the model's `CMD17` branch (as in S9.8) showed: the
firmware requested **the right block**, but `cmd_arg` in the model had the
**wrong value**. So the bug was in the model, when assembling the argument
from the received command bytes.

**Cause.** An SD command is 6 bytes: `[cmd index][arg 31:24][arg 23:16][arg
15:8][arg 7:0][CRC]`. The block number is in **bytes 1..4**. In the first
version the model had assembled the bytes shifted (pulling the CRC byte
in or shifting by one) – `cmd_arg` thus pointed to the wrong
block, and `cardmem[cmd_arg*512 + k]` read from the wrong place.

**Fix.** Form the argument cleanly from bytes 1..4, ignoring the CRC – recorded
in the comment so that the bug doesn't return:

```verilog
cmd_idx = cmdb[0] & 8'h3F;
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};   // Arg = Kommandobyte 1..4 (nicht die CRC!)
```

**Lesson.** The bug was **in the test tool**, not in the unit under test. Models for foreign
protocols are code themselves and must be sanity-checked against a second reference
(here: the single-block model, which served the same controller correctly).

## S9.11 Case study: the W5500 LISTEN/ESTABLISHED timing bug

**Symptom.** `sim_web.sh` ran into the `TIMEOUT`: the web-server firmware opened the
socket, went into `LISTEN` – and never got a connection, although the `w5500_model.v`
was supposed to inject a simulated request.

**Narrowing down.** `$display` on the socket status registers (`Sn_SR`) and the
model states showed a **race condition**: the model set the status to
`ESTABLISHED` *before* the firmware had even read `LISTEN`. The firmware never saw
the transition `LISTEN → ESTABLISHED` – it read `LISTEN` only when the state had
already moved on, and waited forever.

**Cause.** Connection setup and firmware polling were not synchronized. Triggering an
"incoming connection" after a fixed time is wrong, because the firmware polls at
an arbitrary point in time.

**Fix.** The connection is only **triggered when the host reads the status register
during `LISTEN`** – and then raised to `ESTABLISHED` after a short delay (`conn_cnt`),
so that the firmware is guaranteed to see the transition:

```verilog
// Host liest Sn_SR waehrend LISTEN -> simulierte Verbindung anstossen
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
...
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
if (connecting && !connected) begin
    if (conn_cnt < 40) conn_cnt <= conn_cnt + 1;
    else begin connected<=1; connecting<=0;
         s0reg[8'h03] <= SR_ESTAB; /* + RX-Puffer mit HTTP-Anfrage füllen */ end
end
```

**Lesson.** **Never couple handshakes to the clock, always to an event from the
counterpart.** The model now reacts to the firmware's behavior instead of blindly
following a timer – which makes the simulation reproducible and timing-robust.

## S9.12 The debug loop as a method

Both case studies follow the same loop. It is the actual methodology of this
chapter:

```mermaid
graph TD
  A["Test runs:<br/>FAIL#k / TIMEOUT / wrong output"] --> B["narrow down:<br/>which case? which module?"]
  B --> C["instrument:<br/>$display / $dumpvars at the spot"]
  C --> D["rerun sim (seconds)<br/>read values clock by clock"]
  D --> E{"Cause<br/>identified?"}
  E -->|no| C
  E -->|yes| F["fix:<br/>core / model / firmware"]
  F --> G["rerun: PASS n/n ?"]
  G -->|no| B
  G -->|yes| H["remove instrumentation,<br/>capture insight as a comment"]
```

💡 What is decisive is that **a run costs seconds**. Only that is why you may turn the
loop `instrument → rerun → read` ten times until you *see* the cause
instead of guessing it. That is exactly what makes simulation superior to the board.

## S9.13 Typical pitfalls (⚠️ checklist)

| Pitfall                    | Symptom                              | Remedy                                            |
|----------------------------|--------------------------------------|---------------------------------------------------|
| `$readmemh` path wrong     | RAM stays 0, CPU runs into the void  | path relative to the run directory; `firmware.hex` must exist *before* `vvp` (the script builds it) |
| Wrong word count in RAM    | firmware doesn't fit / address out of range | `reg [31:0] ram[0:131071]` large enough? Does index `widx = mem_addr[18:2]` cover the range? |
| `'x` propagation           | comparisons become `x`, test "hangs" | initialize BSS/memory (`initial … = 0`), avoid uninitialized regs in the model |
| Handshake race             | sporadic `TIMEOUT`, sometimes green, sometimes red | couple the reaction to an **event**, not to a timer (see S9.11) |
| Missing/too short timeout  | run blocks instead of failing        | every TB needs `#…; $display("TIMEOUT"); $finish;` |
| Forgot sentinel `$`        | firmware done, sim runs until timeout | write `0x24` into the UART window at the end of the firmware |
| Bug in the model, not in the DUT | unit under test suspected, tool to blame | sanity-check the model against a second reference (S9.10) |

⚠️ The most common mix-up: a `FAIL` does not automatically mean "core broken". The
bug can just as well sit in the **testbench**, in the **model** or in the **firmware**.
First narrow down *where*, then fix *what*.

## S9.14 Summary

- **Simulate instead of the board**, because iteration takes **seconds** instead of minutes and
  you see **every signal**.
- **Icarus Verilog**: `iverilog` compiles `tb + DUT + models`, `vvp` executes.
  Every `sim_*.sh` follows the pipeline `gcc → objcopy → bin2hex → iverilog → vvp`.
- The **testbench** is the counterpart: clock/reset, DUT instance, memory with
  `$readmemh`, output via `$write`, end via sentinel `$`/`$finish`, ripcord via
  timeout.
- Tests **check themselves**: `PASS n/n` from the firmware or `TB-PASS n/n` from the
  testbench – the verdict is one line, not eyeballing.
- **Differential** (against PicoRV32) for the core, **model-based** (SD, W5500,
  SDRAM) for the peripherals.
- **Debugging** means: narrow down → instrument `$display`/waveform → fix →
  rerun. Two real cases (`cmd_arg`, W5500 LISTEN) illustrate the loop.
- **First sim green, then bitstream** – never keep building on an untested foundation.

---

*Cross-references:* The concrete milestone runs are in
[S3 – Simulating Your Own Core](S3-kern-simulieren.md). The source code tested here
is explained by the code walkthroughs
[K1 (RV32I core)](K1-code-rv32i.md), [K4 (MMU)](K4-code-mmu.md),
[K6 (SDRAM)](K6-code-sdram32.md), [K7 (peripherals)](K7-code-periph.md),
[K8 (SD/FAT)](K8-code-sd-fat.md) and [K9 (Ethernet)](K9-code-ethernet.md); the
timing background is deepened by [V1 (datapath)](V1-datenpfad-detail.md),
[V3 (SDRAM timing)](V3-sdram-timing.md) and [V7 (SoC bus)](V7-soc-bus-detail.md).

*Continue with [S4 – From Core to Bitstream on the Board](S4-bitstream-board.md).*
