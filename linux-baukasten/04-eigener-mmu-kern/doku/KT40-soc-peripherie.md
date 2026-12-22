# KT40 – Die vollständige SoC-Peripherie

Die NPU ist nur eines von vielen Geräten am Bus ([T3.4](T3-prozessor-architektur.md)). Dieser
Anhang geht die ganze Peripherie des Linux-SoC durch – damit klar ist, in welcher Nachbarschaft
die NPU sitzt und wie ein neues Gerät (wie sie) überhaupt angeschlossen wird.

## KT40.1 – Die Memory-Map als Ganzes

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

Jedes Gerät belegt ein Adressfenster; der Dekoder ([KT17.6](KT17-soc-speicherbus.md)) leitet
Zugriffe anhand der oberen Adressbits dorthin.

## KT40.2 – Die Geräte und was sie tun

- **UART / UART2** – serielle Schnittstellen: Konsole, Debug, Seriell→SD-Deploy
  ([KT26](KT26-serielle-konsole-deploy.md)).
- **SD-Karte** – Blockspeicher für Kernel, Rootfs, große Modelle.
- **HDMI + PS/2** – echte Bildschirm-/Tastatur-Konsole (Linux ohne PC daneben).
- **Co-Prozessor** – ein zweiter kleiner Kern mit Mailbox (für Nebenaufgaben).
- **WS2812 / 1-Wire / Quad / IR** – Kleinperipherie für Bastelprojekte (LEDs, Sensoren, Funk).
- **NPU** – unser INT8-Beschleuniger, als ganz normales MMIO-Gerät eingereiht.
- **CLINT** – der Maschinen-Timer (`mtime`) und Software-Interrupts; die Basis des
  Scheduler-Ticks.
- **PLIC** – sammelt externe Interrupts (UART-RX, …) und meldet sie dem Kern.
- **SDRAM** – der große, langsamere Arbeitsspeicher über L1-Cache und CDC-Brücke.

## KT40.3 – CLINT und PLIC: wie Linux „Zeit" und „Ereignisse" bekommt

Zwei unscheinbare, aber unverzichtbare Geräte:

- **CLINT** liefert `mtime` (eine hochzählende Uhr) und `mtimecmp` (Weckzeit). Erreicht `mtime`
  den Vergleichswert, gibt es einen Timer-Interrupt – der **Herzschlag** des Schedulers. Darum
  muss der Device-Tree-`timebase` exakt der CPU-Frequenz entsprechen
  ([T3.4](T3-prozessor-architektur.md)), sonst geht Linux' Zeitgefühl falsch.
- **PLIC** bündelt externe Interruptquellen (z. B. „UART hat ein Byte") und meldet die höchste
  Priorität an den Kern. So muss der Kern nicht pollen, sondern wird geweckt.

Die NPU *könnte* über ihren `irq`-Ausgang ebenfalls am PLIC hängen; bis dahin pollt der Treiber
das `done`-Bit ([T5.1](T5-npu-treiber-cosim.md)) – was laut Profiling ohnehin vernachlässigbar
ist.

## KT40.4 – Ein neues Gerät anschließen (wie die NPU)

Drei Zutaten genügen – exakt das, was die NPU-Integration ([T4.5](T4-npu-hardware.md)) gemacht hat:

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

Diese Gleichförmigkeit ist das Schöne am SoC-Haus-Stil: Jedes Gerät – UART, LED-Treiber, NPU –
spricht dasselbe `wen/ren/addr/wdata/rdata/irq`-Muster. Ein neues anzuschließen ist Routine, kein
Umbau.

## KT40.5 – Warum so viel Peripherie?

Der SoC ist nicht nur „CPU + NPU", sondern ein vollständiger kleiner Computer: Konsole,
Massenspeicher, Bildschirm, Sensoren. Das ist der Kontext, in dem die NPU lebt – ein echtes
Linux-System, auf dem ein Programm per `/dev/mem` ([KT24.5](KT24-mmu-ermoeglicht-linux.md)) die
NPU anspricht, während daneben eine Shell läuft, Logs auf SD geschrieben werden und ein Bild auf
HDMI erscheint. **Die NPU ist ein Bürger unter vielen**, kein Solist.

> 🦣 **Die Lehre dieses Anhangs.** Der SoC ist ein ganzer kleiner Computer: BRAM, SDRAM, serielle
> Konsolen, SD, HDMI, Kleinperipherie, Timer und Interrupt-Controller – und mittendrin die NPU
> als gewöhnliches MMIO-Gerät. Ein neues Gerät braucht nur drei Zeilen (Dekoder, Instanz,
> Lese-Mux). Diese Einheitlichkeit macht das System erweiterbar und die NPU-Integration trivial.
