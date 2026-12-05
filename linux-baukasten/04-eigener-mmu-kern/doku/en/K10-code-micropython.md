# K10 – MicroPython on Our Own RISC-V (Code Walkthrough)

This code walkthrough shows the **real source code** of our MicroPython port –
every file, every hardware connection, the loader and the complete build flow.
While [S6](S6-micropython.md) gives the "do-it-yourself" overview (build, flash,
get going), here we go **deeper**: how MicroPython's stdin/stdout meets our UART,
how `firmware.bin` gets into SDRAM, and how the MicroPython repo plus our port
become a single binary file. At the end there is an **honest debugging point**: on
the board the REPL runs, but not yet reliably.

## K10.1 What MicroPython is – and why bare-metal

MicroPython is a lean Python 3 implementation written in C for microcontrollers.
Instead of the many megabytes of CPython, the whole interpreter fits into a few
hundred KB: lexer, compiler to bytecode, VM and garbage collector – at its core,
Python needs nothing more. Normally such an environment runs **on top of an
operating system** (the OS supplies `malloc`, files, a terminal). We deliberately
have **no OS** underneath: our port is **bare-metal** – MicroPython is the only
program on the processor, talks directly to the UART registers and manages its heap
itself in a static array in SDRAM.

💡 **Why our own port?** Because we built our own SoC ([Chapter 7](07-rv32i-kern.md)
ff.). There is no ready-made port for "our" RISC-V with "our" UART. A port is
exactly the thin layer that says: *this is what the hardware looks like, this is
how you output a character, this is how you bring one in, here is the memory*. The
rest – parser, compiler, VM – is inherited unchanged from the MicroPython tree.

```mermaid
graph TD
    subgraph Unveraendert["from the MicroPython repo (unchanged)"]
        LEX[Lexer] --> COMP[Compiler -> bytecode]
        COMP --> VM[VM / runtime]
        VM --> GC[Garbage collector]
    end
    subgraph Port["our port (python/port/)"]
        IO[uart_core.c: stdin/stdout]
        START[start.S: startup code]
        LD[link_mp.ld: SDRAM layout]
        CFG[mpconfigport.h: configuration]
        MAIN[main.c: REPL + heap]
    end
    VM --> IO
    IO --> HW[(our UART SoC)]
    MAIN --> VM
```

## K10.2 The port at a glance

The port lives in the project under `python/port/` and is derived from the
MicroPython `minimal` port. It consists of a few small files – each with exactly
one job:

| File | Role |
|------|------|
| `uart_core.c` | MicroPython's stdin/stdout onto our UART |
| `start.S` | RISC-V startup code: set stack, zero `.bss`, `main()` |
| `link_mp.ld` | linker script: everything into SDRAM from `0x80000000` |
| `mpconfigport.h` | minimal configuration, 2 MB heap, no float |
| `main.c` | entry point: heap/VM init, banner, REPL loop, GC stubs |
| `mphalport.h` | HAL stubs (`ticks_ms`, interrupt character) |
| `qstrdefsport.h` | empty – no port-specific QSTRs needed |
| `Makefile` | which sources get built, flags, `firmware.bin` |

All together that is **under 200 lines** of our own code. The rest comes from
MicroPython's `shared/` directory (REPL, readline, mini libc) and the VM core. Let's
go through our own files in order.

## K10.3 `uart_core.c` – Python talks through our UART

This is the heart of the hardware connection. For **every** output MicroPython
calls `mp_hal_stdout_tx_strn()` and for **every** input `mp_hal_stdin_rx_chr()`. We
have to supply these two functions – and they address our UART registers directly:

```c
#define UART_TX   (*(volatile unsigned int *)0x02000008u)
#define UART_STAT (*(volatile unsigned int *)0x0200000Cu)
#define UART_RX   (*(volatile unsigned int *)0x02000014u)
```

Three memory-mapped registers of our SoC: `UART_TX` sends a byte, `UART_STAT` is the
status word (bit 0 = TX still busy, bit 1 = an RX byte is waiting), `UART_RX`
delivers the received byte. The `volatile` is crucial: it forbids the compiler from
optimizing the accesses away – every one has to really go to the register.

