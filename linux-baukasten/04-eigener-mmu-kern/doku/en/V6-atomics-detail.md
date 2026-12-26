# V6 – Atomic Instructions (lr/sc, AMO) Clock by Clock

This chapter is the "slow motion" of the A extension: we follow `lr.w`, `sc.w` and
the AMOs **clock by clock** through the real core `rv32ima_core.v` and see exactly
which signal carries which value when. [Chapter 9](09-a-extension.md) explained the *what*
and *why* – here comes the **code walkthrough on the state machine**, with the
real state and signal names from the source file.

## V6.1 Why atomic instructions at all?

Imagine two sequences (two threads, or normal code against an interrupt)
that increment the same counter by one. In RV32I "increment" is *not* a single
instruction, but three:

```
   lw   t0, (a0)     // Zähler laden      (z. B. 5)
   addi t0, t0, 1    // im Register + 1   (= 6)
   sw   t0, (a0)     // zurückschreiben   (6)
```

If the first sequence is interrupted *between* `lw` and `sw` and the second does
the same, both read 5, both compute 6, both write 6 – although 7 should come out.
One update is lost: **lost update**. Exactly this read-modify-
write sequence must become *indivisible (atomic)*, and as a **hardware guarantee**,
because software alone cannot close the gap.

💡 **What Linux needs this for.** Two building blocks of the kernel stand or fall with it:

| Building block | needs | in the project |
|----------------|-------|----------------|
| Spinlock | `lr.w`/`sc.w` or `amoswap` for deadlock-free locking | every kernel path that touches a shared structure |
| `atomic_t` | `amoadd`/`amoor`/… for counters without a lock | reference counters, statistics, flags |

The companion kernel module from [Chapter S7](S7-kernel-modul.md) uses exactly such an
`atomic_t` as an access counter – the `atomic_inc(...)` there is translated by the compiler into
an `amoadd.w` (or an `lr/sc` loop), which runs in hardware here.

⚠️ Our system has only *one* hart. Nevertheless `A` is **mandatory**: Linux checks the
ISA string (`riscv,isa`), glibc and the kernel use atomics for
synchronization even against interrupts, and nothing boots without them. The semantics must
therefore be correct, even if the reservation almost always succeeds in practice.

## V6.2 The signals we track

For the traces we observe these states and signals of the core
([code walkthrough K1](K1-code-rv32i.md) shows the basic framework):

| Signal | Meaning |
|--------|---------|
| `state` | the FSM state (`S_EXEC`, `S_AMO_LD`, `S_AMO_ST`, `S_SC_ST`, …) |
| `is_amo` | `opcode==7'b0101111` – the AMO/LR/SC opcode |
| `f5` | `ir[31:27]` – selects lr/sc/swap/add/… |
| `amo_f5`, `amo_rd`, `amo_addr`, `amo_data` | AMO parameters latched in `S_EXEC` |
| `res_valid`, `res_addr` | the reservation for `lr`/`sc` |
| `mem_valid/addr/wdata/wstrb` | bus outputs of the CPU |
| `mem_ready/rdata` | bus response of the memory |
| `regs[amo_rd]` | the target register (old word or sc result) |

The notation as in [Deep Dive V1](V1-datenpfad-detail.md): each table row shows
**one clock** (one rising clock edge). "→" marks what is written into
a register *on* this edge.

## V6.3 Decoding: one opcode, many operations

All A instructions share one opcode. The actual operation sits in the
top five bits `f5`:

```verilog
    wire [4:0] f5     = ir[31:27];                   // AMO-Funktion
    ...
    wire is_amo    = (opcode==7'b0101111);
```

Decode is – as in the base core – pure bit selection. `f5` distinguishes later whether it is
`lr.w` (`5'b00010`), `sc.w` (`5'b00011`) or one of the nine AMOs. All go
through the same branch `if (is_amo)` in state `S_EXEC`.

## V6.4 The parameters are latched (`S_EXEC`)

Before the first bus access starts, `S_EXEC` freezes everything needed into dedicated
registers:

```verilog
                end else if (is_amo) begin                     // A-Extension
                    amo_f5 <= f5; amo_rd <= rd; amo_addr <= x_rs1; amo_data <= x_rs2;
```

