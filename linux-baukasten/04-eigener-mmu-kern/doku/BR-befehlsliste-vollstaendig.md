# BR – Vollständige Befehlsliste mit Encoding und genauer Wirkung

## 1. Einleitung

Dieses Kapitel beschreibt **jeden** Maschinenbefehl, den der selbstgebaute Kern
`rv32ima_mmu_core.v` dekodiert und ausführt – mit Encoding (Opcode, funct3,
funct7 bzw. funct5/funct12), genauer Wirkung als Pseudocode-Formel und den
Besonderheiten, die dieser Kern tatsächlich umsetzt.

Der Kern ist ein **RV32IMA**-Prozessor mit Zicsr und privilegierter Architektur:

- **RV32I** – 32-Bit-Basisbefehlssatz (Integer).
- **M** – Multiplikation und Division (`MUL`, `DIV`, …).
- **A** – atomare Speicheroperationen (`LR`/`SC`, `AMO…`).
- **Zicsr** – Lesen/Schreiben von Control-and-Status-Registern.
- **Privilegierte Architektur** – drei Privilegstufen **M** (Machine),
  **S** (Supervisor) und **U** (User), Trap-Behandlung und Delegation.
- **Sv32-MMU** – Adressübersetzung über zweistufige Seitentabellen (`satp`).

Das MISA-Register meldet genau diesen Umfang:
**MISA = 0x40141101** (RV32, Erweiterungen A, I, M – kein C, kein F/D).
Es gibt **keine** Compressed-Extension (C) und **keine** Gleitkomma-Einheit
(F/D). Alle Befehle sind daher exakt 32 Bit (4 Byte) breit, und der PC schreitet
in Schritten von 4 fort, sofern kein Sprung erfolgt.

> Hinweis zu den Tabellen: Vergleichsrichtungen werden in Tabellenzellen in
> Worten umschrieben ("signed kleiner als", "unsigned kleiner-gleich"), damit
> die Markdown-Darstellung robust bleibt. In Fließtext wird gelegentlich auch
> die mathematische Schreibweise verwendet.

---

## 2. Registermodell und ABI-Namen

Der Kern besitzt **32 Allzweckregister** `x0` … `x31`, jedes **32 Bit** breit.
`x0` ist fest verdrahtet auf den Wert **0**: Lesen liefert immer 0, Schreiben
wird verworfen. Der **Programmzähler (PC)** ist ein eigenes, separates Register
und nicht Teil der `x`-Datei.

Jedes Register hat zusätzlich einen **ABI-Namen** (Application Binary
Interface), den Assembler und Compiler verwenden:

| Register | ABI-Name | Rolle (Aufrufkonvention) | Beim Aufruf erhalten? |
|----------|----------|--------------------------|------------------------|
| x0  | zero      | konstante 0 (nicht beschreibbar)       | – |
| x1  | ra        | Rücksprungadresse (return address)     | nein (caller-saved) |
| x2  | sp        | Stapelzeiger (stack pointer)           | ja (callee-saved) |
| x3  | gp        | globaler Zeiger (global pointer)       | – (unveränderlich) |
| x4  | tp        | Thread-Zeiger (thread pointer)         | – (unveränderlich) |
| x5  | t0        | temporär / alternativer Link-Reg.      | nein (caller-saved) |
| x6  | t1        | temporär                               | nein (caller-saved) |
| x7  | t2        | temporär                               | nein (caller-saved) |
| x8  | s0 / fp   | gesichert / Frame-Zeiger               | ja (callee-saved) |
| x9  | s1        | gesichert                              | ja (callee-saved) |
| x10 | a0        | Argument 0 / Rückgabewert 0            | nein (caller-saved) |
| x11 | a1        | Argument 1 / Rückgabewert 1            | nein (caller-saved) |
| x12 | a2        | Argument 2                             | nein (caller-saved) |
| x13 | a3        | Argument 3                             | nein (caller-saved) |
| x14 | a4        | Argument 4                             | nein (caller-saved) |
| x15 | a5        | Argument 5                             | nein (caller-saved) |
| x16 | a6        | Argument 6                             | nein (caller-saved) |
| x17 | a7        | Argument 7 / Syscall-Nummer            | nein (caller-saved) |
| x18 | s2        | gesichert                              | ja (callee-saved) |
| x19 | s3        | gesichert                              | ja (callee-saved) |
| x20 | s4        | gesichert                              | ja (callee-saved) |
| x21 | s5        | gesichert                              | ja (callee-saved) |
| x22 | s6        | gesichert                              | ja (callee-saved) |
| x23 | s7        | gesichert                              | ja (callee-saved) |
| x24 | s8        | gesichert                              | ja (callee-saved) |
| x25 | s9        | gesichert                              | ja (callee-saved) |
| x26 | s10       | gesichert                              | ja (callee-saved) |
| x27 | s11       | gesichert                              | ja (callee-saved) |
| x28 | t3        | temporär                               | nein (caller-saved) |
| x29 | t4        | temporär                               | nein (caller-saved) |
| x30 | t5        | temporär                               | nein (caller-saved) |
| x31 | t6        | temporär                               | nein (caller-saved) |
| –   | pc        | Programmzähler (separates Register)    | – |

