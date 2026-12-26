# G10 – Memory-Mapped I/O and Bus Protocols

This fundamentals chapter answers a question that has so far come up only in passing:
*How does a CPU talk to the outside world at all?* The CPU computes, fetches instructions,
writes registers – but none of that makes an LED light up, and a character does not
appear on the serial line by itself. In between lies a mechanism so
simple that it is easily overlooked: **memory-mapped I/O** and the small
**bus protocol** over which every access runs.

G10 is the **concept level**. It explains the idea, the terms and the why. The
*actual Verilog code* of our SoC – which `is_*` signal fires, how `mem_rdata`
and `mem_ready` come about, what the SDRAM adapter FSM looks like – is shown in
[Chapter 14](14-soc-top.md) (overview) and [Deep Dive V7](V7-soc-bus-detail.md)
(clock by clock). Anyone who asks "but what does it really look like?" after this chapter
should look it up there. Here we are concerned with the model behind it.

## G10.1 The problem: the CPU only knows memory

A CPU can do surprisingly little. It can compute, compare, jump –
and it can **read from memory** and **write to memory**. A
RISC-V core has exactly two instruction families that leave the processor:
`lw`/`lh`/`lb` (load) and `sw`/`sh`/`sb` (store). That is the *entire*
external interface of the compute unit.

But now you don't just want to talk to RAM, but to **peripherals**: a UART,
a timer, LEDs, later an interrupt controller. These devices are not
memory. How do you get a CPU that only knows `lw`/`sw` to drive a device?

Historically there are two answers.

## G10.2 Two ways: port-mapped vs. memory-mapped I/O

**Port-mapped I/O (PMIO).** Some architectures – classically the x86 world – give the
CPU a *second*, separate address space just for devices, with *their own* instructions.
On x86 they are called `IN` and `OUT`. A port such as `0x3F8` (the classic serial
interface COM1) is **not** in the memory address space; it is marked as "I/O" by a separate
control line (`M/IO#`). Memory and devices thus live in two
completely separate worlds with two separate instruction sets.

**Memory-mapped I/O (MMIO).** The other way dispenses with the second address space
entirely. Device registers simply get **addresses in the normal memory address space**.
If the CPU wants to send a byte, it writes it with an ordinary `sw` to the
address where the UART transmit register is wired. There are no
special instructions – a device access *looks like* a memory access and is
indistinguishable from one for the CPU.

| | Port-mapped I/O | Memory-mapped I/O |
|---|---|---|
| Address space | separate I/O space | same as RAM |
| Instructions | special (`IN`/`OUT`) | ordinary load/store instructions |
| Extra signal | yes (`M/IO#` or similar) | no |
| Pointer in C possible? | no (needs inline asm) | yes – a pointer is enough |
| Typical for | x86 (legacy) | ARM, RISC-V, almost everything modern |

💡 **Background – why RISC-V is purely memory-mapped.** RISC-V has **no**
I/O instructions. There is no `IN`, no `OUT`, no I/O-address-space bit. This is a
deliberate design decision in the spirit of RISC (reduced instruction set): the fewer
special cases the CPU has to know, the smaller and faster it becomes. Every
device access runs through the same load/store logic as a RAM access. This
simplifies the hardware (one data path instead of two) **and** the software (a
`volatile` pointer instead of inline assembler). This is exactly what we exploited in
[Chapter 15](15-bare-metal.md): there, `UART_TX` is nothing more than a
pointer to an address.

## G10.3 The address space: where RAM ends and devices begin

When devices and RAM share *one* address space, someone has to define which
address range belongs to what. This definition is called the **memory map**.
It is a contract between hardware and software: the hardware wires each
device to an address range, and the software accesses exactly there.

