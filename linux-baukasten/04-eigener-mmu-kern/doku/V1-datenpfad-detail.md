# Vertiefung V1 – Der Datenpfad Takt für Takt

Dieses Kapitel ist die „Zeitlupe" des Prozessors: Wir verfolgen einzelne Befehle
**Takt für Takt** durch den Kern und sehen genau, welches Signal wann welchen Wert
trägt. Wer [Kapitel 7](07-rv32i-kern.md) gelesen hat, bekommt hier das volle Detail.

## V1.1 Die Signale, die wir verfolgen

Für die Traces beobachten wir diese Zustände/Signale des Kerns:

| Signal | Bedeutung |
|--------|-----------|
| `state` | der FSM-Zustand (FETCH, FWAIT, EXEC, …) |
| `pc` | Programmzähler |
| `ir` | das aktuell dekodierte Befehlswort |
| `mem_valid/addr/wstrb` | Busausgänge der CPU |
| `mem_ready/rdata` | Busantwort des Speichers |
| `regs[rd]` | das Zielregister |

Die Notation: Jede Tabelle zeigt pro Zeile **einen Takt** (eine steigende
Taktflanke). „→" markiert, was *bei* dieser Flanke in ein Register geschrieben wird.

## V1.2 Trace 1 – `ADDI x5, x0, 42` (Konstante laden)

Der Befehl `addi x5, x0, 42` lädt die Zahl 42 nach Register x5. Kodierung:
`0x02A00293`. Angenommen, er steht bei Adresse 0x100, und das Boot-RAM antwortet in
einem Takt.

| Takt | state | pc | Aktion | Busse |
|------|-------|------|--------|-------|
| 1 | FETCH | 0x100 | Befehl anfordern | valid=1, addr=0x100, wstrb=0 |
| 2 | FWAIT | 0x100 | warten | ready=1, rdata=0x02A00293 → `ir` |
| 3 | EXEC | 0x100 | dekodieren + rechnen: rs1=x0 (=0), imm=42 → 0+42=42 → **x5=42**; pc→0x104 | — |
| 4 | FETCH | 0x104 | nächster Befehl … | valid=1, addr=0x104 |

Drei Takte für einen einfachen Befehl (Fetch, FWait, Exec). In Takt 3 passiert die
eigentliche Arbeit: Decode liefert `opcode=0010011 (OP-IMM)`, `funct3=000 (ADD)`,
`rd=5`, `rs1=0`, `imm=42`. Die ALU rechnet `regs[0] + 42 = 42`, das Ergebnis wandert
nach `regs[5]`, und `pc` springt auf 0x104.

💡 **Hintergrund – warum x0+42?** `addi x5, x0, 42` nutzt den Trick, dass `x0`
immer 0 ist ([Kapitel 6](06-riscv-isa.md)): „0 + 42" ist die Standardart, eine
kleine Konstante in ein Register zu laden (der Assembler schreibt dafür `li x5, 42`).

## V1.3 Trace 2 – `LW x6, 0(x5)` (Wort laden)

`lw x6, 0(x5)` lädt das Wort aus der Adresse in x5 (=42) nach x6. Das braucht einen
*zusätzlichen* Speicherzugriff, also mehr Takte. Kodierung `0x0002A303`.

| Takt | state | Aktion | Busse |
|------|-------|--------|-------|
| 1 | FETCH | Befehl anfordern | valid=1, addr=pc |
| 2 | FWAIT | Befehl da → `ir` | ready=1 |
| 3 | EXEC | Adresse rechnen: x5+0 = 42; Lesezugriff starten | valid=1, addr=42, wstrb=0 |
| 4 | LWAIT | auf Daten warten | ready=1, rdata=⟨Speicherwort⟩ |
| 5 | EXEC/FETCH | Datum nach **x6**; pc→pc+4 | — |

Fünf Takte: Der Lade-Befehl hat eine eigene Warte-Phase (`LWAIT`), weil er *zwei*
Buszugriffe braucht – einen für den Befehl, einen für das Datum. Bei `lb`/`lh`
käme in Takt 5 noch die Vorzeichenerweiterung dazu (aus Byte/Halbwort → 32 Bit).

📐 **Diagramm – die zwei Buszugriffe:**

```
   Takt:    1      2      3      4      5
   state:  FETCH  FWAIT  EXEC   LWAIT  (next)
   Bus:    [Befehl holen]      [Datum holen]
           addr=pc            addr=x5+0
```

## V1.4 Trace 3 – `SW x6, 4(x5)` (Wort speichern)

`sw x6, 4(x5)` schreibt x6 an Adresse x5+4. Ähnlich wie LW, aber mit Schreib-
Byte-Maske.

| Takt | state | Aktion | Busse |
|------|-------|--------|-------|
| 3 | EXEC | Adresse x5+4=46; Daten=x6; Schreibzugriff | valid=1, addr=46, wdata=x6, **wstrb=1111** |
| 4 | SWAIT | auf Quittung warten | ready=1 |
| 5 | FETCH | pc→pc+4 | — |

Der Unterschied zu LW: `wstrb=1111` (alle vier Bytes schreiben). Bei `sb` wäre es
z. B. `0001`, bei `sh` `0011`. Diese Maske reist mit dem Zugriff bis zum Speicher
([Kapitel 7](07-rv32i-kern.md)) und beim SDRAM bis zu den DQM-Leitungen
([Kapitel 13](13-sdram.md)).

