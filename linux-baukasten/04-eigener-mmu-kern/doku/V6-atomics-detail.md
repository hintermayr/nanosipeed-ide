# V6 – Atomare Befehle (lr/sc, AMO) Takt für Takt

Dieses Kapitel ist die „Zeitlupe" der A-Extension: Wir verfolgen `lr.w`, `sc.w` und
die AMOs **Takt für Takt** durch den echten Kern `rv32ima_core.v` und sehen genau,
welches Signal wann welchen Wert trägt. [Kapitel 9](09-a-extension.md) hat das *Was*
und *Warum* erklärt – hier kommt der **Code-Durchgang am Zustandsautomaten**, mit den
realen State- und Signalnamen aus der Quelldatei.

## V6.1 Warum überhaupt atomare Befehle?

Stell dir zwei Abläufe vor (zwei Threads, oder normaler Code gegen einen Interrupt),
die denselben Zähler um eins erhöhen. In RV32I ist „erhöhen" *kein* einzelner
Befehl, sondern drei:

```
   lw   t0, (a0)     // Zähler laden      (z. B. 5)
   addi t0, t0, 1    // im Register + 1   (= 6)
   sw   t0, (a0)     // zurückschreiben   (6)
```

Wird der erste Ablauf *zwischen* `lw` und `sw` unterbrochen und der zweite macht
dasselbe, lesen beide 5, rechnen beide 6, schreiben beide 6 – obwohl 7 herauskommen
müsste. Ein Update geht verloren: **Lost Update**. Genau diese Lese-Ändere-
Schreibe-Folge muss *unteilbar (atomar)* werden, und zwar als **Hardware-Garantie**,
denn Software allein kann die Lücke nicht schließen.

💡 **Wofür Linux das braucht.** Zwei Bausteine des Kernels stehen und fallen damit:

| Baustein | braucht | im Projekt |
|----------|---------|------------|
| Spinlock | `lr.w`/`sc.w` oder `amoswap` zum verklemmungsfreien Sperren | jeder Kernel-Pfad, der eine gemeinsame Struktur anfasst |
| `atomic_t` | `amoadd`/`amoor`/… für Zähler ohne Lock | Referenzzähler, Statistik, Flags |

Das Begleit-Kernel-Modul aus [Kapitel S7](S7-kernel-modul.md) nutzt genau so ein
`atomic_t` als Zugriffszähler – der `atomic_inc(...)` dort wird vom Compiler in
einen `amoadd.w` (oder eine `lr/sc`-Schleife) übersetzt, der hier in Hardware läuft.

⚠️ Unser System hat nur *einen* Hart. Trotzdem ist `A` **Pflicht**: Linux prüft die
ISA-Zeichenkette (`riscv,isa`), glibc und der Kernel nutzen Atomics zur
Synchronisation auch gegen Interrupts, und ohne sie bootet nichts. Die Semantik muss
also stimmen, auch wenn die Reservierung real fast immer gelingt.

## V6.2 Die Signale, die wir verfolgen

Für die Traces beobachten wir diese Zustände und Signale des Kerns
([Code-Durchgang K1](K1-code-rv32i.md) zeigt das Grundgerüst):

| Signal | Bedeutung |
|--------|-----------|
| `state` | der FSM-Zustand (`S_EXEC`, `S_AMO_LD`, `S_AMO_ST`, `S_SC_ST`, …) |
| `is_amo` | `opcode==7'b0101111` – der AMO/LR/SC-Opcode |
| `f5` | `ir[31:27]` – wählt lr/sc/swap/add/… |
| `amo_f5`, `amo_rd`, `amo_addr`, `amo_data` | in `S_EXEC` gelatchte AMO-Parameter |
| `res_valid`, `res_addr` | die Reservierung für `lr`/`sc` |
| `mem_valid/addr/wdata/wstrb` | Busausgänge der CPU |
| `mem_ready/rdata` | Busantwort des Speichers |
| `regs[amo_rd]` | das Zielregister (altes Wort bzw. sc-Ergebnis) |

Die Notation wie in [Vertiefung V1](V1-datenpfad-detail.md): Jede Tabellenzeile zeigt
**einen Takt** (eine steigende Taktflanke). „→" markiert, was *bei* dieser Flanke in
ein Register geschrieben wird.

## V6.3 Dekodierung: ein Opcode, viele Operationen

