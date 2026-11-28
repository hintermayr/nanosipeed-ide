# V10 – Multiplizieren und Dividieren in Hardware (M-Extension) Takt für Takt

[Kapitel 8](08-m-extension.md) hat erklärt, *was* die M-Extension kann. Diese
Vertiefung ist die „Zeitlupe": Wir verfolgen `mul` und `div` **Takt für Takt**
durch den echten Kern `rv32im_core.v` und sehen genau, welches Signal wann welchen
Wert trägt. Der große Kontrast: Multiplizieren ist in **einem** Takt fertig,
Dividieren braucht **über dreißig**. Warum, das zeigt der Code selbst.

Alle Signal- und Zustandsnamen in diesem Kapitel sind wörtlich aus
`rv32im_core.v` zitiert – nichts ist erfunden.

## V10.1 Die acht M-Befehle

Die M-Extension sind acht R-Format-Befehle (Register × Register → Register). Der
Kern erkennt sie an einer einzigen Bedingung:

```verilog
wire is_op     = (opcode==7'b0110011);
wire is_opimm  = (opcode==7'b0010011);
wire is_muldiv = is_op && (f7==7'b0000001);     // M-Extension
```

Also: OP-Opcode **plus** `funct7 == 0000001`. Welcher der acht Befehle gemeint ist,
steht dann allein in `f3` (funct3):

| `f3` | Befehl | Bedeutung | Pfad im Kern |
|------|--------|-----------|--------------|
| `000` | `MUL` | untere 32 Bit von a·b | Multiplizierer, 1 Takt |
| `001` | `MULH` | obere 32 Bit, **signed × signed** | Multiplizierer, 1 Takt |
| `010` | `MULHSU` | obere 32 Bit, **signed × unsigned** | Multiplizierer, 1 Takt |
| `011` | `MULHU` | obere 32 Bit, **unsigned × unsigned** | Multiplizierer, 1 Takt |
| `100` | `DIV` | Quotient a÷b, signiert | Dividierer `S_DIV`, ~33 Takte |
| `101` | `DIVU` | Quotient a÷b, unsigniert | Dividierer `S_DIV`, ~33 Takte |
| `110` | `REM` | Rest a mod b, signiert | Dividierer `S_DIV`, ~33 Takte |
| `111` | `REMU` | Rest a mod b, unsigniert | Dividierer `S_DIV`, ~33 Takte |

Zwei Bits von `f3` steuern die ganze Logik: **`f3[2]`** trennt Multiplizieren (`0xx`)
von Dividieren (`1xx`), **`f3[1]`** trennt bei der Division `DIV`/`DIVU` (`10x`) von
`REM`/`REMU` (`11x`). Beide Bits tauchen gleich im Code wieder auf.

💡 **Warum vier `MUL`-Varianten?** Ein 32×32-Produkt ist **64 Bit** breit. `MUL`
liefert die untere Hälfte, die drei `MULH*`-Befehle die obere – und für die obere
Hälfte ist es entscheidend, ob die Operanden vorzeichenbehaftet gelesen werden
(siehe [Kapitel 6](06-riscv-isa.md)).

## V10.2 Der Multiplizierer: drei Produkte parallel, ein Takt

Der Multiplizierer ist reine Kombinatorik. Der Kern rechnet alle drei nötigen
Vorzeichen-Kombinationen **gleichzeitig** mit Verilogs `*`:

```verilog
// ---- Multiplizierer (1 Takt) ----
wire [63:0]        m_uu = x_rs1 * x_rs2;                            // u*u
wire signed [63:0] m_ss = $signed(x_rs1) * $signed(x_rs2);         // s*s
wire signed [64:0] m_su = $signed(x_rs1) * $signed({1'b0, x_rs2}); // s*u
```

- **`m_uu`** – beide Operanden unsigned. Liefert sowohl das untere Wort für `MUL`
  als auch das obere für `MULHU`.
- **`m_ss`** – beide als `$signed` interpretiert. Oberes Wort = `MULH`.
- **`m_su`** – `x_rs1` signiert, `x_rs2` **unsigniert** (durch `{1'b0, x_rs2}` auf
  33 Bit genullt, damit `$signed` das Vorzeichenbit nicht fälschlich sieht).
  Oberes Wort = `MULHSU`. Deshalb ist `m_su` 65 Bit breit: ein signierter 32-Bit-
  Wert mal einem 33-Bit-Nichtnegativwert.

