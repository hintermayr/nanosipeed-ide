# C2 – Extended Error Catalog: Traps from Practice

Appendix C collected the first wave of stumbling blocks. This extended catalog
**supplements** it: it sharpens the old entries with the details that became visible on
second look (exact registers, exact states, exact numbers), and it
takes in the **newer traps** – above all those from the peripheral models, the
serial chain and the Linux build, which only appeared as the SoC was expanded.

> **How to read each row:** **Symptom** → what you see. **Cause** → why it
> happens. **Solution** → what really helped. Every trap here is documented in the code or
> docs of this project; nothing is contrived. Where useful, a chapter reference is given.
>
> Legend of the symbols: ⚠️ real trap we ran into · 💡 background/why ·
> 🔧 concrete manipulation.

The groups follow the project's path from the bottom up: from **FPGA and clock**
through the **peripheral models** and **bare-metal C** to the **Linux build**, the
**board handling** and finally the **honestly open points**.

---

## 1. FPGA, Synthesis and Clock

This group decides whether the design **fits** at all and whether the chip
computes **reliably**. All three traps occurred for real while building `soc_linux_top32`
and `soc_sdram_board`.

| ⚠️ Symptom | 💡 Cause | 🔧 Solution |
|---|---|---|
| nextpnr reports **LUT4 149 %** (after the first fix attempt even 151 %); the design does not fit into the GW2A. | The boot RAM sat with a **conditional** read port in the big bus always block. From that, synthesis recognizes no block-RAM pattern and builds the 32,768 words from **LUTs** instead of BSRAM. | Pull the RAM into its **own** always block and register the read port **unconditionally** every clock: `bram_do <= bram[bram_widx];`. Then Gowin infers BSRAM. ([V7](V7-soc-bus-detail.md), [Ch. 14](14-soc-top.md), [K6](K6-code-sdram32.md)) |
| `gowin_pack`/placement aborts: **VCO = 432 MHz not in range 500–1250 MHz**. | With 27 MHz and `ODIV_SEL=16` the rPLL VCO sits at **432 MHz** – below the lower limit of the oscillator. | Raise `ODIV_SEL` from **16 to 32**: `VCO = 27 × 32 = 864 MHz`, in the middle of the valid band. The **output clock stays 27 MHz**. ([V9](V9-pll-takt-detail.md)) |
| Desired clock **60 MHz** never stable; timing report stays red, computation errors. | According to nextpnr, the **multi-cycle** RV32 core only reaches **f_max ≈ 38 MHz**. 60 MHz is far above – the critical path does not hold the edge. | Clock the board **deliberately at 27 MHz** (clearly below 38 MHz). The report then shows `PASS at 27.00 MHz`. ([G5](G5-pipelining-timing.md), [V9](V9-pll-takt-detail.md)) |

### 1.1 In Detail: the BSRAM Read Port

Block RAM in the FPGA has a **clocked** read port that cannot be switched off.
If you write the Verilog code so that this read port is *always* registered –
without an `if` condition in front of it – you hit exactly the pattern that
synthesis maps to BSRAM. This is how it appears in `soc_linux_top32`:

```verilog
// Boot BRAM (own block with unconditional registered read port -> BSRAM)
reg [31:0] bram [0:BRAM_WORDS-1];
reg  [31:0] bram_do;
always @(posedge clk) begin
    if (sel_ram && is_write) begin
        if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
        // ... further byte lanes ...
    end
    bram_do <= bram[bram_widx];   // unconditional, every clock
end
```

The decisive part is the **last line outside any condition**: any `if` before it
forces synthesis back into logic (LUT RAM) and blows up the utilization. Writing
may be conditional, reading may not.

### 1.2 In Detail: VCO versus Output Clock

An rPLL has two clocks that you have to keep apart: the **internal VCO** and
the **output clock**. The VCO must oscillate in the band **500–1250 MHz**; the output
is divided down from it. With `ODIV_SEL=16` the VCO lands at 432 MHz – a valid-
*looking* output clock, but an **invalid VCO**. Only `ODIV_SEL=32` brings the
VCO to 864 MHz:

```verilog
rPLL #(
    .FCLKIN("27"),
    .IDIV_SEL(0),       // /1
    .FBDIV_SEL(0),      // x1  -> CLKOUT = 27 MHz
    .ODIV_SEL(32),      // VCO = 27*32 = 864 MHz (gueltig: 500-1250 MHz)
    // ...
) u_pll ( .CLKIN(clk27), .CLKFB(1'b0), /* ... */ );
```

> 🔧 **Clock rule of thumb:** first read `f_max` from the report, **then** choose the board clock
> *below* it – never the other way round. And: a PLL output clock can be valid
> even though the **internal VCO** is not; always check **both**.

---

## 2. Peripheral Simulation Models

The behavioral models (`sd_model_multi.v`, `w5500_model.v`, `i2c_slave_model.v`)
are meant to *recreate* the real hardware. Each of these traps arose because the
model interpreted the protocol differently from the firmware at **one** point –
and the testbench run then went wrong without looking "broken".

| ⚠️ Symptom | 💡 Cause | 🔧 Solution |
|---|---|---|
| SD CMD17 test **always reads the same wrong block** (e.g. block 255), FAT parsing fails. | The SD model took the block number from the **wrong bytes** of the 6-byte command frame – from the trailing CRC byte instead of the payload. | Assemble `cmd_arg` from **command bytes 1..4**, **not** from the CRC. ([K8](K8-code-sd-fat.md), [S9](S9-eigene-peripherie-sim.md)) |
| The TCP test fails: the firmware sets the socket to LISTEN, but **never** sees the LISTEN state. | The W5500 model switched to `SR_ESTABLISHED` **too fast** after `CR_LISTEN`. The firmware polls `Sn_SR` and misses the short LISTEN window. | **Only trigger the connection once the host has read LISTEN**: an `arm_connect` flag couples the state change to the firmware. ([K9](K9-code-ethernet.md), [S9](S9-eigene-peripherie-sim.md)) |
| I2C slave model **ACKs one bit too early/late**; write data shifts, address detection wobbles. | The ACK clock (the 9th SCL) was treated like a **data bit** – a classic **off-by-one** in the FSM. | Insert a **dedicated state `st=7`** that *skips* the ACK clock without reading in a bit. ([K7](K7-code-periph.md)) |
| UART echo eats characters: with fast sending, bytes do not arrive (SoC **and** MicroPython REPL). | The UART had **no RX FIFO**. While the CPU echoes a character (TX ~87 µs), a newly arriving RX character runs into the void. | Put a **16-deep RX FIFO** in front of the CPU read port, decoupling reception and echo. ([K11](K11-code-uart.md), [S6.6](S6-micropython.md)) |

### 2.1 In Detail: SD – the CRC Is Not the Argument

An SD command over SPI is 6 bytes long: 1 command byte, 4 argument bytes, 1
CRC byte. If you accidentally read the block number from the last byte (CRC),
you get reproducible nonsense – often the same "block" over and over. The model
therefore explicitly takes the middle four bytes:

```verilog
cmd_idx = cmdb[0] & 8'h3F;
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};   // Arg = byte 1..4, NOT the CRC!
```

CMD17 (read) and CMD24 (write) then address `cardmem[(cmd_arg*512)+k]` correctly.

### 2.2 In Detail: W5500 – the Race Against the Firmware

The W5500 bug was **not a crash** but a **timing race**: the
model was faster than the real world and reported the connection before the
firmware could even read the LISTEN state. The solution ties the
state change to an **observable action of the firmware** – reading
`Sn_SR` during LISTEN:

```verilog
// In the control-byte branch, when reading:
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN)
    arm_connect <= 1'b1;   // host reads Sn_SR during LISTEN -> trigger connection
// ...
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
// only afterwards conn_cnt counts up to SR_ESTAB
```

This way the LISTEN → ESTABLISHED transition is **deterministically tied to the firmware flow**
instead of a free-running counter.