📐 **Why latch?** Decode signals like `f5`, `rd`, `x_rs1`, `x_rs2` depend on `ir`
and on the register file. As soon as the next instruction is fetched, `ir` changes – but
the AMO still needs its parameters in `S_AMO_LD`/`S_AMO_ST`, several clocks later.
That is why the core copies them into `amo_f5`/`amo_rd`/`amo_addr`/`amo_data`, which stay stable over
the whole sequence. `amo_addr` = `x_rs1` (the target address is *directly* in
rs1, without an immediate!), `amo_data` = `x_rs2` (the operand).

After that, `S_EXEC` branches by `f5`: `sc.w` is handled immediately (V6.7), everything
else – `lr.w` and the AMOs – first starts a **load access**:

```verilog
                    end else begin                             // LR.W oder AMO: erst laden
                        mem_valid <= 1'b1; mem_addr <= x_rs1; mem_wstrb <= 4'b0;
                        state <= S_AMO_LD;
                    end
```

`mem_wstrb <= 4'b0` makes this a **read access** (no byte mask set).
The address is `x_rs1`. Next state: `S_AMO_LD`.

## V6.5 The AMO sequence step by step

An AMO in our multi-cycle core is a small sequence of exactly three phases:
**load word → `amo_compute` → write back**. Here the load state:

```verilog
            // AMO/LR: Ladewort da
            S_AMO_LD: if (mem_ready) begin
                mem_valid <= 1'b0;
                if (amo_rd != 5'd0) regs[amo_rd] <= mem_rdata;   // altes Wort nach rd
                if (amo_f5 == 5'b00010) begin                    // LR.W
                    res_valid <= 1'b1; res_addr <= amo_addr;
                    pc <= pc + 32'd4; state <= S_FETCH;
                end else begin                                   // AMO: neues Wort speichern
                    mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data);
                    mem_valid <= 1'b1; mem_addr <= amo_addr; mem_wstrb <= 4'b1111;
                    state <= S_AMO_ST;
                end
            end
```

Three things happen here on the edge on which `mem_ready` holds:

1. The **old word** `mem_rdata` moves into `regs[amo_rd]` – an AMO always returns
   the *old* value (except for `rd==x0`, then it is discarded).
2. If it is an `lr.w` (`amo_f5==5'b00010`), the instruction is *done*: set the reservation
   (V6.6), PC+4, back to fetch. No second bus access.
3. Otherwise it is a real AMO: `amo_compute` computes the new word from **exactly this**
   `mem_rdata` and `amo_data`, places it *in the same clock* into `mem_wdata`
   and starts the write access (`mem_wstrb <= 4'b1111`, all four bytes).

The store state then only waits for the acknowledgment:

```verilog
            S_AMO_ST: if (mem_ready) begin                        // AMO-Store fertig
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                pc <= pc + 32'd4; state <= S_FETCH;
            end
```

📐 **Diagram – the AMO as a state sequence (real states):**

```mermaid
stateDiagram-v2
    [*] --> S_EXEC
    S_EXEC --> S_AMO_LD: is_amo & no sc<br/>mem_valid=1, mem_addr=x_rs1,<br/>mem_wstrb=0 (read)
    S_AMO_LD --> S_FETCH: amo_f5==00010 (LR.W)<br/>res_valid=1, res_addr=amo_addr<br/>regs[amo_rd]=mem_rdata
    S_AMO_LD --> S_AMO_ST: AMO<br/>mem_wdata=amo_compute(...,mem_rdata,...)<br/>mem_wstrb=1111 (write)
    S_AMO_ST --> S_FETCH: mem_ready<br/>pc<=pc+4
```

## V6.6 Trace 1 – `amoadd.w rd, rs2, (rs1)` clock by clock

Take `amoadd.w x8, x9, (x10)`: load the word at the address in x10, add
x9 to it, write the result back, and deliver the *old* word to x8. In x10
sits the address `A`, there the value `old`, in x9 the summand `d`.

