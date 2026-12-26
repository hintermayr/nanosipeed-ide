# Anhang A – RISC-V-Befehlsreferenz (das Nötigste)

Kompakte Referenz der Befehle, die unser RV32IMA-Kern ausführt. Für die ganze
Spezifikation siehe die offiziellen RISC-V-Dokumente; hier das, was im Projekt
vorkommt.

## A.1 RV32I – Basis

**Rechnen (Register × Register):**

| Befehl | Wirkung |
|--------|---------|
| `add rd, rs1, rs2` | rd = rs1 + rs2 |
| `sub rd, rs1, rs2` | rd = rs1 − rs2 |
| `and / or / xor` | bitweise UND / ODER / XODER |
| `sll / srl / sra` | Schieben links / rechts (logisch / arithmetisch) |
| `slt / sltu` | rd = (rs1 < rs2) ? 1 : 0 (signed / unsigned) |

**Rechnen mit Konstante (Immediate):**

| Befehl | Wirkung |
|--------|---------|
| `addi rd, rs1, imm` | rd = rs1 + imm |
| `andi / ori / xori` | mit Konstante |
| `slli / srli / srai` | Schieben um Konstante |
| `slti / sltiu` | Vergleich mit Konstante |

**Konstanten laden:**

| Befehl | Wirkung |
|--------|---------|
| `lui rd, imm` | rd = imm << 12 (obere 20 Bit) |
| `auipc rd, imm` | rd = PC + (imm << 12) |

**Speicher:**

| Befehl | Wirkung |
|--------|---------|
| `lw / lh / lhu / lb / lbu` | laden: Wort / Halbwort / Byte (u = unsigned) |
| `sw / sh / sb` | speichern: Wort / Halbwort / Byte |

**Sprünge:**

| Befehl | Wirkung |
|--------|---------|
| `jal rd, ziel` | springe, rd = Rücksprungadresse (PC+4) |
| `jalr rd, rs1, imm` | springe nach rs1+imm, rd = PC+4 |
| `beq / bne` | springe, wenn gleich / ungleich |
| `blt / bge / bltu / bgeu` | springe bei kleiner / ≥ (signed/unsigned) |

**System:**

| Befehl | Wirkung |
|--------|---------|
| `ecall` | Aufruf der höheren Ebene (Syscall / SBI) |
| `ebreak` | Haltepunkt |
| `fence` | Speicher-Ordnung (bei uns weitgehend No-Op) |

## A.2 M-Extension

| Befehl | Wirkung |
|--------|---------|
| `mul` | untere 32 Bit von rs1 × rs2 |
| `mulh / mulhu / mulhsu` | obere 32 Bit (signed/unsigned/gemischt) |
| `div / divu` | Division (signed/unsigned) |
| `rem / remu` | Rest (signed/unsigned) |

Sonderfälle: Division durch 0 → −1 (div) bzw. Dividend (rem); INT_MIN/−1 → INT_MIN
(div) bzw. 0 (rem).

## A.3 A-Extension

| Befehl | Wirkung |
|--------|---------|
| `lr.w rd, (rs1)` | laden + Reservierung setzen |
| `sc.w rd, rs2, (rs1)` | speichern, wenn Reservierung gilt; rd = 0 (ok) / 1 (fehl) |
| `amoswap.w` | atomar tauschen |
| `amoadd.w` | atomar addieren |
| `amoand/or/xor.w` | atomar bitweise |
| `amomin/max/minu/maxu.w` | atomar Minimum/Maximum |

Alle AMOs: rd = alter Wert, Speicher = Verknüpfung(alt, rs2).

## A.4 Zicsr – CSR-Befehle

| Befehl | Wirkung |
|--------|---------|
| `csrrw rd, csr, rs1` | rd = csr; csr = rs1 (Write) |
| `csrrs rd, csr, rs1` | rd = csr; csr |= rs1 (Set-Bits) |
| `csrrc rd, csr, rs1` | rd = csr; csr &= ~rs1 (Clear-Bits) |
| `csrrwi/si/ci` | wie oben, aber mit 5-Bit-Konstante statt Register |

Trap-Rückkehr: `mret` (aus M), `sret` (aus S), `wfi` (warten auf Interrupt).

## A.5 Nützliche Pseudo-Befehle (Assembler-Komfort)

| Pseudo | echte Umsetzung |
|--------|-----------------|
| `nop` | `addi x0, x0, 0` |
| `mv rd, rs` | `addi rd, rs, 0` |
| `li rd, const` | `lui`+`addi` (große Konstante) |
| `la rd, symbol` | `auipc`+`addi` (Adresse laden) |
| `j ziel` | `jal x0, ziel` |
| `ret` | `jalr x0, ra, 0` |
| `csrr rd, csr` | `csrrs rd, csr, x0` (nur lesen) |
| `csrw csr, rs` | `csrrw x0, csr, rs` (nur schreiben) |

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
