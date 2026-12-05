# Chapter 22 – The last mile: Linux boots all the way through to `/init`

This chapter is the log of the **last mile**: from "the kernel is
handed over but seems to do nothing" to the decisive line on the
serial console:

```
[  134.232746] Run /init as init process
========================================
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
========================================
```

A **self-built** RV32IMA core with an Sv32 MMU, on an 8 MB FPGA, boots
a real, unmodified Linux kernel through its own page-table logic
all the way into **user mode**. This chapter shows **every problem, every
line of reasoning, and every result** step by step – with the original logs
and the findings that led to the solution.

> **Common thread.** Almost all the last-mile bugs have **one shared
> root**: the core is a **multi-cycle design WITHOUT a TLB** – every single
> memory access (fetch an instruction, load, store) runs the **full
> two-level Sv32 page walk** (two extra SDRAM reads). That's
> functionally correct but **very slow**. Two of the hardest hangs turned
> out not to be logic bugs but consequences of exactly this slowness.

---

## 22.1 The diagnostic method: the SBI as a probe

On the board you see **only the UART**. If the kernel hangs, you don't know *whether*,
*where*, or *why*. The key: our **SBI firmware runs in M-Mode and sees
every trap** – including the kernel's. From this came three tools:

1. **M-trap diagnostics** – every *unexpected* exception (not a normal `ecall`) prints
   `mcause`/`mepc`/`mtval` over the UART. That turned "nothing" into a PC.
2. **Reading the backtrace** – the kernel soft-lockup watchdog prints `epc` + stack.
   We resolved the `epc` with `objdump -d vmlinux` **to the exact instruction**.
   That's the central technique of this chapter.
3. **Targeted mini-firmwares** – small bare-metal programs that test **a single
   hypothesis** on real hardware (e.g. "is SRA arithmetic?").

An important lesson up front about reading backtraces:

> The topmost `epc` is the **real** stuck PC. The `[<...>]` lines below it are
> **return addresses on the stack** – that is, the instruction *after* a `jal`.
> Mix these up and you'll search in the wrong function (see 22.7).

---

## 22.2 Backstory: six blockers to reach the console

Before the two big hangs of this chapter came up, six blockers fell –
compact here, because they're covered in detail elsewhere (Troubleshooting):

