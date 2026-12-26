# CP1 — Hardware-near C: data types, pointers, bits and registers

This is the first of four parts of a continuous guide to **hardware-near C
programming** for the self-built RISC-V. The four parts form a chain:

1. **CP1 (this part)** — the language itself: data types, `volatile`, pointers,
   bits, registers, memory layout, inline assembly.
2. **[CP2](CP2-c-compilieren-toolchain.md)** — compiling: the four gcc phases,
   flags, startup code, linker script, ELF→binary.
3. **[CP3](CP3-c-debuggen.md)** — debugging: simulation, UART output,
   disassembly, trap diagnosis, PC sampler.
4. **[CP4](CP4-c-uebertragung-zielsystem.md)** — getting it onto the target
   system: bitstream, flashing, UART, SD.

CP1 picks up where the fundamentals [G8](G8-compiler-linker.md)
(compiler/linker) and the workflow [S12](S12-bare-metal-workflow.md)
(three-files pattern) leave off: it is not about the fact *that* you build a
firmware, but **how to write C so that it accesses registers and memory
directly** — without an operating system, without libc, without a network and a
safety net. All register addresses come from the real firmware (`board_boot.c`,
`periph_demo.c`, `fat32_demo.c`); the memory map is given in full in
[B – memory map](B-speicherkarte.md).

## CP1.1 Why hardware-near C is different

On the PC, C is a comfortable language: `printf` writes somewhere, `malloc`
fetches memory out of nowhere, `int` is "big enough." Bare-metal, all of that
falls away. Here the following applies:

- **Every address is real.** If you write to `0x02000008`, a byte physically goes
  onto the UART line. If you write to `0x00000000`, you overwrite your own startup
  code.
- **Every bit counts.** Registers are divided into fields; a wrongly set bit flips
  another channel.
- **Widths are not irrelevant.** A register is exactly 32 bit wide. An `int` *must*
  then be 32 bit, otherwise you read half off target.

That is why hardware-near C begins with the question: **How wide is my datum, and
where exactly does it lie?** This part clears that up.

## CP1.2 Data types with guaranteed width: `stdint`

The built-in C types (`int`, `long`, `short`) have no *guaranteed* width — the
standard only fixes minimum sizes. For register accesses that is deadly
dangerous: a 16-bit `int` would hit only half of a 32-bit register.

The solution is `<stdint.h>` — **types with fixed width**:

| Type       | Width  | Value range                  | typical use                       |
|------------|--------|------------------------------|-----------------------------------|
| `uint8_t`  | 8 bit  | 0 … 255                      | a single byte, UART character     |
| `int8_t`   | 8 bit  | −128 … 127                   | small signed byte                 |
| `uint16_t` | 16 bit | 0 … 65535                    | half-word, small counters         |
| `uint32_t` | 32 bit | 0 … 4 294 967 295            | **one register, one address**     |
| `int32_t`  | 32 bit | −2³¹ … 2³¹−1                 | signed 32-bit number              |
| `uint64_t` | 64 bit | 0 … 2⁶⁴−1                    | the 64-bit `mtime` counter (CLINT) |

```c
#include <stdint.h>

uint32_t reg_wert;      /* exakt 32 Bit – passt auf ein MMIO-Register */
uint8_t  byte;          /* exakt 8 Bit  – ein UART-Zeichen            */
uint64_t zeit;          /* exakt 64 Bit – der mtime-Zähler aus dem CLINT */
```

> **Note on project style.** The existing project firmware often uses the shorter
> `unsigned` instead of `uint32_t` (e.g. `#define UART_TX (*(volatile
> unsigned*)0x…)`). That is correct on *this* toolchain, **because here `unsigned`
> is guaranteed to be 32 bit wide** (ILP32 ABI, see
> [CP2](CP2-c-compilieren-toolchain.md)). `uint32_t` only states the intent more
> clearly. If you rely on `unsigned == 32 bit`, you are tied to exactly this ABI;
> `uint32_t` is more portable. Both spellings appear in this book and mean the
> same thing.

