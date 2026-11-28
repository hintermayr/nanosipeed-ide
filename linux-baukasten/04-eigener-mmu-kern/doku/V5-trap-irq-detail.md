# V5 – Der Trap- und Interrupt-Pfad Takt für Takt

[Kapitel 10](10-privilegien-csr-traps.md) hat Privilegien, CSRs und Traps im
Prinzip erklärt. Hier legen wir die **Trap-Maschinerie des Kerns in die Zeitlupe**:
Welches CSR bei welcher Taktflanke welchen Wert bekommt, wie die Hardware von einem
`ecall` oder einem Timer-Interrupt kontrolliert in den Handler springt – und wie
`medeleg`/`mideleg` entscheiden, ob der Trap in M- oder S-Mode landet. Alles direkt
an `rv32ima_priv_core.v` (Meilenstein M4); jedes Signal, jede Konstante ist aus dem
echten Quelltext zitiert.

## V5.1 Die Signale und CSRs, die wir verfolgen

Für die Traces beobachten wir diese Zustände, Leitungen und CSRs des Kerns:

| Signal / CSR | Bedeutung |
|--------------|-----------|
| `priv` | aktuelle Ebene: `PRV_M=2'b11`, `PRV_S=2'b01`, `PRV_U=2'b00` |
| `csr_mstatus` | globaler Status (MIE, MPIE, MPP, SIE, SPIE, SPP) |
| `csr_mtvec` / `csr_stvec` | Adresse des M- bzw. S-Trap-Handlers |
| `csr_mepc` / `csr_sepc` | PC, an dem der Trap unterbrach |
| `csr_mcause` / `csr_scause` | Ursache: `{int, 27'd0, cause}` |
| `csr_mtval` / `csr_stval` | Zusatzinfo (fehlerhafte Adresse/Befehlswort) |
| `csr_mie` / `csr_mip` | Interrupt-Freigabe / anstehende Interrupts |
| `csr_medeleg` / `csr_mideleg` | Delegation von Ausnahmen / Interrupts an S |
| `irq_timer`/`irq_soft`/`irq_ext` | die drei Interrupt-Eingänge (von CLINT/PLIC) |

Die Notation ist wie in [V1](V1-datenpfad-detail.md): Jede Zeile einer Trace-Tabelle
ist **ein Takt** (eine steigende Flanke). „←" markiert, was *bei* dieser Flanke in
ein CSR geschrieben wird (nonblocking `<=`).

## V5.2 Was ist ein Trap? Exception gegen Interrupt

Der Kern kennt – wie die Spec – genau zwei Arten von Traps, und er markiert sie im
obersten Bit von `mcause`. Die `apply_trap`-Logik baut den Code so zusammen:

```verilog
csr_mcause <= {trap_is_int, 27'd0, trap_cause};
```

- **`trap_is_int = 0` → Exception (Ausnahme).** Synchron, vom laufenden Befehl
  verursacht: `ecall`, `ebreak`, illegaler Befehl. Sie wird im Zustand `S_EXEC`
  erkannt, *während* der Befehl ausgeführt wird.
- **`trap_is_int = 1` → Interrupt.** Asynchron, von außen: Timer, Software, extern.
  Er wird im Zustand `S_FETCH` geprüft – *bevor* der nächste Befehl geholt wird.

Daraus folgt eine wichtige Eigenschaft unseres Kerns: **Interrupts werden nur an
Befehlsgrenzen angenommen** (am Anfang von `S_FETCH`), nie mitten in einem
Mehr-Takt-Befehl wie `S_DIV` oder `S_LWAIT`. Das hält die Logik einfach und ist für
RISC-V völlig zulässig.

## V5.3 Die `mcause`-Werte aus dem Code

Die Exception-Codes vergibt `S_EXEC` direkt beim Dekodieren von `opcode==7'b1110011`
(SYSTEM) bzw. im `default`-Zweig. Die Interrupt-Codes liefert die Prioritäts-Logik
in `irq_num`. Beides steht wörtlich im Quelltext:

| `mcause` | int? | Bedeutung | Quelle im Code |
|----------|------|-----------|----------------|
| 2 | 0 | illegaler Befehl | `trap_cause=4'd2; trap_tval=ir;` |
| 3 | 0 | Breakpoint (`EBREAK`) | `csr_a==12'h001 → trap_cause=4'd3` |
| 8 | 0 | ECALL aus U-Mode | `(priv==PRV_U)?4'd8` |
| 9 | 0 | ECALL aus S-Mode (→ SBI) | `(priv==PRV_S)?4'd9` |
| 11 | 0 | ECALL aus M-Mode | `(priv==PRV_M)?4'd11` |
| 0x8000_0001 | 1 | Supervisor Software Interrupt (SSI) | `irq_s[1] → irq_num=1` |
| 0x8000_0003 | 1 | Machine Software Interrupt (MSI) | `irq_m[3] → irq_num=3` |
| 0x8000_0005 | 1 | Supervisor Timer Interrupt (STI) | `irq_s[5] → irq_num=5` |
| 0x8000_0007 | 1 | Machine Timer Interrupt (MTI) | `irq_m[7] → irq_num=7` |
| 0x8000_0009 | 1 | Supervisor External Interrupt (SEI) | `irq_s[9] → irq_num=9` |
| 0x8000_000B | 1 | Machine External Interrupt (MEI) | `irq_m[11] → irq_num=11` |

💡 **Hintergrund – warum keine Seitenfehler-Codes (12/13/15)?** [Kapitel 10](10-privilegien-csr-traps.md)
nennt Page-Faults, aber dieser Kern (M4) hat **noch keine MMU** – die Adressen sind
physisch (Kommentar Zeile 5). Die Codes 12/13/15 kommen erst mit der Sv32-MMU in M5
dazu. In M4 gibt es sie schlicht nicht; `trap_cause` ist hier `[3:0]`, also 4 Bit breit.

⚠️ **Falle – die `ecall`-Kodierung hängt am Privileg.** Derselbe Befehl `ecall`
erzeugt je nach Ebene 8, 9 oder 11. Der Kern liest dafür nicht etwa den Befehl neu,
sondern allein `priv`:

```verilog
12'h000: begin trap_req=1'b1;   // ECALL
    trap_cause = (priv==PRV_M)?4'd11:(priv==PRV_S)?4'd9:4'd8; end
```

Das ist der Draht zur SBI: Linux läuft in S, sein `ecall` wird zu `mcause=9`, und
genau darauf verzweigt die Firmware ([V4](V4-sbi-aufruf-detail.md)).

## V5.4 Die beteiligten CSRs und ihre Bit-Positionen

Die Trap-Logik fasst immer dieselben Bits in `mstatus` an. Der Kern benutzt die
Standard-Positionen (hart kodiert als Index in `ms_n[...]`):

| Bit | Name | Rolle beim Trap |
|-----|------|-----------------|
| `mstatus[1]` | SIE | globale S-Interrupt-Freigabe |
| `mstatus[3]` | MIE | globale M-Interrupt-Freigabe |
| `mstatus[5]` | SPIE | gesichertes SIE |
| `mstatus[7]` | MPIE | gesichertes MIE |
| `mstatus[8]` | SPP | vorherige Ebene bei S-Trap (1 Bit: 0=U, 1=S) |
| `mstatus[12:11]` | MPP | vorherige Ebene bei M-Trap (2 Bit) |

Und die drei Interrupt-Leitungen spiegelt der Kern in die Standard-`mip`-Bits
(MSIP=3, MTIP=7, MEIP=11), bevor überhaupt etwas ausgewertet wird:

```verilog
// mip: externe IRQ-Leitungen in die Standard-Bits spiegeln (MTIP7,MSIP3,MEIP11)
wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                     | (irq_soft  ? 32'h00000008 : 0)
                     | (irq_timer ? 32'h00000080 : 0)
                     | (irq_ext   ? 32'h00000800 : 0);
```

