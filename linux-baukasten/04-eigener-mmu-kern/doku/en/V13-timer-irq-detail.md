# V13 – A Timer Interrupt End to End (CLINT → Handler), Clock by Clock

[V5](V5-trap-irq-detail.md) dissected the trap and interrupt path of the core,
[G11](G11-interrupts-konzept.md) explained the principle "interrupt" from the ground up, and
[K5](K5-code-clint-plic.md) the CLINT hardware register by register. Here we do
something different: We **play through a single periodic timer tick without a gap**
– from the clock edge at which `mtime` reaches the comparison value, up to the
moment at which the C handler rearms the timer and the hardware returns with `mret`.
Every address, every register, every function name is quoted from the real
project code: [`test_m6.c`](../test_m6.c) (the self-checking CLINT/PLIC test)
and [`clint.v`](../clint.v). Nothing is invented.

So this is not the theory – that is next door – but **the worked
example** with concrete numbers: base `0x02010000`, increment `400`, comparison value
`mtime+400`, and the notorious all-ones trap that otherwise never lets the
timer fire.

## V13.1 Goal: a Periodic Tick

We want the core to be interrupted at a fixed interval, do work (here:
increment a counter), and automatically plan the next tick. The mechanism has
exactly four states that spin in a circle:

1. **Arm:** set `mtimecmp` to a target value in the future.
2. **Wait:** `mtime` runs freely onward and counts up by 1 on every clock edge.
3. **Fire:** as soon as `mtime >= mtimecmp`, the CLINT pulls the line `mtip` high →
   machine timer interrupt (`mcause = 0x8000_0007`) → trap into the handler.
4. **Rearm:** the handler sets `mtimecmp` anew (again into the future) – with that
   `mtip` drops again immediately, and the circle begins anew.

Without step 4 there would be exactly **one** tick and after that a permanent interrupt, because
`mtime` would stay forever `>= mtimecmp`. The "periodic" thus lies solely in the rearm.

## V13.2 The Addresses Involved – All from `test_m6.c`

`test_m6.c` defines the CLINT windows as `volatile` pointers. This is the
memory map with which we work in the following:

```c
#define CLINT       0x02010000u
#define MSIP        (*(volatile unsigned*)(CLINT+0x0000u))
#define MTIMECMP_L  (*(volatile unsigned*)(CLINT+0x4000u))
#define MTIMECMP_H  (*(volatile unsigned*)(CLINT+0x4004u))
#define MTIME_L     (*(volatile unsigned*)(CLINT+0xBFF8u))
```

| Name | Address | Meaning |
|------|---------|-----------|
| `CLINT` | `0x0201_0000` | base of the Core-Local Interruptor |
| `MSIP` | `0x0201_0000` | software interrupt (here not the timer) |
| `MTIMECMP_L` | `0x0201_4000` | comparison value, lower 32-bit word |
| `MTIMECMP_H` | `0x0201_4004` | comparison value, upper 32-bit word |
| `MTIME_L` | `0x0201_BFF8` | running counter, lower word |

These offsets are no coincidence but the SiFive/QEMU convention; `clint.v` says it
in its header comment itself: "0x0000 msip, 0x4000/0x4004 mtimecmp(lo/hi), 0xBFF8/0xBFFC
mtime(lo/hi)". The upper part of the counter (`MTIME_H` at `0xBFFC`) is not read at all in the
test – with a clock counter that grows by 1 per clock, the lower word suffices for the
short simulation run.

## V13.3 Where the Values Come From – `clint.v` in Numbers

The actual counter and the comparison live in `clint.v`. Two lines carry the
whole timer logic:

```verilog
reg [63:0] mtime, mtimecmp;
...
mtime <= mtime + 64'd1;        // jeder Takt: +1
...
assign mtip = (mtime >= mtimecmp);
```

`mtime` is thus a simple 64-bit counter that grows by 1 with every rising clock edge
(comment in the code: "mtime zählt 1/Takt (für die Simulation schnell genug)").
The interrupt signal `mtip` is pure combinational logic: a `>=` comparison that **stays
true** as long as the counter has reached or exceeded the comparison value. There
is no edge, no latch – `mtip` is exactly 1 when `mtime >= mtimecmp`.

The writing of the comparison registers is decoded by `clint.v` via the lower address bits:

```verilog
wire [15:0] off = addr[15:0];
...
if (wen) case (off)
    16'h4000: mtimecmp[31:0]  <= wdata;
    16'h4004: mtimecmp[63:32] <= wdata;
    ...
```

