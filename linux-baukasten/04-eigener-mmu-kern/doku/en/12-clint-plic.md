# Chapter 12 – CLINT & PLIC: Timer and Interrupts (M6)

The processor can now compute and translate everything – but it has no
**sense of time** and notices nothing of the outside world. Milestone M6 adds
two small but indispensable peripheral blocks: **CLINT** (timer +
software interrupt) and **PLIC** (external interrupts). Files: `clint.v`,
`plic.v`.

## 12.1 Why a timer? The heartbeat of the operating system

An operating system must regularly "pull the CPU back" in order to switch between processes
(scheduling) and to keep time. For that it needs a **timer
interrupt**: a signal that interrupts the CPU at fixed intervals. Without it
a user program could occupy the CPU forever.

Roughly speaking, one distinguishes three interrupt sources that a RISC-V core must know:
- **Timer** – "time is up" (CLINT, `mtime`/`mtimecmp`),
- **Software** – "another context or core wants to wake me" (CLINT, `msip`),
- **External** – "a device is signaling" (PLIC, e.g. UART, network, keyboard).

Exactly these three are served jointly by CLINT and PLIC.

## 12.2 The CLINT

The **CLINT** (Core-Local Interruptor) delivers two things:
- the **machine timer** (`mtime` and `mtimecmp`),
- the **software interrupt** (`msip`).

**The timer** consists of two 64-bit counters:
- `mtime` – counts up without interruption (for us +1 per clock, i.e. at 27 MHz).
- `mtimecmp` – a compare value that software sets.

The rule: **as soon as `mtime ≥ mtimecmp`, the timer interrupt fires** (the bit
`MTIP` in `mip`). If you want to "be woken again in 1 ms", you set
`mtimecmp = mtime + (27000)` (27 MHz → 27000 clocks = 1 ms).

```verilog
always @(posedge clk) begin
    mtime <= mtime + 1;                 // Zeit läuft
    mtip  <= (mtime >= mtimecmp);       // Interrupt, wenn Vergleichswert erreicht
end
```

📐 **Diagram – the timer fires:**

```
   mtime      0 ─── steigt ───► ... ─────► mtimecmp ──► ...
                                              │
   mtip   ___________________________________▔▔▔▔▔▔▔▔  ← Interrupt ab hier
```

The `msip` part is even simpler: a single bit that software sets and clears.
It serves to trigger a **software interrupt** – in a multicore system to
wake another core (inter-processor interrupt), for us above all as a
testable, always-triggerable interrupt.

**Memory layout of the CLINT** (base 0x0201_0000):

| Offset | Register | Width | Meaning |
|--------|----------|--------|-----------|
| `+0x0000` | `msip` | 32 bit | bit 0 = software interrupt on/off |
| `+0x4000` | `mtimecmp` | 64 bit | compare value (two 32-bit words) |
| `+0xBFF8` | `mtime` | 64 bit | running time (two 32-bit words) |

⚠️ **Pitfall (real).** `mtimecmp` is **all-ones** after reset (as large as possible), so that
the timer does not fire immediately. If you want to use it, you must set the **upper**
word to 0 – otherwise the compare value stays huge and the timer never fires. This
bug cost a while of searching in the first timer test.

💡 **Background – the 64-bit write.** Because `mtime` and `mtimecmp` are 64 bits wide
but the bus is 32 bits, you write them in **two halves**. The clean
order: first set the upper word to all-ones (or a safely large value),
then the lower word, then the upper to the real value. This way the compare
condition is never accidentally true for a fraction of a microsecond.

## 12.3 The PLIC

The **PLIC** (Platform-Level Interrupt Controller) collects **external**
interrupts (from devices, e.g. UART) and passes the most important one on to the CPU.
It governs:
- **priority** of each source,
- **enable** per source,
- **threshold**: only interrupts above the threshold get through,
- **claim/complete**: the CPU "takes" the interrupt (claim → learns the source)
  and reports after processing "done" (complete).