📐 **Die Maske `32'h00000888`** ist `MEIP|MTIP|MSIP` = Bit 11 + Bit 7 + Bit 3.
`mip_live` nimmt diese drei Bits **nicht** aus dem gespeicherten `csr_mip`, sondern
*live* von den Hardware-Leitungen; alle übrigen `mip`-Bits bleiben die von Software
gesetzten (z. B. das Supervisor-Timer-Bit STIP, das die SBI selbst setzt – siehe
[V4.7](V4-sbi-aufruf-detail.md) und K5/[16-sbi](16-sbi.md)).

## V5.5 Trap-Eintritt Takt für Takt – `ecall` aus S-Mode

Wir verfolgen denselben `ecall`, mit dem [V4](V4-sbi-aufruf-detail.md) beginnt –
diesmal aus Sicht der **Hardware-CSRs**. `medeleg` steht auf 0 (ECALL wird nie
delegiert), also geht der Trap nach M.

| Takt | state | Aktion |
|------|-------|--------|
| 1 | FETCH | `ecall`-Wort anfordern (kein Interrupt anstehend) |
| 2 | FWAIT | Wort da → `ir` |
| 3 | EXEC | SYSTEM erkannt, `csr_a==12'h000`: `trap_req=1`, `trap_cause=9` (priv=S), `trap_epc=pc` |
| 3 | EXEC | `apply_trap`: `deleg=0` → M-Zweig feuert (siehe unten) |
| 4 | FETCH | `pc` steht auf `mtvec` – erster Handler-Befehl wird geholt |

Was `apply_trap` bei der Flanke von Takt 3 in die CSRs schreibt, ist der Kern des
Ganzen (M-Zweig, ohne Delegation):

```verilog
end else begin                                 // -> M-Mode
    csr_mepc   <= trap_epc;                     // Rücksprungziel
    csr_mcause <= {trap_is_int, 27'd0, trap_cause};
    csr_mtval  <= trap_tval;
    ms_n = csr_mstatus;
    ms_n[7]    = ms_n[3];     // MPIE <- MIE   (alten Freigabe-Zustand retten)
    ms_n[3]    = 1'b0;        // MIE  <- 0     (Interrupts aus im Handler)
    ms_n[12:11]= priv;        // MPP  <- vorheriger Priv (hier S)
    csr_mstatus <= ms_n;
    priv <= PRV_M;                              // Ebene hoch nach M
    pc <= {csr_mtvec[31:2], 2'b00};             // Sprung zum Handler
end
```

Alles in **einer** Flanke:

| CSR/Register | vorher | nachher |
|--------------|--------|---------|
| `mepc` | – | Adresse des `ecall` |
| `mcause` | – | 0x0000_0009 (int=0, cause=9) |
| `mtval` | – | 0 (bei ECALL kein Zusatzwert) |
| `mstatus.MPIE` | = altes MIE | gesichert |
| `mstatus.MIE` | 1 | **0** |
| `mstatus.MPP` | – | `PRV_S` (11←S) |
| `priv` | S | **M** |
| `pc` | `ecall`-Adresse | `mtvec` (auf 4 ausgerichtet: `[31:2],2'b00`) |

🔧 **Detail – `{csr_mtvec[31:2], 2'b00}`.** Der Kern springt immer *direkt* (Modus
0): Er schneidet die unteren 2 Bits von `mtvec` ab und nimmt die Basisadresse. Den
Vektor-Modus (jede Ursache eine eigene Adresse) implementiert er nicht – der Handler
dekodiert `mcause` selbst in Software, genau wie das Trampolin in [V4](V4-sbi-aufruf-detail.md).

```mermaid
sequenceDiagram
    participant C as Code (S-Mode)
    participant EX as S_EXEC (Decode)
    participant AT as apply_trap (HW)
    participant H as Handler (mtvec, M)
    C->>EX: ecall erreicht EXEC
    EX->>EX: trap_req=1, trap_cause=9, trap_epc=pc
    EX->>AT: apply_trap (deleg=0)
    AT->>AT: mepc<-pc, mcause<-9, MPIE<-MIE, MIE<-0, MPP<-S
    AT->>H: priv<-M, pc<-mtvec
    H->>H: naechster FETCH liest ersten Handler-Befehl
```

## V5.6 Rückkehr mit `mret` – Takt für Takt