Ein nachgeschalteter `case` über `f3` pickt die richtige Hälfte heraus:

```verilog
reg [31:0] mul_res;
always @* begin
    case (f3)
        3'b000: mul_res = m_uu[31:0];     // MUL
        3'b001: mul_res = m_ss[63:32];    // MULH
        3'b010: mul_res = m_su[63:32];    // MULHSU
        3'b011: mul_res = m_uu[63:32];    // MULHU
        default: mul_res = 32'd0;
    endcase
end
```

Beachte die Finesse: `MUL` nimmt `m_uu[31:0]`, obwohl es eigentlich der „signierte"
`mul`-Befehl ist. Das ist korrekt – die **unteren** 32 Bit eines Produkts sind
unabhängig vom Vorzeichen identisch (Zweierkomplement-Arithmetik ist modulo 2³²
dieselbe). Darum reicht `m_uu` für `MUL`, und man spart einen eigenen Multiplizierer.

📐 **Diagramm – der Multiplizierer-Datenpfad (Diagramm 1):**

```
   x_rs1 ─┬─────────────► [ * ]  ──► m_uu [63:0]  ─┬─► [63:32] ─► MULHU  (f3=011)
          │        x_rs2 ─┘  (u*u)                 └─► [31:0]  ─► MUL    (f3=000)
          │
          ├─► $signed ──► [ * ]  ──► m_ss [63:0]  ────► [63:32] ─► MULH   (f3=001)
          │   $signed ──┘  (s*s)
          │
          └─► $signed ──► [ * ]  ──► m_su [64:0]  ────► [63:32] ─► MULHSU (f3=010)
       {1'b0,x_rs2} ──► $signed ─┘  (s*u)
                                                   mul_res ◄── case(f3) ──┘
```

Drei `*` nebeneinander wirken verschwenderisch, sind es aber nicht: Die Synthese
bildet jedes `*` auf einen **DSP-Hartblock** des FPGA ab (`MULT36X36` beim GW2AR,
siehe [Kapitel 2](02-fpga-grundlagen.md)). DSP-Blöcke sind im Chip ohnehin vorhanden;
sie zu nutzen kostet keine LUTs und rechnet das Produkt in einem einzigen
Taktzyklus. Der `case` ist nur ein 4:1-Multiplexer.

### V10.3 `MUL` Takt für Takt

Weil `mul_res` kombinatorisch schon bereitsteht, braucht Multiplizieren **keinen
eigenen Zustand**. Der Befehl läuft durch dieselbe FSM wie ein `add`. In `S_EXEC`
fällt er in den OP-Zweig:

```verilog
7'b0110011: begin wb = is_muldiv ? mul_res : alu; wb_en = 1'b1; end
```

Ist `is_muldiv` gesetzt, kommt der Rückschreibwert `wb` aus `mul_res` statt aus der
normalen `alu`. Danach greift derselbe Standard-Abschluss wie bei jedem
Rechenbefehl:

```verilog
end else begin
    if (wb_en && rd != 5'd0) regs[rd] <= wb;
    pc <= npc; state <= S_FETCH;
end
```

Trace für `MUL x7, x5, x6` (mit `x5=6`, `x6=7`, Befehl bei PC `0x100`):

| Takt | `state` | Aktion | Signale |
|------|---------|--------|---------|
| 1 | `S_FETCH` | Befehl anfordern | `mem_valid=1, mem_addr=0x100` |
| 2 | `S_FWAIT` | Befehl da → `ir` | `mem_ready=1, mem_rdata=⟨mul-Wort⟩` |
| 3 | `S_EXEC` | `is_muldiv=1`; `mul_res=m_uu[31:0]=42` → `wb`; **`regs[7]=42`**; `pc→0x104` | — |
| 4 | `S_FETCH` | nächster Befehl | `mem_addr=0x104` |

**Drei Takte** – exakt so schnell wie ein `ADDI` ([Vertiefung V1](V1-datenpfad-detail.md)).
Der DSP-Block macht die Arbeit innerhalb von Takt 3, parallel zur restlichen
Decode-Logik.

## V10.4 Der Dividierer: der iterative restoring-Algorithmus

Für Division gibt es keinen „`/`-DSP-Block". Der Kern baut einen klassischen
**restoring divider**, der Bit für Bit arbeitet – genau wie schriftliche Division
per Hand, nur binär. Das kostet einen eigenen Zustand `S_DIV` und 32 Iterationen.

