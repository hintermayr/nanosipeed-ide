# T3 – Die Prozessor-Architektur: RISC-V-Kern, SoC und wie das alles gebaut wird

Bevor wir in [T4](T4-npu-hardware.md) eine NPU an den Prozessor hängen, muss klar sein,
**an was** wir sie hängen. Dieses Kapitel erklärt den selbstgebauten Prozessor super-genau:
die Befehlssatz-Architektur, die Mikroarchitektur (wie der Kern intern tickt), den SoC
drumherum und – ganz wichtig – **wie aus Verilog-Text echte Logik im FPGA wird**. Es ist
die verdichtete Essenz der Bände 1–3, soweit sie die NPU betrifft, mit allen
Hintergrundinfos an einem Ort.

## T3.1 – Was für ein Prozessor ist das?

Der Kern ist ein **RV32IMA + Zicsr** mit **Sv32-MMU** und drei Privilegstufen (M/S/U) –
also ein ausgewachsener, **Linux-fähiger** 32-Bit-RISC-V-Prozessor, komplett selbst in
Verilog gebaut. Entschlüsselt:

| Kürzel | Bedeutung | Was es bringt |
|---|---|---|
| **RV32I** | 32-Bit-Basis-Integer-ISA | Laden/Speichern, Rechnen, Sprünge, Verzweigungen |
| **M** | Multiply/Divide | `MUL/MULH/DIV/REM…` – ohne das kein `int*int` in Hardware |
| **A** | Atomic | `LR/SC`, `AMO…` – Grundlage für Locks (SMP-/Kernel-Synchronisation) |
| **Zicsr** | Control & Status Register | `csrr/csrw…` – Timer, Traps, Modus-Umschaltung |
| **Sv32** | Virtueller Speicher (2-stufig) | Seiten-Tabellen, 4 KiB-Seiten + 4 MiB-Superpages – **Pflicht für Linux** |
| **M/S/U** | Machine/Supervisor/User | SBI im M-Mode, Kernel im S-Mode, Programme im U-Mode |

Es gibt den Kern in **zwei Ausführungen**, die bitgleich dieselbe ISA sprechen:

- **`rv32ima_mmu_core.v`** – der **Multi-Cycle-Referenzkern** (jede Instruktion braucht
  mehrere Takte, eine Zustandsmaschine). Kompakt, robust, bootet Linux; ~68 MHz. Er ist das
  Herz des NPU-Monitor-Boards aus [T6](T6-modell-aufs-board.md).
- **`rv32ima_mmu_pipe.v`** – der **5-stufige Pipeline-Kern** (ein Fließband, idealerweise
  ein Befehl pro Takt). Höherer Durchsatz, aber aufwendiger; mit dem Forwarding aus Band 3
  (Kapitel S15) ~1 Instruktion/Takt auf Kosten des Spitzentakts.

Für die NPU ist der Unterschied egal – sie hängt als MMIO-Gerät am Bus und sieht beide
Kerne gleich. Wir erklären beide, weil sie die zwei klassischen CPU-Bauweisen zeigen.

## T3.2 – Die Befehlssatz-Architektur (das Programmiermodell)

Die ISA ist der **Vertrag** zwischen Software und Hardware: 32 Register, feste
Befehlsformate, definierte Wirkung jedes Befehls.

- **32 Register** `x0…x31`, je 32 Bit. `x0` ist fest verdrahtet 0. Dazu der **Program
  Counter** `pc`. Aufruf-Konventionen (ABI) geben ihnen Namen: `ra` (Rücksprung), `sp`
  (Stack), `gp` (Globals), `a0…a7` (Argumente), `t0…` (temporär), `s0…` (gesichert).
- **Feste 32-Bit-Befehle** in wenigen Formaten (R/I/S/B/U/J). Beispiel `add x3, x1, x2`:
  7 Bit Opcode, je 5 Bit für `rd/rs1/rs2`, 3+7 Bit Funktionswahl. Weil Quell- und
  Zielregister immer an derselben Bitstelle stehen, kann die **Dekodierung** sie sofort
  herausziehen – das nutzt die Pipeline (T3.3).
