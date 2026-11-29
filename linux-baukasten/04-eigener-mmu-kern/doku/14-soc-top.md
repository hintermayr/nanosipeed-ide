# Kapitel 14 – Der SoC-Top und die Bus-Fabric (M9a)

Alle Bausteine stehen: CPU, CLINT, PLIC, SDRAM-Controller, UART. Jetzt werden sie
zu einem **System-on-Chip (SoC)** verdrahtet – einem vollständigen Computer auf
einem Chip. Dateien: `soc_linux_top.v` / `soc_linux_top32.v` / `soc_core_board.v`
/ `soc_sdram_board.v`.

## 14.1 Was ist ein „SoC"?

Ein **System-on-Chip** vereint CPU **und** Peripherie **und** Speicher-Anbindung
auf einem Chip. Unser SoC-Top ist das Modul, das alle Teilmodule instanziiert und
über einen gemeinsamen **Bus** verbindet.

📐 **Diagramm – der SoC-Top (ASCII-Übersicht):**

```
        ┌────────────────────── SoC-Top ──────────────────────┐
        │                                                      │
        │    ┌────────┐                                        │
        │    │  CPU   │  mem_addr / mem_wdata / mem_wstrb →     │
        │    │(rv32ima│  ← mem_rdata / mem_ready               │
        │    │ +MMU)  │        │                               │
        │    └────────┘        │  Bus-Fabric (Adress-Dekoder)  │
        │                      ▼                               │
        │   ┌──────────┬──────────┬────────┬───────┬─────────┐ │
        │   │ Boot-RAM │  SDRAM   │  UART  │ CLINT │  PLIC   │ │
        │   │ (BRAM)   │(sdram32) │        │       │         │ │
        │   └──────────┴──────────┴────────┴───────┴─────────┘ │
        └──────────────────────────────────────────────────────┘
```

## 14.2 Die Bus-Fabric: wer antwortet auf welche Adresse?

Die CPU legt eine Adresse an – aber *wer* antwortet? Das entscheidet die
**Adress-Dekodierung**: Je nach Adressbereich wird der Zugriff an den richtigen
Baustein geleitet. Das ist die **Speicherkarte** aus [Kapitel 1](01-einleitung.md),
in Verilog gegossen:
```verilog
wire is_ram   = (mem_addr < BRAM_BYTES);         // Boot-RAM
wire is_sdram = (mem_addr[31] == 1'b1);          // 0x8000_0000.. → SDRAM
wire is_clint = (mem_addr[31:16] == 16'h0201);   // CLINT
wire is_plic  = (mem_addr[31:24] == 8'h0C);      // PLIC
wire is_utx   = (mem_addr == 32'h0200_0008);     // UART senden
// ... usw.
```
Jeder Baustein liefert seine Lesedaten und ein `ready`; die Fabric wählt das
passende aus und reicht es an die CPU zurück:
```verilog
assign mem_ready = sc_ready | sdram_ready;
assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata;
```

💡 **Warum einzelne Bit-Vergleiche statt großer `if`-Ketten?** Jeder Baustein belegt
einen Adressbereich, der sich an einem **oberen Bitmuster** erkennen lässt – Bit 31
für das SDRAM, die oberen 16 Bit `0x0201` für die CLINT, die oberen 8 Bit `0x0C` für
den PLIC. Ein Vergleich weniger oberer Bits ist in Hardware billig (ein paar
Gatter) und schnell, während ein voller 32-Bit-Vergleich teurer wäre. Die Bereiche
sind bewusst so gewählt, dass sie sich **nicht überlappen** – sonst würden zwei
Bausteine gleichzeitig `ready` melden und die `rdata`-Auswahl wäre mehrdeutig.

Das vollständige Blockdiagramm der Fabric, inklusive des Rückwegs über die
`ready`/`rdata`-Auswahl:

```mermaid
flowchart TB
  CPU["CPU · rv32ima plus MMU"] --> DEC["Bus-Fabric · Adress-Dekoder"]
  DEC -->|Adresse kleiner BRAM_BYTES| BRAM["Boot-RAM · BSRAM · ab 0x00000000"]
  DEC -->|0x02000008| UART["UART · senden und empfangen"]
  DEC -->|obere 16 Bit 0x0201| CLINT["CLINT · Timer und Software-IRQ"]
  DEC -->|obere 8 Bit 0x0C| PLIC["PLIC · externe IRQs"]
  DEC -->|Bit 31 gleich 1 · ab 0x80000000| ADP["SDRAM-Adapter · kleine FSM"]
  ADP --> SDR["SDRAM-Controller · sdram32 · 8 MB"]
  BRAM --> MUX["Auswahl · ready und rdata"]
  UART --> MUX
  CLINT --> MUX
  PLIC --> MUX
  SDR --> MUX
  MUX --> CPU
```