### 2.3 In Detail: I2C – the ACK Clock Is Not a Data Bit

I2C transmits 8 data bits per byte and a 9th clock for the ACK. If the FSM treats
the ACK clock like a data bit, everything shifts by one. The model solves this
with a **dedicated state `st=7`** that skips exactly this one clock:

```verilog
// states: 0=idle,1=addr,2=ack_addr,3=wdata,4=ack_w,5=rdata,6=ack_r,7=skip ACK clock
// after a recognized address (negedge scl):
else begin st<=7; bitc<=0; end         // 7 = skip ACK clock
// at the next posedge scl:
7: begin st<=3; bitc<=0; end           // only now into the data bits
```

### 2.4 In Detail: the RX FIFO – One Fix, Three Symptoms

A UART without a buffer cannot reliably send and receive at the same time.
A small FIFO in front of the CPU read port decouples the two; it is
filled (incoming byte) and emptied (CPU read) in the same clock:

```verilog
// 16-deep RX FIFO: decouples reception from CPU reading (echo otherwise blocks RX)
reg [7:0] rxfifo[0:15];
reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
// fill and drain, possibly at the same time:
if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
```

> 💡 **The common lesson of the models:** a behavioral model must not play the protocol
> only "roughly". Exactly the **micro-timing details** – which byte counts, when a state
> changes, which clock is ACK – decide whether the firmware works in the model *and later on real hardware*. A
> model that is too generous hides firmware bugs, one that is too strict invents some.

---

## 3. Bare-Metal C and Startup Code

Without an operating system and without libc, rules apply that you never see under Linux.
These traps reliably cost the most search time, because the error often **does not**
appear where the cause sits.

| ⚠️ Symptom | 💡 Cause | 🔧 Solution |
|---|---|---|
| Global variables show `x` in the sim; on the board they contain random values, the program seems erratic. | `.bss` (uninitialized globals) is **not** in `firmware.hex` – only loaded sections are in it. | **Explicitly zero** between `_sbss` and `_ebss` in the **startup code** before `main()` runs. ([G8](G8-compiler-linker.md)) |
| Linker fails with `undefined reference to '__divsi3'`/`__udivsi3`/`__umodsi3` – or a `/` runs into a trap at runtime. | The core is **pure RV32I** (`ENABLE_MUL(0), ENABLE_DIV(0)`), built with `-march=rv32i` and **`-nostdlib`** – no HW division and, because `-nostdlib` also leaves out **libgcc**, no software replacement routines. | **Avoid** division/modulo on runtime values; alternatively build for an **M core** or link libgcc in deliberately. ([K12](K12-code-minikernel.md), [G2](G2-rechnen-alu.md)) |
| A register macro is suddenly treated as a **function-like macro**; the preprocessor complains about a "parameter list". | The **space** between macro name and `(` is missing: `#define REG(*(volatile...))` turns `(...)` into the parameter list. | Put a **space** between name and parenthesis: `#define X (*(...))`. ([15-bare-metal](15-bare-metal.md)) |

### 3.1 In Detail: Division without libgcc

Because the SoC switches off the M extension **and** `-nostdlib` leaves out the helper library
libgcc, even the software replacement routines are missing. Any `/` or `%` on
runtime values would make the linker fail with "undefined reference" – or,
worse, run into a trap at runtime. The mini kernel therefore avoids division
**everywhere**:

- In the scheduler it says `if (cur >= ntasks) cur = 0;` instead of `cur % ntasks`.
- Decimal output uses repeated **subtraction** instead of `v/10` and `v%10`.

### 3.2 In Detail: the One Space

The project lives off **object-like** macros of the form `#define X (*(volatile unsigned*)ADDR)`
– and a few deliberate **function-like** macros such as `#define CSRW(csr,v) ...`. The
only syntactic difference is the space before the parenthesis: if the `(`
sits directly at the name, the preprocessor interprets the content as a parameter list. For
an object-like macro that is wrong and leads to crooked expansions.

