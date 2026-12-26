# K4 – Die Sv32-MMU im Code

[Kapitel 11](11-mmu-sv32.md) hat die Sv32-MMU im Prinzip erklärt, [Vertiefung
V2](V2-mmu-walk-beispiel.md) hat einen Walk mit echten Hex-Zahlen durchgerechnet.
Dieses Kapitel ist der **Code-Durchgang**: Wir gehen Zeile für Zeile durch den
MMU-Teil von `rv32ima_mmu_core.v` – die echte Quelldatei, die den Milestone M5
umsetzt. Alle Signalnamen, Zustände und Konstanten hier stammen *wörtlich* aus
dieser Datei; nichts ist erfunden.

Der Aufbau folgt K1 ([RV32I-Basiskern](K1-code-rv32i.md)): erst der Kontext, dann
die echten Code-Ausschnitte, sinnvoll gekürzt mit `...`.

## K4.1 Was die MMU tut und wo sie im Datenpfad sitzt

Der Kern aus K1 legte jede Adresse **physisch** auf den Speicherbus: `mem_addr <=
pc` beim Fetch, `mem_addr <= addr_ls` bei Load/Store. Die MMU schiebt sich genau
*zwischen* diesen Wunsch (virtuelle Adresse) und den Bus (physische Adresse). Der
Modulkopf ist derselbe PicoRV32-Bus wie immer, plus drei Interrupt-Leitungen:

```verilog
module rv32ima_mmu_core (
    input  wire        clk,
    input  wire        resetn,
    output reg         mem_valid,
    output reg         mem_instr,
    output reg  [31:0] mem_addr,
    ...
    input  wire        irq_timer,
    input  wire        irq_soft,
    input  wire        irq_ext
);
```

Die Übersetzung passiert nicht als eigener Block „neben" der CPU, sondern **mitten
in der Zustandsmaschine**: Wo der Basiskern direkt in `S_FWAIT`/`S_LWAIT`/`S_SWAIT`
sprang, schiebt der MMU-Kern bei aktiver Übersetzung zuerst einen **Page-Table-Walk**
dazwischen. Der Walker benutzt denselben einen Speicherbus wie alles andere – er hat
keinen eigenen Port. Das ist der Schlüssel zum Verständnis: Jeder PTE-Lesezugriff ist
ein ganz normaler `mem_addr/mem_valid/mem_ready`-Handshake, nur eben auf die
Seitentabellen statt auf die Nutzdaten.

> 💡 **Hintergrund.** Weil es nur einen Bus gibt, ist die MMU von Natur aus
> *sequentiell*: erst Wurzeleintrag lesen, dann (ggf.) zweiten Eintrag, dann (ggf.)
> A/D zurückschreiben, erst dann der eigentliche Zugriff. Daher die vielen neuen
> Zustände – siehe K4.4.

## K4.2 Das `satp`-Register: Schalter und Wurzelzeiger

Das Supervisor Address Translation and Protection Register `satp` ist CSR `0x180`.
Es wird wie jedes andere CSR gelesen und geschrieben:

```verilog
// aus dem CSR-Leseblock:
12'h180: csr_rdata=csr_satp;
// aus write_csr:
12'h180: csr_satp<=csr_wval;    default: ;
```

In Sv32 hat `satp` dieses Format: Bit 31 ist **MODE** (0 = „bare", keine
Übersetzung; 1 = Sv32 an), die unteren Bits sind die **PPN** der Wurzeltabelle. Der
Code greift genau diese beiden Teile ab:

```verilog
wire        trans_i = csr_satp[31] && (priv != PRV_M);
wire        trans_d = csr_satp[31] && (eff_d != PRV_M);
```

Übersetzt wird also **nur**, wenn `satp[31]` gesetzt ist *und* das wirksame Privileg
unter M-Mode liegt. Es gibt zwei getrennte Flags:

- **`trans_i`** – gilt für die Befehlsholung (Instruction-Fetch). Maßgeblich ist das
  laufende Privileg `priv`.
- **`trans_d`** – gilt für Datenzugriffe (Load/Store/AMO). Maßgeblich ist das
  *wirksame* Datenprivileg `eff_d`, nicht unbedingt `priv`:

```verilog
wire        mprv   = csr_mstatus[17];
wire [1:0]  eff_d  = mprv ? csr_mstatus[12:11] : priv;
```

Ist **MPRV** (`mstatus[17]`) gesetzt, laufen Datenzugriffe mit dem in **MPP**
(`mstatus[12:11]`) hinterlegten Privileg – so kann M-Mode-Firmware Zugriffe „wie
S/U-Mode" machen. Für den Fetch gilt MPRV nicht; darum die Trennung `trans_i`/
`trans_d`.

> ⚠️ **Falle.** M-Mode übersetzt nie (`priv != PRV_M` ist dann falsch). Unsere SBI
> läuft also physisch, der Linux-Kernel in S-Mode mit eingeschalteter MMU. Wer in
> M-Mode „vergisst", dass `satp` dort wirkungslos ist, sucht lange nach einem
> Fehler, der keiner ist.

## K4.3 Der Weg zur Wurzel: `pte1_addr`

Steht fest, dass übersetzt wird, braucht die MMU die Adresse des **Wurzeleintrags**.
Das ist Wurzelbasis (aus `satp`) plus VPN[1]·4:

```verilog
function [31:0] pte1_addr(input [31:0] va);
    pte1_addr = {csr_satp[19:0],12'b0} + {20'b0, va[31:22], 2'b0};
endfunction
```

Lies das langsam, es steckt die ganze Adress-Arithmetik darin:

- `{csr_satp[19:0],12'b0}` – die PPN der Wurzeltabelle, um 12 Bit nach links
  geschoben = physische Byte-Basis der Tabelle (jede Seite ist 4 KB = 2¹²).
- `va[31:22]` – das sind die **oberen 10 Bit** der virtuellen Adresse: **VPN[1]**.
- `{..., va[31:22], 2'b0}` – VPN[1] um 2 nach links = VPN[1]·4, weil jeder PTE
  **4 Byte** groß ist.

Das ist exakt die Rechnung aus [V2.4](V2-mmu-walk-beispiel.md) (`Wurzelbasis +
VPN[1]*4`), nur in Verilog. Der Adress-Split sieht so aus:

📐 **Diagramm – Zerlegung der virtuellen Adresse (Sv32):**

```mermaid
graph LR
    subgraph VA["virtuelle Adresse va[31:0]"]
        direction LR
        A["va[31:22]<br/>VPN[1] (10 Bit)"]
        B["va[21:12]<br/>VPN[0] (10 Bit)"]
        C["va[11:0]<br/>Offset (12 Bit)"]
    end
    A -->|"Index in Wurzeltabelle<br/>pte1_addr: va[31:22]·4"| L1["Ebene 1 (Wurzel)"]
    B -->|"Index in 2. Tabelle<br/>va[21:12]·4"| L2["Ebene 0 (Blatt)"]
    C -->|"unverändert"| PA["physische Adresse"]
```

Den Offset `va[11:0]` fasst die MMU nie an – er landet 1:1 in der physischen
Adresse. Genau das sieht man später in den `pa`-Ausdrücken (`tr_va[11:0]` bzw.
`tr_va[21:0]`).

## K4.4 Der Walker als Zustandsmaschine

Der Basiskern kannte `S_FETCH, S_FWAIT, S_EXEC, S_LWAIT, S_SWAIT`. Der MMU-Kern
erweitert die FSM; die neuen Zustände für den Walk sind:

```verilog
localparam S_FETCH=0, S_FWAIT=1, S_EXEC=2, S_LWAIT=3, S_SWAIT=4, S_DIV=5,
           S_AMO_LD=6, S_AMO_ST=7, S_SC_ST=8, S_TR_L1W=9, S_TR_L2W=10, S_TR_AD=11;
```

