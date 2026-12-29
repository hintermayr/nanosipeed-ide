# KT17 – The SoC Memory Bus in Detail

The NPU, the UART, the SDRAM, the BRAM – they all hang on the **one** memory bus of the core.
This appendix explains how this bus works: the valid/ready protocol, the
address decoding, wait cycles and why a single bus is exactly right for our system.

## KT17.1 – One bus, many devices

The core has exactly **one** memory port: an address, write data, read data, a few
control signals. An **address decoder** decides which device is meant and routes the
access there:

```mermaid
flowchart TB
  CORE["RISC-V core<br/>mem_addr, mem_wdata, wstrb, mem_valid"] --> DEC["address decoder"]
  DEC -->|"addr < BRAM_END"| BRAM["BRAM"]
  DEC -->|0x0200_xxxx| PERIPH["UART / SD / … / NPU 0x0200E"]
  DEC -->|0x0201 / 0x0C| IRQ["CLINT / PLIC"]
  DEC -->|"addr[31]=1"| L1["L1 cache → SDRAM"]
  BRAM & PERIPH & IRQ & L1 -->|rdata, ready| MUX["read mux + ready"]
  MUX --> CORE
```

The return direction is a **multiplexer**: depending on which device was addressed, its
`rdata` is switched back onto the core (`else if (is_npu) sc_rdata <= npu_rdata;` –
[T4](T4-npu-hardware.md)).

## KT17.2 – The valid/ready protocol

Every transaction is a handshake:

- The core puts address/data on and sets **`valid`** ("I want to access now").
- The device answers with **`ready`** ("done", on a read access together with `rdata`).
- Both high in the same clock cycle → transaction completed, the next access can follow.

```
Takt:      | t0        | t1        | t2
valid:     | 1         | 1         | 0
ready:     | 0 (warte) | 1 (fertig)| -
→ der Kern hält Adresse/Daten, bis ready kommt (hier 1 Wartezyklus)
```

This simple protocol allows **wait cycles**: a slow device (SDRAM!) holds `ready`
low as long as it needs; the core waits patiently. Fast devices (BRAM, the
NPU registers) answer in the same clock cycle.

## KT17.3 – Write strobes (byte-exact)

Not every write access concerns 32 bits. A `wstrb` (write strobe, 4 bits) says **which
bytes** of the word are written – for `sb` (store byte) only one is set. The
NPU registers are 32 bits wide, so the driver always writes whole words; but the BRAM
and the SDRAM use `wstrb` for byte-wise accesses (important for the kernel).

## KT17.4 – Why a single bus suffices (and when not)

A shared bus is simple: one decoder, one multiplexer, no arbitration between
several masters. For our system that fits, because:

- There is only **one master** (the core) – no competing accesses.
- The NPU is **not** a master of its own: it never accesses memory itself, but is fed by the
  core. That is why it needs no bus port of its own.

**The downside** (and the reason for the profiling insight from
[T5](T5-npu-treiber-cosim.md)): every NPU scratchpad word the core has to push **individually** over
this bus. A DMA master of its own, which fetches patches from memory itself, would
relieve the core – but the measurement shows that the bottleneck is the CPU-side `im2col`,
not the bus. That is why the one bus remains the right choice; the next lever is an
`im2col` address generator, not a second bus master ([KT10](KT10-ausblick-echte-npus.md)).

## KT17.5 – Two clock domains on the bus

A peculiarity: the SDRAM runs slower (~36 MHz) than the core and in a **domain of its
own**. Between the two sit the L1 cache (catches most accesses) and a
**CDC bridge** (clock domain crossing), which passes data safely between the clocks. For the
NPU this is invisible – its registers lie in the CPU domain and answer immediately. Only
accesses to `0x8000_0000+` (SDRAM) go over this slower path.

## KT17.6 – The address map as decoder logic

The memory map from [T3](T3-prozessor-architektur.md) is ultimately a chain of comparisons:

```verilog
wire is_bram  = (mem_addr < BRAM_END);
wire is_uart  = (mem_addr[31:12] == 20'h02000);
wire is_npu   = (mem_addr[31:12] == 20'h0200E);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_sdram = mem_addr[31];               // oberste Bit = SDRAM-Fenster
```

Connecting a new peripheral device means exactly: one such `is_X` line, one
module instance and one entry in the read mux. No more – that is the simplicity that makes the
NPU integration ([T4](T4-npu-hardware.md), T4.5) so short.

> 🦣 **The lesson of this appendix.** A SoC bus is a handshake (valid/ready), a decoder and
> a multiplexer. Slow devices hold `ready` low; a CDC bridge bridges the
> SDRAM clock domain. A single bus suffices, because only the core is master – and the NPU
> deliberately is not a master of its own, but a well-behaved register device.