### V10.4.1 Die Zustandsregister des Dividierers

```verilog
// ---- Dividierer-Zustand (iterativ, restoring) ----
reg [32:0] dvd_rem;               // Rest-Register (33 Bit, für den Schiebe-Übertrag)
reg [31:0] dvd_quo, dvd_div;      // Quotient-Schieberegister, Divisor
reg [5:0]  dvd_cnt;               // Iterationszähler (32 → 0)
reg        dvd_neg_q, dvd_neg_r, dvd_is_rem;   // Vorzeichen-/Modus-Merker
reg [4:0]  dvd_rd;                // gemerktes Zielregister
reg [32:0] r2; reg [31:0] q2;     // Schritt-Temporäre (kombinatorisch im Takt)
```

`dvd_quo` hat eine Doppelrolle: Anfangs steht der **Dividend** darin, und mit jeder
Iteration wird er nach links herausgeschoben, während von rechts die **Quotientenbits**
nachrücken. Nach 32 Iterationen ist der Dividend komplett verbraucht und `dvd_quo`
enthält nur noch den Quotienten – ein eleganter Trick, der zwei Register spart.

### V10.4.2 Vorzeichen abtrennen (vor dem Start)

Der restoring-Algorithmus rechnet nur mit nichtnegativen Zahlen. Darum werden
signierte Operanden **vor** dem Start in ihren Betrag umgewandelt:

```verilog
wire sg = (f3==3'b100) || (f3==3'b110);            // DIV/REM signiert
wire [31:0] ua = (sg && x_rs1[31]) ? (~x_rs1 + 1'b1) : x_rs1;
wire [31:0] ub = (sg && x_rs2[31]) ? (~x_rs2 + 1'b1) : x_rs2;
```

`sg` ist genau dann wahr, wenn der Befehl die signierte Variante ist (`DIV`=`100`
oder `REM`=`110`; die unsignierten `DIVU`/`REMU` haben `f3[0]=1`). `ua`/`ub` sind die
Beträge (`~x + 1` ist die Zweierkomplement-Negation). Das Vorzeichen des Ergebnisses
wird separat gemerkt und erst am Ende wieder aufgeprägt – dazu gleich mehr.

### V10.4.3 Der Übergang `S_EXEC → S_DIV`

Trifft `S_EXEC` auf einen Divisionsbefehl (`is_muldiv && f3[2]`), lädt es die
Startwerte und springt in den Iterationszustand:

```verilog
end else if (is_muldiv && f3[2]) begin         // DIV/DIVU/REM/REMU
    if (x_rs2 == 32'd0) begin
        ...                                     // Sonderfall, siehe V10.6
    end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin
        ...                                     // Sonderfall, siehe V10.6
    end else begin                              // iterative Division starten
        dvd_rem <= 33'd0; dvd_quo <= ua; dvd_div <= ub; dvd_cnt <= 6'd32;
        dvd_neg_q <= sg && (x_rs1[31] ^ x_rs2[31]);
        dvd_neg_r <= sg && x_rs1[31];
        dvd_is_rem <= f3[1]; dvd_rd <= rd;
        state <= S_DIV;
    end
end
```

Die Vorzeichen-Regeln nach RISC-V-Spec, direkt am Code:
- **`dvd_neg_q`** – der Quotient ist negativ, wenn die Operanden **unterschiedliche**
  Vorzeichen haben (`x_rs1[31] ^ x_rs2[31]`).
- **`dvd_neg_r`** – der Rest trägt immer das Vorzeichen des **Dividenden**
  (`x_rs1[31]`), nie das des Divisors.
- **`dvd_is_rem`** = `f3[1]` – merkt, ob am Ende Quotient oder Rest zurückgeht.
- **`dvd_rd`** – das Zielregister wird gemerkt, weil `ir` bis zum Ende der 32
  Iterationen gültig bleibt, man aber sicher sein will, das richtige `rd` zu treffen.

### V10.4.4 Ein Iterationsschritt in `S_DIV`

Das Herz des Dividierers, einmal pro Takt ausgeführt:

```verilog
S_DIV: begin
    if (dvd_cnt != 6'd0) begin
        r2 = {dvd_rem[31:0], dvd_quo[31]};                 // 1. schieben: Bit nachziehen
        q2 = {dvd_quo[30:0], 1'b0};                        //    Quotient links schieben
        if (r2 >= {1'b0, dvd_div}) begin                   // 2. passt der Divisor?
            r2 = r2 - {1'b0, dvd_div}; q2[0] = 1'b1;        //    ja: subtrahieren, Bit=1
        end
        dvd_rem <= r2; dvd_quo <= q2; dvd_cnt <= dvd_cnt - 6'd1;
    end else begin
        ...                                                // Rückschreiben, siehe V10.5
    end
end
```