The **claim/complete cycle** is the centerpiece and runs like this: several devices
can be pending at the same time. When the CPU reads the **claim register**, the PLIC
names the number of the highest-priority pending source *and* marks it as "in
processing" (so it does not fire again while it is running). After handling,
the CPU writes the same number back into the **complete register** – only then may this
source trigger an interrupt again. This prevents a not-yet-acknowledged interrupt
from creating an endless loop of traps.

Our PLIC is kept minimal (one context, sources 1..7) – for our system with
an SBI console it is hardly needed, but it belongs to a complete SoC.

**Memory layout of the PLIC** (base 0x0C00_0000, simplified register set):

| Offset | Register | Meaning |
|--------|----------|-----------|
| `+0x000004 .. +0x00001C` | `priority[1..7]` | priority per source 1..7 |
| `+0x001000` | `pending` | bitmask of pending sources |
| `+0x002000` | `enable` | bitmask of enabled sources (context 0) |
| `+0x200000` | `threshold` | threshold for context 0 |
| `+0x200004` | `claim/complete` | read = claim, write = complete |

## 12.4 How the interrupts reach the CPU

CLINT and PLIC drive three interrupt lines into the core (which we already
prepared in M4):
```verilog
rv32ima_mmu_core cpu(
    .irq_timer(mtip),      // von der CLINT
    .irq_soft (msip),      // von der CLINT
    .irq_ext  (meip),      // vom PLIC
    ...);
```
In the core these lines set the corresponding bits in `mip`. If the matching
interrupt is enabled in `mie` and globally allowed (`mstatus.MIE`), the CPU triggers
a **trap** (see [Chapter 10](10-privilegien-csr-traps.md)) – it jumps
into the handler. This is how a hardware signal becomes a controlled jump into the
software.

The whole path from source to trap looks like this:

```mermaid
flowchart LR
  TQ["mtime greater than or equal to mtimecmp"] --> CL1["CLINT · line mtip"]
  SQ["write to msip"] --> CL2["CLINT · line msip"]
  EQ["device · e.g. UART"] --> PL["PLIC · priority and claim · line meip"]
  CL1 --> P7["mip bit 7 · MTIP"]
  CL2 --> P3["mip bit 3 · MSIP"]
  PL --> P11["mip bit 11 · MEIP"]
  P7 --> GATE["per bit · enabled in mie · and mstatus MIE globally allowed"]
  P3 --> GATE
  P11 --> GATE
  GATE -->|condition met| TRAP["trap · mcause set · jump into handler"]
  GATE -->|blocked| WAIT["stays pending · waits"]
```

The three `mip` bits and their partners in `mie` are the central interface:

| Bit | Name | `mip` (pending) | `mie` (enable) | Source | mcause on trap |
|-----|------|-----------------|----------------|--------|-----------------|
| 3 | Software | MSIP | MSIE | CLINT `msip` | `0x8000_0003` |
| 7 | Timer | MTIP | MTIE | CLINT `mtime`/`mtimecmp` | `0x8000_0007` |
| 11 | External | MEIP | MEIE | PLIC | `0x8000_000b` |

The top bit (31) in `mcause` is set because it is an **interrupt** (in
contrast to a synchronous exception, where bit 31 = 0).

## 12.5 The interrupt priority in the core

Several interrupts can be pending at the same time. RISC-V prescribes an order
(external > software > timer, M before S). The core selects the highest-priority
enabled and non-delegated interrupt:
```verilog
if      (irq_m[11]) irq_num = 11;   // Maschinen-extern
else if (irq_m[3])  irq_num = 3;    // Maschinen-Software
else if (irq_m[7])  irq_num = 7;    // Maschinen-Timer
else if (irq_s[9])  irq_num = 9;    // Supervisor-extern
// ... usw.
```
This `if/else` chain is priority logic in its purest form: the first matching
bit wins, the rest stay and are handled in the next pass. Because
machine interrupts are checked before supervisor interrupts, the firmware
(M-mode) can always retain control, even if the kernel (S-mode) were just processing a
supervisor interrupt.

