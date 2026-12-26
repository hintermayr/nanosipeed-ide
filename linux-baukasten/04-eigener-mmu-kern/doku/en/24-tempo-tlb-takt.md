# Chapter 24 – Faster and sharper: TLB, tool shell, and 36 MHz

[Chapter 23](23-interaktive-shell.md) ended with a lively prompt:
`nanosipeed:/#`. Linux booted, our own shell responded. But "it runs"
and "it runs *well*" are two different things. Three observations nagged:

1. **The boot took forever** – over two minutes to the prompt.
2. **The shell could talk but not look inside** – no process list,
   no view into memory.
3. **The core ran at 27 MHz** – even though the FPGA allows for more.

This chapter works through these three points **in order**, each following
the same scheme as Chapter 22: **problem → analysis → solution → result**, with
the **real logs** from simulation and board and the fixes step by step.
In the end the same Linux boots in **a quarter of the time**, and the shell has become
a small diagnostic tool.

The common thread: *no guess without a measurement.* Each of the three steps begins
with a number from a log and ends with a better number from a log.

---

## 24.1 Problem 1 – The boot takes 137 seconds

### Symptom

The kernel prints its messages with timestamps (`rdtime`, counted in real
clocks). The decisive line is the one where it hands over to the userland:

```
[  134.23] Run /init as init process
```

**134 seconds** just to reach `/init`. On top of that, there were phases along the way that stood
still for minutes – in Chapter 22 we even had to add a timer clamp and a
jitterentropy patch, just so the boot would *run through* at all. Both
were symptom fighting. The real cause lay deeper.

### Analysis: every memory access runs the full page-table walk

As soon as Linux turns on the MMU (`satp.MODE=1`), **every** address is virtual:
every instruction fetch, every load, every store. Our core `rv32ima_mmu_core.v`
translates a virtual address with a **two-level Sv32 page walk**:

```
VA ──► Wurzeltabelle[VPN1]  (1. SDRAM-Lesezugriff)
       │
       └─► Blatt-Tabelle[VPN0] (2. SDRAM-Lesezugriff) ──► physische Adresse
```

That means: **every single memory access cost two additional
SDRAM reads** for the translation. A simple `lw` was thus inflated from one
to three SDRAM accesses. On a multi-cycle core without a cache, this
is by far the biggest time waster – and it hits *every single*
access, billions of times over a boot.

The technical term for what's missing here is ancient: a **TLB** (Translation
Lookaside Buffer) – a tiny cache that remembers the last
translations, so that the expensive walk is only needed on the *first* access to a
page.

### Solution: a 32-entry TLB in the core

What was added is a **direct-mapped TLB with 32 entries**. The index is
`va[16:12]` (the lower five bits of the page number), the tag the full
page number `va[31:12]`:

```verilog
localparam TLBN = 32;
reg        tlb_val[0:TLBN-1];     // Eintrag gueltig?
reg [19:0] tlb_tag[0:TLBN-1];     // VPN = va[31:12]
reg [31:0] tlb_pte[0:TLBN-1];     // Blatt-PTE (A/D schon gesetzt)
reg        tlb_sup[0:TLBN-1];     // Superpage (4 MB)?

wire [4:0]  tlb_idx = tr_va[16:12];
wire        tlb_hit = tlb_val[tlb_idx] && (tlb_tag[tlb_idx] == tr_va[31:12]);
```

The new state `S_TR_LOOK` looks into the TLB *before* the walk. On a hit,
the physical address is formed directly in **one clock** and the access starts –
the two-level walk is dropped completely:

```verilog
S_TR_LOOK: begin
    if (tlb_hit && tlb_adok) begin
        if (!perm_ok(tlb_hpte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
        else do_dispatch(tlb_hpa);          // Treffer: Walk gespart!
    end else begin
        // Fehltreffer: regulaerer 2-Ebenen-Walk, Ergebnis fuellt die TLB
        ...
    end
end
```

Two subtleties that ensure correctness:

* **Only enter with the A-bit set (and D on a write access).** This way an A/D bit never
  has to be written back into the page table after the fact from a
  TLB hit – the hit path stays a pure read.