```c
int mp_hal_stdin_rx_chr(void) {
    while (!(UART_STAT & 2u)) { }        // wait until an RX byte is there
    return (int)(UART_RX & 0xFFu);
}
```

**Receiving one character**, blocking: we poll `UART_STAT` for bit 1 (`& 2u`). As
long as no byte is there, we spin in the empty loop. When one arrives, we read the
lower eight bits from `UART_RX`. No interrupt, no buffer – pure polling.

```c
mp_uint_t mp_hal_stdout_tx_strn(const char *str, mp_uint_t len) {
    mp_uint_t n = len;
    while (n--) {
        while (UART_STAT & 1u) { }       // wait until TX is free
        UART_TX = (unsigned char)*str++;
    }
    return len;
}
```

**Sending a string**: for each byte we first wait until the transmitter is free
(bit 0 of `UART_STAT` falls to 0), and then write the byte to `UART_TX`. The return
value is the number of characters sent.

💡 **That is the entire driver layer** – two functions, a good 15 lines. Everything
Python outputs (banner, `>>>` prompt, every `print()`) runs through
`mp_hal_stdout_tx_strn`; everything you type, through `mp_hal_stdin_rx_chr`. The
readline and REPL layer in the `shared/` tree only calls these two and knows nothing
about our hardware.

⚠️ **No FIFO.** There is no buffering at all. Characters arriving between two calls
of `mp_hal_stdin_rx_chr` are lost, because the hardware receiver holds only one
byte. This is the FIFO trap from [S6](S6-micropython.md) – and is connected to the
debugging point in K10.10.

## K10.4 `start.S` – the first instruction after the jump

The loader loads `firmware.bin` to `0x80000000` and jumps there. The very first code
that then runs is `_start` from `start.S` – before C is even possible, because
without a stack there can be no C code:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _estack           /* stack pointer to the upper end of SDRAM */
    la   t0, _sbss             /* zero .bss */
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  li   a0, 0
    li   a1, 0
    call main                  /* start MicroPython */
3:  j    3b                    /* main does not return */
```

Three steps, necessary in this order:

1. **Set the stack pointer** (`la sp, _estack`) – the symbol `_estack` comes from the
   linker script and points to the very top of SDRAM (8 MB). From now on function
   calls and local variables are possible.
2. **Zero `.bss`** – loop `1:` runs from `_sbss` to `_ebss` and writes 0
   everywhere. This is important because `.bss` holds all uninitialized global
   variables **including the 2 MB Python heap array** (see K10.6). C requires those
   to start at 0; a ROM firmware doesn't bring the zero area along, so we zero it
   ourselves.
3. **Call `main()`** – `a0`/`a1` (argc/argv) to 0, then `call main`. If `main`
   unexpectedly returns, the infinite loop `3:` catches the processor.

📐 This is the same pattern as in the mini-kernel startup code: without a stack and
without a zeroed `.bss`, not a single C instruction can run reliably. `start.S`
builds exactly these basic prerequisites.

## K10.5 `link_mp.ld` – everything into SDRAM

The linker script determines where in the address space each section lands. For us:
completely into the 8 MB SDRAM from `0x80000000`.

```ld
MEMORY { RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 8M }
ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _estack = ORIGIN(RAM) + LENGTH(RAM);   /* stack at the very top (8 MB) */
}
```

Important points:

- **A single memory region** `RAM` from `0x80000000`, 8 MB long, `rwx`
  (read/write/execute). Our SoC executes code directly from SDRAM – there is no
  separate flash/ROM for the interpreter.
- **`.text.init` first** – so that `_start` sits at the very beginning
  (`0x80000000`), exactly where the loader jumps.
- **`.bss (NOLOAD)`** occupies no space in the file. That is why `start.S` has to
  zero it at runtime. The symbols `_sbss`/`_ebss` mark start and end – exactly the
  ones `start.S` uses in K10.4.
- **`_estack`** sits at the upper end (`ORIGIN + LENGTH` = `0x80800000`). The stack
  grows from there downward, the code/heap from the bottom upward – they meet in
  the middle of the 8 MB.

## K10.6 `mpconfigport.h` – the minimal Python

This header file switches MicroPython features on or off. We deliberately run lean
– only what a real REPL needs:

```c
#define MICROPY_CONFIG_ROM_LEVEL          (MICROPY_CONFIG_ROM_LEVEL_MINIMUM)
#define MICROPY_ENABLE_COMPILER           (1)
#define MICROPY_ENABLE_GC                 (1)
#define MICROPY_HELPER_REPL               (1)
#define MICROPY_ENABLE_EXTERNAL_IMPORT    (0)
#define MICROPY_MODULE_FROZEN_MPY         (0)   // no mpy-cross needed
```

We start from `ROM_LEVEL_MINIMUM` and deliberately add four things: the
**compiler** (source → bytecode), the **GC** (automatic memory management), the
**REPL helper** (the `>>>` multi-line logic) and – implicitly through these – the
VM. `EXTERNAL_IMPORT` and `FROZEN_MPY` are off: we have no file system and no
frozen modules, hence no `import` from outside.

```c
#define MICROPY_PY_BUILTINS_FLOAT         (0)   // no FPU -> without float
```

⚠️ **No floating point.** Our RV32IMA core has no FPU. If we switched float on,
everything would have to compute in slow software emulation and the code would grow
larger. So: integers yes (including arbitrarily large bignums such as `2**100`),
`3.14` no. This is the same decision as in [S6](S6-micropython.md).

```c
#define MICROPY_HW_BOARD_NAME "NanoSipeed RV32IMA"
#define MICROPY_HW_MCU_NAME   "eigener-riscv"