A write to `MTIMECMP_L` (offset `0x4000`) thus lands in the lower 32 bits
of `mtimecmp`, a write to `MTIMECMP_H` (`0x4004`) in the upper. Exactly these
two writes are what the C code needs – nothing more.

## V13.4 ⚠️ The All-Ones Trap

Now the project fact that everyone stumbles over who touches the CLINT for the first
time. `clint.v` initializes `mtimecmp` to **all ones**:

```verilog
initial begin mtime=0; mtimecmp=64'hFFFFFFFFFFFFFFFF; msip=0; end
...
if (!resetn) begin mtime<=0; mtimecmp<=64'hFFFFFFFFFFFFFFFF; msip<=0; end
```

This is deliberate: `mtimecmp = 0xFFFF_FFFF_FFFF_FFFF` is the largest possible 64-bit
value, so `mtip = (mtime >= mtimecmp)` is practically never true. The timer is after reset
**mute**, until software arms it – exactly right so that a tick does not burst in
already at power-up.

The trap: If you write from C only the lower word (`MTIMECMP_L = MTIME_L + 400`),
the **upper** word remains at `0xFFFF_FFFF`. Then `mtimecmp` ≈
`0xFFFF_FFFF_0000_0190` – still astronomically large, and `mtime` (which starts at 0
and grows by 1 per clock) never reaches this value in its life. **The timer never fires.**

That is why `test_m6.c` **first** zeroes the upper word and only then the lower:

```c
CSRS(mie, (1u<<7));        /* MTIE */
MTIMECMP_H = 0u;           /* oberes Wort nullen (Init = all-ones!) */
MTIMECMP_L = MTIME_L + INC;
```

The comment in the source says it literally: *"oberes Wort nullen (Init = all-ones!)"*.
After `MTIMECMP_H = 0` the comparison value is `0x0000_0000_0000_0190` (= 400 plus the
current `mtime` reading), and `mtime` reaches that easily in a few hundred clocks.

💡 **Key takeaway.** With a 64-bit `mtimecmp` that is all-ones after reset, it *always*
holds: first set (or zero) `*_H`, then `*_L`. The order is otherwise also
the safe one – in real RISC-V practice, when counting up you first write `H` to
a guaranteed-large value so that during the two-word write there is no
accidental early tick.

## V13.5 The Setup in `main()` – Step by Step

This is how `test_m6.c` sets up the timer. Every line has its purpose:

```c
void main(void){
    ps("M6\n");
    CSRW(mtvec, (unsigned)&m_isr);   /* 1: Handler-Adresse eintragen   */
    CSRS(mstatus, (1u<<3));          /* 2: globales MIE (mstatus.MIE=1) */

    /* --- Timer-Interrupt --- */
    CSRS(mie, (1u<<7));              /* 3: MTIE freigeben (mie Bit 7)   */
    MTIMECMP_H = 0u;                 /* 4: all-ones-Falle entschärfen   */
    MTIMECMP_L = MTIME_L + INC;      /* 5: scharf stellen (INC=400)     */
    while (tcount < 3u) { }          /* 6: auf 3 Ticks warten           */
    CSRC(mie, (1u<<7));              /* 7: Timer wieder aus             */
    CHK(tcount >= 3u);
    ...
```

The three CSR macros are thin inline-assembler wrappers:

```c
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))  // Bits setzen
#define CSRC(csr,v) __asm__ volatile("csrc "#csr",%0"::"r"(v))  // Bits löschen
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))  // ganzes CSR schreiben
```

What each step accomplishes – and how it contributes to the four conditions from [V5.7](V5-trap-irq-detail.md)
(pending, enabled, globally allowed, level matches):

| # | Code | CSR/Register | Effect |
|---|------|--------------|---------|
| 1 | `CSRW(mtvec, &m_isr)` | `mtvec` | trap handler address (direct mode, [V5.5](V5-trap-irq-detail.md)) |
| 2 | `CSRS(mstatus, 1<<3)` | `mstatus.MIE` | **globally allowed** – M interrupts armed (condition 3) |
| 3 | `CSRS(mie, 1<<7)` | `mie.MTIE` | **enabled** – timer bit (condition 2) |
| 4 | `MTIMECMP_H = 0` | `mtimecmp[63:32]` | defuse all-ones trap |
| 5 | `MTIMECMP_L = MTIME_L+400` | `mtimecmp[31:0]` | comparison value into the near future |

After step 5 all switches are set. Now it is only a question of
clocks until `mtime` reaches the comparison value.