* **Flush on `sfence.vma` and on every write of `satp`.** If the
  software changes the mapping, all remembered translations have to be discarded,
  otherwise the core reads over a stale mapping. That's the classic
  TLB consistency bug – and the easiest to overlook.

### Verification in simulation

Before anything went onto the board, the MMU self-test `test_mmu.c` was extended by a
targeted **TLB-hit-plus-flush test**. The idea: read a page
(fills the TLB), then change the mapping *in memory* to another page,
read again without `sfence` (must deliver the **old** value = TLB hit), then
`sfence.vma` and read again (must deliver the **new** value = flush takes effect):

```c
savearea[5] = *(volatile unsigned*)0x0081F000u;   // fuellt TLB (alte Seite)
l2[31] = LEAF(0x00015000u, V|R|W|A|D);            // PTE im Speicher aendern
savearea[6] = *(volatile unsigned*)0x0081F000u;   // ohne sfence -> alte Seite
__asm__ volatile("sfence.vma");                   // TLB leeren
savearea[7] = *(volatile unsigned*)0x0081F000u;   // -> neue Seite
```

```c
CHK(savearea[5]==0xAAAA0000u);   // Erstzugriff: alte Seite
CHK(savearea[6]==0xAAAA0000u);   // Treffer: alte Seite trotz geaenderter PTE
CHK(savearea[7]==0xBBBB1111u);   // nach sfence: neue Seite (Flush ok)
```

Result: `PASS 00000008/00000008`, and **no regression** in the other
testbenches (M4–M9, mmu\_exec, sbi\_linux all green). A fine but important
point in designing the test was the choice of the virtual address `0x81F000`:
TLB index 31, collision-free against the low-lying code and
table pages. With a poorly chosen address the test would have produced a
collision with itself and would never have been meaningful.

### Result on the board

Bitstream into the SPI flash, power-cycle, boot recorded:

```
[  45.425106] Run /init as init process
```

**45.4 seconds instead of 137** – about **three times faster**, from the TLB alone.
The shell behaved unchanged and correctly. The fmax of the design was
42.59 MHz (more on that shortly in 24.3).

> **What you take away:** the biggest lever lay not in clever tricks (clamp,
> jent patch from Chapter 22 – both symptom treatment) but in the
> architecture. A TLB is the first thing a multi-cycle MMU core needs
> as soon as it carries real Linux.

---

## 24.2 Problem 2 – The shell can talk but not look inside

### Problem

The shell from Chapter 23 could read files and output text. What it lacked
was the view **into the running system**: which processes run? What's at a
specific memory address? For a diagnostic tool on a self-built
SoC, those are exactly the interesting questions.

### Solution: four new builtins over `/proc` and `/dev/mem`

Without libc, only with raw `ecall` syscalls, four commands were added:

| Command | Mechanism | Syscalls |
|---|---|---|
| `ps` | numeric directories in `/proc`, read each `/proc/<pid>/comm` | openat 56, getdents64 61, read 63 |
| `pwd` | simply prints `/` | – |
| `peek ADR [N]` | read N 32-bit words from a physical address | openat `/dev/mem`, llseek 62, read 63 |
| `poke ADR VAL` | write one 32-bit word | openat `/dev/mem` O_RDWR, llseek, write 64 |

`peek`/`poke` work over **`/dev/mem`** – the kernel's window onto the
physical memory. For this a small but necessary step in the
initramfs spec was needed, because `/dev` so far had only `console`:

```
nod /dev/mem 600 0 0 c 1 1
```

(Device number 1,1 = the character device `mem`.) For this the kernel has to be built with
`CONFIG_DEVMEM=y` and **without** `CONFIG_STRICT_DEVMEM` – both were
already given.

### Pitfall: `/dev/mem` on RISC-V doesn't show MMIO

The first board test of `peek` promptly went wrong – precisely where it seemed most
exciting, namely at the CLINT timer:

```
nanosipeed:/# peek 0x0200bff8
peek: read-Fehler
```

**Analysis:** that's *not* a shell bug. On RISC-V the generic
`/dev/mem` read path maps only **real RAM** into the kernel address space, no
device registers (MMIO). A read access to the CLINT region
(`0x0200_0000…`) is rejected by the kernel before even a byte flows.
That's expected kernel behavior.