Drei davon gehören der MMU:

| Zustand | Bedeutung |
|---------|-----------|
| `S_TR_L1W` | Wait auf den **Ebene-1-PTE** (Wurzeleintrag) |
| `S_TR_L2W` | Wait auf den **Ebene-0-PTE** (Blatt-Eintrag der 2. Tabelle) |
| `S_TR_AD` | Wait auf das **Rückschreiben** der A/D-Bits |

Der Einstieg in den Walk erfolgt aus `S_FETCH` (für Befehle) und aus `S_EXEC` (für
Daten). In beiden Fällen wird die Wurzeladresse angelegt und nach `S_TR_L1W`
gewechselt. Beispiel Fetch:

```verilog
end else if (trans_i) begin
    tr_va<=pc; tr_after<=TA_FETCH; tr_acc<=2'd0; tr_eff<=priv;
    tr_leafaddr<=pte1_addr(pc);
    mem_valid<=1; mem_instr<=0; mem_addr<=pte1_addr(pc); mem_wstrb<=0; state<=S_TR_L1W;
end else begin
    mem_valid<=1; mem_instr<=1; mem_addr<=pc; mem_wstrb<=0; state<=S_FWAIT;
end
```

Beachte: `mem_instr<=0` – der PTE-Lesezugriff ist *kein* Befehlsabruf, sondern ein
Datenzugriff auf die Tabelle (das ist später für Caches/Debug wichtig). Nur der
„echte" Fetch setzt `mem_instr<=1`.

Vor dem Walk legt die FSM in Hilfsregistern fest, was *nach* dem Walk passieren soll:

```verilog
reg [31:0] tr_va; reg [2:0] tr_after; reg [1:0] tr_acc,tr_eff;
reg [31:0] tr_leafaddr, tr_pa_reg;
localparam TA_FETCH=0,TA_LOAD=1,TA_STORE=2,TA_AMO=3,TA_SC=4;
```

- `tr_va` – die zu übersetzende virtuelle Adresse (merken, weil `pc`/`addr_ls` sich
  ändern könnten und wir sie bei einem Fault als `stval` brauchen).
- `tr_after` – was nach erfolgreicher Übersetzung dran ist (`TA_FETCH`, `TA_LOAD`,
  `TA_STORE`, `TA_AMO`, `TA_SC`).
- `tr_acc` – die Zugriffsart: **0 = fetch, 1 = load, 2 = store** (steuert die
  Rechteprüfung und den Fault-Code).
- `tr_eff` – das wirksame Privileg für die Rechteprüfung.
- `tr_leafaddr` – Adresse des aktuellen PTE (für das A/D-Rückschreiben).

📐 **Diagramm – der Walk als Zustandsmaschine (reale State-Namen):**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_TR_L1W: trans_i & kein IRQ\n(mem_addr = pte1_addr(pc))
    S_FETCH --> S_FWAIT: keine Übersetzung
    S_EXEC --> S_TR_L1W: trans_d (Load/Store/AMO/SC)
    S_EXEC --> S_LWAIT: Load ohne Übersetzung
    S_EXEC --> S_SWAIT: Store ohne Übersetzung

    S_TR_L1W --> S_TR_L2W: PTE = Zeiger\n(nächste Ebene lesen)
    S_TR_L1W --> dispatch: PTE = Blatt (4 MB)\nRechte ok, A/D ok
    S_TR_L1W --> S_TR_AD: Blatt, aber A/D fehlt
    S_TR_L1W --> fault: ungültig / misaligned / Rechte

    S_TR_L2W --> dispatch: PTE = Blatt (4 KB)\nRechte ok, A/D ok
    S_TR_L2W --> S_TR_AD: Blatt, aber A/D fehlt
    S_TR_L2W --> fault: ungültig / kein Blatt / Rechte

    S_TR_AD --> dispatch: A/D zurückgeschrieben

    dispatch --> S_FWAIT: TA_FETCH
    dispatch --> S_LWAIT: TA_LOAD
    dispatch --> S_SWAIT: TA_STORE
    fault --> S_FETCH: Page-Fault-Trap (mcause 12/13/15)