📐 **Calculation of the comparison value.** Suppose that when reading `MTIME_L` the
counter stands at `mtime = N`. Then step 5 writes `mtimecmp = N + 400`. Between the
read and the firing at least ~400 clocks thus elapse. With the simple 1/clock
counter that means: The trap comes after about 400 simulation clocks – small enough
that the self-checking run sees three ticks in seconds, large enough that the
handler runs cleanly to its end before the next tick is due.

## V13.6 The Moment of Firing – `mtip` Becomes 1

Now we zoom in on the one clock edge at which the counter reaches its goal.
`clint.v` computes purely combinationally:

```verilog
assign mtip = (mtime >= mtimecmp);
```

As long as `mtime < N+400`, `mtip = 0`. In the clock in which `mtime` jumps from `N+399` to
`N+400`, `mtime >= mtimecmp` becomes true and **`mtip` goes to 1**. This
line is in `tb_m6.v` wired directly to the CPU input `irq_timer`:

```verilog
clint u_clint(.clk(clk), ..., .mtip(mtip), .msip_o(msip));
rv32ima_mmu_core cpu (..., .irq_timer(mtip), .irq_soft(msip), .irq_ext(meip));
```

In the core, the logic from [V5.4](V5-trap-irq-detail.md) mirrors `irq_timer` into the
standard `mip` bit 7 (MTIP):

```verilog
wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                     | ...
                     | (irq_timer ? 32'h00000080 : 0)   // Bit 7 = MTIP
                     | ...
```

And only now do the four conditions from V5.7 mesh:

- **pending:** `mip_live[7] = 1` (because `irq_timer = mtip = 1`). ✅
- **enabled:** `mie[7] = 1` (step 3 above). ✅
- **globally allowed:** core runs in M with `mstatus.MIE = 1` (step 2). ✅
- **level matches:** the machine timer is not delegated (`mideleg[7]=0`) → always M. ✅

`irq_act = mip_live & mie` thus has bit 7 set, `irq_num = 7`, `take_irq = 1`.
The core accepts the interrupt at the next `S_FETCH` boundary.

## V13.7 The Trap Entry – What the Hardware Does in One Edge

This is the inline path from [V5.7](V5-trap-irq-detail.md), here with our concrete
values. In a single clock edge the core writes:

| CSR/Register | before | after |
|--------------|--------|---------|
| `mepc` | – | `pc` of the instruction that *would have* just been fetched |
| `mcause` | – | `0x8000_0007` (int=1, cause=7 = Machine Timer) |
| `mtval` | – | 0 |
| `mstatus.MPIE` | = old MIE (=1) | saved |
| `mstatus.MIE` | 1 | **0** (no nested ticks in the handler) |
| `mstatus.MPP` | – | M (previous level) |
| `priv` | M | M |
| `pc` | running program | `mtvec` → `m_isr` |

⚠️ **`mepc` is the current `pc`, not `pc+4`.** On the interrupt no
instruction had yet been executed (we are at the start of `S_FETCH`), therefore `mepc <= pc` – the
interrupted instruction is fetched normally after `mret`. This is the difference
from the `ecall` in [V4](V4-sbi-aufruf-detail.md), where the handler must compute `mepc += 4`.
Here the handler **must not** touch `mepc`, otherwise it would skip an instruction.

Because the hardware pulls `mstatus.MIE` to 0 on entry, the handler is protected against
further timer ticks until `mret` restores `MIE` from `MPIE`. That is
important: There is exactly one handler run per tick.

## V13.8 The C Handler – `m_isr` with `interrupt("machine")`

Now `m_isr` runs. The GCC attribute `interrupt("machine")` ensures that the
compiler **itself** generates the prologue (save all used registers), the epilogue
(restore), and at the end an **`mret`** instead of a normal `ret` – a
pure C interrupt handler, without a hand-written assembler trampoline like in
[V4](V4-sbi-aufruf-detail.md):

```c
void __attribute__((interrupt("machine"))) m_isr(void){
    unsigned c; __asm__ volatile("csrr %0, mcause":"=r"(c));
    if (c & 0x80000000u) {                 /* oberstes Bit: Interrupt? */
        unsigned code = c & 0xffu;
        if (code==7u) {                     /* Maschinen-Timer         */
            tcount++;
            MTIMECMP_L = MTIME_L + INC;      /* neu scharf stellen      */
        } else if (code==3u) {              /* Maschinen-Software      */
            MSIP = 0u; sflag = 1u;
            CSRC(mie, (1u<<3));
        } else if (code==11u) {             /* extern (PLIC)           */
            ...
        }
    }
}
```

