# Kapitel 7 – RV32I: der Basiskern (Meilenstein M1)

Jetzt bauen wir den ersten echten Prozessor: einen **RV32I-Kern**, der die
Basis-Integer-Befehle ausführt. Datei: `rv32i_core.v`. Alles Spätere (M, A, CSRs,
MMU) baut darauf auf.

## 7.1 Das Ziel von M1

Ein Kern, der ein echtes Programm korrekt ausführt – nachgewiesen, indem er **denselben** Mini-Kernel ausführt wie ein erprobter Referenzprozessor (PicoRV32) und
**dieselbe** Ausgabe erzeugt. Das ist der differenzielle Test: Stimmt die Ausgabe
Byte für Byte, arbeitet unser Kern korrekt.

## 7.2 Architekturentscheidung: Mehrzyklen

Wie in [Kapitel 5](05-prozessor-grundlagen.md) erklärt, ist unser Kern
**mehrzyklig**: Ein Befehl durchläuft mehrere Zustände (Takte). Das ist einfacher
und sicherer als eine Pipeline. Der Kern spricht den **PicoRV32-Speicherbus**
(`mem_valid/mem_ready/…`), damit wir ihn direkt gegen PicoRV32 austauschen und
vergleichen können.

## 7.3 Die Zustandsmaschine

Das Herz ist eine FSM. Die wichtigsten Zustände (später kommen für M/A/MMU weitere
hinzu):

```
   S_FETCH  → Befehl anfordern (mem_valid=1, addr=PC)
   S_FWAIT  → auf mem_ready warten, Befehl in 'ir' übernehmen
   S_EXEC   → dekodieren + ausführen (ALU, Register schreiben, PC setzen)
   S_LWAIT  → bei Lade-Befehlen: auf Daten warten
   S_SWAIT  → bei Speicher-Befehlen: auf Quittung warten
```

📐 **Diagramm – die M1-FSM:**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: mem_valid
    S_FWAIT --> S_EXEC: mem_ready (ir geladen)
    S_EXEC --> S_FETCH: Rechen-/Sprungbefehl
    S_EXEC --> S_LWAIT: Ladebefehl (LW/LB/...)
    S_EXEC --> S_SWAIT: Speicherbefehl (SW/SB/...)
    S_LWAIT --> S_FETCH: Daten da
    S_SWAIT --> S_FETCH: quittiert
```

Diese fünf Zustände sind der Kern des M1-Automaten; in späteren Meilensteinen kommen
weitere hinzu (`S_DIV` für die Division, `S_AMO_LD`/`S_AMO_ST`/`S_SC_ST` für Atomics,
`S_TR_L1W`/`S_TR_L2W`/`S_TR_AD` für den MMU-Seitenlauf) – zusammen die **12 Zustände**
aus dem Kapitel KS. Wichtig ist das Grundmuster, das schon hier sichtbar ist: **Jeder
Pfad endet wieder in `S_FETCH`**, und vor jedem neuen Befehl steht garantiert ein
frischer Holen-Zyklus. So kann der Automat nie „steckenbleiben".

### 7.3.1 Der Datenpfad unseres Kerns

Der mehrzyklige Aufbau bedeutet: Es gibt nur **einen** Satz Hardware (ein ALU, eine
Registerdatei, einen Busanschluss), und die FSM schaltet ihn in jedem Takt auf eine
andere Aufgabe. Das Steuerwerk ist also der „Dirigent", der entscheidet, welche Kante
des Datenpfads gerade aktiv ist. Das folgende Bild zeigt denselben Datenpfad wie in
Kapitel 5, aber mit der FSM explizit als Taktgeber darübergelegt:

📐 **Diagramm – Datenpfad und Steuerwerk des M1-Kerns:**

```mermaid
flowchart LR
    FSM["Steuerwerk · FSM · Takt und Freigaben"] -->|steuert| PC["PC"]
    PC -->|Adresse in S_FETCH| BUS["Speicherbus · mem_valid bis mem_ready"]
    BUS -->|Befehl in S_FWAIT| IR["IR · Befehlsregister"]
    IR --> DEC["Dekoder · Felder und Immediates"]
    DEC -->|rs1 rs2| RF["Registerfile · 32 x 32"]
    RF --> ALU["ALU · ADD SUB AND OR SLT Shift"]
    DEC -->|Immediate| ALU
    ALU -->|Ergebnis in S_EXEC| RF
    ALU -->|neuer PC bei Sprung| PC
    DEC -->|Load oder Store| BUS
    BUS -->|Lesedaten in S_LWAIT| RF
    FSM -->|startet Zugriff| BUS