Die Spalte "Beim Aufruf erhalten?" ist eine Software-Konvention (nicht von der
Hardware erzwungen): *callee-saved* Register muss eine aufgerufene Funktion
unverändert zurückgeben, *caller-saved* darf sie überschreiben.

---

## 3. Befehlsformate

Alle Befehle sind 32 Bit breit. Das **Immediate** (der eingebettete Konstant­wert)
wird je nach Format aus verschiedenen Bits zusammengesetzt und – außer bei den
U-Formaten in anderer Weise – vorzeichenerweitert. Die Vorzeichenerweiterung
kopiert stets das oberste Immediate-Bit (aus `ir[31]`) in alle höheren Bits.

Gemeinsame Felder (soweit im Format vorhanden):

| Feld     | Bits       | Bedeutung                                   |
|----------|------------|----------------------------------------------|
| opcode   | ir[6:0]    | Grundklasse des Befehls                      |
| rd       | ir[11:7]   | Zielregister                                 |
| funct3   | ir[14:12]  | Feinunterscheidung                           |
| rs1      | ir[19:15]  | erstes Quellregister                         |
| rs2      | ir[24:20]  | zweites Quellregister                        |
| funct7   | ir[31:25]  | weitere Feinunterscheidung (R-Format)        |

### 3.1 R-Format (Register-Register)

Felder: `opcode[6:0] | rd[11:7] | funct3[14:12] | rs1[19:15] | rs2[24:20] | funct7[31:25]`.
Kein Immediate. Zwei Quellregister, ein Zielregister. Verwendet von OP,
der M-Erweiterung und (mit Sonderdeutung von rs2/funct7) der A-Erweiterung.

### 3.2 I-Format (Immediate / Load / JALR / System)

Felder: `opcode[6:0] | rd[11:7] | funct3[14:12] | rs1[19:15] | imm[31:20]`.
Das 12-Bit-Immediate liegt vollständig in `ir[31:20]`:

```
imm_i = Vorzeichenerweiterung( ir[31:20] )        // 12 Bit, Bit 11 = ir[31]
```

### 3.3 S-Format (Store)

Felder: `opcode[6:0] | imm[4:0]=ir[11:7] | funct3[14:12] | rs1[19:15] | rs2[24:20] | imm[11:5]=ir[31:25]`.
Das Immediate ist auf zwei Felder verteilt:

```
imm_s = Vorzeichenerweiterung( ir[31:25] , ir[11:7] )   // { ir[31:25], ir[11:7] }, Bit 11 = ir[31]
```

### 3.4 B-Format (Branch)

Wie S-Format, aber das Immediate adressiert relativ zum PC und ist immer gerade
(Bit 0 ist implizit 0):

```
imm_b = Vorzeichenerweiterung( { ir[31], ir[7], ir[30:25], ir[11:8], 0 } )
```

Das Bit `ir[7]` liefert hier Bit 11, `ir[31]` das Vorzeichen (Bit 12).

### 3.5 U-Format (Upper Immediate)

Felder: `opcode[6:0] | rd[11:7] | imm[31:12]=ir[31:12]`.
Das 20-Bit-Feld bildet die **oberen** Bits; die unteren 12 Bit sind 0:

```
imm_u = { ir[31:12], 12'b0 }        // keine Vorzeichenerweiterung nötig, Bits 11:0 = 0
```

### 3.6 J-Format (Jump)

PC-relativer Sprung mit großem, geradem Immediate:

```
imm_j = Vorzeichenerweiterung( { ir[31], ir[19:12], ir[20], ir[30:21], 0 } )
```

`ir[31]` ist das Vorzeichen (Bit 20), Bit 0 ist implizit 0.

---

## 4. Befehlsgruppen

In den Wirkungsformeln bezeichnet `rs1`/`rs2` den **Inhalt** des jeweiligen
Registers, `rd` das Zielregister, `pc` den aktuellen Befehlszähler, `M[a]` den
Speicher an Adresse `a`, und `imm_x` das wie in Abschnitt 3 gebildete Immediate.

