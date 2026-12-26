# CP2 — Compiling: the Toolchain from C to Binary

This is the **second** part of the C guide. [CP1](CP1-c-hardwarenah-grundlagen.md) covered
the language itself (widths, `volatile`, pointers, bits, registers). Now the `.c` text
becomes a runnable program: we walk through the **compile chain** —
which tools are involved, which flags are set **and why**, what the startup code and
the linker script do, and how the raw binary finally comes about.

The four gcc phases and the linker are already derived in [G8](G8-compiler-linker.md);
here it is not about the theory, but about **practical mastery of the
toolchain**: two compilers, the naming scheme, every single flag, the typical
build traps and the diagnostic tools (`nm`, map file). All commands come from the
real build scripts `build_board.sh` and `build_sd_board.sh`.

## CP2.1 The Two Compilers and the Naming Scheme

The project has **two** RISC-V compilers — and you have to know when to use which:

| Compiler                       | Path                               | Used for                         |
|--------------------------------|------------------------------------|-------------------------------|
| `riscv-none-elf-gcc`           | `~/oss-cad-suite/bin/`             | **bare-metal** firmware (newlib) |
| `riscv64-linux-gnu-gcc`        | `/usr/bin/`                        | the **Linux kernel** (rv32)   |

The long names follow the **GNU target triplet** `arch-vendor-os`:

```text
riscv-none-elf-gcc
│     │    │
│     │    └ elf   : erzeugt nackte ELF-Dateien, KEIN Betriebssystem im Rücken
│     └ none       : kein Hersteller/kein OS-Vendor (bare-metal)
└ riscv            : Ziel-Architektur RISC-V

riscv64-linux-gnu-gcc
│       │     │
│       │     └ gnu   : glibc / GNU-Userland
│       └ linux       : Ziel ist ein Linux-System
└ riscv64             : RISC-V (64-bit benannt, baut hier aber rv32)
```

**Rule of thumb:** `…-elf-` = freestanding, without an OS (our firmware, SBI, all tests).
`…-linux-gnu-` = for a running Linux. Why you still need the Linux compiler for the **kernel**
(the bare-metal toolchain cannot build the vDSO) is explained in
[Chapter 4.10](04-toolchain.md) and [Chapter 19](19-kernel-bauen.md). For **everything in
this guide** the bare-metal compiler `riscv-none-elf-gcc` applies.

```bash
TC="$HOME/oss-cad-suite/bin"         # this is how it appears in every build_*.sh
"$TC/riscv-none-elf-gcc" --version   # check that the toolchain is reachable
```

## CP2.2 The Four Phases behind a `gcc` Call

A single `gcc … app.c -o app.elf` looks like *one* operation — in fact
**four programs** run one after another. [G8.1](G8-compiler-linker.md) explained them in detail;
here is the picture and what matters in practice: **you can stop after every phase**
and take a look.

```mermaid
flowchart LR
    C["app.c — source text"] -->|cpp preprocessor| I["app.i — pure C text"]
    I -->|cc1 compiler| S["app.s — assembler"]
    S -->|as assembler| O["app.o — object file"]
    O -->|ld linker| E["app.elf — executable"]
    START["start_main.S"] -.-> O
    LD["link_board.ld"] -.-> E
```

| Phase        | Tool | Turns … | … into             | Stop with |
|--------------|----------|-------------|-------------------|--------------|
| Preprocessor | `cpp`    | `.c`        | `.i` (macros gone) | `gcc -E`     |
| Compiler     | `cc1`    | `.i`        | `.s` (assembler)  | `gcc -S`     |
| Assembler    | `as`     | `.s`        | `.o` (object)     | `gcc -c`     |
| Linker       | `ld`     | `.o …`      | `.elf`            | (full run)|

🔧 **See the phases yourself — invaluable when debugging errors:**

```bash
"$TC/riscv-none-elf-gcc" -E app.c -o app.i    # preprocessor only: what does a #define do?
"$TC/riscv-none-elf-gcc" -S app.c -o app.s    # up to assembler: what code does -O1 produce?
"$TC/riscv-none-elf-gcc" -c app.c -o app.o    # up to object: does it compile at all?
```