```

„dispatch" und „fault" sind keine echten Zustände, sondern die Tasks
`do_dispatch` bzw. `page_fault` – sie führen zu den eingezeichneten echten
Zuständen. Die AMO/SC-Pfade (`TA_AMO`→`S_AMO_LD`, `TA_SC`→`S_SC_ST`) sind der
Übersicht halber weggelassen.

## K4.5 Ebene 1 lesen: Zeiger, Blatt oder Fault?

Jetzt das Herzstück. In `S_TR_L1W` liegt der Wurzel-PTE auf `mem_rdata`:

```verilog
S_TR_L1W: if (mem_ready) begin
    mem_valid<=1'b0;
    if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]))
        page_fault(tr_acc, tr_va);
    else if (mem_rdata[1] || mem_rdata[3]) begin           // Leaf (4-MB-Superpage)
        if (mem_rdata[19:10] != 10'd0) page_fault(tr_acc, tr_va);  // misaligned
        else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:20], tr_va[21:0]});
    end else begin                                          // Zeiger -> Ebene 0
        tr_leafaddr <= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
        mem_valid<=1; mem_instr<=0; mem_wstrb<=0;
        mem_addr<= {mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0};
        state<=S_TR_L2W;
    end
end
```

Die Prüf-Reihenfolge ist exakt die der RISC-V-Spezifikation:

1. **Gültig?** `mem_rdata[0]` ist das **V-Bit**. Ist es 0 → Page-Fault. Zusätzlich
   gilt die reservierte Kombination **W=1, R=0** als ungültig: `mem_rdata[2] &&
   !mem_rdata[1]` (Bit 2 = W, Bit 1 = R).
2. **Blatt oder Zeiger?** Ein **Blatt** hat mindestens R oder X gesetzt:
   `mem_rdata[1] || mem_rdata[3]` (Bit 1 = R, Bit 3 = X). Sonst ist es ein **Zeiger**
   auf die nächste Tabelle.
3. Bei einem **Blatt auf Ebene 1** entsteht eine **4-MB-Megapage**. Dann muss PPN[0]
   null sein, sonst ist die Megapage falsch ausgerichtet: `mem_rdata[19:10] != 10'd0`
   → Page-Fault (misaligned superpage).

Die physische Adresse einer **4-MB-Megapage** setzt sich so zusammen:

```verilog
{mem_rdata[29:20], tr_va[21:0]}
```

PPN[1] (Bits 29:20 des PTE) bildet die oberen 10 Bit, die **unteren 22 Bit kommen
unverändert aus der virtuellen Adresse** (`tr_va[21:0]` = VPN[0] + Offset). Das ist
die „Megapage-Abkürzung" aus [V2.8](V2-mmu-walk-beispiel.md).

Ist der Eintrag ein **Zeiger**, berechnet der Code die Adresse des Ebene-0-PTE –
dieselbe Arithmetik wie `pte1_addr`, nur mit der PTE-PPN als Basis und `tr_va[21:12]`
(= VPN[0]) als Index:

```verilog
{mem_rdata[29:10],12'b0} + {20'b0, tr_va[21:12], 2'b0}
```

`mem_rdata[29:10]` sind die **20 PPN-Bits** des PTE. `tr_va[21:12]` ist VPN[0], ·4
für die 4-Byte-Einträge.

## K4.6 Ebene 0 lesen: nur noch Blatt erlaubt

In `S_TR_L2W` liegt der Blatt-PTE auf `mem_rdata`. Auf der zweiten (letzten) Ebene
*muss* der Eintrag ein Blatt sein – ein weiterer Zeiger wäre ungültig:

```verilog
S_TR_L2W: if (mem_ready) begin
    mem_valid<=1'b0;
    if (!mem_rdata[0] || (mem_rdata[2] && !mem_rdata[1]) || !(mem_rdata[1]||mem_rdata[3]))
        page_fault(tr_acc, tr_va);
    else leaf_finish(mem_rdata, tr_leafaddr, {mem_rdata[29:10], tr_va[11:0]});
end
```

Dieselben V- und W/R-Prüfungen wie auf Ebene 1, plus die neue Bedingung
`!(mem_rdata[1]||mem_rdata[3])`: Ist weder R noch X gesetzt (also ein Zeiger statt
Blatt), gibt es keinen Platz mehr für eine dritte Ebene → **Page-Fault**.

Die physische Adresse der **4-KB-Seite**:

```verilog
{mem_rdata[29:10], tr_va[11:0]}
```

Die vollen 20 PPN-Bits aus dem PTE plus die **unteren 12 Bit** der virtuellen Adresse
(`tr_va[11:0]` = der unveränderte Offset). Genau das Ergebnis aus
[V2.6](V2-mmu-walk-beispiel.md): `0x137000 | 0x234`.

Der Unterschied 4 MB ↔ 4 KB steckt also allein darin, *wie viele untere Bits* aus
der VA übernommen werden – 22 Bit bei der Megapage, 12 Bit bei der normalen Seite:

| Seitentyp | gefunden in | PPN aus PTE | Offset aus VA | physische Adresse |
|-----------|-------------|-------------|---------------|-------------------|
| 4-MB-Megapage | `S_TR_L1W` (Leaf) | `pte[29:20]` | `tr_va[21:0]` (22 Bit) | `{pte[29:20], tr_va[21:0]}` |
| 4-KB-Seite | `S_TR_L2W` (Leaf) | `pte[29:10]` | `tr_va[11:0]` (12 Bit) | `{pte[29:10], tr_va[11:0]}` |

## K4.7 Der Aufbau eines PTE im Code

Aus den obigen Bit-Zugriffen lässt sich das PTE-Format vollständig rekonstruieren –
es ist nirgends als „Struct" definiert, sondern lebt in diesen `mem_rdata[...]`-
Indizes:

| Bit(s) | Name | im Code |
|--------|------|---------|
| 0 | **V** – Valid | `mem_rdata[0]`, `!pte[0]` → Fault |
| 1 | **R** – Read | `mem_rdata[1]`, Teil der Leaf-Erkennung |
| 2 | **W** – Write | `mem_rdata[2]`, `pte[2]` für Store-Recht |
| 3 | **X** – eXecute | `mem_rdata[3]`, `pte[3]` für Fetch-Recht |
| 4 | **U** – User | `pte[4]` in `perm_ok` |
| 6 | **A** – Accessed | `pte[6]` – A/D-Rückschreiben |
| 7 | **D** – Dirty | `pte[7]` – A/D-Rückschreiben |
| 10..29 | **PPN** | `mem_rdata[29:10]` (4 KB), `[29:20]` (4 MB) |

Die Prüf-Reihenfolge an einem Blatt fasst die Task `leaf_finish` zusammen:

```verilog
task leaf_finish(input [31:0] pte, input [31:0] pteaddr, input [31:0] pa); begin
    if (!perm_ok(pte, tr_acc, tr_eff)) page_fault(tr_acc, tr_va);
    else if (!pte[6] || (tr_acc==2'd2 && !pte[7])) begin   // A/D setzen -> rückschreiben
        mem_valid<=1; mem_instr<=0; mem_addr<=pteaddr; mem_wstrb<=4'hF;
        mem_wdata<= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
        tr_pa_reg<=pa; state<=S_TR_AD;
    end else do_dispatch(pa);
end endtask
```

