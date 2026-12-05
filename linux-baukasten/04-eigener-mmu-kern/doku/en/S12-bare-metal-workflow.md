# S12 – Writing, Building and Testing Your Own Bare-Metal Firmware

In [Chapter 15](15-bare-metal.md) we explained *what* bare metal means.
Now we do it ourselves: you write your own small C program that runs without an
operating system directly on the home-built RISC-V, build a loadable `firmware.hex`
from it, and check it in simulation. All commands and addresses
in this chapter are **real** – they come from the project files (`periph_demo.c`,
`sd_demo.c`, `start_main.S`, `link_mmu.ld`, `sim_sd.sh`, `sim_periph.sh`), not from
theory. A single piece is made up, and that is
clearly marked as a **teaching example**.

After this chapter you can transfer the project pattern to your own firmware: you
know which three files work together, which command to build with, and how the
testbench checks your output.

## S12.1 The three files that always work together

Every firmware in the project consists of exactly three building blocks – look at the real
examples and you will find this pattern everywhere:

| Building block  | Real file              | Task                                      |
|-----------------|------------------------|-------------------------------------------|
| Startup code    | `start_main.S`         | set stack, zero `.bss`, call `main`       |
| Your C program  | e.g. `periph_demo.c`   | `main()` + I/O via MMIO registers         |
| Linker script   | `link_mmu.ld`          | defines *where* in memory everything goes |

The startup code and the linker script are **reusable** – you don't write them
anew each time, but take `start_main.S` and `link_mmu.ld` unchanged and
write only your own `.c` file. That is exactly how `sd_demo.c` and
`periph_demo.c` do it: both use the same startup code and the same linker script.

```mermaid
graph TD
  S["start_main.S<br/>(startup code, written once)"] --> L["Linker"]
  C["your_firmware.c<br/>(main + I/O)"] --> L
  LD["link_mmu.ld<br/>(memory layout)"] --> L
  L --> E["firmware.elf"]
  E -->|objcopy| B["firmware.bin"]
  B -->|bin2hex.py| H["firmware.hex"]
  H -->|readmemh| SIM["Simulation / BRAM"]
```

## S12.2 The startup code: `start_main.S`

After reset the CPU starts at address 0. The very first code must be there –
and that is deliberately tiny assembly, not C, because C needs a working
stack, which does not yet exist at this point. The real startup code in the project
is exactly 16 lines long:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top    # 1. Stackpointer setzen
    la   t0, _sbss         # 2. den BSS-Bereich (uninit. Globals) nullen
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main              # 3. nach main() springen
3:  j    3b                # main kehrt nie zurück
```

Three tasks, nothing more: **set the stack**, **zero BSS**, **call `main`**.
This is exactly the minimal structure from [Fundamentals G8](G8-startcode.md). The names
`_stack_top`, `_sbss`, `_ebss` are not magic – they come from the linker script
(next section), which defines precisely these symbols.

💡 **Why zero `.bss`?** The comment in the real `start_main.S` says it itself:
the `firmware.hex` contains only the loaded sections; uninitialized C globals
(`static int pass=0;` doesn't count here, but `static int x;` does) would be random values without
zeroing. The operating system would otherwise do that – on bare metal you must do it
yourself. If you forget it, you get a nasty, sporadic bug.

The loop from `_sbss` to `_ebss` writes `zero` word by word into every memory location.
`bgeu t0, t1, 2f` jumps out as soon as the pointer has reached the end.

## S12.3 The linker script: `link_mmu.ld`

The compiler produces code (`.text`), constants (`.rodata`), initialized globals
(`.data`) and the BSS region – but *where* in memory does that go? The linker
script determines that. The real `link_mmu.ld` looks like this:

```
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

The most important points line by line:
- `*(.text.init)` comes **first** – that is the section from `start_main.S`, so that
  `_start` is guaranteed to land at address 0, where the CPU jumps after reset.
- `_sbss` and `_ebss` mark the start and end of the BSS region – exactly the symbols
  the startup code uses for zeroing.
- `_stack_top = ORIGIN(RAM) + LENGTH(RAM)` puts the stack pointer at the **top end**
  of the RAM; the stack grows downward from there.

⚠️ **Pitfall (real).** The `LENGTH` must match the **actual** memory size.
The MMU test needs 512 KiB (room for 4 KB-aligned page tables, see the
comment in the script) – hence `link_mmu.ld`. For a small BRAM board there is a
separate linker script with a smaller `LENGTH`. If you set `LENGTH` larger than the real
memory, `_stack_top` lands in nowhere and the firmware crashes on the first
function call.