`gcc -S` is the sharpest learning tool: you see what machine code the compiler
makes from your C — and whether `volatile` really produced a load/store
instruction (see [CP3](CP3-c-debuggen.md)).

## CP2.3 Every Flag Individually — and Why It Is Needed

The central build command from `build_board.sh` (here with `app.c` as a placeholder):

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S app.c -o app.elf
```

`build_sd_board.sh` additionally adds **`-fomit-frame-pointer`**. Every flag has its
reason:

| Flag                    | Category    | Meaning & why                                              |
|-------------------------|--------------|----------------------------------------------------------------|
| `-march=rv32ima_zicsr`  | Architecture  | Instruction set: RV32**I** + **M** (mul/div) + **A** (atomics) + Zicsr (CSR instructions). Without `m` no HW division (→ CP2.7 trap), without `zicsr` no `csrr`/`csrw`. |
| `-mabi=ilp32`           | ABI          | Calling convention: `int`/`long`/pointers = 32 bits, no hardware floats. Also fixes that `unsigned` == 32 bits (see CP1.2). |
| `-O1`                   | Optimization  | light optimization — chosen in the project. `volatile` protects the registers in the process. |
| `-Os`                   | Optimization  | optimized for **code size** — needed when the 16 KiB BRAM gets tight. |
| `-ffreestanding`        | Environment     | no hosted C: `main` is not special, no assumption about a runtime environment. |
| `-nostdlib`             | Library   | link **no** libc → no `printf`, no `malloc` (CP1.11). |
| `-nostartfiles`         | Startup code    | **no** foreign `crt0.o` — we supply `start_main.S` ourselves. |
| `-fomit-frame-pointer`  | Optimization  | no `fp` register per function → saves instructions/space (in `build_sd_board.sh`). |
| `-Wl,-T,link_board.ld`  | Linker       | passes `-T link_board.ld` through to the linker → our memory layout. |

On the **`-Wl,` prefix**: `gcc` calls the linker, but linker options have to be passed
through explicitly. `-Wl,-T,link_board.ld` means "give the linker (`-Wl`) the option
`-T link_board.ld`". `-T` is the linker option "use this linker script".

💡 **`-O1` vs. `-Os` in the project.** The board firmware builds with `-O1`. If the BRAM becomes too
small (the firmware **must** stay below 16384 bytes, see `build_sd_board.sh`:
`muss < 16384 fuer BRAM`), you switch to `-Os`. `-Os` is `-O2` minus the
optimizations that make code *larger*. See the `-O` table in
[G8.3](G8-compiler-linker.md).

## CP2.4 Freestanding vs. Hosted

The difference between **hosted** (an ordinary PC program) and **freestanding**
(bare-metal) is fundamental:

| | **hosted** (PC) | **freestanding** (bare-metal) |
|---|---|---|
| libc present? | yes (`printf`, `malloc`, …) | **no** (`-nostdlib`) |
| Startup code | hidden `crt0.o` | **you** (`start_main.S`, `-nostartfiles`) |
| `main` | called by `crt0`, return = `exit` | must **never** return |
| Heap / `malloc` | yes (`sbrk` to the OS) | **no** (fixed buffers) |
| Standard I/O | `stdin`/`stdout` via the OS | self-built `putc` over UART |
| Environment | operating system | bare silicon |

`-ffreestanding` tells the compiler that it may make **none** of these hosted assumptions.
Together with `-nostdlib -nostartfiles` that means: **you are responsible for everything
that libc and the runtime otherwise provide.** That is exactly why every
firmware needs the next two building blocks.

## CP2.5 The Startup Code: `start_main.S`

After reset the CPU jumps to address `0x0`. The very first code has to be there —
and it is deliberately assembler, not C, because C needs a **working stack**,
which does not exist at this point yet. The real, complete startup code of the project
(`start_main.S`) is 16 lines long:

```asm
    .section .text.init      /* own section that the linker places ALL the way at the front */
    .global _start