## 14.3 Die Adresskarte

Die Fabric setzt eine feste **Adresskarte** um. Jeder Bereich, sein erkennendes
Bitmuster und der zuständige Baustein:

| Adressbereich | Erkennung | Baustein | Antwortzeit |
|---------------|-----------|----------|-------------|
| `0x0000_0000 ..` | `mem_addr < BRAM_BYTES` | Boot-RAM (BRAM) | 1 Takt |
| `0x0200_0008` | exakte Adresse | UART senden | 1 Takt |
| `0x0200_000x` | UART-Bereich | UART Status/Empfang | 1 Takt |
| `0x0201_xxxx` | obere 16 Bit `0x0201` | CLINT | 1 Takt |
| `0x0C00_0000 ..` | obere 8 Bit `0x0C` | PLIC | 1 Takt |
| `0x8000_0000 ..` | Bit 31 = 1 | SDRAM (via Adapter) | viele Takte |

Diese Karte ist dieselbe, die auch die Firmware und später der Linux-Device-Tree
kennen müssen – Hardware und Software müssen sich hier buchstäblich Bit für Bit
einig sein. Steht im Device-Tree eine andere SDRAM-Basis als `0x8000_0000`, findet
Linux seinen Hauptspeicher nicht.

## 14.4 Einzeltakt- vs. Mehrtakt-Bausteine

Die Bausteine antworten unterschiedlich schnell:
- **Boot-RAM, UART, CLINT, PLIC**: in **einem Takt** (einfacher registrierter
  Zugriff).
- **SDRAM**: in **vielen Takten** (die Kommando-Choreografie aus [Kapitel 13](13-sdram.md)).

Darum gibt es für das SDRAM einen kleinen **Adapter**, der den mehrtaktigen
req/ready-Bus des Controllers auf den CPU-Bus übersetzt: Anfrage stellen, auf
`ready` warten, Daten übernehmen, der CPU `mem_ready` melden. Eine kleine FSM mit
den Zuständen `A_IDLE → A_REQ → A_RESP → A_LOW`.

```mermaid
flowchart LR
  AIDLE["A_IDLE · wartet auf CPU-Zugriff ins SDRAM"] -->|is_sdram und Zugriff| AREQ["A_REQ · req an Controller · wartet auf ready"]
  AREQ -->|controller ready| ARESP["A_RESP · rdata uebernehmen · mem_ready an CPU"]
  ARESP --> ALOW["A_LOW · req auf 0 · armed vorbereiten"]
  ALOW --> AIDLE
```

Dieser Adapter ist der Grund, warum die CPU nichts von der SDRAM-Komplexität merkt:
Für sie sieht ein SDRAM-Zugriff aus wie jeder andere Buszugriff, nur dass `mem_ready`
eben ein paar Takte später kommt. Das `A_LOW`-Zustand zieht `req` bewusst kurz auf 0
– das ist die Gegenseite des `armed`-Flags aus Kapitel 13, damit der Controller den
nächsten Zugriff als neue Anfrage erkennt.

## 14.5 Die BSRAM-Falle – das Boot-RAM richtig bauen

Das Boot-RAM hält die Firmware. Es muss auf **Block-RAM (BSRAM)** abgebildet werden,
nicht auf verteiltes LUT-RAM – sonst passt das Design nicht ([Kapitel 2](02-fpga-grundlagen.md)).

⚠️ **Falle (real, zentral).** Entscheidend ist, *wie* man das RAM in Verilog
schreibt. Steht der Lesezugriff *bedingt* und vermischt mit anderer Logik im großen
Bus-Block, erkennt die Synthese kein sauberes RAM und baut es aus LUTs → das Design
sprang auf **149 %** Auslastung (passte nicht). Die Lösung: Das RAM in einen
**eigenen** Always-Block legen, mit einem **bedingungslosen, registrierten
Leseport** – jeder Takt liest, egal was:
```verilog
reg [31:0] bram_do;
always @(posedge clk) begin
    if (ram_we) begin /* byte-genaues Schreiben */ end
    bram_do <= bram[widx];      // bedingungslos, jeden Takt → BSRAM-Inferenz
end
```
Danach fiel es auf **27 %** Auslastung und **8 BSRAM-Blöcke**. Eine kleine
Umstellung im Stil, riesige Wirkung in der Hardware – eine der lehrreichsten
Episoden des Projekts.

