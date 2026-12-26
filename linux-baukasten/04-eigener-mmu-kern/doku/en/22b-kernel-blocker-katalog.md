# Chapter 22b – The Complete Blocker Catalog: Eight Bugs Between Kernel and Console

[Chapter 22](22-linux-boot-geschafft.md) showed the goal – `Run /init as init
process` – and told two of the eight blockers (the clocksource hang and
jitterentropy) in detail. This chapter is the **complete record**: every single
blocker on the path from the freshly built kernel image to the running console,
following the same scheme **Problem → Analysis → Solution**, with the **real logs**
from the board and the fixes step by step.

One thing up front, because it is the most important lesson of the whole chapter:
**the two hardest bugs ran flawlessly in simulation.** They only occurred on the
real FPGA. A simulator checks the *logic* of a Verilog model; it does not check what
synthesis makes of it, and it does not reproduce every single 1-clock race of a
multicycle core under the exact access pattern that a 5 MB kernel generates. Anyone
who only simulates never finds this class of error.

That is why this chapter does not begin with a bug, but with the **tool** that made
them visible at all.

---

## 22b.1 The diagnostic tools: debugging without a JTAG debugger

For this self-built SoC there is no gdb stub, no OpenOCD register peek into the
running core. There is a serial line and six LEDs. From that a small diagnostic
workshop was built:

**1. The PC sampler (M-timer).** The boot firmware (`boot_sd.c`) arms a machine
timer that fires every few milliseconds – even while Linux runs in S-mode
(M interrupts always take effect as long as `priv < M`). The handler prints the
interrupted program counter (`mepc`) plus a flag `b/p` (bare/paging, from `satp`).
This produces a **trace of where the kernel currently is**.

**2. The dedup trick (a hard-won detail).** The first version printed *every*
sample. That had two fatal side effects:

* It **flooded the UART** (~10,000 chars/s) and silenced the FT2232 bridge – "board
  silent" was then not a CPU hang at all, but a bridge wedge.
* Even worse: a timer IRQ firing *into* a tight store loop (`clear_bss`)
  **distorted its flow** – the PC seemed to stick for 175 s at an address that in
  truth ran through in milliseconds.

The solution: print the PC **only on change**, plus a rare heartbeat. Only then was
the trace credible.

**3. The hardware wedge detector (LEDs).** In parallel, a register in the board top
counts the instruction fetches (`fetch_stb = mem_valid & mem_instr & mem_ready`) and
latches the FSM state of the core at each new stall maximum. The result goes to the
LEDs:

```
led = ~{ pll_lock, fetch_heartbeat, wedge_state[3:0] };
```

This is CPU-**independent**: even if the core hangs completely and nothing more comes
over the UART, the LEDs show *whether* it is still fetching instructions and *in which
FSM state* it last got stuck. These four LED bits later solved the central bug.

**4. The replica firmware.** When suspicion fell on a particular kernel phase
(e.g. `clear_bss`), this phase was **rebuilt** as a tiny bare-metal firmware and
measured in isolation – without Linux, without SD loading, booting immediately. This
way "core+SDRAM are to blame" could be cleanly confirmed or ruled out.

**5. The hardware rule that runs through everything:** The FT2232 is a dual chip
(ttyUSB0 = JTAG, ttyUSB1 = UART). A JTAG flash over ttyUSB0 silences ttyUSB1 until
**USB-C is unplugged and plugged back in once**. Every board iteration therefore
follows: *first flash (UART port closed), then power-cycle, then read along.*

With this workshop at our back – here are the eight blockers.

---

## 22b.2 Blocker 0 – The relocation trap: when the diagnostics steal the error

### Symptom

After enabling the MMU it was immediately over. With the sharpest diagnostic setting
(`medeleg = 0` – *all* exceptions land in M-mode for inspection) the following fired
at the same moment:

```
[M-TRAP] mcause=0x0C (Instruction Page Fault) mepc=0x80000098 satp=0x80080528
```

### Analysis

`mcause 0x0C` is an **Instruction Page Fault**, and `mepc=0x80000098` points to the
first instruction *after* the `csrw satp` in the kernel head. A manual walk through the
page table (the firmware can do this) showed: the entry for this address was simply
`0x00000000` – **unmapped**.

This looks like a bug, but it is **by the kernel's design**. The RISC-V Linux head code
uses a relocation trick: it loads `satp` with a trampoline page table that maps **only
the virtual** kernel region, not the physical identity. The next fetch at the physical
address *is supposed to* fault; the previously set `stvec` catches this fault in S-mode
and thereby jumps to the **virtual** continuation. The fault is the springboard.