## S12.4 I/O without an operating system: directly onto the registers

Without `printf` you write characters by writing directly into the UART transmit register.
The addresses are in the SoC's memory map and are the same in **every**
project firmware (`periph_demo.c`, `sd_demo.c`, `board_boot.c`, …):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
```

- **`UART_TX` (0x02000008)** – bytes written here go out onto the serial
  line.
- **`UART_STAT` (0x0200000C)** – bit 0 is the busy bit: 1 = transmitter still busy.

From these the project builds three small helper functions. This is the `pc()`/`ps()`
toolkit that you will find again in every demo (here verbatim from `periph_demo.c`):

```c
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }
```

- **`pc` (put char)** – waits until the transmitter is free (`while(UART_STAT&1u){}`),
  then writes a byte. The busy-waiting is the reason why `UART_STAT`
  **must** be `volatile` (more on that shortly).
- **`ps` (put string)** – outputs a null-terminated string character by character.
- **`ph` (put hex)** – outputs a 32-bit value as a `0x` hex number (from top to
  bottom in 4-bit nibbles).

For decimal output there is the variant `pd()` from `web_demo.c`:

```c
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
```

It collects the digits backwards (remainder `% 10`), then divides by 10 and outputs them
forwards again. `%` and `/` use the core's **M extension** – more on that in
the pitfall list.

💡 **Why `volatile`?** It tells the compiler: "This memory location can change
outside your code – don't optimize accesses to it away." Without
`volatile`, the compiler sees in `while(UART_STAT&1u){}` a loop whose
condition apparently never changes, and may "optimize" it into an endless loop
or remove the test entirely. For hardware registers `volatile` is
mandatory – that is the key message of [Fundamentals G10](G10-mmio-volatile.md).

## S12.5 The end: sentinel and endless loop

`main()` must never return – after `main`, the startup code has only `3: j 3b`, an
endless loop. Your own `main` therefore ends with `for(;;){}` itself. Before that,
the project programs emit a **sentinel character** by which the testbench recognizes:
"done". In `periph_demo.c` it is:

```c
    ps("$");   /* Sentinel */
    for(;;){}
```

The `$` (ASCII 0x24) is the agreed stop character. The testbench ends the
simulation as soon as it sees it on the UART (see S12.7). Without a sentinel the
simulation runs until the timeout.

## S12.6 The build: from C to `firmware.hex`

Your three files become a loadable firmware in three steps. The commands
are taken **verbatim** from `sim_sd.sh` / `sim_periph.sh` (only the file name of the
`.c` file is swapped):

```bash
# Toolchain-Pfad wie in den Skripten
TC="$HOME/oss-cad-suite/bin"; MK="../01-minikernel"

# 1. kompilieren + linken (bare-metal)
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S deine_firmware.c -o fw.elf

# 2. in rohes Binärformat
"$TC/riscv-none-elf-objcopy" -O binary fw.elf fw.bin