Alle A-Befehle teilen sich einen Opcode. Die eigentliche Operation steckt in den
oberen fünf Bits `f5`:

```verilog
    wire [4:0] f5     = ir[31:27];                   // AMO-Funktion
    ...
    wire is_amo    = (opcode==7'b0101111);
```

Decode ist – wie im Basiskern – reine Bit-Auswahl. `f5` unterscheidet später, ob es
`lr.w` (`5'b00010`), `sc.w` (`5'b00011`) oder einer der neun AMOs ist. Alle gehen
durch denselben Zweig `if (is_amo)` im Zustand `S_EXEC`.

## V6.4 Die Parameter werden gelatcht (`S_EXEC`)

Bevor der erste Buszugriff startet, friert `S_EXEC` alles Nötige in dedizierte
Register ein:

```verilog
                end else if (is_amo) begin                     // A-Extension
                    amo_f5 <= f5; amo_rd <= rd; amo_addr <= x_rs1; amo_data <= x_rs2;
```

📐 **Warum latchen?** Decode-Signale wie `f5`, `rd`, `x_rs1`, `x_rs2` hängen an `ir`
und am Registerfile. Sobald der nächste Befehl geholt wird, ändert sich `ir` – doch
der AMO braucht seine Parameter noch in `S_AMO_LD`/`S_AMO_ST`, mehrere Takte später.
Darum kopiert der Kern sie in `amo_f5`/`amo_rd`/`amo_addr`/`amo_data`, die über die
ganze Sequenz stabil bleiben. `amo_addr` = `x_rs1` (die Zieladresse steht *direkt* in
rs1, ohne Immediate!), `amo_data` = `x_rs2` (der Operand).

Danach verzweigt `S_EXEC` nach `f5`: `sc.w` wird sofort behandelt (V6.7), alles
andere – `lr.w` und die AMOs – startet erst einen **Ladezugriff**:

```verilog
                    end else begin                             // LR.W oder AMO: erst laden
                        mem_valid <= 1'b1; mem_addr <= x_rs1; mem_wstrb <= 4'b0;
                        state <= S_AMO_LD;
                    end
```

`mem_wstrb <= 4'b0` macht das zu einem **Lesezugriff** (keine Byte-Maske gesetzt).
Adresse ist `x_rs1`. Nächster Zustand: `S_AMO_LD`.

## V6.5 Der AMO-Ablauf Schritt für Schritt

Ein AMO ist in unserem mehrzykligen Kern eine kleine Sequenz aus genau drei Phasen:
**Wort laden → `amo_compute` → zurückschreiben**. Hier der Ladezustand:

```verilog
            // AMO/LR: Ladewort da
            S_AMO_LD: if (mem_ready) begin
                mem_valid <= 1'b0;
                if (amo_rd != 5'd0) regs[amo_rd] <= mem_rdata;   // altes Wort nach rd
                if (amo_f5 == 5'b00010) begin                    // LR.W
                    res_valid <= 1'b1; res_addr <= amo_addr;
                    pc <= pc + 32'd4; state <= S_FETCH;
                end else begin                                   // AMO: neues Wort speichern
                    mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data);
                    mem_valid <= 1'b1; mem_addr <= amo_addr; mem_wstrb <= 4'b1111;
                    state <= S_AMO_ST;
                end
            end
```

Drei Dinge passieren hier bei der Flanke, auf der `mem_ready` gilt:

1. Das **alte Wort** `mem_rdata` wandert nach `regs[amo_rd]` – ein AMO liefert immer
   den *alten* Wert zurück (außer `rd==x0`, dann wird verworfen).
2. Ist es ein `lr.w` (`amo_f5==5'b00010`), ist der Befehl *fertig*: Reservierung
   setzen (V6.6), PC+4, zurück zum Fetch. Kein zweiter Buszugriff.
3. Sonst ist es ein echtes AMO: `amo_compute` rechnet aus **genau diesem**
   `mem_rdata` und `amo_data` das neue Wort, legt es *im selben Takt* in `mem_wdata`
   ab und startet den Schreibzugriff (`mem_wstrb <= 4'b1111`, alle vier Bytes).

Der Store-Zustand wartet dann nur noch die Quittung ab:

```verilog
            S_AMO_ST: if (mem_ready) begin                        // AMO-Store fertig
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                pc <= pc + 32'd4; state <= S_FETCH;
            end
```