Erst **Rechte** (`perm_ok`), dann **A/D** (`pte[6]`/`pte[7]`), dann **Dispatch**.
Reihenfolge ist wichtig: Wer kein Zugriffsrecht hat, bekommt einen Fault, *bevor*
überhaupt A/D angefasst würde.

## K4.8 Rechteprüfung: R/W/X, U, SUM und MXR

Die Rechteprüfung ist eine eigene Funktion. Sie ist dicht, aber vollständig:

```verilog
function perm_ok(input [31:0] pte, input [1:0] acc, input [1:0] ep);
    reg base, u;
    begin
        u = pte[4];
        base = (acc==2'd0)? pte[3] : (acc==2'd2)? pte[2] : (pte[1] | (csr_mstatus[19]&pte[3]));
        if (ep==PRV_U)      perm_ok = base & u;
        else if (ep==PRV_S) perm_ok = u ? (base & (acc!=2'd0) & csr_mstatus[18]) : base;
        else                perm_ok = base;  // M (nur mit MPRV erreichbar)
    end
endfunction
```

Schritt 1 – das passende Basisrecht je Zugriffsart (`acc`):

- **Fetch** (`acc==0`): braucht **X** → `pte[3]`.
- **Store** (`acc==2`): braucht **W** → `pte[2]`.
- **Load** (`acc==1`, sonst): braucht **R** → `pte[1]`, **oder** – wenn **MXR**
  (`csr_mstatus[19]`) gesetzt ist – reicht **X**: `pte[1] | (csr_mstatus[19]&pte[3])`.
  MXR = „Make eXecutable Readable": nur-ausführbare Seiten dürfen dann auch gelesen
  werden.

Schritt 2 – das Privileg (`ep`, das wirksame `tr_eff`):

- **U-Mode** (`PRV_U`): nur, wenn das Basisrecht da *und* die Seite eine User-Seite
  ist: `base & u`.