💡 **Why `u` at the end of a number?** `0x3Fu`, `6750000u`, `1u<<7` — the suffix
`u` makes the constant **unsigned**. For bit-shifting that is important:
`1u << 31` is defined, `1 << 31` (signed) is undefined behavior. The project
firmware sets the `u` consistently (`i & 0x3Fu`, `(1u<<3)`).

## CP1.3 `volatile` — the most important keyword hardware-near

`volatile` tells the compiler: **"This memory location can change outside your
code — really read and write it on every access, don't optimize anything away."**
For normal variables in RAM that is unnecessary; for hardware registers it is
**mandatory**.

The textbook example is busy-waiting on the UART. The status register `UART_STAT`
(address `0x0200000C`) has the send-busy flag in **bit 0**: 1 = sender still busy.
The send routine waits until it becomes 0:

```c
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
#define UART_TX   (*(volatile unsigned*)0x02000008u)

void putc(char c){
    while (UART_STAT & 1u) { }   /* warte, solange Bit 0 (tx_busy) gesetzt ist */
    UART_TX = (unsigned char)c;  /* dann Byte ins Senderegister                */
}
```

**Without `volatile`** the compiler sees in `while (UART_STAT & 1u){}` a condition
that — by its logic — never changes (it reads the register only once and sees no
write to it). It then "optimizes" to one of two catastrophes:

- It reads the register **once** before the loop and checks the same value forever
  → **endless loop**, if bit 0 happened to be 1.
- Or it throws the loop out entirely and sends too early → **lost characters**.

With `volatile` you force the compiler to re-read the register from the hardware
on *every* loop iteration. That is exactly why **every** `#define` of a project
register has a `volatile`:

```c
#define GPIO_OUT  (*(volatile unsigned*)0x02000000u)   /* 6 LEDs, Maske 0x3F  */
#define UART_DATA (*(volatile unsigned*)0x02000008u)   /* TX senden            */
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)   /* Bit0 tx_busy, Bit1 rx*/
#define UART_RX   (*(volatile unsigned*)0x02000014u)   /* RX empfangen         */
```

⚠️ **The nasty trap.** If you leave out `volatile`, *the firmware often works with
`-O0` and hangs with `-O1`*. The bug therefore appears only when you build
optimized — and is then hard to find. The rule is harsh: **Every MMIO access is
`volatile`.** (Deepened in [G10 – MMIO and buses](G10-mmio-busse.md).)

💡 **`volatile` for wait loops too.** An empty counting loop for a delay
(`for (volatile unsigned d=0; d<200000u; d++){}`) needs `volatile` on the counter,
otherwise the compiler strikes the whole (seemingly ineffective) loop. It is
written exactly so in the running-light example in
[S12.9](S12-bare-metal-workflow.md).

## CP1.4 Pointers and pointer arithmetic

A **pointer** is a variable that contains an address. Hardware-near it is the
central tool: a register *is* nothing other than "the memory at a fixed address,"
and you point to it with a pointer.

```c
uint32_t  wert = 0x1234;
uint32_t *p    = &wert;   /* p zeigt auf wert; &wert ist die Adresse von wert */
uint32_t  x    = *p;      /* *p  liest den Wert, auf den p zeigt   -> 0x1234  */
*p = 0xABCD;              /* *p  schreibt an die Adresse           -> wert=0xABCD */
```

**Pointer arithmetic** computes in units of the pointer *type*, not in bytes. This
is the most common stumbling block:

```c
uint32_t *p = (uint32_t*)0x80000000u;  /* zeigt in den SDRAM (siehe B-Speicherkarte) */
p + 1;   /* NICHT 0x80000001, sondern 0x80000004 – ein uint32_t ist 4 Bytes groß! */

uint8_t *b = (uint8_t*)0x80000000u;
b + 1;   /* hier wirklich 0x80000001 – ein uint8_t ist 1 Byte groß */
```

From this follows the basic pattern with which bare-metal code walks through a
memory region word by word — here an SDRAM self-test (write pattern, read back):

