# T3 – The Processor Architecture: RISC-V Core, SoC and How It All Is Built

Before we attach an NPU to the processor in [T4](T4-npu-hardware.md), it has to be clear
**what** we are attaching it to. This chapter explains the home-built processor in great
detail: the instruction-set architecture, the microarchitecture (how the core ticks
internally), the SoC around it and – very importantly – **how Verilog text becomes real logic
in the FPGA**. It is the condensed essence of Volumes 1–3, as far as it concerns the NPU, with
all the background in one place.

## T3.1 – What kind of processor is this?

The core is an **RV32IMA + Zicsr** with an **Sv32 MMU** and three privilege levels (M/S/U) –
in other words a fully grown, **Linux-capable** 32-bit RISC-V processor, built entirely from
scratch in Verilog. Decoded:

| Abbreviation | Meaning | What it gives you |
|---|---|---|
| **RV32I** | 32-bit base integer ISA | load/store, arithmetic, jumps, branches |
| **M** | Multiply/Divide | `MUL/MULH/DIV/REM…` – without it there is no `int*int` in hardware |
| **A** | Atomic | `LR/SC`, `AMO…` – the basis for locks (SMP/kernel synchronization) |
| **Zicsr** | Control & Status Registers | `csrr/csrw…` – timers, traps, mode switching |
| **Sv32** | Virtual memory (two-level) | page tables, 4 KiB pages + 4 MiB superpages – **mandatory for Linux** |
| **M/S/U** | Machine/Supervisor/User | SBI in M-mode, kernel in S-mode, programs in U-mode |

The core comes in **two variants** that speak the exact same ISA, bit for bit:

- **`rv32ima_mmu_core.v`** – the **multi-cycle reference core** (every instruction takes
  several clock cycles, a state machine). Compact, robust, boots Linux; ~68 MHz. It is the
  heart of the NPU monitor board from [T6](T6-modell-aufs-board.md).
- **`rv32ima_mmu_pipe.v`** – the **5-stage pipeline core** (an assembly line, ideally one
  instruction per clock cycle). Higher throughput, but more involved; with the forwarding from
  Volume 3 (chapter S15) ~1 instruction/clock cycle at the cost of peak clock speed.

For the NPU the difference does not matter – it hangs off the bus as an MMIO device and sees
both cores identically. We explain both because they show the two classic ways of building a
CPU.

## T3.2 – The instruction-set architecture (the programming model)

The ISA is the **contract** between software and hardware: 32 registers, fixed instruction
formats, a defined effect for every instruction.

- **32 registers** `x0…x31`, each 32 bits. `x0` is hard-wired to 0. In addition the **program
  counter** `pc`. The calling convention (ABI) gives them names: `ra` (return address), `sp`
  (stack), `gp` (globals), `a0…a7` (arguments), `t0…` (temporary), `s0…` (saved).
- **Fixed 32-bit instructions** in a handful of formats (R/I/S/B/U/J). Example `add x3, x1, x2`:
  7 bits opcode, 5 bits each for `rd/rs1/rs2`, 3+7 bits function select. Because the source and
  destination registers always sit at the same bit positions, **decoding** can pull them out
  immediately – that is exploited by the pipeline (T3.3).
- **M extension:** `MUL` takes the lower 32 bits of the 64-bit product, `MULH*` the upper ones;
  `DIV/REM` including the special cases (division by 0 → −1 or the dividend; signed overflow
  `INT_MIN/−1`). In the core `MUL` is a combinational 32×32 (mapped onto a DSP, 1 stall cycle),
  `DIV` a 2-phase divider over ~32 clock cycles.
- **A extension:** `LR.W`/`SC.W` (set/check a reservation) and `AMO…` (atomic
  read-modify-write) as a small state machine in the MEM stage.
- **Zicsr + traps:** CSRs such as `mstatus`, `mtvec`, `mepc`, `mcause`, `satp`. An exception
  (illegal instruction, misalignment, page fault, `ecall`) or an interrupt (timer/software/
  external) jumps in a controlled way into a handler and returns via `mret`/`sret`. **Precise**
  exceptions: the core identifies the exact offending instruction – indispensable for a
  kernel.
