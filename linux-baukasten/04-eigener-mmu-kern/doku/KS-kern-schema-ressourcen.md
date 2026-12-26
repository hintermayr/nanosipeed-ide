# KS – Schematische Übersicht des Kerns und FPGA-Ressourcen

Dieses Kapitel fasst den fertigen Prozessor **auf einen Blick** zusammen: ein
Blockschaltbild der inneren Bausteine, das Steuerwerk als Zustandsautomat und
schließlich die Frage „Was kostet das Ganze auf dem FPGA?" – der echte
Ressourcen-Report aus nextpnr.

Der Kern ist `rv32ima_mmu_core.v`: ein selbst geschriebener **RV32IMA + Zicsr +
Priv + Sv32**-Prozessor. Ein einziger getakteter Automat arbeitet jeden Befehl ab;
es gibt keine Pipeline und (bewusst) keine TLB – jeder Zugriff durchläuft bei
aktiver MMU den vollen Seitenlauf. Das ist langsam, aber beweisbar korrekt.

---

## KS.1 Blockschaltbild

Die inneren Einheiten und ihr Zusammenspiel mit dem geteilten Speicherbus:

```mermaid
flowchart TB
    subgraph CORE["rv32ima_mmu_core · RV32IMA Zicsr Priv Sv32"]
        direction TB
        PC["PC und IR · Befehlszeiger"]
        DEC["Dekoder · opcode f3 f7 · Immediates"]
        RF["Registerfile · 32 x 32 Bit"]
        ALU["ALU · RV32I Basis"]
        MD["Mul-Div-Einheit · M-Erweiterung"]
        AMO["Atomic-Einheit · AMO und LR-SC"]
        CSR["CSR-Datei · mstatus mtvec mepc satp stvec ..."]
        TRAP["Trap- und Privileg-Logik · M S U · medeleg mideleg"]
        MMU["Sv32-MMU · 2-Ebenen-Walker · 4KB und 4MB · A-D-Bits · Rechte RWX U"]
        FSM["Steuerwerk · FSM mit 12 Zustaenden"]
    end
    PC --> DEC
    DEC --> RF
    RF --> ALU
    RF --> MD
    RF --> AMO
    ALU --> RF
    MD --> RF
    AMO --> RF
    DEC --> CSR
    CSR --> TRAP
    FSM --> MMU
    MMU --> BUS
    FSM --> BUS
    TRAP --> PC
    IRQ["Interrupt-Leitungen · irq_timer irq_soft irq_ext"] --> TRAP
    BUS["Speicherbus · mem_valid mem_instr mem_addr mem_wdata mem_wstrb · mem_ready mem_rdata"]
    BUS --> BRAM["Boot-BRAM · 16 KiB · ab 0x0"]
    BUS --> SDRAM["SDRAM · 8 MiB · ab 0x80000000"]
    BUS --> CLINT["CLINT · mtime mtimecmp msip"]
    BUS --> PLIC["PLIC · externe IRQ-Quellen"]
    BUS --> UART["UART · TX und RX"]
    BUS --> SD["SD-Karte · SPI"]
    CLINT --> IRQ
    PLIC --> IRQ
```

**Wie man das Bild liest:**

- **Oben der Datenpfad.** `PC/IR` holt den nächsten Befehl, der **Dekoder** zerlegt
  ihn, das **Registerfile** liefert die Operanden an **ALU**, **Mul-Div** oder
  **Atomic-Einheit**; das Ergebnis geht ins Registerfile zurück.
- **Rechts die Kontrolle.** Die **CSR-Datei** hält alle Status-/Steuerregister, die
  **Trap- und Privileg-Logik** entscheidet über Ausnahmen, Interrupts, Delegation
  (`medeleg`/`mideleg`) und den Wechsel zwischen M-, S- und U-Modus – und setzt dabei
  den `PC` auf den Trap-Vektor.
- **Die MMU in der Mitte.** Ist `satp.MODE=1` und der Hart unter M-Mode, übersetzt der
  **Sv32-Walker** jede virtuelle Adresse über zwei Seitentabellen-Ebenen, prüft die
  Rechte (R/W/X/U, SUM/MXR) und schreibt A/D-Bits zurück – genau der Pfad, den Linux
  nutzt.
- **Ein einziger Speicherbus.** Alles – Befehle, Daten, Seitentabellen-Zugriffe der
  MMU – läuft über **dieselbe** Schnittstelle `mem_valid/…/mem_ready`. Dahinter hängen
  per Adressdekodierung BRAM, SDRAM, CLINT, PLIC, UART und die SD-Karte. **CLINT**
  (Timer/Software) und **PLIC** (extern) speisen die Interrupt-Leitungen zurück in die
  Trap-Logik.

---

## KS.2 Das Steuerwerk als Zustandsautomat

Der Kern ist ein Moore-Automat mit **12 Zuständen**. Ein Befehl durchläuft Holen →
Ausführen und – je nach Typ – zusätzliche Warte- oder Übersetzungszustände. Bei
aktivem Paging schiebt sich vor jeden Speicherzugriff der **Seitenlauf** (`TR_*`).

