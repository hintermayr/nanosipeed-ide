# K6 – Der 32-Bit-SDRAM-Controller im Code

[Kapitel 13](13-sdram.md) hat erklärt, *wie* SDRAM physisch tickt (Kondensator-
Zellen, Zeilen/Spalten-Gitter, Refresh, Kommando-Choreografie), und
[Vertiefung V3](V3-sdram-timing.md) hat die Timings Takt für Takt zerlegt. Dieses
Kapitel ist der **Code-Durchgang**: Wir lesen `sdram32.v` – den 32-Bit-Controller
für den eingebetteten GW2AR-Die des Tang Nano 20K – Zeile für Zeile und sehen, wie
aus Theorie *synthetisierbares Verilog* wird.

Der Controller ist Milestone **M9b.2** und entstand aus dem verifizierten 16-Bit-
Vorgänger (`sdram.v`, M7). Der entscheidende Unterschied steht schon im Dateikopf:

```verilog
// sdram32.v – 32-Bit-SDR-SDRAM-Controller (Milestone M9b.2) für den eingebetteten
// GW2AR-Die des Tang Nano 20K: 64 Mbit, 4 Bänke, 2M×32-Bit (IO_sdram_dq[31:0]).
// Entwickelt aus dem verifizierten 16-Bit-Controller (sdram.v, M7), verbreitert
// auf 32-Bit-Datenpfad mit 4-Bit-DQM. Dadurch werden byte-genaue Schreibzugriffe
// direkt über DQM maskiert – die 32↔16-Brücke (und das Read-Modify-Write) aus
// soc_linux_top entfallen vollständig: ein 32-Bit-SoC-Bus = ein Zugriff.
```

Genau diese letzte Zeile ist das Ziel: **ein CPU-Buszugriff = genau ein SDRAM-
Zugriff**, byte-genau maskiert, ohne Umweg.

## K6.1 Modulkopf, Parameter und Pins

```verilog
module sdram32 #(
    parameter ROWBITS = 4,
    parameter COLBITS = 4,
    parameter BABITS  = 2,
    parameter T_RCD   = 2,
    parameter T_RP    = 2,
    parameter CL      = 2,
    parameter T_RFC   = 4,
    parameter T_MRD   = 2,
    parameter INIT_WAIT = 8,
    parameter REF_INTERVAL = 128
) (
    input  wire        clk,
    input  wire        resetn,
    // Nutzerseite (32-Bit, ein Zugriff je 32-Bit-Wort)
    input  wire        req,
    input  wire        we,
    input  wire [3:0]  wmask,      // Byte-Enables (1 = schreiben); -> DQM = ~wmask
    input  wire [BABITS+ROWBITS+COLBITS-1:0] addr,
    input  wire [31:0] wdata,
    output reg         ready,
    output reg  [31:0] rdata,
    // SDRAM-Pins (32-Bit-Die)
    output reg         sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [1:0]  sd_ba,
    output reg  [12:0] sd_a,
    output reg  [3:0]  sd_dqm,
    inout  wire [31:0] sd_dq
);
```

Zwei Seiten, sauber getrennt:

- **Nutzerseite** (zur CPU / Bus-Fabric): `req`, `we`, `wmask[3:0]`, `addr`,
  `wdata[31:0]` hinein, `ready`, `rdata[31:0]` heraus.
- **SDRAM-Pins** (zum Die): `sd_cke`, `sd_cs_n`, `sd_ras_n`, `sd_cas_n`, `sd_we_n`,
  `sd_ba[1:0]`, `sd_a[12:0]`, `sd_dqm[3:0]` und der bidirektionale Datenbus
  `sd_dq[31:0]`.

Alle Timings und die Geometrie sind **Parameter**. Das ist Absicht: Die Defaults
sind *klein* (für die Simulation gegen das Modell), der echte Die bekommt die
großen Werte. Der Dateikopf sagt es explizit:

```verilog
// Timings/Geometrie als Parameter (klein für die Simulation). Für den echten Die:
// ROWBITS=11, COLBITS=8, BABITS=2 und Timings fürs Zieltakt (~65–130 MHz) setzen.
```

| Parameter | Default (Sim) | Zweck |
|-----------|--------------:|-------|
| `ROWBITS` | 4 | Breite der Zeilenadresse (Die: 11) |
| `COLBITS` | 4 | Breite der Spaltenadresse (Die: 8) |
| `BABITS`  | 2 | Bank-Adressbits (4 Bänke) |
| `T_RCD`   | 2 | ACTIVE → READ/WRITE (Zeile öffnen) |
| `T_RP`    | 2 | PRECHARGE-Dauer (Zeile schließen) |
| `CL`      | 2 | CAS-Latenz: READ → Daten gültig |
| `T_RFC`   | 4 | AUTO-REFRESH-Dauer |
| `T_MRD`   | 2 | MODE-REGISTER-SET → bereit |
| `INIT_WAIT` | 8 | Power-up-Wartezeit (real ~100 µs) |
| `REF_INTERVAL` | 128 | Takte zwischen Auto-Refreshes |

💡 **Warum parametrierbar?** Das Verhaltensmodell `sdram32_model.v` kennt keine
echten Nanosekunden; es zählt nur Takte und prüft die *Befehlsfolge*. Mit kleinen
Timings läuft die Simulation schnell durch, die Logik bleibt aber identisch. Auf
Silizium zählt derselbe Code dann die echten, großen Wartezeiten ab.

## K6.2 Die Nutzerseite – ein req/ready-Handshake

Nach außen ist der Controller bewusst simpel (vgl. [13.6](13-sdram.md)):

| Signal | Richtung | Bedeutung |
|--------|----------|-----------|
| `req`  | → | „Ich will einen Zugriff" |
| `we`   | → | schreiben (1) oder lesen (0) |
| `wmask[3:0]` | → | Byte-Enables, 1 = dieses Byte schreiben |
| `addr` | → | Wortadresse (Bank/Zeile/Spalte zusammengepackt) |
| `wdata[31:0]` | → | Schreibdaten |
| `ready` | ← | 1 Takt hoch; bei Lesen ist `rdata` jetzt gültig |
| `rdata[31:0]` | ← | gelesene Daten |

Die `addr` ist bewusst nur so breit wie nötig:
`[BABITS+ROWBITS+COLBITS-1:0]`. Sie enthält **keine** Byte-Offsets – adressiert wird
in 32-Bit-Worten, und die Byte-Auswahl erledigt `wmask`. Genau deshalb kann ein
`SB` (ein Byte speichern) ohne Read-Modify-Write auskommen: Die Lane-Auswahl ist
ein eigenes Signal, kein Teil der Adresse.

## K6.3 Die Kommando-Kodierung

Ein SDRAM-Kommando steckt in der Kombination `{ras_n, cas_n, we_n}` (bei aktivem
`cs_n`). Der Controller legt die gültigen Muster als `localparam` ab:

```verilog
localparam [2:0] C_NOP=3'b111, C_ACT=3'b011, C_READ=3'b101, C_WRITE=3'b100,
                 C_PRE=3'b010, C_REF=3'b001, C_MRS=3'b000;
task cmd(input [2:0] c); begin
    sd_cs_n<=1'b0; sd_ras_n<=c[2]; sd_cas_n<=c[1]; sd_we_n<=c[0];
end endtask
task nop; begin sd_cs_n<=1'b0; sd_ras_n<=1'b1; sd_cas_n<=1'b1; sd_we_n<=1'b1; end endtask
```