- **Sv32 MMU:** a virtual 32-bit address is translated via a **two-level page table** (anchored
  by `satp`) into a physical one; a **TLB** caches the most recent translations. Only this
  makes separate address spaces – and thus real Linux – possible.

## T3.3 – Microarchitecture: how the core computes internally

The ISA says *what*, the microarchitecture *how*. The pipeline core processes instructions like
an **assembly line** in five stages:

```mermaid
flowchart LR
  IF["IF - Instruction Fetch<br/>fetch instruction from memory,<br/>pc+4, iTLB/fetch translation"]
  ID["ID - Decode<br/>pull fields, read registers,<br/>build immediates"]
  EX["EX - Execute<br/>ALU / branch / MUL-Div /<br/>address + dTLB translation"]
  MEM["MEM - Memory<br/>load/store, AMO-FSM"]
  WB["WB - Write-Back<br/>result into register"]
  IF --> ID --> EX --> MEM --> WB
```

In the ideal case **five instructions are in flight simultaneously** (one per stage) → one
result per clock cycle. The pitfalls are the **hazards**:

- **Data hazard:** instruction B needs a result that A has not yet written back.
  The fix is either an **interlock** (B waits, a "bubble") or **forwarding** (the result is fed
  directly from a later stage to the ALU). Volume 3/S15 measures and builds exactly
  that – with the honest finding that forwarding lowers CPI but costs clock speed.
- **Control hazard:** a taken branch invalidates instructions already fetched → they are
  discarded ("flush").
- **Multi-cycle units:** `MUL/DIV` (state `ex_stall`) and `AMO` (state `mem_stall`)
  stall the pipeline until they are done.

The **multi-cycle core** does without the assembly line: a state machine executes each
instruction in several clearly separated cycles (fetch → decode → execute → …). That is simpler
and here even reaches a higher peak clock speed, but needs more cycles per instruction.

One detail that matters for the NPU: **load and store accesses** run to the outside over a
unified **valid/ready** interface. The NPU later hangs off exactly this interface – for the
core an NPU register is just a special memory address.

## T3.4 – The SoC: what sits around the core

A bare core can do nothing; it needs memory and peripherals. The whole thing is called an
**SoC** (system-on-chip). Our SoC hangs everything off **one** memory bus and decides via
**address decoding** which device is meant:

| Address range | Device | Purpose |
|---|---|---|
| `0x0000_0000 … end of BRAM` | boot BRAM | on-chip RAM: SBI/boot firmware |
| `0x0200_0xxx / 0x0200_1xxx` | UART / UART2 | serial consoles |
| `0x0200_4xxx` | SD card | mass storage (kernel/rootfs) |
| `0x0200_8xxx` | HDMI console + PS/2 | screen/keyboard |
| `0x0200_9xxx` | co-processor | second small core (mailbox) |
| `0x0200_Axxx … Dxxx` | WS2812 / 1-Wire / Quad / IR | small peripherals |
| **`0x0200_Exxx`** | **INT8 NPU** | **our accelerator** ([T4](T4-npu-hardware.md)) |
| `0x0201_xxxx` | CLINT | machine timer + software IRQ |
| `0x0C00_0000` | PLIC | external interrupts |
| `0x8000_0000 …` | SDRAM (8 MiB) | Linux working memory |

Two things are central to understanding it:

- **L1 cache + SDRAM bridge.** The 8 MiB SDRAM in the GW2AR is slow (~36 MHz) and lives in
  its **own clock domain**. Between the core (faster clock) and the SDRAM sits a
  write-through **L1 cache** and a **CDC bridge** (clock-domain crossing) so that both
  worlds work together safely (Volume 3/S14).
- **Clock domains & PLL.** From the single 27 MHz crystal an **rPLL** generates the CPU clock
  (e.g. 43.875 or 48 MHz); the SDRAM runs at 36 MHz. The CLINT `mtime` ticks in the
  CPU domain – which is why the device tree has to know exactly this frequency as its
  `timebase` (one of the traps learned the hard way).

The NPU fits into this pattern seamlessly: an `is_npu` decoder, one instance, one
entry in the read multiplexer – done. Exactly the way we wire it up in [T4](T4-npu-hardware.md).