| Clock | state | Action | Buses |
|-------|-------|--------|-------|
| 1 | S_FETCH | request instruction | valid=1, addr=pc, wstrb=0 |
| 2 | S_FWAIT | instruction → `ir` | ready=1, rdata=⟨amoadd⟩ |
| 3 | S_EXEC | AMO detected: `amo_f5<=00000`, `amo_addr<=x10`, `amo_data<=x9`; start read access | valid=1, addr=A, **wstrb=0** |
| 4 | S_AMO_LD | wait | — |
| 5 | S_AMO_LD | ready: `regs[x8]<=old`; `mem_wdata<=amo_compute(00000, old, d)` = old+d; start write access | ready=1, rdata=old → **valid=1, addr=A, wdata=old+d, wstrb=1111** |
| 6 | S_AMO_ST | wait for acknowledgment | — |
| 7 | S_FETCH | acknowledged; pc→pc+4 | ready=1 |

About **seven clocks** (cf. [V1.7](V1-datenpfad-detail.md)): fetch, FWait, Exec, then
one load and one write access each with a wait phase. In clock 5 lies all the
magic – load, compute and write-start coincide on *one* edge.

💡 That `addr=A` in clock 3 *and* clock 5 is the same value is due to `amo_addr`:
in clock 3 it comes from `x_rs1`, in clock 5 from the latched `amo_addr`. If you read
`x_rs1` again in clock 5, the *next* instruction would already be there.

## V6.7 The timing trap: `mem_wdata` must already be valid in the store state

⚠️ **The real trap from the project.** On an AMO the *new* value must be fully
computed **before** – more precisely: *in the same clock in which* – the write state
puts the data on the bus. That is why the code has both in `S_AMO_LD`, side by side:

```verilog
                    mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data);
                    mem_valid <= 1'b1; mem_addr <= amo_addr; mem_wstrb <= 4'b1111;
```

The crux is the first argument: `amo_compute(..., mem_rdata, ...)` computes from
the **just-loaded** `mem_rdata` – the combinational bus value present in exactly
this `mem_ready` clock. Both assignments are non-blocking (`<=`), so they
take effect *together* on the next edge: `mem_wdata` then carries the new
word, and `mem_wstrb=1111` enables the write access – synchronously.

The naive failed attempt (described in [Chapter 9.4](09-a-extension.md)) computed the
new word only *in* the store state from a register that received the old word only *after*
this edge – that is, one clock too late. Result: it was computed from the still
**old** register content and the wrong value was written.

📐 **Diagram – why the clock is right:**

```
   Takt:        4            5                         6
   state:    S_AMO_LD     S_AMO_LD                  S_AMO_ST
   mem_rdata:   -        = alt  ───┐
                                   ├─ amo_compute(alt,d) = alt+d
   mem_wdata:   ?         <── wird hier gelatcht ──>  = alt+d  (gültig am Bus!)
   mem_wstrb:  0000        0000  ──(nicht-blockierend)──>  1111
```

Had you set `mem_wdata` only in `S_AMO_ST`, `mem_valid`/`mem_wstrb` would have been
active one edge earlier – the memory would have grabbed an *undefined*
`mem_wdata`. Such "one clock too early/too late" errors are typical of
multi-cycle designs and a strong argument for simulation, in which you see every
signal per clock.

## V6.8 The AMO operations from `amo_compute`

The combination is done by a small function – here *complete* from the code. `o`
is the loaded (old) word, `d` the operand `amo_data` (= rs2):

```verilog
    function [31:0] amo_compute(input [4:0] op, input [31:0] o, input [31:0] d);
        case (op)
            5'b00001: amo_compute = d;                                       // swap
            5'b00000: amo_compute = o + d;                                   // add
            5'b00100: amo_compute = o ^ d;                                   // xor
            5'b01100: amo_compute = o & d;                                   // and
            5'b01000: amo_compute = o | d;                                   // or
            5'b10000: amo_compute = ($signed(o) < $signed(d)) ? o : d;       // min
            5'b10100: amo_compute = ($signed(o) > $signed(d)) ? o : d;       // max
            5'b11000: amo_compute = (o < d) ? o : d;                         // minu
            5'b11100: amo_compute = (o > d) ? o : d;                         // maxu
            default:  amo_compute = d;
        endcase
    endfunction
```

As a table, with the real `f5` value and the computation rule:

| Instruction | `f5` | new word `amo_compute(o,d)` | comparison |
|-------------|------|-----------------------------|------------|
| `amoswap.w` | `00001` | `d` | – (overwrites) |
| `amoadd.w` | `00000` | `o + d` | – |
| `amoxor.w` | `00100` | `o ^ d` | – |
| `amoand.w` | `01100` | `o & d` | – |
| `amoor.w` | `01000` | `o \| d` | – |
| `amomin.w` | `10000` | `($signed(o) < $signed(d)) ? o : d` | **signed** |
| `amomax.w` | `10100` | `($signed(o) > $signed(d)) ? o : d` | **signed** |
| `amominu.w` | `11000` | `(o < d) ? o : d` | **unsigned** |
| `amomaxu.w` | `11100` | `(o > d) ? o : d` | **unsigned** |

💡 **The subtle difference signed/unsigned.** `amomin`/`amomax` compare with
`$signed(...)` – for them `0xFFFFFFFF` is the number −1 and thus *smaller* than 0.
`amominu`/`amomaxu` compare raw (unsigned) – there `0xFFFFFFFF` is the *largest*
value. The same bit sequence, two results: that is why both variants exist. In all
cases: the **old** value `o` goes to `rd`, the **result** into memory.

⚠️ `amoswap` and the `default` both return `d` – but only `amoswap` is a
real instruction; the `default` branch is mere Verilog completeness and is never
hit by valid code.

## V6.9 `lr.w`/`sc.w`: the reservation

For the LR/SC pair the core remembers a **reservation** in two registers:

```verilog
    reg         res_valid; reg [31:0] res_addr;
```

`lr.w` runs over *the same* load path as an AMO (V6.4/V6.5), except that it branches off
in the load state and, instead of writing, sets the reservation:

```verilog
                if (amo_f5 == 5'b00010) begin                    // LR.W
                    res_valid <= 1'b1; res_addr <= amo_addr;
                    pc <= pc + 32'd4; state <= S_FETCH;
                end
```

So: word into `regs[amo_rd]` (the line above does that for *all* load AMOs),
then `res_valid=1` and `res_addr=amo_addr` – "I have reserved this address" –
and done. **No** second bus access, `lr.w` is a pure load instruction with a
side effect.

`sc.w`, by contrast, is already decided in `S_EXEC`, *before* a bus access starts:

```verilog
                    if (f5 == 5'b00011) begin                  // SC.W
                        if (res_valid && res_addr == x_rs1) begin
                            mem_valid <= 1'b1; mem_addr <= x_rs1; mem_wdata <= x_rs2;
                            mem_wstrb <= 4'b1111; state <= S_SC_ST;   // -> rd=0
                        end else begin
                            if (rd != 5'd0) regs[rd] <= 32'd1;        // SC fehlgeschlagen
                            res_valid <= 1'b0; pc <= npc; state <= S_FETCH;
                        end
                    end
```

Two cases, and here lies all the semantics:

- **Reservation valid** (`res_valid && res_addr == x_rs1`): write
  (`mem_wstrb<=4'b1111`), to `S_SC_ST` – there at the end `rd=0` is set (success).
- **Reservation invalid** (never set, wrong address, or already consumed):
  do *not* write, immediately `regs[rd]<=32'd1` (failure), `res_valid<=1'b0`, back
  to fetch. No bus access.

The success completion lies in its own state `S_SC_ST`:

```verilog
            S_SC_ST: if (mem_ready) begin                        // SC erfolgreich
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                if (amo_rd != 5'd0) regs[amo_rd] <= 32'd0;       // 0 = Erfolg
                res_valid <= 1'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
```

After the write: `rd=0` (success), **clear the reservation** (`res_valid<=1'b0`),
PC+4. Important: every `sc.w` clears the reservation – regardless of success or not.
This way a second `sc.w` without a new `lr.w` cannot falsely succeed.

📐 **Diagram – the lr/sc reservation:**

```mermaid
stateDiagram-v2
    [*] --> S_EXEC_lr: lr.w, f5=00010
    S_EXEC_lr --> S_AMO_LD_lr: read, mem_wstrb=0
    S_AMO_LD_lr --> S_FETCH_a: res_valid=1 · res_addr=amo_addr · rd=mem_rdata
    S_FETCH_a --> S_EXEC_sc: sc.w, f5=00011
    S_EXEC_sc --> S_SC_ST: res_valid and res_addr==rs1 · write
    S_EXEC_sc --> S_FETCH_b: else, rd=1 · no write
    S_SC_ST --> S_FETCH_c: rd=0 success · res_valid=0
```