Die kleine `task cmd(...)` verdrahtet ein 3-Bit-Muster auf die drei
Steuerleitungen (`c[2]`→`ras_n`, `c[1]`→`cas_n`, `c[0]`→`we_n`) und zieht `cs_n`
auf 0. `nop` ist das „tue nichts"-Kommando (alle Leitungen rezessiv). So liest sich
die FSM später wie eine Befehlsliste: `cmd(C_ACT)`, `cmd(C_READ)`, `cmd(C_REF)` …

| Kommando | Muster `{ras,cas,we}` | Zweck |
|----------|-----------------------|-------|
| `C_NOP`   | `111` | nichts tun |
| `C_ACT`   | `011` | ACTIVE – Zeile öffnen |
| `C_READ`  | `101` | READ – Spalte lesen |
| `C_WRITE` | `100` | WRITE – Spalte schreiben |
| `C_PRE`   | `010` | PRECHARGE – Zeile schließen |
| `C_REF`   | `001` | AUTO REFRESH |
| `C_MRS`   | `000` | MODE REGISTER SET |

🔧 **Der bidirektionale Datenbus.** `sd_dq` ist `inout`. Der Controller schaltet
seinen Treiber nur beim Schreiben ein:

```verilog
reg        dq_oe;
reg [31:0] dq_out;
assign sd_dq = dq_oe ? dq_out : 32'bz;
```

Steht `dq_oe` auf 0, ist `sd_dq` hochohmig (`32'bz`) – dann treibt der Die (beim
Lesen). Nur im Write-Beat setzt der Controller `dq_oe<=1'b1`.

## K6.4 Die Adressgeometrie: Bank / Zeile / Spalte

Die flache Wortadresse `addr` wird in drei Felder zerlegt – rein kombinatorisch:

```verilog
localparam AW = BABITS+ROWBITS+COLBITS;
wire [BABITS-1:0]  a_bank = addr[AW-1 -: BABITS];
wire [ROWBITS-1:0] a_row  = addr[COLBITS +: ROWBITS];
wire [COLBITS-1:0] a_col  = addr[0 +: COLBITS];
```

Gelesen: `a_bank` sind die **obersten** `BABITS` Bits, `a_col` die **untersten**
`COLBITS` Bits, `a_row` liegt dazwischen (ab Bit `COLBITS`, `ROWBITS` breit). Die
Verilog-Schreibweise `[start +: breite]` heißt „ab `start`, so viele Bits nach
oben".

```mermaid
stateDiagram-v2
    direction LR
    MSB --> Bank: Bankbits BABITS
    Bank --> Row: Zeilenbits ROWBITS
    Row --> Col: Spaltenbits COLBITS
    Col --> LSB
```

Oder als Bitfeld (Default-Geometrie, `BABITS=2, ROWBITS=4, COLBITS=4`, also
`AW=10`):

```
   addr-Bit:   9  8 | 7  6  5  4 | 3  2  1  0
               ──────┼────────────┼────────────
   Feld:       Bank  |    Zeile   |   Spalte
               a_bank|   a_row    |   a_col
```

📐 Auf dem echten Die (`BABITS=2, ROWBITS=11, COLBITS=8`) wächst nur die Breite der
Felder, nicht das Schema: oben Bank, dann Zeile, unten Spalte. Dass die Bank *oben*
sitzt, ist eine bewusste Wahl – aufeinanderfolgende Wortadressen bleiben lange in
derselben Bank/Zeile, was späteren Caches entgegenkommt.

## K6.5 Die Init-Sequenz als reale Zustände

SDRAM muss nach dem Einschalten eine feste Aufwärmsequenz durchlaufen (vgl.
[V3.4](V3-sdram-timing.md)). Der Controller zählt dafür einen Zählregister `cnt`
herunter und hangelt sich durch die Init-Zustände. Im Reset wird alles gesetzt:

```verilog
if (!resetn) begin
    state<=S_INIT0; cnt<=INIT_WAIT; init_ref<=0; ref_timer<=REF_INTERVAL; ref_due<=0;
    ready<=0; dq_oe<=0; sd_cke<=0; sd_dqm<=4'b1111; sd_ba<=0; sd_a<=0;
    sd_cs_n<=1; sd_ras_n<=1; sd_cas_n<=1; sd_we_n<=1; armed<=1'b1;
end
```