```

## 7.4 FETCH – den Befehl holen

Im Zustand `S_FETCH` legt die CPU den PC als Adresse an und fordert einen Zugriff
an:
```verilog
S_FETCH: begin
    mem_addr  <= pc;
    mem_wstrb <= 4'b0;     // 0 = Lesen
    mem_valid <= 1'b1;
    mem_instr <= 1'b1;     // "das ist ein Befehlsabruf"
    state     <= S_FWAIT;
end
```
In `S_FWAIT` wartet sie, bis `mem_ready` kommt, und übernimmt den Befehl:
```verilog
S_FWAIT: if (mem_ready) begin
    ir        <= mem_rdata;   // der 32-Bit-Befehl
    mem_valid <= 1'b0;
    state     <= S_EXEC;
end
```

## 7.5 DECODE – den Befehl zerlegen

Das Dekodieren ist reine Bit-Auswahl (siehe [Kapitel 6](06-riscv-isa.md)):
```verilog
wire [6:0] opcode = ir[6:0];
wire [4:0] rd     = ir[11:7];
wire [2:0] funct3 = ir[14:12];
wire [4:0] rs1    = ir[19:15];
wire [4:0] rs2    = ir[24:20];
wire [6:0] funct7 = ir[31:25];
```
Dazu werden die **Immediate-Werte** je nach Format zusammengesetzt (I/S/B/U/J).
Beispiel I-Format (vorzeichenerweitert auf 32 Bit):
```verilog
wire [31:0] imm_i = {{20{ir[31]}}, ir[31:20]};
```
`{20{ir[31]}}` wiederholt das Vorzeichenbit 20-mal – so wird aus 12 Bit eine
korrekte vorzeichenbehaftete 32-Bit-Zahl.

Das Schöne an RISC-V ist, dass die **Positionen** von `rd`, `rs1`, `rs2`, `funct3`
und `opcode` in *allen* Formaten gleich liegen. Der Dekoder muss sie also nie „suchen"
– er schneidet immer dieselben Bits heraus, und nur die **Immediate-Bildung** hängt
vom Format ab (I, S, B, U, J). Das folgende Bild zeigt, wie ein 32-Bit-Befehl im IR in
seine Felder zerfällt und wie daraus der eine Immediate-Wert entsteht:

📐 **Diagramm – Verarbeitung der Befehlsfelder:**

```mermaid
flowchart LR
    IR["IR · 32 Bit Befehl"] -->|Bit 6 bis 0| OP["opcode · Befehlsklasse"]
    IR -->|Bit 11 bis 7| RD["rd · Zielregister"]
    IR -->|Bit 14 bis 12| F3["funct3 · Unterart"]
    IR -->|Bit 19 bis 15| RS1["rs1 · Quelle 1"]
    IR -->|Bit 24 bis 20| RS2["rs2 · Quelle 2"]
    IR -->|Bit 31 bis 25| F7["funct7 · ALU-Variante"]
    IR -->|je nach Format| IMM["Immediate-Bildung · I S B U J · vorzeichenerweitert"]
    OP --> STEUER["Steuerung · welche Operation welche Quelle"]
    F3 --> STEUER
    F7 --> STEUER