Jeder Takt macht genau die drei Operationen der schriftlichen Division:
1. **Schieben** – das oberste Bit des Dividenden (`dvd_quo[31]`) wird unten an den
   Rest angehängt: `r2 = {dvd_rem[31:0], dvd_quo[31]}`. Gleichzeitig rückt `dvd_quo`
   um eins nach links (`q2`) und macht unten Platz für das neue Quotientenbit.
2. **Vergleichen** – passt der Divisor in den neuen Rest? (`r2 >= dvd_div`, beide auf
   33 Bit genullt für den vorzeichenfreien Vergleich).
3. **Subtrahieren** – wenn ja: `r2 -= dvd_div` und das Quotientenbit `q2[0] = 1`.
   Wenn nein: beides unverändert (das „restoring" ist hier implizit – es wird gar
   nicht erst subtrahiert, statt wie beim Lehrbuch-Restoring zurückzuaddieren).

📐 **Diagramm – der Dividierer als Zustandsmaschine (Diagramm 2):**

```mermaid
stateDiagram-v2
    [*] --> S_FETCH
    S_FETCH --> S_FWAIT: mem_valid=1, addr=pc
    S_FWAIT --> S_EXEC: mem_ready, ir<=rdata
    S_EXEC --> S_FETCH: MUL* / normaler Befehl (wb<=mul_res/alu)
    S_EXEC --> S_DIV: DIV/REM, Divisor!=0, kein Überlauf\n(dvd_cnt<=32, dvd_quo<=ua, dvd_div<=ub)
    S_DIV --> S_DIV: dvd_cnt!=0 : schieben/vergleichen/subtrahieren\ndvd_cnt<=dvd_cnt-1
    S_DIV --> S_FETCH: dvd_cnt==0 : regs[dvd_rd]<=Ergebnis, pc<=pc+4
    S_FETCH --> S_FETCH
```

Der FSM-Selbstübergang `S_DIV → S_DIV` ist der eigentliche Rechenkern: Er wird
**32-mal** durchlaufen (`dvd_cnt` von 32 herab), bevor `dvd_cnt==0` den Ausgang
freigibt. Multiplikation durchläuft `S_EXEC` dagegen nur einmal und kehrt sofort nach
`S_FETCH` zurück.

## V10.5 Durchgerechnetes Zahlenbeispiel: `DIVU x7, x5, x6` mit 13 ÷ 3

Nehmen wir `x5 = 13`, `x6 = 3` (unsigniert, also `sg=0`, kein Vorzeichen-Vorspiel).
Start: `dvd_quo = 13 = 0x0000000D`, `dvd_div = 3`, `dvd_rem = 0`, `dvd_cnt = 32`.

Weil 13 nur in den untersten vier Bits steht, tun die **ersten 28 Iterationen**
(`dvd_cnt` 32 → 5) nichts Interessantes: `dvd_quo[31]` ist 0, `r2` bleibt 0, der
Vergleich `0 >= 3` ist falsch, es wird nur geschoben. Nach diesen 28 Takten ist die
`1101` (=13) nach ganz oben gewandert: `dvd_quo = 0xD0000000`, `dvd_rem = 0`,
`dvd_cnt = 4`. Jetzt die vier entscheidenden Schritte:

| `dvd_cnt` | `dvd_quo[31]` gezogen | `r2` vor Vergleich | `r2 >= 3`? | Quotientenbit `q2[0]` | `dvd_rem` danach | `dvd_quo` danach |
|-----------|---------------------|--------------------|-----------|----------------------|------------------|------------------|
| 4 | 1 | 1 | nein | 0 | 1 | `0xA0000000` |
| 3 | 1 | `{1,1}` = 3 | **ja** → 3−3 | 1 | 0 | `0x40000001` |
| 2 | 0 | 0 | nein | 0 | 0 | `0x80000002` |
| 1 | 1 | `{0,1}` = 1 | nein | 0 | 1 | `0x00000004` |

Nach dem Schritt bei `dvd_cnt=1` ist `dvd_cnt` auf 0. Beim nächsten `S_DIV`-Eintritt
greift der `else`-Zweig und schreibt zurück:

```verilog
end else begin
    if (dvd_rd != 5'd0) begin
        if (dvd_is_rem)
            regs[dvd_rd] <= dvd_neg_r ? (~dvd_rem[31:0] + 1'b1) : dvd_rem[31:0];
        else
            regs[dvd_rd] <= dvd_neg_q ? (~dvd_quo + 1'b1) : dvd_quo;
    end
    pc <= pc + 32'd4; state <= S_FETCH;
end
```

`dvd_is_rem=0`, `dvd_neg_q=0` → `regs[7] <= dvd_quo = 0x00000004 = 4`. Und
tatsächlich: **13 ÷ 3 = 4**, Rest `dvd_rem = 1`. Hätten wir `REMU` gerechnet
(`dvd_is_rem=1`), stünde am Ende `dvd_rem[31:0] = 1` in `regs[7]`.

Hier wirkt auch die Vorzeichen-Nachbehandlung: Bei signiertem `DIV`/`REM` würde
`dvd_neg_q` bzw. `dvd_neg_r` das Betragsergebnis am Schluss wieder negieren
(`~x + 1`). Der eigentliche Iterationskern arbeitet immer vorzeichenfrei.

### V10.5.1 Die Taktbilanz einer Division

| Phase | Takte |
|-------|-------|
| `S_FETCH` + `S_FWAIT` + `S_EXEC` | 3 |
| `S_DIV`-Iterationen (`dvd_cnt` 32 → 1) | 32 |
| `S_DIV`-Rückschreibtakt (`dvd_cnt==0`) | 1 |
| **Summe** | **36** |