Beachte: `sd_dqm<=4'b1111` im Reset – alle Bytes maskiert, solange noch nichts
definiert ist. Ab dem ersten Nicht-Reset-Takt stehen zwei Default-Zuweisungen am
Kopf des `else`-Zweigs, die jeder Zustand bei Bedarf überschreibt:

```verilog
end else begin
    ready<=1'b0; dq_oe<=1'b0; nop;
    sd_cke<=1'b1; sd_dqm<=4'b0000;
    ...
```

`sd_cke` geht also nach dem Reset dauerhaft auf 1 (Clock Enable), und `sd_dqm`
steht per Default auf `0000` (alle Bytes frei) – nur der Write-Beat setzt hier
gezielt die Maske. Die eigentliche Init-FSM:

```verilog
S_INIT0:  if (cnt!=0) cnt<=cnt-16'd1; else begin
              cmd(C_PRE); sd_a[10]<=1'b1;
              cnt<=T_RP; state<=S_WPRE; end
S_WPRE:   if (cnt!=0) cnt<=cnt-16'd1; else begin
              cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; state<=S_WREF; end
S_WREF:   if (cnt!=0) cnt<=cnt-16'd1; else begin
              if (init_ref<4'd8) begin cmd(C_REF); cnt<=T_RFC; init_ref<=init_ref+4'd1; end
              else begin cmd(C_MRS); sd_ba<=2'b00;
                   sd_a<= (CL<<4);
                   cnt<=T_MRD; state<=S_WMRS; end
          end
S_WMRS:   if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

Schritt für Schritt:

1. **`S_INIT0`** – Power-up-Warten: `cnt` zählt von `INIT_WAIT` herunter (real
   ~100 µs), dann `C_PRE` mit `sd_a[10]<=1'b1`. Adressbit **A10=1** heißt bei
   PRECHARGE „alle Bänke" (PRECHARGE ALL).
2. **`S_WPRE`** – nach `T_RP` erstes `C_REF` (AUTO REFRESH), `init_ref` zählt mit.
3. **`S_WREF`** – schiebt so lange weitere `C_REF` ein, bis `init_ref` acht erreicht
   (die geforderten **8× AUTO REFRESH**). Danach `C_MRS` (MODE REGISTER SET): `sd_ba`
   auf 0, und `sd_a <= (CL<<4)` schreibt die CAS-Latenz ins Mode-Register-Feld
   A[6:4]. Burst-Länge und -Typ bleiben 0 → **Burst-Länge 1**, passend zum
   Wort-für-Wort-Zugriff.
4. **`S_WMRS`** – nach `T_MRD` ist der Die bereit: Übergang nach `S_IDLE`.

💡 `sd_a <= (CL<<4)` ist der Punkt, an dem Controller und Die sich auf *dieselbe*
CAS-Latenz einigen. Der Parameter `CL` taucht zweimal auf: hier im Mode-Register
und später beim Abzählen vor dem Datenabgriff. Beide müssen zusammenpassen – sonst
liest der Controller zu früh oder zu spät.

## K6.6 Die Haupt-Zustandsmaschine

Die FSM-Namen werden als Konstanten deklariert:

```verilog
localparam S_INIT0=0, S_PRE_ALL=1, S_WPRE=2, S_REFI=3, S_WREF=4, S_MRS=5, S_WMRS=6,
           S_IDLE=7, S_ACT=8, S_WRCD=9, S_RDPRE=10, S_WCL=11, S_DONE=12, S_WWR=13,
           S_REF=14, S_WRFC=15;
reg [4:0] state;
```

