# G8 – From C Code to Program: Compiler, Linker and Linker Script

We write `main()` in C, and in the end a `firmware.hex` sits in the boot BRAM
of our RISC-V. In between lie *four* tools that turn the text into
machine code step by step. This chapter opens up the chain and shows what each
tool does – with a special focus on the **linker** and its **linker script**,
because that is where it is decided *where in memory* our program goes. Everything here is
the foundation for the bare-metal build in [Chapter 15](15-bare-metal.md) and the
big Linux build in [Chapter S8](S8-linux-build-make-detail.md).

## G8.1 The Translation Chain at a Glance

A single call of `gcc firmware.c -o firmware.elf` looks like *one*
operation. In reality **four programs** run one after another, each with its own
job and its own intermediate format:

```mermaid
flowchart LR
    C[".c<br/>source text"] -->|Preprocessor<br/>cpp| I[".i<br/>pure C text"]
    I -->|Compiler<br/>cc1| S[".s<br/>assembly code"]
    S -->|Assembler<br/>as| O[".o<br/>object file"]
    O -->|Linker<br/>ld| ELF[".elf<br/>executable"]
    H[".h / start_main.S"] -.-> I
    L["link_mmu.ld"] -.-> ELF
```

| Phase | Tool | Input → Output | What happens |
|-------|----------|-------------------|--------------|
| Preprocessor | `cpp` | `.c` → `.i` | resolve `#include`, `#define`, `#ifdef` |
| Compiler | `cc1` | `.i` → `.s` | C → assembly, optimization |
| Assembler | `as` | `.s` → `.o` | assembly → machine code (object) |
| Linker | `ld` | `.o…` → `.elf` | join objects, assign addresses |

💡 **Background – why four stages?** Each stage has *one* clearly defined
job and a standardized intermediate format. That makes the chain interchangeable: you can
inspect the `.s` by hand, mix a `.o` from assembly *and* one from C, or
use a different linker. We use exactly that: our startup code
`start_main.S` goes into the chain as assembly, `board_boot.c` as C – the linker
joins the two only at the end.

## G8.2 The Preprocessor – Pure Text Replacement

The preprocessor does **not understand C**. It works purely textually and handles everything
that begins with `#`:

- `#include <x.h>` → inserts the complete contents of the file,
- `#define UART_TX (*(volatile unsigned*)0x02000008)` → replaces every occurrence,
- `#ifdef … #endif` → drops or keeps parts of the code.

Our firmware code with its `#define` register addresses (see
[Chapter 15](15-bare-metal.md)) becomes an `.i` file in which **all macros are already
resolved** and all included headers are literally spelled out. The compiler
only sees pure C text without a single `#`.

🔧 **See for yourself.** With `gcc -E firmware.c` the chain stops after the
preprocessor and prints the `.i` to the screen. That way you see exactly what a
`#define` really produces – invaluable for broken macros.

## G8.3 The Compiler – from C to Assembly

Now comes the centerpiece: the compiler translates the pure C text into
**assembly code for our architecture**. From

```c
unsigned add(unsigned a, unsigned b){ return a + b; }
```

comes RISC-V assembly – roughly:

```asm
add:
    add  a0, a0, a1      # a0 = a + b  (arguments in a0/a1, return value in a0)
    ret                  # return
```

The compiler has to follow the **calling convention** (ABI): which register
holds which argument, where is the return value, which registers must a function
preserve? This is exactly what the flag `-mabi=ilp32` specifies, which appears in each of our
build scripts.

### Optimization

The compiler does not generate the assembly naively but **optimizes** it. The
level is determined by the `-O` flag:

| Flag | Meaning | Use in the project |
|------|-----------|--------------------|
| `-O0` | no optimization, 1:1 translation | debugging |
| `-O1` | moderate optimization, fast to compile | **our firmware** |
| `-O2` | more aggressive, longer compile | typical for applications |
| `-Os` | optimized for **code size** | when BRAM is tight |

Our board firmware builds with `-O1` (see `build_board.sh`); the RV32IMA core
without Zicsr even builds with `-Os`, because the 16 KiB BRAM is tight.

