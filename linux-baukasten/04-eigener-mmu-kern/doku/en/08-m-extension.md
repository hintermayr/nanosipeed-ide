# Chapter 8 – The M Extension: Multiply & Divide (M2)

The RV32I core from M1 can add, but it can't multiply or divide.
Linux and most C software, however, assume it can. Milestone M2 adds the
**M extension**. File: `rv32im_core.v` (= M1 + multiplier + divider).

## 8.1 Which instructions the M extension brings

Eight instructions, all in R-format (register × register → register):

| Instruction | Meaning |
|--------|-----------|
| `MUL` | lower 32 bits of the product |
| `MULH` / `MULHU` / `MULHSU` | upper 32 bits (signed/unsigned/mixed) |
| `DIV` / `DIVU` | division (signed/unsigned) |
| `REM` / `REMU` | remainder (modulo) |

`MULH*` matters because a 32×32 product is **64 bits** wide – you grab the upper half
with `MULH`.

## 8.2 The multiplier: one line, one DSP block

Multiplying is surprisingly easy in Verilog – you simply write `*`:
```verilog
wire [63:0] produkt = x_rs1 * x_rs2;   // 32x32 -> 64 Bit
```
Synthesis maps this onto a **DSP block** (`MULT36X36` on the GW2AR). It
computes the product in **one clock**. No hand-work required – we just use the
FPGA's built-in hardware (see [Chapter 2](02-fpga-grundlagen.md)).

For the signed variants, you have to treat the operands appropriately as signed
and take the correct half (`[31:0]` or `[63:32]`).

## 8.3 The divider: iterative over 32 clocks

Division is different: there's no "`/` DSP block". We build a classic
**iterative divider** (restoring division) that – just as you'd do long division
by hand – works bit by bit. That takes **32 clocks** (one clock per result bit).

📐 **Diagram – principle of long division (binary):**

```
   Dividend ─┐   Für jedes der 32 Bit (von oben):
             ▼     1. Rest um 1 nach links schieben, nächstes Bit nachziehen
   ┌──────────────┐  2. Passt der Divisor in den Rest?
   │ Rest-Register│     ja  → Ergebnisbit = 1, Rest -= Divisor
   └──────────────┘     nein → Ergebnisbit = 0
             ▲
   Divisor ──┘
```

For this the core needs its own state `S_DIV`, in which it iterates for 32 clocks
before it writes back the result and moves on to the next instruction. In the
FSM this looks, simplified, like so:
```verilog
S_DIV: begin
    // ein Iterationsschritt: schieben, vergleichen, ggf. subtrahieren
    if (schritt == 31) begin
        regs[rd] <= (ist_rem) ? rest : quotient;
        state    <= S_FETCH;
    end else schritt <= schritt + 1;
end
```

## 8.4 The special cases – the RISC-V spec is meticulous

Division has tricky edge cases that RISC-V prescribes **exactly**. If you don't
follow them, programs run subtly wrong:

| Case | `DIV`/`DIVU` returns | `REM`/`REMU` returns |
|------|----------------------|----------------------|
| Division by **0** | all ones (−1) | the dividend itself |
| `INT_MIN / −1` (overflow) | `INT_MIN` | 0 |

These cases must be caught explicitly – otherwise an `a/b` in hardware would
behave undefined for `b=0`.

## 8.5 Verification: differential, every instruction forced

The test (`sim_m2.sh` with `tb_md.v` and `test_muldiv.c`) is clever: the
test program forces, via **inline assembly, every single M instruction** with
several operand pairs – including the special cases (division by 0,
`INT_MIN/−1`). Then the same program runs on our core **and** on a
PicoRV32 with multiply/divide enabled. The outputs must be **byte-
identical**. Result: all 8 instructions × 8 operand pairs match.

💡 **Background – why inline assembly?** A C compiler might "optimize away" a
multiplication (e.g. replace `x*4` with a shift). To *really* test the
`MUL` hardware, you force the concrete instruction into the code with
`asm volatile("mul %0,%1,%2" ...)`. That way you test the hardware, not
the optimizer.

## 8.6 Why M is so important for Linux

The Linux kernel and the C library are full of multiplications and
divisions (address calculations, time conversions, random numbers …). Without
hardware `M`, each of them would have to be emulated in software – in a bare-metal
environment without libc, that isn't available. With `M`, by contrast, the compiler
generates `mul`/`div` instructions directly, which our core executes. That's why `M`
is mandatory for "real" Linux (`riscv,isa = "rv32ima"` in the device tree).

A practical side effect: our firmware (SBI, test programs) may use `%` and `/` in
C – the compiler turns them into `rem`/`div`, not a library call. This is used,
for example, by our decimal outputs (`v % 10`, `v / 10`).

## 8.7 Summary

- M2 adds the **M extension**: `MUL(H), DIV(U), REM(U)` – eight instructions.
- **Multiplication**: one Verilog line `*` → one **DSP block**, one clock.
- **Division**: iterative divider, **32 clocks**, its own state `S_DIV`.
- The **special cases** (by 0, `INT_MIN/−1`) are caught exactly per spec.
- Verified **differentially against PicoRV32**, every instruction forced via inline asm.
- `M` is **mandatory for Linux** and saves software emulation.

Next we give the core atomic memory operations – the **A extension**,
the basis for locks and multi-core operating systems.

---

*Continue with [Chapter 9 – The A Extension: Atomics (M3)](09-a-extension.md).*