⚠️ Nicht alle 16 Namen werden auch angesprungen. Die tatsächlich im `case`
verwendeten Zustände sind: `S_INIT0`, `S_WPRE`, `S_WREF`, `S_WMRS` (Init) sowie
`S_IDLE`, `S_WRCD`, `S_WCL`, `S_RDPRE`, `S_WWR`, `S_WRFC` (Betrieb). Der Controller
faltet das Ausgeben eines Kommandos in die Warte-Zustände, statt für jeden Schritt
einen eigenen State zu führen – `S_PRE_ALL`, `S_REFI`, `S_MRS`, `S_ACT`, `S_DONE`
und `S_REF` sind nur reservierte Enum-Namen ohne eigenen Zweig. Ein `default:
state<=S_IDLE;` fängt jeden unbenutzten Wert sicher ab.

Der Betrieb als Diagramm:

```mermaid
stateDiagram-v2
    [*] --> S_INIT0
    S_INIT0 --> S_WPRE: C_PRE, A10=1
    S_WPRE --> S_WREF: C_REF
    S_WREF --> S_WREF: C_REF, bis init_ref=8
    S_WREF --> S_WMRS: C_MRS, CL in Bit4
    S_WMRS --> S_IDLE

    S_IDLE --> S_WRFC: ref_due, C_REF
    S_IDLE --> S_WRCD: req und armed, C_ACT
    S_WRCD --> S_WCL: lesen = C_READ, warte CL
    S_WRCD --> S_WWR: schreiben = C_WRITE und DQM
    S_WCL --> S_RDPRE: rdata uebernehmen, ready
    S_RDPRE --> S_IDLE: T_RP
    S_WWR --> S_IDLE: T_RP, ready
    S_WRFC --> S_IDLE: T_RFC
```

Hilfsregister für den Betrieb:

```verilog
reg [15:0] cnt;
reg [3:0]  init_ref;
reg [15:0] ref_timer;
reg        ref_due;
reg        lat_we; reg [31:0] lat_wdata; reg [3:0] lat_dqm;
reg [BABITS-1:0]  lat_bank;
reg [COLBITS-1:0] lat_col;
reg        armed;
```

Die `lat_*`-Register sind der Clou: Beim ACTIVE werden Schreibabsicht, Daten,
Byte-Maske, Bank und Spalte **zwischengespeichert** (gelatcht), weil der WRITE/READ
erst `T_RCD` Takte später erfolgt – der Nutzer darf seine Eingänge dann längst
geändert haben.

## K6.7 Closed-Page: ACTIVE → READ/WRITE mit Auto-Precharge

Der Ruhezustand entscheidet, was als Nächstes passiert:

```verilog
S_IDLE: begin
    if (ref_due) begin
        cmd(C_REF); ref_due<=1'b0; ref_timer<=REF_INTERVAL; cnt<=T_RFC; state<=S_WRFC;
    end else if (req && armed) begin
        armed<=1'b0;
        cmd(C_ACT); sd_ba<=a_bank; sd_a<={{(13-ROWBITS){1'b0}}, a_row};
        lat_we<=we; lat_wdata<=wdata; lat_dqm<=~wmask;
        lat_bank<=a_bank; lat_col<=a_col;
        cnt<=T_RCD; state<=S_WRCD;
    end
end
```

Priorität hat ein **fälliger Refresh** (`ref_due`). Nur wenn keiner ansteht und ein
*bewaffneter* Request anliegt (`req && armed`, siehe K6.11), beginnt ein Zugriff:
`C_ACT` öffnet Bank+Zeile, die Zeilenadresse `a_row` wird unten in `sd_a` gelegt,
und in derselben Flanke werden alle `lat_*`-Register gefüllt. Besonders wichtig:
`lat_dqm<=~wmask` – die **Byte-Maske wird sofort invertiert gelatcht** (dazu K6.9).

Nach `T_RCD` Takten folgt der eigentliche Spaltenzugriff:

```verilog
S_WRCD: if (cnt!=0) cnt<=cnt-16'd1; else begin
            sd_ba<=lat_bank;
            sd_a<= {2'b00, 1'b1, {(10-COLBITS){1'b0}}, lat_col};
            if (lat_we) begin cmd(C_WRITE); dq_oe<=1'b1; dq_out<=lat_wdata;
                              sd_dqm<=lat_dqm;          // Byte-Masken beim Schreiben
                              cnt<=T_RP; state<=S_WWR; end
            else        begin cmd(C_READ);  cnt<=CL;   state<=S_WCL; end
        end
```

Die Spaltenadresse wird so zusammengebaut:
`{2'b00, 1'b1, {(10-COLBITS){1'b0}}, lat_col}`. Das gesetzte Bit in der Mitte ist
**A10=1** – das **Auto-Precharge-Flag**. Der Die schließt die Zeile also selbst,
sobald der Zugriff fertig ist. Genau das ist **Closed-Page**: ACTIVE → READ/WRITE
mit Auto-Precharge, keine Buchhaltung über offene Zeilen (vgl.
[13.3](13-sdram.md)).

Danach verzweigt es:
- **`lat_we==1`** (Schreiben): `C_WRITE`, Treiber an (`dq_oe`), Daten aus
  `lat_wdata`, Maske aus `lat_dqm`, dann `S_WWR`.
- **`lat_we==0`** (Lesen): `C_READ`, `cnt<=CL`, dann `S_WCL`.

## K6.8 Der Lese-Pfad und die CAS-Latenz

Nach dem `C_READ` dauert es exakt `CL` Takte, bis der Die die Daten treibt:

```verilog
S_WCL:  if (cnt!=0) cnt<=cnt-16'd1; else begin
            rdata<=sd_dq; ready<=1'b1; cnt<=T_RP; state<=S_RDPRE;
        end
S_RDPRE:if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

`S_WCL` zählt die CAS-Latenz ab; **im selben Takt, in dem `cnt` 0 erreicht**, wird
`sd_dq` nach `rdata` übernommen und `ready` für genau einen Takt gesetzt. Danach
wartet `S_RDPRE` noch `T_RP` ab (die automatische Precharge läuft), bevor es zurück
nach `S_IDLE` geht. Erst dann ist die Zeile sicher geschlossen und ein neuer Zugriff
darf starten.

## K6.9 Der Write-Beat mit DQM – byte-genau ohne Brücke

Das ist das Herz von M9b.2. Beim Schreiben werden Daten *gleichzeitig* mit dem
`C_WRITE` angelegt, und die **DQM-Masken** entscheiden pro Byte, ob es wirklich in
die Zelle geht. Der Controller bildet die Maske aus dem CPU-seitigen `wmask`:

```verilog
input  wire [3:0]  wmask,      // Byte-Enables (1 = schreiben); -> DQM = ~wmask
...
lat_dqm<=~wmask;               // beim ACTIVE gelatcht
...
sd_dqm<=lat_dqm;               // Byte-Masken beim Schreiben (im C_WRITE-Takt)
```

Die Logik ist eine simple Invertierung: `wmask`-Bit = 1 bedeutet „dieses Byte
schreiben", `sd_dqm`-Bit = 0 bedeutet „dieses Byte nicht maskieren" (also
schreiben). Für einen `SB` (ein Byte, `wmask=0001`) ergibt sich `sd_dqm=1110`: nur
Byte 0 wird geschrieben, die anderen drei bleiben in der SDRAM-Zelle **unberührt**.

Das Verhaltensmodell bestätigt diese Semantik byte-weise:

```verilog
if (c==C_WRITE) begin                       // byte-genau über DQM
    if (!dqm[0]) mem[waddr][7:0]   <= dq[7:0];
    if (!dqm[1]) mem[waddr][15:8]  <= dq[15:8];
    if (!dqm[2]) mem[waddr][23:16] <= dq[23:16];
    if (!dqm[3]) mem[waddr][31:24] <= dq[31:24];