Der Handler endet mit `mret`. Der Kern erkennt das in `S_EXEC` (`csr_a==12'h302`,
`do_mret=1`) und dreht die Sicherung aus V5.5 exakt um:

```verilog
end else if (do_mret) begin
    ms_n = csr_mstatus;
    priv <= ms_n[12:11];      // priv <- MPP   (zurück nach S)
    ms_n[3] = ms_n[7];        // MIE  <- MPIE  (Freigabe wiederherstellen)
    ms_n[7] = 1'b1;           // MPIE <- 1
    ms_n[12:11] = PRV_U;      // MPP  <- U     (Spec: niedrigste Ebene)
    csr_mstatus <= ms_n; pc <= csr_mepc; state <= S_FETCH;
end
```

| Register | Aktion bei `mret` |
|----------|-------------------|
| `priv` | ← `MPP` (hier wieder S) |
| `mstatus.MIE` | ← `MPIE` (die vor dem Trap gültige Freigabe) |
| `mstatus.MPIE` | ← 1 |
| `mstatus.MPP` | ← `PRV_U` (zurückgesetzt) |
| `pc` | ← `mepc` |

💡 **Warum `MPP <- U`?** Das ist kein Zufall, sondern die RISC-V-Spec: Nach `mret`
wird das MPP-Feld auf die niedrigste unterstützte Ebene gesetzt. So kann der Handler
nicht versehentlich eine zu hohe „vorherige Ebene" stehen lassen, die ein späterer
Fehler ausnutzen könnte. Beachte: `mret` setzt `mepc` *nicht* selbst um 4 weiter –
das muss der Handler tun (in [V4.5](V4-sbi-aufruf-detail.md) das `addi t1,t1,4` vor
dem `mret`), sonst würde der `ecall` endlos wiederholt.

`sret` ist die S-Variante und arbeitet nur mit den S-Bits (`SPP` ist 1 Bit breit,
daher `{1'b0, ms_n[8]}`):

```verilog
end else if (do_sret) begin
    ms_n = csr_mstatus;
    priv <= {1'b0, ms_n[8]};  // priv <- SPP (0=U, 1=S)
    ms_n[1] = ms_n[5];        // SIE  <- SPIE
    ms_n[5] = 1'b1;           // SPIE <- 1
    ms_n[8] = 1'b0;           // SPP  <- U
    csr_mstatus <= ms_n; pc <= csr_sepc; state <= S_FETCH;
end
```

Das ist die Rückkehr, die der **Linux-Kernel** selbst benutzt, wenn er aus seinem
eigenen S-Handler nach U (zurück ins Nutzerprogramm) oder nach S zurückkehrt – ganz
ohne die SBI zu bemühen. Möglich wird das nur durch Delegation (V5.8).

## V5.7 Der Interrupt-Pfad Takt für Takt

Jetzt der asynchrone Fall. Ein Timer feuert: `irq_timer=1`. Der Kern wertet das nur
am Anfang von `S_FETCH` aus. Die Entscheidungskette ist reine Kombinatorik:

```verilog
wire gie_m = csr_mstatus[3];   // MIE
wire gie_s = csr_mstatus[1];   // SIE
wire [31:0] irq_act = mip_live & csr_mie;   // anstehend UND freigegeben
wire m_ints_on = (priv < PRV_M) || (priv==PRV_M && gie_m);
wire [31:0] irq_m = irq_act & ~csr_mideleg;  // nicht delegiert -> M
wire [31:0] irq_s = irq_act &  csr_mideleg;  // delegiert       -> S
wire s_ints_on = (priv < PRV_S) || (priv==PRV_S && gie_s);
wire take_irq_m = m_ints_on && (irq_m != 0);
wire take_irq_s = s_ints_on && (priv <= PRV_S) && (irq_s != 0);
wire take_irq   = take_irq_m || take_irq_s;
```

Vier Bedingungen müssen stimmen, bis `take_irq` wahr wird:

1. **anstehend:** Bit in `mip_live` gesetzt (die Leitung `irq_timer` → Bit 7).
2. **freigegeben:** dasselbe Bit in `csr_mie` (`irq_act = mip_live & mie`).
3. **global erlaubt:** für M-Interrupts `m_ints_on` – entweder läuft der Kern unter
   M (`priv<M`), oder er ist in M mit gesetztem `MIE`. (Für S analog `s_ints_on`.)