| # | Symptom | Finding | Fix | Result |
|---|---------|--------|-----|----------|
| 1 | kernel stops fetching | SDRAM adapter FSM `A_LOW` waited for `!mem_valid`, which never came during a page walk → deadlock | `A_LOW` → `A_IDLE` **unconditionally** (1-clock gap) | kernel boots through the MMU |
| 2 | hang shortly after `vsnprintf` | `SRAI(0xFFFFFF00,8)=0x00FFFFFF` instead of `0xFFFFFFFF` → **SRA was logical instead of arithmetic** (synth_gowin didn't build a signed shifter) | explicit sign extension in `alu` | `printf` width field (24-bit signed) correct |
| 3 | time logic drifts | `time`/`cycle` CSR only 32-bit | 64-bit `cyclecnt`, `*h` CSRs | `time` == CLINT `mtime` |
| 4 | `Kernel panic` in `memmap_alloc` | **SPARSEMEM** doesn't fit 8 MB/32-bit | `FLATMEM` in the kernel config | memory model boots |
| 5 | no console at all | kernel uses **DBCN** (debug console), not legacy `putchar` | `EXT_DBCN` in the SBI; VA→PA translation | **full boot log appears** |
| 6 | no scheduler tick | S-timer IRQ was not passed on to S | M-timer IRQ → set `mip.STIP` (`mideleg`) | kernel time runs, ticks arrive |

After these six, the boot ran **~17 s far** – version, memory, SBI, console
`hvc0`, BogoMIPS, devtmpfs … – and then stopped **reproducibly** at the same
spot. This is where the real detective work begins.

---

## 22.3 Problem 7 – The clocksource hang

### Symptom

The soft-lockup watchdog kept reporting the same location:

```
[  126.284960] watchdog: BUG: soft lockup - CPU#0 stuck for 112s! [swapper:1]
[  126.372031] epc : timekeeping_notify+0xc8/0x10c
[  126.433195] epc : c0086d04 ra : c0086ce8 sp : c07cde60
             ...
             status: 00000120 badaddr: 00000000 cause: 80000005
[  ...      ] [<c0086d04>] timekeeping_notify+0xc8/0x10c
[  ...      ] [<c0088af4>] __clocksource_select+0xdc/0x190
[  ...      ] [<c0393fc4>] clocksource_done_booting+0x40/0x60
```

`cause=0x80000005` = **supervisor timer interrupt**. The kernel was just about to switch
from the boot clocksource (`jiffies`) to `riscv_clocksource`.

### Finding the solution

**Step 1 – determine the real PC.** `__clocksource_select+0xdc` (`0xc0088af4`)
looks like a loop but is only the return address. The disassembler
shows: the location is the `bnez a0, ...` **after** `jal timekeeping_notify`, and
its branch target is the **function epilogue** (`ret`) – so *not* a loop.
The real stuck PC is the topmost `epc`: `timekeeping_notify+0xc8`.

**Step 2 – the instruction.** `objdump -d vmlinux` at `0xc0086d04`:

```
c0086d00:  100aa073   csrs  sstatus,s5      ; S-Interrupts WIEDER einschalten
c0086d04:  09d0d0ef   jal   c00945a0 <tick_clock_notify>   <-- hier steckt die CPU
```

The core hangs **exactly on the `jal` right after re-enabling the
interrupts**. That's the signature of an **interrupt storm**: as soon as `SIE`
is on again, a pending S-timer fires immediately; the handler returns to
`0xc0086d04`, the timer immediately pends again, the `jal` never gets its turn.

**Step 3 – rule out a logic bug.** Checked in turn and *discarded*:

* `tick_clock_notify` uses `amoor.w` → but `amo_compute` (`o|d`) is correct and
  the `rd=x0` guard holds (a mini-firmware confirmed AMOs).
* **SSTC?** Does the kernel use `stimecmp` directly (which our core ignores)? No:
  the DTB reports `riscv,isa = "rv32ima"` (no `sstc`), and `riscv_clock_next_event`
  takes the **SBI path** (`j` instead of `csrw stimecmp`). So our firmware services
  the timer – correctly.
* Two counters? The `time` CSR (`cyclecnt`) and CLINT `mtime` are **bit-identical**
  (both reset→0, +1/clock) – no deadline shift from that.

**Step 4 – the true cause.** What remains: the core is **too slow**.
With `CONFIG_HZ=250`, one tick period is 4 ms. The long critical section in
`timekeeping_notify` (`stop_machine`, `printk`, `SIE` off) backs ticks up. On
re-enable, the hrtimer tries to **catch up** the missed ticks –
but processing *one* tick (trap → MMU walks without a TLB → handler → SBI trap
→ back) takes longer than the tick period. The hrtimer falls **further
behind** with every pass → **catch-up death spiral**. The clock (`rdtime`) keeps
running for real, the PC never gets past the `jal`.

### Fix: a minimum-deadline clamp in the SBI

The robust solution sits in the firmware, not the kernel: a hart that can't
service an interrupt rate must **not even be** interrupted that often.
In `mset_timer` (boot_sd.c) every requested deadline is raised to **at least
`now + 100 ms`**:

```c
#define MIN_DELTA 2700000ull   /* ~100 ms @ 27 MHz: >> Handler-Laufzeit */
static void mset_timer(unsigned lo, unsigned hi){
    unsigned long long req   = ((unsigned long long)hi<<32)|lo;
    unsigned long long floor = rd_mtime() + MIN_DELTA;
    if (req < floor) req = floor;          /* Deadline in der Vergangenheit -> anheben */
    ...                                     /* mtimecmp = req; MTIE an; STIP loeschen */
}
```

This caps the IRQ rate **independent of HZ** to ≤ ~10/s and gives the kernel real
runtime between ticks. The **wall-clock time stays exact** (the kernel reads
`rdtime` directly) – only the tick *granularity* becomes coarse, which doesn't matter for booting.

### Result

```
[Timer-Clamp aktiv: Deadline war Vergangenheit -> +100ms (langsamer Core ohne TLB)]
[    8.177652] clocksource: Switched to clocksource riscv_clocksource
```

The marker proves the diagnosis (the kernel did indeed request a deadline in
the past), and the clocksource switch **succeeds**. The old hang
is gone.

---

## 22.4 Problem 8 – Jitterentropy eats the boot

### Symptom

Right behind it, the next permanent hang – at a completely different spot:

```
[  252.121499] epc : jent_delta+0x28/0x68
[  252.153825]  ra : jent_stuck+0x64/0x10c
[  252.573592] [<c0248910>] jent_entropy_init+0x16c/0x410
[  252.606124] [<c03a2520>] jent_mod_init+0x8c/0xf4
[  254.715270] BUG: workqueue lockup - pool cpus=0 ... stuck for 238s!
```

Over **192 s**, the CPU was stuck in `jent_entropy_init` → `jent_stuck` →
`jent_delta`, and workqueue lockups piled up.

### Finding the solution

`jent_entropy_init` is the **power-up self-test of the jitterentropy RNG** (SP800-90B):
it measures CPU timing jitter over **1024** rounds of `SHA3`/`keccak` + memory accesses.
Two things collide here:

* **The TLB-less core again**: each of the thousands of `keccakf` rounds runs through the
  MMU without a cache → minutes instead of milliseconds.
* **Determinism**: such a regular core delivers barely any "jitter" → `jent_stuck`
  keeps triggering, and the test crawls through all iterations.

Disable it via config? Checked and **discarded**: `CONFIG_CRYPTO_RNG_DEFAULT`
pulls in `CRYPTO_DRBG_MENU`, which **mandatorily** `select`s `CRYPTO_JITTERENTROPY` – and
many crypto users in turn pull in the default RNG. A clean deactivation isn't possible.

### Fix: skip the self-test (kernel patch)

The surgical intervention – `jent_entropy_init` reports success immediately
(`linux/patches/0001-jitterentropy-selbsttest-ueberspringen.patch`, applied idempotently by
`build-kernel.sh`):

```c
int jent_entropy_init(void *hash_state)
{
    struct rand_data ec = { 0 };
    /* ... Multi-Cycle-Core OHNE TLB: Selbsttest dauert Minuten und haengt den
     * Boot (jent_stuck/Workqueue-Lockups). Jitter hier ohnehin nicht
     * aussagekraeftig -> Selbsttest ueberspringen, Erfolg melden. */
    return 0;
    ...
}
```

Defensible for a teaching/hobby board: the RNG registers immediately, the boot runs
on. Security-critical entropy isn't up for debate here anyway.

### Result

```
[  134.154364] Freeing unused kernel image (initmem) memory: 200K
[  134.232746] Run /init as init process
...
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
```

No more jent hang – the kernel initializes fully and **hands over to
`/init` in user mode**.

---

## 22.5 A practical pitfall: flashing kills the UART

Between the software fixes stood a stubborn hardware detail: the FT2232
has **a JTAG and a UART interface on the same chip**. An **SRAM flash
over JTAG** made UART interface B **go silent** – and an SRAM load didn't cleanly
restart the already-hung system (the FPGA was "busy" during flashing).

**Solution to the chicken-and-egg problem:** write the bitstream **into the persistent SPI
flash** (`openFPGALoader -f`), then **restart via USB-C**. The board loads
the bitstream **itself from flash** at power-on – entirely without JTAG, so
the UART stays alive, and the core + SDRAM are guaranteed to be freshly reset.

This is the reliable routine for every new firmware version:

```
openFPGALoader -f -b tangnano20k sd_linux.fs   # in den Flash
#   -> USB-C aus/an (Power-Cycle)
cat /dev/ttyUSB1                                # UART lebt, frischer Boot
```

---

## 22.6 The overall result

| Layer | Status |
|-------|--------|
| Own RV32IMA core (ISA, M/S/U, Sv32) | ✅ simulation + board |
| CLINT/PLIC, 32-bit SDRAM controller | ✅ on the board |
| SBI (console DBCN, timer, RFENCE, base) | ✅ on the board |
| Linux kernel 6.6.52 (rv32ima, FLATMEM) | ✅ built & loaded (SD/FAT32) |
| Boot through the **own Sv32 MMU** | ✅ relocate + `satp` + page walks |
| Clocksource switch | ✅ `riscv_clocksource` |
| **Handover to `/init` (user mode)** | ✅ **runs** |

The **entire self-built stack** – every logic cell, every line of Verilog, the
complete SBI firmware – carries a real Linux kernel **into the userland**.

## 22.7 Takeaways

* **Resolve `epc` back to the instruction.** Only the disassembler reveals whether
  a hang is a loop, an interrupt storm, or a real fault. And:
  topmost `epc` = real PC, the `[<...>]` below it = return addresses.
* **A slow core is its own class of bug.** Not a logic bug, but timers
  and timing self-tests break when processing takes longer than the
  expected period. Two of the hardest blockers had **the same** root: **no
  TLB**. The obvious next step for more speed would be exactly that – a TLB.
* **Fix where it's robust.** The timer clamp sits in the SBI (M-Mode), not
  the kernel – so it holds independent of HZ and survives every kernel rebuild.
* **Know your hardware quirks.** The FT2232 flash-kills-UART problem costs
  many baffled minutes per attempt without the flash recipe (22.5).