📐 **Diagramm – der AMO als Zustandsfolge (reale States):**

```mermaid
stateDiagram-v2
    [*] --> S_EXEC
    S_EXEC --> S_AMO_LD: is_amo & kein sc<br/>mem_valid=1, mem_addr=x_rs1,<br/>mem_wstrb=0 (lesen)
    S_AMO_LD --> S_FETCH: amo_f5==00010 (LR.W)<br/>res_valid=1, res_addr=amo_addr<br/>regs[amo_rd]=mem_rdata
    S_AMO_LD --> S_AMO_ST: AMO<br/>mem_wdata=amo_compute(...,mem_rdata,...)<br/>mem_wstrb=1111 (schreiben)
    S_AMO_ST --> S_FETCH: mem_ready<br/>pc<=pc+4
```

## V6.6 Trace 1 – `amoadd.w rd, rs2, (rs1)` Takt für Takt

Nehmen wir `amoadd.w x8, x9, (x10)`: lade das Wort bei der Adresse in x10, addiere
x9 hinzu, schreibe das Ergebnis zurück, und liefere das *alte* Wort nach x8. In x10
stehe die Adresse `A`, dort der Wert `alt`, in x9 der Summand `d`.

| Takt | state | Aktion | Busse |
|------|-------|--------|-------|
| 1 | S_FETCH | Befehl anfordern | valid=1, addr=pc, wstrb=0 |
| 2 | S_FWAIT | Befehl → `ir` | ready=1, rdata=⟨amoadd⟩ |
| 3 | S_EXEC | AMO erkannt: `amo_f5<=00000`, `amo_addr<=x10`, `amo_data<=x9`; Lesezugriff starten | valid=1, addr=A, **wstrb=0** |
| 4 | S_AMO_LD | warten | — |
| 5 | S_AMO_LD | ready: `regs[x8]<=alt`; `mem_wdata<=amo_compute(00000, alt, d)` = alt+d; Schreibzugriff starten | ready=1, rdata=alt → **valid=1, addr=A, wdata=alt+d, wstrb=1111** |
| 6 | S_AMO_ST | warten auf Quittung | — |
| 7 | S_FETCH | quittiert; pc→pc+4 | ready=1 |

Rund **sieben Takte** (vgl. [V1.7](V1-datenpfad-detail.md)): Fetch, FWait, Exec, dann
je ein Lade- und ein Schreibzugriff mit Wartephase. In Takt 5 steckt die ganze
Magie – Laden, Rechnen und Schreib-Start fallen auf *eine* Flanke zusammen.

💡 Dass `addr=A` in Takt 3 *und* Takt 5 derselbe Wert ist, liegt an `amo_addr`:
in Takt 3 kommt er aus `x_rs1`, in Takt 5 aus dem gelatchten `amo_addr`. Würde man in
Takt 5 wieder `x_rs1` lesen, stünde dort längst der *nächste* Befehl.

## V6.7 Die Timing-Falle: `mem_wdata` muss im Store-Zustand schon gültig sein

⚠️ **Die reale Falle aus dem Projekt.** Beim AMO muss der *neue* Wert fertig
berechnet sein, **bevor** – genauer: *in demselben Takt, in dem* – der Schreibzustand
die Daten auf den Bus legt. Im Code steht darum beides in `S_AMO_LD`, Seite an Seite:

```verilog
                    mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data);
                    mem_valid <= 1'b1; mem_addr <= amo_addr; mem_wstrb <= 4'b1111;
```

Der Knackpunkt ist das erste Argument: `amo_compute(..., mem_rdata, ...)` rechnet aus
dem **gerade geladenen** `mem_rdata` – dem kombinatorischen Buswert, der in genau
diesem `mem_ready`-Takt anliegt. Beide Zuweisungen sind nicht-blockierend (`<=`),
übernehmen also *gemeinsam* bei der nächsten Flanke: `mem_wdata` trägt dann das neue
Wort, und `mem_wstrb=1111` schaltet den Schreibzugriff frei – synchron.

Der naive Fehlversuch (in [Kapitel 9.4](09-a-extension.md) beschrieben) rechnete das
neue Wort erst *im* Store-Zustand aus einem Register, das das alte Wort erst *nach*
dieser Flanke erhielt – also einen Takt zu spät. Ergebnis: Es wurde aus dem noch
**alten** Registerinhalt gerechnet und der falsche Wert geschrieben.