## 12.6 Delegated supervisor timer – what Linux uses

The Linux kernel runs in S-mode and wants to get its **supervisor timer interrupt**
directly. But only M-mode may set the *machine* timer (CLINT). The
solution is an interplay of M6 and the firmware (M8/[Chapter 16](16-sbi.md)):
the kernel asks via SBI for a timer; the M-mode firmware sets the CLINT and
forwards the machine timer interrupt as a **supervisor timer interrupt** to S
(via delegation + the `STIP` bit). To the kernel it looks like a normal
timer – even though underneath our SBI does the work.

Schematically:

```mermaid
flowchart LR
  K["Linux kernel in S-mode"] -->|SBI set-timer| FW["M-mode firmware · SBI"]
  FW -->|sets mtimecmp| CLINT["CLINT"]
  CLINT -->|MTIP fires| FW2["M-mode trap handler"]
  FW2 -->|clears MTIE · sets STIP| DELEG["delegation to S-mode"]
  DELEG -->|appears as supervisor timer| K
```

## 12.7 Verification: self-checking, 3/3

The test (`test_m6.c`) uses a C interrupt handler (GCC attribute
`interrupt("machine")`, which automatically saves the context and does `mret`) and checks
three interrupts:
- **Timer** (mcause 0x8000_0007),
- **Software** (0x8000_0003),
- **External PLIC interrupt** (0x8000_000b) with claim/complete.

🔧 **Practice:**
```bash
./sim_m6.sh      # erwartet: PASS 3/3
```

💡 **Background – `interrupt("machine")`.** This GCC attribute turns a
normal C function into a full-fledged interrupt handler: the compiler inserts at the
beginning the saving of all used registers and at the end an `mret`. This way you can
write interrupt handlers comfortably in C – a tool that accompanies us up to the SBI.
A typical timer handler, commented:
```c
// Maschinen-Interrupt-Handler: Compiler rettet Register und macht mret selbst
void __attribute__((interrupt("machine"))) trap_handler(void) {
    unsigned long cause;
    asm volatile("csrr %0, mcause" : "=r"(cause));
    if (cause == 0x80000007UL) {        // Maschinen-Timer-Interrupt
        // naechsten Weckruf setzen: mtimecmp = mtime + 27000 (= 1 ms)
        volatile uint64_t *mtime    = (uint64_t*)0x0200BFF8;
        volatile uint64_t *mtimecmp = (uint64_t*)0x02004000;
        *mtimecmp = *mtime + 27000;     // sonst feuert der Timer sofort erneut
    }
}
```

## 12.8 Summary

- M6 brings **CLINT** (machine timer `mtime`/`mtimecmp` + software IRQ `msip`)
  and **PLIC** (external interrupts, priority/enable/threshold/claim).
- The timer fires as soon as **`mtime ≥ mtimecmp`** – that is the heartbeat for
  scheduling.
- CLINT/PLIC drive the **interrupt lines** of the core; these set `mip` bits
  (3/7/11), and with `mie` + `mstatus.MIE` they become **traps**.
- The **PLIC claim/complete cycle** prevents repeated firing of the same
  source.
- The **delegated supervisor timer** (via SBI) is exactly what Linux needs.
- **Pitfall:** zero the `mtimecmp` upper word after reset, otherwise the timer never fires.
- Verified **self-checking: 3/3**.

Now the core has computing power, memory management and a sense of time. What is missing is
*enough memory* – the 8 MB SDRAM. We fetch that in the next chapter.

---

*Continue with [Chapter 13 – SDRAM: Physics and Controller (M7/M9b.2)](13-sdram.md).*