```

💡 **Hintergrund – warum nicht alle Felder immer gültig sind.** Ein `ADDI` hat kein
`rs2`, ein `LUI` weder `rs2` noch `funct3`/`funct7`. Der Dekoder schneidet die Felder
trotzdem *bedingungslos* heraus – sie werden eben nur dort benutzt, wo der `opcode` es
vorsieht. Das ist typisch für Hardware: Es ist billiger, immer alles zu dekodieren und
hinterher das Unbrauchbare zu ignorieren, als selektiv zu arbeiten.

## 7.6 Die Registerdatei

```verilog
reg [31:0] regs [0:31];
wire [31:0] x_rs1 = regs[rs1];
wire [31:0] x_rs2 = regs[rs2];
```
Beim Schreiben wird `x0` geschützt (bleibt 0):
```verilog
if (rd != 5'd0) regs[rd] <= ergebnis;
```

## 7.7 EXECUTE – ausführen

In `S_EXEC` wird je nach `opcode` gehandelt. Vier Beispiele:

**Rechnen mit Konstante (ADDI etc., opcode 0010011):**
```verilog
case (funct3)
  3'b000: ergebnis = x_rs1 + imm_i;              // ADDI
  3'b111: ergebnis = x_rs1 & imm_i;              // ANDI
  3'b110: ergebnis = x_rs1 | imm_i;              // ORI
  // ... Schieben, Vergleichen ...
endcase
regs[rd] <= ergebnis;
pc <= pc + 4;
```

**Rechnen Register-Register (ADD/SUB/… , opcode 0110011):** Hier kommt der zweite
Operand aus `rs2` statt aus dem Immediate, und `funct7` unterscheidet Varianten (z. B.
`ADD` vs. `SUB`, `SRL` vs. `SRA`). Ein kommentierter Ausschnitt der ALU zeigt das
Zusammenspiel von `funct3` (Grundoperation) und `funct7` (Variante):

```verilog
// op_b ist bei Register-Register x_rs2, bei ADDI/... der Immediate-Wert.
// bit30 = ir[30] trennt ADD/SUB und SRL/SRA (steckt in funct7).
case (funct3)
  3'b000: ergebnis = bit30 ? (x_rs1 - op_b)        // SUB  (nur bei R-Typ)
                            : (x_rs1 + op_b);       // ADD / ADDI
  3'b001: ergebnis = x_rs1 << op_b[4:0];           // SLL  / SLLI (nur 5 Bit Schub)
  3'b010: ergebnis = ($signed(x_rs1) < $signed(op_b)) ? 1 : 0; // SLT  (vorzeichenbehaftet)
  3'b011: ergebnis = (x_rs1 < op_b) ? 1 : 0;       // SLTU (vorzeichenlos)
  3'b100: ergebnis = x_rs1 ^ op_b;                 // XOR / XORI
  3'b101: ergebnis = bit30 ? ($signed(x_rs1) >>> op_b[4:0]) // SRA (arithmetisch)
                           : (x_rs1 >> op_b[4:0]); // SRL (logisch)
  3'b110: ergebnis = x_rs1 | op_b;                 // OR  / ORI
  3'b111: ergebnis = x_rs1 & op_b;                 // AND / ANDI
endcase
```

Zwei Details lohnen den Blick: Erstens begrenzt `op_b[4:0]` den Schiebebetrag auf
0–31 – mehr ergibt bei einem 32-Bit-Wort keinen Sinn, und die RISC-V-Spezifikation
schreibt genau diese fünf Bit vor. Zweitens erzwingt `$signed(...)` bei `SLT` und
`SRA` die **vorzeichenbehaftete** Interpretation; ohne diesen Cast würde Verilog
vorzeichenlos rechnen und z. B. `-1 < 0` falsch beantworten. Genau dieselbe `case`-
Logik dient I-Typ (`ADDI` & Co.) und R-Typ – nur die Quelle `op_b` und die beiden
`funct7`-Varianten unterscheiden sie.

**Bedingter Sprung (BEQ etc., opcode 1100011):**
```verilog
if (bedingung_erfüllt) pc <= pc + imm_b;   // springen
else                   pc <= pc + 4;       // normal weiter
```

**Laden (LW etc., opcode 0000011):** Adresse berechnen, Zugriff starten, in
`S_LWAIT` die Daten übernehmen (und bei LB/LH passend vorzeichenerweitern).

**Speichern (SW etc., opcode 0100011):** Adresse + Daten + Byte-Maske anlegen,
Zugriff starten, in `S_SWAIT` die Quittung abwarten.

💡 **Hintergrund – die Byte-Maske (`mem_wstrb`).** Beim Speichern eines einzelnen
Bytes (`SB`) soll nur *ein* von vier Bytes im 32-Bit-Wort geschrieben werden.
`mem_wstrb` ist eine 4-Bit-Maske: Bit *i* = „schreibe Byte *i*". Für `SW` ist sie
`1111`, für `SB` z. B. `0001`. Diese Maske begleitet uns bis zum SDRAM-Controller,
der sie in „DQM"-Signale übersetzt ([Kapitel 13](13-sdram.md)).

## 7.8 Der Reset

Beim Reset (aktiv-low `resetn=0`) wird alles in einen definierten Anfangszustand
gebracht:
```verilog
if (!resetn) begin
    pc    <= 32'd0;        // Programm startet bei Adresse 0
    state <= S_FETCH;
    // Register auf 0 ...
end
```
So beginnt die CPU nach dem Einschalten garantiert bei Adresse 0 im Fetch.

## 7.9 Verifikation: differenziell gegen PicoRV32

Der Test (`tb_rv32i.v`): Lade denselben Mini-Kernel (`firmware.hex`) in unseren
Kern *und* mental in PicoRV32, lass beide laufen, vergleiche die UART-Ausgabe. Der
Mini-Kernel ist ein kleines kooperatives Multitasking-Programm, das `[A]`, `[B]`,
`[C]` verschachtelt ausgibt. Erzeugt unser Kern **exakt** dieselbe Zeichenfolge wie
PicoRV32, führt er alle vorkommenden RV32I-Befehle korrekt aus.

🔧 **Praxis – M1 nachstellen:**
```bash
iverilog -g2012 -o tb tb_rv32i.v rv32i_core.v && vvp tb
# erwartet: [A]/[B]/[C]-Multitasking, identisch zu PicoRV32
```

## 7.10 Eine typische Falle: Laufzeit-Multiplikation ohne M

Der Mini-Kernel für M1 darf **keine** Multiplikation/Division zur Laufzeit nutzen –
denn M1 hat die M-Extension noch nicht, und ohne Standardbibliothek gibt es auch
keine Software-Emulation (`__mulsi3` & Co.). Darum wurde der Mini-Kernel so
geschrieben, dass er Dezimalzahlen per Zehnerpotenz-Subtraktion ausgibt und Modulo
durch „Hochzählen mit Umbruch" ersetzt. Das ist typisch Bare-Metal: Man muss sich
bewusst sein, was die Hardware *nicht* kann.

## 7.11 Zusammenfassung

- M1 ist ein **mehrzykliger RV32I-Kern** (`rv32i_core.v`) mit PicoRV32-Speicherbus.
- Kern-FSM: **FETCH → FWAIT → EXEC (→ LWAIT/SWAIT) → FETCH**.
- **Decode** ist nur Bit-Auswahl; **Immediates** werden vorzeichenrichtig
  zusammengesetzt; `x0` bleibt 0.
- **EXECUTE** behandelt Rechnen, Sprünge, Laden/Speichern; `mem_wstrb` ist die
  Byte-Maske.
- Verifiziert **differenziell gegen PicoRV32** (identische Mini-Kernel-Ausgabe).
- Bare-Metal-Falle: ohne M-Extension keine Laufzeit-Multiplikation.

M1 ist das Fundament. Im nächsten Kapitel geben wir dem Kern das Rechnen mit
Multiplikation und Division – die **M-Extension**.

---

*Weiter mit [Kapitel 8 – Die M-Extension (M2)](08-m-extension.md).*