#define MICROPY_HEAP_SIZE     (2 * 1024 * 1024)   // 2 MB Python heap
```

Board and MCU name end up in the banner (`sys.implementation`). The **heap** is
generous at 2 MB – we have 8 MB of SDRAM, so it costs nothing. This constant becomes
the size of the heap array in `main.c` (K10.7). The `sys` submodules
(`SYS_MODULES/EXIT/PATH/ARGV`) are all off, to stay small.

## K10.7 `main.c` – heap, VM, banner, REPL

`main.c` is the C entry point that `start.S` calls. First the **heap** – a static
array whose size comes from `mpconfigport.h`:

```c
static char *stack_top;
#if MICROPY_ENABLE_GC
static char heap[MICROPY_HEAP_SIZE];   // 2 MB in .bss
#endif
```

This `heap[]` lives in `.bss` (uninitialized) – which is exactly why `start.S` zeroes
the `.bss` before it jumps here. The actual `main`:

```c
int main(int argc, char **argv) {
    int stack_dummy;
    stack_top = (char *)&stack_dummy;

    #if MICROPY_ENABLE_GC
    gc_init(heap, heap + sizeof(heap));
    #endif
    mp_init();
    banner();
    for (;;) {
        pyexec_friendly_repl();        // the Python REPL
    }
    mp_deinit();
    return 0;
}
```

The flow:

1. **Remember `stack_top`** – the address of the local `stack_dummy` later serves the
   GC as the upper limit of the stack (see `gc_collect` below).
2. **`gc_init(heap, heap + sizeof(heap))`** – hands the garbage collector the 2 MB as
   its working memory.
3. **`mp_init()`** – initializes the MicroPython runtime.
4. **`banner()`** – outputs the start screen via `mp_hal_stdout_tx_strn`
   ("MicroPython auf dem EIGENEN RISC-V (RV32IMA)", "Tang Nano 20K ...").
5. **`pyexec_friendly_repl()` in an infinite loop** – this is the actual REPL from
   the `shared/` tree. It reads lines (via our `mp_hal_stdin_rx_chr`), compiles,
   executes, outputs the result – forever.

Then the **garbage collector**. MicroPython needs from us the function that, during
a collection, scans the "roots" – all pointers still in use:

```c
void gc_collect(void) {
    void *dummy;
    gc_collect_start();
    gc_collect_root(&dummy, ((mp_uint_t)stack_top - (mp_uint_t)&dummy) / sizeof(mp_uint_t));
    gc_collect_end();
}
```

We scan only the **stack** between `&dummy` (now, bottom) and `stack_top`
(remembered in `main`, top). Objects to which a pointer points from there count as
alive. The comment in the code is honest: *stack roots only, no CPU register spills*
– a pointer held only in registers would be overlooked. For a bare-metal REPL a
deliberate, simple compromise.

Finally the **stubs** that MicroPython expects at link time, which we, without a
file system/OS, merely "disconnect":

```c
mp_lexer_t *mp_lexer_new_from_file(qstr filename) { mp_raise_OSError(MP_ENOENT); }
mp_import_stat_t mp_import_stat(const char *path)  { return MP_IMPORT_STAT_NO_EXIST; }
void nlr_jump_fail(void *val)                      { for (;;) { } }
void MP_NORETURN __fatal_error(const char *msg)    { for (;;) { } }
```

No `import` of files, no file exists, and an uncaught or fatal error halts the
processor in an infinite loop – on bare metal there is nowhere to "crash" to.

💡 **The entire hardware connection** thus hangs on the three registers
`0x02000008/0C/14`: no intermediate layer, no OS, no buffering – Python writes and
reads the UART directly by polling (K10.3), the GC sees only the stack, the heap is
a static array. There is no more operating system than that.

## K10.8 `boot_mp.c` – the M-mode loader

Before MicroPython runs, `firmware.bin` has to get into SDRAM. A tiny loader takes
care of that, sitting in the bitstream as BRAM firmware. It runs in **M-mode** and
needs neither S-mode nor a device tree – it only loads and jumps:

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_RX   (*(volatile unsigned*)0x02000014u)
#define APP_LOAD  0x80000000u

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static unsigned gc(void){ while(!(UART_STAT&2u)){} return UART_RX&0xFFu; }
static unsigned u32(void){ unsigned a=gc(),b=gc(),c=gc(),d=gc(); return a|(b<<8)|(c<<16)|(d<<24); }
```