```
0x90  sfence.vma
0x94  csrw satp, a0        ; Paging an (Trampolin)
0x98  auipc a0, 0          ; erster Fetch danach -> SOLL faulten
```

With `medeleg = 0`, M-mode stole exactly this fault. The S-mode handler never got it –
**the relocation could never happen.**

### Solution

The Instruction Page Fault (bit 12) **must be delegated to S**, together with the other
fault causes that Linux handles itself:

```c
medeleg = 0xB1FB;   // Bits 0,1,3,4,5,6,7,8,12,13,15
// delegiert u.a. Bit12 = Instruction Page Fault (Relocation!)
// NICHT delegiert: Bit2 Illegal (Diagnosenetz), Bit9 S-ecall (=SBI), Bit11 M-ecall
```

With that the M-trap was gone, and the relocation took effect. **Lesson:** a diagnostic
mode that catches *everything* can destroy the normal function it is meant to observe.
The right setting delegates the expected faults and catches only the *unexpected* ones.

---

## 22b.3 Blocker 1 – The A_LOW handshake deadlock (the central bug)

### Symptom

After the relocation fix the kernel ran on – and then came to a **hard** stop. No SBI
call, no trap, no reaction to interrupts. The PC sampler fired one last hit right after
paging was activated and then: silence.

```
0xC0000098p        <- 1 Sample, Paging an
(dann nichts mehr)
```

That the M-timer did *not* fire after that was the decisive clue: the core did not even
reach an instruction boundary where an interrupt could take effect. A **hard wedge**.

### Analysis: the LEDs reveal the state

Here the LED wedge detector paid off. After the hang the board read:

```
LED6 an      pll_lock = 1          (Takt lebt)
LED5 statisch Fetch-Heartbeat steht (CPU holt KEINE Befehle mehr)
LED1 an, LED4/3/2 aus  ->  wedge_state = 0b0001 = 1 = S_FWAIT
```

`S_FWAIT` is the state in which the core waits for the `mem_ready` of an **instruction
fetch**. It waits forever. Facing it was the SDRAM adapter – and its FSM had a state
`A_LOW` with this line:

```verilog
A_LOW: if (!mem_valid) astate <= A_IDLE;   // <-- die Falle
```

The adapter was thus waiting for the core to pull `mem_valid` to 0. But during the
**Sv32 page walk** the core sets, in the states `S_TR_L1W/L2W`, in the same clock
`mem_valid <= 0` and – via the `do_dispatch` path – `mem_valid <= 1`. In Verilog these
are non-blocking assignments: the last one wins, `mem_valid` **stays high**. The adapter
never saw the deassertion:

```
Kern (S_FWAIT):      wartet auf mem_ready vom Adapter
Adapter (A_LOW):     wartet auf !mem_valid vom Kern
                     -> keiner gibt nach = Deadlock
```

This hit **every translated access** – the very first paging fetch after the relocation
(around `0xC0000098`) hung. In simulation it **never** occurred, because the core-only
testbenches (`test_mmu_exec`) do not contain this A_LOW adapter at all.

That it was not a throughput problem was proven by the replica firmware
`boot_sdramloop.c`, which rebuilt `clear_bss` exactly:

```
iter = 0xD2E2 (54002 exakt)   takte = 0x163DE4 (~54 ms)   -> FERTIG
```

Core and SDRAM executed the same write loop flawlessly in 54 ms. The hang was **not**
due to speed, but to the handshake.

### Solution

The adapter must not wait for `!mem_valid`. A **single** gap clock in `A_LOW` is enough
as double-start protection – in it the core acknowledges, in the following `A_IDLE`
`mem_valid` is then up to date:

```verilog
A_LOW: astate <= A_IDLE;   // bedingungslos, genau EIN Takt Luecke
```

The fix went into **both** SoC tops (`soc_linux_top32.v` and `soc_sdlinux_top.v`).
Regression `sim_m9b2`: unchanged `PASS 11/11` (normal accesses and byte RMW continue to
work, no double start).

### Result

Suddenly the kernel ran through the MMU:

```
0xC036EBxx  p     <- virtuelle Adressen, Paging aktiv
[SBI: erster ecall eid=0x00000010]   <- Kernel spricht mit unserer SBI!
```

The kernel reached the SBI base probe and was thus **millions of instructions deep**
into the boot – by far the furthest point until then.

---

## 22b.4 Blocker 2 – `SRA` synthesized logically instead of arithmetically

### Symptom