```c
#define SDRAM ((volatile uint32_t*)0x80000000u)   /* SDRAM-Basis, 8 MB         */

void sdram_test(void){
    for (uint32_t i = 0; i < 1024u; i++)
        SDRAM[i] = i * 0x01010101u;               /* Muster schreiben          */
    for (uint32_t i = 0; i < 1024u; i++)
        if (SDRAM[i] != i * 0x01010101u)
            ps("FEHLER\n");                        /* zurücklesen und prüfen    */
}
```

`SDRAM[i]` is exactly the same as `*(SDRAM + i)`: index `i` means "the `i`-th
32-bit word from the base," that is address `0x80000000 + 4*i`. The real SD/FAT
code in `fat32_demo.c` reads a 512-byte sector as an array with the same
technique.

🔧 **`uintptr_t` — addresses as a number.** If you want to *compute* with an
address (e.g. align it), you need an integer type that can hold any address:
`uintptr_t` from `<stdint.h>`. You convert back and forth with casts:

```c
uintptr_t a = (uintptr_t)p;    /* Zeiger -> Zahl */
a = (a + 4095u) & ~4095u;      /* auf die nächste 4-KB-Grenze aufrunden (Alignment) */
uint32_t *seite = (uint32_t*)a; /* Zahl -> Zeiger */
```

## CP1.5 Bit manipulation: masks, shifts, register fields

Registers are rarely a single number — usually they bundle many individual
**flags and fields** in their 32 bit. To set or read one specifically, you need
four operations. This is the craft of every driver line:

| Goal                         | Operator | Idiom                          |
|------------------------------|----------|--------------------------------|
| **Check a bit**              | `&`      | `if (REG & (1u<<n))`           |
| **Set a bit** (to 1)         | `\|=`    | `REG \|= (1u<<n);`             |
| **Clear a bit** (to 0)       | `&= ~`   | `REG &= ~(1u<<n);`             |
| **Toggle a bit**             | `^=`     | `REG ^= (1u<<n);`              |
| **Mask a field** (low)       | `&`      | `wert & 0x3Fu` (lower 6 bit)   |
| **Place a field at position**| `<<`     | `(x & 0xF) << 8` (bits 8..11)  |

Concretely from the real firmware:

```c
/* --- Bits PRÜFEN (lesen) --- */
if (UART_STAT & 1u) { /* tx_busy gesetzt? */ }
if (UART_STAT & 2u) { /* rx_has  gesetzt? Bit 1 = Byte empfangen */ }

/* --- Bits SETZEN --- */
/* mstatus-Bit 3 (MIE, globale Interrupts) und mie-Bit 7 (MTIE, Timer-IRQ) ein: */
CSRS(mstatus, (1u<<3));   /* 1u<<3 = 0x08  -> genau Bit 3           */
CSRS(mie,     (1u<<7));   /* 1u<<7 = 0x80  -> genau Bit 7           */

/* --- Feld MASKIEREN (nur die unteren 6 Bit auf die 6 LEDs) --- */
GPIO_OUT = ticks & 0x3Fu; /* 0x3F = 0b0011_1111 -> Bits 0..5       */

/* --- Bitfeld AUSLESEN: Nibble an Position i heraus --- */
unsigned d = (v >> i) & 0xFu;   /* 4 Bit ab Stelle i isolieren (aus ph())  */
```

Two basic rules that carry everything:

- **`1u << n`** produces a mask with *exactly one* bit set at position `n`. You
  combine several with `|`: `(1u<<3) | (1u<<7)` sets bit 3 **and** 7.
- **`~mask`** flips all bits — "set this bit" (`| mask`) becomes "clear this bit"
  (`&= ~mask`). The `~` is the pivot when clearing.

> **Read-modify-write.** `REG |= (1u<<n)` is in truth "read REG, set bit, write
> back" — three steps. With a `volatile` register the compiler does exactly that.
> Important: in doing so **all other bits are preserved**. `REG = (1u<<n)`, by
> contrast, would set all remaining bits to 0 — a common driver bug.

## CP1.6 Access to memory-mapped registers: the `#define` pattern