Eine Division ist also rund **zwölfmal teurer** als eine Multiplikation (36 vs. 3
Takte). Das deckt sich mit der Gesamtrechnung in [Vertiefung V1](V1-datenpfad-detail.md)
(„Division ~3 + 32").

## V10.6 ⚠️ Die Sonderfälle: Division durch 0 und Überlauf

Die RISC-V-Spec schreibt für zwei Randfälle **exakte** Ergebnisse vor. Beide werden
in `S_EXEC` abgefangen, **bevor** `S_DIV` überhaupt startet – ein Vergleich
`r2 >= dvd_div` mit `dvd_div = 0` wäre sonst immer wahr und würde Unsinn liefern.

**Fall 1 – Division durch 0:**

```verilog
if (x_rs2 == 32'd0) begin                  // Division durch 0
    if (rd != 5'd0) regs[rd] <= f3[1] ? x_rs1 : 32'hFFFFFFFF; // REM->a, DIV->-1/allF
    pc <= npc; state <= S_FETCH;
end
```

Nach Spec liefert `DIV`/`DIVU` bei Teilung durch 0 **alle Einsen** (`0xFFFFFFFF`,
also −1 im Zweierkomplement), und `REM`/`REMU` den **Dividenden selbst** (`x_rs1`).
Das `f3[1]` wählt genau das aus: `f3[1]=1` für `REM`/`REMU` → `x_rs1`, sonst
`0xFFFFFFFF`. Kein `S_DIV`, kein Iterieren – der Befehl ist in den üblichen drei
Takten erledigt.

**Fall 2 – signierter Überlauf `INT_MIN ÷ (−1)`:**

```verilog
end else if (sg && x_rs1==32'h80000000 && x_rs2==32'hFFFFFFFF) begin // Überlauf
    if (rd != 5'd0) regs[rd] <= f3[1] ? 32'd0 : 32'h80000000;        // REM->0, DIV->INT_MIN
    pc <= npc; state <= S_FETCH;
end
```

`0x80000000` ist `INT_MIN` (−2³¹). Dessen Betrag (+2³¹) passt **nicht** mehr in 32
signierte Bit – das echte Ergebnis +2³¹ ist nicht darstellbar. RISC-V definiert
darum: `DIV` liefert hier `INT_MIN` selbst (`0x80000000`), `REM` liefert `0`. Auch
dieser Fall wird vor `S_DIV` abgefangen (`sg` stellt sicher, dass nur die signierten
Varianten betroffen sind – `DIVU`/`REMU` sähen `0xFFFFFFFF` einfach als die große
Zahl 4294967295).

Diese beiden `if`-Zweige im `S_EXEC`-Block sind der Grund, warum der iterative Teil
(`S_DIV`) sich nie um Null-Divisor oder Überlauf kümmern muss – er bekommt garantiert
nur „gutartige" Operanden.

## V10.7 Warum Multiplikation 1 Takt kostet, Division viele

Der Unterschied ist kein Zufall, sondern eine bewusste Hardware-Abwägung
(vgl. [Grundlagen G5](G5-flaeche-timing-tradeoffs.md)):

| | Multiplikation | Division |
|---|----------------|----------|
| Hardware | **DSP-Hartblock** (im FPGA vorhanden) | selbstgebauter iterativer Dividierer |
| Fläche | ~0 LUTs (DSP ist „gratis") | Schieberegister, Subtrahierer, Zähler |
| Takte | **1** | **~33** (ein Bit pro Takt) |
| Code | 3× `*` + Mux | eigener Zustand `S_DIV` + FSM-Logik |

Ein kombinatorischer 32-Bit-**Dividierer** (ein Takt wie beim Multiplizierer) wäre
zwar möglich, aber riesig: Er bräuchte 32 kaskadierte Subtrahierer-Stufen
hintereinander. Die Signallaufzeit durch diese Kette würde die maximale Taktfrequenz
des gesamten Designs in den Keller ziehen ([Grundlagen G5](G5-flaeche-timing-tradeoffs.md)).
Die **iterative** Lösung tauscht Zeit gegen Fläche: Sie benutzt **eine** Stufe
32-mal nacheinander. Das ist langsam, aber klein und schnell getaktet – und Division
ist in realem Code selten genug, dass sich der Kompromiss lohnt.

Multiplikation dagegen ist häufig (Adressrechnung, Array-Indizes) und bekommt mit dem
DSP-Block geschenkt, was Division sich mühsam erarbeiten muss.

## V10.8 Verifikation: differenziell gegen PicoRV32

Der ganze M-Block ist **differenziell** verifiziert (Testskript `sim_m2`): Ein
Testprogramm erzwingt per Inline-Assembler jede der acht M-Instruktionen mit mehreren
Operandenpaaren – **inklusive** der beiden Sonderfälle aus V10.6. Dasselbe Programm
läuft auf `rv32im_core.v` **und** auf einem PicoRV32 mit aktiviertem
`ENABLE_MUL`/`ENABLE_DIV`. Die Ausgaben beider Kerne müssen **byte-identisch** sein.

Damit ist nicht nur „es rechnet", sondern „es rechnet **bitgenau wie eine erprobte
Referenz**" belegt – einschließlich der Vorzeichen-Regeln und der penibel
spezifizierten Randfälle (mehr dazu in [Kapitel 8, Abschnitt 8.5](08-m-extension.md)).

## V10.9 Zusammenfassung

- Die acht M-Befehle werden an `is_muldiv = is_op && (f7==0000001)` erkannt; `f3`
  wählt den konkreten Befehl, `f3[2]` trennt Mul von Div.
- **Multiplikation**: drei parallele `*` (`m_uu`, `m_ss`, `m_su`) auf DSP-Blöcken,
  ein `case`-Mux auf `mul_res` – **ein Takt**, kein eigener Zustand.
- Die vier `MUL`-Varianten unterscheiden sich nur in der gewählten Hälfte und
  Vorzeichen-Interpretation; `MUL` nutzt `m_uu[31:0]` (untere Bits sind
  vorzeichen-unabhängig).
- **Division**: iterativer restoring-Dividierer im Zustand `S_DIV`, der 32-mal
  schiebt/vergleicht/subtrahiert (`r2`/`q2`, `dvd_cnt` 32 → 0) – **~36 Takte** gesamt.
- Vorzeichen werden vor dem Start abgetrennt (`ua`/`ub`, `dvd_neg_q`/`dvd_neg_r`) und
  am Ende wieder aufgeprägt; der Kern rechnet intern vorzeichenfrei.
- Die **Sonderfälle** (Division durch 0 → all-ones/Dividend; `INT_MIN÷−1` →
  `INT_MIN`/0) sind vor `S_DIV` abgefangen.
- **Differenziell gegen PicoRV32** verifiziert, byte-identisch.

---

*Querverweise: der Überblick in [Kapitel 8 – Die M-Extension](08-m-extension.md),
die ISA-Kodierung in [Grundlagen G2](G2-riscv-befehlskodierung.md), die Fläche-vs-
Timing-Abwägung in [Grundlagen G5](G5-flaeche-timing-tradeoffs.md). Weiter mit dem
nächsten Code-Durchgang.*
