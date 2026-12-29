# KT23 – RISC-V Assembly Basics

Anyone who wants to understand the startup (`crt0.S`, [KT14](KT14-crt0-linker-baremetal.md)) or the core
([T3](T3-prozessor-architektur.md)) needs a basic feel for
RISC-V assembly. This appendix provides it – compactly, with exactly the instructions that appear in
the project.

## KT23.1 – Registers and their names (ABI)

RV32 has 32 registers `x0…x31`. The calling convention (ABI) gives them roles:

| Register | ABI name | Role |
|---|---|---|
| x0 | `zero` | fixed 0 |
| x1 | `ra` | return address |
| x2 | `sp` | stack pointer |
| x3 | `gp` | global pointer ([KT14](KT14-crt0-linker-baremetal.md)!) |
| x5–x7, x28–31 | `t0–t6` | temporary (caller saves) |
| x8–x9, x18–27 | `s0–s11` | saved (callee saves) |
| x10–x17 | `a0–a7` | arguments / return values |

`a0` is argument 1 and the return value; `a0…a7` are enough for 8 arguments, the rest goes over the
stack.

## KT23.2 – The most important instructions

```asm
# Rechnen (R-/I-Typ):
add  a0, a1, a2     # a0 = a1 + a2
addi a0, a1, 10     # a0 = a1 + 10        (Immediate)
sub  a0, a1, a2     # a0 = a1 - a2
mul  a0, a1, a2     # a0 = a1 * a2        (braucht 'M'-Extension!)
slli a0, a1, 3      # a0 = a1 << 3        (Shift links logisch)
srai a0, a1, 2      # a0 = a1 >> 2        (Shift rechts arithmetisch)

# Laden/Speichern (I-/S-Typ):
lw   a0, 0(a1)      # a0 = Speicher[a1+0]   (load word) ← so liest man NPU-Register
sw   a0, 4(a1)      # Speicher[a1+4] = a0   (store word) ← so schreibt man sie
lb / lbu            # load byte (signed / unsigned)  ← Vorzeichen beachten!

# Konstanten:
li   a0, 0x2000     # a0 = 0x2000           (Pseudo-Befehl: lui+addi)
la   gp, label      # a0 = Adresse von label

# Sprünge:
jal  ra, func       # Aufruf: ra = Rücksprung, springe zu func  (= 'call')
jalr x0, 0(ra)      # Rücksprung                                  (= 'ret')
beq  a0, a1, label  # springe, wenn a0 == a1
bne / blt / bge     # ≠ / < / ≥
j    label          # unbedingter Sprung
```

You hardly need more for the project. The NPU driver in C ultimately compiles down to `sw`
(writing registers/scratchpads) and `lw` (reading status/result) on the MMIO addresses.

## KT23.3 – A function call, taken apart

C code `int y = add3(x);` with `int add3(int v){ return v+3; }`:

```asm
# Aufrufer:
    mv   a0, s0          # x nach a0 (Argument 1)
    jal  ra, add3        # Aufruf (ra = Rücksprung)
    mv   s1, a0          # Rückgabewert a0 nach y

# add3:
add3:
    addi a0, a0, 3       # a0 = a0 + 3 (Rückgabewert)
    jalr x0, 0(ra)       # ret
```

This is how every C function translates: arguments into `a0…`, result in `a0`, return via `ra`.
The pipeline core ([T3](T3-prozessor-architektur.md)) executes exactly these instructions on the assembly line.

## KT23.4 – Pseudo-instructions

The assembler knows convenient shorthands that become real instructions:

| Pseudo | real |
|---|---|
| `li a0, N` | `lui` + `addi` (for large N) |
| `la a0, sym` | `auipc` + `addi` |
| `mv a0, a1` | `addi a0, a1, 0` |
| `call f` | `jal ra, f` |
| `ret` | `jalr x0, 0(ra)` |
| `nop` | `addi x0, x0, 0` (= `0x00000013`) |

The `nop` is `0x00000013` – exactly the byte pattern that was "read" in the `gp` bug
([KT14](KT14-crt0-linker-baremetal.md)) when data accesses ended up in the code.

## KT23.5 – Why RISC-V is so simple

RISC-V is a **load-store architecture**: computing is done only with registers; memory is touched
exclusively with `lw`/`sw`. Fixed 32-bit instructions, few formats, no hidden
side effects. That keeps the decoder small ([T3.7](T3-prozessor-architektur.md)) and the ISA
manageable – one of the reasons why you can build a RISC-V core yourself at all.

> 🦣 **The lesson of this appendix.** RISC-V assembly is a small, regular language: 32
> registers with clear roles, computing only in registers, memory only via `lw`/`sw`, calls
> via `ra`. The whole NPU driver boils down at this level to `sw`/`lw` on MMIO addresses –
> and `crt0.S` is just half a dozen of these instructions.