### 4.1 RV32I – U-Format (LUI, AUIPC)

| Mnemonik             | Format | opcode   | Wirkung                | Hinweise |
|----------------------|--------|----------|------------------------|----------|
| `lui rd, imm`        | U      | 0110111  | `rd = imm_u`           | lädt Konstante in obere 20 Bit; untere 12 Bit = 0 |
| `auipc rd, imm`      | U      | 0010111  | `rd = pc + imm_u`      | adressiert PC-relativ; Basis für Adress-/Konstantenaufbau zusammen mit ADDI |

### 4.2 RV32I – Sprünge (JAL, JALR)

| Mnemonik                 | Format | opcode / funct3 | Wirkung                                       | Hinweise |
|--------------------------|--------|------------------|-----------------------------------------------|----------|
| `jal rd, offset`         | J      | 1101111          | `rd = pc + 4; pc = pc + imm_j`                | Unterprogrammaufruf; `rd = ra` üblich, `jal zero, …` = reiner Sprung |
| `jalr rd, rs1, offset`   | I      | 1100111 / 000    | `rd = pc + 4; pc = (rs1 + imm_i) & ~1`        | niedrigstes Adressbit wird gelöscht; `ret` = `jalr zero, ra, 0` |

### 4.3 RV32I – Verzweigungen (Branches)

opcode = **1100011** (B-Format). Ziel ist `pc + imm_b`, falls die Bedingung
wahr ist, sonst `pc + 4`.

| Mnemonik                | funct3 | Bedingung (dann Sprung)      | Vergleich |
|-------------------------|--------|-------------------------------|-----------|
| `beq rs1, rs2, offset`  | 000    | `rs1 == rs2`                  | gleich |
| `bne rs1, rs2, offset`  | 001    | `rs1 != rs2`                  | ungleich |
| `blt rs1, rs2, offset`  | 100    | `rs1` signed kleiner `rs2`    | vorzeichenbehaftet |
| `bge rs1, rs2, offset`  | 101    | `rs1` signed größer-gleich `rs2` | vorzeichenbehaftet |
| `bltu rs1, rs2, offset` | 110    | `rs1` unsigned kleiner `rs2`  | vorzeichenlos |
| `bgeu rs1, rs2, offset` | 111    | `rs1` unsigned größer-gleich `rs2` | vorzeichenlos |

### 4.4 RV32I – Lade-Befehle (Loads)

opcode = **0000011** (I-Format). Adresse = `rs1 + imm_i`. `LB`/`LH` erweitern
das geladene Byte/Halbwort vorzeichenbehaftet auf 32 Bit, `LBU`/`LHU`
null-(vorzeichenlos-)erweitert.

| Mnemonik              | funct3 | Wirkung                                            | Breite / Erweiterung |
|-----------------------|--------|----------------------------------------------------|----------------------|
| `lb rd, off(rs1)`     | 000    | `rd = sext8( M[rs1 + imm_i] )`                     | 1 Byte, vorzeichen |
| `lh rd, off(rs1)`     | 001    | `rd = sext16( M[rs1 + imm_i] )`                    | 2 Byte, vorzeichen |
| `lw rd, off(rs1)`     | 010    | `rd = M[rs1 + imm_i]`                              | 4 Byte |
| `lbu rd, off(rs1)`    | 100    | `rd = zext8( M[rs1 + imm_i] )`                     | 1 Byte, null |
| `lhu rd, off(rs1)`    | 101    | `rd = zext16( M[rs1 + imm_i] )`                    | 2 Byte, null |

### 4.5 RV32I – Speicher-Befehle (Stores)

opcode = **0100011** (S-Format). Adresse = `rs1 + imm_s`. Gespeichert werden die
niederwertigen Bytes von `rs2`.

| Mnemonik              | funct3 | Wirkung                                | Breite |
|-----------------------|--------|-----------------------------------------|--------|
| `sb rs2, off(rs1)`    | 000    | `M[rs1 + imm_s] = rs2[7:0]`             | 1 Byte |
| `sh rs2, off(rs1)`    | 001    | `M[rs1 + imm_s] = rs2[15:0]`            | 2 Byte |
| `sw rs2, off(rs1)`    | 010    | `M[rs1 + imm_s] = rs2[31:0]`            | 4 Byte |

### 4.6 RV32I – OP-IMM (Register mit Immediate)

opcode = **0010011** (I-Format). Die Schiebebefehle nutzen `funct7` zur
Unterscheidung und `shamt = imm[4:0]` als Schiebeweite.

