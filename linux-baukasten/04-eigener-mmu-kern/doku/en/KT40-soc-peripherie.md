# KT40 – The Complete SoC Peripherals

The NPU is only one of many devices on the bus ([T3.4](T3-prozessor-architektur.md)). This
appendix goes through the entire peripheral set of the Linux SoC – so that it is clear in what
neighborhood the NPU sits and how a new device (like it) is connected at all.

## KT40.1 – The memory map as a whole

```
0x0000_0000  ┌────────────────────────┐
             │ Boot-BRAM (SBI/Firmware)│  On-Chip, schnell
             ├────────────────────────┤
0x0200_0000  │ UART   (Konsole)        │  seriell, 0x02000
0x0200_1000  │ UART2                   │  zweite serielle
0x0200_4000  │ SD-Karte                │  Massenspeicher
0x0200_8000  │ HDMI-Konsole + PS/2     │  Bildschirm/Tastatur
0x0200_9000  │ Co-Prozessor            │  zweiter kleiner Kern
0x0200_A000  │ WS2812 (LED)            │  adressierbare LEDs
0x0200_B000  │ 1-Wire                  │  Sensoren (z.B. DS18B20)
0x0200_C000  │ Quad / SPI              │  schnelle serielle Peripherie
0x0200_D000  │ IR                      │  Infrarot-Empfänger
0x0200_E000  │ ★ INT8-NPU              │  unser Beschleuniger
0x0201_0000  │ CLINT (Timer/Soft-IRQ)  │  Maschinen-Interrupts
0x0C00_0000  │ PLIC (externe IRQ)      │  Interrupt-Verteiler
0x8000_0000  │ SDRAM (8 MiB)           │  Linux-Arbeitsspeicher
             └────────────────────────┘
```

Each device occupies an address window; the decoder ([KT17.6](KT17-soc-speicherbus.md)) routes
accesses there based on the upper address bits.

## KT40.2 – The devices and what they do

- **UART / UART2** – serial interfaces: console, debug, serial→SD deploy
  ([KT26](KT26-serielle-konsole-deploy.md)).
- **SD card** – block storage for kernel, rootfs, large models.
- **HDMI + PS/2** – a real screen/keyboard console (Linux without a PC next to it).
- **Co-processor** – a second small core with a mailbox (for side tasks).
- **WS2812 / 1-Wire / Quad / IR** – small peripherals for hobby projects (LEDs, sensors, radio).
- **NPU** – our INT8 accelerator, lined up as a perfectly ordinary MMIO device.
- **CLINT** – the machine timer (`mtime`) and software interrupts; the basis of the
  scheduler tick.
- **PLIC** – collects external interrupts (UART-RX, …) and reports them to the core.
- **SDRAM** – the large, slower working memory over the L1 cache and CDC bridge.

## KT40.3 – CLINT and PLIC: how Linux gets "time" and "events"

Two inconspicuous but indispensable devices:

- **CLINT** delivers `mtime` (a counting-up clock) and `mtimecmp` (wake-up time). When `mtime`
  reaches the compare value, there is a timer interrupt – the **heartbeat** of the scheduler. That
  is why the device-tree `timebase` has to match the CPU frequency exactly
  ([T3.4](T3-prozessor-architektur.md)), otherwise Linux's sense of time goes wrong.
- **PLIC** bundles external interrupt sources (e.g. "UART has a byte") and reports the highest
  priority to the core. That way the core does not have to poll but is woken up.

The NPU *could* likewise hang off the PLIC via its `irq` output; until then the driver polls
the `done` bit ([T5.1](T5-npu-treiber-cosim.md)) – which according to profiling is negligible
anyway.

## KT40.4 – Connecting a new device (like the NPU)

Three ingredients suffice – exactly what the NPU integration ([T4.5](T4-npu-hardware.md)) did:

```verilog
// 1. Adressdekoder
wire is_dev = (mem_addr[31:12] == 20'h0200E);
// 2. Modul-Instanz mit dem Haus-Bus
dev_soc u_dev(.clk(clk), .resetn(resetn),
              .wen(is_dev & sc_access &  is_write),
              .ren(is_dev & sc_access & !is_write),
              .addr(mem_addr), .wdata(mem_wdata),
              .rdata(dev_rdata), .irq(dev_irq));
// 3. Eintrag im Lese-Mux
else if (is_dev) sc_rdata <= dev_rdata;
```

This uniformity is the beauty of the SoC house style: every device – UART, LED driver, NPU –
speaks the same `wen/ren/addr/wdata/rdata/irq` pattern. Connecting a new one is routine, not a
rebuild.

## KT40.5 – Why so many peripherals?

The SoC is not just "CPU + NPU" but a complete little computer: console,
mass storage, screen, sensors. That is the context in which the NPU lives – a real
Linux system on which a program addresses the NPU via `/dev/mem` ([KT24.5](KT24-mmu-ermoeglicht-linux.md)),
while next to it a shell runs, logs are written to SD and an image appears on
HDMI. **The NPU is one citizen among many**, not a soloist.

> 🦣 **The lesson of this appendix.** The SoC is a whole little computer: BRAM, SDRAM, serial
> consoles, SD, HDMI, small peripherals, timer and interrupt controller – and in the middle the
> NPU as an ordinary MMIO device. A new device needs only three lines (decoder, instance,
> read mux). This uniformity makes the system extensible and the NPU integration trivial.
