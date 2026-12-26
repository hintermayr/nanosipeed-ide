# Chapter 15 – Bare-Metal Programming of the Core

Our processor runs – now it has to execute *programs*. "Bare-metal" means:
programming **without an operating system, without a standard library**, directly on the
bare hardware. This chapter shows how that works – it is the basis for the
firmware (SBI) in [Chapter 16](16-sbi.md).

## 15.1 What "no operating system" means

Normal C programs rely on a lot: `printf`, `malloc`, a
startup code that calls `main()`, a stack that is already set up. Otherwise all of that is
provided by the operating system or the C library. Bare-metal has **none
of it**. We have to:
- make sure ourselves that the **stack** is set up,
- **jump to `main()`** ourselves,
- do every **input/output** ourselves (directly on the UART registers),
- **do without** `malloc`, `printf` & co. (or build them minimally ourselves).

## 15.2 The startup code (`start.S`)

After the reset the CPU begins at address 0. There, the first code must sit that
sets up the essentials. That is a tiny piece of assembly:

```asm
    .section .text.init      # kommt an den Anfang (Adresse 0)
    .global _start
_start:
    la   sp, _stack_top      # 1. Stackpointer setzen
    la   t0, _sbss           # 2. den BSS-Bereich (uninit. Globals) nullen
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main                # 3. nach main() springen
3:  j    3b                  # main kehrt nie zurück
```

Three tasks: **set the stack**, **zero the BSS**, **call `main`**. After that
C code runs.

💡 **Background – why zero the BSS?** Uninitialized global variables (`int
zaehler;`) must be 0 according to the C standard. Otherwise the operating system would do that;
bare-metal we have to do it ourselves. If you forget it, such variables contain random values
– a subtle, nasty bug.

## 15.3 The linker script (`link.ld`) – where does what go?

The compiler produces code and data, but *where in memory* do they go? That is set by
the **linker script**. It defines the memory regions and assigns the
program sections:

```
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 16K }
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM   # Code
    .rodata : { *(.rodata*) } > RAM                # Konstanten
    .data   : { *(.data*) } > RAM                  # initialisierte Globals
    .bss    : { _sbss = .; *(.bss*) _ebss = .; } > RAM  # uninit. Globals
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);        # Stack oben
}
```

- `.text` at address 0 (that is where the CPU starts),
- the **stack** grows from top to bottom (`_stack_top` at the end of RAM),
- `_sbss`/`_ebss` mark the BSS region that `start.S` zeroes.

⚠️ **Pitfall (real).** The linker script must match the **actual RAM size**.
If you set `LENGTH=512K` but the BRAM is only 16K large, the stack pointer lands
outside the real memory → crash. Every firmware therefore has its matching
linker script (`link_board.ld` = 16K, `link_mmu.ld` = 512K).

## 15.4 Input and output: directly on the registers

Without `printf` you write characters by writing directly into the UART send register
(the address from the memory card):

```c
#define UART_TX   (*(volatile unsigned*)0x02000008)
#define UART_STAT (*(volatile unsigned*)0x0200000C)

void putc(char c){
    while (UART_STAT & 1) { }     // warten, bis Sender frei (Bit0 = busy)
    UART_TX = (unsigned char)c;   // Zeichen senden
}
void puts(const char* s){ while (*s) putc(*s++); }
```

💡 **Background – `volatile`.** The keyword `volatile` tells the compiler:
"This memory location can change outside your control, do not optimize away accesses
to it." Without `volatile` the compiler could, for example, "optimize away" the
busy wait loop because it does not see that the hardware changes
`UART_STAT`. For hardware registers `volatile` is mandatory.

## 15.5 Printing numbers without a library

There is no `printf("%d")`. You build a decimal output yourself:
```c
void putd(unsigned v){
    char b[10]; int n = 0;
    if (!v) { putc('0'); return; }
    while (v) { b[n++] = '0' + v % 10u; v /= 10u; }   // Ziffern rückwärts
    while (n) putc(b[--n]);                            // und wieder vorwärts
}
```
Here we use `%` and `/` – which only works because the core has the **M extension**
([Chapter 8](08-m-extension.md)). On the pure RV32I core (M1) you even had
to work around that.

## 15.6 Building a firmware

This is how a loadable firmware arises from C + startup:
```bash
# 1. kompilieren + linken (bare-metal)
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 \
    -ffreestanding -nostdlib -nostartfiles \
    -Wl,-T,link_board.ld start.S firmware.c -o firmware.elf
# 2. in rohes Binärformat
riscv-none-elf-objcopy -O binary firmware.elf firmware.bin
# 3. in Hex-Worte für $readmemh
python3 bin2hex.py firmware.bin firmware.hex
```
The `firmware.hex` is embedded into the BRAM during the bitstream build (or loaded
in the simulation). This way the core starts our firmware directly after reset.

## 15.7 Inline assembly: when C is not enough

Some things only work in assembly – e.g. writing a CSR or triggering an `ecall`.
For that there is **inline assembly** in C:
```c
#define CSRW(csr,v) __asm__ volatile("csrw "#csr",%0"::"r"(v))
CSRW(mtvec, (unsigned)&handler);   // mtvec = Adresse des Trap-Handlers
```
We need this constantly in the SBI: setting CSRs, handling traps, executing `mret`.
Inline assembly is the bridge between comfortable C and the bare hardware.

## 15.8 A complete mini example

Everything together – a firmware that says "Hello" and then blinks (conceptually):
```c
#define GPIO (*(volatile unsigned*)0x02000000)
void main(void){
    puts("Hallo vom eigenen RISC-V!\n");
    unsigned i = 0;
    for (;;){
        GPIO = i++ & 0x3F;        // LEDs zählen
        for (volatile int d = 0; d < 1000000; d++){}  // grobe Verzögerung
    }
}
```
This is exactly how our board test programs (`board_boot.c`, `board_sdram.c`) are built –
just with more checks.

## 15.9 Summary

- **Bare-metal** = no OS, no libc: you do the stack, startup and I/O yourself.
- **`start.S`** sets the stack, zeroes the BSS, calls `main()`.
- The **linker script** determines *where* code/data/stack go (must match the
  RAM size!).
- **I/O** via direct access to hardware registers – always **`volatile`**.
- `printf`/`malloc` are missing; you build simple variants yourself (decimal output
  uses the M extension).
- **Inline assembly** bridges to CSRs, traps and `ecall`.

With this toolset we can build the actual firmware: the **SBI**, the
link between hardware and operating system.

---

*Continue with [Chapter 16 – SBI: the Firmware Interface (M8/M9b.4)](16-sbi.md).*