After the A_LOW fix the kernel hung at a new spot: in `number()`, the integer
formatting of `vsnprintf`, while formatting the very first boot message:

```
pr_info("SBI specification v%lu.%lu detected\n", major, minor);
```

The register dump showed the padding counter `a1` at **~16.7 million**
(`0xFFCF26`), counting down in an infinite loop.

### Analysis

`struct printf_spec` stores `signed int field_width : 24` – a 24-bit bitfield. For
`"%lu"` (without a width specification) `field_width = -1`, i.e. `0xFFFFFF` in 24 bits.
When unpacking, the compiler turns this into `int fw = spec.field_width;` – an `srai`
shift that **should** correctly sign-extend to `-1`.

Suspicion fell on exactly this arithmetic right shift. A micro-test (`boot_sratest.c`)
confirmed it on the silicon:

```
SRAI(0xFFFFFF00, 8)  =  0x00FFFFFF   (FALSCH)
erwartet:               0xFFFFFFFF
```

The line in the core read:

```verilog
3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt) : (x_rs1 >> shamt);
```

In iverilog this is correctly arithmetic. But **`synth_gowin` built a purely logical
shifter from it** – the sign was lost when the signed `>>>` expression was assigned to
the unsigned `reg alu`. `SRAI(0xFFFFFF00,8)` filled the top with zeros instead of ones.

The effect on Linux: `field_width` became `0x00FFFFFF = 16,777,215` instead of `-1`, and
`while (--field_width >= 0)` ran 16.7 million times. The `a1` value `0xFFCF26` was exactly
this `0xFFFFFF` minus the already-counted iterations. The diff tests against PicoRV32
(Volume 1) had never covered negative `SRA` values – which is why the bug remained
invisible until here.

### Solution

Explicit 64-bit sign extension plus logical shift – synthesis-safe:

```verilog
3'b101: alu = f7[5]
    ? (({{32{x_rs1[31]}}, x_rs1} >> shamt) & 32'hFFFFFFFF)
    : (x_rs1 >> shamt);
```

### Result

```
SRAI(0xFFFFFF00, 8) = 0xFFFFFFFF   OK
field_width = -1                   OK
```

`vsnprintf` ran through, and the SBI console printed the first real line. This was –
after A_LOW – the **second silicon bug** that was invisible in simulation.

---

## 22b.5 Blocker 3 – `rdtime` ≠ CLINT `mtime`: time drifts

### Symptom

Further into the boot, then a soft lockup when switching the time source:

```
watchdog: BUG: soft lockup ... timekeeping_notify+0xc8
```

### Analysis

The RISC-V specification requires: the `time` CSR (`rdtime`) **must** deliver the same
counter as the CLINT `mtime`. In our core the internal `cyclecnt` (behind `rdtime`) ran
**from power-on**, the CLINT `mtime` on the other hand **from `resetn`**. Two counters
that diverged by the reset duration. Linux took `rdtime` as the clocksource, but
programmed deadlines against CLINT `mtimecmp` – the two drifted, and
`__clocksource_select → timekeeping_notify` hung.

### Solution

Clock `cyclecnt` with the same `resetn` as the CLINT `mtime` – with that both are
bit-identical:

```verilog
if (!resetn) cyclecnt <= 0;
else         cyclecnt <= cyclecnt + 1;
```

### Result

```
[8.17] clocksource: Switched to clocksource riscv_clocksource
```

The time source switched over cleanly.

---

## 22b.6 Blocker 4 – `FLATMEM` instead of `SPARSEMEM`

### Symptom

```
Kernel panic ... __populate_section_memmap -> memmap_alloc
```

### Analysis

A stack walk traced the panic chain back to `start_kernel → setup_arch →
sparse_init → __populate_section_memmap → panic`. **SPARSEMEM** manages memory in
sections and needs a `mem_map` structure for that, which with only 8 MB RAM (kernel
alone ~5.6 MB) could no longer be accommodated.

### Solution

The flat memory model in the kernel config:

```
CONFIG_FLATMEM_MANUAL=y
# CONFIG_SPARSEMEM_MANUAL is not set
```

`FLATMEM` needs only a single, ~128 KB small `mem_map`.

### Result

```
Memory: 2584K/8192K available (...)
```

The memory model booted through.

---

## 22b.7 Blocker 5 – The console stays silent: `DBCN` instead of legacy `putchar`

### Symptom

The kernel ran (according to the PC sampler) deep into the boot, but **not a single
character** arrived on the serial console.

### Analysis

