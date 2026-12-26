# S13 – Using MicroPython: REPL, Your Own Scripts, Limits

In [S6](S6-micropython.md) you built MicroPython and got it onto the board, in
[K10](K10-code-micropython.md) you went through the whole port line by line. Now it
is about **using** it: you sit in front of the `>>>` prompt of your self-built
RISC-V and type Python. This chapter shows the real flow – flash, load, open a
terminal, get going – which inputs run through cleanly according to the project, how
you insert your own small scripts, and – honestly – where today's limit lies.

⚠️ **The honest framing up front.** The REPL runs on the board: the banner comes, the
prompt comes, simple expressions compute correctly. But **many evaluations still fail**
– this is an open debug point (K10.10, [C2](C2-fehlerkatalog-erweitert.md)). This
chapter therefore promises you no polished Python machine, but shows you exactly what
you can really do today and where it stops.

## S13.1 What Is a REPL?

**REPL** stands for **R**ead–**E**val–**P**rint–**L**oop: the interpreter *reads* a
line you type, *evaluates* it, *prints* the result, and then waits for the next one –
endlessly. This is the interactive Python prompt that you may know from the PC
(`python3` without a file name). Exactly this now runs on your own processor, only
that the "console" is not a terminal window of the operating system, but our **serial
interface (UART)** at 115200 baud.

Technically this is the endless loop from `main.c` (K10.7):

```c
for (;;) {
    pyexec_friendly_repl();   // liest Zeile, kompiliert, führt aus, gibt aus
}
```

Every character you type goes over the UART to the board and lands via
`mp_hal_stdin_rx_chr()` in the interpreter; every output – the prompt `>>>`, the echo
of your input, the result – comes back over `mp_hal_stdout_tx_strn()` to your screen
(the two functions from [K10.3](K10-code-micropython.md)). There is no operating system
in between: MicroPython addresses the three UART registers `0x02000008/0C/14` directly
by polling.

```mermaid
graph LR
    KBD[Deine Tastatur] -->|UART 115200| RX[mp_hal_stdin_rx_chr]
    RX --> REPL[pyexec_friendly_repl]
    REPL --> LEX[Lexer -> Compiler -> Bytecode]
    LEX --> VM[VM führt aus]
    VM --> TX[mp_hal_stdout_tx_strn]
    TX -->|UART 115200| SCR[Dein Bildschirm]
    REPL -.->|wartet auf nächste Zeile| RX
```

The loop is the core: read, evaluate, print, from the start. That is why you can see
intermediate results directly and try things out step by step – exactly this makes a
REPL the best tool for learning and experimenting.

## S13.2 The Practical Flow – From a Cold Board to the Prompt

Four steps bring you to the `>>>` prompt. You have already seen all four as building
blocks; here the sequence in one piece.

### Step 1 – MicroPython Bitstream onto the FPGA

You need the **loader bitstream** `mp_board.fs` on the FPGA. It contains our SoC
(RISC-V core, UART, SDRAM controller) plus the small M-mode loader `boot_mp.c` as BRAM
firmware. It is built with:

```bash
cd 04-eigener-mmu-kern/
./build_mp_board.sh                       # erzeugt mp_board.fs
openFPGALoader -b tangnano20k mp_board.fs
```

`openFPGALoader` without a further option loads **volatilely** into the FPGA (gone
after the next power loss) – exactly right for trying things out. If you want to
**burn the bitstream permanently into flash** so that the board loads it by itself at
power-on, that is the path from [S11](S11-flash-brennen.md) (there `-f` or the flash
mode). For MicroPython the volatile path is usually enough – you reload the firmware
fresh every time anyway.

### Step 2 – Load `firmware.bin` via SENDPY

After flashing, the loader reports in over the UART:

```
NanoSipeed MicroPython-Loader bereit.
SENDPY
```

The word **`SENDPY`** is the agreed signal: *the loader is ready, send the firmware
now.* The host script takes care of this – it waits for `SENDPY`, then sends
`firmware.bin` and afterwards switches to the interactive REPL:

```bash
python3 python/upload_mp.py               # Port/Datei-Vorgaben siehe unten
```

Without arguments `upload_mp.py` takes the port `/dev/ttyUSB1` and the file
`micropython/ports/nanosipeed/build/firmware.bin` (both overridable:
`./upload_mp.py /dev/ttyUSB0 pfad/zu/firmware.bin`). The protocol is deliberately
primitive (K10.8): first **4 bytes of length** little-endian
(`struct.pack("<I", len(app))`), then the raw firmware bytes in 4 KB blocks. The
transfer of the ~470 KB takes about **40 seconds** at 115200 baud; you see a running
counter:

```
[host] firmware.bin = 480312 B  Port=/dev/ttyUSB1
[host] lausche kurz, sende dann firmware.bin ...
...SENDPY
[host] 480312/480312 B
[host] gesendet. REPL (Strg-C zum Beenden):
```

⚠️ During the transfer the loader **deliberately sends nothing back** – no echo, no
acknowledgment. Reason: our UART has **no FIFO**; a byte sent at the same time would
disturb the reception of an incoming byte (K10.8). So: receive silently, then jump.

### Step 3 – the Jump and the Banner

Once the loader has all the bytes, it reports `Geladen. Starte MicroPython...` and
jumps to `0x80000000`. There `_start` runs (K10.4): set stack, zero `.bss`, `main()`.
MicroPython initializes heap and VM and prints its banner:

```
MicroPython auf dem EIGENEN RISC-V (RV32IMA)
Board: NanoSipeed RV32IMA with eigener-riscv
Type "help()" for more information.
>>>
```

Once the `>>>` prompt stands, Python has control. The names in the banner
(`NanoSipeed RV32IMA`, `eigener-riscv`) come from `mpconfigport.h`
(`MICROPY_HW_BOARD_NAME` / `MICROPY_HW_MCU_NAME`, K10.6) and also reappear in
`sys.implementation`.

### Step 4 – Terminal and Typing

`upload_mp.py` switches itself into a mini terminal mode after sending (keyboard →
board, board → screen), so you do not need a second program. If you do use your own
terminal (e.g. `picocom`, `screen`, `minicom`), then **always with 115200 baud, 8N1,
without hardware handshake**:

```bash
picocom -b 115200 /dev/ttyUSB1
# oder:  screen /dev/ttyUSB1 115200
```

Important: do not connect two programs to the same `/dev/ttyUSB*` at the same time –
only one may have the port open.

```mermaid
sequenceDiagram
    participant PC as PC (upload_mp.py)
    participant Boot as boot_mp.c (Loader)
    participant MP as MicroPython (SDRAM)
    Note over PC,Boot: Schritt 1: mp_board.fs ist geflasht
    Boot->>PC: "SENDPY"
    PC->>Boot: 4 Bytes Länge (LE)
    PC->>Boot: firmware.bin (~470 KB, 4-KB-Blöcke)
    Boot->>MP: Bytes nach 0x80000000, dann Sprung
    MP->>PC: Banner + ">>>"
    PC->>MP: du tippst Python (Zeichen für Zeichen)
    MP->>PC: Echo + Ergebnis
```

## S13.3 First Inputs – What Runs Through Cleanly According to the Project

Now the nice part: Python on your processor. Start small. These inputs are **really
documented** – they come from `test_mp.py` and the project notes (S6/K10).

**Simple expressions.** The REPL prints the result of an expression by itself:

```python
>>> 6*7
42
>>> 2**32
4294967296
```

The second line is interesting: `2**32` is larger than a 32-bit number – and
MicroPython still computes it correctly, because it masters **bignums** (integers of
arbitrary size). On a 32-bit core without an FPU this is not a given; the interpreter
itself splits large numbers into several words. `2**100` works by the same principle.

**`print()` with several arguments** – exactly one of the test lines from `test_mp.py`:

```python
>>> print('HALLO vom eigenen RISC-V', 6*7)
HALLO vom eigenen RISC-V 42
```

**List comprehension** – the prime example from [S6.5](S6-micropython.md):

```python
>>> x = [i*i for i in range(6)]
>>> print(x)
[0, 1, 4, 9, 16, 25]
```

Here lexer, compiler, VM, and garbage collector work together: the expression becomes
bytecode, the loop runs, objects (the list, the numbers) land in the 2 MB heap. That
this example runs through cleanly is the proof that the port works at its core.

**The implementation module** – the third test line:

```python
>>> import sys
>>> print(sys.implementation.name)
micropython
```

💡 **Reading.** These examples are deliberately the *small* ones. They show that read,
eval, print, and loop basically take hold. Exactly at the threshold to *larger*
computations the open point begins (S13.6) – that is why, for experimenting, you are
best off sticking to this order of magnitude at first.

## S13.4 Typing In and Inserting Your Own Short Scripts

A REPL is more than a calculator – you can enter multi-line constructs. MicroPython's
"friendly REPL" (`pyexec_friendly_repl`) recognizes when a line ends with `:` and
offers you a **continuation line** with `...`:

```python
>>> def quadrat(n):
...     return n * n
...
>>> quadrat(9)
81
```

After the function header you type the indented body, then an **empty line** – that
closes the block, and Python executes the definition. Afterwards `quadrat` stands ready
as a name. Loops work just the same:

```python
>>> for i in range(3):
...     print('Zeile', i)
...
Zeile 0
Zeile 1
Zeile 2
```