- **S-Mode** (`PRV_S`): hängt vom U-Bit ab.
  - Ist es eine **Kernel-Seite** (`u==0`): einfach `base`.
  - Ist es eine **User-Seite** (`u==1`): S-Mode darf da normalerweise *nicht* hin.
    Nur wenn **SUM** (`csr_mstatus[18]`, „permit Supervisor User Memory access")
    gesetzt ist – und selbst dann **nie ausführen**: `base & (acc!=2'd0) &
    csr_mstatus[18]`. Der Teil `acc!=2'd0` verbietet den Fetch (acc==0) von
    User-Seiten aus S-Mode kategorisch; das ist die „execute never from S"-Regel.
- **M-Mode**: `base` ohne weitere Einschränkung – erreichbar nur über MPRV (siehe
  K4.2), sonst würde gar nicht übersetzt.

> 💡 **Hintergrund.** SUM und MXR sind genau die Schalter, mit denen der Linux-Kernel
> kontrolliert auf User-Speicher zugreift (z. B. `copy_from_user`). Ohne SUM wäre
> jeder solche Zugriff ein Fault – das schützt den Kernel vor versehentlichen
> User-Pointer-Dereferenzierungen.

## K4.9 Wann welcher Page-Fault entsteht

Schlägt irgendeine Prüfung fehl, ruft der Code `page_fault(acc, va)` auf. Die Task
baut den Trap und wählt den Code anhand der Zugriffsart:

```verilog
task page_fault(input [1:0] acc, input [31:0] va); begin
    trap_is_int=1'b0; trap_tval=va; trap_epc=pc;
    trap_cause = (acc==2'd0)?4'd12:(acc==2'd2)?4'd15:4'd13;
    apply_trap;
end endtask
```

Die Fehladresse (`va`, also `tr_va`) landet als `trap_tval` im `stval`/`mtval`, die
Rücksprungadresse `pc` im `sepc`/`mepc`. Die Ursache:

| `acc` | Zugriffsart | `mcause`/`scause` | Name (RISC-V) |
|-------|-------------|-------------------|---------------|
| 0 | Fetch | **12** | Instruction Page Fault |
| 1 | Load | **13** | Load Page Fault |
| 2 | Store/AMO/SC | **15** | Store/AMO Page Fault |

Diese Codes entstehen an mehreren Stellen im Walk – alle rufen dieselbe Task:

- **Ebene 1** (`S_TR_L1W`): V=0, reservierte Kombination W=1/R=0, oder misaligned
  4-MB-Megapage (`mem_rdata[19:10] != 0`).
- **Ebene 0** (`S_TR_L2W`): V=0, W=1/R=0, oder kein Blatt (R=X=0).
- **`leaf_finish`**: Rechteverletzung (`!perm_ok`).

Über `apply_trap` entscheidet `medeleg`/`mideleg`, ob der Fault nach S- oder M-Mode
geht (Delegation) – das ist dieselbe Trap-Logik wie bei allen anderen Exceptions und
in [Kapitel 10](10-privilegien-csr-traps.md) beschrieben.

## K4.10 A/D-Bits zurückschreiben

Nur Rechte zu prüfen genügt Linux nicht – es will wissen, *ob* und *wie* eine Seite
benutzt wurde (für Swapping und Copy-on-Write). Dafür die Bits **A** (Accessed) und
**D** (Dirty). Unsere MMU setzt sie in Hardware, siehe `leaf_finish`:

```verilog
else if (!pte[6] || (tr_acc==2'd2 && !pte[7])) begin   // A/D setzen -> rückschreiben
    mem_valid<=1; mem_instr<=0; mem_addr<=pteaddr; mem_wstrb<=4'hF;
    mem_wdata<= pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0);
    tr_pa_reg<=pa; state<=S_TR_AD;
end else do_dispatch(pa);
```

Die Bedingung zum Rückschreiben:

- **A fehlt** (`!pte[6]`) – jeder übersetzte Zugriff setzt A.
- **oder** es ist ein **Store** und **D fehlt** (`tr_acc==2'd2 && !pte[7]`) – nur
  Schreibzugriffe setzen D.

Das neue PTE-Wort: `pte | 32'h40 | ((tr_acc==2'd2)?32'h80:32'h0)` – `0x40` setzt Bit
6 (A), `0x80` setzt Bit 7 (D), und zwar nur bei Store. Geschrieben wird an
`pteaddr` (= der gemerkte `tr_leafaddr`), mit voller Byte-Maske `4'hF`.

Danach geht es nach `S_TR_AD`, das nur die Schreib-Quittung abwartet und dann den
eigentlichen Zugriff startet:

```verilog
S_TR_AD: if (mem_ready) begin
    mem_valid<=1'b0; mem_wstrb<=4'b0; do_dispatch(tr_pa_reg);
end
```

`tr_pa_reg` ist die zuvor berechnete physische Adresse, die über das A/D-Schreiben
hinweg gemerkt wurde. `do_dispatch` leitet schließlich zum echten Zugriff:

```verilog
task do_dispatch(input [31:0] pa); begin
    case (tr_after)
        TA_FETCH: begin mem_valid<=1;mem_instr<=1;mem_addr<=pa;mem_wstrb<=0; state<=S_FWAIT; end
        TA_LOAD:  begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wstrb<=0; state<=S_LWAIT; end
        TA_STORE: begin mem_valid<=1;mem_instr<=0;mem_addr<=pa;mem_wdata<=st_wdata;mem_wstrb<=st_wstrb; state<=S_SWAIT; end
        ...
    endcase
end endtask
```

Erst *hier* wird für `TA_FETCH` wieder `mem_instr<=1` gesetzt, und die FSM landet in
den altbekannten Zuständen `S_FWAIT`/`S_LWAIT`/`S_SWAIT` aus K1 – als wäre nie etwas
dazwischen gewesen. Für die restlichen Zustände (Decode, ALU, Write-Back) ist die
MMU **vollständig transparent**: Sie liefert am Ende nur eine physische Adresse.

> 🔧 **Praxis.** Dieses Hardware-A/D-Rückschreiben ist Luxus: Viele einfache RISC-V-
> Kerne werfen bei fehlendem A/D stattdessen einen Page-Fault und überlassen das
> Setzen der Software. Unser Kern erledigt es selbst – ein Komfort, der dem Kernel
> Arbeit (und Fault-Handler-Code) erspart.

## K4.11 PTE-Zugriffe sind physisch – und es gibt keine TLB

Zwei Eigenschaften, die man im Code direkt sieht und die Konsequenzen haben.

**PTE-Zugriffe sind physisch.** Beim Lesen des Wurzeleintrags geht `mem_addr` direkt
auf `pte1_addr(pc)` – ohne erneute Übersetzung. Dasselbe beim Zeiger-Folgen und beim
A/D-Rückschreiben. Die Seitentabellen liegen also an **physischen** Adressen im RAM,
und der Kernel muss sie dort auch so anlegen. Das ist Sv32-konform (die Walker-
Zugriffe sind per Definition physisch).

**Es gibt keine TLB.** Nirgends im Code wird eine Übersetzung zwischengespeichert –
jeder `S_FETCH` mit `trans_i` und jeder Datenzugriff mit `trans_d` läuft den
*vollständigen* Walk neu. Konsequenz:

- Ein einfacher `lw` aus User-Mode kostet **drei Speicherzugriffe** statt einem:
  Wurzel-PTE lesen, Blatt-PTE lesen, Daten lesen – plus evtl. ein viertes
  A/D-Rückschreiben.
- Das ist langsam, aber **einfach und korrekt**: kein Invalidieren (`sfence.vma`
  wird zum No-Op, weil nichts gecacht ist), keine Kohärenz-Probleme.

Für ein Lernprojekt ist das die richtige Wahl; eine TLB wäre die naheliegendste
spätere Optimierung ([Kapitel 11.7](11-mmu-sv32.md), [V2.9](V2-mmu-walk-beispiel.md)).

> ⚠️ **Falle.** Weil die Tabellen im physischen RAM liegen und der Walker sie roh
> liest, müssen sie *vor* dem ersten Zugriff korrekt initialisiert sein. Liegt eine
> Tabelle im BSS, das in der Simulation zunächst undefiniert ist, „liest" der Walker
> Zufallswerte und erzeugt scheinbar grundlose Faults – siehe die Falle in
> [Kapitel 11.8](11-mmu-sv32.md).

## K4.12 Der ganze Walk in einem Satz

Zusammengefasst, am Code entlang: Bei `satp[31]=1` und Privileg unter M fängt die FSM
jeden Fetch (`trans_i`) und jeden Datenzugriff (`trans_d`) ab, legt die Wurzeladresse
`pte1_addr` an (`S_TR_L1W`), liest den PTE, folgt bei einem Zeiger zur zweiten Ebene
(`S_TR_L2W`), prüft an einem Blatt Gültigkeit, Ausrichtung, Rechte (`perm_ok` mit
SUM/MXR), setzt bei Bedarf A/D zurück (`S_TR_AD`) und legt erst dann die übersetzte
**physische** Adresse über `do_dispatch` auf den Bus. Jede Verletzung führt über
`page_fault` zu `mcause` 12/13/15 mit der Fehladresse in `tval`. Keine TLB, jeder
Zugriff läuft den vollen Walk.

Das sind, wie beim RV32I-Kern in K1, keine Black Boxes – nur ein paar Funktionen,
Tasks und drei zusätzliche Zustände, die sich sauber in die bestehende FSM einfügen.

---

*Weiter mit [K5 – Code-Durchgang: CLINT & PLIC](K5-code-clint-plic.md). Theorie und
ein durchgerechnetes Beispiel: [Kapitel 11](11-mmu-sv32.md) und
[Vertiefung V2](V2-mmu-walk-beispiel.md); der Basiskern: [K1](K1-code-rv32i.md).*