## T3.5 – How it is built physically: from Verilog to gates

Now the part that is rarely explained: **how does Verilog become real hardware?** An
FPGA (field-programmable gate array) is a chip full of **configurable** building blocks that
you wire up with a bitstream. In the Gowin **GW2AR-LV18QN88C8/I7** (on the Tang Nano 20K) those
are:

- **~20,736 LUT4** – "look-up tables" with 4 inputs: each can be *any* logic
  function of 4 bits (a 16-entry truth table). LUTs are the FPGA's universal
  gates.
- **~15,552 DFF** – D flip-flops: the 1-bit memories that form registers and pipeline stages.
- **46 BSRAM blocks** (~103 KiB) – small, fast on-chip RAMs (our BRAM, caches,
  the NPU scratchpads).
- **DSP blocks** (`MULT9X9/18X18/36X36`, `ALU54D`) – hard-wired, fast
  multipliers. **This is exactly where the NPU computes its dot product** – not in expensive LUTs.
- **rPLLs** for clock generation, plus the embedded 8 MiB SDRAM.
- Also on the board: the **BL616** debug MCU (USB↔JTAG/UART) and the 27 MHz crystal.

The path from text to a glowing board has two parallel strands – **logic** and
**firmware** – which come together at the end:

```mermaid
flowchart TB
  subgraph HW["Logic strand (the hardware)"]
    V["Verilog (.v)<br/>core + SoC + NPU"]
    Y["yosys synth_gowin<br/>RTL -> LUT4/DFF/BSRAM/DSP (netlist .json)"]
    N["nextpnr-himbaechel<br/>place & route onto real cells<br/>(.cst = pin mapping, timing)"]
    G["gowin_pack<br/>-> bitstream .fs"]
    V --> Y --> N --> G
  end
  subgraph FW["Firmware strand (the software in BRAM)"]
    C["C / assembler"]
    GCC["riscv-none-elf-gcc<br/>-march=rv32im..."]
    HEX["objcopy + bin2hex.py<br/>-> firmware.hex"]
    C --> GCC --> HEX
  end
  HEX -->|"$readmemh initializes the BRAM"| Y
  G --> L["openFPGALoader -b tangnano20k<br/>-> SRAM (volatile) or SPI flash"]
  L --> BOARD["Tang Nano 20K running"]
```

- **Synthesis (yosys):** translates the Verilog behavior into a **netlist** of
  concrete FPGA primitives – `a*b` becomes a DSP multiplier, an array becomes a
  BSRAM, logic becomes LUTs, registers become DFFs.