⚠️ **Trap – the optimized-away wait loop.** Optimization may rearrange code and
drop "unnecessary" accesses. For hardware registers that is fatal: the compiler would discard a
busy-wait loop on `UART_STAT` as "always reads the same thing".
That is why every register access **must** be `volatile` (see
[Chapter 15.4](15-bare-metal.md)). `volatile` is the brake that tells the optimizer:
hands off these accesses.

## G8.4 The Assembler – from Text to Machine Code

The assembler (`as`) translates the assembly *text* into real **machine instructions**,
that is, the 32-bit words that our RV32I core from [Chapter K1](K1-code-rv32i.md)
decodes. `add a0, a0, a1` becomes the bit pattern that the core splits in `K1.3` into
`opcode/rd/f3/rs1/rs2/f7`.

The result is an **object file** (`.o`). It still contains *no* final addresses, though.
The assembler does not know where `main` will end up or
at which address `_stack_top` falls – that is the linker's business. So at
these places it leaves **placeholders** and a list:

- a **symbol table**: which names does this file define (`add`, `main`), which
  does it need from outside (`_sbss`, `_stack_top`)?
- **relocations**: "at this point in the code, the address
  of symbol X has to be inserted later."

💡 **Two worlds in one `.o`.** An object file is sorted by **sections**:
`.text` for code, `.rodata` for constants, `.data` for
initialized globals, `.bss` for uninitialized globals. These names reappear
shortly in the linker script – they are the hinge between compiler and
linker.

## G8.5 The Linker – Parts into a Whole

The linker (`ld`) is the most exciting step. It receives **several** `.o` files
and turns them into **one** executable `.elf`. Three jobs:

```mermaid
flowchart TB
    subgraph Eingabe["Input"]
        A["start_main.o<br/>.text .bss"]
        B["board_boot.o<br/>.text .rodata .data .bss"]
    end
    A --> M
    B --> M
    LD["link_mmu.ld<br/>(blueprint)"] --> M
    M["Linker ld"] --> R1["1. Collect sections<br/>all .text together, all .data…"]
    R1 --> R2["2. Resolve symbols<br/>_stack_top, main, _sbss…"]
    R2 --> R3["3. Assign addresses<br/>every byte gets its place"]
    R3 --> ELF["firmware.elf"]
```

1. **Join sections.** All `.text` parts of all `.o` files are concatenated into *one*
   `.text`, likewise `.data`, `.bss` etc.
2. **Resolve symbols.** `start_main.o` calls `main` – the linker fills in the real
   address of `main` from `board_boot.o`. If a symbol is missing, you get the
   infamous error `undefined reference to …`.
3. **Assign addresses.** Each section gets a fixed start address, and all
   placeholders from step G8.4 are filled with real numbers.

But by **what rules** does the linker assign addresses? How does it know that our
code must start at `0x00000000` and the stack sits at the very top of RAM? That is in the
**linker script**.

## G8.6 The Linker Script – the Blueprint of Memory

The linker script (`.ld`) is the blueprint by which the linker fills the address space.
It has two main parts: **`MEMORY`** (which memory regions exist?) and
**`SECTIONS`** (which section goes where?). Let us look at the **real**
project script `link_mmu.ld` in full:

```ld
/* Linker script for the MMU test: 512 KiB RAM (room for 4 KB-aligned
   page tables and scratch pages at 0x10000/0x11000). */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 512K }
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

Only **16 lines** – and they determine the entire memory layout of our firmware.
Let us walk through them.

### The Memory Region: `MEMORY`

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 512K }
```

Here there is *one* memory region called `RAM`, which starts at address `0x00000000`
and is `512K` in size. `(rwx)` means: readable, writable, executable. For the
MMU test, the 512 KiB are deliberately chosen this large – the comment says it: room for
"4 KB-aligned page tables and scratch pages at 0x10000/0x11000".

### The Entry Point: `ENTRY`

```ld
ENTRY(_start)
```

`ENTRY` defines the **entry symbol**: `_start`. That is exactly the label from
our `start_main.S` (see G8.8). It tells the linker which function is the *first*
code to execute – and exactly this symbol marks the ELF's start point.

### Placement: `SECTIONS`

```ld
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
```