📐 **Diagram – the 32-bit address space of our SoC (schematic):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 375" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="105" y="24" width="350" height="58" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="48" text-anchor="middle" fill="#10233f">SDRAM main memory</text>
  <text x="280" y="66" text-anchor="middle" fill="#10233f" font-size="11">(8 MiB, Tang Nano 20K)</text>

  <rect x="105" y="82" width="350" height="28" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="100" text-anchor="middle" fill="#10233f">...... gap ......</text>

  <rect x="105" y="110" width="350" height="32" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="130" text-anchor="middle" fill="#10233f">PLIC (ext. interrupts)</text>

  <rect x="105" y="142" width="350" height="32" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="162" text-anchor="middle" fill="#10233f">CLINT (timer, software IRQ)</text>

  <rect x="105" y="174" width="350" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="190" text-anchor="middle" fill="#10233f">UART RX (receive)</text>

  <rect x="105" y="198" width="350" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="214" text-anchor="middle" fill="#10233f">UART STAT (status)</text>

  <rect x="105" y="222" width="350" height="24" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="238" text-anchor="middle" fill="#10233f">UART TX (transmit)</text>

  <rect x="105" y="246" width="350" height="24" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="262" text-anchor="middle" fill="#10233f">GPIO / LEDs</text>

  <rect x="105" y="270" width="350" height="28" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="288" text-anchor="middle" fill="#10233f">...... gap ......</text>

  <rect x="105" y="298" width="350" height="50" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="280" y="327" text-anchor="middle" fill="#10233f">Boot RAM (BRAM, 128 KiB)</text>

  <text x="95" y="28" text-anchor="end" fill="#3a5a8c" font-size="11">0xFFFF_FFFF</text>
  <text x="95" y="86" text-anchor="end" fill="#3a5a8c" font-size="11">0x8000_0000</text>
  <text x="95" y="114" text-anchor="end" fill="#3a5a8c" font-size="11">0x0C00_0000</text>
  <text x="95" y="146" text-anchor="end" fill="#3a5a8c" font-size="11">0x0201_0000</text>
  <text x="95" y="178" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0014</text>
  <text x="95" y="202" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_000C</text>
  <text x="95" y="226" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0008</text>
  <text x="95" y="250" text-anchor="end" fill="#3a5a8c" font-size="11">0x0200_0000</text>
  <text x="95" y="302" text-anchor="end" fill="#3a5a8c" font-size="11">0x0002_0000</text>
  <text x="95" y="352" text-anchor="end" fill="#3a5a8c" font-size="11">0x0000_0000</text>

  <text x="465" y="50" fill="#2e7d32" font-size="11">Linux will run here later</text>
  <text x="465" y="90" fill="#b23b3b" font-size="11">mem_addr[31] == 1</text>
  <text x="465" y="214" fill="#10233f" font-size="11">device registers</text>
  <text x="465" y="306" fill="#b23b3b" font-size="11">mem_addr &lt; BRAM_WORDS*4</text>
  <text x="465" y="327" fill="#2e7d32" font-size="11">firmware starts here</text>
  <text x="465" y="352" fill="#2e7d32" font-size="11">CPU starts at 0</text>
</svg>

The special thing about a memory map: most of it is **gap**. Of the 4 GiB
of address space (32 bits), only a few kilobytes of RAM and a handful of
device registers are actually occupied. Addresses in the gaps lead nowhere – the
address decoder lets no slave answer there (in our SoC the bus then simply
returns `0`, see [V7.3](V7-soc-bus-detail.md)).

The **real addresses** of our project – they are derived directly from the Verilog in
[V7.2](V7-soc-bus-detail.md) and apply unchanged to the firmware as well:

| Address (byte) | Device / register | Access |
|---|---|---|
| `0x0000_0000` .. `0x0001_FFFF` | Boot RAM (BRAM, 128 KiB) | read + write |
| `0x0200_0000` | GPIO / LEDs | write |
| `0x0200_0008` | UART transmit (TX) | write |
| `0x0200_000C` | UART status (tx_busy, rx_has) | read |
| `0x0200_0014` | UART receive (RX) | read |
| `0x0201_0000` .. `0x0201_FFFF` | CLINT (mtime, mtimecmp, msip) | read + write |
| `0x0C00_0000` .. `0x0CFF_FFFF` | PLIC (external interrupts) | read + write |
| `0x8000_0000` .. | SDRAM main memory | read + write |

> The complete, authoritative memory map with all decoding rules is in
> **Appendix B** as well as in [Chapter 1](01-einleitung.md). This chapter shows only the
> excerpt needed to understand MMIO. If a number here differs from one
> there, Appendix B applies.

💡 **Background – why the main memory sits so high (`0x8000_0000`).** This is
RISC-V convention. The low end of the address space stays reserved for boot ROM and
device registers; the large, contiguous main memory is placed *at the top*. The advantage is at the same time a hardware trick: our address decoder
recognizes "is this an SDRAM address?" by a **single bit** – `mem_addr[31]`.
Everything from `0x8000_0000` on has this top bit set. A range check
cannot be cheaper in hardware (see [V7.2](V7-soc-bus-detail.md)).