Now pointers, `volatile` and widths combine into the central idiom. A hardware
register lies at a **fixed address**; you access it by casting this address to a
`volatile` pointer and dereferencing it:

```c
#define UART_TX (*(volatile unsigned*)0x02000008u)
/*           │  │        │          │  └ die physische Adresse
 *           │  │        │          └ ... eines 32-Bit-Registers (unsigned = 32 Bit)
 *           │  │        └ ... das sich jederzeit ändern darf (volatile)
 *           │  └ dereferenziere diesen Zeiger -> jetzt ist es "das Register selbst"
 *           └ ab jetzt ist UART_TX wie eine ganz normale Variable benutzbar
 */
UART_TX = 'A';            /* schreibt 'A' ins Senderegister -> Byte geht raus */
unsigned s = UART_STAT;   /* liest das Statusregister                         */
```

Because the macro already contains the `*` (dereference), you use `UART_TX`
**like a variable** — without a further `*`. That is deliberate: the code reads
like normal C code, even though every access hits the hardware.

The complete register map of this SoC (all identical in **every** firmware):

| Register     | Address        | Width  | Meaning                                      |
|--------------|----------------|--------|----------------------------------------------|
| `GPIO_OUT`   | `0x02000000`   | 32 bit | 6 LEDs in bits 0..5 (mask `0x3F`)            |
| `UART_TX`    | `0x02000008`   | 32 bit | written byte goes onto the TX line           |
| `UART_STAT`  | `0x0200000C`   | 32 bit | **bit 0** tx_busy, **bit 1** rx_has          |
| `UART_RX`    | `0x02000014`   | 32 bit | received byte (lower 8 bit)                  |
| SDRAM base   | `0x80000000`   | —      | 8 MB working memory                          |
| CLINT base   | `0x02010000`   | —      | timer/software IRQ (`mtime`, `mtimecmp`)     |

(Complete and with clock details in [B – memory map](B-speicherkarte.md).)

## CP1.7 Endianness: in what order do the bytes lie?

A 32-bit word consists of four bytes. **Endianness** is the question of in what
order these four bytes lie in memory. Our RISC-V is **little-endian**: the *least
significant* byte lies at the *lowest* address.

The value `0x12345678` at address `0x80000000` therefore lies like this:

```text
Adresse:   80000000  80000001  80000002  80000003
Byte:         0x78      0x56      0x34      0x12
            (niedrig)                     (hoch)
```

You see this **directly** in the project tool `bin2hex.py`, which assembles raw
bytes into 32-bit words — it builds the word explicitly little-endian:

```python
w = data[i] | (data[i+1] << 8) | (data[i+2] << 16) | (data[i+3] << 24)
#   Byte 0 unten  Byte 1 ...                           Byte 3 ganz oben
```

**Why it concerns you:** whenever you look at the same memory once as bytes and
once as a word (e.g. a length field from a UART data stream, see the
`[ksize u32 LE]` protocol in [S11.7](S11-flash-brennen.md), or a FAT32 field in
`fat32_demo.c`). An example: assembling four bytes received over the UART into one
number — **you** determine the order and must choose it to match the sender:

```c
/* 4 Bytes little-endian zu einer u32 zusammenbauen (so erwartet es upload-linux.py) */
uint32_t le32(uint8_t b0, uint8_t b1, uint8_t b2, uint8_t b3){
    return (uint32_t)b0 | ((uint32_t)b1 << 8)
         | ((uint32_t)b2 << 16) | ((uint32_t)b3 << 24);
}
```

⚠️ **Trap.** If you cast a `uint8_t*` buffer directly to `uint32_t*` and read it,
you get the little-endian interpretation "for free" — but only if the byte order
of the source is also little-endian. Network protocols are often *big*-endian;
then you have to turn the bytes by hand.

## CP1.8 Alignment: accesses on appropriate boundaries

**Alignment** means: a 32-bit access should be on an address divisible by 4, a
16-bit access on one divisible by 2. The reason is the hardware: the memory bus
fetches 32-bit words at word boundaries; a "skewed" access across a word boundary
is either slow, is split into two accesses — or triggers a **fault** on this core.

