# S3 – Simulating Your Own Core (Recreating M1–M9)

Now we build the **custom RISC-V** ourselves – not as a finished variant, but
milestone by milestone, with the simulations from Part II. This way you convince
yourself that every building block is correct before anything goes onto the board.

## S3.1 Preparation

All sources live in the project under
`linux-baukasten/04-eigener-mmu-kern/`. Change into it and set the `PATH`:
```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```

## S3.2 The Milestone Simulations in Order

Each script builds a small test firmware, starts the simulation, and prints
`PASS n/n`. Run them in this order:

```bash
./sim_m2.sh        # RV32IM  (Mul/Div)       – differenziell gegen PicoRV32
./sim_m3.sh        # + Atomics (A)           → PASS 10/10
./sim_m4.sh        # + CSRs/Traps/Privileg   → PASS 13/13
./sim_m5.sh        # + Sv32-MMU              → PASS 5/5
./sim_m6.sh        # + CLINT/PLIC            → PASS 3/3
./sim_m7.sh        # 16-Bit-SDRAM-Controller → PASS 26/26
./sim_m8.sh        # Mini-SBI (M→S + Timer)
./sim_m9.sh        # integrierter SoC-Top    → PASS 11/11
./sim_m9b2.sh      # 32-Bit-SDRAM im SoC     → PASS 11/11
./sim_m9b4.sh      # SBI + S-Mode unter MMU  → PASS 3/3
./sim_sbi_linux.sh # Linux-taugliche SBI     → PASS 8/8
```
Plus the extensions:
```bash
./sim_can.sh       # CANopen-Slave           → PASS 5/5
./sim_periph.sh    # PWM/SPI/I2C/I2S          → PASS 4/4 + TB 3/3
```

If all are green, the core is functionally correct – **before** a single
bitstream has been built.

## S3.3 What a Simulation Run Does

```mermaid
graph LR
  C["test_*.c<br/>Test program"] -->|riscv-none-elf-gcc| H["firmware.hex"]
  V["rv32ima_*_core.v<br/>+ tb_*.v"] -->|iverilog| S["Sim program"]
  H --> S
  S -->|vvp| O["UART output:<br/>PASS n/n"]
```

The test program runs **on the simulated core** and compares every result
with the expected one. "PASS 10/10" means: ten checks, all passed. "FAIL#7"
immediately shows which case is stuck.

## S3.4 Looking Deeper: Waveforms

If you want to *see* what happens inside the core, generate a waveform file. Many
testbenches can write a VCD with `$dumpfile`/`$dumpvars`; open it with
`gtkwave` (in the oss-cad-suite) or in the simulator tab of the IDE. This lets you
follow the program counter, the bus, and every register **clock by clock** – just like in the
traces from [Deep Dive V1](V1-datenpfad-detail.md).

## S3.5 Finding a Bug Yourself (Example Methodology)

Suppose `sim_m3.sh` reports "FAIL#5". Procedure:
1. Check in the test program (`test_atomic.c`) what check 5 tests (e.g.
   `amoor`).
2. In the simulation, print the signals involved (`$display`) or view them as a
   waveform.
3. Locate the bug in the core (`rv32ima_core.v`) (e.g. a wrong connection in
   `amo_compute`).
4. Fix it, simulate again, until "PASS".

This **test-driven** way of working is the common thread through the whole project.

## S3.6 In the IDE Instead of the Command Line

The same works in the IDE: SoC = "custom RISC-V", firmware = the respective
test program, then **▶ Simulate**. The IDE shows the UART output (the "PASS
n/n") and the waveforms in the simulator tab. The scripts only show *what* the IDE
invokes in the process.

## S3.7 Summary

- The custom core is simulated **milestone by milestone** (`sim_m2` …
  `sim_sbi_linux`, plus `sim_can`/`sim_periph`).
- Each run prints **PASS n/n** – the proof that the building block is correct.
- One run = test program (C) on the simulated core, compared against the
  expectations.
- **Waveforms** (VCD + gtkwave / IDE) show everything clock by clock.
- **Simulate first, then build** – never continue on an untested foundation.

---

*Continue with [S4 – From the Core to a Bitstream on the Board](S4-bitstream-board.md).*