| Mnemonik               | funct3 | funct7    | Wirkung                                   | Hinweise |
|------------------------|--------|-----------|-------------------------------------------|----------|
| `addi rd, rs1, imm`    | 000    | –         | `rd = rs1 + imm_i`                        | `mv rd,rs1` = `addi rd,rs1,0`; `nop` = `addi x0,x0,0` |
| `slti rd, rs1, imm`    | 010    | –         | `rd = (rs1 signed kleiner imm_i) ? 1 : 0` | vorzeichenbehaftet |
| `sltiu rd, rs1, imm`   | 011    | –         | `rd = (rs1 unsigned kleiner imm_i) ? 1 : 0` | imm_i wird vor Vergleich vorzeichenerweitert, dann unsigned verglichen |
| `xori rd, rs1, imm`    | 100    | –         | `rd = rs1 ^ imm_i`                        | `not rd,rs1` = `xori rd,rs1,-1` |
| `ori rd, rs1, imm`     | 110    | –         | `rd = rs1 | imm_i`                        | |
| `andi rd, rs1, imm`    | 111    | –         | `rd = rs1 & imm_i`                        | |
| `slli rd, rs1, shamt`  | 001    | 0000000   | `rd = rs1 << shamt`                       | shamt = imm[4:0] (0..31) |
| `srli rd, rs1, shamt`  | 101    | 0000000   | `rd = rs1 >> shamt` (logisch)             | füllt mit 0 |
| `srai rd, rs1, shamt`  | 101    | 0100000   | `rd = rs1 >>> shamt` (arithmetisch)       | füllt mit Vorzeichenbit |

### 4.7 RV32I – OP (Register-Register)

opcode = **0110011** (R-Format), `funct7 = 0000000` bzw. `0100000`.

| Mnemonik               | funct3 | funct7    | Wirkung                                   | Hinweise |
|------------------------|--------|-----------|-------------------------------------------|----------|
| `add rd, rs1, rs2`     | 000    | 0000000   | `rd = rs1 + rs2`                          | Überlauf wird ignoriert (modulo 2^32) |
| `sub rd, rs1, rs2`     | 000    | 0100000   | `rd = rs1 - rs2`                          | |
| `sll rd, rs1, rs2`     | 001    | 0000000   | `rd = rs1 << rs2[4:0]`                     | nur untere 5 Bit von rs2 |
| `slt rd, rs1, rs2`     | 010    | 0000000   | `rd = (rs1 signed kleiner rs2) ? 1 : 0`   | vorzeichenbehaftet |
| `sltu rd, rs1, rs2`    | 011    | 0000000   | `rd = (rs1 unsigned kleiner rs2) ? 1 : 0` | vorzeichenlos; `snez rd,rs2` = `sltu rd,x0,rs2` |
| `xor rd, rs1, rs2`     | 100    | 0000000   | `rd = rs1 ^ rs2`                          | |
| `srl rd, rs1, rs2`     | 101    | 0000000   | `rd = rs1 >> rs2[4:0]` (logisch)          | |
| `sra rd, rs1, rs2`     | 101    | 0100000   | `rd = rs1 >>> rs2[4:0]` (arithmetisch)    | |
| `or rd, rs1, rs2`      | 110    | 0000000   | `rd = rs1 | rs2`                          | |
| `and rd, rs1, rs2`     | 111    | 0000000   | `rd = rs1 & rs2`                          | |

### 4.8 RV32I – FENCE / FENCE.I

opcode = **0001111**.

| Mnemonik    | funct3 | Wirkung im Kern | Hinweise |
|-------------|--------|-----------------|----------|
| `fence`     | 000    | **wirkungslos (NOP)** | der Kern hat keine Caches und keine Pipeline-Umordnung, daher ist keine explizite Ordnung nötig; alle Speicherzugriffe sind bereits streng geordnet |
| `fence.i`   | 001    | **wirkungslos (NOP)** | es gibt keinen separaten Instruction-Cache; nach selbstmodifizierendem Code ist kein Synchronisieren erforderlich |

Beide Befehle werden dekodiert, verändern aber keinen Zustand außer dem
PC-Fortschritt (`pc = pc + 4`). Sie sind damit architektonisch gültig, aber im
konkreten Kern funktional leer.

---

### 4.9 M-Erweiterung (Multiplikation und Division)

opcode = **0110011** (R-Format), `funct7 = 0000001`. Alle Ergebnisse sind 32 Bit.