> 🔧 **Rule of thumb `.bss`:** everything that is not in the `.hex`/`.bin` is **undefined**
> at startup. Page tables, buffers, counters – zero them in the startup code or
> set them explicitly in `main()`. (See also the MMU page-table entry in Appendix C.)

---

## 4. Building the Linux Kernel

The kernel is not a bare-metal program; its build system makes its own
assumptions. These traps are also condensed in the troubleshooting matrix
of [S8](S8-linux-build-make-detail.md); here with cause and countermeasure.

| ⚠️ Symptom | 💡 Cause | 🔧 Solution |
|---|---|---|
| Kernel build aborts in the **vDSO** step (`__vdso_*` undeclared / link error). | It was built with the **bare-metal** compiler `riscv-none-elf-gcc`; that cannot produce the vDSO. | Build the kernel with the **Linux toolchain** `riscv64-linux-gnu-gcc` – even for the 32-bit kernel. ([S8.3](S8-linux-build-make-detail.md), [Ch. 19](19-kernel-bauen.md)) |
| Kernel throws **"illegal instruction"** very early; `objdump` shows `c.` instructions. | `CONFIG_RISCV_ISA_C=y` – the kernel contains **compressed** instructions that our core does not know. | Set `# CONFIG_RISCV_ISA_C is not set` **and** `CONFIG_NONPORTABLE=y`. ([S8.4](S8-linux-build-make-detail.md), [Ch. 19](19-kernel-bauen.md)) |
| `RISCV_ISA_C` **cannot be switched off** – after `olddefconfig` it is `y` again. | `CONFIG_EFI` internally does `select RISCV_ISA_C` and pulls C back in. | **Switch off `CONFIG_EFI`** (`# CONFIG_EFI is not set`). Only then does `RISCV_ISA_C=n` stay. ([S8.4](S8-linux-build-make-detail.md)) |
| `arch/riscv/boot/Image` is **~21 MB**, although the content is only ~4.5 MB. | `CONFIG_STRICT_KERNEL_RWX=y` aligns sections to **4 MB boundaries**; the raw image fills the gaps with **zero padding**. | `# CONFIG_STRICT_KERNEL_RWX is not set` (and `RELOCATABLE` off) → image **~4–5 MB**. ([S8.7](S8-linux-build-make-detail.md), [Ch. 19](19-kernel-bauen.md)) |
| Kernel dies **before the first output**, right after the jump into the image. | The image was **not loaded 4 MB aligned**; `setup_vm` (Sv32, PMD_SIZE) requires that and otherwise triggers a `BUG_ON`. | Load the image at a **4 MB boundary**; we use `0x80000000` (start of SDRAM). ([S8.7](S8-linux-build-make-detail.md)) |

### 4.1 In Detail: the Four Deliberate Config Deviations

These switches stand as lines in `kernel-fragment.config` and are laid on top of
`rv32_defconfig` via `merge_config.sh` – **not** by `menuconfig` clicks.
Every deviation is thereby documented and versionable:

```
CONFIG_NONPORTABLE=y
# CONFIG_RISCV_ISA_C is not set     # no compressed -> our core does not have the C extension
# CONFIG_EFI is not set             # EFI pulls RISCV_ISA_C back in -> off
# CONFIG_STRICT_KERNEL_RWX is not set  # otherwise 4 MB alignment -> 21 MB image
```

The causal chains are: `EFI=y` → `select RISCV_ISA_C` → kernel with `c.` instructions →
**illegal instruction** at boot; and `STRICT_RWX=y` → 4 MB alignment → **21 MB image**
above the SDRAM budget.

### 4.2 In Detail: `fence.i` / Zifencei – the Trap That Was *Not* One

In RISC-V, `fence.i` (extension **Zifencei**) synchronizes the instruction and
data views after writing code. You expect to need it. Because our
SoC has **no instruction cache**, the instruction view is always current – the
SBI firmware needs **no `fence.i`/Zifencei** and deliberately omits the instruction.
An instructive example of how a missing extension can be perfectly correct
when the hardware never creates the need for it.
([G9](G9-speicherhierarchie-cache.md), [Ch. 16](16-sbi-firmware.md))