📐 **Diagramm – warum der Takt stimmt:**

```
   Takt:        4            5                         6
   state:    S_AMO_LD     S_AMO_LD                  S_AMO_ST
   mem_rdata:   -        = alt  ───┐
                                   ├─ amo_compute(alt,d) = alt+d
   mem_wdata:   ?         <── wird hier gelatcht ──>  = alt+d  (gültig am Bus!)
   mem_wstrb:  0000        0000  ──(nicht-blockierend)──>  1111
```

Hätte man `mem_wdata` erst in `S_AMO_ST` gesetzt, wäre `mem_valid`/`mem_wstrb` schon
eine Flanke vorher aktiv gewesen – der Speicher hätte einen *undefinierten*
`mem_wdata` abgegriffen. Solche „Ein-Takt-zu-früh/zu-spät"-Fehler sind typisch für
mehrzyklige Designs und ein starkes Argument für die Simulation, in der man jedes
Signal pro Takt sieht.

## V6.8 Die AMO-Operationen aus `amo_compute`

Die Verknüpfung erledigt eine kleine Funktion – hier *vollständig* aus dem Code. `o`
ist das geladene (alte) Wort, `d` der Operand `amo_data` (= rs2):

```verilog
    function [31:0] amo_compute(input [4:0] op, input [31:0] o, input [31:0] d);
        case (op)
            5'b00001: amo_compute = d;                                       // swap
            5'b00000: amo_compute = o + d;                                   // add
            5'b00100: amo_compute = o ^ d;                                   // xor
            5'b01100: amo_compute = o & d;                                   // and
            5'b01000: amo_compute = o | d;                                   // or
            5'b10000: amo_compute = ($signed(o) < $signed(d)) ? o : d;       // min
            5'b10100: amo_compute = ($signed(o) > $signed(d)) ? o : d;       // max
            5'b11000: amo_compute = (o < d) ? o : d;                         // minu
            5'b11100: amo_compute = (o > d) ? o : d;                         // maxu
            default:  amo_compute = d;
        endcase
    endfunction
```

Als Tabelle, mit dem realen `f5`-Wert und der Rechenvorschrift:

| Befehl | `f5` | neues Wort `amo_compute(o,d)` | Vergleich |
|--------|------|-------------------------------|-----------|
| `amoswap.w` | `00001` | `d` | – (überschreibt) |
| `amoadd.w` | `00000` | `o + d` | – |
| `amoxor.w` | `00100` | `o ^ d` | – |
| `amoand.w` | `01100` | `o & d` | – |
| `amoor.w` | `01000` | `o \| d` | – |
| `amomin.w` | `10000` | `($signed(o) < $signed(d)) ? o : d` | **signed** |
| `amomax.w` | `10100` | `($signed(o) > $signed(d)) ? o : d` | **signed** |
| `amominu.w` | `11000` | `(o < d) ? o : d` | **unsigned** |
| `amomaxu.w` | `11100` | `(o > d) ? o : d` | **unsigned** |

💡 **Der feine Unterschied signed/unsigned.** `amomin`/`amomax` vergleichen mit
`$signed(...)` – für sie ist `0xFFFFFFFF` die Zahl −1 und damit *kleiner* als 0.
`amominu`/`amomaxu` vergleichen roh (unsigned) – da ist `0xFFFFFFFF` der *größte*
Wert. Dieselbe Bitfolge, zwei Ergebnisse: Darum gibt es beide Varianten. In allen
Fällen gilt: Der **alte** Wert `o` geht nach `rd`, das **Ergebnis** in den Speicher.

⚠️ `amoswap` und der `default` liefern beide `d` – aber nur `amoswap` ist ein
realer Befehl; der `default`-Zweig ist bloß Verilog-Vollständigkeit und wird von
gültigem Code nie getroffen.

## V6.9 `lr.w`/`sc.w`: die Reservierung

Für das LR/SC-Paar merkt sich der Kern eine **Reservierung** in zwei Registern:

```verilog
    reg         res_valid; reg [31:0] res_addr;
```

`lr.w` läuft über *denselben* Ladepfad wie ein AMO (V6.4/V6.5), nur dass es im
Ladezustand abzweigt und statt zu schreiben die Reservierung setzt:

```verilog
                if (amo_f5 == 5'b00010) begin                    // LR.W
                    res_valid <= 1'b1; res_addr <= amo_addr;
                    pc <= pc + 32'd4; state <= S_FETCH;
                end
```

Also: Wort nach `regs[amo_rd]` (das macht die Zeile darüber für *alle* Lade-AMOs),
dann `res_valid=1` und `res_addr=amo_addr` – „ich habe diese Adresse reserviert" –
und fertig. **Kein** zweiter Buszugriff, `lr.w` ist ein reiner Ladebefehl mit
Seiteneffekt.

`sc.w` dagegen wird schon in `S_EXEC` entschieden, *bevor* ein Buszugriff startet:

```verilog
                    if (f5 == 5'b00011) begin                  // SC.W
                        if (res_valid && res_addr == x_rs1) begin
                            mem_valid <= 1'b1; mem_addr <= x_rs1; mem_wdata <= x_rs2;
                            mem_wstrb <= 4'b1111; state <= S_SC_ST;   // -> rd=0
                        end else begin
                            if (rd != 5'd0) regs[rd] <= 32'd1;        // SC fehlgeschlagen
                            res_valid <= 1'b0; pc <= npc; state <= S_FETCH;
                        end
                    end
```

Zwei Fälle, und hier liegt die ganze Semantik:

- **Reservierung gültig** (`res_valid && res_addr == x_rs1`): schreiben
  (`mem_wstrb<=4'b1111`), nach `S_SC_ST` – dort wird am Ende `rd=0` gesetzt (Erfolg).
- **Reservierung ungültig** (nie gesetzt, falsche Adresse, oder schon verbraucht):
  *nicht* schreiben, sofort `regs[rd]<=32'd1` (Misserfolg), `res_valid<=1'b0`, zurück
  zum Fetch. Kein Buszugriff.

Der Erfolgs-Abschluss liegt in einem eigenen Zustand `S_SC_ST`:

```verilog
            S_SC_ST: if (mem_ready) begin                        // SC erfolgreich
                mem_valid <= 1'b0; mem_wstrb <= 4'b0;
                if (amo_rd != 5'd0) regs[amo_rd] <= 32'd0;       // 0 = Erfolg
                res_valid <= 1'b0; pc <= pc + 32'd4; state <= S_FETCH;
            end
```

Nach dem Schreiben: `rd=0` (Erfolg), **Reservierung löschen** (`res_valid<=1'b0`),
PC+4. Wichtig: Jedes `sc.w` räumt die Reservierung auf – egal ob Erfolg oder nicht.
So kann ein zweites `sc.w` ohne neues `lr.w` nicht fälschlich gelingen.

📐 **Diagramm – die lr/sc-Reservierung:**

```mermaid
stateDiagram-v2
    [*] --> S_EXEC_lr: lr.w (f5=00010)
    S_EXEC_lr --> S_AMO_LD_lr: lesen (mem_wstrb=0)
    S_AMO_LD_lr --> S_FETCH_a: res_valid=1<br/>res_addr=amo_addr<br/>regs[rd]=mem_rdata
    S_FETCH_a --> S_EXEC_sc: ... sc.w (f5=00011)
    S_EXEC_sc --> S_SC_ST: res_valid & res_addr==x_rs1<br/>schreiben, mem_wstrb=1111
    S_EXEC_sc --> S_FETCH_b: sonst: regs[rd]=1<br/>res_valid=0 (kein Schreiben)
    S_SC_ST --> S_FETCH_c: regs[rd]=0 (Erfolg)<br/>res_valid=0
```

## V6.10 Trace 2 – ein erfolgreiches `lr.w`/`sc.w`-Paar

Typische Spinlock-Schleife: `lr.w t0, (a0)` / prüfen / `sc.w t1, t2, (a0)` /
bei `t1!=0` wiederholen. Der Erfolgsfall ohne Störung:

| Takt | state | Aktion | `res_valid`/`res_addr` | Busse |
|------|-------|--------|------------------------|-------|
| … | S_EXEC | `lr.w`: `amo_f5<=00010`, `amo_addr<=A`; Lesezugriff | (alt) | valid=1, addr=A, wstrb=0 |
| … | S_AMO_LD | ready: `regs[t0]<=alt`; Reservierung setzen; PC+4 | **→ 1 / A** | ready=1, rdata=alt |
| … | S_EXEC | `sc.w`: `res_valid && res_addr==A` ✔ → schreiben | 1 / A | valid=1, addr=A, wdata=t2, **wstrb=1111** |
| … | S_SC_ST | ready: `regs[t1]<=0` (Erfolg); Reservierung löschen; PC+4 | **→ 0** | ready=1 |