## G10.4 `volatile`: the compiler must see the devices

Memory-mapped I/O has a catch that regularly leads to puzzling bugs in C.
To the compiler, a device register looks like *ordinary memory* – and
that is exactly the problem. An optimizing compiler takes great liberties with normal
memory:

- It **removes repeated reads**: once it has read an address and
  the value "can't have changed", the next time it takes the old
  value from a CPU register instead of fetching it anew from the bus.
- It **merges or drops writes**: if you write twice
  in a row to the same address without reading in between, it considers the first
  write superfluous and omits it.
- It **reorders accesses** if the data allows it.

For RAM, all of these are correct, useful optimizations. For a **device register**
they are fatal, because there every access has a *side effect* or a value that
changes *from outside*: the UART's status bit is set by the hardware, not
by the program. Writing to the transmit register kicks off the transmission – even if
the same value was already in it.

The countermeasure is the keyword **`volatile`**. It tells the compiler:
"This memory location can change outside your control, and every access
to it has meaning – optimize *nothing* away, merge *nothing*, reorder
*nothing*." Every `volatile` access is guaranteed to produce exactly one
`lw` or `sw` in the machine code – no more and no less.

🔧 **Example – with and without `volatile`:**

```c
// Register-Adressen als volatile-Zeiger (so wie in Kapitel 15)
#define UART_TX   (*(volatile unsigned*)0x02000008)
#define UART_STAT (*(volatile unsigned*)0x0200000C)

void putc(char c){
    while (UART_STAT & 1) { }     // wait while the transmitter is busy (bit0 = tx_busy)
    UART_TX = (unsigned char)c;   // write the character into the transmit register
}
```

⚠️ **Pitfall – what happens without `volatile`.** If you left out the `volatile` in
`UART_STAT`, the compiler could translate the wait loop like this: "Read
`UART_STAT` *once* before the loop, then keep checking the same value." If the
busy bit was 1 on the first read, the loop spins **forever** – the CPU hangs,
although the hardware set the bit to 0 long ago. Conversely, without
`volatile` on `UART_TX`, two consecutive `UART_TX = …` could be merged into *one* write,
and a character would be lost. Hence the rule: **every
hardware register in C is always accessed through a `volatile` pointer.** This
is a matter of correctness, not of style.

💡 **What `volatile` does NOT do.** `volatile` prevents *compiler* optimization.
It is **not** a memory-barrier instruction for the hardware and **not** a replacement for
`atomic`/locks in true concurrency between several cores. For the
ordering *between* `volatile` accesses and *other* memory, large systems
additionally need fence instructions (`fence`). In our single-core SoC
`volatile` suffices, because the CPU processes its bus accesses in strict program order
anyway (the CPU FSM from [V1](V1-datenpfad-detail.md)).

## G10.5 The bus: wires, masters and slaves

We now have an address and a `volatile` access. But *how* does the
access physically get from the processor to the device? Via the **bus** – the shared
connection path between the CPU and everything it accesses.

A bus consists of three groups of wires:

- **Address lines** carry the address of the access (in our case 32 bits:
  `mem_addr[31:0]`). They say "*where to*".
- **Data lines** carry the actual values – in one direction the data
  to be written (`mem_wdata`), in the other the data read (`mem_rdata`). They
  say "*what*".
- **Control lines** regulate the flow: is it a read or a write? Is there an access
  pending at all? Is it done yet? In our case these are `mem_valid`
  (request is pending), `mem_wstrb` (write, which bytes) and `mem_ready`
  (response ready). They say "*when*" and "*in which direction*".

There are two roles on the bus:

- A **master** *initiates* accesses. It puts out the address and direction. In our SoC
  this is **the CPU and nothing else**.
- A **slave** *responds* to accesses when it is addressed. Boot RAM, UART,
  CLINT, PLIC and SDRAM are slaves.

More complex systems have *several* masters (e.g. a CPU and a DMA controller that
both access memory). Then an **arbiter** is needed that decides
who goes first. Our bus is deliberately minimal: **exactly one master**, no arbiter,
no bursts, no out-of-order responses (see [V7.1](V7-soc-bus-detail.md)). One
master, many slaves, one handshake per access – nothing more.

