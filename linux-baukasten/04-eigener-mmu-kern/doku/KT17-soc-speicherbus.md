# KT17 – Der SoC-Speicherbus im Detail

Die NPU, der UART, das SDRAM, das BRAM – sie alle hängen am **einen** Speicherbus des Kerns.
Dieser Anhang erklärt, wie dieser Bus funktioniert: das valid/ready-Protokoll, die
Adressdekodierung, Wartezyklen und warum ein einziger Bus für unser System genau richtig ist.

## KT17.1 – Ein Bus, viele Geräte

Der Kern hat genau **einen** Speicherport: eine Adresse, Schreibdaten, Lesedaten, ein paar
Steuersignale. Ein **Adressdekoder** entscheidet, welches Gerät gemeint ist, und leitet den
Zugriff dorthin:

```mermaid
flowchart TB
  CORE["RISC-V-Kern<br/>mem_addr, mem_wdata, wstrb, mem_valid"] --> DEC["Adressdekoder"]
  DEC -->|"addr < BRAM_END"| BRAM["BRAM"]
  DEC -->|0x0200_xxxx| PERIPH["UART / SD / … / NPU 0x0200E"]
  DEC -->|0x0201 / 0x0C| IRQ["CLINT / PLIC"]
  DEC -->|"addr[31]=1"| L1["L1-Cache → SDRAM"]
  BRAM & PERIPH & IRQ & L1 -->|rdata, ready| MUX["Lese-Mux + ready"]
  MUX --> CORE
```

Die Rückrichtung ist ein **Multiplexer**: Je nachdem, welches Gerät adressiert war, wird dessen
`rdata` auf den Kern zurückgeschaltet (`else if (is_npu) sc_rdata <= npu_rdata;` –
[T4](T4-npu-hardware.md)).

## KT17.2 – Das valid/ready-Protokoll

Jede Transaktion ist ein Handschlag:

- Der Kern legt Adresse/Daten an und setzt **`valid`** („ich will jetzt zugreifen").
- Das Gerät antwortet mit **`ready`** („erledigt", bei Lesezugriff zusammen mit `rdata`).
- Beide hoch im selben Takt → Transaktion abgeschlossen, nächster Zugriff kann folgen.

```
Takt:      | t0        | t1        | t2
valid:     | 1         | 1         | 0
ready:     | 0 (warte) | 1 (fertig)| -
→ der Kern hält Adresse/Daten, bis ready kommt (hier 1 Wartezyklus)
```

Dieses einfache Protokoll erlaubt **Wartezyklen**: Ein langsames Gerät (SDRAM!) hält `ready`
so lange niedrig, wie es braucht; der Kern wartet geduldig. Schnelle Geräte (BRAM, die
NPU-Register) antworten im selben Takt.

## KT17.3 – Schreib-Strobes (Byte-genau)

Nicht jeder Schreibzugriff betrifft 32 Bit. Ein `wstrb` (write strobe, 4 Bit) sagt, **welche
Bytes** des Wortes geschrieben werden – für `sb` (store byte) ist nur eines gesetzt. Die
NPU-Register sind 32-Bit-breit, also schreibt der Treiber immer ganze Wörter; aber das BRAM
und das SDRAM nutzen `wstrb` für byteweise Zugriffe (wichtig für den Kernel).

## KT17.4 – Warum ein einziger Bus genügt (und wann nicht)

Ein geteilter Bus ist einfach: ein Dekoder, ein Multiplexer, keine Arbitrierung zwischen
mehreren Mastern. Für unser System passt das, weil:

- Es gibt nur **einen Master** (den Kern) – keine konkurrierenden Zugriffe.
- Die NPU ist **kein** eigener Master: Sie greift nie selbst auf Speicher zu, sondern wird vom
  Kern gefüttert. Darum braucht sie keinen eigenen Bus-Port.

**Die Kehrseite** (und der Grund für die Profiling-Erkenntnis aus
[T5](T5-npu-treiber-cosim.md)): Jedes NPU-Scratchpad-Wort muss der Kern **einzeln** über
diesen Bus schieben. Ein eigener DMA-Master, der Patches selbst aus dem Speicher holt, würde
den Kern entlasten – aber die Messung zeigt, dass der Flaschenhals das CPU-seitige `im2col`
ist, nicht der Bus. Darum bleibt der eine Bus die richtige Wahl; der nächste Hebel ist ein
`im2col`-Adressgenerator, kein zweiter Bus-Master ([KT10](KT10-ausblick-echte-npus.md)).

## KT17.5 – Zwei Taktdomänen am Bus

Eine Besonderheit: Das SDRAM läuft langsamer (~36 MHz) als der Kern und in einer **eigenen
Taktdomäne**. Zwischen beiden sitzen der L1-Cache (fängt die meisten Zugriffe ab) und eine
**CDC-Brücke** (Clock Domain Crossing), die Daten sicher zwischen den Takten übergibt. Für die
NPU ist das unsichtbar – ihre Register liegen in der CPU-Domäne und antworten sofort. Nur
Zugriffe auf `0x8000_0000+` (SDRAM) gehen über diesen langsameren Pfad.

## KT17.6 – Die Adresskarte als Dekoder-Logik

Die Memory-Map aus [T3](T3-prozessor-architektur.md) ist letztlich eine Kette von Vergleichen:

```verilog
wire is_bram  = (mem_addr < BRAM_END);
wire is_uart  = (mem_addr[31:12] == 20'h02000);
wire is_npu   = (mem_addr[31:12] == 20'h0200E);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_sdram = mem_addr[31];               // oberste Bit = SDRAM-Fenster
```

Ein neues Peripheriegerät anzuschließen heißt genau: eine solche `is_X`-Zeile, eine
Modul-Instanz und ein Eintrag im Lese-Mux. Mehr nicht – das ist die Einfachheit, die die
NPU-Integration ([T4](T4-npu-hardware.md), T4.5) so kurz macht.

> 🦣 **Die Lehre dieses Anhangs.** Ein SoC-Bus ist ein Handschlag (valid/ready), ein Dekoder und
> ein Multiplexer. Langsame Geräte halten `ready` niedrig; eine CDC-Brücke überbrückt die
> SDRAM-Taktdomäne. Ein einziger Bus genügt, weil nur der Kern Master ist – und die NPU
> absichtlich kein eigener Master, sondern ein braves Register-Gerät ist.