The timer branch is tiny and does exactly two things:

1. **`tcount++`** – the "payload". In a real operating system, this is where the
   advancing of the system time and the scheduler tick would stand; here it is the counter by which
   the test measures success (`tcount` is `volatile`, so that the `while` loop in
   `main` sees the change).
2. **`MTIMECMP_L = MTIME_L + INC`** – the **rearm**. The handler reads the *current*
   `mtime` reading and places the next comparison value again `INC = 400` clocks into the
   future.

🔧 **Why the rearm drops `mtip` immediately.** The moment
`MTIMECMP_L = MTIME_L + 400` is written, `mtimecmp` is again larger than the
current `mtime` → `(mtime >= mtimecmp)` becomes false → **`mtip` goes to 0**. If the
handler did not do this, `mtip` would stay 1 constantly, and after the `mret` (which sets `MIE` back to 1)
the next trap would be due immediately – an endless trap loop in which no
foreground code would run anymore. The rearm is thus not optional but mandatory.

Note also: The handler checks **first** `c & 0x80000000u` (is it an
interrupt at all and not an exception?) and **then** `code = c & 0xff`. Exactly the encoding
from [V5.3](V5-trap-irq-detail.md): top bit = int flag, lower bits = cause. For
the machine timer that is `0x8000_0007`, so `code == 7`.

## V13.9 The Return – `mret`

At the end of `m_isr` there is no visible `return` with a hardware relation – the `mret`
was inserted by the compiler because of `interrupt("machine")`. It reverses the saving from
V13.7 exactly (see [V5.6](V5-trap-irq-detail.md)):

| Register | Action on `mret` |
|----------|-------------------|
| `mstatus.MIE` | ← `MPIE` (was 1) → interrupts armed again |
| `mstatus.MPIE` | ← 1 |
| `mstatus.MPP` | ← U (spec: lowest level) |
| `pc` | ← `mepc` → the interrupted instruction is fetched afterward |

After that the core is exactly in the state from before the tick – except that `tcount` stands 1 higher
and `mtimecmp` already carries the next appointment. As soon as `mtime` is again `+400`
clocks further, `mtip` fires again, and the circle from V13.1 closes.

## V13.10 The Whole Sequence as a Sequence Diagram

```mermaid
sequenceDiagram
    participant T as CLINT
    participant HW as Core
    participant ISR as m_isr
    participant M as main
    M->>T: MTIMECMP_H=0, arm MTIMECMP_L = mtime+400
    Note over T: mtime counts up 1/clock
    T->>T: mtime greater-equal mtimecmp, mtip = 1
    T->>HW: irq_timer = 1, mip_live bit 7 = MTIP
    HW->>HW: take_irq, irq_num=7, mepc←pc, mcause←0x80000007
    HW->>HW: MPIE←MIE, MIE←0, MPP←M, pc←mtvec
    HW->>ISR: jump to m_isr, GCC prologue saves registers
    ISR->>ISR: read mcause, bit31 and code==7, timer
    ISR->>ISR: increment tcount
    ISR->>T: MTIMECMP_L = mtime+400 REARM, mtip drops to 0
    ISR->>HW: GCC epilogue and mret
    HW->>M: MIE←MPIE, pc←mepc, on as if nothing had happened
    Note over T: mtime runs on until the next plus 400
```

## V13.11 The Same as a Time/Clock Diagram

The horizontal axis is time in `mtime` clocks; assuming `main` reads at the
arming `mtime = N`:

```
 mtime:   N        N+200       N+400                 N+800
          |----------|-----------|----------->|---------|----------->
                                 ^feuert                ^feuert
 mtimecmp: ========= N+400 ===============>|== N+800 ===========>|
                                           ^Rearm im ISR         ^Rearm
 mtip:    ______________________________|‾|_________________|‾|______
                                        (1 Takt, dann Rearm) (1 Takt)
 mstatus
   .MIE:  ‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾|___|‾‾‾‾‾‾‾‾‾‾‾‾‾|___|‾‾‾‾‾‾
                                        (0 im Handler)     (0 im Handler)
 tcount:  0 ----------------------------> 1 -------------> 2 ------->
```

Reading: `mtimecmp` is a staircase that jumps up by `INC = 400` at every tick
(the rearm). `mtip` is 1 for only a tiny moment – from reaching the
comparison value until the handler sets `mtimecmp` anew. `mstatus.MIE` drops on the
trap entry to 0 and comes back to 1 with `mret`. `tcount` rises by 1 per tick;
exactly that is what `main` waits for with `while (tcount < 3u)`. The distance between two
firing edges is a constant `INC` clocks – **that is the "periodic".**