## V6.10 Trace 2 – a successful `lr.w`/`sc.w` pair

Typical spinlock loop: `lr.w t0, (a0)` / check / `sc.w t1, t2, (a0)` /
if `t1!=0` repeat. The success case without interference:

| Clock | state | Action | `res_valid`/`res_addr` | Buses |
|-------|-------|--------|------------------------|-------|
| … | S_EXEC | `lr.w`: `amo_f5<=00010`, `amo_addr<=A`; read access | (old) | valid=1, addr=A, wstrb=0 |
| … | S_AMO_LD | ready: `regs[t0]<=old`; set reservation; PC+4 | **→ 1 / A** | ready=1, rdata=old |
| … | S_EXEC | `sc.w`: `res_valid && res_addr==A` ✔ → write | 1 / A | valid=1, addr=A, wdata=t2, **wstrb=1111** |
| … | S_SC_ST | ready: `regs[t1]<=0` (success); clear reservation; PC+4 | **→ 0** | ready=1 |

Because no one touched the address between `lr` and `sc`, `res_valid=1` stays
and `res_addr==A`: `sc.w` succeeds, `t1=0`, the lock is taken. Had another
access cleared `res_valid` (or had `sc.w` gone to a different address),
clock 3 would enter the `else` branch: `t1=1`, no write – the software notices "did not
succeed" and tries again.

💡 **Single hart in practice.** In our system without real concurrency there
is no foreign access that clears `res_valid` between `lr` and `sc` – the `sc.w`
succeeds practically always on the first try. Nevertheless the **correct semantics**
(set reservation, check, clear after every `sc`) must be right, otherwise
kernel locks fail subtly. That is why the `else` branch and the `res_valid<=1'b0` is not
dead code, but what Linux expects as a guarantee.

## V6.11 Verification: self-checking, 10/10

From M3 on, the project switches from "differential against PicoRV32" (which knows no
A extension) to **self-checking** tests. The test program executes each AMO and
an LR/SC pair and checks the result itself:

```
   swap, add, xor, and, or, min, max, minu, maxu  (je ein Test)
   + ein LR/SC-Paar
   = 10 Prüfungen  →  "PASS 10/10"
```

🔧 **Practice:**

```bash
./sim_m3.sh      # erwartet: PASS 10/10
```

Every row of the [`amo_compute` table](#v68-die-amo-operationen-aus-amo_compute) has
its own test case here – including the signed/unsigned edge cases of
`min`/`max` against `minu`/`maxu`, where a sign error would be noticed immediately.

## V6.12 Summary

- All A instructions share `opcode==7'b0101111` (`is_amo`); `f5 = ir[31:27]` selects the
  operation. In `S_EXEC` `amo_f5`/`amo_rd`/`amo_addr`/`amo_data` are **latched**.
- An **AMO** runs over `S_AMO_LD → S_AMO_ST`: load word → `amo_compute` from the
  *freshly loaded* `mem_rdata` → write back with `mem_wstrb=4'b1111`; the
  **old** value goes to `rd`. About **7 clocks**.
- ⚠️ **Timing trap:** `mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data)` sits
  *in the same clock* as `mem_valid/wstrb` – computed from the bus value, not from a
  register that only becomes valid later. One clock of offset = wrong value.
- **`lr.w`** uses the load path and sets `res_valid`/`res_addr`; **`sc.w`** checks in
  `S_EXEC`, writes only on a valid reservation (`rd=0` via `S_SC_ST`), otherwise
  `rd=1`, and always clears the reservation.
- Nine AMO operations in `amo_compute`, including **signed** `min`/`max` vs.
  **unsigned** `minu`/`maxu`.
- **A** is mandatory for Linux (spinlocks, `atomic_t` – see [S7](S7-kernel-modul.md)),
  even on this single hart. Self-checking verified: **10/10**.

---

*Background and motivation: [Chapter 9 – The A Extension](09-a-extension.md). How
`atomic_t` in the real kernel module triggers these instructions:
[Chapter S7 – A Kernel Module](S7-kernel-modul.md).*