| Mnemonik               | funct3 | Wirkung                                          | Hinweise |
|------------------------|--------|--------------------------------------------------|----------|
| `mul rd, rs1, rs2`     | 000    | `rd = (rs1 * rs2)[31:0]`                          | untere 32 Bit des Produkts (Vorzeichen irrelevant für untere Hälfte) |
| `mulh rd, rs1, rs2`    | 001    | `rd = (rs1 * rs2)[63:32]`, signed × signed       | obere 32 Bit |
| `mulhsu rd, rs1, rs2`  | 010    | `rd = (rs1 * rs2)[63:32]`, signed × unsigned      | rs1 vorzeichenbehaftet, rs2 vorzeichenlos |
| `mulhu rd, rs1, rs2`   | 011    | `rd = (rs1 * rs2)[63:32]`, unsigned × unsigned    | obere 32 Bit |
| `div rd, rs1, rs2`     | 100    | `rd = rs1 / rs2` (signed, Richtung 0)             | Sonderfälle siehe unten |
| `divu rd, rs1, rs2`    | 101    | `rd = rs1 / rs2` (unsigned)                        | Sonderfälle siehe unten |
| `rem rd, rs1, rs2`     | 110    | `rd = rs1 % rs2` (signed)                          | Vorzeichen des Rests = Vorzeichen des Dividenden |
| `remu rd, rs1, rs2`    | 111    | `rd = rs1 % rs2` (unsigned)                         | |

**RISC-V-Sonderfälle (so implementiert der Kern):**

| Situation                              | DIV / DIVU         | REM / REMU            |
|----------------------------------------|--------------------|------------------------|
| Division durch 0 (`rs2 == 0`)          | Quotient = alle Einsen (= -1, bzw. 0xFFFFFFFF) | Rest = Dividend (`rs1`) |
| Signed-Überlauf (`rs1 = minint`, `rs2 = -1`) | Quotient = `minint` (0x80000000) | Rest = 0 |

Diese Sonderfälle lösen **keine** Ausnahme aus – der Prozessor liefert
definierte Werte. Software muss vor der Division selbst auf 0 prüfen, wenn sie
einen Fehler melden will.

---

### 4.10 A-Erweiterung (atomare Speicheroperationen)

opcode = **0101111**, `funct3 = 010` (nur `.W`, 32-Bit-Wort). Der Typ steht in
`funct5 = ir[31:27]`. Die Bits `aq`/`rl` (`ir[26:25]`, Acquire/Release-Ordnung)
werden vom Kern **ignoriert**, da die Speicherzugriffe ohnehin streng geordnet
ablaufen.

Alle `AMO…`-Befehle führen ein **Read-Modify-Write** aus: Sie lesen den alten
Speicherwert nach `rd`, berechnen einen neuen Wert aus altem Wert und `rs2` und
schreiben diesen zurück – ungeteilt (atomar) in einem Zugriff.

| Mnemonik                     | funct5 | Wirkung                                                              | Hinweise |
|------------------------------|--------|---------------------------------------------------------------------|----------|
| `lr.w rd, (rs1)`             | 00010  | `rd = M[rs1]`; legt eine **Reservierung** auf diese Adresse an       | Load-Reserved; Partner zu SC.W |
| `sc.w rd, rs2, (rs1)`        | 00011  | wenn Reservierung gültig: `M[rs1] = rs2`, `rd = 0` (Erfolg); sonst `rd = 1` (Fehlschlag), kein Schreiben | Store-Conditional; `rd = 0` bedeutet Erfolg |
| `amoswap.w rd, rs2, (rs1)`   | 00001  | `rd = M[rs1]; M[rs1] = rs2`                                          | reiner Tausch |
| `amoadd.w rd, rs2, (rs1)`    | 00000  | `rd = M[rs1]; M[rs1] = alt + rs2`                                    | |
| `amoxor.w rd, rs2, (rs1)`    | 00100  | `rd = M[rs1]; M[rs1] = alt ^ rs2`                                    | |
| `amoand.w rd, rs2, (rs1)`    | 01100  | `rd = M[rs1]; M[rs1] = alt & rs2`                                    | |
| `amoor.w rd, rs2, (rs1)`     | 01000  | `rd = M[rs1]; M[rs1] = alt | rs2`                                    | |
| `amomin.w rd, rs2, (rs1)`    | 10000  | `rd = M[rs1]; M[rs1] = min(alt, rs2)` signed                         | vorzeichenbehaftetes Minimum |
| `amomax.w rd, rs2, (rs1)`    | 10100  | `rd = M[rs1]; M[rs1] = max(alt, rs2)` signed                         | vorzeichenbehaftetes Maximum |
| `amominu.w rd, rs2, (rs1)`   | 11000  | `rd = M[rs1]; M[rs1] = min(alt, rs2)` unsigned                       | vorzeichenloses Minimum |
| `amomaxu.w rd, rs2, (rs1)`   | 11100  | `rd = M[rs1]; M[rs1] = max(alt, rs2)` unsigned                       | vorzeichenloses Maximum |