**Counter-test with real RAM** (from `0x8000_0000`, where the firmware loads the
kernel image):

```
nanosipeed:/# peek 0x80000000 4
0x80000000: 0x0d40006f
0x80000004: 0x00000000
0x80000008: 0x00400000
0x8000000c: 0x00000000
```

The value `0x0d40006f` is no coincidence: it's the **very first instruction of the
Linux image**, a `j` jump over the header. So the shell reads, through
Linux, exactly the word that the firmware from Chapter 22 loaded from the SD card
to `0x8000_0000`. The tool works – it just honestly shows
the limits of `/dev/mem`.

### Testing `poke` non-destructively

`poke` writes into physical memory – a slip can corrupt the running
kernel. How do you know where you can write safely? The
answer is provided by the system itself:

```
nanosipeed:/# cat /proc/iomem
80000000-807fffff : System RAM
  80001000-80558787 : Kernel image
    ...
bffff000-ffffffff : Reserved
```

Above `0x80558787` lies free system RAM. Instead of simply
"shooting in" there, the write path was demonstrated **non-destructively via
read-modify-restore**: remember the original value, write a test pattern,
read back, restore the original.

```
nanosipeed:/# peek 0x80700000
0x80700000: 0x00000001                 (Original gemerkt)
nanosipeed:/# poke 0x80700000 0xdeadbeef
poke 0x80700000 <- 0xdeadbeef
nanosipeed:/# peek 0x80700000
0x80700000: 0xdeadbeef                 (Schreiben bestaetigt!)
nanosipeed:/# poke 0x80700000 0x00000001
poke 0x80700000 <- 0x00000001          (Original wiederhergestellt)
```

This proves that `poke` really writes – without lasting damage.

### Result on the board

```
nanosipeed:/# ps
  PID  BEFEHL
  1  init
  2  kthreadd
  ...
  19  khvcd
```

`ps` shows the real process list: **PID 1 is our `init`** (the shell itself),
behind it the kernel threads up to `khvcd` (the driver of the SBI console). With that the shell
has gone from a mere prompt to a small system inspector.

---

## 24.3 Problem 3 – The core runs at 27 MHz

### Preliminary consideration: everything that hangs on the clock

The clock comes from an `rPLL` in the board top. So far it was a pure
pass-through: 27 MHz in, 27 MHz out. Raising it sounds like a
one-liner change – but it isn't, because **several constants in the system are
defined in clocks or relative to the clock** and have to be carried along, otherwise
something subtle breaks:

* **UART baud divider** `UART_DIV` – wrong, and the serial console delivers only
  garbage.
* **SDRAM sampling phase** (the PLL delivers the SDRAM a 90°-phase-shifted
  clock) – wrong, and the SDRAM reads data salad.
* **SDRAM power-up wait time** `INIT_WAIT` (in clocks) – too short, and the SDRAM
  doesn't initialize.
* **`timebase-frequency` in the device tree** – the `mtime` counter ticks with the
  system clock; if the DTB states a wrong frequency, **all of Linux's time**
  runs wrong (timeouts, `sleep`, scheduling).

Target value: **36 MHz**, exactly `27 × 4/3`. A clean divider factor, and – so the
assumption – with a safety margin below the measured fmax of ~42.6 MHz.

### First build: a nasty surprise

After changing the PLL dividers, the bitstream build ran. The decisive look
goes to the timing report of `nextpnr` **after routing**:

```
Info: Max frequency for clock 'soc.clk': 33.07 MHz (PASS at 12.00 MHz)
```

**33.07 MHz.** That's *below* our targeted 36 MHz. With this bitstream
the core would be overclocked – exactly the opposite of "runs perfectly". The second
look clarified why the earlier-mentioned 42.6 MHz didn't show up here: the
run had **no frequency target** (`PASS at 12.00 MHz` = default). Without a target
`nextpnr` doesn't place the critical path optimally.

So the run with an explicit target `--freq 40`:

```
Info: Max frequency for clock 'soc.clk': 43.83 MHz (PASS at 40.00 MHz)   <- nach PLACEMENT
...
ERROR: Max frequency for clock 'soc.clk': 33.07 MHz (FAIL at 40.00 MHz)  <- nach ROUTING
```