The same UART registers as the port, the same polling logic: `pc`/`ps` send, `gc`
receives a byte, `u32` assembles a **little-endian 32-bit number** from four bytes.
`APP_LOAD` is the SDRAM target `0x80000000`.

```c
void main(void){
    ps("\r\nNanoSipeed MicroPython-Loader bereit.\r\nSENDPY\r\n");
    unsigned n = u32();                       /* size of firmware.bin */
    unsigned char *dst = (unsigned char*)APP_LOAD;
    for (unsigned i=0;i<n;i++) dst[i]=(unsigned char)gc();  /* no echo (no FIFO) */
    ps("\r\nGeladen. Starte MicroPython...\r\n");
    ((void(*)(void))APP_LOAD)();              /* jump into SDRAM (M-mode) */
    for(;;){}
}
```

The **SENDPY protocol** is deliberately primitive:

1. The loader prints `SENDPY` – the signal to the host: *send the firmware now*.
2. The host first sends **4 bytes of length** (LE), then exactly that many **raw
   bytes**.
3. The loader reads `n = u32()`, then byte by byte `n` bytes to `0x80000000`.
   ⚠️ It sends **nothing back while receiving** – no echo, no acknowledgment –,
   because our UART has no FIFO: a simultaneous TX byte would disturb the reception
   of an RX byte.
4. Then the jump: `((void(*)(void))APP_LOAD)()` casts the address to a function
   pointer and calls it – the processor lands directly on `_start` (K10.4). No
   return; the loader has done its job.

On the host side, `python/upload_mp.py` does the counterpart: wait for `SENDPY`,
send `struct.pack("<I", len(app))` + the bytes (in 4 KB blocks), then switch to the
interactive REPL. `python/test_mp.py` is the non-interactive variant that sends a
few test lines (`print('HALLO ...', 6*7)`, `print(2**32)`) and records the output.