📐 **Diagram – one master, many slaves, one decoder:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 660 250" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="270" y="18" width="120" height="48" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="330" y="38" text-anchor="middle" fill="#10233f">CPU</text>
  <text x="330" y="55" text-anchor="middle" fill="#10233f" font-size="11">(rv32ima)</text>
  <text x="400" y="40" fill="#b23b3b" font-size="11">the only MASTER</text>

  <line x1="330" y1="66" x2="330" y2="92" stroke="#3a5a8c" stroke-width="1.6"/>
  <text x="340" y="84" fill="#3a5a8c" font-size="10">address / data / control</text>

  <rect x="240" y="92" width="180" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="330" y="117" text-anchor="middle" fill="#10233f">Address decoder</text>
  <text x="430" y="117" fill="#10233f" font-size="11">who is meant?</text>

  <circle cx="330" cy="132" r="3" fill="#3a5a8c"/>
  <line x1="330" y1="132" x2="75" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="195" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="315" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="435" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="330" y1="132" x2="555" y2="192" stroke="#3a5a8c" stroke-width="1.6"/>

  <rect x="30" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75" y="221" text-anchor="middle" fill="#10233f">BRAM</text>
  <rect x="150" y="196" width="90" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="195" y="221" text-anchor="middle" fill="#10233f">UART</text>
  <rect x="270" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="315" y="221" text-anchor="middle" fill="#10233f">CLINT</text>
  <rect x="390" y="196" width="90" height="40" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="435" y="221" text-anchor="middle" fill="#10233f">PLIC</text>
  <rect x="510" y="196" width="90" height="40" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="555" y="221" text-anchor="middle" fill="#10233f">SDRAM</text>

  <text x="650" y="186" text-anchor="end" fill="#b23b3b" font-size="11">the SLAVES</text>
</svg>

The **address decoder** is the heart of this picture: it looks at the address lines
and routes the access through to the appropriate slave. In hardware this is exactly the
set `is_ram`, `is_sdram`, `is_clint`, … from [V7.2](V7-soc-bus-detail.md) – each
signal a comparison against an address range of the memory map from G10.3.

## G10.6 The handshake: req/ready and wait states

The decoder says *who*. But how does the CPU know *when* the slave is done? Not
all slaves are equally fast: the boot RAM answers in one clock, the SDRAM
needs many (the command choreography from [Chapter 13](13-sdram.md)). A CPU
that stubbornly assumed "after exactly 1 clock the datum is there" would read
garbage from the slow SDRAM.

The solution is a **handshake**. Instead of a fixed
time, both sides agree on a *pair of signals*:

- The master pulls **`mem_valid` = 1** and holds address, direction and
  (for writes) data **stable**: "I want this access now."
- The slave answers, *when it is ready*, with **`mem_ready` = 1** for exactly one
  clock: "Done." For a read access, `mem_rdata` is also valid in exactly this clock.

The time *in between* – from `valid` to `ready` – consists of **wait states**.
The master simply waits as long as it takes. As a result the protocol does not care
whether the answer comes after *one* clock (RAM) or after *twenty* (SDRAM): the same
`valid`/`ready` interplay works for both. That is exactly what makes a req/ready bus so
convenient – you can attach fast and slow devices to the same bus without changing
the CPU.

📐 **Diagram – a write access (the CPU writes a byte to the UART):**

```mermaid
sequenceDiagram
    participant CPU as CPU (Master)
    participant Bus as Address decoder
    participant UART as UART (Slave)
    CPU->>Bus: mem_valid=1, mem_addr=0x02000008,<br/>mem_wdata='H', mem_wstrb=0b0001
    Note over Bus: Decoder: is_utx fires<br/>(address == 0x02000008)
    Bus->>UART: write enable + data byte
    Note over UART: Accept byte into transmit register,<br/>kick off transmission
    UART-->>CPU: mem_ready=1 (1 clock)
    Note over CPU: Acknowledgment received →<br/>mem_valid to 0, next instruction
```

📐 **Diagram – a read access with wait states (the CPU reads a word from SDRAM):**