- **M-Extension:** `MUL` nimmt die unteren 32 Bit des 64-Bit-Produkts, `MULH*` die oberen;
  `DIV/REM` samt Sonderfällen (Division durch 0 → −1 bzw. Dividend; signierter Überlauf
  `INT_MIN/−1`). Im Kern ist `MUL` ein kombinatorisches 32×32 (auf DSP gemappt, 1 Stalltakt),
  `DIV` ein 2-Phasen-Dividierer über ~32 Takte.
- **A-Extension:** `LR.W`/`SC.W` (Reservierung setzen/prüfen) und `AMO…` (atomares
  Read-Modify-Write) als kleine Zustandsmaschine in der MEM-Stufe.
- **Zicsr + Traps:** CSRs wie `mstatus`, `mtvec`, `mepc`, `mcause`, `satp`. Eine Exception
  (illegaler Befehl, Misalign, Page-Fault, `ecall`) oder ein Interrupt (Timer/Software/
  Extern) springt kontrolliert in einen Handler und via `mret`/`sret` zurück. **Präzise**
  Exceptions: Der Kern bestimmt den genauen verursachenden Befehl – unverzichtbar für einen
  Kernel.
- **Sv32-MMU:** Eine virtuelle 32-Bit-Adresse wird über eine **zweistufige Seitentabelle**
  (per `satp` verankert) in eine physische übersetzt; ein **TLB** cached die letzten
  Übersetzungen. Erst das macht getrennte Adressräume und damit echtes Linux möglich.

## T3.3 – Mikroarchitektur: wie der Kern intern rechnet

Die ISA sagt *was*, die Mikroarchitektur *wie*. Der Pipeline-Kern verarbeitet Befehle wie
ein **Fließband** in fünf Stufen:

```mermaid
flowchart LR
  IF["IF – Instruction Fetch<br/>Befehl aus Speicher holen,<br/>pc+4, iTLB/Fetch-Übersetzung"]
  ID["ID – Decode<br/>Felder ziehen, Register lesen,<br/>Immediates bilden"]
  EX["EX – Execute<br/>ALU / Branch / MUL-Div /<br/>Adresse + dTLB-Übersetzung"]
  MEM["MEM – Memory<br/>Load/Store, AMO-FSM"]
  WB["WB – Write-Back<br/>Ergebnis ins Register"]
  IF --> ID --> EX --> MEM --> WB
```

Im Idealfall sind **fünf Befehle gleichzeitig** unterwegs (einer je Stufe) → ein Ergebnis
pro Takt. Die Tücken sind die **Hazards**:

- **Datenhazard:** Befehl B braucht ein Ergebnis, das A noch nicht zurückgeschrieben hat.
  Lösung entweder **Interlock** (B wartet, „Blase") oder **Forwarding** (das Ergebnis wird
  aus einer späteren Stufe direkt an die ALU vorgeleitet). Band 3/S15 misst und baut genau
  das – mit der ehrlichen Erkenntnis, dass Forwarding CPI senkt, aber Takt kostet.