4. **Zielebene passt:** M-Interrupts (nicht delegiert) immer; S-Interrupts nur, wenn
   `priv <= PRV_S`.

💡 **Die „Privileg höher ⇒ immer an"-Regel.** `(priv < PRV_M)` heißt: Läuft gerade
S- oder U-Code, sind **Maschinen-Interrupts immer scharf**, egal was `MIE` sagt.
`MIE` bremst nur, *während der Kern selbst in M sitzt*. Genau so verlangt es die
Spec – ein niedriger privilegierter Kontext darf einen M-Interrupt nie unterdrücken.

### Priorität

Steht mehr als ein Interrupt an, wählt `irq_num` nach fester Rangfolge – Maschine
vor Supervisor, extern vor Software vor Timer:

```verilog
always @* begin   // Prioritaet: MEI,MSI,MTI,SEI,SSI,STI
    if      (irq_m[11]) irq_num=11; else if (irq_m[3]) irq_num=3; else if (irq_m[7]) irq_num=7;
    else if (irq_s[9])  irq_num=9;  else if (irq_s[1]) irq_num=1; else if (irq_s[5]) irq_num=5;
    else irq_num=0;
end
wire irq_to_s = take_irq_s && !take_irq_m;
```

### Der Eintritt (eigene Mini-Sequenz in `S_FETCH`)

Anders als Exceptions wird der Interrupt **nicht** über `apply_trap` abgewickelt,
sondern inline in `S_FETCH` – weil `apply_trap` die `trap_*`-Variablen bräuchte, die
hier (nonblocking) noch nicht gültig wären. Der Kern zieht die Werte darum direkt aus
den Wires:

```verilog
if (take_irq) begin
    ...
    deleg = irq_to_s;
    if (deleg) begin
        csr_sepc<=pc; csr_scause<={1'b1,27'd0,irq_num}; csr_stval<=0;
        ms_n=csr_mstatus; ms_n[5]=ms_n[1]; ms_n[1]=0; ms_n[8]=priv[0];
        csr_mstatus<=ms_n; priv<=PRV_S; pc<={csr_stvec[31:2],2'b00};
    end else begin
        csr_mepc<=pc; csr_mcause<={1'b1,27'd0,irq_num}; csr_mtval<=0;
        ms_n=csr_mstatus; ms_n[7]=ms_n[3]; ms_n[3]=0; ms_n[12:11]=priv;
        csr_mstatus<=ms_n; priv<=PRV_M; pc<={csr_mtvec[31:2],2'b00};
    end
    state <= S_FETCH;
end
```

Trace für `irq_timer` (Maschinen-Timer, nicht delegiert, Kern läuft in M mit MIE=1):

| Takt | state | Aktion |
|------|-------|--------|
| n | FETCH | `take_irq=1`, `irq_num=7`, `irq_to_s=0` → M-Zweig |
| n | FETCH | `mepc←pc`, `mcause←0x8000_0007`, MPIE←MIE, MIE←0, MPP←M; `priv←M`; `pc←mtvec` |
| n+1 | FETCH | erneut `S_FETCH`, jetzt `take_irq=0` (MIE=0) → holt ersten Handler-Befehl |

⚠️ **Falle – `trap_epc` ist hier der *aktuelle* `pc`, nicht `pc+4`.** Bei einem
Interrupt wurde noch kein Befehl ausgeführt (wir sind am Anfang von `S_FETCH`), also
ist das Rücksprungziel der Befehl, der *gleich* geholt worden wäre – `mepc<=pc`.
Beim `ecall` dagegen muss der Handler `mepc` um 4 erhöhen, sonst gäbe es eine
Endlosschleife (V5.6). Der Unterschied: synchron „hinter den Befehl", asynchron „vor
den Befehl".

## V5.8 Delegation: Trap nach S statt M