Our SBI initially implemented only the **legacy** console (`eid=1`, `console_putchar`).
Modern kernels (6.6) address the console, however, via the **DBCN** extension (Debug
Console, `eid = 0x4442434E`). If DBCN is missing, the kernel writes into the void.

### Solution

Implement `EXT_DBCN` in the SBI – including the address conversion (virtual kernel
addresses `≥ 0xC0000000` back to physical):

```c
case EXT_DBCN:            // 0x4442434E
    if (fid == 0) {       // console_write(len, addr_lo, addr_hi)
        unsigned addr = a1;
        if (addr >= 0xC0000000u) addr -= 0x40000000u;  // VA -> PA
        for (...) uart_putc(((char*)addr)[i]);
    }
    // fid 2 = console_write_byte
    // + in probe_extension melden!
```

### Result

```
printk: console [hvc0] enabled
```

The full boot log appeared.

---

## 22b.8 Blocker 6 – No scheduler tick: the timer IRQ must go to S

### Symptom

The console ran, but the kernel time stood still – no periodic tick, no progress in
time-driven phases.

### Analysis

Linux arms its timer via `sbi_set_timer`. The actual interrupt, however, arrives as a
**machine** timer IRQ (MTIP) in M-mode. It must be passed on to S as a **supervisor**
timer IRQ (STIP), otherwise the kernel never sees it.

### Solution

In the M-timer handler, turn off the M-timer and set the S-timer pending; the delegation
is done by `mideleg`:

```c
// im M-Timer-Handler:
csrc mie, MTIE;     // Maschinen-Timer aus
csrs mip,  STIP;    // Supervisor-Timer-Pending setzen
// einmalig: mideleg = 0x222  (STIP an S delegiert)
```

### Result

The kernel tick ran, time-driven boot phases made progress – up to the two last
blockers.

---

## 22b.9 Blockers 7 and 8 – Clocksource clamp and jitterentropy

These two are told in detail in [Chapter 22](22-linux-boot-geschafft.md); here only the
short version, so that the catalog is complete:

* **Blocker 7 – clocksource hang (`timekeeping_notify`).** The multicycle, TLB-less core
  could not process a timer tick within one `HZ=250` period (4 ms) → catch-up interrupt
  storm. **Fix:** a minimum-deadline clamp in the SBI (`MIN_DELTA`) that caps the IRQ
  rate; the clock (`rdtime`) stays exact. → see Chapter 22.3. *(With the TLB from
  [Chapter 24](24-tempo-tlb-takt.md) the cause is defused – the clamp remains as a safety
  net.)*
* **Blocker 8 – jitterentropy.** The power-up self-test (1024 rounds of SHA3 through the
  then TLB-less MMU on a deterministic core) hung `jent_stuck` for over 190 s. Not
  disableable via config. **Fix:** a small kernel patch that makes `jent_entropy_init()`
  `return 0;` early, applied idempotently by the build script. → see Chapter 22.4.

After these eight, the last mark fell:

```
[134.23] Run /init as init process
```

---

## 22b.10 The pattern: why the simulation was not enough

Of the eight blockers (plus the relocation trap), the causes fall into three classes:

| Class | Blocker | visible in iverilog? |
|---|---|---|
| **Synthesis/silicon behavior** | 1 (A_LOW deadlock), 2 (SRA logical) | **no** – only on the FPGA |
| **Core/SBI semantics** | 0 (relocation), 3 (time drift), 5 (DBCN), 6 (timer) | partly (with the right test bed) |
| **Kernel configuration** | 4 (FLATMEM), 7 (clamp), 8 (jent) | no – runtime behavior |

The two most expensive bugs – A_LOW and SRA – belong to the first class. Both were
**demonstrably correct** in the Verilog simulation:

* The **A_LOW deadlock** arose from a 1-clock race of non-blocking assignments that only
  occurred under the exact page-walk access pattern – and the core-only testbenches did
  not have the adapter at all.
* The **SRA bug** was a pure synthesis effect: `synth_gowin` translated a `>>>`
  expression correct in iverilog into a logical shifter.

The consequence for the methodology of this project: simulation proves the *logic*, but
**only the board proves the implementation**. The self-built diagnostic workshop from
22b.1 – PC sampler with dedup, LED wedge detector, replica firmware – was no accessory,
but the prerequisite for finding this error class at all. The LED value
`wedge_state = S_FWAIT` showed in one second what hours of reading source code would not
have shown: *where* the core waits.

> **What to take away:** A bug that does not occur in simulation is not absent – it is
> merely invisible. For logic that goes onto real silicon, observability *in the
> hardware* is needed: a few LEDs and a timer sampler can be worth more than the finest
> testbench.
