# Kapitel 14 – Der SoC-Top und die Bus-Fabric (M9a)

Alle Bausteine stehen: CPU, CLINT, PLIC, SDRAM-Controller, UART. Jetzt werden sie
zu einem **System-on-Chip (SoC)** verdrahtet – einem vollständigen Computer auf
einem Chip. Dateien: `soc_linux_top.v` / `soc_linux_top32.v` / `soc_core_board.v`
/ `soc_sdram_board.v`.

## 14.1 Was ist ein „SoC"?

Ein **System-on-Chip** vereint CPU **und** Peripherie **und** Speicher-Anbindung
auf einem Chip. Unser SoC-Top ist das Modul, das alle Teilmodule instanziiert und
über einen gemeinsamen **Bus** verbindet.

📐 **Diagramm – der SoC-Top:**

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

## 14.3 Einzeltakt- vs. Mehrtakt-Bausteine

Die Bausteine antworten unterschiedlich schnell:
- **Boot-RAM, UART, CLINT, PLIC**: in **einem Takt** (einfacher registrierter
  Zugriff).
- **SDRAM**: in **vielen Takten** (die Kommando-Choreografie aus [Kapitel 13](13-sdram.md)).

Darum gibt es für das SDRAM einen kleinen **Adapter**, der den mehrtaktigen
req/ready-Bus des Controllers auf den CPU-Bus übersetzt: Anfrage stellen, auf
`ready` warten, Daten übernehmen, der CPU `mem_ready` melden. Eine kleine FSM mit
den Zuständen `A_IDLE → A_REQ → A_RESP → A_LOW`.

## 14.4 Die BSRAM-Falle – das Boot-RAM richtig bauen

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

## 14.5 Zwei Board-Varianten

Es gibt zwei „fertige" SoC-Tops fürs Board:
- **`soc_core_board.v`** – der Kern **ohne** externes SDRAM (Boot-RAM, UART, CLINT,
  PLIC, LEDs). Der erste Hardware-Beweis: der eigene Prozessor läuft, redet über
  UART, blinkt LEDs.
- **`soc_sdram_board.v`** – der vollständige SoC **mit** SDRAM und PLL. Hier hängt
  der 32-Bit-SDRAM-Controller am eingebetteten Die.

Beide haben einen **Power-On-Reset** eingebaut: ein kleiner Zähler hält die CPU
nach dem Einschalten (bzw. bis die PLL eingerastet ist) kurz im Reset, dann startet
sie sauber.

## 14.6 Verifikation: End-zu-End in Simulation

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

## 14.7 Vom SoC zum Bitstream

Der SoC-Top ist das `-top`-Modul für die Synthese ([Kapitel 4](04-toolchain.md)).
Die Build-Skripte (`build_board.sh`, `build_sdram_board.sh`) fahren den kompletten
Flow: Firmware bauen → `firmware.hex` → yosys → nextpnr → gowin_pack → `.fs`. Die
Auslastungszahlen (z. B. LUT4 28 %, BSRAM 8/46, fmax 38 MHz) bestätigen: Es passt
und erfüllt das Timing bei 27 MHz.

## 14.8 Zusammenfassung

- Der **SoC-Top** verdrahtet CPU + Peripherie + Speicher über eine **Bus-Fabric**.
- Die **Adress-Dekodierung** leitet jeden Zugriff an den richtigen Baustein
  (Speicherkarte in Verilog).
- Einzeltakt-Bausteine antworten sofort; das **SDRAM** bekommt einen **Adapter**
  (kleine FSM) für den mehrtaktigen Zugriff.
- Die **BSRAM-Falle**: das Boot-RAM mit **bedingungslosem registriertem Leseport**
  bauen – 149 % → 27 %.
- Zwei Board-Varianten (**ohne**/**mit** SDRAM), beide mit Power-On-Reset.
- End-zu-End verifiziert (**11/11**), dann als Bitstream aufs Board.

Damit ist die **Hardware** komplett. In Teil III wechseln wir zur **Software**: Wie
programmiert man diesen nackten Kern?

---

*Weiter mit [Kapitel 15 – Bare-Metal-Programmierung des Kerns](15-bare-metal.md).*