**"Insert" a script instead of typing it.** Because the REPL simply reads characters
over the UART, you can also **paste** text into your terminal program – the board sees
no difference from typing. Two catches here:

1. ⚠️ **Pace.** Our UART has **no RX FIFO** (S6.6, K10.3). The REPL *echoes* every
   character back (TX takes ~87 µs), and during this echo an incoming character can be
   lost. When pasting whole blocks "all at once", characters are therefore easily lost
   and the indentation falls apart. **Paste slowly / line by line** or type.
2. **Indentation.** Python is indentation-sensitive; a swallowed space breaks the block.
   For multi-line blocks the **paste mode** of many MicroPython REPLs helps: `Ctrl-E`
   switches it on (prompt becomes `===`), then you paste the whole block and end with
   `Ctrl-D`. The interpreter then executes it as a unit, without the line-by-line logic.

💡 For the moment "short and slow" is the best strategy: small functions, small loops,
line by line. A file system from which you could load a `.py` via `import` is
deliberately not part of this minimal port (S13.5) – all scripts come in over the UART.

## S13.5 Limits of the Minimal Port

Our port is deliberately **kept small** (K10.6). That means: much of "big" Python is
missing. This is not a flaw but design – but you have to know it, otherwise you wonder
about error messages.

| Input | Result | Why |
|---------|----------|-------|
| `3.14`, `1/2` as float | error / not available | **No float** – core has no FPU (`MICROPY_PY_BUILTINS_FLOAT = 0`) |
| `import math`, `import os` | `ImportError` | **No standard libraries** built in |
| `import meins` (own file) | fails | **No file system / no external import** (`EXTERNAL_IMPORT = 0`) |
| very large amounts of data | `MemoryError` possible | **Heap limited to 2 MB** |

In detail:

- ⚠️ **No floating point.** `MICROPY_PY_BUILTINS_FLOAT` is `0`, because our RV32IMA has
  no FPU (K10.6). Integers – even huge bignums like `2**100` – yes; `3.14` or the result
  of `1/2` no. For integer division you use `//` (`7 // 2` → `3`), which stays in the
  integer range.
- **No full standard libraries.** `math`, `os`, `random`, `json` & co. are not built in.
  `import sys` works (it is part of the core and provides, e.g., `sys.implementation`),
  but the large modules are missing. The reason: we start from `ROM_LEVEL_MINIMUM` and
  only add the compiler, GC, and REPL.
- **No external import.** `MICROPY_ENABLE_EXTERNAL_IMPORT` is `0`, there is no file
  system. `import meinmodul` finds nothing – the stub `mp_import_stat()` always reports
  "does not exist" (K10.7). So you type/paste your scripts into the REPL, you do not load
  them from files.
- **Limited heap (2 MB).** The Python heap is a static 2 MB array in SDRAM
  (`MICROPY_HEAP_SIZE`, K10.6/K10.7). That is a lot for a microcontroller, but not
  unlimited: if you build huge lists or strings, `MemoryError` comes eventually. For
  experiments at textbook size it is amply sufficient.

💡 **That is enough for a real Python calculator.** Variables, lists, dicts, `def`,
`for`/`while`, `if`, bignums, `print()`, `range()`, comprehensions – the whole core of
the language is there. What is missing is the "batteries included" library and floating
point. For "Python *runs* on my own chip" that is exactly the right thing.

## S13.6 ⚠️ The Honest Limit: the REPL Runs – Not Yet Reliably

Now the point that no textbook may conceal. On the **real board** the status (K10.10,
[C2](C2-fehlerkatalog-erweitert.md)) is this:

- **What works:** flashing, `SENDPY`, transfer of the ~470 KB in ~40 s, the jump into
  SDRAM, the **banner appears cleanly**, the `>>>` prompt comes – and **simple
  expressions, such as list literals, are evaluated correctly**. The port is therefore
  basically functional: compiler, VM, and UART I/O work together.
- **What still fails:** **Many evaluations break off.** After the first, simple inputs,
  more complex expressions deliver no or wrong results, or the REPL hangs.

The cause is **not yet conclusively clarified.** Two plausible, both open directions
(both from K10.10, reproduced here deliberately unchanged – not "already solved"):

1. **SDRAM reliability under load.** Interpreter *and* 2 MB heap lie in SDRAM. As soon as
   VM and GC work a lot over the bus (timing-critical refresh/burst accesses), a single
   corrupted word could suffice to damage bytecode or a heap pointer. That the banner
   (little SDRAM load) comes cleanly and only the computing load brings the problem fits
   with this.
2. **A core edge case.** A rarely hit path in the RV32IMA core (a particular `A` atomic,
   a shift/multiply corner case, a CSR access) that the VM uses more intensively than our
   tests so far.