## V13.12 The Path to S-Mode (with Linux)

In the test everything runs in M-mode: The machine timer hits `m_isr` directly. Under Linux
the timer tick is the **scheduler's**, and it should arrive in **S-mode**, not
at the firmware. For this there are two paths, both already laid out in this project:

- **Delegation** ([V5.8](V5-trap-irq-detail.md)): If `mideleg[5]` (supervisor timer) is set,
  a supervisor timer interrupt (`scause = 0x8000_0005`) lands directly in `stvec`,
  and the kernel returns itself with `sret` – entirely without M firmware.
- **SBI forwarding** ([V4.7](V4-sbi-aufruf-detail.md), [Chapter 16](16-sbi.md)): The
  machine timer stays in M, the SBI firmware disables it in the handler and sets
  instead the **supervisor timer bit `mip.STIP`** for the kernel. The kernel
  programs its next tick via the SBI call `set_timer` (set `mtimecmp`) –
  that is exactly the rearm from V13.8, only that the firmware now does it on behalf of the
  kernel.

The core mechanism stays in both cases identical to what we
played through here: `mtime` reaches `mtimecmp` → `mtip` → trap → rearm. Only the
target address (`mtvec` vs. `stvec`) and the programmer of the next appointment (ISR vs.
SBI) differ. Details are in [V4](V4-sbi-aufruf-detail.md) and
[Chapter 16](16-sbi.md); here the classification suffices.

## V13.13 Self-Checking Verified

This is not a thought experiment. `sim_m6.sh` builds `test_m6.c` against `tb_m6.v`
(CPU + RAM + UART + CLINT + PLIC) and runs it. `main` counts along:

```c
while (tcount < 3u) { }        /* auf 3 Timer-Ticks warten */
CSRC(mie, (1u<<7));            /* Timer aus */
CHK(tcount >= 3u);             /* Tick 1 von 3 */
```

`CHK` increments `total` and, on success, `pass`; at the end the test prints `PASS pass/total`.
The timer tick is the first of the three checks (timer, software, external/PLIC). Expected
output according to `sim_m6.sh`:

```
M6
PASS 3/3
```

The `3/3` means: All three interrupt types fire and are served correctly – the
timer path that this chapter played through is part of it and confirms that
the rearm works (otherwise `tcount` would stay at 1 and the run would run into the TIMEOUT
from `tb_m6.v`).

## V13.14 Summary

- A periodic tick is the circle **arm → wait → fire → rearm**.
  The "periodic" lies solely in the rearm (`MTIMECMP_L = MTIME_L + 400`).
- The CLINT is at **`0x0201_0000`**; `mtimecmp` at `+0x4000/+0x4004`, `mtime` at
  `+0xBFF8`. `mtime` counts 1/clock, `mtip = (mtime >= mtimecmp)` is pure combinational logic.
- **⚠️ all-ones trap:** `mtimecmp` starts as `0xFFFF_FFFF_FFFF_FFFF`. Without
  `MTIMECMP_H = 0` the comparison value stays astronomical – the timer never fires.
  Therefore: first `*_H`, then `*_L`.
- Enabling: `mtvec` → handler, `mstatus.MIE` (global), `mie.MTIE` (bit 7). Then
  the four conditions from [V5.7](V5-trap-irq-detail.md) mesh: `irq_num = 7`,
  `mcause = 0x8000_0007`.
- The C handler **`m_isr`** with `interrupt("machine")` gets prologue/epilogue/`mret`
  from the compiler; it checks `mcause`, counts `tcount++`, and with the rearm sets `mtip`
  back to 0 immediately.
- Under Linux the same tick goes via **delegation** (→ `stvec`) or **SBI**
  (`mip.STIP`, `set_timer`) into S-mode – mechanism identical, only target and
  programmer change.
- **Verified:** `sim_m6.sh` → `PASS 3/3`.

---

*See also [V5 – Trap/Interrupt Path Clock by Clock](V5-trap-irq-detail.md) (the
machinery), [G11 – Interrupts, the Concept](G11-interrupts-konzept.md) (the
principle), [K5 – CLINT & PLIC in Code](K5-code-clint-plic.md) (the hardware registers)
and [Chapter 12 – CLINT & PLIC](12-clint-plic.md) (the overview).*