Der Grund dahinter: Ein FPGA-BSRAM-Block hat einen **getakteten** Leseport, dessen
Adresse jeden Takt übernommen wird. Die Synthese bildet ein Verilog-RAM nur dann auf
BSRAM ab, wenn der Lesecode genau diesem Muster folgt – ein bedingungsloses
`bram_do <= bram[widx];` in einem eigenen Block. Jedes `if` davor oder jede
Vermischung mit anderer Logik zerstört das Muster, und die Synthese weicht auf
LUT-RAM aus, das pro Bit viele Gatter kostet.

## 14.6 Zwei Board-Varianten

Es gibt zwei „fertige" SoC-Tops fürs Board:
- **`soc_core_board.v`** – der Kern **ohne** externes SDRAM (Boot-RAM, UART, CLINT,
  PLIC, LEDs). Der erste Hardware-Beweis: der eigene Prozessor läuft, redet über
  UART, blinkt LEDs.
- **`soc_sdram_board.v`** – der vollständige SoC **mit** SDRAM und PLL. Hier hängt
  der 32-Bit-SDRAM-Controller am eingebetteten Die.

Beide haben einen **Power-On-Reset** eingebaut: ein kleiner Zähler hält die CPU
nach dem Einschalten (bzw. bis die PLL eingerastet ist) kurz im Reset, dann startet
sie sauber.

## 14.7 Verifikation: End-zu-End in Simulation

Der SoC-Top wird als Ganzes getestet (`sim_m9.sh`, `sim_m9b2.sh`): Eine Boot-
Firmware prüft in einem Durchlauf **UART-Konsole**, **SDRAM-Zugriffe** (Vollwort
und byte-genau) und **Timer-Interrupt** – alles über die echte Bus-Fabric. Die
UART-Ausgabe wird dabei über einen simulierten **seriellen Pin** dekodiert (echter
End-zu-End-Pfad CPU → UART → Leitung → Empfänger). Ergebnis: **11/11**.

🔧 **Praxis:**
```bash
./sim_m9.sh      # SoC-Top (16-Bit-SDRAM-Weg)   → PASS 11/11
./sim_m9b2.sh    # SoC-Top (32-Bit-SDRAM nativ) → PASS 11/11
```

## 14.8 Vom SoC zum Bitstream

Der SoC-Top ist das `-top`-Modul für die Synthese ([Kapitel 4](04-toolchain.md)).
Die Build-Skripte (`build_board.sh`, `build_sdram_board.sh`) fahren den kompletten
Flow: Firmware bauen → `firmware.hex` → yosys → nextpnr → gowin_pack → `.fs`. Die
Auslastungszahlen (z. B. LUT4 28 %, BSRAM 8/46, fmax 38 MHz) bestätigen: Es passt
und erfüllt das Timing bei 27 MHz.

Dass `fmax` (38 MHz) über dem Zieltakt (27 MHz) liegt, ist die entscheidende Aussage:
Das Design hält sein Timing mit Reserve, der kritische Pfad ist kurz genug. Läge
`fmax` unter 27 MHz, würde das Board zwar programmiert, aber unzuverlässig oder gar
nicht laufen – die Zahlen sind also kein Schmuck, sondern das Gütesiegel des Builds.

## 14.9 Zusammenfassung

- Der **SoC-Top** verdrahtet CPU + Peripherie + Speicher über eine **Bus-Fabric**.
- Die **Adress-Dekodierung** leitet jeden Zugriff per oberem Bitmuster an den
  richtigen Baustein (die **Adresskarte** in Verilog, nicht überlappend).
- Einzeltakt-Bausteine antworten sofort; das **SDRAM** bekommt einen **Adapter**
  (kleine FSM `A_IDLE → A_REQ → A_RESP → A_LOW`) für den mehrtaktigen Zugriff.
- Die **BSRAM-Falle**: das Boot-RAM mit **bedingungslosem registriertem Leseport**
  bauen – 149 % → 27 %.
- Zwei Board-Varianten (**ohne**/**mit** SDRAM), beide mit Power-On-Reset.
- End-zu-End verifiziert (**11/11**), dann als Bitstream aufs Board; `fmax` 38 MHz
  über 27 MHz Ziel.

Damit ist die **Hardware** komplett. In Teil III wechseln wir zur **Software**: Wie
programmiert man diesen nackten Kern?

---

*Weiter mit [Kapitel 15 – Bare-Metal-Programmierung des Kerns](15-bare-metal.md).*