```mermaid
graph TD
    START[Eingabe am Prompt] --> SIMPLE{einfacher Ausdruck?}
    SIMPLE -->|ja: Banner, Listen-Literal| OK[läuft korrekt ✓]
    SIMPLE -->|nein: Rechenlast, GC aktiv| RISK[offener Punkt]
    RISK --> R1[Verdacht 1: SDRAM unter Last]
    RISK --> R2[Verdacht 2: RV32IMA Edge-Case]
    R1 -.->|Debug| T1[SDRAM-Stresstest in M-Mode]
    R2 -.->|Debug| T2[Bytecode in Simulation gegen Board]
```

💡 **What this means for you.** Do not expect a fully stable Python calculator today.
You can see the banner, reach the prompt, and run the small examples from S13.3 – that
is real and already impressive (Python on *your* silicon). Beyond that you are in debug
territory. The **next steps** stand as a roadmap in K10.10: SDRAM stress test in M mode
(direction 1), run the same bytecode in the simulation against the board (direction 2).
Only when a lead is substantiated is the fix worthwhile.

⚠️ **Separate from this** remains the **missing UART buffering** (S6.6, K10.3): without
an RX FIFO, characters are lost on fast input. This is a second, separate topic (a small
16-byte RX FIFO in the SoC) – it concerns the *typing/pasting*, not the *evaluation*.
When judging whether an expression "fails", always check first: did the input even arrive
completely? Typing slowly rules out this source of error.

## S13.7 Outlook: GPIO and Peripherals from Python

It would be appealing to address **hardware** directly from Python – switch an LED, read
a pin, drive PWM/SPI/I2C. This is possible with MicroPython, but it is **not yet built**
– here as a *concept*, not as a finished feature.

The path leads over a **custom C module in the port**. MicroPython allows you to write
your own built-in modules in C, which you then import from Python. Such a module – let us
call it `machine` – would internally do exactly what `uart_core.c` does today for the
console: read/write memory-mapped registers of our SoC, only the GPIO/PWM/SPI registers
instead of the UART registers. In Python it would then look roughly like this (wishful
picture, not real):

```python
# KONZEPT – so könnte es einmal aussehen, noch nicht implementiert:
import machine
led = machine.Pin(5, machine.Pin.OUT)
led.value(1)        # LED an
```

For this, the following would be needed: the peripheral cores in the SoC (partly
present, cf. the graphics/SD/peripheral chapters), a C module in the port
(`modmachine.c` or similar), its registration in `mpconfigport.h`, and – sensibly – first
the stable REPL from S13.6, so that one can test the new feature reliably at all. The
idea is sketched in [K10](K10-code-micropython.md) (or S6.7) as an expansion path:
connect peripherals like PWM/SPI/I2C as `machine` modules, and – via the SD core – a FAT
file system for `import` and `open()`/`write()`.

💡 **Order.** First reliability (S13.6), then convenience (RX FIFO for typing), then new
capabilities (GPIO module, file system). Debugging a peripheral module on a still shaky
REPL would mix two open construction sites.

## S13.8 Summary

- A **REPL** is the interactive read-evaluate-print-loop prompt; with us it runs over the
  **UART @115200** directly on the own RISC-V (no OS).
- **Flow:** flash `mp_board.fs` (`build_mp_board.sh` / `openFPGALoader`, permanently via
  [S11](S11-flash-brennen.md)) → wait for `SENDPY` → `upload_mp.py` sends `firmware.bin`
  (~470 KB, ~40 s) → banner and `>>>`.
- **Documented examples:** `6*7`, `2**32`, `print('HALLO vom eigenen RISC-V', 6*7)`,
  `[i*i for i in range(6)]` → `[0, 1, 4, 9, 16, 25]`, `sys.implementation.name`.
- **Own scripts:** multi-line with `...` continuation, an empty line closes the block;
  pasting works, but **slowly** (no RX FIFO) or in paste mode.
- **Limits:** no float (no FPU), no full standard libraries, no external import / no file
  system, heap limited to **2 MB**.
- ⚠️ **Honest status:** banner and simple expressions run on the board, **many
  evaluations still fail** – open debug point between SDRAM reliability under load and a
  core edge case (K10.10, [C2](C2-fehlerkatalog-erweitert.md)).
- **Outlook:** GPIO/peripherals from Python over a custom C module (`machine`) in the port
  – sketched as a concept, not yet built.

---

*See also [S6 – Building and installing MicroPython](S6-micropython.md) (build, install,
RX FIFO, SD card idea) and [K10 – MicroPython on the own RISC-V (code walkthrough)](K10-code-micropython.md)
(the whole port line by line, the loader, the build, the honest debug point).*