In allen `AMO…`-Fällen gilt: `rd` erhält den **alten** Speicherwert (vor der
Operation), der Speicher erhält `f(alt, rs2)`. So kann man z. B. mit
`amoadd.w` einen Zähler atomar erhöhen und zugleich den vorherigen Stand lesen.

Typisches Spinlock-Muster mit `LR`/`SC`: `lr.w` lesen, Bedingung prüfen, mit
`sc.w` zurückschreiben; schlägt `sc.w` fehl (`rd = 1`, weil in der Zwischenzeit
geschrieben wurde), wiederholt die Schleife den Versuch.

---

### 4.11 Zicsr (Control- and Status-Register)

opcode = **1110011**. Die CSR-Adresse steht im Immediate-Feld `ir[31:20]`. Jeder
dieser Befehle liest den alten CSR-Wert nach `rd` **und** verändert den CSR –
beides atomar. Für die `*I`-Varianten wird statt eines Registerinhalts eine
5-Bit-Konstante `zimm` aus dem `rs1`-Feld (`ir[19:15]`) verwendet (null-erweitert
auf 32 Bit).

| Mnemonik                  | funct3 | Wirkung                                          | Hinweise |
|---------------------------|--------|--------------------------------------------------|----------|
| `csrrw rd, csr, rs1`      | 001    | `rd = csr; csr = rs1` (Austausch)                | wenn `rd = x0`: CSR wird nur geschrieben, nicht gelesen |
| `csrrs rd, csr, rs1`      | 010    | `rd = csr; csr = csr | rs1` (Bits setzen)        | wenn `rs1 = x0`: CSR wird nur gelesen, nicht verändert |
| `csrrc rd, csr, rs1`      | 011    | `rd = csr; csr = csr & ~rs1` (Bits löschen)      | wenn `rs1 = x0`: reines Lesen |
| `csrrwi rd, csr, zimm`    | 101    | `rd = csr; csr = zimm` (5-Bit-Konstante)         | `zimm` = `ir[19:15]`, null-erweitert |
| `csrrsi rd, csr, zimm`    | 110    | `rd = csr; csr = csr | zimm`                      | setzt die durch `zimm` markierten Bits |
| `csrrci rd, csr, zimm`    | 111    | `rd = csr; csr = csr & ~zimm`                      | löscht die durch `zimm` markierten Bits |

"Bits setzen"/"Bits löschen" meint bitweise: jedes 1-Bit in der Maske
(`rs1` bzw. `zimm`) wird im CSR gesetzt bzw. gelöscht; 0-Bits lassen den
entsprechenden CSR-Bit unverändert. Welche CSR-Adressen der Kern kennt, zeigt
Abschnitt 5.

---

### 4.12 SYSTEM-Befehle

opcode = **1110011**, `funct3 = 000`. Unterschieden werden sie über das
Immediate-/`funct12`-Feld (`ir[31:20]`) bzw. über `funct7` bei `SFENCE.VMA`.

| Mnemonik       | funct12 / funct7 | Wirkung im Kern                                                              | Hinweise |
|----------------|-------------------|------------------------------------------------------------------------------|----------|
| `ecall`        | funct12 = 0x000   | löst einen Trap aus; `mcause = 11` (aus M), `9` (aus S), `8` (aus U)         | Umgebungsaufruf (Syscall); Ziel über mtvec/stvec |
| `ebreak`       | funct12 = 0x001   | löst Trap aus; `mcause = 3` (Breakpoint), `mtval = pc`                        | Debugger-Haltepunkt |
| `mret`         | funct12 = 0x302   | Rückkehr aus M-Trap: `pc = mepc`, stellt Modus und MIE aus `mstatus` her      | nur in M-Mode gültig |
| `sret`         | funct12 = 0x102   | Rückkehr aus S-Trap: `pc = sepc`, stellt Modus und SIE aus `sstatus` her      | nur in S-Mode (oder M) gültig |
| `wfi`          | funct12 = 0x105   | **NOP** – der Kern wartet nicht wirklich, fährt sofort mit `pc + 4` fort      | "Wait For Interrupt" ist hier wirkungslos |
| `sfence.vma`   | funct7 = 0001001  | **NOP** – der Kern hat **keine TLB**; jeder Zugriff läuft den Seitenlauf neu  | keine Pufferinvalidierung nötig |

