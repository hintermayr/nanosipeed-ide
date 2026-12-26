# K5 – CLINT & PLIC im Code

In [Kapitel 12](12-clint-plic.md) haben wir die **Theorie** der beiden
Interrupt-Blöcke durchgenommen: der CLINT macht den Timer und den
Software-Interrupt, der PLIC sammelt und priorisiert die externen Quellen.
Jetzt sehen wir uns die **echten Quelltexte** an – `clint.v` und `plic.v`,
Register für Register, Signal für Signal. Beide Module sind bewusst winzig
gehalten (zusammen unter 120 Zeilen Verilog), aber vollständig genug, dass
Firmware und Linux-Kernel damit laufen.

💡 Dieses Kapitel ist der **Code-Durchgang**. Wenn du wissen willst *warum* es
MTIP, MSIP und MEIP überhaupt gibt, lies zuerst [Kapitel 12](12-clint-plic.md).
Hier geht es um das *wie* in Hardware.

---

## K5.1 Der CLINT – Modulkopf

```verilog
module clint (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,        // 1-Takt-Schreibstrobe (Zugriff in CLINT-Bereich)
    input  wire [31:0] addr,       // volle Adresse (nur untere Bits relevant)
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,      // kombinatorisch
    output wire        mtip,       // -> irq_timer
    output wire        msip_o      // -> irq_soft
);
```