- **Place & route (nextpnr):** finds a **physical place** in the chip for every cell and
  **wires** them up; the `.cst` file nails top-level signals to real **pins** (clock, UART,
  LEDs). This is also where the **Fmax** falls out: the longest combinational path (the "critical
  path") determines how fast the clock may run (Fmax = 1 / path delay).
- **gowin_pack:** pours the result into the **bitstream** `.fs`.
- **Firmware in parallel:** C/assembler → `riscv-none-elf-gcc` → `.elf` → `objcopy` raw →
  `bin2hex.py` → `firmware.hex`. This hex initializes the boot BRAM already at synthesis time via
  `$readmemh` – so the CPU starts with ready-made firmware in memory.
- **Flashing:** `openFPGALoader -b tangnano20k build.fs` (volatile into SRAM) or with `-f`
  permanently into SPI flash. After that the home-built computer runs on real silicon.

> **Simulation vs. synthesis.** Development happens with **iverilog** (`-g2012`) + testbenches –
> that checks the function on the PC in seconds, before the minutes-long synthesis runs. The same
> `.v` files go through both paths; the co-simulation in [T5](T5-npu-treiber-cosim.md)
> uses exactly this to check the NPU bit for bit against TensorFlow Lite.

## T3.6 – And here is where the NPU comes in

With that the stage is set. The processor is a Linux-capable RV32IMA core; the SoC
hangs peripherals off a bus; the NPU is – from the core's point of view – just **one more
MMIO device at `0x0200_E000`**, whose registers you write and read out. What is inside this
device (DSP MAC, requantization, scratchpads) and why it fits exactly the INT8 math
from [T2](T2-tflite-int8-quantisierung.md) is built up in the next chapter.

## T3.7 – The instruction formats in detail

RISC-V has only a handful of fixed 32-bit formats. Because `rd`, `rs1`, `rs2` always sit at
the same bit positions, the decode stage can pull them out *before* it is settled which
instruction it even is – that makes the decoder fast and small:

```
 31        25 24   20 19   15 14 12 11    7 6      0
 ┌──────────┬───────┬───────┬─────┬───────┬────────┐
 │  funct7  │  rs2  │  rs1  │ fn3 │  rd   │ opcode │  R-Typ  (add, sub, and, mul…)
 ├──────────┴───────┼───────┼─────┼───────┼────────┤
 │   imm[11:0]      │  rs1  │ fn3 │  rd   │ opcode │  I-Typ  (addi, lw, jalr…)
 ├──────────┬───────┼───────┼─────┼───────┼────────┤
 │ imm[11:5]│  rs2  │  rs1  │ fn3 │imm[4:0]│ opcode│  S-Typ  (sw, sh, sb)
 ├──────────┴───────┴───────┴─────┴───────┴────────┤
 │          imm[31:12]       │  rd   │ opcode       │  U-Typ  (lui, auipc)
 └───────────────────────────┴───────┴──────────────┘
```

B-type (branches) and J-type (jumps) are variants with chopped-up immediate bits – a
trick that simplifies the wiring. For the NPU what matters above all is: `lw`/`sw` (I-/S-type)
are the instructions with which the core reads and writes the NPU registers.

## T3.8 – Traps and CSRs: how the kernel gains control

Every exception (illegal instruction, page fault, `ecall`) and every interrupt runs over the same
mechanism:

```mermaid
flowchart LR
  RUN["Program running (U/S-mode)"] -->|"Exception/IRQ"| TRAP
  TRAP["Hardware:<br/>mepc<-pc, mcause<-reason,<br/>mode->M, pc<-mtvec"] --> H["Handler (SBI/kernel)"]
  H -->|"mret / sret"| RUN
```

The CSRs involved:

| CSR | Role |
|---|---|
| `mstatus`/`sstatus` | global interrupt enable, previous mode |
| `mtvec`/`stvec` | address of the trap handler |
| `mepc`/`sepc` | return PC (where things continued) |
| `mcause`/`scause` | why the trap? (code) |
| `mtval`/`stval` | additional info (e.g. the faulting address) |
| `satp` | root of the page table (MMU) |

Because the core delivers **precise** exceptions (it knows the exact offending instruction),
the kernel can act cleanly – e.g. on a page fault load the missing page and
retry the instruction. Without precise exceptions there would be no Linux.

## T3.9 – Sv32: an address translation step by step

A virtual 32-bit address splits into two 10-bit indices and a 12-bit offset:

```
 31      22 21     12 11        0
 │ VPN[1]  │ VPN[0] │  offset   │
   10 Bit    10 Bit   12 Bit (4 KiB Seite)
```

The walk (simplified), starting from `satp` (points to the root table):

```
1. PTE1 = Speicher[ satp.ppn·4096 + VPN[1]·4 ]      // erste Ebene
   ist PTE1 ein "Blatt" (4-MiB-Superpage)? → fertig, physische Adresse zusammensetzen
2. sonst: PTE0 = Speicher[ PTE1.ppn·4096 + VPN[0]·4 ] // zweite Ebene
3. phys. Adresse = PTE0.ppn·4096 + offset
```

**Example.** `satp.ppn=0x100`, virtual address `0x0040_1234`:
```
VPN[1] = 0x001 (Bits 31..22),  VPN[0] = 0x001 (Bits 21..12),  offset = 0x234
PTE1  @ 0x100·4096 + 1·4 = 0x100004  → ppn=0x200, nicht Blatt
PTE0  @ 0x200·4096 + 1·4 = 0x200004  → ppn=0x345
phys  = 0x345·4096 + 0x234 = 0x0034_5234
```

Because this walk costs two memory accesses, the **TLB** caches the most recent translations –
and it was exactly its distribution memory (`dtlb_tag`) that with NPU+forwarding ran out of
room ([T4](T4-npu-hardware.md), T4.6).

## T3.10 – Pipeline hazards in a timing diagram

Why forwarding is necessary is shown by a timing diagram. Without forwarding `add` has to wait
for the result of `addi` (interlock = bubbles "–"):

```
Takt:        1    2    3    4    5    6
addi x1,..   IF   ID   EX   MEM  WB
add  x2,x1.. .    IF   ID   –    –    EX   ...   (x1 erst nach WB lesbar → 2 Blasen)
```

With **EX forwarding** (Volume 3/S15) the ALU result passes directly from EX to EX:

```
Takt:        1    2    3    4    5
addi x1,..   IF   ID   EX   MEM  WB
add  x2,x1.. .    IF   ID   EX   ...     (x1 aus EX vorgeleitet → keine Blase)
```

For memory accesses a bubble remains (the load result is only settled in MEM) – that is
the "load-use hazard" that even forwarding cannot fully remove. The honest measurement from
Volume 3: forwarding lowers the cycle count by ~28 %, but costs peak clock speed – a trade the
project deliberately makes in favor of CPI.

## T3.11 – The boot sequence

What happens between "power on" and "Linux prompt"?

```mermaid
flowchart TB
  P["FPGA loads bitstream<br/>(SRAM or SPI flash)"] --> B["BRAM contains boot firmware<br/>($readmemh at synthesis)"]
  B --> S["SBI/startup (M-mode)<br/>set stack, gp, trap vector"]
  S --> L["load kernel from SD<br/>into SDRAM @0x8000_0000"]
  L --> K["kernel (S-mode)<br/>MMU on, drivers, init"]
  K --> U["user space (U-mode)<br/>shell, programs, NPU via /dev/mem"]
```

Crucial: the boot firmware sits in the BRAM already **at synthesis time** via `$readmemh` – so
the CPU does not start "empty" but with runnable code. For the NPU monitor board
([T6](T6-modell-aufs-board.md)) this firmware is simply `npu_mon.c`.

## T3.12 – The build command, complete

For reproduction – how sources turn into a board bitstream (using the monitor board as the
example):

```bash
TC=~/oss-cad-suite/bin

# (A) Firmware bauen und ins BRAM-Hex wandeln
$TC/riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding \
    -nostdlib -nostartfiles -Wl,-T,link_board.ld start_main.S npu_mon.c -o npu_mon.elf
$TC/riscv-none-elf-objcopy -O binary npu_mon.elf npu_mon.bin
python3 ../01-minikernel/bin2hex.py npu_mon.bin firmware.hex

# (B) Synthese: Verilog → Netzliste
$TC/yosys -p "read_verilog -sv soc_npu_board.v rv32ima_mmu_core.v clint.v plic.v \
    uart_tx.v uart_rx.v npu_soc.v npu_mmio.v npu_mac.v npu_requant.v; \
    synth_gowin -top soc_npu_board -json soc_npu_board.json"

# (C) Place & Route: Netzliste → platzierte Zellen (mit Pin-Constraints)
$TC/nextpnr-himbaechel --json soc_npu_board.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C \
    --vopt cst=soc_core_board.cst

# (D) Bitstream packen
$TC/gowin_pack -d GW2A-18C -o soc_npu_board.fs pnr.json

# (E) Aufs Board
$TC/openFPGALoader -b tangnano20k soc_npu_board.fs
```

Five tools, five clear steps – from text files to glowing silicon. Every step
is individually checkable (the simulation with `iverilog` checks (A)+logic, before (B)–(D) take
minutes).

> 🦣 **The lesson of this chapter.** A processor is no mystery: a clearly defined
> **ISA** (the contract), a **microarchitecture** (the assembly line or the state machine
> that fulfills the contract), an **SoC** (bus + memory + peripherals) and a **toolchain**
> (yosys → nextpnr → gowin_pack) that turns Verilog into real LUTs, DFFs and DSP blocks. Whoever
> has understood that sees the NPU immediately for what it is: one more, well-placed
> cog in exactly this machine.