The placement *estimated* 43.83 MHz, but the **routing** pushed it back down to
33.07 MHz. That's the real, routed upper bound – and it's not enough.

### Analysis: the critical path lies in the PLIC, not in the CPU core

The obvious guess would be: the multi-cycle CPU core is too slow. The
critical path report says something else:

```
Info: Critical path report for clock 'soc.clk' (posedge -> posedge):
  clk-to-q  0.23  Source soc.u_plic.threshold_DFFRE_Q_1.Q
  ...   Defined in: plic.v:25
  ...   Defined in: plic.v:35
  ... (lange ALU/Carry-Kette) ...
  Sink ... soc.u_plic.pending_DFFR_Q ...
```

The bottleneck sits in the **PLIC** (`plic.v`), the interrupt controller – concretely in
the combinational priority resolution, a `for` loop over all seven
interrupt sources that searches for the highest-priority pending source:

```verilog
always @* begin
    best = 4'd0; bestp = 3'd0;
    for (k=1; k<=7; k=k+1)
        if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp))
            begin best = k[3:0]; bestp = prio[k]; end
end
```

This synthesizes into a **sevenfold chained comparison chain**, and its
result `best` then also indexes the `pending` register, to clear `pending[best]`
on the claim – all in **one** clock. This long chain, not
the core, was the 33 MHz wall.

### Solution: register `best`

The fix is small and cuts the long path in two: the combinational
resolution writes into `best_c`, and a **register** `best` takes it over a
clock later. With that the long chain ends at a flip-flop instead of continuing on through the
`pending` decoder.

```verilog
reg [3:0] best_c; reg [2:0] bestp_c;   // kombinatorisch (lange Kette)
reg [3:0] best;                        // registriert (1 Takt spaeter)
always @* begin
    best_c = 4'd0; bestp_c = 3'd0;
    for (k=1; k<=7; k=k+1)
        if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp_c))
            begin best_c = k[3:0]; bestp_c = prio[k]; end
end
// im getakteten Block:
best <= best_c;
```

The resulting **latency of one clock** is completely uncritical for level-based
interrupts: `meip` and the claim follow one clock later, the
semantics stay consistent (the returned claim value and the cleared
`pending` bit still agree).

Repeated P&R run:

```
Info: Max frequency for clock 'soc.clk': 43.73 MHz (PASS at 40.00 MHz)
```

**From 33.07 to 43.73 MHz** – from registering a single
signal alone. Now the 36 MHz target has **21 % headroom**. The lesson: with a
timing bottleneck, gut feeling ("surely the CPU") doesn't count, but the
critical path report.

### The dependent constants – all carried along

| Place | 27 MHz | 36 MHz | why |
|---|---|---|---|
| PLL | FBDIV=0, IDIV=0, ODIV=32 | FBDIV=3, IDIV=2, ODIV=16 (VCO 576 MHz) | `27·4/3` |
| SDRAM phase | PSDA `1000` = 8/32 = 90° | PSDA `0100` = 4/16 = **90°** | hold the same phase! |
| UART divider | 234 | 313 | `36e6/115200 ≈ 312.5` |
| SDRAM INIT\_WAIT | 2800 (104 µs) | 3800 (106 µs) | stay ≥ 100 µs power-up |
| DTB timebase/clock | 27000000 | 36000000 | must match the `mtime` rate |
| Timer clamp MIN\_DELTA | 2 700 000 | 3 600 000 | stays ~100 ms at the new clock |

The trickiest entry is the **SDRAM phase**. The PLL phase shift is chosen in
steps of `1/ODIV` of a period. With `ODIV=32`, `PSDA=8` gave exactly
90°. Had you left `PSDA` unchanged, it would have suddenly become 180° at `ODIV=16`
– and the SDRAM would have delivered data garbage. By adjusting to
`PSDA=4` it stays the same 90° as before. (That the kernel boots at all
is already the first proof that the phase is right; `peek` confirms it
directly afterward.)

In addition, the build run was permanently given the timing target:

```bash
nextpnr-himbaechel ... --freq 40
```

without it `nextpnr` places only for 12 MHz and reports a misleadingly low
fmax.

### Updating the device tree blob