```mermaid
flowchart LR
    FETCH["S_FETCH · Befehl holen"]
    FWAIT["S_FWAIT · auf Befehl warten"]
    EXEC["S_EXEC · dekodieren und ausfuehren"]
    LWAIT["S_LWAIT · Load-Daten warten"]
    SWAIT["S_SWAIT · Store abschliessen"]
    DIV["S_DIV · Division iterieren"]
    AMOLD["S_AMO_LD · Atomic laden"]
    AMOST["S_AMO_ST · Atomic zurueckschreiben"]
    SCST["S_SC_ST · Store-Conditional"]
    L1["S_TR_L1W · PTE Ebene 1 lesen"]
    L2["S_TR_L2W · PTE Ebene 2 lesen"]
    AD["S_TR_AD · A-D-Bits setzen"]

    FETCH -->|Paging aus| FWAIT
    FETCH -->|Paging an · Walk| L1
    FWAIT -->|mem_ready| EXEC
    EXEC -->|ALU Branch CSR| FETCH
    EXEC -->|Load direkt| LWAIT
    EXEC -->|Store direkt| SWAIT
    EXEC -->|Div oder Rem| DIV
    EXEC -->|AMO direkt| AMOLD
    EXEC -->|SC direkt| SCST
    EXEC -->|Zugriff mit Paging| L1
    LWAIT -->|mem_ready| FETCH
    SWAIT -->|mem_ready| FETCH
    DIV -->|fertig| FETCH
    AMOLD -->|geladen| AMOST
    AMOST -->|mem_ready| FETCH
    SCST -->|mem_ready| FETCH
    L1 -->|Zeiger| L2
    L1 -->|Megaseite| AD
    L2 -->|Blattseite| AD
    AD -->|uebersetzt · Zugriff ausfuehren| FETCH
```

**Warum das wichtig für die Stabilität ist:** Jeder Pfad endet garantiert wieder in
`S_FETCH` oder wartet auf `mem_ready`, das der Bus immer liefert (notfalls erzwingt ein
Hardware-Timeout im SDRAM-Adapter den Abschluss). Es gibt **keinen** Zustand, aus dem
der Automat logisch nicht mehr herauskommt – genau das haben die Simulationen aus
Kapitel SIM/S3 für alle kombinierten Linux-Pfade (Atomics unter Paging, Timer-IRQ im
S-Mode, SDRAM-Dauerlast) **grün** bestätigt.

---

## KS.3 FPGA-Ressourcen des Gesamt-SoC

Die folgenden Zahlen sind der **echte Place-and-Route-Report** von nextpnr für das
Board-Design `soc_sdram_sd_board` (Kern + Boot-BRAM + SDRAM-Controller + CLINT/PLIC +
UART + SD-Controller) auf dem **GW2AR-LV18QN88C8/I7** (GW2A-18C) des Tang Nano 20K.

| Ressource | Typ | Verbraucht | Verfügbar | Ausgelastet | Frei |
|---|---|---:|---:|---:|---:|
| **LUT4** | Logik-Lookup-Tables | 6 667 | 20 736 | 32 % | 14 069 |
| **DFF** | Flipflops / Register | 2 192 | 15 552 | 14 % | 13 360 |
| **ALU** | Carry-/Arithmetik-Zellen | 1 198 | 15 552 | 7 % | 14 354 |
| **BSRAM** | Block-RAM (je 18 Kbit) | 10 | 46 | 21 % | 36 |
| **RAM16SDP4** | verteiltes SSRAM | 34 | 648 | 5 % | 614 |
| **MULT36X36** | DSP-Multiplizierer | 1 | 12 | 8 % | 11 |
| **IOB** | I/O-Pins | 36 | 384 | 9 % | 348 |
| **rPLL** | Takt-PLL | 1 | 2 | 50 % | 1 |
| **BUFG** | globale Taktnetze | 1 | 24 | 4 % | 23 |

**Taktung (Timing-Report):**

| Taktdomäne | Erreichte Fmax | Bewertung |
|---|---:|---|
| `soc.clk` (System) | 50,88 MHz | schließt Timing bis ~51 MHz |
| `clk27` (Eingangstakt) | 527 MHz | unkritisch |

**Interpretation:**

- **Logik:** Nur rund ein Drittel der LUTs und ein Siebtel der Register sind belegt –
  es bleiben etwa **14 000 LUTs** und **13 000 Register** frei. Für Erweiterungen wie
  einen Instruktions-/Daten-Cache, zusätzliche Peripherie oder eine Debug-Einheit ist
  reichlich Platz.
- **Block-RAM:** 10 von 46 Blöcken – im Kern die 16-KiB-Boot-BRAM. **36 Blöcke
  (~648 Kbit) frei**, etwa für Caches oder FIFOs.
- **DSP:** Nur 1 von 12 Multiplizierern (der Hardware-Multiplier der M-Erweiterung) –
  nahezu alles frei.
- **PLL:** 1 von 2 belegt – eine **zweite Taktdomäne** ließe sich noch aufbauen.
- **Timing:** `soc.clk` erreicht ~51 MHz; der SoC läuft darunter stabil, der
  27-MHz-Eingang ist mit 527 MHz weit außerhalb jeder Gefahr.

**Fazit:** Das Design füllt den GW2AR-18 erst zu etwa **einem Drittel (Logik)** bzw.
**einem Fünftel (Block-RAM)**. Der Prozessor ist also nicht nur funktional stabil,
sondern lässt auch genug Fläche für die nächsten Ausbaustufen.

> Die Zahlen reproduzierst du jederzeit: `./build_sd_linux.sh` baut Synthese + PnR und
> druckt den Utilization-Block; oder `nextpnr-himbaechel --json sd_linux.json …` allein
> über die vorhandene Netzliste.