```mermaid
sequenceDiagram
    participant Host as upload_mp.py (PC)
    participant Boot as boot_mp.c (BRAM, M-mode)
    participant SDRAM as SDRAM 0x80000000
    Boot->>Host: "SENDPY"
    Host->>Boot: 4 bytes length (LE)
    Host->>Boot: firmware.bin (raw bytes)
    Boot->>SDRAM: write byte by byte
    Boot->>SDRAM: jump to 0x80000000
    SDRAM->>Host: banner + ">>>" (MicroPython running)
```

## K10.9 The build flow

Two scripts lead from source code to runnable firmware: one builds MicroPython, one
the loader bitstream.

**Step 1 – `python/build-micropython.sh`** copies our port into the MicroPython tree
and calls `make`:

```bash
MP=micropython
PORTDIR="$MP/ports/nanosipeed"
mkdir -p "$PORTDIR"
cp port/* "$PORTDIR/"
make -C "$PORTDIR" CROSS_COMPILE="$TC/riscv-none-elf-" -j"$(nproc)"
```

The port is placed as a new "port" `ports/nanosipeed` into the unmodified
MicroPython clone and compiled with the **`riscv-none-elf-`** toolchain from
`~/oss-cad-suite`. The `Makefile` sets the decisive flags:

```make
CFLAGS_ARCH = -march=rv32ima_zicsr -mabi=ilp32 -ffreestanding
LDFLAGS += -nostdlib -T link_mp.ld -Map=$@.map --cref --gc-sections
```

- **`-march=rv32ima_zicsr -mabi=ilp32`** – exactly our core: RV32 with I, M
  (multiply/divide), A (atomics) and Zicsr (CSRs), 32-bit ABI.
- **`-ffreestanding` / `-nostdlib`** – **no C library**. There is no operating
  system that could supply a libc.
- **`-T link_mp.ld`** – our linker script from K10.5 (everything into SDRAM).
- **`--gc-sections`** together with `-fdata-sections -ffunction-sections` throws out
  unused code/data – important so that the firmware stays small.

💡 **Where do the libc functions come from, then?** From MicroPython's own
`shared/libc/`. The `Makefile` lists them among the sources:

```make
SRC_C = \
    main.c \
    uart_core.c \
    shared/libc/printf.c \
    shared/libc/string0.c \
    shared/readline/readline.c \
    shared/runtime/pyexec.c \
    shared/runtime/stdout_helpers.c \

SRC_S = start.S
```

`string0.c` supplies `memcpy`/`memset`/`strlen`, `printf.c` a minimal `printf` –
just enough for the interpreter without a real libc; plus `readline.c` (line input)
and `pyexec.c` (REPL). At the end, `objcopy -O binary -j .text -j .rodata -j .data`
extracts the raw **`firmware.bin`** (~470 KB) from `firmware.elf` – exactly the
format that the loader pushes byte by byte into SDRAM.