The `timebase-frequency` is in `eigenkern.dts` and has to be recompiled to a DTB.
Check that the value is really in there:

```
$ dtc -I dtb -O dts eigenkern.dtb | grep -E 'timebase|clock-frequency'
    timebase-frequency = <0x2255100>;
        clock-frequency = <0x2255100>;
```

`0x2255100` = **36 000 000**. The DTB has to go onto the board together with the new bitstream
– the kernel image itself stays unchanged (it doesn't know the clock, it
learns it from the DTB).

### Result on the board – and the proof that the time is right

After flashing (bitstream into SPI flash, new `BOARD.DTB` on SD) and a power-cycle, the
serial console came up **cleanly at 115200** – first proof that the UART divider
313 is right. Then the kernel messages:

```
[    0.000257] sched_clock: 64 bits at 36MHz, resolution 27ns, ...
[    0.355161] Calibrating delay loop ... 72.00 BogoMIPS (lpj=144000)
[   34.006875] Run /init as init process
```

* `sched_clock … at 36MHz` – the DTB timebase is correctly recognized.
* `72.00 BogoMIPS` – before 54.00; the ratio `72/54 = 1.33 = 36/27` matches
  exactly.
* `Run /init` at **34.0 s** – before 45.4 s; the prediction `45.4 × 27/36 = 34.0`
  hits precisely.

The most important test, however, is a **correctness test**, not a speed test:
does Linux time run *for real*? If `mtime` (36 MHz) and the DTB match, the
board `uptime` must rise just as fast as the wall clock on the PC. Measured:

```
Board-uptime: 104s -> 113s   (Delta 9 s)
Host-Realzeit dazwischen:    9,11 s
Verhaeltnis Board/Host = 0,988   (1,00 = korrekt)
```

0.988 – within the 1-second granularity of `uptime`, practically exactly 1.0.
The time runs real-time accurate. To close, the direct proof that the SDRAM
reads cleanly at the new phase:

```
nanosipeed:/# peek 0x80000000
0x80000000: 0x0d40006f          (erster Kernel-Befehl, wie bei 27 MHz)
```

---

## 24.4 The hardware routine: bitstream and DTB belong together

A practical point that easily leads to hours of debugging: on a
clock switch, **bitstream and DTB must go together** onto the board. If you flash only
the 36 MHz bitstream but leave the 27 MHz DTB on the SD, Linux believes
time passes too slowly; the other way around, too fast. The proven procedure:

```
1. SD aus dem Board ziehen, in den PC-Reader.     (Board bleibt am Strom)
2. Neue BOARD.DTB auf die SD kopieren.            (IMAGE bleibt unveraendert)
3. Bitstream -f in den SPI-Flash  (JTAG/ttyUSB0, UART-Port ttyUSB1 frei lassen).
4. SD zurueck ins Board, USB-C aus/an = Power-Cycle.
```

Why SPI flash instead of SRAM: the FT2232 interface (ttyUSB1 = UART) goes silent after
a JTAG SRAM flash, and an SRAM load doesn't restart a hung system.
The bitstream in the SPI flash plus a power-cycle loads the FPGA on its own – the
UART stays alive.

---

## 24.5 What you take away

* **Architecture beats trickery.** The TLB (24.1) brought the 3× jump that
  no clamp and no patch from Chapter 22 could achieve. Those were necessary
  to *get the boot through*; the TLB made it *fast*.
* **A tool honestly shows its limits.** `peek`/`poke` (24.2) work on
  RAM – that `/dev/mem` on RISC-V doesn't map MMIO is a property of the
  kernel, not a bug of the shell. A `poke` test belongs built non-destructively.
* **With timing, the report counts, not gut feeling.** The bottleneck sat in the
  PLIC, not in the CPU core (24.3). A single registered signal raised the fmax
  from 33 to 44 MHz.
* **More hangs on the clock than the PLL.** UART divider, SDRAM phase, init wait time
  and above all the DTB `timebase` have to be carried along – otherwise it maybe
  boots anyway, but the time is wrong.

Overall tally across the three steps: boot **137 s → 34 s** (around **4× faster**),
and the shell has become a small system inspector. The same core, the same
Linux – just thoroughly measured and sharpened in the right places.