```c
uint32_t *p = (uint32_t*)0x80000000u;  *p;  /* OK:  durch 4 teilbar          */
uint32_t *q = (uint32_t*)0x80000002u;  *q;  /* schief: NICHT durch 4 teilbar */
```

The linker script and the startup code take care of this themselves at the
important places. In the real `link_board.ld` there is `. = ALIGN(4)` at the
beginning and end of the BSS region:

```ld
.bss (NOLOAD) : {
    . = ALIGN(4); _sbss = .;     /* auf 4 ausrichten, damit die Wort-Null-Schleife passt */
    *(.bss*) *(.sbss*) *(COMMON)
    . = ALIGN(4); _ebss = .;
} > RAM
```

The startup code zeroes BSS **word by word** (`sw zero, 0(t0); addi t0,t0,4`) —
that presupposes that beginning and end are divisible by 4. That is exactly what
`ALIGN(4)` guarantees.

🔧 **Forcing alignment yourself.** For a 4 KB-aligned buffer (e.g. a page table for
the MMU, see [K4 – MMU code](K4-code-mmu.md)) you use the compiler attribute:

```c
uint32_t seitentabelle[1024] __attribute__((aligned(4096)));
```

## CP1.9 Structs, padding and packed structs

A `struct` groups several fields together. The compiler lays them out **one after
another in memory** — but often inserts **padding bytes** so that each field lies
properly aligned (CP1.8). That is handy with register blocks, dangerous with file
formats.

**Registers as a struct** — instead of many `#define`s you can describe a
contiguous register block as a `struct`:

```c
typedef struct {
    volatile uint32_t data;   /* +0x00 : TX/RX-Daten   */
    volatile uint32_t ctrl;   /* +0x04 : Steuerung      */
    volatile uint32_t stat;   /* +0x08 : Status          */
} uart_regs_t;

#define UART ((uart_regs_t*)0x02000000u)
UART->stat;    /* Zugriff auf das Statusregister bei Basis+0x08 */
```

Here the fields lie exactly at `+0`, `+4`, `+8` — no padding, because all
`uint32_t` are already 4-aligned.

**Padding becomes visible** as soon as fields of different widths are mixed:

```c
struct beispiel {
    uint8_t  a;    /* Offset 0                              */
    /* 3 Füllbytes, damit b auf Offset 4 (durch 4 teilbar) liegt */
    uint32_t b;    /* Offset 4                              */
    uint8_t  c;    /* Offset 8                              */
    /* 3 Füllbytes am Ende -> sizeof == 12, nicht 6!        */
};
```

`sizeof(struct beispiel)` is **12**, although the payload is only 6 bytes. On the
PC that does not matter; but if the `struct` is supposed to represent a **file
format** (FAT32 boot sector, network header), the padding shatters the layout —
the fields then sit at wrong offsets.

**Packed structs** switch off the padding. For that there is
`__attribute__((packed))`:

```c
struct __attribute__((packed)) fat_dir_entry {
    uint8_t  name[11];    /* Offset 0                        */
    uint8_t  attr;        /* Offset 11 – ohne packed käme hier Padding */
    uint8_t  reserved[20];
    uint16_t cluster_lo;  /* Offset 32                       */
    uint32_t size;        /* Offset 34 – schief! (siehe Falle) */
};   /* sizeof == genau 32+... Byte, 1:1 wie auf der SD-Karte */
```

⚠️ **Trap when packing.** `packed` enforces the exact layout — but as a result
fields can **no longer lie aligned** (`size` above at offset 34, not divisible by
4). A direct access `entry->size` is then an unaligned access (CP1.8) and can
fault on this core. Safer: read the bytes individually and assemble them with
`le32()` (CP1.7). That is exactly what the real FAT code does, instead of blindly
reaching for packed fields.

## CP1.10 The memory layout: text, data, bss, stack, heap