end
```

💡 **Kein Read-Modify-Write mehr.** Der 16-Bit-Vorgänger musste für ein einzelnes
Byte erst das Wort lesen, das Byte ändern und zurückschreiben (bis zu vier
Zugriffe, siehe [V3.6](V3-sdram-timing.md)). Hier genügt **ein** WRITE mit passender
DQM – der Die maskiert die drei Nachbarbytes selbst. Damit entfällt die 32↔16-
Brücke in `soc_linux_top` komplett, und ein 32-Bit-Buszugriff bleibt ein einziger
SDRAM-Zugriff.

Der Write-Beat endet in `S_WWR`:

```verilog
S_WWR:  if (cnt!=0) cnt<=cnt-16'd1; else begin ready<=1'b1; state<=S_IDLE; end
```

Nach `T_RP` (die Auto-Precharge-Zeit) meldet der Controller `ready` und ist wieder
frei. Ein Schreibzugriff kennt keine CAS-Latenz – die Daten gehen mit dem Kommando
hinaus.

## K6.10 Auto-Refresh – der ständige Zwischenruf

Ein Refresh-Timer läuft unabhängig mit und meldet, wenn eine Auffrischung fällig
ist:

```verilog
if (ref_timer!=0) ref_timer<=ref_timer-16'd1; else ref_due<=1'b1;
```

Erreicht `ref_timer` null, setzt sich `ref_due`. Der `S_IDLE`-Zustand prüft dieses
Flag **vor** jedem Nutzerzugriff (siehe K6.7) und schiebt bei Bedarf einen
`C_REF` ein:

```verilog
if (ref_due) begin
    cmd(C_REF); ref_due<=1'b0; ref_timer<=REF_INTERVAL; cnt<=T_RFC; state<=S_WRFC;
end
...
S_WRFC: if (cnt!=0) cnt<=cnt-16'd1; else state<=S_IDLE;
```

Der Refresh lädt `ref_timer` neu, wartet `T_RFC` in `S_WRFC` ab und kehrt nach
`S_IDLE` zurück. Datenerhalt hat **Vorrang** vor einem wartenden Nutzerzugriff –
genau wie in [V3.5](V3-sdram-timing.md) beschrieben.

## K6.11 ⚠️ Fallen aus dem Code

**1. Das `armed`-Flag (req-Handshake-Deadlock).** Zwischen zwei Zugriffen muss `req`
kurz auf 0 gehen, sonst erkennt der Controller den Folgezugriff nicht als *neue*
Anfrage und verklemmt. Die Lösung im Code:

```verilog
if (!req) armed <= 1'b1;        // Kopf des else-Zweigs
...
end else if (req && armed) begin
    armed<=1'b0;                // beim Starten wieder entwaffnen
```

`armed` wird gesetzt, sobald `req` low ist, und `S_IDLE` akzeptiert nur
`req && armed`. So löst ein kurzer `req`-Low-Takt die „Wiederbewaffnung" aus – ohne
ihn bliebe der Bus bei direkt aufeinanderfolgenden Zugriffen hängen. Dieser Fehler
wurde seinerzeit durch Signal-für-Signal-Verfolgung in der Simulation gefunden
([13.6](13-sdram.md)).

**2. Der CAS-Abgriffspunkt.** `rdata<=sd_dq` passiert *ausschließlich* in dem Takt,
in dem `cnt` in `S_WCL` null erreicht – also genau `CL` Takte nach dem `C_READ`.
Stimmt der Parameter `CL` nicht mit dem Mode-Register (`sd_a<=(CL<<4)`) überein,
liest man ins Leere. Beide Stellen hängen am selben Parameter – das ist Absicht.

**3. Der Refresh-Intervall ist klein parametriert.** `REF_INTERVAL=128` ist ein
Simulationswert. Auf Silizium muss er so gewählt sein, dass alle Zeilen innerhalb
der vom Die geforderten Frist aufgefrischt werden (real ~7,8 µs pro Zeile-
Zwischenruf); bei zu großem Intervall „vergisst" das SDRAM Bits.

**4. Sim-Timings ≠ Die-Timings.** `ROWBITS=4, COLBITS=4` und die kleinen Timings
sind nur für den schnellen Modelllauf. Wer den Controller synthetisiert, *muss*
`ROWBITS=11, COLBITS=8, BABITS=2` und die zum Zieltakt (~65–130 MHz) passenden
Timings setzen – sonst stimmt die Adressaufteilung nicht mit dem physischen Die
überein.

**5. `sd_dqm` nur im Write-Beat gültig.** Per Default steht `sd_dqm<=4'b0000`. Nur
im `C_WRITE`-Takt wird die gelatchte Maske `lat_dqm` ausgegeben. Beim Lesen ist
`sd_dqm=0000` (alle Bytes freigegeben) – der Die treibt dann ohnehin.