**Step 2 – `build_mp_board.sh`** builds the bitstream with the loader as BRAM
firmware. It compiles `boot_mp.c` (plus `start_main.S`), converts it with
`bin2hex.py` into `firmware.hex` (the BRAM initialization) and synthesizes the same
SoC RTL as `soc_sdram_board`:

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -fomit-frame-pointer -Wl,-T,link_board.ld start_main.S boot_mp.c -o bootmp.elf
"$TC/riscv-none-elf-objcopy" -O binary bootmp.elf bootmp.bin
python3 -I "$MK/bin2hex.py" bootmp.bin firmware.hex >/dev/null
```

Then `yosys` (synthesis) → `nextpnr-himbaechel` (place & route) → `gowin_pack`
(bitstream) for the Tang Nano 20K (`GW2AR-LV18QN88C8/I7`, family `GW2A-18C`), result
`mp_board.fs`. The SoC brings UART TX/RX, SDRAM controller, CLINT and PLIC – the same
cores as the Linux SoC.

```mermaid
graph LR
    subgraph A["Build firmware"]
        REPO[micropython/ repo] --> MK[make in the port]
        PORT[port/*] --> MK
        MK --> ELF[firmware.elf]
        ELF -->|objcopy| BIN[firmware.bin ~470 KB]
    end
    subgraph B["Build bitstream"]
        BOOT[boot_mp.c] --> HEX[firmware.hex BRAM]
        HEX --> SYN[yosys -> nextpnr -> gowin_pack]
        RTL[soc_sdram_board.v ...] --> SYN
        SYN --> FS[mp_board.fs]
    end
    FS -->|openFPGALoader| BOARD[(Tang Nano 20K)]
    BIN -->|upload_mp.py / SENDPY| BOARD
```

## K10.10 ⚠️ Honest status: the REPL runs – not yet reliably

Here is the unvarnished picture from the real board:

- **What works:** After flashing `mp_board.fs`, the loader prints `SENDPY`,
  `upload_mp.py` transfers the ~470 KB in ~40 s, the jump into SDRAM works, and
  **the MicroPython banner appears** cleanly. The `>>>` prompt comes, and **simple
  expressions – such as list literals – are evaluated correctly**. So the port is
  fundamentally runnable: compiler, VM and UART I/O work together.

- **What still fails:** **Many evaluations still abort.** After the first, simple
  inputs, more complex expressions deliver no or wrong results, or the REPL hangs.

The cause is **not yet conclusively clarified**. Two plausible directions, both
still open:

1. **SDRAM reliability under load.** Interpreter *and* 2 MB heap live in SDRAM. As
   soon as VM and GC work heavily over the bus (timing-critical refresh/burst
   accesses), a single corrupted word could be enough to damage bytecode or a heap
   pointer. The fact that the banner (little SDRAM load) comes through cleanly and
   only the compute load brings the problem fits this.
2. **A core edge case.** A rarely hit path in the RV32IMA core (a particular `A`
   atomic, a shift/multiply corner case, a CSR access) that the VM uses more
   intensively than our tests so far.

💡 **Next debugging steps** (roadmap, not done): run an SDRAM stress test in M-mode
(write large blocks/read back/compare) for direction 1; run the core in simulation
with the same bytecode sequences and compare registers/memory against the board for
direction 2. Only once a lead is confirmed is the fix worthwhile.

⚠️ In addition – independently of that – the **missing UART buffering** from
K10.3/K10.8 remains: without an RX FIFO, characters are lost on fast input. That is
a second, separately solvable topic (a small 16-byte RX FIFO in the SoC, see
[S6](S6-micropython.md)).

## K10.11 Summary

- **MicroPython bare-metal** on our own RV32IMA: a dedicated port in `python/port/`,
  under 200 lines of our own code, the rest from the MicroPython tree.
- **`uart_core.c`** is the whole driver layer – `mp_hal_stdout_tx_strn` /
  `mp_hal_stdin_rx_chr` address the UART registers `0x02000008/0C/14` by polling.
- **`start.S`** (stack, zero `.bss`, `main`), **`link_mp.ld`** (everything into SDRAM
  from `0x80000000`), **`mpconfigport.h`** (minimal, 2 MB heap, no float),
  **`main.c`** (heap array, `mp_init`, banner, `pyexec_friendly_repl`, GC stubs).
- **`boot_mp.c`** loads `firmware.bin` into SDRAM via the **SENDPY protocol** and
  jumps in in M-mode; `upload_mp.py` is the host counterpart.
- **Build:** `build-micropython.sh` (port into the tree, `make`, `riscv-none-elf`,
  `-nostdlib` + `string0.c`/`printf.c`) → `firmware.bin`; `build_mp_board.sh` →
  loader bitstream `mp_board.fs`.
- **Honest status:** Banner and simple expressions run on the board, many
  evaluations still fail – an open debugging point between SDRAM reliability under
  load and a core edge case.

For the "do-it-yourself" overview (build, flash, first steps, RX FIFO, SD card
idea) see [S6 – Building and flashing MicroPython](S6-micropython.md).

---

*Continue with [S6 – Building and flashing MicroPython](S6-micropython.md).*