_start:
    la   sp, _stack_top      /* 1. stack pointer to the upper end of RAM (symbol from .ld) */
    la   t0, _sbss           /* 2. BSS start                                        */
    la   t1, _ebss           /*    BSS end                                          */
1:  bgeu t0, t1, 2f          /*    done when t0 >= t1                               */
    sw   zero, 0(t0)         /*    write 0 word by word                             */
    addi t0, t0, 4           /*    4 bytes further                                  */
    j    1b                  /*    loop                                             */
2:  call main                /* 3. jump to main()                                  */
3:  j    3b                  /*    main never returns -> endless loop              */
```

Three tasks, no more — and each hangs on a symbol from the linker script:

1. **Set the stack** (`la sp, _stack_top`): only now does a valid
   stack pointer exist. `_stack_top` is defined by the linker script as the top end of RAM.
2. **Zero `.bss`** (loop `_sbss`…`_ebss`): because `.bss (NOLOAD)` is **not** in
   `firmware.hex` (CP1.10, [G8.9](G8-compiler-linker.md)), uninitialized globals would otherwise be random values.
   The loop works word by word — hence the `ALIGN(4)` in the script.
3. **Call `main`** (`call main`). Afterwards `3: j 3b`, because bare-metal there is no `exit`.

This startup code is **reusable**: you never rewrite it, but take over
`start_main.S` unchanged and supply only your `.c` file — just as `board_boot.c`,
`fat32_demo.c` and all the demos do.

> **The matching names are intentional.** `start_main.S` *uses* four symbols that it does not
> define itself: `_stack_top`, `_sbss`, `_ebss` (from the linker script) and `main`
> (from your `.c`). The linker connects both sides. Startup code and linker script are
> **a pair** — full derivation in [G8.8](G8-compiler-linker.md).

## CP2.6 The Linker Script: `link_board.ld`

The compiler produces `.text` (code), `.rodata` (constants), `.data` (init. globals) and
`.bss` (uninit. globals) — but *where in memory* does that go? The
**linker script** determines that. Here is the project's **real** `link_board.ld`, in full:

```ld
/* Linker script for the board boot firmware: 16 KiB boot BRAM from 0x0,
   stack at the upper end. Matches soc_core_board (BRAM_WORDS=4096). */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K }
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

The four load-bearing parts:

- **`MEMORY { RAM … LENGTH = 16K }`** — there is *one* memory region `RAM` from `0x0`,
  **16 KiB** in size (`(rwx)` = read/write/execute). The 16K matches exactly the
  boot BRAM of `soc_core_board` (`BRAM_WORDS=4096` × 4 bytes).
- **`ENTRY(_start)`** — the entry symbol is `_start`, exactly the label from `start_main.S`.
- **`. = 0x0; .text : { *(.text.init) *(.text*) }`** — the **location counter** `.` is
  set to 0; `*(.text.init)` comes **first**, so that `_start` is guaranteed to land at address
  0, where the CPU jumps after reset. After that all remaining `.text`.
- **`.bss (NOLOAD) … _sbss/_ebss`** and **`_stack_top = ORIGIN + LENGTH`** — define
  the symbols that the startup code needs for zeroing and for the stack.

⚠️ **The `LENGTH` trap (real).** The project has **three** almost identical scripts that
differ only in `LENGTH`:

| Script          | `LENGTH` | used for                                    |
|-----------------|----------|------------------------------------------|
| `link_board.ld` | 16K      | board boot firmware, 16 KiB boot BRAM    |
| `link_m9.ld`    | 128K     | M9 boot firmware, 128 KiB BRAM           |
| `link_mmu.ld`   | 512K     | MMU test, room for page tables       |