## K6.12 Am Silizium validiert

Zwei Ebenen der Absicherung, beide real:

- **Funktional (Simulation).** Die Befehlsfolge und der 32-Bit-Datenpfad inklusive
  DQM sind gegen das Verhaltensmodell `sdram32_model.v` geprüft
  (`tb_sdram32.v` / `sim_m9b2.sh`) – **25/25** Zugriffe über Bänke, Zeilen, Spalten
  und byte-genaues Schreiben.
- **Physisch (Silizium).** Der eingebettete GW2AR-Die lässt sich *nicht*
  simulieren (es gibt kein Die-Modell). Der endgültige Beweis kam auf echter
  Hardware: Ein Selbsttest schrieb Muster über verschiedene Bänke/Zeilen und las
  sie fehlerfrei zurück. CAS-Latenz und Taktphase stimmten am Die – der Controller
  bedient den **echten** 32-Bit-SDRAM-Die des Tang Nano 20K, nicht nur ein Modell.

⚠️ Das Modell prüft bewusst **keine** Timing-Grenzen – nur Befehlsfolge und Daten.
Dass die abgezählten Wartezeiten real ausreichen, zeigt erst das Silizium.

## K6.13 Zusammenfassung

- `sdram32.v` ist der **32-Bit-Controller** (M9b.2) für den GW2AR-Die: `req`/`we`/
  `wmask`/`addr`/`wdata` → `ready`/`rdata`, dazu die SDRAM-Pins.
- Er fährt **Closed-Page mit Auto-Precharge** (A10=1 im Spaltenkommando), inklusive
  **Init** (`S_INIT0 → S_WPRE → S_WREF → S_WMRS`: PRECHARGE ALL, 8× AUTO REFRESH,
  MODE REGISTER mit `CL<<4`) und periodischem **Auto-Refresh** (`ref_timer`/
  `ref_due`/`S_WRFC`).
- Die Betriebs-FSM (`S_IDLE`, `S_WRCD`, `S_WCL`, `S_RDPRE`, `S_WWR`) latcht beim
  ACTIVE alle nötigen Werte in `lat_*` und greift `T_RCD` später auf die Spalte zu.
- Der **Write-Beat** schreibt byte-genau per `sd_dqm = ~wmask` – **ohne** 32↔16-
  Brücke und **ohne** Read-Modify-Write.
- Fallen: das **`armed`**-Handshake-Flag, der exakte **CAS-Abgriff** in `S_WCL`,
  `REF_INTERVAL`, und die Sim-vs-Die-Parameter.
- Verifiziert gegen `sdram32_model.v` (**25/25**) und **am echten GW2AR-Die
  validiert** (Silizium).

Theorie und Timing zu diesem Code stehen in [Kapitel 13](13-sdram.md) und
[Vertiefung V3](V3-sdram-timing.md).

---

*Weiter mit [K7 – Code-Durchgang: der SoC-Top und die Bus-Fabric](K7-code-soc-top.md).*
