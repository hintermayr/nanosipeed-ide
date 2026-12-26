# Kapitel 6 – Die RISC-V-Architektur im Detail

Jetzt wird es konkret: Welche Befehle versteht unser Prozessor? Das legt die
**RISC-V-Befehlssatzarchitektur (ISA)** fest. Dieses Kapitel ist die Referenz, auf
die sich alle Baustein-Kapitel von Teil II berufen.

## 6.1 Was „RISC" bedeutet und warum RISC-V offen ist

**RISC** = *Reduced Instruction Set Computer*: wenige, einfache, gleichförmige
Befehle, statt vieler komplexer. Das macht die Hardware klein und schnell – ideal
für ein Eigenbau-Projekt. **RISC-V** (sprich „risk-five") ist eine *offene* RISC-
Architektur: frei verwendbar, modular, ohne Lizenzgebühren. Deshalb dürfen wir
überhaupt legal und kostenlos einen RISC-V-Prozessor bauen.

## 6.2 Modularer Aufbau: Basis + Erweiterungen

RISC-V besteht aus einer **Basis** plus optionalen **Erweiterungen**. Man nennt
die Kombination z. B. „RV32IMA":

- `RV32` – 32-Bit-Register und -Adressen.
- `I` – **Basis-Integer-Befehle** (die Pflicht).
- `M` – Multiplikation/Division.
- `A` – Atomics (atomare Speicheroperationen).
- `Zicsr` – Control-and-Status-Register-Befehle.
- (`C` – Compressed; **haben wir bewusst nicht**.)

Unser Kern ist **RV32IMA + Zicsr** und – mit MMU/Privilegien – vollständig
Linux-fähig. Jede Erweiterung ist ein eigener Meilenstein (M1=I, M2=M, M3=A,
M4=Zicsr/Privileg).

## 6.3 Die Register (Wiederholung mit ABI-Namen)

32 Register à 32 Bit. `x0` ist fest 0. Die ABI-Namen (Konvention der Software):

| Register | ABI | Rolle |
|----------|-----|-------|
| x0 | zero | immer 0 |
| x1 | ra | Rücksprungadresse |
| x2 | sp | Stapelzeiger |
| x5–x7 | t0–t2 | temporär |
| x8–x9 | s0–s1 | gesichert (callee-saved) |
| x10–x17 | a0–a7 | Argumente/Rückgabe |
| x18–x27 | s2–s11 | gesichert |
| x28–x31 | t3–t6 | temporär |

💡 **Hintergrund – warum das für uns zählt.** Die ABI ist reine Software-
Konvention, aber sie taucht überall in unserer Firmware auf. Beispiel: Beim
Sprung in den Linux-Kernel übergeben wir in `a0` die Hart-ID und in `a1` den
Zeiger auf den Device-Tree – das ist die festgelegte Boot-Konvention.

## 6.4 Befehlsformate: alles 32 Bit breit

Ein großer Vorteil von RV32I (ohne C): **jeder Befehl ist genau 32 Bit breit**.
Das macht das Holen (Fetch) und Dekodieren einfach. Es gibt sechs Grundformate,
die sich nur darin unterscheiden, wo Register-Nummern und Konstanten („Immediate")
im 32-Bit-Wort stehen:

```
   31        25 24   20 19   15 14 12 11    7 6      0
  ┌───────────┬───────┬───────┬─────┬────────┬────────┐
R │  funct7   │  rs2  │  rs1  │ fn3 │   rd   │ opcode │  Register-Register (ADD…)
  ├───────────┴───────┼───────┼─────┼────────┼────────┤
I │   imm[11:0]       │  rs1  │ fn3 │   rd   │ opcode │  Immediate (ADDI, LW, JALR)
  ├───────────┬───────┼───────┼─────┼────────┼────────┤
S │ imm[11:5] │  rs2  │  rs1  │ fn3 │imm[4:0]│ opcode │  Store (SW…)
  ├───────────┴───────┴───────┴─────┴────────┼────────┤
U │           imm[31:12]                     │   rd   │ opcode │  (LUI, AUIPC)
  └──────────────────────────────────────────┴────────┘
     (B-Format wie S, J-Format wie U – nur andere imm-Verteilung für Sprünge)
```

- `opcode` (7 Bit) – die grobe Befehlsklasse.
- `fn3`/`funct3` (3 Bit) und `funct7` (7 Bit) – die Feinunterscheidung.
- `rd` – Zielregister; `rs1`, `rs2` – Quellregister.
- `imm` – eine im Befehl eingebettete Konstante (unterschiedlich zusammengesetzt).

In Verilog zerlegt man einen Befehl `ir` einfach durch Bit-Auswahl:
```verilog
wire [6:0] opcode = ir[6:0];
wire [4:0] rd     = ir[11:7];
wire [2:0] funct3 = ir[14:12];
wire [4:0] rs1    = ir[19:15];
wire [4:0] rs2    = ir[24:20];
wire [6:0] funct7 = ir[31:25];
```
Das ist das **Decode**. Mehr ist es im Kern nicht.

## 6.5 Die wichtigsten Befehle (RV32I)

Eine Auswahl – die vollständige Liste steht in [Anhang A](A-befehlsreferenz.md):

**Rechnen (Register-Register, R-Format):**
`ADD, SUB, AND, OR, XOR, SLL` (Shift-Left), `SRL/SRA` (Shift-Right),
`SLT` (Set-Less-Than, Vergleich).

**Rechnen mit Konstante (I-Format):**
`ADDI, ANDI, ORI, XORI, SLLI, SRLI, SLTI`.

**Speicher:**
- Laden (I-Format): `LW` (Wort), `LH/LHU` (Halbwort), `LB/LBU` (Byte).
- Speichern (S-Format): `SW, SH, SB`.

**Konstanten in Register:**
- `LUI` (Load Upper Immediate) – lädt die oberen 20 Bit.
- `AUIPC` (Add Upper Immediate to PC) – für PC-relative Adressen.

**Sprünge:**
- `JAL/JALR` – Funktionsaufruf (springt, merkt Rücksprungadresse in `rd`).
- `BEQ, BNE, BLT, BGE, BLTU, BGEU` – bedingte Sprünge (Vergleich + springen).

**System:**
- `ECALL` – ruft die nächsthöhere Ebene (z. B. Kernel oder SBI). Das ist der
  „Systemaufruf".
- `EBREAK` – Haltepunkt (für Debugger).

## 6.6 Die Erweiterungen in Kürze

- **M (Kapitel 8):** `MUL, MULH, DIV, DIVU, REM, REMU` – Multiplikation (auch der
  hohen Hälfte) und Division/Rest, mit/ohne Vorzeichen.
- **A (Kapitel 9):** `LR.W/SC.W` (Load-Reserved/Store-Conditional, für Sperren)
  und `AMO*` (atomare Lese-Ändere-Schreibe-Operationen: swap, add, and, or, min,
  max …). Wichtig für Mehrkern/Betriebssysteme.
- **Zicsr (Kapitel 10):** `CSRRW, CSRRS, CSRRC` – Lesen/Schreiben der
  Control-and-Status-Register.

## 6.7 Die CSRs: Steuerung und Status

Neben den 32 normalen Registern gibt es **Control-and-Status-Register (CSRs)** –
Sonderregister für Systemsteuerung. Jedes hat eine 12-Bit-Adresse. Die für uns
wichtigsten:

| CSR | Zweck |
|-----|-------|
| `mstatus`/`sstatus` | globaler Status (Interrupts an/aus, Privileg) |
| `mtvec`/`stvec` | Adresse des Trap-Handlers |
| `mepc`/`sepc` | wo ein Trap unterbrochen hat (Rücksprung) |
| `mcause`/`scause` | *warum* ein Trap passierte |
| `mie`/`mip` | Interrupt-Freigabe/-Status |
| `satp` | MMU-Steuerung (Seitentabellen-Wurzel) |
| `mtval`/`stval` | Zusatzinfo zum Trap (z. B. die Fehladresse) |
| `time`,`cycle`,`instret` | Zähler (Zeit, Takte, Befehle) |

CSRs sind das Nervensystem für Traps, Privilegien und MMU – Teil II, Kapitel 10/11
behandelt sie ausführlich.

## 6.8 Privileg-Ebenen

RISC-V kennt drei Privileg-Ebenen, von niedrig nach hoch:

```
   U (User)        ← Nutzerprogramme, am wenigsten Rechte
   S (Supervisor)  ← das Betriebssystem (Linux-Kernel)
   M (Machine)     ← die Firmware (unsere SBI), volle Kontrolle
```

Der Prozessor merkt sich die aktuelle Ebene. Bestimmte Befehle/CSRs sind nur in
höheren Ebenen erlaubt. Wechsel passieren kontrolliert: nach *oben* per `ECALL`
oder Trap, nach *unten* per `mret`/`sret`. Das ist die Grundlage von Schutz und
Betriebssystemen (Kapitel 10).

## 6.9 Warum „ohne C" für uns wichtig ist

Die C-Erweiterung erlaubt **16-Bit-Befehle** (gemischt mit 32-Bit). Das spart
Platz, verkompliziert aber das Fetch/Decode enorm (Befehle können an ungeraden
Halbwort-Grenzen liegen). Unser Kern dekodiert **nur 32-Bit-Befehle**. Folge: Auch
die *Software* (inkl. Linux-Kernel) muss **ohne C** übersetzt werden, sonst gäbe es
„illegal instruction"-Fehler. Das zieht sich bis in die Kernel-Konfiguration
([Kapitel 19](19-kernel-bauen.md)) – eine der kniffligsten Fallen des Projekts.

## 6.10 `misa` – der Prozessor stellt sich vor

Es gibt ein CSR namens `misa`, in dem der Prozessor *meldet*, welche Erweiterungen
er hat. Unser Kern meldet dort `RV32IMASU` (Basis I, plus M, A, Supervisor-Modus
S, User-Modus U). Linux liest das aus, um zu wissen, womit es arbeiten kann. Dass
unser `misa` korrekt die Supervisor- und User-Ebene meldet, war eine Voraussetzung
dafür, dass Linux überhaupt startet.

## 6.11 Zusammenfassung

- RISC-V ist eine **offene, modulare RISC-Architektur**: Basis `I` plus
  Erweiterungen (`M, A, Zicsr, C …`). Wir bauen **RV32IMA + Zicsr**, ohne `C`.
- **32 Register** (`x0`=0) mit ABI-Rollen; alle Befehle sind **32 Bit breit** in
  einem von sechs Formaten – das macht Decode einfach (nur Bit-Auswahl).
- Es gibt Rechen-, Speicher-, Sprung- und System-Befehle; `ECALL` ist der
  Systemaufruf.
- **CSRs** steuern Traps, Interrupts, Privilegien und MMU.
- Drei **Privileg-Ebenen** M/S/U sind die Basis für Betriebssysteme.
- **„Ohne C"** ist eine durchgängige Design-Entscheidung – bis in den Kernel-Bau.

Damit ist das Fundament gelegt. In **Teil II** bauen wir den Prozessor nun
wirklich – beginnend mit dem RV32I-Basiskern.

---

*Weiter mit [Kapitel 7 – RV32I: der Basiskern (M1)](07-rv32i-kern.md).*