---

## 5. Board Handling and the Serial Chain

Errors that have nothing to do with logic but with the **physical
interplay** of PC, USB and board. They cost particularly much time because the
code is perfectly fine.

| ⚠️ Symptom | 💡 Cause | 🔧 Solution |
|---|---|---|
| "Nothing happens": either the bitstream does not load, or the console stays mute – depending on the port you hit. | The board announces itself with **two** serial devices: **`ttyUSB0` = JTAG (flashing)** and **`ttyUSB1` = UART console** (115200 8N1). | Burn it in: **"ttyUSB0 = flashing, ttyUSB1 = console"**. Console e.g. `picocom -b 115200 /dev/ttyUSB1`. ([01b-board-detail](01b-board-detail.md), [S1](S1-werkzeuge-ide.md)) |
| Kernel/program arrives **corrupt** after upload and faults – although the transfer "ran through". | The firmware **sends while receiving** (progress dots, echo); that blocks TX, and without an RX FIFO the UART swallows incoming bytes. | **Send nothing** during `recv()` / the upload; only acknowledge after complete reception. ([V8](V8-boot-vorgang-detail.md), [Ch. 17](17-boot-chain.md)) |

### 5.1 In Detail: a UART Problem with Three Faces

"Echo blocks RX" (MicroPython, S6.6), "sending in `recv()`" (boot chain) and
"no RX FIFO" (SoC, group 2) are **three faces of the same problem**: a UART
without a buffer cannot reliably send and receive at the same time. The clean
solution is the RX FIFO; the workaround is discipline (stay silent while receiving, type
slowly). If you know all three places, you recognize the pattern immediately next time.

---

## 6. Honestly Open Points

An error catalog that shows only solved cases lies. These points are **known
and not conclusively solved** – important for anyone who rebuilds and should not
"doubt themselves" at the same spot.

| ⚠️ Symptom | 💡 State of the diagnosis | 🔧 Next step |
|---|---|---|
| Linux kernel stays **silent after the MMU setup** – no more console output. | The SBI diagnostic probe traced the fault from the early `relocate_enable_mmu` (0x98) into **`setup_vm`** (~3.7 MB into the kernel), where a **`BUG_ON`** sits (`mcause=3`, `mepc=0x8059081C`, `setup_vm +0x78`). | Check `relocate_enable_mmu` and the satp switch in the MMU trampoline; vary load address/alignment. ([Ch. 21](21-debugging-ausblick.md)) |
| MicroPython **REPL evaluations** are partly **unreliable**: with fast input characters get lost, lines are mangled. | The same UART-without-FIFO cause; the REPL echoes every character (TX ~87 µs) and loses incoming RX bytes in the process. | Workaround: **type slowly**. Proper solution: the **16-byte RX FIFO** in the SoC. ([S6.6](S6-micropython.md)) |

### 6.1 In Detail: from "Silent" to "Nameable"

The SBI diagnostic probe is itself the most valuable tool to come out of these failures.
With `medeleg=0` the M-mode firmware catches **every** trap and translates
`mepc`/`mcause` via `System.map` into a nameable function name:

```
[M-TRAP] mcause=0x00000003  mepc=0x8059081C  →  setup_vm +0x78  (BUG_ON)
```

This turns "the kernel is silent" into a precise "`setup_vm` +0x78, BUG_ON" – a
silent error becomes a speaking one. That `head.S`, the MMU trampoline and the SBI console work up to
this point is a **reliable intermediate result**, not a
failure.

---

## Cross-Reference

This catalog supplements **[Appendix C – Error Catalog (All the Traps)](C-fehlerkatalog.md)**.
Topics that are already covered in detail there (SDRAM reads only 0 due to
`ioreg_in_iob`, missing `.cst` semicolon, AMO timing, SDRAM read→read deadlock,
timer `mtimecmp`, stack/linker RAM size, missing `volatile`,
the "no SENDKERNEL" race) are **not** repeated here.

*Back to the [table of contents](00-index.md).*
