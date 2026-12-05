# SIM – Building, checking, and verifying the CPU in the simulator

Before a single gate reaches the board, the entire processor lives in the **simulator**.
There it is thousands of times faster to fix than on real hardware: no
bitstream build (minutes), no flashing, no blind flight without a debugger. Every building block
of your own RISC-V is built here and made *provably* correct, milestone by
milestone. This chapter explains **which** simulator we use, how to
**install** it, **operate** it, and what **verification flow** we run.

> Distinction from the neighboring chapters: **S3** demonstrates the milestone simulations as
> a recipe, **S9** goes deeper into debugging with waveforms. This chapter is the
> foundation beneath them: *what* the simulator is and *how* checking works
> in principle.

---

## SIM.1 Which simulator – and why

We use **Icarus Verilog** (short: `iverilog`), an open-source,
event-driven Verilog simulator. In the project the version from the
**oss-cad-suite** is used:

```
Icarus Verilog version 14.0 (devel)
```

Icarus consists of two programs that together form the simulation run:

| Program    | Role                                                                 |
|------------|-----------------------------------------------------------------------|
| `iverilog` | **Compiler.** Translates the `.v` files (core + testbench) into an executable simulation image `*.vvp`. |
| `vvp`      | **Runtime.** Executes the `*.vvp` image, clocks the circuit, and produces the outputs (UART text, waveforms). |

Add to this **GTKWave** (also in the oss-cad-suite) as a graphical
waveform viewer for the `.vcd` files.

**Why Icarus and not Verilator?**

- Icarus is an *interpreter/event simulator*: it understands practically all of
  Verilog-2012 including `initial` blocks, `$readmemh`, `$write`, delays
  (`#5`), and `inout` tristate lines (for the SDRAM `sd_dq`). That's exactly what
  our testbenches need.
- Verilator is faster but compiles to C++ and accepts only
  *synthesizable* Verilog with restrictions – our testbenches with delays
  and tristate wouldn't run with it without rework. For a 100 MHz core with
  seconds-long simulations, Icarus is fast enough.
- Both tools are **part of the same oss-cad-suite** that we installed anyway for Yosys,
  nextpnr, and the RISC-V toolchain – no additional installation.

Important for the project principle "everything is own code": the simulator and **PicoRV32**
(see SIM.5) are pure *checking tools*. PicoRV32 serves only as a comparison oracle in
the simulation and is **never** synthesized or brought onto the board. On the FPGA
only the self-written core runs.

---

## SIM.2 Installation

The simulator isn't installed separately but comes ready in the
**oss-cad-suite**. If not done yet (cf. Chapter 04 – Toolchain):

```bash
# 1) oss-cad-suite herunterladen (passendes Release für Linux x64)
#    von https://github.com/YosysHQ/oss-cad-suite-build/releases
cd ~
tar xzf oss-cad-suite-linux-x64-*.tgz        # entpackt nach ~/oss-cad-suite

# 2) Werkzeuge in den PATH legen (pro Terminal, oder in ~/.bashrc)
export PATH="$HOME/oss-cad-suite/bin:$PATH"

# 3) Installation prüfen
iverilog -V | head -1        # -> Icarus Verilog version 14.0 ...
vvp -V      | head -1         # -> Icarus Verilog runtime version ...
gtkwave --version | head -1   # -> GTKWave Analyzer ...
```

All project scripts set the path themselves via the variable `TC`:

```bash
TC="${TC:-$HOME/oss-cad-suite/bin}"          # so steht es in jedem sim_*.sh
```

If the suite is elsewhere, `TC=/pfad/zu/bin ./sim_m4.sh` on invocation is enough.
A classic system installation (`apt install iverilog gtkwave`) works
too; then usually an older Icarus version is active – the scripts run
anyway, only the version line differs.

---

## SIM.3 Operation – the two basic commands

Every simulation is always the same two-step pattern:

```bash
# 1) Kompilieren: Testbench + zu prüfende Module -> vvp-Image
iverilog -g2012 -o tb.vvp  tb_mmu.v rv32ima_mmu_core.v

# 2) Ausführen: Image starten, Ausgabe filtern
vvp tb.vvp
```

The important flags:

| Flag             | Meaning                                                                 |
|------------------|---------------------------------------------------------------------------|
| `-g2012`         | Verilog language standard **SystemVerilog-2012** (we use `logic`, `always_ff` style, typed parameters). Without this flag, Icarus complains about modern syntax. |
| `-o datei.vvp`   | Name of the generated simulation image.                                    |
| `-D NAME`        | Sets a preprocessor macro, e.g. `-DCORE_MINE`, to switch in **one** testbench between the reference and your own core (see SIM.5). |
| multiple `.v`    | Order doesn't matter; **all** instantiated modules must be included, otherwise "Unknown module type". |

The core's text output comes over the simulated UART: when the firmware writes a
byte to the TX address `0x0200_0008`, the testbench catches it with `$write("%c", …)`
and prints it to the console. That's why almost every run ends with a
`grep` filter on the result:

```bash
vvp tb.vvp 2>/dev/null | grep -iE "PASS|FAIL"
```

(`2>/dev/null` swallows the harmless Icarus warning "Not enough words in the file for
the requested range" – the `firmware.hex` is usually shorter than the RAM.)

---

## SIM.4 The complete flow: from C to PASS

A simulation run threads two worlds together – the **software** (test firmware in C
and assembly) and the **hardware** (the Verilog core). Here is the complete path
that every `sim_*.sh` script automates:

```mermaid
flowchart TD
    C["test_xxx.c + start_main.S"] -->|riscv-none-elf-gcc -march=rv32ima_zicsr| ELF["xxx.elf"]
    ELF -->|riscv-none-elf-objcopy -O binary| BIN["xxx.bin"]
    BIN -->|bin2hex.py| HEX["firmware.hex"]
    V["core .v + testbench tb_xxx.v"] -->|iverilog -g2012| VVP["tb.vvp"]
    HEX -->|readmemh loads into RAM| VVP
    VVP -->|vvp| RUN["simulation run: clock + reset + execution"]
    RUN -->|UART text| OUT["PASS n/n  or  FAIL"]
    RUN -.optional.-> VCD["welle.vcd  ·  GTKWave"]
```

Step by step:

1. **Compile the test firmware.** A small C program (`test_priv.c`,
   `test_mmu_exec.c`, …) is built with the bare-metal toolchain:
   ```bash
   riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -Os -ffreestanding \
       -nostdlib -nostartfiles -T link.ld start_main.S test_priv.c -o priv.elf
   ```
   `start_main.S` sets the stack and jumps to `main()` – there is no libc.
2. **Convert to raw binary.** `riscv-none-elf-objcopy -O binary priv.elf priv.bin`
   strips the ELF shell; what remains is the bare machine program.
3. **Convert to hex words.** `python3 bin2hex.py priv.bin firmware.hex` writes one
   line per 32-bit word – the format that Verilog's `$readmemh` can read.
4. **Compile the hardware.** `iverilog -g2012 -o tbp.vvp tb_priv.v rv32ima_priv_core.v`
   translates testbench and core into an image.
5. **Preload the RAM.** The testbench has `initial $readmemh("firmware.hex", ram);` –
   so the simulated CPU starts with exactly this firmware in memory.
6. **Run it.** `vvp tbp.vvp` generates the clock (`always #5 clk = ~clk;`), holds
   reset for a few clocks (`repeat(20) @(posedge clk); resetn = 1;`), and lets the core
   work through the firmware.
7. **Read the verdict.** The firmware checks itself and prints `PASS n/n` (or
   `FAIL …`) over the UART. The `grep` in the script turns that into a clear
   success message.

The nice thing: points 1–3 are exactly the same firmware build as for the real board (Chapter
15/CP4). Only the "hardware" is Verilog in the simulation instead of FPGA. What's
green in the simulator behaves identically on the board down to clock/timing.

---

## SIM.5 How the core comes about: milestone by milestone

The processor isn't written in one piece but in **build stages** (M1–M9).
Each stage is a separate Verilog file with its own testbench. Only when a stage
is green is the next one put on top:

| Stage | Core file               | What's newly added                    | Proof            |
|-------|--------------------------|---------------------------------------|------------------|
| M1    | `rv32i_core.v`           | base instruction set RV32I            | diff vs. PicoRV32 |
| M2    | `rv32im_core.v`          | M extension (Mul/Div)                 | diff vs. PicoRV32 |
| M3    | (A extension)            | atomics, LR/SC                        | PASS 10/10       |
| M4    | `rv32ima_priv_core.v`    | CSRs, traps, privilege levels         | PASS 13/13       |
| M5    | `rv32ima_mmu_core.v`     | Sv32 MMU (virtual memory)             | PASS 5/5         |
| M6    | + `clint.v` `plic.v`     | timer/software/ext interrupts         | PASS 3/3         |
| M7    | `sdram32.v`              | SDRAM controller                      | PASS 26/26       |
| M8    | mini SBI                 | M→S transition, supervisor timer      | PASS             |
| M9    | `soc_*_top.v`            | integrated SoC (core+memory+I/O)      | PASS 11/11       |

This separation is why a bug is almost always found quickly: if
`sim_m5` aborts while `sim_m4` stays green, the bug is necessarily in the MMU logic
that was added between M4 and M5 – not somewhere in 4000 lines.

---

## SIM.6 Three verification strategies

How do you convince yourself that a core *really* computes correctly? We run three
complementary methods:

### (a) Differentially against a golden reference

For the lowest stages (M1, M2) there is no self-check yet – how should the
program "know" what's right? Instead we run the same firmware on
**two** cores: ours and the proven **PicoRV32** as a reference oracle. The
UART outputs must be *character-exact identical*:

```bash
# Referenz:
iverilog -g2012 -o tb_pico.vvp tb_md.v ../../src/cores/picorv32.v
vvp tb_pico.vvp 2>/dev/null > ref.txt
# eigener Kern (dieselbe Testbench, per -D umgeschaltet):
iverilog -g2012 -DCORE_MINE -o tb_mine.vvp tb_md.v rv32im_core.v
vvp tb_mine.vvp 2>/dev/null > mine.txt
# Urteil:
diff -q ref.txt mine.txt && echo "IDENTISCH -> M2 bestanden"
```

The test firmware (`test_muldiv.c`) is written so that it exercises **every**
M instruction with edge cases (division by zero, overflow, sign). Two
independently built cores that do the same thing at the byte level are both correct with very high
confidence. PicoRV32 remains a pure simulation tool throughout.

### (b) Self-checking firmware (`PASS n/n`)

From M3 on, the test firmware carries the correct result within itself. `test_priv.c`, for example,
deliberately triggers ECALL, EBREAK, and illegal instructions and then checks whether
`mcause`, `mepc`, `mtval` have exactly the expected values, whether `mret` correctly
returns, and whether the trap delegation U→S→M is right. Each passed sub-test increments
a counter; at the end `PASS 13/13` is printed – a single deviating number
reveals immediately *which* of the 13 cases tipped over.

### (c) Targeted path tests for real software

Some bugs occur only on the exact path that "real" software takes.
`sim_mmu_exec.sh` therefore doesn't check the MMU in general but **exactly** the two
things the Linux kernel does at boot and that the general tests don't
cover: an instruction fetch over the 2-level 4 KB page walk at a high
virtual address (`0xC0000000`) and the write-back of the A/D bits in PTEs that
were created without these bits. Expected: `PASS 6/6`. In the same way `sim_mmu_amo` checks
atomics under paging, and `sim_mmu_irq` checks that the M-timer fires even in S-Mode under an active
MMU.

---

## SIM.7 Viewing waveforms (GTKWave)

If a simulation doesn't print a clean `PASS`, the **text output** shows the *what* but
not the *why*. For that there are waveforms: every line over time, clock by
clock. For this, insert two lines into the testbench:

```verilog
initial begin
    $dumpfile("welle.vcd");       // Zieldatei
    $dumpvars(0, tb_mmu);         // 0 = komplette Hierarchie ab diesem Modul
end
```

Then simulate as usual and open the `.vcd`:

```bash
iverilog -g2012 -o tb.vvp tb_mmu.v rv32ima_mmu_core.v
vvp tb.vvp
gtkwave welle.vcd &
```

In GTKWave you drag the interesting signals (`state`, `mem_addr`, `pc`, `mem_valid`,
`mem_ready`) into the display. Typical questions you answer this way in seconds:
is the FSM stuck in a `state`? Does `mem_ready` not come after a `mem_valid`? Does
the page walk run to the wrong PTE address? **S9** goes through exactly this in detail with
examples.

> The project testbenches dump *no* VCD by default (saves space and time). The
> two lines are inserted only temporarily when needed.

---

## SIM.8 All simulation scripts at a glance

Each script is self-contained: build firmware → `iverilog` → `vvp` → verdict.

| Script               | Checks                                           | Expectation           |
|----------------------|--------------------------------------------------|-----------------------|
| `sim_m2.sh`          | RV32IM (Mul/Div)                                 | IDENTICAL to PicoRV32 |
| `sim_m3.sh`          | + atomics (A)                                    | PASS 10/10            |
| `sim_m4.sh`          | CSRs / traps / privilege levels                  | PASS 13/13            |
| `sim_m5.sh`          | Sv32 MMU                                          | PASS 5/5              |
| `sim_m6.sh`          | CLINT / PLIC (interrupts)                         | PASS 3/3              |
| `sim_m7.sh`          | SDRAM controller                                 | PASS 26/26            |
| `sim_m8.sh`          | mini SBI (M→S + timer)                            | PASS                  |
| `sim_m9.sh`          | integrated SoC top                               | PASS 11/11            |
| `sim_m9b2.sh`        | 32-bit SDRAM in the SoC                          | PASS 11/11            |
| `sim_m9b4.sh`        | SBI + S-Mode under MMU                            | PASS 3/3              |
| `sim_sbi_linux.sh`   | Linux-capable SBI interface                      | PASS 9/9              |
| `sim_mmu_exec.sh`    | MMU on the Linux fetch path + A/D bits           | PASS 6/6              |
| `sim_sd.sh`          | SD card (SPI block read)                          | PASS 2/2              |
| `sim_fat.sh`         | FAT32 read                                        | PASS                  |
| `sim_can.sh`         | CANopen slave                                     | PASS 5/5              |
| `sim_periph.sh`      | PWM / SPI / I2C / I2S                             | PASS 4/4 + TB 3/3     |
| `sim_dualcore.sh`    | dual-core SMP (2 cores, arbiter, atomics, IPI, timer) | PASS 4/4          |
| `sim_crypto.sh`      | SHA-256 crypto unit (NIST vectors)               | PASS 3/3              |

The last two belong to the extensions from chapters
[MC](MC-multicore-variante.md) (dual-core, variant 2) and
[CR](CR-kryptoeinheit-sha256.md) (SHA-256 accelerator for SSH).

A one-line "all green?" run:

```bash
for s in sim_m2 sim_m3 sim_m4 sim_m5 sim_m6 sim_m7 sim_m9 sim_m9b2 sim_m9b4 \
         sim_sbi_linux sim_mmu_exec sim_sd sim_can sim_periph; do
    printf "%-16s " "$s"; ./$s.sh 2>/dev/null | grep -iE "PASS|IDENTISCH|FAIL" | tail -1
done
```

### SIM.8.1 Kernel stability: the combined Linux paths

For the question "is the core stable enough for Linux?", a single test doesn't count, but
the **combination** of the paths that the kernel uses simultaneously in operation. This
regression bundles exactly those – and is fully green:

| Path | Checks (kernel-relevant) | Result |
|---|---|---|
| M4 – CSR/trap/priv | exceptions, delegation, M/S/U switching | PASS 13/13 |
| M5 – Sv32 MMU | virtual addressing | PASS 5/5 |
| M6 – CLINT/PLIC | timer/software/ext interrupts | PASS 3/3 |
| MMU Linux fetch + A/D | fetch over high VA walk, A/D write-back | PASS 6/6 |
| SBI (Linux-capable) | M→S interface, supervisor timer | PASS 8/8 |
| **Atomics under paging** | AMO + LR/SC at a translated page | PASS 8/8 |
| **Timer IRQ in S-Mode + paging** | M-timer fires with active MMU | PASS 4/4 |
| **SDRAM sustained load** | no refresh-vs-access deadlock | PASS (errs=0) |

The conclusion from this: the CPU is **provably stable** on all kernel-critical paths –
logic, atomics, paging, interrupts, and SDRAM sustained load. If the Linux kernel on the real
board still hangs early, by this evidence the cause lies **not** in the core
but in the physical domain (clock/PLL/timing, see SIM.9 and S9).

---

## SIM.9 What the simulation does *not* cover

The simulator computes the logic perfectly – but it knows no physics. Three classes of
problems appear only on the board and need the methods from S9/S11:

- **Clock & PLL.** The simulated clock is ideal. An rPLL that doesn't lock cleanly
  during an SRAM reconfiguration can only show up on the real FPGA.
- **Timing / place-and-route.** Whether a path physically makes the 27/100 MHz,
  only nextpnr decides – the sim runs "correctly" at any frequency.
- **Analog peripherals.** SD card tolerances, SDRAM refresh under sustained load,
  UART bridge behavior – here only measuring on the device helps.

That's why the rule of thumb holds: **what fails in the simulator is fixed in the
simulator** (cheap, with a waveform). **What's green in the simulator but hangs
on the board is almost always a clock, timing, or analog problem** – and is cornered on the board with
heartbeat firmware and a PC sampler (see S9).