If you take the wrong script, `_stack_top` lands **outside** the real memory:
if `link_mmu.ld` (512K) sets the stack to `0x80000`, but the BRAM is only 16K, then
`sp` points into nothing and the **first function call crashes**. Every firmware needs
its **matching** script. (More in [G8.11](G8-compiler-linker.md) and
[S12.3](S12-bare-metal-workflow.md).)

## CP2.7 The libgcc Trap: Mul/Div Without HW Support

This is the most insidious build trap — it connects `-march` with `-nostdlib`.

If you write a **division** or a **modulo** in the C code (`v / 10u`, `v % 10u` — as
in the decimal output `pd()`), the CPU needs a hardware division instruction for it.
That exists **only with the M extension**. If the `m` is missing from `-march`, the compiler instead generates
a **call to a libgcc helper routine** (`__divsi3`, `__udivsi3`,
`__mulsi3`). These routines live in libgcc — and that is **not included**
with `-nostdlib`. Result:

```text
undefined reference to `__udivsi3'
undefined reference to `__divsi3'
```

The error appears at **link** time, not at compile time — and is confusing because the
C code looks "perfectly normal". Two ways out:

- **Switch on the M extension** (as the project does): `-march=rv32ima_zicsr` contains
  the `m`. Then `v / 10u` becomes a real `div` instruction, no helper routine, no
  undefined reference. **That is the normal case here.**
- **Avoid division** if you really have to build on pure RV32I (without M):
  powers of ten by hand, shift multiplication (`x<<1`, `x<<2`), no `%`/`/`.

```c
/* This function needs the M extension (v/=10u, v%10u): */
static void pd(unsigned v){
    char b[10]; int n=0;
    if(!v){ pc('0'); return; }
    while(v){ b[n++]='0'+v%10u; v/=10u; }  /* % and / -> HW div thanks to 'm' in -march */
    while(n) pc(b[--n]);
}
```

⚠️ **The same trap with multiplication.** `a * b` on large numbers produces, without `m`,
a `__mulsi3` call. With `rv32ima` that too is a real `mul` instruction.
(Background on the M extension: [Chapter 8](08-m-extension.md).)

## CP2.8 From ELF to Raw Binary: `objcopy`

The linker delivers an **ELF** file (`app.elf`). ELF is a rich format with
section tables, symbols and metadata — for an operating system that is to load it.
Our BRAM, however, wants **only the raw bytes**. `objcopy` extracts them:

```bash
"$TC/riscv-none-elf-objcopy" -O binary app.elf app.bin   # ELF -> raw bytes
python3 -I "$MK/bin2hex.py" app.bin firmware.hex          # bytes -> hex words
```

- **`objcopy -O binary`** throws away all ELF metadata and writes exactly the loaded
  sections (`.text`, `.rodata`, `.data`) as a byte sequence. **`.bss` is dropped** in the process —
  it is `NOLOAD` (CP1.10) and exists only as address space, not as file content. That
  is the reason the startup code **must** zero BSS.
- **`bin2hex.py`** (in the mini-kernel directory `../01-minikernel/`) assembles every four bytes
  little-endian into a 32-bit word and writes one word per line — the
  format that Verilog's `$readmemh` reads (see [CP4](CP4-c-uebertragung-zielsystem.md)
  and [S12.6](S12-bare-metal-workflow.md)). `python3 -I` starts Python *isolated*, so that
  the real `bin2hex.py` is guaranteed to run and not a script of the same name next to it.

```mermaid
flowchart LR
    SA["start_main.S"] --> GCC
    CC["app.c"] --> GCC
    LDS["link_board.ld"] -.-> GCC
    GCC["gcc — cpp cc1 as ld"] --> ELF["app.elf"]
    ELF -->|objcopy -O binary| BIN["app.bin — raw bytes, without .bss"]
    BIN -->|bin2hex.py| HEX["firmware.hex — hex words"]
```

## CP2.9 Diagnosing the Build: Map File, Symbols, Size

When building goes wrong or the firmware gets too big, four tools help. All
live in `~/oss-cad-suite/bin` next to the compiler.

**`nm` — which symbols exist, which are missing?**