- **Steuerhazard:** Ein genommener Sprung macht schon geholte Befehle ungültig → sie werden
  verworfen („Flush").
- **Mehrtakt-Einheiten:** `MUL/DIV` (Zustand `ex_stall`) und `AMO` (Zustand `mem_stall`)
  halten die Pipeline an, bis sie fertig sind.

Der **Multi-Cycle-Kern** verzichtet aufs Fließband: Eine Zustandsmaschine führt jeden Befehl
in mehreren klar getrennten Takten aus (Fetch → Decode → Execute → …). Das ist einfacher und
erreicht hier sogar einen höheren Spitzentakt, braucht aber mehr Takte pro Befehl.

Ein Detail, das für die NPU zählt: **Lade- und Speicherzugriffe** laufen über eine
vereinheitlichte **valid/ready**-Schnittstelle nach außen. Genau an dieser Schnittstelle
hängt später die NPU – für den Kern ist ein NPU-Register nur eine besondere Speicheradresse.

## T3.4 – Der SoC: was um den Kern herum sitzt

Ein nackter Kern kann nichts; er braucht Speicher und Peripherie. Das Ganze heißt **SoC**
(System-on-Chip). Unser SoC hängt alles an **einen** Speicherbus und entscheidet per
**Adressdekodierung**, welches Gerät gemeint ist:

| Adressbereich | Gerät | Zweck |
|---|---|---|
| `0x0000_0000 … BRAM-Ende` | Boot-BRAM | On-Chip-RAM: SBI/Boot-Firmware |
| `0x0200_0xxx / 0x0200_1xxx` | UART / UART2 | serielle Konsolen |
| `0x0200_4xxx` | SD-Karte | Massenspeicher (Kernel/Rootfs) |
| `0x0200_8xxx` | HDMI-Konsole + PS/2 | Bildschirm/Tastatur |
| `0x0200_9xxx` | Co-Prozessor | zweiter kleiner Kern (Mailbox) |
| `0x0200_Axxx … Dxxx` | WS2812 / 1-Wire / Quad / IR | Kleinperipherie |
| **`0x0200_Exxx`** | **INT8-NPU** | **unser Beschleuniger** ([T4](T4-npu-hardware.md)) |
| `0x0201_xxxx` | CLINT | Maschinen-Timer + Software-IRQ |
| `0x0C00_0000` | PLIC | externe Interrupts |
| `0x8000_0000 …` | SDRAM (8 MiB) | Linux-Arbeitsspeicher |

Zwei Dinge sind für das Verständnis zentral:

- **L1-Cache + SDRAM-Brücke.** Das 8-MiB-SDRAM im GW2AR ist langsam (~36 MHz) und liegt in
  einer **eigenen Taktdomäne**. Zwischen Kern (schnellerer Takt) und SDRAM sitzt ein
  Write-Through-**L1-Cache** und eine **CDC-Brücke** (Clock-Domain-Crossing), damit beide
  Welten sicher zusammenarbeiten (Band 3/S14).
- **Taktdomänen & PLL.** Aus dem einen 27-MHz-Quarz erzeugt eine **rPLL** den CPU-Takt (z. B.
  43,875 oder 48 MHz); das SDRAM läuft bei 36 MHz. Der CLINT-`mtime` tickt in der
  CPU-Domäne – darum muss der Device-Tree genau diese Frequenz als `timebase` kennen (eine
  der teuer gelernten Fallen).

Die NPU fügt sich in dieses Muster nahtlos ein: ein `is_npu`-Dekoder, eine Instanz, ein
Eintrag im Lese-Multiplexer – fertig. Genau so, wie wir sie in [T4](T4-npu-hardware.md)
anschließen.

## T3.5 – Wie das physisch gebaut wird: von Verilog zu Gattern

Jetzt der Teil, den man selten erklärt bekommt: **Wie wird aus Verilog echte Hardware?** Ein
FPGA (Field-Programmable Gate Array) ist ein Chip voller **konfigurierbarer** Bausteine, die
man per Bitstream verdrahtet. Im Gowin **GW2AR-LV18QN88C8/I7** (auf dem Tang Nano 20K) sind
das:

- **~20.736 LUT4** – „Look-Up-Tables" mit 4 Eingängen: jede kann eine *beliebige* logische
  Funktion von 4 Bits sein (eine 16-Einträge-Wahrheitstabelle). LUTs sind die Universal-
  Gatter des FPGA.
- **~15.552 DFF** – D-Flipflops: die 1-Bit-Speicher, die Register und Pipeline-Stufen bilden.
- **46 BSRAM-Blöcke** (~103 KiB) – kleine, schnelle On-Chip-RAMs (unser BRAM, Caches,
  die NPU-Scratchpads).
- **DSP-Blöcke** (`MULT9X9/18X18/36X36`, `ALU54D`) – fest verdrahtete, schnelle
  Multiplizierer. **Genau hier rechnet die NPU ihr Punktprodukt** – nicht in teuren LUTs.
- **rPLLs** für die Takterzeugung, plus das eingebettete 8-MiB-SDRAM.
- Dazu auf dem Board: der **BL616**-Debug-MCU (USB↔JTAG/UART) und der 27-MHz-Quarz.

Der Weg vom Text zum leuchtenden Board hat zwei parallele Stränge – **Logik** und
**Firmware** – die am Schluss zusammenkommen:

```mermaid
flowchart TB
  subgraph HW["Logik-Strang (die Hardware)"]
    V["Verilog (.v)<br/>Kern + SoC + NPU"]
    Y["yosys synth_gowin<br/>RTL → LUT4/DFF/BSRAM/DSP (Netzliste .json)"]
    N["nextpnr-himbaechel<br/>Place & Route auf echte Zellen<br/>(.cst = Pin-Zuordnung, Timing)"]
    G["gowin_pack<br/>→ Bitstream .fs"]
    V --> Y --> N --> G
  end
  subgraph FW["Firmware-Strang (die Software im BRAM)"]
    C["C / Assembler"]
    GCC["riscv-none-elf-gcc<br/>-march=rv32im…"]
    HEX["objcopy + bin2hex.py<br/>→ firmware.hex"]
    C --> GCC --> HEX
  end
  HEX -->|$readmemh initialisiert das BRAM| Y
  G --> L["openFPGALoader -b tangnano20k<br/>→ SRAM (flüchtig) oder SPI-Flash"]
  L --> BOARD["Tang Nano 20K läuft"]
```

- **Synthese (yosys):** übersetzt das Verilog-Verhalten in eine **Netzliste** aus
  konkreten FPGA-Primitiven – aus `a*b` wird ein DSP-Multiplizierer, aus einem Array ein
  BSRAM, aus Logik LUTs, aus Registern DFFs.
- **Place & Route (nextpnr):** sucht für jede Zelle einen **physischen Platz** im Chip und
  **verdrahtet** sie; die `.cst`-Datei nagelt Top-Signale an echte **Pins** (Takt, UART,
  LEDs). Hier fällt auch der **Fmax** an: der längste kombinatorische Pfad (die „kritische
  Pfad") bestimmt, wie schnell der Takt sein darf (Fmax = 1 / Pfadverzögerung).
- **gowin_pack:** gießt das Ergebnis in den **Bitstream** `.fs`.
- **Firmware parallel:** C/Assembler → `riscv-none-elf-gcc` → `.elf` → `objcopy` roh →
  `bin2hex.py` → `firmware.hex`. Dieses Hex initialisiert per `$readmemh` das Boot-BRAM
  schon zur Synthese – die CPU startet also mit fertiger Firmware im Speicher.
- **Flashen:** `openFPGALoader -b tangnano20k build.fs` (flüchtig ins SRAM) oder mit `-f`
  dauerhaft ins SPI-Flash. Danach läuft der selbstgebaute Rechner auf echtem Silizium.

> **Simulation vs. Synthese.** Entwickelt wird mit **iverilog** (`-g2012`) + Testbenches –
> das prüft die Funktion am PC in Sekunden, bevor die minutenlange Synthese läuft. Dieselben
> `.v`-Dateien gehen durch beide Wege; die Co-Simulation in [T5](T5-npu-treiber-cosim.md)
> nutzt genau das, um die NPU bit-genau gegen TensorFlow Lite zu prüfen.

## T3.6 – Und hier kommt die NPU herein

Damit ist die Bühne bereitet. Der Prozessor ist ein Linux-fähiger RV32IMA-Kern; der SoC
hängt Peripherie an einen Bus; die NPU ist – aus Sicht des Kerns – nur **ein weiteres
MMIO-Gerät bei `0x0200_E000`**, dessen Register man beschreibt und ausliest. Was in diesem
Gerät steckt (DSP-MAC, Requantisierung, Scratchpads) und warum es genau zur INT8-Mathematik
aus [T2](T2-tflite-int8-quantisierung.md) passt, baut das nächste Kapitel auf.

## T3.7 – Die Befehlsformate im Detail

RISC-V hat nur eine Handvoll fester 32-Bit-Formate. Weil `rd`, `rs1`, `rs2` immer an
denselben Bitstellen stehen, kann die Decode-Stufe sie ziehen, *bevor* feststeht, welcher
Befehl es überhaupt ist – das macht den Dekoder schnell und klein:

```
 31        25 24   20 19   15 14 12 11    7 6      0
 ┌──────────┬───────┬───────┬─────┬───────┬────────┐
 │  funct7  │  rs2  │  rs1  │ fn3 │  rd   │ opcode │  R-Typ  (add, sub, and, mul…)
 ├──────────┴───────┼───────┼─────┼───────┼────────┤
 │   imm[11:0]      │  rs1  │ fn3 │  rd   │ opcode │  I-Typ  (addi, lw, jalr…)
 ├──────────┬───────┼───────┼─────┼───────┼────────┤
 │ imm[11:5]│  rs2  │  rs1  │ fn3 │imm[4:0]│ opcode│  S-Typ  (sw, sh, sb)
 ├──────────┴───────┴───────┴─────┴───────┴────────┤
 │          imm[31:12]       │  rd   │ opcode       │  U-Typ  (lui, auipc)
 └───────────────────────────┴───────┴──────────────┘
```

B-Typ (Branches) und J-Typ (Jumps) sind Varianten mit zerstückelten Immediate-Bits – ein
Trick, der die Verdrahtung vereinfacht. Für die NPU zählt vor allem: `lw`/`sw` (I-/S-Typ)
sind die Befehle, mit denen der Kern die NPU-Register liest und schreibt.

## T3.8 – Traps und CSRs: wie der Kernel die Kontrolle bekommt

Jede Ausnahme (illegaler Befehl, Page-Fault, `ecall`) und jeder Interrupt läuft über denselben
Mechanismus:

```mermaid
flowchart LR
  RUN["Programm läuft (U/S-Mode)"] -->|Exception/IRQ| TRAP
  TRAP["Hardware:<br/>mepc←pc, mcause←Grund,<br/>Modus→M, pc←mtvec"] --> H["Handler (SBI/Kernel)"]
  H -->|mret / sret| RUN
```

Die beteiligten CSRs:

| CSR | Rolle |
|---|---|
| `mstatus`/`sstatus` | globale Interrupt-Freigabe, vorheriger Modus |
| `mtvec`/`stvec` | Adresse des Trap-Handlers |
| `mepc`/`sepc` | Rücksprung-PC (wo es weiterging) |
| `mcause`/`scause` | Warum der Trap? (Code) |
| `mtval`/`stval` | Zusatzinfo (z. B. fehlerhafte Adresse) |
| `satp` | Wurzel der Seitentabelle (MMU) |

Weil der Kern **präzise** Exceptions liefert (er kennt den genauen verursachenden Befehl),
kann der Kernel sauber aufsetzen – z. B. bei einem Page-Fault die fehlende Seite nachladen und
den Befehl wiederholen. Ohne präzise Exceptions gäbe es kein Linux.

## T3.9 – Sv32: eine Adressübersetzung Schritt für Schritt

Eine virtuelle 32-Bit-Adresse zerfällt in zwei 10-Bit-Indizes und einen 12-Bit-Offset:

```
 31      22 21     12 11        0
 │ VPN[1]  │ VPN[0] │  offset   │
   10 Bit    10 Bit   12 Bit (4 KiB Seite)
```

Der Walk (vereinfacht), ausgehend von `satp` (zeigt auf die Wurzel-Tabelle):

```
1. PTE1 = Speicher[ satp.ppn·4096 + VPN[1]·4 ]      // erste Ebene
   ist PTE1 ein "Blatt" (4-MiB-Superpage)? → fertig, physische Adresse zusammensetzen
2. sonst: PTE0 = Speicher[ PTE1.ppn·4096 + VPN[0]·4 ] // zweite Ebene
3. phys. Adresse = PTE0.ppn·4096 + offset
```

**Beispiel.** `satp.ppn=0x100`, virtuelle Adresse `0x0040_1234`:
```
VPN[1] = 0x001 (Bits 31..22),  VPN[0] = 0x001 (Bits 21..12),  offset = 0x234
PTE1  @ 0x100·4096 + 1·4 = 0x100004  → ppn=0x200, nicht Blatt
PTE0  @ 0x200·4096 + 1·4 = 0x200004  → ppn=0x345
phys  = 0x345·4096 + 0x234 = 0x0034_5234
```

Weil dieser Walk zwei Speicherzugriffe kostet, cacht der **TLB** die letzten Übersetzungen –
und genau dessen Verteilspeicher (`dtlb_tag`) war es, der mit NPU+Forwarding keinen Platz mehr
fand ([T4](T4-npu-hardware.md), T4.6).

## T3.10 – Pipeline-Hazards im Takt-Diagramm

Warum Forwarding nötig ist, zeigt ein Taktdiagramm. Ohne Forwarding muss `add` auf das
Ergebnis von `addi` warten (Interlock = Blasen „–"):

```
Takt:        1    2    3    4    5    6
addi x1,..   IF   ID   EX   MEM  WB
add  x2,x1.. .    IF   ID   –    –    EX   ...   (x1 erst nach WB lesbar → 2 Blasen)
```

Mit **EX-Forwarding** (Band 3/S15) reicht das ALU-Ergebnis direkt von EX nach EX:

```
Takt:        1    2    3    4    5
addi x1,..   IF   ID   EX   MEM  WB
add  x2,x1.. .    IF   ID   EX   ...     (x1 aus EX vorgeleitet → keine Blase)
```

Für Speicherzugriffe bleibt eine Blase (das Load-Ergebnis steht erst in MEM fest) – das ist
der „load-use hazard", den auch Forwarding nicht ganz wegbekommt. Die ehrliche Messung aus
Band 3: Forwarding senkt die Taktzahl um ~28 %, kostet aber Spitzentakt – ein Tausch, den das
Projekt bewusst zugunsten der CPI eingeht.

## T3.11 – Der Boot-Ablauf

Was passiert zwischen „Strom an" und „Linux-Prompt"?

```mermaid
flowchart TB
  P["FPGA lädt Bitstream<br/>(SRAM oder SPI-Flash)"] --> B["BRAM enthält Boot-Firmware<br/>($readmemh zur Synthese)"]
  B --> S["SBI/Startup (M-Mode)<br/>Stack, gp, Trap-Vektor setzen"]
  S --> L["Kernel von SD laden<br/>nach SDRAM @0x8000_0000"]
  L --> K["Kernel (S-Mode)<br/>MMU an, Treiber, init"]
  K --> U["User-Space (U-Mode)<br/>Shell, Programme, NPU via /dev/mem"]
```

Entscheidend: Die Boot-Firmware liegt schon **zur Synthese** per `$readmemh` im BRAM – die CPU
startet also nicht „leer", sondern mit lauffähigem Code. Für das NPU-Monitor-Board
([T6](T6-modell-aufs-board.md)) ist diese Firmware einfach `npu_mon.c`.

## T3.12 – Der Build-Befehl, vollständig

Zum Nachmachen – wie aus Quellen ein Board-Bitstream wird (am Beispiel des Monitor-Boards):

```bash
TC=~/oss-cad-suite/bin

# (A) Firmware bauen und ins BRAM-Hex wandeln
$TC/riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding \
    -nostdlib -nostartfiles -Wl,-T,link_board.ld start_main.S npu_mon.c -o npu_mon.elf
$TC/riscv-none-elf-objcopy -O binary npu_mon.elf npu_mon.bin
python3 ../01-minikernel/bin2hex.py npu_mon.bin firmware.hex

# (B) Synthese: Verilog → Netzliste
$TC/yosys -p "read_verilog -sv soc_npu_board.v rv32ima_mmu_core.v clint.v plic.v \
    uart_tx.v uart_rx.v npu_soc.v npu_mmio.v npu_mac.v npu_requant.v; \
    synth_gowin -top soc_npu_board -json soc_npu_board.json"

# (C) Place & Route: Netzliste → platzierte Zellen (mit Pin-Constraints)
$TC/nextpnr-himbaechel --json soc_npu_board.json --write pnr.json \
    --device GW2AR-LV18QN88C8/I7 --vopt family=GW2A-18C \
    --vopt cst=soc_core_board.cst

# (D) Bitstream packen
$TC/gowin_pack -d GW2A-18C -o soc_npu_board.fs pnr.json

# (E) Aufs Board
$TC/openFPGALoader -b tangnano20k soc_npu_board.fs
```

Fünf Werkzeuge, fünf klare Schritte – von Textdateien zu leuchtendem Silizium. Jeder Schritt
ist einzeln prüfbar (die Simulation mit `iverilog` prüft (A)+Logik, bevor (B)–(D) Minuten
brauchen).

> 🦣 **Die Lehre dieses Kapitels.** Ein Prozessor ist kein Mysterium: eine klar definierte
> **ISA** (der Vertrag), eine **Mikroarchitektur** (das Fließband oder die Zustandsmaschine,
> die den Vertrag erfüllt), ein **SoC** (Bus + Speicher + Peripherie) und eine **Toolchain**
> (yosys → nextpnr → gowin_pack), die aus Verilog echte LUTs, DFFs und DSP-Blöcke macht. Wer
> das verstanden hat, sieht die NPU sofort als das, was sie ist: ein weiteres, gut platziertes
> Zahnrad in genau dieser Maschine.
