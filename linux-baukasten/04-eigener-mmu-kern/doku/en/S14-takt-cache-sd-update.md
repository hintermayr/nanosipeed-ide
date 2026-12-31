# S14 – Pushing the Clock Limit: the SDRAM Wall, Serial→SD Update and an L1 Cache

[Chapter 24](24-tempo-tlb-takt.md) took the core from 27 to **36 MHz** and
in doing so showed everything that hangs on the clock (SDRAM sampling phase, `INIT_WAIT`, the
`timebase-frequency` in the Device Tree). In the end Linux ran cleanly at 36 MHz all the way to the
prompt. The obvious question comes up immediately – and it is exactly what triggered this
chapter:

> The timing report says the logic could go much faster. If the FPGA has more
> to give, **can't you just clock the processor higher?**

The short answer: *a little* yes (up to 36 MHz), and then you hit a **wall
that is not in the CPU logic but in the SDRAM**. This chapter pushes the
limit systematically, explains why it sits there, and then builds two
tools that grew directly out of the experiment: a **"serial → SD"
update** (refresh the DTB/kernel without pulling the card) and an **L1
cache** (more compute at the same clock). Finally (S14.6) **we even get around
the wall** – by giving CPU and SDRAM separate clocks and putting a CDC bridge
in between; the CPU then runs at **48 MHz** (+33 %), while the SDRAM
stays at the proven 36.

## S14.1 Three things that all go by "maximum clock"

The confusion in the opening question comes from the fact that three different numbers
carry the same name. You have to keep them apart:

| Term | Value here | Where it comes from |
|---|---|---|
| **Generic fabric Fmax** | ~100–200 MHz | datasheet/general – applies to *some* simple logic design, **not** ours |
| **Fmax of *this* design** | ~62 MHz (routed `soc.clk`) | our own nextpnr report for exactly this SoC |
| **What actually runs stably with SDRAM** | **36 MHz ok, 40.5 MHz broken** | measured on the board |

The first number comes from the GW2AR datasheet and describes how fast a
*clean, short* logic design could be clocked. Our SoC is neither short
nor simple – which is why only the **second** number counts: the `Max frequency for clock 'soc.clk'`
reported by nextpnr after routing. For this build it sits
comfortably above 36 MHz. So the core's logic would have headroom.

And yet it stops at ~36 MHz. The reason is the **third** number, and it
appears in no static timing report.

## S14.2 The experiment: 33.75 → 36 → 40.5 MHz

