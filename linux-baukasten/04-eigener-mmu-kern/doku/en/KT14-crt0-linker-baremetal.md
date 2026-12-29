# KT14 – Bare-Metal Startup: `crt0.S` and the Linker Script

Before `main()` runs, someone has to bring the processor into a usable state: set up the stack,
set the global pointer, start at address 0. That is the **startup code**
`crt0.S`. This appendix explains it line by line – including the bug that cost the project the
most nerves.

## KT14.1 – Why Startup Code Is Needed at All

A bare-metal program (without an operating system) starts "naked": after reset the processor jumps
to a fixed address (in our case **0**) and executes whatever lies there. There is no
loader that sets up the stack or initializes registers. That is exactly what `crt0.S` does – the `c`
stands for *C runtime*, `rt0` for "the very first stage".

## KT14.2 – `crt0.S` in Full

```asm
# crt0.S – minimaler Startup. _start MUSS bei Adresse 0 liegen (Boot-PC).
.section .text.init
.globl _start
_start:
.option push
.option norelax              # der gp-Ladebefehl darf NICHT gp-relaxt werden
    la   gp, __global_pointer$   # Global Pointer setzen  (siehe KT14.3!)
.option pop
    li   sp, 0x2000          # Stackpointer: 8 KiB BRAM, wächst nach unten
    call main                # ins C-Programm springen
1:  j    1b                  # danach: für immer anhalten
```

- **`.section .text.init` + `_start` at 0:** the linker script places this section at the
  beginning, so that the boot PC (address 0) lands exactly here.
- **`li sp, 0x2000`:** the stack starts at the top of the 8 KiB BRAM and grows downward. Without it
  every C function with local variables would write into the void.
- **`call main`:** jump into the C program. If `main` ever returns, the infinite loop
  `1: j 1b` catches the core (there is no OS to return to).

## KT14.3 – The Most Expensive Bug: the Global Pointer

The most inconspicuous line – `la gp, __global_pointer$` – is the most important. Here is the
story behind it:

The compiler places **small** (and `const`) arrays in the `.sdata`/`.sbss` sections ("small
data") and accesses them **gp-relative**: `lw rd, offset(gp)`. That saves instructions (a
12-bit offset instead of a full 32-bit address). But: **if `gp` is not set**
(i.e. 0), those accesses land at address 0 – in the middle of the **program code** – and read garbage:

```
Beispiel: ein const-Array liest statt seiner Daten den Opcode 0x00000013 (= NOP)!
```

Symptom: the network computes complete nonsense, even though the code "looks right". The cause was
an uninitialized `gp`. The cure is the one `la gp, __global_pointer$` line –
and the `.option norelax` around it, so that the linker does not "optimize away" this one load instruction
(gp-relax it) before `gp` even exists.

> ⚠️ **A lesson for life:** when a bare-metal program computes "random" nonsense even though the
> logic is correct, suspect `gp`, `sp` and the data layout first – not the algorithm.

## KT14.4 – The Linker Script

The linker script (`link_board.ld` or `-Ttext=0` in the co-sim) determines **where** things
lie in memory. Minimal:

```ld
ENTRY(_start)
SECTIONS {
  . = 0x0;                       /* alles ab Adresse 0 (Boot-PC) */
  .text : { *(.text.init) *(.text*) }   /* Code, _start zuerst */
  .rodata : { *(.rodata*) }             /* Konstanten */
  __global_pointer$ = . + 0x800;        /* gp zeigt in die Mitte von sdata */
  .sdata : { *(.sdata*) }               /* "small data" (gp-relativ) */
  .data  : { *(.data*) }
  .bss   : { *(.sbss*) *(.bss*) }       /* nullinitialisiert */
}
```

Two things are critical: `.text.init` (with `_start`) **must** lie at 0, and
`__global_pointer$` is set so that it points into the middle of `.sdata` (so that the
±2 KiB offset covers as many variables as possible).

## KT14.5 – The Compiler Call and the `rv32im` Lesson

```bash
riscv-none-elf-gcc -march=rv32im -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Ttext=0 -I. crt0.S cnn_test.c -o cnn_test.elf
```

- **`-nostdlib -nostartfiles`:** no standard library, no built-in startup – we
  bring our own `crt0.S`.
- **`-ffreestanding`:** "there is no OS" – the compiler assumes nothing.
- **`-march=rv32im`:** the `m` (multiply) is **mandatory** as soon as `variable × variable`
  occurs (every dot product!). Without `m`, gcc calls a software multiplication `__mulsi3`
  – which, however, is **missing** in `-nostdlib` → link error or, worse, a silent crash. The
  NPU co-sim programs therefore always need at least `rv32im` (for the board with CSR:
  `rv32ima_zicsr`).

## KT14.6 – From the ELF to the BRAM Hex

```bash
riscv-none-elf-objcopy -O binary cnn_test.elf cnn_test.bin   # reine Bytes
python3 bin2hex.py cnn_test.bin cnn_test.hex                 # ein 32-Bit-Wort je Zeile (hex)
```

`bin2hex.py` writes one 32-bit word per line – exactly the format that `$readmemh` loads
into the BRAM ([KT13](KT13-cosim-testbench-innen.md), [T3](T3-prozessor-architektur.md)). That
closes the circle: C → ELF → binary → hex → BRAM → the core executes it.

> 🦣 **The lesson of this appendix.** Bare-metal means: you are the loader yourself. Four lines of
> assembly (gp, sp, call, halt) and a small linker script are enough – but each of them has to
> be correct. The unset global pointer is the classic that produces "impossible"
> nonsense for hours on end. And `-march=rv32im` is no optional extra but mandatory as soon as you
> multiply.