Da der Kern keinen TLB (Translation Lookaside Buffer) besitzt, übersetzt jeder
einzelne Speicherzugriff die virtuelle Adresse erneut über die Seitentabellen.
`SFENCE.VMA` muss daher nichts invalidieren und ist folgerichtig ein NOP – der
Befehl bleibt aber dekodierbar, damit portabler Code lauffähig ist.

---

## 5. CSR-Register, die der Kern kennt

Die folgende Tabelle listet alle Control- and Status-Register, die
`rv32ima_mmu_core.v` dekodiert, mit ihrer 12-Bit-Adresse.

### 5.1 Maschinenmodus (M)

| Adresse | Name     | Zweck |
|---------|----------|-------|
| 0x300   | mstatus  | globaler Status: Interrupt-Freigaben (MIE/SIE/MPIE/SPIE), vorheriger Modus (MPP/SPP), MMU-Zugriffsmodus (MPRV, SUM, MXR) |
| 0x301   | misa     | gemeldeter ISA-Umfang, **read-only** = RV32IMA (0x40141101) |
| 0x302   | medeleg  | Machine Exception Delegation: welche Ausnahmen nach S-Mode delegiert werden |
| 0x303   | mideleg  | Machine Interrupt Delegation: welche Interrupts nach S-Mode delegiert werden |
| 0x304   | mie      | Interrupt-Freigabebits (Machine/Supervisor Software/Timer/External) |
| 0x305   | mtvec    | Basisadresse des Trap-Handlers im M-Mode |
| 0x340   | mscratch | freies Kratzregister für den M-Trap-Handler |
| 0x341   | mepc     | gespeicherte Rücksprungadresse (PC) eines M-Traps |
| 0x342   | mcause   | Ursache des letzten M-Traps (Code + Interrupt-Bit) |
| 0x343   | mtval    | Zusatzinfo zum Trap (z. B. Fehleradresse oder Befehlswort) |
| 0x344   | mip      | anstehende Interrupts (Machine/Supervisor …) |
| 0xF14   | mhartid  | Hart-ID = HARTID-Parameter des Kerns (Standard 0), **read-only** |

### 5.2 Supervisor-Modus (S)

| Adresse | Name     | Zweck |
|---------|----------|-------|
| 0x100   | sstatus  | maskierte Sicht auf `mstatus` (nur die S-relevanten Bits: SIE, SPIE, SPP, SUM, MXR) |
| 0x104   | sie      | Interrupt-Freigaben im S-Mode (maskierte Sicht auf `mie`) |
| 0x105   | stvec    | Basisadresse des Trap-Handlers im S-Mode |
| 0x140   | sscratch | freies Kratzregister für den S-Trap-Handler |
| 0x141   | sepc     | gespeicherte Rücksprungadresse (PC) eines S-Traps |
| 0x142   | scause   | Ursache des letzten S-Traps (Code + Interrupt-Bit) |
| 0x143   | stval    | Zusatzinfo zum S-Trap (z. B. Fehleradresse) |
| 0x144   | sip      | anstehende Interrupts im S-Mode (maskierte Sicht auf `mip`) |
| 0x180   | satp     | Address Translation and Protection: MODE, ASID, PPN der Wurzel-Seitentabelle; hier **MODE = 1 → Sv32** (MODE = 0 schaltet die MMU ab) |

### 5.3 Zähler (read-only)

| Adresse | Name    | Zweck |
|---------|---------|-------|
| 0xC00   | cycle   | Zyklenzähler – im Kern ein freilaufender Zyklenzähler |
| 0xC01   | time    | Zeitzähler – im Kern derselbe freilaufende Zyklenzähler |
| 0xC02   | instret | "retired instructions" – im Kern ebenfalls derselbe freilaufende Zyklenzähler |

Im konkreten Kern liefern `cycle`, `time` und `instret` **denselben Wert**: einen
gemeinsamen, frei laufenden Zyklenzähler. Sie sind daher nur als grobe
Zeitbasis brauchbar, nicht als exakte Instruktionszählung.

---

## 6. Trap- und Privileg-Modell

Der Kern kennt drei Privilegstufen:

- **M (Machine)** – höchste Stufe, hat Zugriff auf alle CSRs; nach Reset aktiv.
- **S (Supervisor)** – Betriebssystemkern; nutzt die MMU (`satp`) und die
  S-Mode-CSRs.
- **U (User)** – Anwendungsprogramme, am wenigsten privilegiert.