```mermaid
sequenceDiagram
    participant CPU as CPU (Master)
    participant Bus as Address decoder
    participant SD as SDRAM (Slave, slow)
    CPU->>Bus: mem_valid=1, mem_addr=0x80000040,<br/>mem_wstrb=0 (read)
    Note over Bus: Decoder: is_sdram fires<br/>(mem_addr[31] == 1)
    Bus->>SD: read request
    Note over SD: wait state 1 ...
    Note over SD: wait state 2 ...
    Note over SD: wait state 3 (data ready)
    SD-->>CPU: mem_ready=1, mem_rdata=datum (1 clock)
    Note over CPU: Take the datum →<br/>mem_valid to 0
```

The difference between the two diagrams is **only the number of wait states** –
the protocol is identical. With the UART, `ready` comes almost immediately; with the SDRAM only
after several clocks. The CPU does the same thing in both cases: hold `valid`, wait for
`ready`, then carry on.

> How this handshake is **actually** wired in our SoC – how `sc_ready` arises for
> the single-clock slaves and how the four-state FSM
> (`A_IDLE → A_REQ → A_RESP → A_LOW`) translates the many SDRAM wait states into exactly one
> `mem_ready` clock – is covered clock by clock in
> [V7.3 and V7.4](V7-soc-bus-detail.md). G10 stays with the principle.

💡 **Background – why the master must hold stable.** During the wait states
the CPU must **not** change address and data. The slave only reads them when it is
ready. If the CPU pulled `mem_addr` away before `ready` came, the slave would
grab at nothing. Hence the iron contract: *valid and everything around it stays put until
ready has come.* Only the one `ready` acknowledgment releases the master.

## G10.7 Byte enables: you don't always want to write a whole word

Our data bus is **32 bits** wide – one access moves four bytes at once.
But often you don't want to write a whole word, only a single byte (an
`sb` in C, e.g. one character) or a halfword (`sh`). How do you tell the bus "write
*only* byte 0, leave the other three alone"?

That is what the **byte enables** are for – in our case the four bits `mem_wstrb[3:0]`
(write strobe). Each bit belongs to one byte of the 32-bit word:

| `mem_wstrb` | means |
|---|---|
| `0b0000` | **read access** (no byte is written) |
| `0b0001` | write only byte 0 (bits 7:0) |
| `0b0011` | write bytes 0 and 1 (halfword, bits 15:0) |
| `0b1111` | write all four bytes (whole word) |

So a *single* group of wires carries two pieces of information: if `mem_wstrb == 0`, it
is a **read access**; if any bit is set, it is a **write access**, and
the set bits say *which bytes*. The slave then writes only the marked
byte lanes and leaves the rest untouched.

💡 **Background – byte-accurate writing all the way into the hardware.** The nice thing about
`wstrb` is that the mask travels *the whole way*. In our boot RAM,
four `if (mem_wstrb[i])` branches write only the enabled byte lanes
([V7.5, Pitfall 1](V7-soc-bus-detail.md)). And with the 32-bit SDRAM, the adapter passes
`mem_wstrb` unchanged through to the **DQM** lines (data mask) of the memory chip
– the device itself then masks the bytes
([V7.4.1](V7-soc-bus-detail.md)). An `sb` in C thus becomes a single
byte-masked bus access, without anywhere having to read a word, copy a byte
into it and write the word back.

⚠️ **Pitfall – alignment.** Byte enables solve only the *which-bytes* problem, not
the *alignment* problem. A 32-bit word is expected at an address divisible by 4,
a halfword at an even one. A **misaligned** access
– say a whole word from address `0x…1` – doesn't fit cleanly into *one* byte-lane pattern
and would have to be split into two bus accesses. Simple cores like ours
don't support that at all: the compiler aligns data correctly on its own,
and as long as you use normal C types, the problem doesn't arise. But anyone who sets pointers
"by hand" to odd addresses risks wrong data or a trap. The
lowest two address bits in a word access are the **byte position within the word** –
our SDRAM adapter therefore discards them and computes `word_addr = mem_addr >> 2`
([V7.4.1](V7-soc-bus-detail.md)).

## G10.8 Memory-mapped is not the same as "wired directly"

A widespread misunderstanding: because a UART register sits at an address,
the device is supposedly "soldered directly onto the bus". For the **CPU** that picture is right – it
sees only an address. But behind that address there is often a **controller** that
internally runs a completely different, *serial* bus protocol.

That is the difference between the **internal** memory-mapped bus (CPU ↔
controller, parallel, wide, fast, the `mem_*` handshake of this chapter) and the
**external, serial device buses** with which a controller
talks to the outside world:

| | memory-mapped (internal) | SPI / I²C (external) |
|---|---|---|
| Bit width | parallel (32 bits) | **serial** (1 bit at a time) |
| Wires | address + data + control | 2–4 wires (clock + data) |
| Who talks | CPU ↔ controller | controller ↔ chip (flash, sensor, …) |
| Purpose | address registers | shovel data over few pins |

The two worlds are connected *in series*: the CPU writes a byte **memory-mapped** into a register of the SPI controller; the controller then shifts this byte
bit by bit **serially** over the SPI lines out to the flash chip. From the
CPU's point of view it was an ordinary `sw`. Only the controller translates that into the
serial activity on the pins. **Memory-mapped I/O is the *window* onto the
device; SPI/I²C is *how* the device behind it talks to the outside.**

> How such serial controllers work in detail – SPI flash, I²C peripherals,
> bit-by-bit shifting and timing – is covered in the code walkthroughs
> [K7](K7-spi.md), [K8](K8-i2c.md), [K9](K9-spi-flash.md) and
> [K11](K11-peripherie.md). G10 only records the concept: behind a
> memory-mapped address there can be an entire serial bus.

## G10.9 The big picture: from `sw` to the wire

Let's put it all together. What happens when our firmware contains the single line
`UART_TX = 'H';`?

1. The compiler turns it into an **`sw`** to address `0x0200_0008`, with
   `wstrb = 0b0001` (byte 0 only). Because `UART_TX` is **`volatile`**, this
   `sw` is guaranteed to stay and not be optimized away (G10.4).
2. The CPU, the only **master**, puts address, data byte and `mem_valid = 1` on the
   **bus** (G10.5).
3. The **address decoder** compares the address with the **memory map** and determines:
   this is the UART (G10.3). It routes the access to the UART slave.
4. The UART accepts the byte and signals the acknowledgment of the
   **handshake** with **`mem_ready = 1`** (G10.6).
5. The CPU sees `ready`, withdraws `valid` and carries on with the next
   instruction.
6. *Inside* the UART, independently of the CPU, the **serial**
   shifting out of the byte over the TX pin now begins (G10.8).

Six steps, and not a single special I/O instruction was involved. That is the whole
elegance of memory-mapped I/O: addressing a device is *literally* the same as
writing to memory – one `sw` suffices, the rest is wiring.

## G10.10 Summary

- To the outside, a CPU knows only **load and store**. Peripherals are addressed
  either through a separate I/O space (**port-mapped**, e.g. x86 `IN`/`OUT`)
  or by simply giving device registers **addresses in the memory space**
  (**memory-mapped**).
- **RISC-V is purely memory-mapped**: no I/O instructions, every device access is an
  ordinary `lw`/`sw`. This simplifies hardware *and* software.
- The **memory map** defines which address range is RAM and which is a device.
  In our SoC: UART from `0x0200_0008`, CLINT `0x0201_xxxx`, PLIC `0x0C…`,
  SDRAM from `0x8000_0000` (real values; authoritative is **Appendix B** / Chapter 1).
- Device registers in C are **always accessed `volatile`**, otherwise the
  compiler optimizes accesses away or reorders them – a matter of correctness, not style.
- A **bus** has address, data and control lines, one **master** (the CPU)
  and several **slaves**. A **req/ready handshake** (`mem_valid` → `mem_ready`)
  allows any number of **wait states**, so that fast and slow devices hang on the
  same bus.
- **Byte enables** (`mem_wstrb`) allow byte-accurate writing; `wstrb == 0`
  means read. **Alignment** ensures that accesses fit into the byte lanes.
- Memory-mapped (internal, parallel) and **SPI/I²C** (external, serial) are two
  levels: behind a memory-mapped address there is often a controller that runs a serial bus
  to the outside.

The **actual code** for all of this – address decoding, the `mem_rdata`/`mem_ready` fabric,
the SDRAM adapter FSM and the real pitfalls – is shown in [Chapter 14](14-soc-top.md) and
[Deep Dive V7](V7-soc-bus-detail.md). The serial controllers behind it are in
the code walkthroughs [K7](K7-spi.md)–[K9](K9-spi-flash.md) and
[K11](K11-peripherie.md).

---

*On to the next fundamentals chapter.*
