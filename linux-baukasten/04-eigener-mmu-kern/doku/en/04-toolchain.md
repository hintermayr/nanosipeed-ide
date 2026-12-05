# Chapter 4 – The open-source FPGA toolchain

Verilog alone does nothing. It needs tools that turn it into (a) a simulation
and (b) a bitstream for the real FPGA, as well as tools that translate our
C firmware into machine code for the RISC-V. This chapter introduces the
complete toolchain – all **open and free**.

## 4.1 Overview: two worlds

```
   HARDWARE-Welt (Verilog → FPGA)        SOFTWARE-Welt (C → RISC-V)
   ────────────────────────────          ─────────────────────────
   iverilog + vvp   (Simulation)         riscv-none-elf-gcc (Firmware,
   yosys            (Synthese)                              bare-metal)
   nextpnr-himbaechel (Place&Route)      riscv64-linux-gnu-gcc (Kernel)
   gowin_pack/apicula (Bitstream)        objcopy, bin2hex (Formate)
   openFPGALoader   (Flashen)
```

The hardware tools are bundled in the **oss-cad-suite** (from YosysHQ).
Unpack once, set `PATH`, done:
```bash
export PATH="$HOME/oss-cad-suite/bin:$PATH"
```

## 4.2 Simulation: iverilog + vvp

**Icarus Verilog** (`iverilog`) translates Verilog into a simulation program,
`vvp` runs it. With it we recreate our hardware **clock by clock in software**
– entirely without an FPGA.

🔧 **Practice – starting a simulation:**
```bash
iverilog -g2012 -o test.vvp tb_m8.v rv32ima_mmu_core.v clint.v
vvp test.vvp
```
`-g2012` selects the Verilog-2012 standard. The testbench (`tb_m8.v`) and
all modules it needs are specified.

💡 **Background – why simulation is indispensable.** A bug on the board
is barely visible: you only see that "it doesn't work". In the simulation, by contrast,
you can observe **every signal at every point in time**, print values with `$display`,
and – crucially – start a new attempt in seconds. Practically
the entire project was developed in simulation and only then brought
onto the board.

## 4.3 Self-checking tests: the "PASS n/n" principle

A building block is only finished once a **self-checking test program** confirms
it. The pattern: a small C or Verilog program runs many cases,
compares each result against the expected one and counts hits:

```c
#define CHK(c) do{ total++; if(c) pass++; else ps(" FAIL#"), pd(total); }while(0)
...
CHK(ergebnis == erwartet);
...
ps("PASS "); pd(pass); pc('/'); pd(total);   // z. B. "PASS 10/10"
```

If "PASS 10/10" stands at the end, all ten checks have passed. If "PASS 9/10"
stands with "FAIL#7", you immediately know *which* case is stuck. Every building-block chapter in
Part II names such numbers – they are the proof that the building block is correct.

Two checking strategies keep appearing:
- **Differential:** our core and a *reference processor* (PicoRV32) run
  the same program; the outputs must be equal byte for byte. (M1, M2)
- **Self-checking:** the test program knows the expected values itself and checks
  them. (M3–M9)

## 4.4 Synthesis: yosys

**Yosys** translates Verilog into a **netlist** of concrete FPGA cells
(LUT4, DFF, BSRAM, DSP). The command suited for Gowin is called `synth_gowin`:
```bash
yosys -p "read_verilog -sv *.v; synth_gowin -top soc_sdram_board -json out.json"
```
At the end yosys prints a **cell statistic** (how many LUT4, DFF, BSRAM, DSP the
design needs). There you see, for example, our multiplier as `MULT36X36` and
the 32 tristate drivers `IOBUF` for the SDRAM data bus.

## 4.5 Place & Route: nextpnr-himbaechel

**nextpnr** places every cell and routes the connections. The Gowin variant
is called **nextpnr-himbaechel** (Himbächel is the backend for Gowin). It needs:
- the device (`--device GW2AR-LV18QN88C8/I7`),
- the family (`--vopt family=GW2A-18C`),
- the **constraints file** (`--vopt cst=...`) with the pin assignment.

```bash
nextpnr-himbaechel --json out.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C --vopt cst=board.cst
```
Here the **utilization numbers** and the **fmax** are produced. nextpnr says e.g.:
`LUT4: 5986/20736 (28%)`, `BSRAM: 8/46`, `Max frequency 38 MHz`.

⚠️ **Pitfall (real).** For the embedded SDRAM you must **not** use `--vopt ioreg_in_iob`
– a known bug otherwise causes all
SDRAM reads to return 0.

## 4.6 Constraints: the pin assignment (.cst)