### 6.1 Traps und ihr Ablauf

Ein **Trap** unterbricht die normale Ausführung. Er wird ausgelöst durch eine
synchrone **Ausnahme** (Exception, z. B. illegaler Befehl, Page-Fault, ECALL)
oder einen asynchronen **Interrupt** (Timer, Software, extern). Beim Trap:

1. Die Rücksprungadresse wird in `mepc` (bzw. `sepc`) gesichert.
2. Die Ursache steht in `mcause` (bzw. `scause`); das **oberste Bit (Bit 31)**
   unterscheidet Interrupt (1) von Exception (0).
3. Zusätzliche Information (Fehleradresse, Befehlswort) steht in `mtval`/`stval`.
4. Der PC springt auf die in `mtvec` (bzw. `stvec`) hinterlegte Handler-Adresse.
5. Der vorherige Modus und die Interrupt-Freigabe werden in `mstatus` gesichert.

Mit `MRET` bzw. `SRET` kehrt der Handler zurück: Der PC wird aus `mepc`/`sepc`
geladen und der frühere Modus samt Interrupt-Freigabe aus `mstatus`/`sstatus`
wiederhergestellt.

### 6.2 Delegation

Standardmäßig landen alle Traps im **M-Mode**. Über `medeleg` (für Ausnahmen)
und `mideleg` (für Interrupts) kann man ausgewählte Ursachen direkt an den
**S-Mode** delegieren: Ist das zur Ursache gehörende Bit in `medeleg`/`mideleg`
gesetzt und tritt der Trap unterhalb von M auf, so wird er über `stvec`
abgehandelt und benutzt `sepc`/`scause`/`stval` statt der M-Pendants. Das erlaubt
einem Betriebssystem im S-Mode, eigene Traps zu behandeln, ohne jedes Mal den
M-Mode zu durchlaufen.

### 6.3 Ausnahme-Ursachen (`mcause`, Interrupt-Bit = 0)

| mcause | Bedeutung                     | `mtval`/`stval` |
|--------|-------------------------------|------------------|
| 2      | illegaler Befehl              | das Befehlswort |
| 3      | Breakpoint (`ebreak`)         | der PC |
| 8      | ECALL aus U-Mode              | – |
| 9      | ECALL aus S-Mode              | – |
| 11     | ECALL aus M-Mode              | – |
| 12     | Instruction-Page-Fault        | fehlerhafte virtuelle Adresse |
| 13     | Load-Page-Fault               | fehlerhafte virtuelle Adresse |
| 15     | Store/AMO-Page-Fault          | fehlerhafte virtuelle Adresse |

Die Page-Fault-Ursachen (12/13/15) entstehen im Sv32-Seitenlauf, wenn eine
virtuelle Adresse nicht gültig übersetzt werden kann oder die Zugriffsrechte
(Lesen/Schreiben/Ausführen, U/S-Bit) nicht passen.

### 6.4 Interrupt-Ursachen (`mcause`, Interrupt-Bit = 1, also Bit 31 gesetzt)

| mcause (ohne Bit 31) | Bedeutung                 |
|----------------------|---------------------------|
| 1                    | Supervisor Software Interrupt |
| 5                    | Supervisor Timer Interrupt    |
| 9                    | Supervisor External Interrupt |
| 3                    | Machine Software Interrupt    |
| 7                    | Machine Timer Interrupt       |
| 11                   | Machine External Interrupt    |

Im `mcause`-Register ist bei Interrupts zusätzlich Bit 31 = 1; der eigentliche
Code steht in den unteren Bits. `mtvec`/`stvec` bestimmen also die
Einstiegsadresse des Handlers, `mepc`/`sepc` die Adresse, an der die Ausführung
nach `MRET`/`SRET` fortgesetzt wird.

---

## 7. Schluss

Dies ist **genau** der Befehlssatz, den der Kern `rv32ima_mmu_core.v`
dekodiert und ausführt: RV32I + M + A + Zicsr + privilegierte M/S/U-Architektur
mit Sv32-MMU, gemeldet über MISA = 0x40141101. Es gibt keine weiteren
versteckten Befehle, keine Compressed- und keine Gleitkomma-Erweiterung; die als
NOP vermerkten Befehle (`FENCE`, `FENCE.I`, `WFI`, `SFENCE.VMA`) sind zwar
gültig, verändern im Kern aber keinen Zustand außer dem PC.

Eine kompakte Kurzfassung dieser Befehlsliste – zum schnellen Nachschlagen beim
Programmieren – findet sich in **Anhang A**.