Der CLINT (**Core-Local Interruptor**) hat nach außen nur einen schmalen
Register-Bus (`wen/addr/wdata/rdata`) und **zwei Interrupt-Leitungen**:
`mtip` (Machine Timer Interrupt Pending) und `msip_o` (Machine Software
Interrupt Pending). Die Kommentare verraten schon, wohin sie gehen: `mtip`
wird später am Kern als `irq_timer` angeschlossen, `msip_o` als `irq_soft`
(→ [K5.8](#k58-anbindung-an-die-cpu-mtipmsipmeip)).

`rdata` ist als `reg` deklariert, wird aber in einem `always @*`-Block erzeugt –
die Lesedaten sind also rein **kombinatorisch** (kein Wartetakt).

## K5.2 Die CLINT-Register

```verilog
    reg [63:0] mtime, mtimecmp;
    reg        msip;
    wire [15:0] off = addr[15:0];
    initial begin mtime=0; mtimecmp=64'hFFFFFFFFFFFFFFFF; msip=0; end
```

Drei Zustands-Register, mehr braucht ein CLINT nicht:

| Register | Breite | Bedeutung |
|----------|--------|-----------|
| `mtime`    | 64 Bit | frei laufender Maschinen-Zeitzähler |
| `mtimecmp` | 64 Bit | Vergleichswert; Timer-IRQ, sobald `mtime` ihn erreicht |
| `msip`     | 1 Bit  | Software-Interrupt-Flag (von der CPU selbst gesetzt) |

Der **Offset** `off` sind die unteren 16 Adressbits. Die Basisadresse (im SoC
`0x0201_0000`, siehe [K5.8](#k58-anbindung-an-die-cpu-mtipmsipmeip)) wird hier
gar nicht ausgewertet – die Adressdekodierung oben im SoC hat den Block ja
schon ausgewählt, der CLINT schaut nur noch auf das Offset.

📐 Die Speicherabbildung ist an **QEMU/SiFive** angelehnt (relativ zur Basis):

| Offset   | Register        | Zugriff |
|----------|-----------------|---------|
| `0x0000` | `msip`          | R/W (nur Bit 0) |
| `0x4000` | `mtimecmp[31:0]`  | R/W |
| `0x4004` | `mtimecmp[63:32]` | R/W |
| `0xBFF8` | `mtime[31:0]`     | R/W |
| `0xBFFC` | `mtime[63:32]`    | R/W |

⚠️ **Die wichtigste Falle steht schon im `initial`-Block:** `mtimecmp` wird auf
`64'hFFFFFFFFFFFFFFFF` (alle Einsen) initialisiert. Das ist **Absicht** – so
groß wird `mtime` in der Praxis nie, also feuert der Timer-IRQ **nicht**, bevor
die Firmware einen echten Vergleichswert schreibt. Stünde hier `0`, wäre
`mtime >= mtimecmp` schon im ersten Takt wahr und der Kern liefe sofort in eine
Timer-Interrupt-Schleife, noch bevor überhaupt ein Handler installiert ist.

## K5.3 mtime zählt, Registerschreiben

```verilog
    always @(posedge clk) begin
        if (!resetn) begin mtime<=0; mtimecmp<=64'hFFFFFFFFFFFFFFFF; msip<=0; end
        else begin
            mtime <= mtime + 64'd1;
            if (wen) case (off)
                16'h0000: msip <= wdata[0];
                16'h4000: mtimecmp[31:0]  <= wdata;
                16'h4004: mtimecmp[63:32] <= wdata;
                16'hBFF8: mtime[31:0]  <= wdata;   // (gewinnt gegen +1 bei gleichzeitigem Schreiben)
                16'hBFFC: mtime[63:32] <= wdata;
                default: ;
            endcase
        end
    end
```

Der ganze getaktete Teil ist ein Dreizeiler mit `case`:

- **`mtime <= mtime + 64'd1;`** – der Zähler erhöht sich in **jedem Takt um 1**.
  Auf echter Hardware tickt `mtime` damit mit dem Systemtakt (bei QEMU/SiFive
  wäre es 1 MHz); für die Simulation ist „1 pro Takt" bewusst schnell gewählt,
  damit Timer-Tests nicht Millionen Takte brauchen.
- **Schreibzugriffe** (`wen`) landen über das Offset im passenden Register.
  Nur `msip` nimmt bloß `wdata[0]`, die anderen jeweils eine 32-Bit-Hälfte des
  64-Bit-Wertes.

💡 Beachte die Zeile `16'hBFF8: mtime[31:0] <= wdata;`: schreibt die Firmware
im selben Takt `mtime`, in dem auch das `+1` passieren würde, **gewinnt der
Schreibwert** – beide Zuweisungen betreffen `mtime`, und in Verilog
überschreibt die spätere nicht-blockierende Zuweisung im selben `always`-Block
die frühere. `mtime` ist damit von der Firmware setzbar (z. B. Zeit nullen).

## K5.4 Lesepfad und die Interrupt-Erzeugung

```verilog
    always @* case (off)
        16'h0000: rdata = {31'd0, msip};
        16'h4000: rdata = mtimecmp[31:0];
        16'h4004: rdata = mtimecmp[63:32];
        16'hBFF8: rdata = mtime[31:0];
        16'hBFFC: rdata = mtime[63:32];
        default:  rdata = 32'd0;
    endcase
    assign mtip   = (mtime >= mtimecmp);
    assign msip_o = msip;
```

Der Lese-`case` spiegelt exakt die Schreibseite: dieselben Offsets, dieselben
Register. `msip` kommt null-erweitert als Bit 0 zurück.

Die beiden **letzten Zeilen sind das eigentliche Herz des Timers**:

- **`assign mtip = (mtime >= mtimecmp);`** – ein rein kombinatorischer
  Vergleich. Sobald der frei laufende Zähler den Vergleichswert erreicht oder
  überschreitet, geht `mtip` auf 1 und bleibt dort, bis die Firmware
  `mtimecmp` **hochsetzt** (nicht etwa ein Flag löscht!). Genau so verlangt es
  die RISC-V-Spezifikation: MTIP ist ein *Level*-Signal, kein gepuffertes Flag.
- **`assign msip_o = msip;`** – der Software-Interrupt ist einfach das
  `msip`-Bit direkt. Die CPU setzt es per Store auf Offset `0x0000` selbst
  (oder löscht es wieder).

🔧 **So löscht man einen Timer-Interrupt richtig:** Im Handler schreibt die
Firmware einen *neuen, größeren* `mtimecmp` (`mtime + Intervall`). Dadurch wird
`mtime >= mtimecmp` wieder falsch, `mtip` fällt, und der nächste Tick kommt
erst nach dem Intervall. Das ist das klassische „periodischer Tick"-Muster.

### Vom Zähler zum CPU-Trap

```mermaid
flowchart TD
    A["Takt: mtime <= mtime + 1"] --> B{"mtime >= mtimecmp ?"}
    B -- "nein" --> A
    B -- "ja" --> C["assign mtip = 1"]
    C --> D["SoC-Verdrahtung: mtip -> irq_timer"]
    D --> E["CPU: mip-Bit 7 (MTIP) = 1 gespiegelt"]
    E --> F{"mstatus.MIE und mie.MTIE gesetzt?"}
    F -- "nein" --> E
    F -- "ja" --> G["Trap: PC -> mtvec, mcause = Timer-IRQ"]
    G --> H["Handler: mtimecmp = mtime + Intervall"]
    H --> I["mtip faellt wieder auf 0"]
    I --> A
```

---

## K5.5 Der PLIC – Modulkopf und Register

```verilog
module plic (
    input  wire        clk,
    input  wire        resetn,
    input  wire        ren,        // 1-Takt-Lesestrobe (für Claim-Seiteneffekt)
    input  wire        wen,        // 1-Takt-Schreibstrobe
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire [7:1]  src,        // externe Interrupt-Leitungen (Pegel)
    output wire        meip        // -> irq_ext
);
    reg [7:1] pending, enable;
    reg [2:0] prio [1:7];
    reg [2:0] threshold;
    reg [7:1] src_q;
    integer k;
    wire [23:0] off = addr[23:0];
```

Der PLIC (**Platform-Level Interrupt Controller**) ist für **einen Kontext**
ausgelegt: Hart 0 im M-Mode. Entsprechend gibt es nur **eine** Ausgangsleitung
`meip` (Machine External Interrupt Pending → später `irq_ext`). Neu gegenüber
dem CLINT ist der separate **Lesestrobe `ren`**: Lesen hat beim PLIC einen
*Seiteneffekt* (das Claim, → [K5.7](#k57-claimcomplete-im-code)), darum muss der
Block den Lesezugriff als Ereignis kennen.

Die Quellen `src[7:1]` sind **7 Pegel-Leitungen** (Source 0 existiert bei PLIC
per Spezifikation nicht). Die Register:

| Register    | Breite    | Bedeutung |
|-------------|-----------|-----------|
| `pending`   | Bit 1..7  | steht eine Quelle an? |
| `enable`    | Bit 1..7  | ist die Quelle für den Kontext freigegeben? |
| `prio[1:7]` | je 3 Bit  | Priorität jeder Quelle (0 = aus) |
| `threshold` | 3 Bit     | Schwelle; nur `prio > threshold` zählt |
| `src_q`     | Bit 1..7  | **verzögerte** Quellpegel (für die Flankenerkennung) |

`off` sind hier die unteren **24** Adressbits – der PLIC-Adressraum ist größer
(Standardlayout), die Basis ist im SoC `0x0C00_0000`.

📐 Speicherabbildung (relativ zur Basis, an das Standardlayout angelehnt):

| Offset              | Register               | Zugriff |
|---------------------|------------------------|---------|
| `0x000004 + 4*id`   | `priority[id]`         | R/W (id = 1..7) |
| `0x001000`          | `pending` (Bits 1..7)  | R |
| `0x002000`          | `enable` (Bits 1..7)   | R/W |
| `0x200000`          | `threshold`            | R/W |
| `0x200004`          | `claim` (lesen) / `complete` (schreiben) | R/W |

## K5.6 Die Prioritätsauswahl und `meip`

```verilog
    // höchstpriore anstehende & freigegebene Quelle über Schwelle
    reg [3:0] best; reg [2:0] bestp;
    always @* begin
        best = 4'd0; bestp = 3'd0;
        for (k=1;k<=7;k=k+1)
            if (pending[k] && enable[k] && (prio[k] > threshold) && (prio[k] > bestp))
                begin best = k[3:0]; bestp = prio[k]; end
    end
    assign meip = (best != 4'd0);
```

Das ist der **Arbiter** des PLIC, komplett kombinatorisch. Über alle sieben
Quellen läuft eine Schleife und sucht die Quelle, die **gleichzeitig**:

1. ansteht (`pending[k]`),
2. freigegeben ist (`enable[k]`),
3. über der Schwelle liegt (`prio[k] > threshold`) **und**
4. höhere Priorität hat als die bisher beste (`prio[k] > bestp`).

`best` ist am Ende die Nummer der Gewinner-Quelle (0 = keine), `bestp` deren
Priorität. Weil `>` (nicht `>=`) verglichen wird, gewinnt bei Gleichstand die
**kleinere** Quellnummer – die wird ja zuerst durchlaufen und von einer
gleichhohen späteren nicht mehr verdrängt.

💡 **`assign meip = (best != 4'd0);`** ist die ganze Interrupt-Logik nach
außen: Gibt es *irgendeine* gewinnende Quelle, meldet der PLIC einen externen
Interrupt an die CPU. `best` dient gleichzeitig als **Claim-ID** (→ unten).

## K5.7 Gateways, Flanken, Claim/Complete im Code

```verilog
    always @(posedge clk) begin
        if (!resetn) begin pending<=0; enable<=0; threshold<=0; src_q<=0; end
        else begin
            src_q <= src;
            for (k=1;k<=7;k=k+1)
                if (src[k] && !src_q[k]) pending[k] <= 1'b1;   // steigende Flanke
            if (wen) begin
                if (off>=24'h000004 && off<=24'h00001C) prio[off[4:2]] <= wdata[2:0];
                else if (off==24'h002000) enable    <= wdata[7:1];
                else if (off==24'h200000) threshold <= wdata[2:0];
                // 0x200004 complete: kein Effekt (Gateway re-armt über Quellflanke)
            end
            if (ren && off==24'h200004 && best!=4'd0) pending[best] <= 1'b0; // Claim
        end
    end
```

Hier passiert die eigentliche Dynamik. Vier Dinge in Reihe:

- **Flankenerkennung (Gateway):** `src_q <= src;` merkt sich die Quellpegel vom
  Vortakt. Ist eine Quelle jetzt 1, war sie aber eben noch 0
  (`src[k] && !src_q[k]`), dann ist das eine **steigende Flanke** → `pending[k]`
  wird gesetzt. So wird aus einem andauernden Pegel genau **ein** anstehender
  Interrupt, der bis zum Claim gespeichert bleibt.
- **`priority`-Schreiben:** `off[4:2]` ist die Quell-ID. Für Offset `0x04` ist
  `off[4:2] = 1`, für `0x08 = 2` … für `0x1C = 7` – exakt die Formel
  `0x000004 + 4*id` aus der Tabelle, rückwärts gelesen.
- **`enable` / `threshold`** werden direkt aus `wdata` übernommen.
- **Claim:** `if (ren && off==24'h200004 && best!=4'd0) pending[best] <= 1'b0;`
  – wird das Claim-Register **gelesen** und gibt es einen Gewinner, dann wird
  genau dessen `pending`-Bit **gelöscht**. Das Lesen *liefert* die ID (nächster
  Block) und *quittiert* sie in einem Zug.

⚠️ **Complete ist absichtlich ein No-Op.** Das Schreiben auf `0x200004`
(Complete) hat hier *keinen* Effekt (siehe Kommentar im Code). In diesem
vereinfachten PLIC „re-armt" das Gateway allein über eine neue **Quellflanke** –
es gibt keinen zweiten Gateway-Zustand, den Complete zurücksetzen müsste. Die
Firmware schreibt Complete trotzdem (so will es das PLIC-Protokoll), nur
passiert in der Hardware nichts weiter. Das genügt, solange die Quelle zwischen
zwei Interrupts tatsächlich wieder auf 0 geht.

```verilog
    always @* begin
        rdata = 32'd0;
        if      (off==24'h001000) rdata = {24'd0, pending, 1'b0};
        else if (off==24'h002000) rdata = {24'd0, enable,  1'b0};
        else if (off==24'h200000) rdata = {29'd0, threshold};
        else if (off==24'h200004) rdata = {28'd0, best};
        else if (off>=24'h000004 && off<=24'h00001C) rdata = {29'd0, prio[off[4:2]]};
    end
```

Der Lesepfad. Zwei Feinheiten:

- Bei `pending` und `enable` wird unten ein `1'b0` angehängt (`{..., pending, 1'b0}`),
  weil Bit 0 (Source 0) nicht existiert – die Quellen stehen ab Bit 1.
- **`off==24'h200004: rdata = {28'd0, best};`** – das ist das **Claim-Read**:
  es liefert die Nummer der höchstprioren Quelle. Dasselbe Offset, das im
  getakteten Block das `pending`-Bit löscht, gibt hier den Wert zurück. Lesen
  und Quittieren fallen so auf exakt ein Register zusammen.

### Claim/Complete-Ablauf

```mermaid
sequenceDiagram
    participant Q as Quelle (src[k])
    participant GW as PLIC-Gateway
    participant CPU as CPU (M-Mode)
    Q->>GW: steigende Flanke -> pending[k] = 1
    GW->>GW: Arbiter waehlt best, prio > threshold
    GW->>CPU: meip = 1  (-> irq_ext -> mip Bit 11)
    CPU->>GW: Lesen 0x200004 (Claim)
    GW-->>CPU: liefert ID = best
    GW->>GW: pending[best] = 0  (Claim-Seiteneffekt)
    Note over CPU: Handler bedient die Quelle
    CPU->>GW: Schreiben 0x200004 (Complete)
    GW->>GW: kein Effekt (re-armt ueber naechste Flanke)
    Note over GW: meip faellt, sobald keine Quelle mehr gewinnt
```

---

## K5.8 Anbindung an die CPU – MTIP/MSIP/MEIP

Beide Blöcke werden im SoC-Top (`soc_linux_top.v`) verdrahtet. Zuerst die
**Adressdekodierung**:

```verilog
    wire is_clint = (mem_addr[31:16] == 16'h0201);   // -> Basis 0x0201_0000
    wire is_plic  = (mem_addr[31:24] == 8'h0C);       // -> Basis 0x0C00_0000
```

Damit liegt der CLINT bei `0x0201_0000`, der PLIC bei `0x0C00_0000` – die
Offsets aus den Tabellen oben addieren sich jeweils dazu. Die Instanzen hängen
ihre Interrupt-Ausgänge direkt an die drei IRQ-Eingänge des Kerns:

```verilog
    clint u_clint (.clk(clk), .resetn(resetn), .wen(clint_wen), .addr(mem_addr),
                   .wdata(mem_wdata), .rdata(clint_rdata),
                   .mtip(irq_timer), .msip_o(irq_soft));

    plic  u_plic (.clk(clk), .resetn(resetn), .ren(plic_ren), .wen(plic_wen),
                  .addr(mem_addr), .wdata(mem_wdata), .rdata(plic_rdata),
                  .src({6'b0, rx_valid}), .meip(irq_ext));
```

| CLINT/PLIC-Ausgang | CPU-Eingang | Spiegelung im `mip`-Register |
|--------------------|-------------|------------------------------|
| `mtip`   | `irq_timer` | Bit 7 (MTIP) – `0x0000_0080` |
| `msip_o` | `irq_soft`  | Bit 3 (MSIP) – `0x0000_0008` |
| `meip`   | `irq_ext`   | Bit 11 (MEIP) – `0x0000_0800` |

💡 Die Quelle `src` ist als `{6'b0, rx_valid}` verdrahtet: **nur PLIC-Source 1**
ist belegt – der UART-RX-„Byte verfügbar"-Pegel. Quellen 2..7 sind reserviert
und können später (Ethernet, SPI …) angeschlossen werden.

Im Kern selbst (`rv32ima_priv_core.v`) werden die drei Leitungen in die
Standard-Bits des `mip`-CSR gespiegelt:

```verilog
    // mip: externe IRQ-Leitungen in die Standard-Bits spiegeln (MTIP7,MSIP3,MEIP11)
    wire [31:0] mip_live = (csr_mip & ~32'h00000888)
                         | (irq_soft  ? 32'h00000008 : 0)
                         | (irq_timer ? 32'h00000080 : 0)
                         | (irq_ext   ? 32'h00000800 : 0);
```

Die Maske `0x0000_0888` sind genau die drei Bits MSIP (3), MTIP (7) und MEIP
(11). `mip_live` ist also das von der Firmware beschriebene `mip` **plus** die
drei von der Hardware getriebenen Leitungen – exakt so, wie die
RISC-V-Privileged-Spec es für maschinenlokale Interrupts vorsieht. Ob daraus
ein echter Trap wird, entscheidet dann (wie im Timer-Diagramm gezeigt)
`mstatus.MIE` zusammen mit den Freigabe-Bits in `mie`.

## K5.9 Zusammenfassung

- Der **CLINT** (`clint.v`, ~47 Zeilen) ist ein frei laufender 64-Bit-Zähler
  `mtime`, ein Vergleichswert `mtimecmp` und ein Software-Flag `msip`. Der
  Timer-IRQ entsteht rein kombinatorisch aus `mtime >= mtimecmp` → `mtip`.
- ⚠️ `mtimecmp` startet auf **all-ones**, damit der Timer nicht sofort feuert;
  gelöscht wird MTIP durch **Hochsetzen** von `mtimecmp`, nicht durch ein Flag.
- Der **PLIC** (`plic.v`, ~67 Zeilen) ist ein Ein-Kontext-Controller für 7
  Pegel-Quellen mit `priority`, `pending`, `enable`, `threshold` und
  `claim/complete`. Das Gateway setzt `pending` bei **steigender Flanke**, das
  **Claim-Read** löscht es wieder, der Arbiter treibt `meip`.
- Beide hängen über `mtip→irq_timer`, `msip_o→irq_soft`, `meip→irq_ext` an den
  Kern, der sie in `mip`-Bits 7/3/11 spiegelt. CLINT liegt bei `0x0201_0000`,
  PLIC bei `0x0C00_0000`.

---

*Theorie-Hintergrund und die Firmware-Sicht auf diese Blöcke:
[Kapitel 12 – CLINT & PLIC](12-clint-plic.md).*