# 3. in Hex-Worte für $readmemh
python3 -I "$MK/bin2hex.py" fw.bin firmware.hex
```

The compiler flags, piece by piece – each has its reason:

| Flag                       | Meaning                                                        |
|----------------------------|---------------------------------------------------------------|
| `-march=rv32ima_zicsr`     | instruction set: RV32I + **M** (mul/div) + **A** (atomics) + CSRs |
| `-mabi=ilp32`              | 32-bit ABI without hardware floats                            |
| `-O1`                      | light optimization (as chosen in the project)                 |
| `-ffreestanding`           | no assumptions about a standard environment                   |
| `-nostdlib`                | do not link the standard library                              |
| `-nostartfiles`            | no foreign startup code – we bring `start_main.S` ourselves   |
| `-Wl,-T,link_mmu.ld`       | pass our linker script through to the linker                  |

`-nostdlib` and `-nostartfiles` together mean: **you** are responsible for everything
that libc and the runtime environment would otherwise supply – which is exactly why
you need `start_main.S`. `objcopy -O binary` throws away the ELF metadata and leaves
only the raw bytes. `bin2hex.py` (located in the minikernel directory
`../01-minikernel/`) turns them into the hex words that `$readmemh` can read.

💡 **`python3 -I`** – the `-I` (isolated) starts Python without the current
directory in the search path and without the user environment. This guarantees that the real
`bin2hex.py` is used and not a coincidentally same-named script next to it.

## S12.7 Testing in simulation

Now we check the firmware on the simulated core – entirely in the spirit of
[S9](S9-eigene-firmware-testen.md): don't flash onto the board, but first gain certainty in
simulation. The testbench loads your `firmware.hex` into the simulated
RAM and makes the UART visible. This is how it really looks in `tb_sd.v`:

```verilog
reg [31:0] ram[0:131071]; initial $readmemh("firmware.hex", ram);
...
if (mem_wdata[7:0]==8'h24) done=1; else $write("%c", mem_wdata[7:0]);
...
if (done) $finish;
initial begin #50000000; $display("TIMEOUT"); $finish; end
```

That is the whole mechanism:
1. `$readmemh("firmware.hex", ram)` loads your firmware into the memory model.
2. Every byte the firmware writes to `UART_TX` is printed by the testbench with
   `$write("%c", ...)` onto the console – this is how you see your `ps()` outputs.
3. When the byte `0x24` (the `$` sentinel) arrives, it sets `done=1` and `$finish` ends
   the simulation cleanly.
4. A timeout after `#50000000` catches the case that the firmware hangs and never
   sends the sentinel.

The whole thing is started with a small script like `sim_periph.sh`, which combines building and
simulating (abridged here):

```bash
"$TC/iverilog" -g2012 -o tb.vvp tb_periph.v rv32ima_mmu_core.v ...
"$TC/vvp" tb.vvp
```

Programs that check themselves (like `periph_demo.c`) compare each result
internally and output `PASS n/n` at the end – the same logic as in [S3](S3-kern-simulieren.md).
The helper function for this is the same everywhere:

```c
static int pass=0,total=0;
static void chk(const char*n,int ok){ total++; if(ok){pass++; ps("  [ok] ");} else ps("  [FAIL] "); ps(n); pc('\n'); }
```

```mermaid
graph LR
  C["your_firmware.c<br/>edit"] -->|gcc + objcopy + bin2hex| H["firmware.hex"]
  H -->|iverilog + vvp<br/>$readmemh| SIM["Simulation"]
  SIM --> O{"UART output<br/>PASS n/n?"}
  O -->|FAIL / TIMEOUT| C
  O -->|PASS + sentinel $| OK["done → S9 / onto the board"]
```

## S12.8 ⚠️ Real pitfalls

These stumbling blocks cost beginners the most time – they are all real and
refer to the matching fundamentals chapters:

- **No `printf`, no `malloc`.** With `-nostdlib` there is no libc. If you call
  `printf`, linking already fails (undefined reference). There are only your
  own `pc`/`ps`/`ph`/`pd`. No `malloc` means: fixed buffers, no dynamic
  memory management.
- **Division/modulo need the M extension.** `pd()` uses `v % 10u` and `v /= 10u`.
  That works because the core is built with `_m` (ima). On a **pure RV32I**
  (without M) there is no hardware division – the compiler would expect helper routines
  (`__divsi3`, `__udivsi3`), which are missing with `-nostdlib` → undefined
  reference. See [G2](G2-befehlssatz.md) and the division discussion in
  [K12](K12-...md). Either the M extension (as here with `rv32ima`) or
  multiply out powers of ten by hand.
- **`.bss` not zeroed.** If you forget `start_main.S` (or bend `_sbss`/`_ebss`
  in the linker script), uninitialized globals contain garbage. Bugs that occur only
  "sometimes" often have their cause here.
- **Forgetting `volatile`.** If you write `#define UART_STAT (*(unsigned*)0x0200000C)`
  without `volatile`, the compiler may optimize away the busy-waiting. The firmware
  may "work" with `-O0` and hang with `-O1` – a classic, hard-to-find
  bug. [G10](G10-mmio-volatile.md).
- **Wrong `LENGTH` in the linker script.** See S12.3 – must match the real memory size,
  otherwise `_stack_top` points into the void.
- **Forgetting the sentinel.** Without the `$` at the end, the simulation runs until the timeout
  and reports `TIMEOUT` instead of your output.

## S12.9 Teaching example: "Blink LED + counter over UART"

> **📝 Teaching example (made up, not part of the project code).**
> The following program is written **for learning only** and does not exist as a file
> in the repo. It combines only real building blocks, though: the GPIO register `0x02000000`
> (6 LEDs, mask `0x3F`) comes from `board_boot.c`, the UART helpers from the demos. This is what
> your own first firmware would look like if you follow the project style.

Goal: a running light on the 6 LEDs and, at each step, a counter output over the
UART.

```c
/* blink_demo.c – LEHRBEISPIEL: Lauflicht auf 6 LEDs + Zähler über UART.
   Baut nur auf realen Projekt-Bausteinen auf (GPIO aus board_boot.c,
   UART-Helfer aus periph_demo.c). Einstieg main(). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define GPIO_OUT  (*(volatile unsigned*)0x02000000u)   /* 6 LEDs, Maske 0x3F */

static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;}
                            while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

void main(void){
    ps("\n== Lauflicht-Lehrbeispiel ==\n");
    unsigned i = 0;
    for (;;){
        GPIO_OUT = i & 0x3Fu;            /* nur 6 LEDs -> Maske 0x3F */
        ps("Schritt "); pd(i); pc('\n'); /* Zaehler ueber UART */
        i++;
        if (i == 10u){                   /* nach 10 Schritten: Sentinel + Stop */
            ps("$");                     /* Testbench-Sentinel (0x24) */
            for(;;){}
        }
        for (volatile unsigned d=0; d<200000u; d++){}  /* grobe Verzoegerung */
    }
}
```

What happens here, building block by building block:
- **`GPIO_OUT = i & 0x3Fu;`** – writes the lower 6 bits of the counter to the LEDs.
  The mask `0x3F` is the same as in `board_boot.c` (`GPIO_OUT = ticks & 0x3Fu;`).
- **`ps("Schritt "); pd(i); pc('\n');`** – outputs the counter value over the UART;
  in simulation it appears on the console, on the board in the serial terminal.
- **`for (volatile unsigned d=0; ...)`** – a crude wait loop so that the
  running light runs visibly slowly on the real board. `volatile` is important here,
  otherwise the compiler optimizes the empty loop away completely.
- **The abort at `i == 10`** with sentinel `$` is the trick that lets this
  teaching example end cleanly with `$finish` in the testbench instead of running until the timeout.
  On the real board you would leave out this abort and let the running light
  run endlessly.

You would build it exactly as in S12.6, only with `blink_demo.c` instead of `deine_firmware.c`:

```bash
"$TC/riscv-none-elf-gcc" -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    -nostartfiles -Wl,-T,link_mmu.ld start_main.S blink_demo.c -o blink.elf
"$TC/riscv-none-elf-objcopy" -O binary blink.elf blink.bin
python3 -I "$MK/bin2hex.py" blink.bin firmware.hex
```

In simulation you then see "Schritt 0", "Schritt 1", … up to "Schritt 9" and the
final `$`. Only when that is right is the path onto the board worthwhile.

## S12.10 Summary

- A firmware = **three files**: startup code (`start_main.S`), your C program, the
  linker script (`link_mmu.ld`). You take the startup code and linker script
  unchanged from the project and rewrite only your `.c` file.
- The **startup code** sets the stack (`_stack_top`), zeroes `.bss` (`_sbss`…`_ebss`) and
  calls `main` – exactly the minimal structure from [G8](G8-startcode.md).
- **I/O** goes through direct, `volatile` accesses to MMIO registers: `UART_TX`
  (0x02000008), `UART_STAT` (0x0200000C). The helpers are called `pc`, `ps`,
  `ph`, `pd` in the project.
- **Building** in three steps: `riscv-none-elf-gcc … -nostdlib -nostartfiles
  -Wl,-T,link_mmu.ld`, then `objcopy -O binary`, then `bin2hex.py → firmware.hex`.
- **Testing** in simulation: the testbench loads `firmware.hex` via `$readmemh`,
  prints the UART bytes and ends at the sentinel `$` (0x24) – in the spirit of
  [S9](S9-eigene-firmware-testen.md).
- **Pitfalls:** no `printf`/`malloc`, no division without the M extension, zero `.bss`,
  don't forget `volatile`, choose the linker `LENGTH` correctly, set the sentinel.

With that you have the complete path from the empty editor to tested firmware –
and can transfer the pattern of the project demos to your own programs.

---

*See also: [Chapter 15 – Bare-Metal Programming of the Core](15-bare-metal.md),
[G8 – The Startup Code](G8-startcode.md), [G10 – MMIO and `volatile`](G10-mmio-volatile.md),
[S9 – Testing Your Own Firmware](S9-eigene-firmware-testen.md).*