The **location counter** `.` (the dot) is the "current address". It is set to
`0x00000000` – the first code has to lie there, because our core starts at PC 0 after
reset ([Chapter K1.9](K1-code-rv32i.md): "On reset everything starts
at PC 0 in fetch"). Then the linker fills the `.text` section: first
`*(.text.init)`, then `*(.text*)`.

📐 **Why `.text.init` first?** The order is deliberate. Our startup code lives
in `.section .text.init`, and because this section is named **first** in the script,
`_start` ends up at the very front – at address 0. So after reset the processor
meets our startup code first. Without this trick, `main` or something else could sit at the front, and the core would jump
into the void.

```ld
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
```

Right after the code come the **constants** (`.rodata`, e.g. string literals
like `"Hallo vom eigenen RISC-V!"`) and the **initialized globals** (`.data`,
e.g. `int zaehler = 42;`). The additions `.srodata`/`.sdata` are the "small" variants
for data that RISC-V reaches quickly via the `gp` register. Every section
ends with `> RAM` – it is placed in the `RAM` region, and `.` advances
accordingly.

```ld
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
```

The `.bss` section holds the **uninitialized globals** (`int zustand;`). A lot
happens here:

- `(NOLOAD)` – this section does occupy *address space*, but **no data**
  is written into the file (more on the big trap in G8.9).
- `. = ALIGN(4)` – the current address is rounded up to a **multiple of 4**
  so that the word loop in the startup code works cleanly.
- `_sbss = .` and `_ebss = .` – here the script defines **two symbols**: start
  and end of the BSS region. The startup code needs exactly these two markers to
  know *which* memory it has to zero.

### The Stack Pointer

```ld
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
```

Finally, the script defines the symbol `_stack_top` as the **top end of
RAM** (`ORIGIN + LENGTH` = `0x0 + 512K`). On RISC-V the stack grows **downwards**,
so you put the stack pointer at the very top, and it moves toward
smaller addresses with every push. The startup code grabs this symbol first thing.

### The Finished Layout

```mermaid
flowchart TB
    subgraph RAM["RAM: 0x00000000 … 0x00080000 (512K)"]
        direction TB
        T[".text<br/>_start, main, code<br/>from 0x0"]
        RO[".rodata<br/>constants, strings"]
        D[".data<br/>init. globals"]
        BSS[".bss<br/>_sbss … _ebss<br/>uninit. globals"]
        FREI["… free RAM …"]
        STACK["Stack<br/>grows downwards ↓<br/>_stack_top = 0x80000"]
    end
    T --> RO --> D --> BSS --> FREI --> STACK
```

## G8.7 Building Freestanding: `-nostdlib` and `-nostartfiles`

A normal C program on a PC is linked with the **C standard library** (libc) and
a hidden startup object (`crt0.o`). It is `crt0` that actually runs first: it sets up the stack, zeroes BSS, calls `main` – and when
`main` returns, it calls `exit`. On our bare core there is **none
of that**: no operating system, no libc, no `crt0`. That is why we build
**freestanding**. The decisive flags appear in every
build script, here for real from `build_board.sh`:

```bash
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_boot.c -o board.elf
```

| Flag | Effect |
|------|---------|
| `-ffreestanding` | make no assumption that a hosted environment exists (`main` is not special) |
| `-nostdlib` | **do not** link the standard library (no `printf`, `malloc`) |
| `-nostartfiles` | **no** `crt0.o` – we supply the startup code ourselves |
| `-Wl,-T,link_board.ld` | pass our own **linker script** through to the linker |

💡 **Why without libc?** libc presupposes a world that does not exist bare-metal:
file descriptors, `brk`/`sbrk` for the heap, system calls to an OS. On
the bare core it would reach into the void at the first `printf`. Instead of
laboriously propping it up, we leave it out and build the tiny parts we
need ourselves (a `putc`, a decimal output – see
[Chapter 15.5](15-bare-metal.md)).

⚠️ **Consequence of `-nostartfiles`.** Whoever omits `crt0` **must** do its job
themselves: stack, BSS, the `main` call. If you forget this, there is no
stack pointer on entry to `main` – and the first function call crashes. That is exactly what
`start_main.S` does.

## G8.8 Our Own Startup Code `start_main.S`

Here is the project's **real** startup code – what `crt0` would otherwise do, in
ten lines:

```asm
/* Startup for PicoRV32: set the stack pointer, zero .bss, call main().
   The zeroing is necessary because firmware.hex only covers the loaded sections –
   uninitialized C globals (e.g. keyboard state) would otherwise be undefined. */
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main
3:  j    3b
```

Three jobs, and each is tied directly to the linker script:

1. **Set the stack** – `la sp, _stack_top`. Loads the address of the symbol
   `_stack_top`, which `link_mmu.ld` defined as `ORIGIN(RAM)+LENGTH(RAM)`
   (G8.6). Only now does a valid stack pointer exist.
2. **Zero BSS** – the loop runs from `_sbss` to `_ebss` (both symbols from
   the linker script!) and writes `zero` word by word. `bgeu t0, t1, 2f`
   exits as soon as `t0` reaches the end.
3. **Call `main`** – `call main`. The linker has filled in the real address of `main`
   (G8.5). `3: j 3b` is the infinite loop afterwards: bare-metal, `main` never
   returns (there is no `exit`).

📐 **The interplay of the symbols.** `start_main.S` *uses* four symbols that it
does not define itself: `_stack_top`, `_sbss`, `_ebss` and `main`. Three of them
come from the **linker script**, one from `board_boot.c`. The linker is the
mediator that brings all this together in G8.5. Startup code and linker script are
*a pair* – you cannot understand one without the other.

## G8.9 The Real Trap: `.bss` Is Not in `firmware.hex`

This is the subtlest and most important point of the whole chapter. Recall
the path from the ELF to the loadable firmware (from `build_board.sh`):

```bash
riscv-none-elf-objcopy -O binary board.elf board.bin   # ELF -> raw binary
python3 bin2hex.py board.bin firmware.hex              # binary -> hex words
```

The `firmware.hex` is embedded in the BRAM and is the memory
content after reset. Now the punchline: the linker script says `.bss (NOLOAD)`. That means the
`.bss` section **occupies address space but contains no data in the file**. In
`board.bin`, and hence in `firmware.hex`, **nothing** is stored for BSS –
and whatever is in the BRAM at those addresses after reset is **undefined**
(some initial value of the block RAM cells).

```mermaid
flowchart LR
    subgraph ELF["board.elf (describes everything)"]
        t1[".text"] --- r1[".rodata"] --- d1[".data"] --- b1[".bss NOLOAD<br/>addresses only"]
    end
    ELF -->|objcopy -O binary| BIN
    subgraph BIN["firmware.hex (loaded data only)"]
        t2[".text"] --- r2[".rodata"] --- d2[".data"]
        gap["⚠ no .bss!"]
    end
    BIN -->|reset: into the BRAM| HW["BSS addresses = random<br/>→ startup code MUST zero"]
```

The C standard, however, requires: every uninitialized global variable is **0** at
program start. On a PC the loader/`crt0` takes care of that. We have no
loader – so **the startup code has to do it**. That is exactly what the BSS zeroing loop in
`start_main.S` (G8.8) is for, and exactly what the comment in the file says:

> "The zeroing is necessary because firmware.hex only covers the loaded sections –
> uninitialized C globals (e.g. keyboard state) would otherwise be undefined."

⚠️ **The nasty bug.** If you omit the zeroing loop, *the firmware usually still runs* – in
simulation BRAM cells are often initialized to 0, on real hardware they are not. Then
a global `int zaehler;` suddenly has a random value, and the error occurs **only on the board**, only sometimes, and only for
certain variables. Such bugs cost hours. The rule is therefore
firm: *If you have `.bss (NOLOAD)` in the script, you must zero BSS in the startup code.*

## G8.10 Static vs. Dynamic Linking

So far we have linked **statically**: all `.o` files are baked firmly into *one* ELF,
with no external dependencies at runtime. There are other ways:

| | static | dynamic |
|---|----------|-----------|
| Libraries | copied in (`libc.a`) | loaded at runtime (`libc.so`) |
| Loader needed? | no | yes (`ld.so` resolves symbols at startup) |
| File size | larger | smaller (shares the `.so`) |
| Bare-metal | **the only option** | impossible (no loader, no OS) |

For our bare core the question does not even arise: there is no dynamic loader,
no `.so` files, no filesystem at boot – so **always static**.

💡 **Link to Linux.** This reappears in the Linux part as well: the very first
userspace program the kernel starts (`/init`) is linked **statically**. It
runs *before* any loader or shared library is available – a
dynamically linked `/init` would not find its `libc.so` and the kernel would abort with a
panic. The whole path from C source to the finished kernel image with a
static `/init` is the subject of [Chapter S8](S8-linux-build-make-detail.md).

## G8.11 The Three Linker Scripts of the Project

That the linker script has to match the **real RAM size** is shown by the fact that
our project has *three* nearly identical scripts – they differ only in the
`LENGTH`:

| Script | `LENGTH` | Used for |
|--------|----------|-------|
| `link_board.ld` | 16K | board boot firmware, 16 KiB boot BRAM |
| `link_m9.ld` | 128K | M9 boot firmware, 128 KiB BRAM |
| `link_mmu.ld` | 512K | MMU test, room for page tables |

The structure (MEMORY, SECTIONS, `.text.init` first, BSS with `_sbss`/`_ebss`,
`_stack_top` at the top) is **the same** in all three – only the size of the `RAM` region
changes.

⚠️ **Trap (real).** If you use the wrong script, `_stack_top` ends up outside the
real memory. If `link_mmu.ld` (512K) puts the stack at `0x80000` but the BRAM
is only 16K, the stack pointer points into nothing – the first function call
writes to nonexistent memory, and the firmware crashes immediately. Every
firmware therefore needs its **matching** linker script. Compare the same warning
in [Chapter 15.3](15-bare-metal.md).

## G8.12 The Whole Chain in One Example

Let us put it all together. This is how `start_main.S` + `board_boot.c` become
`firmware.hex` (real, from `build_board.sh`):

```bash
# 1. Preprocessor + compiler + assembler + linker in one call (freestanding)
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_board.ld start_main.S board_boot.c -o board.elf
# 2. ELF -> raw binary (only the loaded sections, .bss drops out!)
riscv-none-elf-objcopy -O binary board.elf board.bin
# 3. Binary -> hex words for the BRAM ($readmemh)
python3 bin2hex.py board.bin firmware.hex
```

```mermaid
flowchart LR
    SA["start_main.S"] --> GCC
    CC["board_boot.c"] --> GCC
    LD["link_board.ld"] -.-> GCC
    GCC["gcc<br/>cpp→cc1→as→ld"] --> ELF["board.elf"]
    ELF -->|objcopy| BIN["board.bin"]
    BIN -->|bin2hex.py| HEX["firmware.hex"]
    HEX -->|into the BRAM| CPU["own RISC-V"]
```

The single `gcc` call passes internally through all four stages from G8.1. The
linker script controls the last one, `objcopy` throws out `.bss` (G8.9), and
`bin2hex.py` turns the result into the hex words that the core finds after reset as its own
program.

## G8.13 Summary

- The **translation chain** has four stages: preprocessor (`.c`→`.i`), compiler
  (`.i`→`.s`), assembler (`.s`→`.o`), linker (`.o…`→`.elf`).
- The **compiler** translates C to assembly and **optimizes** (`-O1` in the project);
  `volatile` protects register accesses from optimization.
- The **assembler** produces real machine code but leaves addresses as placeholders
  with a symbol table and relocations.
- The **linker** joins sections, resolves symbols and assigns addresses –
  according to the **linker script**.
- The **linker script** (`link_mmu.ld`) uses `MEMORY`/`SECTIONS` to fix: code at
  `0x0` (`.text.init` first), `.bss` with `_sbss`/`_ebss`, `_stack_top` at the top.
- **Freestanding** (`-nostdlib -nostartfiles`): no libc, no `crt0`; our own
  startup code `start_main.S` sets the stack, zeroes BSS, calls `main`.
- **The trap:** `.bss (NOLOAD)` is **not** in `firmware.hex` – the
  startup code **must** zero BSS itself, otherwise random values appear on real hardware.
- **Static** linking is mandatory bare-metal; Linux's `/init` is static too
  ([Chapter S8](S8-linux-build-make-detail.md)).

That completes the path from C code to a runnable program – the toolkit
for every firmware we bring onto our own RISC-V.

---

*Continue with [Chapter 15 – Bare-Metal Programming of the Core](15-bare-metal.md).*