Normalerweise landet jeder Trap in M. Für Linux wäre es ruinös, wenn jeder
Timer-Tick und jeder (später) Seitenfehler erst über die M-Firmware müsste. Darum
die Delegation. Für **Exceptions** entscheidet `apply_trap` so:

```verilog
deleg = (priv < PRV_M) &&
        (trap_is_int ? csr_mideleg[trap_cause] : csr_medeleg[trap_cause]);
```

Für **Interrupts** ist es `irq_to_s = take_irq_s && !take_irq_m` (V5.7). Beides
führt dieselbe Bedingung zusammen:

- Delegiert wird **nur, wenn der Kern unterhalb von M läuft** (`priv < PRV_M`). Ein
  Trap, der M selbst trifft, bleibt immer in M – M delegiert nichts an sich herunter.
- Das passende Bit muss im Delegations-CSR stehen: `medeleg[cause]` (Ausnahme) bzw.
  `mideleg[cause]` (Interrupt).

```mermaid
stateDiagram-v2
    [*] --> Trap: Exception oder Interrupt
    Trap --> PruefePriv: delegierbar?
    PruefePriv --> NachM: priv == M
    PruefePriv --> PruefeBit: priv kleiner M
    PruefeBit --> NachS: medeleg/mideleg Bit = 1
    PruefeBit --> NachM: Bit = 0
    NachM: mepc,mcause,mtval; MPIE←MIE; MIE←0; MPP←priv; pc←mtvec; priv=M
    NachS: sepc,scause,stval; SPIE←SIE; SIE←0; SPP←priv0; pc←stvec; priv=S
    NachM --> [*]
    NachS --> [*]
```

Der S-Zweig von `apply_trap` ist das Spiegelbild des M-Zweigs, nur mit den S-Bits:

```verilog
if (deleg) begin                               // -> S-Mode
    csr_sepc   <= trap_epc;
    csr_scause <= {trap_is_int, 27'd0, trap_cause};
    csr_stval  <= trap_tval;
    ms_n = csr_mstatus;
    ms_n[5] = ms_n[1];        // SPIE <- SIE
    ms_n[1] = 1'b0;           // SIE  <- 0
    ms_n[8] = priv[0];        // SPP  <- vorheriger Priv (0=U, 1=S)
    csr_mstatus <= ms_n;
    priv <= PRV_S;
    pc <= {csr_stvec[31:2], 2'b00};
end
```

💡 **Warum Linux das braucht.** Mit delegiertem Supervisor-Timer-Interrupt
(`mideleg[5]`) bekommt der Linux-Scheduler seinen Tick *direkt* in `stvec`, ohne
Umweg über die SBI – der Kernel kehrt mit `sret` (V5.6) selbst zurück. Die SBI stellt
die Delegation beim Boot einmal ein; danach läuft der Scheduler-Takt praktisch
hardware-schnell ([16-sbi](16-sbi.md), K5). **Nicht** delegierbar ist `ECALL aus S`
(Code 9): Der Kern delegiert nur, solange `priv < PRV_M`, aber hält `medeleg[9]`
ohnehin auf 0 – dieser Trap *muss* zur SBI in M (sonst riefe der Kernel sich selbst).
Darum ist 9 der verlässliche Draht zur Firmware ([V4](V4-sbi-aufruf-detail.md)).

## V5.9 Die maskierten S-Sichten: sstatus, sie, sip

S-Mode darf nicht alle M-Bits sehen oder ändern. `sstatus`, `sie`, `sip` sind darum
**keine eigenen Register**, sondern maskierte Fenster auf `mstatus`/`mie`/`mip`. Die
Masken stehen als Konstanten im Code:

```verilog
localparam [31:0] SSTAT_MASK = 32'h000C0122; // MXR19,SUM18,SPP8,SPIE5,SIE1
localparam [31:0] SI_MASK    = 32'h00000222; // SEIP/SEIE9, STIP/STIE5, SSIP/SSIE1
```

Beim **Lesen** wird einfach ausgeblendet:

```verilog
12'h100: csr_rdata = csr_mstatus & SSTAT_MASK;   // sstatus
12'h104: csr_rdata = csr_mie & SI_MASK;          // sie
12'h144: csr_rdata = mip_live & SI_MASK;         // sip (aus der LIVE-Sicht!)
```