Clocking higher on this SoC always means changing **three places at once** (otherwise
something drifts apart, see [Chapter 24](24-tempo-tlb-takt.md#243-problem-3--der-kern-läuft-mit-27-mhz)):

1. the **rPLL dividers** in the board top (`soc_sdram_sd_board.v`),
2. the **`timebase-frequency`** in the DTB (`eigenkern.dts`) – the `mtime` counter
   ticks with the system clock; if the number is wrong, the whole Linux clock runs
   wrong and timer deadlines escalate into a hang,
3. in your head, the **console baud rate** (the UART divides the system clock by
   `CON_DIV = 27`), so that you can even follow the boot.

The rPLL computes `CLKOUT = 27 MHz × (FBDIV+1)/(IDIV+1)`, and the VCO
`= CLKOUT × ODIV` must stay within the 500–1250 MHz window. From that, the tested
steps:

| Clock | IDIV / FBDIV / ODIV | VCO | Console = clock/27 | Result |
|---|---|---|---|---|
| 27 MHz    | 0 / 0 / 32 | 864 MHz | 1 000 000 Bd | Original, stable |
| 33.75 MHz | 3 / 4 / 16 | 540 MHz | 1 250 000 Bd | **stable up to login** ✅ |
| 36 MHz    | 2 / 3 / 16 | 576 MHz | 1 333 333 Bd | **stable up to login** ✅ |
| 40.5 MHz  | 1 / 2 / 16 | 648 MHz | 1 500 000 Bd | **crash** ❌ |

> 💡 **Console baud trap:** `stty` cannot set odd rates like 1 250 000 or
> 1 333 333 (`invalid argument`). To follow the boot at these
> clocks you need a tool that handles arbitrary baud rates (e.g.
> `pyserial` or `picocom`). And never reconfigure over JTAG *at the same time*
> as you listen on the UART – the FT2232H talks over it, and you read garbage.

At **33.75 and 36 MHz** Linux boots all the way to the `nanosipeed login:`
prompt and responds stably to input. At **40.5 MHz** the following
happens reproducibly:

```text
 Lade BOARD.DTB
 IMAGE       5316444 B   0x80000000
 BOARD.DTB       956 B   0x807F0000
 Pruefsumme  sum=0x4CF65100          ← Kernel noch korrekt geladen!
 Starte Linux (S-Mode)...
[M-TRAP #1] mcause=0x00000002 mepc=0x7FF004D4 mtval=0x00000000
```

`mcause = 2` is **Illegal Instruction**. Notice: the boot loader still loaded the
kernel into SDRAM with a *correct* checksum – the error only comes at the
moment the CPU begins to **execute** from the SDRAM.

### Why the wall is in the SDRAM, not in the CPU

The 62 MHz report measures *internal* FPGA paths: flip-flop → logic → flip-flop, all
on the same die, with known propagation times. The external SDRAM is an **analog**
path: after the read command, the datum needs a fixed physical time
(chip access + traces + return trip), and it must be sampled within a **narrow
time window** – here via the SDRAM clock of the PLL, phase-shifted by 90°. The higher
the system clock, the shorter the window. Beyond a
certain point the sampling misses and **individual bytes flip**.

That is exactly what you see at 40.5 MHz: the *block read* during loading still worked (checksum
ok), but in sustained program execution a byte in the instruction stream eventually
flips → an invalid instruction → `mcause=2`. This path does not appear in the
`soc.clk` report **at all**, because it lies outside the FPGA. So the
gates are not the limit – the **SDRAM read-data sampling** is.

Anyone who really wants to go beyond 36 MHz would therefore have to **tackle the SDRAM**, not the
core: tune the sampling phase (`PSDA`) systematically, increase the CAS latency (more
margin, less bandwidth), or put CPU and SDRAM in **separate clock domains**
(core fast, SDRAM slow-and-reliable, a cache with a CDC FIFO in between). That
is considerably more effort – and leads straight to the last section of this chapter.

## S14.3 A side effect of the experiment: the SD card doesn't want to keep moving

Every clock change forces us to rewrite the **`BOARD.DTB` on the microSD**
(new `timebase-frequency`). So far that meant: card out, into the PC reader, copy the file,
back into the board. By the third time it gets annoying – and it is unnecessary, because
the SoC does have an **SD controller** (`sd_mac.v`, [V11](V11-sd-blockread-detail.md)),
which can also **write** (CMD24). So we build a small bootloader that
receives files **over the serial console** and writes them to the card in the board.

**The idea (`boot_sdwrite.c`):** instead of booting, the firmware mounts FAT32,
receives a file over the UART and writes it back into the **already existing
cluster chain** of the target file (overwrite in place). This way it needs
**no FAT allocation** – robust and small (the firmware fits in 2.6 KB BRAM).
The protocol is a simple stop-and-wait:

```text
Host → Board:  0x7E  Name(11, FAT-8.3)  Größe(4 B, little-endian)
Board → Host:  0x06 (ok) | 0x15 (nicht gefunden / zu groß)
   für jeden 512-B-Block:  Host → 512 B,  Board → 0x06 (geschrieben)
Board → Host:  0x04 (EOT, fertig)
```

The **stop-and-wait** (one ACK per block) elegantly solves the flow-control problem:
while the board writes the block to the SDRAM… no, to the **SD** (slowly),
the host does not send – so no UART bytes can overflow.

**Why this is coherent (important!):** the writer overwrites *data blocks*; the
file size in the directory entry is only updated when necessary. That is enough for
`IMAGE` and `BOARD.DTB`, which already exist anyway. A new, *larger* kernel
than the previous allocation is rejected (in that case, create it larger once via a card reader).

On the host side a small Python tool (`sdput.py`) is enough:

```bash
# Writer-Bitstream flüchtig laden, dann Datei(en) schieben:
openFPGALoader -b tangnano20k sdwrite.fs
./sdput.py /dev/ttyUSB1 1000000 BOARD.DTB=linux/eigenkern.dtb
# danach wieder den Linux-Bitstream flashen:
openFPGALoader -b tangnano20k -f sd_linux.fs
```

Since then the clock test cycle is a matter of seconds instead of card fumbling: build DTB
→ write over serial → load Linux bitstream → follow the boot.

## S14.4 An L1 cache: more performance, but not more clock

Back to the opening question. A cache sounds like the solution for "the core stalls on the
SDRAM". But you have to be honest and separate **what a cache does here and what it does not**:

* **What it does NOT do:** move the 40.5 MHz wall. On a cache *miss*, the
  cache still reads from the SDRAM – at the system clock. At 40.5 MHz the
  same bytes flip then, only now they land in the cache. Same illegal-instruction
  error. A cache alone does **not** raise the clock limit.
* **What it very much does do:** increase the *effective* compute at the same clock.
  The multi-cycle core stalls so far on **every** SDRAM access –
  every fetch, every load, every MMU walk (see [G9](G9-speicherhierarchie-cache.md)).
  A cache serves hits from **on-chip BRAM** in a few cycles instead of from the
  many-cycle SDRAM controller. For a fetch-heavy Linux this is a
  real gain.

### Why coherence is *easy* here

Caches are notorious for coherence traps (`fence.i`, DMA snooping). In this SoC
the problem almost entirely vanishes, and for a concrete reason: **only the
CPU ever writes to the SDRAM.** The SD and Ethernet controllers have MMIO buffers from
which the CPU copies in software – there is **no DMA directly into the SDRAM**. From this
follows a scheme that is about as simple and provably correct as can be:

> **Unified cache, write-through, invalidate-on-write.** Reads (instruction *and*
> data together) are cached. Every store goes immediately to the SDRAM **and**
> invalidates the affected cache line. The next access fetches it fresh.

Because instructions and data live in the **same** cache, there is also no
I/D coherence problem with cached or self-modifying code – a `fence.i`
becomes practically a no-op. And because no foreign master writes to the SDRAM, the
cache can never hold stale data relative to a DMA.

### The design

The cache (`l1cache.v`) is hooked in exactly where the single-word
SDRAM FSM used to sit – between core bus and `sdram32` controller:

* **Direct-mapped, 4 KB** = 256 lines × 4 words (16 B). Data in BRAM, tags +
  valid bits in flip-flops.
* only the **SDRAM region** (`0x8000_0000+`) is cached; MMIO and the boot BRAM
  run past the cache unchanged (MMIO *must* never be cached – a
  status register must be fresh on every read).
* **Hit:** tag compare + BRAM read-word, a few cycles.
* **Miss:** reload the 4 line words individually from `sdram32`, mark the line valid,
  deliver the requested word. Important here: the `sdram32` handshake requires that
  `req` go briefly low **between** two transactions – so one
  gap cycle per fill word.
* **Store:** write-through to `sdram32` + invalidate line.
* the previous **timeout safeguard** (force completion if the SDRAM does not
  respond) is retained, so that a hung access does not nail down the core.

This way the core itself stays unchanged – it still sees its plain
`mem_valid`/`mem_ready` handshake, just answered much faster most of the time.

### Verification – and why "builds clean" does not mean "works"

The cache bitstream built through cleanly: setup `soc.clk` Fmax **66 MHz** (well above
36), and the reported hold violations were all at the **coprocessor scratch
BRAM** (`u_coproc…scratch`) – a previously known, tolerated nextpnr
false alarm, not a path of the new cache BRAM. Everything looked fine. It was not.

**The first flash boot trapped** – reproducibly at the same spot:

```text
 Pruefsumme  sum=0x8CA531AC          ← FALSCH (korrekt wäre 0x4CF65100)
 Starte Linux (S-Mode)...
[M-TRAP #1] mcause=0x00000002 mepc=0x800001D4 mtval=0x00000000
```

This looks like the 40.5 MHz wall (`mcause=2`, illegal instruction), but is
something entirely different. The decisive difference: **determinism**. Across three boots
in a row, *exactly* the same wrong checksum and *exactly* the same trap
address came up. Analog SDRAM jitter would *scatter* from boot to boot. A number that never
changes is not a timing problem but a **logic error**.

**The diagnosis.** The cache data BRAM is a *synchronous* BRAM: you apply the
address in one cycle, and the data word appears at the output `bram_q` only
**one cycle later**. The original hit path, however, read `bram_q` in the same cycle in which
it compared the tag – so **one cycle too early**. What came back was the stale value of the
*previous* address. Since the first word of a freshly filled line comes directly from the
SDRAM fill (`rcap`), only **three of four** words per line were wrong –
enough to corrupt the checksum (`0x8CA531AC` instead of `0x4CF65100`, a
visible fingerprint of the corruption) and to fetch a broken instruction
on execution.

**The fix** is a single wait state: after the tag compare the FSM goes into
`S_HIT` and delivers `bram_q` only *there*, once the BRAM word is valid:

```verilog
// vorher (falsch): im selben Takt
if (hit) begin rdata <= bram_q; ready <= 1'b1; st <= S_GAP; end
// nachher (richtig): einen Takt warten, bis bram_q gueltig ist
if (hit) begin st <= S_HIT; end
...
S_HIT: begin rdata <= bram_q; ready <= 1'b1; st <= S_GAP; end
```

After that, the cached 36 MHz bitstream boots **cleanly to login** – fresh from
the SPI flash, followed along at 1 333 333 Bd (system clock/27) over `pyserial`:

```text
 Pruefsumme  sum=0x4CF65100          ← wieder korrekt
 Starte Linux (S-Mode)...
[    0.000000] Linux version 6.6.52 ...
nanosipeed login:
```

That Linux boots through at the same time proves **coherence**: every cached
kernel instruction was once written as data and later fetched as an instruction –
a silent write-through/invalidate bug would have shown up immediately as `mcause=0x2`.

> 💡 **Three lessons.** (1) "Synthesis clean" does not mean "correct" – only the hardware
> tells the truth. (2) **Determinism separates the error classes**: an *always
> identical* trap is logic, a *scattering* one is analog timing. (3) The
> **read latency of synchronous BRAMs** is a classic trap – whoever taps the output too
> early silently gets the previous address back.

## S14.5 Summary and the honest limit

* The **bottleneck is the SDRAM interface**, not the CPU logic. The routed
  `soc.clk` Fmax sits well above 36 MHz; program execution from the SDRAM
  does not.
* **36 MHz** is the verified upper bound (boots stably to login); **40.5 MHz**
  fails reproducibly with an illegal-instruction trap at Linux start.
* Every clock change requires the matching **DTB time base** – the **serial→SD
  writer** makes this update (and kernel updates) possible without swapping the card.
* An **L1 cache** raises the effective performance at the same clock, but does not
  move the clock wall. Thanks to "only the CPU writes SDRAM" it is correct with write-through +
  invalidate without `fence.i` or DMA headaches – after the fix of the
  BRAM read latency (`S_HIT`) **verified on real hardware**: 36 MHz + cache
  boots cleanly from the flash to login.
* **"Builds clean" ≠ "works".** Only the hardware boot exposed the cache bug;
  a *deterministic* trap gave away logic (not analog timing), and the
  read latency of synchronous BRAMs was the cause.
* Anyone who wants to go **beyond 36 MHz** must tackle the SDRAM timing itself
  (sampling phase, CAS latency) or put CPU and SDRAM in separate clock domains –
  a worthwhile but considerably larger project. **That is exactly what we tackle in S14.6
  – and we land at a 48 MHz CPU.**

## S14.6 Getting around the wall: two clock domains and a CDC bridge

The honest limit from S14.5 was: the CPU logic would have headroom (Fmax ~66 MHz),
only the *shared* SDRAM holds at 36. The consequence is obvious but
costly: **you give the CPU its own fast clock and let only the
SDRAM controller run at the slow 36 MHz clock.** In between, a bridge must
pass the data cleanly across the clock boundary – a *clock-domain-crossing* logic
(CDC).

### The plan – and two obstacles

```text
   clk_cpu (schnell, 48 MHz)          clk_mem (langsam, 36 MHz)
 ┌───────────────────────────┐      ┌──────────────────────────┐
 │  CPU + L1-Cache + MMIO     │      │  sdram32-Controller      │
 │           │ c_* (req/rdy)  │      │        │ m_* (req/rdy)   │
 │           ▼                │      │        ▼                 │
 │      ┌─────────── cdc_sdram.v (asynchron) ───────────┐       │
 │      │  Toggle-Handshake + Double-Flop-Synchronizer  │       │
 └──────┴───────────────────────────────────────────────┴──────┘
```

Two things stood in the way:

1. **The GW2AR has only two rPLL sites.** One already generates `clk_mem` (36 MHz)
   together with the phase-shifted `sdramclk` (CLKOUTP). For a *second*, fast
   CPU clock you need the second PLL – but it was occupied by the HDMI video clock.
   Solution: a parameter `USE_HDMI` switches off `console_hdmi` together with the video PLL via
   `generate` and frees the second site:

   ```verilog
   generate if (USE_HDMI) begin : g_hdmi
       console_hdmi u_hdmi (...);          // belegt die 2. PLL
   end else begin : g_nohdmi
       assign console_rdata = 32'd0;       // sauberer Tie-off
       assign tmds_* = 1'b0; assign vid_lock = 1'b0;
   end endgenerate
   ```

   After that: PLL 1 → `clk_mem` 36 MHz, PLL 2 (`pll_cpu`) → `clk_cpu` 48 MHz
   (`IDIV_SEL(8) FBDIV_SEL(15) ODIV_SEL(16)`, VCO 768 MHz, PFD 3 MHz).

2. **Two clocks need two resets.** Only once *both* PLLs are locked
   (`both_locked = pll_lock & pll_cpu_lock`) do two separate power-on reset
   counters start – one in the `clk_mem` clock (`resetn_mem`), one in the `clk_cpu` clock
   (`resetn`). This way each domain starts cleanly with its own synchronous reset.

### The bridge: a toggle handshake

A full asynchronous FIFO would be overkill – the CPU only ever has *one* SDRAM
transaction open (single-outstanding). A **toggle handshake** with
double-flop synchronizers (`cdc_sdram.v`) is enough:

* **CPU side** (`clk_cpu`): latches address/write data into hold registers, flips
  *one* request toggle bit `req_tgl`.
* **MEM side** (`clk_mem`): synchronizes `req_tgl` over two flip-flops, runs
  *one* `sdram32` transaction, latches the read data, flips `ack_tgl`.
* **CPU side**: synchronizes `ack_tgl`, asserts `c_ready` with valid `c_rdata`.

Because the payload *stands stable* in hold registers while only the one
toggle bit crosses the boundary, no multi-bit word is ever taken over "half" – the
classic CDC trap is avoided.

### A few more MHz out of the divider

48 MHz was above the routed Fmax of the initial design (~66 MHz with little
margin). The most critical path was the **radix-2 divider**: a 33-bit
ripple-carry subtraction per iteration. It was split into **two phases** –
the lower 17 bits in one cycle, the upper 16 bits with the carried borrow in the next (64
instead of 32 iterations). The combinational path halves; the Fmax rose from
**66 to 68.6 MHz**. Verified against the original behavior via an iverilog
testbench (200 005 random cases against `a/b` and `a%b`) and on the board.

> ⚠️ **Only a few MHz per rework.** The gain was real but small: many paths
> cluster at ~66–69 MHz. Each retiming raises only the currently longest path; the
> next one is already waiting behind it. The way beyond 48 MHz is a long
> relay of small steps, not a single lever.

### Which path comes next? Measure first, then build

The obvious guess for the next-longest path was the **multiplier** –
after all, three parallel 32×32 products (MUL/MULH/MULHSU/MULHU), combinational all the way
into the register-file writeback. So it was reworked: the three multipliers were replaced by *one*
shared 33×33 signed multiplier (sign- or zero-extended operands cover all four
variants) and the product was additionally registered over an
extra cycle (MUL thus becomes a two-cycle instruction).

**The result was instructive – and sobering:** the routed Fmax did *not rise*
(65.5 instead of 68.6 MHz, the difference is placement noise), but new
hold violations appeared and MUL cost one cycle more. A look into the
nextpnr critical-path report revealed why: the longest path does not run through
the multiplier at all, but through the **32-bit add/subtract carry chain of the
main ALU** (`x_rs1 + opnd_b` or `x_rs1 - x_rs2`) – from the register-file read through
the ripple-carry addition. The multiplier does not appear in the critical path
at all. The rework was consequently discarded again.

So the next attempt: **pipeline the main ALU** – register its result in an
extra cycle (`S_ALU`), so that the writeback mux falls out of the ALU path.
This too **did not help, but hurt**: Fmax dropped to **61.4 MHz**, and every
ALU instruction (the most common of all) now cost one cycle more. A look into the
report explains that too: the critical path is a *single* register-to-register
jump **register-file read → operand mux → adder → result register** – and
it is not dominated by the carry chain (only a few carry stages appear),
but by the **routing to the register-file read port and the mux LUT levels before it**. Hanging a
register *behind* the adder does not shorten this jump if the bottleneck lies *before* it.
Both reworks were discarded.

> 💡 **Two lessons.** (1) **You read the critical path from the report, you do not guess
> it.** The "obvious" suspect (the wide multiplier) was
> innocent. (2) **Output registering only helps when the bottleneck lies *behind* the
> register.** Here it sits before it (regfile-read routing + mux levels), so
> pipelining brought nothing. The only real way beyond 48 MHz would be a
> **real pipeline** – separate fetch/decode/execute/writeback stages with
> registered register-file read and forwarding logic. That is no longer retiming
> but a new microarchitecture (cf. the 132 MHz discussion): a lot of work,
> outcome open, with noticeable IPC risk. 48 MHz remains the sensible stopping point.

### The result – the new honest limit

* **CPU 48 MHz / SDRAM 36 MHz** boots reproducibly (3/3 in the SRAM test *and*
  permanently from the flash) to the responsive `nanosipeed login:` – correct
  checksum `0x4CF65100`, no traps. That is **+33 % CPU clock** compared to the
  shared 36 MHz design.
* **54 MHz stays marginal** (margin 68.6/54 ≈ 1.27, hung in the test) – 48 MHz is
  the safe ceiling without a further retiming relay.
* The **DTB time base must now be 48 MHz** (`mtime`/CLINT ticks in the CPU
  domain), the console runs at `clk_cpu/27` = **1 777 778 Bd**. Both are set by the
  serial→SD writer from S14.3 without swapping the card.
* **A practical trap when verifying:** after `openFPGALoader -r` (loads from the flash),
  first **let it settle ~3 s**, then capture the console – otherwise the
  JTAG reset activity overlays the line and you read nothing but garbage, even though the boot is
  actually clean.

> 🏁 **The truly honest limit.** Not the gates and no longer the SDRAM
> alone, but the **interplay of many almost equally long paths at ~68 MHz**
> caps the CPU clock. 48 MHz is the point at which the effort per gained MHz
> rises steeply – a good place to pause.