A running bare-metal program divides memory into fixed regions. Where they come
from and who fills them is decisive — and is determined by the linker script (see
[CP2](CP2-c-compilieren-toolchain.md) and [G8](G8-compiler-linker.md)):

| Region     | Content                                  | Who fills it?                     |
|------------|------------------------------------------|-----------------------------------|
| **.text**  | the machine code (`main`, `putc`, …)     | in the image (`firmware.hex`)     |
| **.rodata**| constants, string literals (`"Hello"`)   | in the image                      |
| **.data**  | initialized globals (`int x = 42;`)      | in the image                      |
| **.bss**   | uninit. globals (`int zustand;`)         | **startup code zeroes them** (NOLOAD) |
| **Stack**  | local variables, return addresses        | grows from `_stack_top` downward  |
| **Heap**   | `malloc` memory                          | **does not exist bare-metal**     |

```mermaid
flowchart TB
    T[".text — code from 0x0"]
    RO[".rodata — constants, strings"]
    D[".data — init. globals"]
    BSS[".bss — _sbss .. _ebss, zeroed by startup code"]
    FREI["... free RAM (no heap) ..."]
    STK["Stack — grows downward, _stack_top on top"]
    T --> RO
    RO --> D
    D --> BSS
    BSS --> FREI
    FREI --> STK
```

Two points are vital for survival bare-metal and were already derived in
[G8.9](G8-compiler-linker.md) and [S12.2](S12-bare-metal-workflow.md) — here only
the consequence for *your C code*:

- **`.bss` is 0 at startup only if the startup code zeroes it.** The C standard
  *promises* you `static int zaehler;` == 0 — but bare-metal, only the startup
  code `start_main.S` keeps this promise. If you rely in the C code on zeroed
  globals, you rely on the startup code.
- **The stack has a fixed upper limit** (`_stack_top`, top end of RAM) and grows
  downward toward `.bss`. Local arrays that are too large or recursion that is too
  deep let it grow into the data — a **stack overflow** without any error message
  (more on this in [CP3](CP3-c-debuggen.md)).

## CP1.11 The "no-malloc" world

With `-nostdlib` (see [CP2](CP2-c-compilieren-toolchain.md)) there is **no
`malloc`, no `free`, no heap**. `malloc` would need an `sbrk` system call to an
operating system — which does not exist. If you call `malloc`, even the **linking**
aborts with `undefined reference to malloc`.

Instead, bare-metal code works with **fixed buffers**:

```c
/* FALSCH bare-metal: */
char *buf = malloc(512);          /* undefined reference beim Linken          */

/* RICHTIG: fester Puffer als globales oder lokales Array */
static uint8_t sektor[512];       /* 512 Byte, einmal fest reserviert (.bss)  */
uint8_t  kurz[16];                /* kleiner Puffer auf dem Stack (lokal)      */
```

Rules of thumb for the malloc-free world:

- **Know the size in advance.** Instead of growing dynamically, you dimension the
  buffer to the known maximum (one SD sector = 512 bytes, one UART line = e.g. 128
  bytes).
- **Large buffers global/`static`** (they land in `.bss`, cost no stack). Small,
  short-lived buffers local (on the stack).
- **Whoever needs memory management** builds a tiny custom "bump allocator": a
  pointer that walks through a fixed block — but never gives anything back. That is
  enough for e.g. page tables that live until reset.

## CP1.12 Inline assembly: `__asm__ volatile`

Some things are not possible in pure C — above all access to **CSRs**
(Control-and-Status Registers like `mstatus`, `mie`, `mtvec`, `mcause`). For that
you embed individual assembly instructions directly in C: **inline assembly**. The
real firmware `board_boot.c` uses it for exactly these CSR accesses:

```c
#define CSRS(csr,v) __asm__ volatile("csrs "#csr",%0"::"r"(v))  /* Bits setzen   */
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))  /* ganz schreiben*/

CSRW(mtvec, (unsigned)&m_isr);   /* Trap-Vektor auf die ISR setzen              */
CSRS(mstatus, (1u<<3));          /* mstatus-Bit 3 (MIE) setzen                  */
```