Beim **Schreiben** werden nur die Maskenbits durchgelassen, der Rest von `mstatus`
bleibt unangetastet (Read-Modify-Write in Hardware):

```verilog
12'h100: csr_mstatus <= (csr_mstatus & ~SSTAT_MASK) | (csr_wval & SSTAT_MASK);
12'h104: csr_mie     <= (csr_mie & ~SI_MASK)        | (csr_wval & SI_MASK);
```

📐 **Die Bit-Rechnung zu `SI_MASK = 0x222`.** Das sind die Bits 1, 5 und 9:
`2^1 + 2^5 + 2^9 = 2 + 32 + 512 = 0x222`. Genau die drei S-Interrupt-Paare
(SSI=1, STI=5, SEI=9). So sieht der Kernel über `sip` seine delegierten Interrupts,
aber nie die reinen Maschinen-Bits (MSIP=3, MTIP=7, MEIP=11) – die gehören M. Dass
`sip` über `mip_live & SI_MASK` gelesen wird, heißt: der Kernel sieht dort auch das
Supervisor-Timer-Bit, das die SBI nach einem delegierten Timer setzt
([V4.7](V4-sbi-aufruf-detail.md)).

## V5.10 Zwei typische Wege im Überblick

| Ereignis | `priv` vorher | int? | cause | delegiert? | landet in | Rückkehr |
|----------|---------------|------|-------|-----------|-----------|----------|
| `ecall` (Linux-SBI-Ruf) | S | 0 | 9 | nein (nie) | M (`mtvec`) | `mret` |
| illegaler Befehl in U | U | 0 | 2 | wenn `medeleg[2]` | S oder M | `sret`/`mret` |
| Maschinen-Timer | M | 1 | 7 | nein | M (`mtvec`) | `mret` |
| Supervisor-Timer | S | 1 | 5 | wenn `mideleg[5]` | S (`stvec`) | `sret` |

Alle vier durchlaufen dieselbe Maschinerie: Ursache ermitteln → delegieren oder
nicht → `*epc/*cause/*tval` sichern → `*PIE←*IE`, `*IE←0`, vorige Ebene in `*PP` →
`pc` auf `*tvec` → Ebene wechseln. Die Rückkehr dreht genau das wieder um.

## V5.11 Zusammenfassung

- Der Kern kennt **Exceptions** (synchron, in `S_EXEC`) und **Interrupts**
  (asynchron, am Anfang von `S_FETCH`); das oberste `mcause`-Bit unterscheidet sie.
- **Trap-Eintritt** (`apply_trap` bzw. die IRQ-Mini-Sequenz) sichert in *einer*
  Flanke `*epc/*cause/*tval`, rettet `*IE` nach `*PIE`, sperrt `*IE`, legt die
  vorige Ebene in `*PP` ab und springt nach `*tvec`.
- **`mret`/`sret`** stellen `*IE` aus `*PIE` wieder her, setzen `*PP` auf U zurück
  und springen nach `*epc`.
- Der **Interrupt-Pfad** verlangt vier Bedingungen (anstehend, freigegeben, global
  erlaubt, Ebene passt); `mip_live` spiegelt `irq_timer/soft/ext` in MTIP/MSIP/MEIP
  (Maske `0x888`), die Priorität ist M vor S.
- **Delegation** (`medeleg`/`mideleg`) leitet einen Trap nach S – nur wenn
  `priv < M` und das Bit gesetzt ist. Das gibt dem Linux-Scheduler seinen Timer
  direkt; `ECALL aus S` (9) bleibt immer bei der SBI in M.
- **sstatus/sie/sip** sind maskierte Sichten (`SSTAT_MASK=0x000C0122`,
  `SI_MASK=0x222`) – der Kernel sieht nur seine Bits.

---

*Siehe auch [Kapitel 10 – Privilegien, CSRs & Traps](10-privilegien-csr-traps.md)
für das Prinzip und [Vertiefung V4 – Ein SBI-Aufruf Takt für Takt](V4-sbi-aufruf-detail.md)
für die Software-Seite desselben Pfads.*