Weil zwischen `lr` und `sc` niemand die Adresse angefasst hat, bleibt `res_valid=1`
und `res_addr==A`: `sc.w` gelingt, `t1=0`, der Lock ist genommen. Hätte ein anderer
Zugriff `res_valid` gelöscht (oder wäre `sc.w` auf eine andere Adresse gegangen),
käme Takt 3 in den `else`-Zweig: `t1=1`, kein Schreiben – die Software merkt „nicht
geschafft" und versucht es erneut.

💡 **Einzel-Hart in der Praxis.** In unserem System ohne echte Nebenläufigkeit gibt
es keinen fremden Zugriff, der `res_valid` zwischen `lr` und `sc` löscht – das `sc.w`
gelingt praktisch immer im ersten Anlauf. Trotzdem muss die **korrekte Semantik**
(Reservierung setzen, prüfen, nach jedem `sc` löschen) stimmen, sonst scheitern
Kernel-Sperren subtil. Deshalb ist der `else`-Zweig und das `res_valid<=1'b0` kein
toter Code, sondern das, was Linux als Garantie erwartet.

## V6.11 Verifikation: selbstprüfend, 10/10

Ab M3 wechselt das Projekt von „differenziell gegen PicoRV32" (das keine
A-Extension kennt) zu **selbstprüfenden** Tests. Das Testprogramm führt jeden AMO und
ein LR/SC-Paar aus und prüft das Ergebnis selbst:

```
   swap, add, xor, and, or, min, max, minu, maxu  (je ein Test)
   + ein LR/SC-Paar
   = 10 Prüfungen  →  "PASS 10/10"
```

🔧 **Praxis:**

```bash
./sim_m3.sh      # erwartet: PASS 10/10
```

Jede Zeile der [`amo_compute`-Tabelle](#v68-die-amo-operationen-aus-amo_compute) hat
hier ihren eigenen Prüffall – inklusive der signed/unsigned-Grenzfälle von
`min`/`max` gegen `minu`/`maxu`, wo ein Vorzeichenfehler sofort auffiele.

## V6.12 Zusammenfassung

- Alle A-Befehle teilen `opcode==7'b0101111` (`is_amo`); `f5 = ir[31:27]` wählt die
  Operation. In `S_EXEC` werden `amo_f5`/`amo_rd`/`amo_addr`/`amo_data` **gelatcht**.
- Ein **AMO** läuft über `S_AMO_LD → S_AMO_ST`: Wort laden → `amo_compute` aus dem
  *frisch geladenen* `mem_rdata` → mit `mem_wstrb=4'b1111` zurückschreiben; der
  **alte** Wert geht nach `rd`. Rund **7 Takte**.
- ⚠️ **Timing-Falle:** `mem_wdata <= amo_compute(amo_f5, mem_rdata, amo_data)` steht
  *im selben Takt* wie `mem_valid/wstrb` – aus dem Buswert gerechnet, nicht aus einem
  erst später gültigen Register. Ein Takt Versatz = falscher Wert.
- **`lr.w`** nutzt den Ladepfad und setzt `res_valid`/`res_addr`; **`sc.w`** prüft in
  `S_EXEC`, schreibt nur bei gültiger Reservierung (`rd=0` über `S_SC_ST`), sonst
  `rd=1`, und löscht die Reservierung immer.
- Neun AMO-Operationen in `amo_compute`, inklusive **signed** `min`/`max` vs.
  **unsigned** `minu`/`maxu`.
- **A** ist Pflicht für Linux (Spinlocks, `atomic_t` – siehe [S7](S7-kernel-modul.md)),
  auch auf diesem Einzel-Hart. Selbstprüfend verifiziert: **10/10**.

---

*Hintergrund und Motivation: [Kapitel 9 – Die A-Extension](09-a-extension.md). Wie
`atomic_t` im echten Kernel-Modul diese Befehle auslöst:
[Kapitel S7 – Ein Kernel-Modul](S7-kernel-modul.md).*