The constraints file connects the Verilog port names with physical pins:
```
IO_LOC "clk27" 4;                        // Takt-Eingang an Pin 4
IO_PORT "clk27" IO_TYPE=LVCMOS33;
IO_LOC "uart_tx_pin" 69;                 // UART-Sendepin
IO_LOC "led[0]" 15;                      // erste LED
```
⚠️ **Parser pitfall:** Every line **needs** a semicolon at the end, otherwise it is
silently ignored. The SDRAM, by the way, needs **no** lines here – its
pins are "magic" (see [Chapter 2](02-fpga-grundlagen.md) and [13](13-sdram.md)).

## 4.7 Bitstream: gowin_pack (apicula)

**gowin_pack** (from the **apicula** project) packs the place & route result into the
bitstream file `.fs`:
```bash
gowin_pack -d GW2A-18C -o design.fs pnr.json
```
⚠️ **Pitfall (real).** gowin_pack checks the PLL parameters: the internal VCO must
lie between **500 and 1250 MHz**. With a wrong divider it aborts. Details in
[Chapter 13/14](13-sdram.md).

## 4.8 Flashing: openFPGALoader

**openFPGALoader** loads the bitstream into the FPGA:
```bash
openFPGALoader -b tangnano20k design.fs       # ins SRAM (flüchtig, schnell)
openFPGALoader -b tangnano20k -f design.fs    # ins SPI-Flash (dauerhaft)
```
- **SRAM:** gone after power-off – ideal for experimenting.
- **SPI flash:** persists – the chip then "is" this processor, even after
  a restart.

## 4.9 The complete hardware flow in one picture

```mermaid
graph TD
  V["*.v Verilog"] --> Y[yosys synth_gowin]
  C[".cst Constraints"] --> N
  Y --> J["out.json netlist"]
  J --> N[nextpnr-himbaechel]
  N --> P["pnr.json placed"]
  P --> G[gowin_pack]
  G --> FS[".fs bitstream"]
  FS --> L[openFPGALoader]
  L --> HW[FPGA running]
```

## 4.10 The software side: RISC-V compiler

In the end our processor runs *programs* – and they have to be translated into RISC-V
machine code. For this we need two compilers:

### Bare-metal: `riscv-none-elf-gcc`
For **firmware without an operating system** (the SBI, test programs). Typical invocation:
```bash
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 \
    -ffreestanding -nostdlib -nostartfiles \
    -Wl,-T,link.ld start.S firmware.c -o firmware.elf
```
- `-march=rv32ima_zicsr` – our instruction set (without "c"!).
- `-mabi=ilp32` – 32-bit calling convention.
- `-ffreestanding -nostdlib` – no standard library, no operating system.
- `-Wl,-T,link.ld` – a **linker script** that says *where* in memory code and
  data go (see [Chapter 15](15-bare-metal.md)).

### Linux-oriented: `riscv64-linux-gnu-gcc`
For the **Linux kernel**. Why a different one? The bare-metal toolchain cannot build a
certain kernel component (the "vDSO"). The Linux compiler can.
It likewise compiles rv32. (Installation: `sudo apt install gcc-riscv64-linux-gnu`.)
More in [Chapter 19](19-kernel-bauen.md).

### Formats: ELF → bin → hex
The compiler produces an **ELF** file. For the simulation/BRAM we need
a raw memory image from it:
```bash
riscv-none-elf-objcopy -O binary firmware.elf firmware.bin   # ELF → rohe Bytes
python3 bin2hex.py firmware.bin firmware.hex                  # Bytes → Hex-Worte
```
The `.hex` file is read in by the simulation (or the synthesized BRAM) with
`$readmemh("firmware.hex", ram)` – that is how our program ends up in memory.

## 4.11 Summary

- **Two worlds:** FPGA tools (Verilog → bitstream) and RISC-V compilers
  (C → machine code).
- **Simulation** (`iverilog`/`vvp`) + **self-checking tests** ("PASS n/n") are
  the backbone of development.
- The hardware flow: **yosys** (synthesis) → **nextpnr-himbaechel** (place & route,
  delivers utilization + fmax) → **gowin_pack** (bitstream) → **openFPGALoader**
  (flashing).
- **Constraints** (`.cst`) assign ports to pins – with a mandatory semicolon, and
  the SDRAM needs none.
- Firmware is built by `riscv-none-elf-gcc` (bare-metal), the kernel by `riscv64-linux-gnu-gcc`.
- We hit several **pitfalls** (ioreg_in_iob, PLL-VCO, semicolon) for real.

Now we have the tooling. Before we build the processor, we have to understand
*what* a processor actually is – that is what the next chapter clarifies.

---

*Continue with [Chapter 5 – How a processor works](05-prozessor-grundlagen.md).*