## V1.5 Trace 4 – `BEQ x5, x6, ziel` (bedingter Sprung)

`beq x5, x6, ziel` springt, wenn x5 == x6. Kein zusätzlicher Buszugriff, aber der
PC wird bedingt anders gesetzt.

| Fall | in EXEC | pc danach |
|------|---------|-----------|
| x5 == x6 | Bedingung wahr | pc = pc + imm_b (zum Ziel springen) |
| x5 ≠ x6 | Bedingung falsch | pc = pc + 4 (normal weiter) |

Nur drei Takte (Fetch/FWait/Exec), kein LWAIT/SWAIT. Der Vergleich (`x5 == x6`) ist
reine ALU-Kombinatorik; das Ergebnis entscheidet nur, welchen Wert `pc` bei der
Flanke übernimmt. `imm_b` ist das vorzeichenbehaftete B-Format-Immediate
([Kapitel 6](06-riscv-isa.md)), sodass auch Rückwärts-Sprünge (Schleifen) gehen.

## V1.6 Trace 5 – `MUL x7, x5, x6` (Multiplikation, 1 Takt)

Die Multiplikation nutzt den DSP-Block und ist in einem Takt fertig
([Kapitel 8](08-m-extension.md)):

| Takt | state | Aktion |
|------|-------|--------|
| 3 | EXEC | `produkt = x5 * x6`; untere 32 Bit → x7; pc→pc+4 |

Genauso schnell wie ein ADD. Die Division dagegen (`div`) bräuchte hier einen
Abstecher in den Zustand `S_DIV` für **32 Takte** (iterativer Dividierer).

## V1.7 Trace 6 – `AMOADD.W x8, x9, (x10)` (atomar, mehrere Takte)

Ein Atomic ([Kapitel 9](09-a-extension.md)) ist eine Lese-Ändere-Schreibe-Sequenz:

| Takt | state | Aktion | Busse |
|------|-------|--------|-------|
| 3 | EXEC | AMO erkannt → nach S_AMO_LD | — |
| 4 | S_AMO_LD | altes Wort von (x10) laden | valid=1, addr=x10, wstrb=0 |
| 5 | S_AMO_LD | ready: alt=rdata; neu = alt + x9 | ready=1 |
| 6 | S_AMO_ST | neu zurückschreiben; x8 = alt | valid=1, addr=x10, wdata=neu, wstrb=1111 |
| 7 | FETCH | quittiert; pc→pc+4 | ready=1 |

Die Falle hier (siehe [Kapitel 9](09-a-extension.md)): `neu` muss aus dem *frisch*
geladenen `rdata` (Takt 5) berechnet und für Takt 6 bereitgestellt werden – ein Takt
Versatz, und der Wert wäre falsch.

## V1.8 Trace 7 – ein Trap (`ECALL`)

Ein `ecall` aus S-Mode löst einen Trap aus ([Kapitel 10](10-privilegien-csr-traps.md)):

| Takt | Aktion |
|------|--------|
| EXEC | `ecall` erkannt; **die Hardware** setzt: mepc=pc, mcause=9, mstatus.MPP=S, mstatus.MIE→MPIE, priv→M; pc=mtvec |
| FETCH | der nächste „Befehl" ist der erste des Trap-Handlers (bei mtvec) |

Kein Software-Eingriff nötig für den Sprung selbst – das macht die Trap-Logik des
Kerns in einem Zug. Der Handler läuft dann als normaler Code, bis er mit `mret`
zurückkehrt (Hardware stellt priv und MIE wieder her, pc=mepc).

## V1.9 Die Gesamtrechnung: wie schnell ist der Kern?

Aus den Traces sieht man die Taktkosten:

| Befehlsklasse | Takte |
|---------------|-------|
| Rechnen (ADD, ADDI, MUL, Sprung) | ~3 |
| Laden (LW) | ~5 |
| Speichern (SW) | ~5 |
| Division | ~3 + 32 |
| Atomic (AMO) | ~7 |
| mit MMU (jeder Zugriff) | + Page-Table-Walk (mehrere Takte) |

Bei 27 MHz und ~3–5 Takten je Befehl schafft der Kern grob **5–9 Millionen Befehle
pro Sekunde**. Für einen Mikrocontroller viel, für einen Linux-Boot wenig – daher
die Minuten-Boots ([Kapitel 20](20-linux-boot-intern.md)). Eine Pipeline
([Kapitel 5](05-prozessor-grundlagen.md)) würde das Richtung „1 Befehl pro Takt"
treiben.

## V1.10 Zusammenfassung

- Jeder Befehl durchläuft die FSM; **Rechenbefehle ~3 Takte**, **Lade/Speichern
  ~5**, **Division ~35**, **Atomics ~7**.
- Lade-/Speicherbefehle brauchen einen **zweiten Buszugriff** (eigene Warte-Phase).
- Die **Byte-Maske `wstrb`** begleitet jeden Schreibzugriff bis zum Speicher.
- **Traps** setzen in *einem* Schritt mepc/mcause/Privileg und springen nach mtvec.
- Mit MMU kommt je Zugriff ein **Page-Table-Walk** dazu.
- Grobdurchsatz: **5–9 MIPS** bei 27 MHz – genug für den Boot, aber langsam.

---

*Weiter mit [Vertiefung V2 – Sv32-Übersetzung Schritt für Schritt](V2-mmu-walk-beispiel.md).*