And for **reading** a CSR (here `mcause` in the interrupt routine):

```c
unsigned c;
__asm__ volatile("csrr %0, mcause" : "=r"(c));   /* mcause -> C-Variable c */
```

The structure of an `__asm__` block has **four parts separated by `:`**:

```c
__asm__ volatile( "befehl %0, %1"   /* 1. der Assembler-Text, %0/%1 = Operanden */
                : "=r"(ausgabe)      /* 2. Ausgänge  ("=r" = Ergebnis in Register) */
                : "r"(eingabe)       /* 3. Eingänge  ("r"  = Wert in ein Register)  */
                : "memory" );        /* 4. Clobbers  (was sonst noch verändert wird)*/
```

- **`%0`, `%1`** are placeholders that the compiler replaces with real registers.
- **`"=r"`** (with `=`) is an **output** operand, **`"r"`** (without `=`) an
  **input** operand. `r` means "put the value in some register."
- **`#csr`** in the macro is the preprocessor operator "insert as text" (stringify):
  `CSRW(mtvec, …)` becomes `"csrw mtvec,%0"`.

⚠️ **Why `volatile` on the `__asm__`?** As with MMIO (CP1.3), `volatile` here too
says: "Do **not optimize away and do not move** this instruction." A `csrw mtvec`
has no visible return value that the compiler "needs" — without `volatile` it
would be allowed to consider it superfluous and delete it. Almost every inline
assembly with a side effect is therefore `volatile`.

🔧 **Embedding whole instructions.** For barriers or special instructions without
operands, the short form suffices:

```c
__asm__ volatile("fence");    /* Speicherbarriere                     */
__asm__ volatile("wfi");      /* wait-for-interrupt: CPU bis IRQ anhalten */
__asm__ volatile("ecall");    /* Supervisor-Call (Trap nach M-Mode)   */
```

## CP1.13 Summary

- **Fixed widths** (`uint32_t`, `uint8_t`, `<stdint.h>`): a register is exactly 32
  bit — the C type must fit. `unsigned` is 32 bit on this ILP32 ABI, which is why
  the project firmware uses it synonymously.
- **`volatile`** is bare-metal the most important keyword: it forbids the compiler
  to optimize away register accesses. **Every MMIO access is `volatile`** —
  without that the firmware only hangs or stumbles under `-O1`.
- **Pointers** are access to fixed addresses; **pointer arithmetic** computes in
  type units (`uint32_t* + 1` = +4 bytes). `SDRAM[i]` = word `i` from the base.
- **Bit manipulation**: `& (1u<<n)` checks, `|= (1u<<n)` sets, `&= ~(1u<<n)`
  clears, `& 0x3Fu` masks a field. Read-modify-write preserves the other bits.
- **MMIO idiom**: `#define REG (*(volatile unsigned*)0x…)` — address → `volatile`
  pointer → dereference → use like a variable.
- **Endianness** little-endian (byte 0 at the bottom), visible in `bin2hex.py`.
  **Alignment**: 32-bit accesses on addresses divisible by 4; `ALIGN(4)`/
  `aligned(…)` enforce it.
- **Structs**: the compiler inserts **padding**; `__attribute__((packed))` switches
  it off for file formats — but incurs unaligned accesses in doing so.
- **Memory layout**: text/rodata/data in the image, **`.bss` is zeroed by the
  startup code**, stack grows from top to bottom, **no heap / no `malloc`** → fixed
  buffers.
- **Inline assembly** (`__asm__ volatile`) for CSRs and special instructions; four
  parts (text, outputs, inputs, clobbers), `volatile` protects against being
  optimized away.

With that you know the language building blocks. In the next part they become a
real program: **[CP2 — Compiling and toolchain](CP2-c-compilieren-toolchain.md).**

---

*See also: [G8 – Compiler & linker](G8-compiler-linker.md),
[G10 – MMIO and buses](G10-mmio-busse.md),
[S12 – Bare-metal workflow](S12-bare-metal-workflow.md),
[B – memory map](B-speicherkarte.md).*