```bash
"$TC/riscv-none-elf-nm" app.elf | sort     # all symbols with address and type
```

The letters reveal the type: `T` = code (.text), `D` = init. data (.data),
`B` = BSS, `R` = read-only, **`U` = undefined** (needed from outside, not yet
resolved). A `U __udivsi3` is exactly the libgcc trap from CP2.7. This is how you check before
linking which symbols an object file still needs:

```bash
"$TC/riscv-none-elf-nm" app.o | grep ' U '   # what does app.o need from outside?
```

**Map file — where did every byte go?** On request the linker writes a map:

```bash
"$TC/riscv-none-elf-gcc" … -Wl,-T,link_board.ld -Wl,-Map,app.map … app.c -o app.elf
```

`app.map` shows at which address every section and symbol sits and how
large everything is — invaluable when `_stack_top` or a variable "is not where
you think".

**`size` — does it fit into the BRAM?** `build_sd_board.sh` checks `muss < 16384 fuer BRAM`.
Quick check with:

```bash
"$TC/riscv-none-elf-size" app.elf   # text/data/bss and total in bytes
wc -c < app.bin                     # exact size of the raw firmware (as in the script)
```

If `text + data + bss` is larger than the `LENGTH` of the linker script (16K), the
firmware does not fit — then `-Os` (CP2.3) or less code helps.

**`objdump -d` — the generated machine code.** The most important debug tool (details in
[CP3](CP3-c-debuggen.md)):

```bash
"$TC/riscv-none-elf-objdump" -d app.elf      # disassembly: C -> real RISC-V instructions
```

## CP2.10 Summary

- **Two compilers:** `riscv-none-elf-gcc` (bare-metal, newlib, in `~/oss-cad-suite/bin`)
  for all firmware; `riscv64-linux-gnu-gcc` only for the kernel. The triplet `…-elf-` =
  without OS, `…-linux-gnu-` = for Linux.
- **Four phases** behind a `gcc` call (cpp → cc1 → as → ld); with `-E`/`-S`/`-c`
  you can stop after each and take a look.
- **Flags with reasons:** `-march=rv32ima_zicsr` (I+M+A+CSR), `-mabi=ilp32` (32-bit ABI),
  `-O1`/`-Os` (size!), `-ffreestanding -nostdlib -nostartfiles` (no OS/libc/crt0),
  `-fomit-frame-pointer` (saves space), `-Wl,-T,link_board.ld` (own layout).
- **freestanding ≠ hosted:** no libc, no `crt0`, no heap, `main` never returns
  — you supply startup code and I/O yourself.
- **Startup code** `start_main.S` (16 lines): set the stack, zero `.bss`, call `main` —
  reusable, tied to the linker script via symbols.
- **Linker script** `link_board.ld`: `MEMORY` (16K RAM from 0x0), `SECTIONS`
  (`.text.init` first → `_start` at 0), `_sbss`/`_ebss`, `_stack_top` at the top. Wrong
  `LENGTH` → stack into nothing → crash.
- **libgcc trap:** `/` and `%` without `m` in `-march` produce `__udivsi3` calls that
  are missing with `-nostdlib` as `undefined reference` → either the M extension (as in the project)
  or division by hand.
- **ELF → binary:** `objcopy -O binary` (drops `.bss`/metadata), then `bin2hex.py`
  (little-endian hex words for `$readmemh`).
- **Diagnostics:** `nm` (symbols, `U` = missing), map file (`-Wl,-Map`), `size`/`wc -c`
  (does it fit into the BRAM?), `objdump -d` (generated code).

The program is now built. Whether it runs *correctly* is the subject of the next part:
**[CP3 — Hardware-Level Debugging](CP3-c-debuggen.md).**

---

*See also: [G8 – Compiler & Linker](G8-compiler-linker.md),
[Chapter 4 – The Toolchain](04-toolchain.md),
[S12 – Bare-Metal Workflow](S12-bare-metal-workflow.md),
[Chapter 8 – M Extension](08-m-extension.md).*
