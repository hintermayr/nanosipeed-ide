# V7 – Der SoC-Bus und die Adressdekodierung Takt für Takt

Dieses Kapitel ist die „Zeitlupe" der **Bus-Fabric**. [Kapitel 14](14-soc-top.md)
hat gezeigt, *dass* CPU, Boot-RAM, UART, CLINT, PLIC und SDRAM über einen
gemeinsamen Bus zusammengeschaltet sind. [Vertiefung V1](V1-datenpfad-detail.md)
hat verfolgt, wie die CPU intern einen Befehl abarbeitet und dabei `mem_valid`,
`mem_addr` & Co. nach außen legt. Hier schließen wir den Kreis: Wir verfolgen
**Takt für Takt**, wie aus einer von der CPU angelegten Adresse eine Antwort des
*richtigen* Bausteins wird – welches `is_*`-Signal feuert, wie `mem_rdata` und
`mem_ready` zusammengesetzt werden, und wie die kleine SDRAM-Adapter-FSM
(`A_IDLE → A_REQ → A_RESP → A_LOW`) den mehrtaktigen Speicher an den einfachen
CPU-Bus anflanscht.

Die gesamte Darstellung folgt **nur** dem echten Quelltext
`soc_linux_top32.v` (SoC-Top mit nativem 32-Bit-SDRAM, Milestone M9b.2). Alle
Signalnamen, Adressen und Zustände stammen wörtlich aus dieser Datei. Wo es
lehrreich ist, vergleichen wir kurz mit der älteren 16-Bit-Variante
`soc_linux_top.v`.

## V7.1 Was ist ein SoC-Bus?

Ein **Bus** ist der gemeinsame Verbindungsweg zwischen der CPU und allem, worauf
sie zugreift. Unser Bus ist bewusst minimal: Er kennt nur *einen* Master (die
CPU) und mehrere *Slaves* (Boot-RAM, UART, CLINT, PLIC, SDRAM). Es gibt keinen
Arbiter, keine Burst-Protokolle, keine Out-of-Order-Antworten – ein einziger
**req/ready-Handshake** pro Zugriff. Das ist der sogenannte PicoRV32-Memory-Bus,
und er besteht aus genau diesen Leitungen:

| Signal | Richtung | Bedeutung |
|--------|----------|-----------|
| `mem_valid` | CPU → Fabric | „Ich will einen Zugriff" (Anfrage liegt an) |
| `mem_addr[31:0]` | CPU → Fabric | Byte-Adresse des Zugriffs |
| `mem_wdata[31:0]` | CPU → Fabric | zu schreibende Daten |
| `mem_wstrb[3:0]` | CPU → Fabric | Byte-Schreibmaske (0 = Lesen, sonst Schreiben) |
| `mem_instr` | CPU → Fabric | 1 = Befehlsholzugriff (hier ungenutzt im Decode) |
| `mem_ready` | Fabric → CPU | „Zugriff fertig" (1 Takt; bei Lesen liegt `rdata` an) |
| `mem_rdata[31:0]` | Fabric → CPU | gelesene Daten |

Der Vertrag ist einfach: Die CPU hält `mem_valid=1` samt Adresse/Daten stabil,
**bis** die Fabric mit einem einzigen `mem_ready=1`-Takt quittiert. Bei einem
Lesezugriff muss in genau diesem `mem_ready`-Takt auch `mem_rdata` gültig sein.
Danach nimmt die CPU `mem_valid` zurück (siehe
[Vertiefung V1](V1-datenpfad-detail.md), die FSM der CPU). Ob die Quittung nach
*einem* Takt kommt (Boot-RAM, UART) oder nach *vielen* (SDRAM), ist dem Protokoll
egal – genau das macht es so bequem.

So klinkt sich die CPU im SoC-Top ein (`soc_linux_top32.v`, Zeilen 40–45):

```verilog
rv32ima_mmu_core cpu (
    .clk(clk), .resetn(resetn),
    .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_addr(mem_addr),
    .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
    .mem_ready(mem_ready), .mem_rdata(mem_rdata),
    .irq_timer(irq_timer), .irq_soft(irq_soft), .irq_ext(irq_ext));
```

Die drei `irq_*`-Leitungen sind kein Teil des Busses, sondern die
Interrupt-Meldungen von CLINT (Timer/Software) und PLIC (extern) – sie laufen
parallel neben dem Bus her.

📐 **Diagramm – die Bus-Fabric im Überblick:**

```
  ┌──────────┐  mem_valid, mem_addr, mem_wdata, mem_wstrb  ──────►
  │   CPU     │                                                   │
  │ rv32ima  │  ◄── mem_ready, mem_rdata ────────────────────────┤
  │  +MMU    │                                                   │
  └──────────┘                                                   │
       │   Adressdekoder: is_ram / is_sdram / is_clint /         │
       ▼                  is_plic / is_utx / is_ustat / is_urx   │
  ┌────────────────────────────────────────────────────────────┐ │
  │  sc_access = mem_valid && !mem_ready && !is_sdram           │ │
  └────────────────────────────────────────────────────────────┘ │
       │                 │                          │             │
  ┌─────────┐      ┌───────────────────┐     ┌──────────────┐     │
  │ Boot-   │      │ UART / CLINT /     │     │  SDRAM-      │     │
  │ BRAM    │      │ PLIC (1 Takt)      │     │  Adapter-FSM │     │
  │ bram_do │      │ sc_ready, sc_rdata │     │ A_IDLE..A_LOW│     │
  └─────────┘      └───────────────────┘     │ sdram_ready, │     │
       │                 │                   │ sdram_rdata  │     │
       └──── sel_ram ────┘                   └──────────────┘     │
             sc_rdata_mux                          │              │
                    │                              │              │
   mem_ready = sc_ready | sdram_ready              │              │
   mem_rdata = sdram_ready ? sdram_rdata ──────────┘◄─────────────┘
                           : sc_rdata_mux
```

## V7.2 Die Adressdekodierung: die Speicherkarte in Verilog

Die CPU legt eine 32-Bit-**Byte-Adresse** an. *Wer* darauf antwortet, entscheidet
rein kombinatorisch ein Satz von `is_*`-Wires. Jeder davon ist ein Vergleich auf
einen Adressbereich – die Speicherkarte aus [Kapitel 1](01-einleitung.md), direkt
in Hardware gegossen (`soc_linux_top32.v`, Zeilen 47–55):

```verilog
wire is_ram   = (mem_addr < (BRAM_WORDS*4));
wire is_sdram = (mem_addr[31] == 1'b1);
wire is_clint = (mem_addr[31:16] == 16'h0201);
wire is_plic  = (mem_addr[31:24] == 8'h0C);
wire is_utx   = (mem_addr == 32'h0200_0008);
wire is_ustat = (mem_addr == 32'h0200_000C);
wire is_urx   = (mem_addr == 32'h0200_0014);
wire is_write = (mem_wstrb != 4'b0);
wire sc_access = mem_valid && !mem_ready && !is_sdram;
```

Daraus ergibt sich die reale **Speicherkarte** des SoC:

| Bereich (Byte-Adresse) | Signal | Baustein | Dekodier-Regel |
|------------------------|--------|----------|----------------|
| `0x0000_0000` .. `0x0001_FFFF` | `is_ram` | Boot-BRAM | `mem_addr < BRAM_WORDS*4` |
| `0x0200_0008` | `is_utx` | UART senden (TX) | exakte Adresse |
| `0x0200_000C` | `is_ustat` | UART-Status (tx_busy, rx_has) | exakte Adresse |
| `0x0200_0014` | `is_urx` | UART empfangen (RX) | exakte Adresse |
| `0x0201_0000` .. `0x0201_FFFF` | `is_clint` | CLINT (mtime/mtimecmp/msip) | `mem_addr[31:16]==0x0201` |
| `0x0C00_0000` .. `0x0CFF_FFFF` | `is_plic` | PLIC | `mem_addr[31:24]==0x0C` |
| `0x8000_0000` .. | `is_sdram` | SDRAM-Hauptspeicher | `mem_addr[31]==1` |

Zwei Dinge sind hier bemerkenswert:

- **BRAM-Größe aus Parameter.** `is_ram` vergleicht nicht gegen eine feste Zahl,
  sondern gegen `BRAM_WORDS*4`. Bei `BRAM_WORDS = 32768` (Standard) sind das
  `32768*4 = 131072 = 0x2_0000` Bytes, also 128 KiB. Vergrößert man das Boot-RAM,
  verschiebt sich die Grenze automatisch mit.
- **SDRAM per oberstem Bit.** `is_sdram` prüft nur `mem_addr[31]`. Alles ab
  `0x8000_0000` gehört dem SDRAM. Das ist billig in Hardware (ein einziges Bit)
  und passt zum RISC-V-Konvention, den Hauptspeicher hoch zu legen.

Die letzte Zeile ist der heimliche Star: `sc_access` fasst zusammen, *wann* ein
Einzeltakt-Slave („single-cycle", daher `sc_`) überhaupt dran ist –
`mem_valid && !mem_ready && !is_sdram`. Also: Es liegt eine Anfrage an, sie ist
noch nicht quittiert, **und** sie zielt nicht aufs SDRAM. Damit ist der Bus sauber
in zwei Welten geteilt: `is_sdram` → Adapter-FSM, alles andere → der
`sc_access`-Pfad.

## V7.3 Lese-/Schreib-Multiplexing: wie `mem_rdata` und `mem_ready` entstehen

Alle Einzeltakt-Slaves teilen sich **einen** Always-Block, der bei jedem
`sc_access` genau einen `sc_ready`-Takt erzeugt und die passenden Lesedaten nach
`sc_rdata` legt (`soc_linux_top32.v`, Zeilen 98–122):

```verilog
reg        sc_ready, sel_ram; reg [31:0] sc_rdata;
wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
always @(posedge clk) begin
    sc_ready <= 1'b0; utx_start <= 1'b0;
    if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; end
    else begin
        // ... RX-FIFO-Buchhaltung (siehe V7.5) ...
        if (sc_access) begin
            sc_ready <= 1'b1; sel_ram <= is_ram;
            if (is_write) begin
                if (is_utx) begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
            end else begin
                if      (is_clint) sc_rdata <= clint_rdata;
                else if (is_plic)  sc_rdata <= plic_rdata;
                else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
                else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};   // Kopf des FIFO
                else               sc_rdata <= 32'd0;
            end
        end
    end
end
wire [31:0] sc_rdata_mux = sel_ram ? bram_do : sc_rdata;
```

Hier steckt eine feine, aber wichtige Mechanik:

1. **`sc_ready` ist per Default 0** (erste Zeile im Block) und wird nur bei einem
   `sc_access` für *genau einen* Takt auf 1 gesetzt. Dadurch kommt die Quittung
   automatisch einen Takt nach der Anfrage – der registrierte (getaktete) Zugriff
   sorgt für die Ein-Takt-Latenz.
2. **Schreiben** ist fast ein No-Op: Nur das UART-TX hat eine Wirkung
   (`utx_byte`/`utx_start`). CLINT und PLIC schreiben über ihre *eigenen*
   `wen`-Eingänge (siehe unten), nicht über diesen `sc_rdata`-Zweig.
3. **Lesen** ist eine Prioritäts-Kaskade (`if/else if`) über die `is_*`-Signale.
   Fällt keiner, liefert der Bus `0`.
4. **Das BRAM ist Sonderfall.** Es taucht in der `sc_rdata`-Kaskade *gar nicht*
   auf. Stattdessen merkt sich der Block in `sel_ram`, ob der aktuelle Zugriff ein
   BRAM-Zugriff war, und der finale Mux `sc_rdata_mux` wählt zwischen dem
   BRAM-Leseport `bram_do` und dem allgemeinen `sc_rdata`. Warum das sein *muss*,
   steht in V7.5.

CLINT und PLIC bekommen ihre Schreib-/Lesefreigaben direkt aus der Dekodierung
(`soc_linux_top32.v`, Zeilen 69–78):

```verilog
wire clint_wen = is_clint && sc_access && is_write;
wire plic_wen  = is_plic  && sc_access && is_write;
wire plic_ren  = is_plic  && sc_access && !is_write;
```

So bekommt jeder dieser Slaves nur dann einen aktiven `wen`/`ren`, wenn er
tatsächlich adressiert ist, der Bus einen Zugriff treibt (`sc_access`) und die
Richtung stimmt. Ihre `rdata` fließen oben in die `sc_rdata`-Kaskade.

Ganz am Ende des Moduls werden die beiden Welten (Einzeltakt vs. SDRAM) zur
CPU-Antwort verschmolzen (`soc_linux_top32.v`, Zeilen 167–168):

```verilog
assign mem_ready = sc_ready | sdram_ready;
assign mem_rdata = sdram_ready ? sdram_rdata : sc_rdata_mux;
```

Das ist die ganze „Fabric": ein **ODER** über die beiden `ready`-Quellen und ein
**Mux** über die beiden `rdata`-Quellen. Weil `sc_access` per Konstruktion nie
feuert, wenn `is_sdram` gilt, können `sc_ready` und `sdram_ready` nie im selben
Takt beide 1 sein – der Mux ist konfliktfrei.

### V7.3.1 Ein Lesezugriff auf den UART-Status Takt für Takt

Ein Lesezugriff auf `UART_STAT` (`0x0200_000C`) läuft so ab:

| Takt | `mem_valid` | `mem_addr` | `is_ustat` | `sc_access` | `sc_ready` | an die CPU |
|------|-------------|------------|------------|-------------|------------|------------|
| 1 | 1 | `0x0200000C` | 1 | 1 | 0 | – (noch keine Quittung) |
| 2 | 1 | `0x0200000C` | 1 | 0¹ | **1** | `mem_ready=1`, `mem_rdata={30'b0, rx_has, utx_busy}` |
| 3 | 0 | – | – | 0 | 0 | CPU hat Datum übernommen, nimmt `valid` zurück |

¹ In Takt 2 ist `sc_access` bereits wieder 0, weil `mem_ready` nun 1 ist
(`sc_access = mem_valid && !mem_ready && …`). Der Zugriff ist eine
**Ein-Takt-Transaktion**: In Takt 1 feuert `sc_access`, registriert `sc_ready<=1`
und `sc_rdata<=…`; in Takt 2 liegen beide an und die CPU liest.

## V7.4 Der SDRAM-Adapter als kleine Zustandsmaschine

Das SDRAM antwortet **nicht** in einem Takt. Sein Controller (`sdram32.v`,
[Kapitel 13](13-sdram.md)) spricht sein eigenes `req/ready`-Protokoll über die
Signale `sd_req`, `sd_we`, `sd_wmask`, `sd_waddr`, `sd_wdata32` → `sd_ready`,
`sd_rdata`. Der Adapter übersetzt zwischen diesem mehrtaktigen Controller-Bus und
dem einfachen CPU-Bus. Er ist eine **Vier-Zustands-FSM**
(`soc_linux_top32.v`, Zeilen 139–165):

```verilog
localparam A_IDLE=0, A_REQ=1, A_RESP=2, A_LOW=3;
reg [1:0]  astate;
reg        sdram_ready; reg [31:0] sdram_rdata;
wire [AW-1:0] word_addr = mem_addr[AW+1:2];   // 32-Bit-Wortadresse im SDRAM

always @(posedge clk) begin
    if (!resetn) begin astate<=A_IDLE; sd_req<=1'b0; sdram_ready<=1'b0; end
    else begin
        sdram_ready <= 1'b0;
        case (astate)
            A_IDLE: begin
                sd_req <= 1'b0;
                if (mem_valid && is_sdram) begin
                    sd_req   <= 1'b1; sd_we <= is_write;
                    sd_wmask <= is_write ? mem_wstrb : 4'hF;
                    sd_waddr <= word_addr; sd_wdata32 <= mem_wdata;
                    astate   <= A_REQ;
                end
            end
            A_REQ: if (sd_ready) begin
                       sdram_rdata <= sd_rdata; sd_req <= 1'b0; astate <= A_RESP;
                   end
            A_RESP: begin sdram_ready <= 1'b1; astate <= A_LOW; end
            A_LOW:  if (!mem_valid) astate <= A_IDLE;
        endcase
    end
end
```

Gehen wir die vier Zustände durch:

- **`A_IDLE`** – Ruhe. `sd_req` liegt auf 0. Sobald `mem_valid && is_sdram`, wird
  die Anfrage *gelatcht*: Schreib-/Lese-Richtung (`sd_we = is_write`), die
  Byte-Maske (`sd_wmask`, siehe unten), die Wortadresse (`sd_waddr = word_addr`)
  und die Schreibdaten (`sd_wdata32 = mem_wdata`). `sd_req` geht auf 1, und die FSM
  wechselt nach `A_REQ`.
- **`A_REQ`** – Warten auf den Controller. Die FSM verharrt hier, **bis** der
  SDRAM-Controller `sd_ready` meldet. Dann übernimmt sie die gelesenen Daten
  (`sdram_rdata <= sd_rdata`), nimmt `sd_req` zurück und geht nach `A_RESP`. Bei
  einem Schreibzugriff ist `sd_rdata` bedeutungslos, wird aber trotzdem gelatcht –
  billiger als eine Fallunterscheidung.
- **`A_RESP`** – Quittung an die CPU. Genau hier (und nur hier) setzt die FSM
  `sdram_ready <= 1'b1`. Weil `sdram_ready` am Blockanfang per Default auf 0 steht,
  ist das ein **Ein-Takt-Puls** – exakt der `mem_ready`-Takt, den der CPU-Bus
  erwartet. Danach weiter nach `A_LOW`.
- **`A_LOW`** – der „Gap". Die FSM wartet, bis die CPU `mem_valid` *zurücknimmt*,
  und kehrt erst dann nach `A_IDLE` zurück.

⚠️ **Warum `A_LOW` kein Luxus ist.** Ohne diesen Zustand würde die FSM direkt von
`A_RESP` nach `A_IDLE` zurückfallen. Dann läge im nächsten Takt `mem_valid` oft
noch an (die CPU braucht einen Takt, um `valid` zurückzunehmen), die FSM würde die
*gleiche* Transaktion ein zweites Mal starten – ein Doppelzugriff. `A_LOW`
erzwingt, dass `mem_valid` erst auf 0 gewesen sein muss, bevor eine neue Anfrage
angenommen wird. Der Quelltext nennt das in Zeile 138 den „Gap für `armed`,
SB_LOW gegen Doppelstart".

### V7.4.1 Die Adress- und Maskenbildung

Zwei Umrechnungen passieren beim Übergang vom Byte-Bus zum SDRAM:

- **`word_addr = mem_addr[AW+1:2]`** – aus der Byte-Adresse wird die
  **32-Bit-Wortadresse**. Die unteren zwei Bits (`[1:0]`) sind die Byte-Position
  innerhalb des Wortes und entfallen; `AW = BABITS + ROWBITS + COLBITS` ist die
  Wortadressbreite des SDRAM (Bank + Zeile + Spalte, siehe
  [Kapitel 13](13-sdram.md)). Weil der 32-Bit-Controller genau ein 32-Bit-Wort pro
  Zugriff liefert, ist das eine simple Rechtsverschiebung um 2 – kein
  Read-Modify-Write, keine Halbwort-Zerlegung.
- **`sd_wmask = is_write ? mem_wstrb : 4'hF`** – beim Schreiben reicht die
  CPU-Byte-Maske `mem_wstrb` unverändert bis zu den **DQM**-Leitungen des SDRAM
  durch (byte-genaues Schreiben direkt in Hardware). Beim Lesen ist die Maske
  bedeutungslos und wird auf „alle Bytes" (`4'hF`) gesetzt.

Das ist der zentrale Gewinn der 32-Bit-Variante: Ein CPU-Zugriff = **ein**
SDRAM-Zugriff. Die byte-genaue `wstrb`-Maske (aus
[Vertiefung V1](V1-datenpfad-detail.md), Trace SW) reist direkt bis zu den
DQM-Pins.

📐 **Diagramm – die Adapter-FSM:**

```mermaid
stateDiagram-v2
    [*] --> A_IDLE
    A_IDLE --> A_REQ: mem_valid && is_sdram\n(sd_req=1, Adresse/Daten/Maske latchen)
    A_IDLE --> A_IDLE: sonst (sd_req=0)
    A_REQ --> A_REQ: !sd_ready (warten)
    A_REQ --> A_RESP: sd_ready\n(sdram_rdata<=sd_rdata, sd_req=0)
    A_RESP --> A_LOW: sdram_ready=1 (1-Takt-Puls an CPU)
    A_LOW --> A_LOW: mem_valid (warten)
    A_LOW --> A_IDLE: !mem_valid (Gap: gegen Doppelstart)
```

### V7.4.2 Ein SDRAM-Lesezugriff Takt für Takt

Angenommen, die CPU liest ein Wort aus `0x8000_0040`, und der SDRAM-Controller
braucht (vereinfacht) drei Takte bis `sd_ready`:

| Takt | `astate` | `sd_req` | `sd_ready` | `sdram_ready` | Aktion |
|------|----------|----------|------------|---------------|--------|
| 1 | A_IDLE | 0→1 | 0 | 0 | `mem_valid && is_sdram`: Anfrage latchen, `sd_req<=1`, → A_REQ |
| 2 | A_REQ | 1 | 0 | 0 | warten |
| 3 | A_REQ | 1 | 0 | 0 | warten |
| 4 | A_REQ | 1→0 | **1** | 0 | `sd_ready`: `sdram_rdata<=sd_rdata`, → A_RESP |
| 5 | A_RESP | 0 | – | **1** | **`mem_ready=1`**, `mem_rdata=sdram_rdata` → CPU liest |
| 6 | A_LOW | 0 | – | 0 | CPU nimmt `mem_valid` zurück, → A_IDLE |

Das SDRAM braucht also je nach Timing deutlich mehr als die drei bis fünf Takte
eines Boot-RAM-Zugriffs ([Vertiefung V1](V1-datenpfad-detail.md)) – der Grund,
warum der Linux-Boot aus dem SDRAM in Minuten statt Sekunden misst.

### V7.4.3 Kurzvergleich: die 16-Bit-Brücke in `soc_linux_top.v`

Die ältere SoC-Variante `soc_linux_top.v` hängt an einem **16-Bit**-SDRAM. Dort
muss jedes 32-Bit-Wort in **zwei** 16-Bit-Transfers zerlegt werden, und ein
byte-genaues Schreiben wird zum **Read-Modify-Write** (erst beide Hälften lesen,
Bytes einmischen, beide Hälften zurückschreiben). Entsprechend groß ist dort die
FSM – elf Zustände statt vier
(`soc_linux_top.v`: `SB_IDLE, SB_RD0, SB_RD0G, SB_RD1, SB_RD1G, SB_WR0, SB_WR0G,
SB_WR1, SB_WR1G, SB_RESP, SB_LOW`) mit zwei Halbwort-Adressen `half0`/`half1`.
Die 32-Bit-Variante `soc_linux_top32.v` spart genau diese Komplexität: `word_addr`
statt `half0`/`half1`, `sd_wmask = mem_wstrb` statt RMW, `A_REQ` statt der vier
`SB_RD*`/`SB_WR*`-Paare. Das `SB_LOW`/`A_LOW`-Gap gegen Doppelstart ist in *beiden*
gleich wichtig.

## V7.5 Reale Projektfallen

### Falle 1: Die BSRAM-Inferenz des Boot-RAM

Das Boot-RAM muss auf **Block-RAM (BSRAM)** abgebildet werden, nicht auf verteiltes
LUT-RAM – sonst passt das Design nicht aufs FPGA (in [Kapitel 14](14-soc-top.md)
ausführlich: 149 % → 27 % Auslastung). Die Lösung im echten Code ist, das RAM in
einen **eigenen** Always-Block mit **bedingungslosem registriertem Leseport** zu
legen (`soc_linux_top32.v`, Zeilen 81–95):

```verilog
(* syn_ramstyle = "block_ram" *)
reg [31:0] bram [0:BRAM_WORDS-1];
initial if (BRAM_INIT != "") $readmemh(BRAM_INIT, bram);
wire [31:0] bram_widx = mem_addr >> 2;
wire        ram_we = sc_access && is_write && is_ram;
reg  [31:0] bram_do;
always @(posedge clk) begin
    if (ram_we) begin
        if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
        if (mem_wstrb[1]) bram[bram_widx][15:8]  <= mem_wdata[15:8];
        if (mem_wstrb[2]) bram[bram_widx][23:16] <= mem_wdata[23:16];
        if (mem_wstrb[3]) bram[bram_widx][31:24] <= mem_wdata[31:24];
    end
    bram_do <= bram[bram_widx];      // bedingungslos, jeden Takt
end
```

Der Schlüssel ist die **letzte Zeile**: `bram_do <= bram[bram_widx]` steht *außer*
jeder `if`-Bedingung. Das RAM liefert in jedem Takt ein Wort an `bram_do`, egal ob
überhaupt ein BRAM-Zugriff läuft. Genau dieses Muster – ein getakteter, synchroner
Leseport ohne Enable – erkennt die Synthese als echtes BSRAM. Das `(*
syn_ramstyle = "block_ram" *)`-Attribut bekräftigt das.

Der Preis dafür ist, dass `bram_do` *immer* etwas enthält, auch bei Zugriffen auf
andere Slaves. Deshalb braucht es den `sel_ram`-Mux aus V7.3: Der allgemeine Block
merkt sich `sel_ram <= is_ram`, und `sc_rdata_mux = sel_ram ? bram_do : sc_rdata`
wählt den BRAM-Leseport nur dann, wenn der Zugriff wirklich das Boot-RAM betraf.
Der unbedingte Leseport (für die Synthese) und der selektive Mux (für die
Korrektheit) gehören also zusammen.

### Falle 2: Der UART-RX-FIFO

Die naive UART-Empfangslogik hat nur ein einziges `rx_valid`-Flag. Beim
interaktiven REPL (Zeichen tippen → Echo zurück) überschreibt dann das nächste
ankommende Zeichen das vorige, bevor die CPU es gelesen hat – Eingaben gehen
verloren. Die Lösung ist ein **16 Byte tiefer RX-FIFO**, der Empfang und CPU-Lesen
entkoppelt (`soc_linux_top32.v`, Zeilen 62–66 und 99–107):

```verilog
reg [7:0] rxfifo[0:15];
reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
wire rx_has  = (rxcount != 5'd0);
wire rx_full = (rxcount == 5'd16);
// ...
wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
// ... im getakteten Block:
if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
if (do_pop) rxr <= rxr + 4'd1;
rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
```

Der FIFO füllt sich am `rxw`-Zeiger, wenn der UART-Empfänger ein Byte meldet
(`urx_ready`), und leert sich am `rxr`-Zeiger, wenn die CPU `UART_RX` liest
(`do_pop`). `rxcount` zählt den Füllstand und kann in *einem* Takt gleichzeitig
+1 (neues Byte) und −1 (CPU liest) verrechnen. Das gelesene Datum ist immer der
Kopf des FIFO: `is_urx` liefert `{24'b0, rxfifo[rxr]}` (siehe V7.3). Das `rx_has`-
Bit meldet außerdem dem PLIC einen externen Interrupt
(`.src({6'b0, rx_has})`, Zeile 78) und taucht im `UART_STAT`-Wort auf. Details und
die REPL-Geschichte stehen in [Kapitel K12](K12-uart-rx-fifo.md).

## V7.6 Verifikation

Die gesamte Bus-Fabric – Adressdekodierung, Einzeltakt-Multiplexing **und** der
SDRAM-Adapter – ist end-to-end verifiziert. Die Boot-Firmware `test_m9soc.c`
prüft in *einem* Durchlauf UART-Konsole, SDRAM-Zugriffe (Vollwort und byte-genau
über `mem_wstrb` → `sd_wmask` → DQM) und den Timer-Interrupt, alles über die echte
Fabric dieses Moduls:

```bash
./sim_m9b2.sh    # SoC-Top (32-Bit-SDRAM nativ, soc_linux_top32.v) → PASS 11/11
```

Ergebnis: **11/11**. Derselbe SoC-Top ist anschließend als Bitstream **am Board
validiert** worden ([Kapitel 14](14-soc-top.md)).

## V7.7 Zusammenfassung

- Der SoC-Bus ist ein minimaler **req/ready-Handshake**: `mem_valid`/`mem_addr`/
  `mem_wdata`/`mem_wstrb` hin, `mem_ready`/`mem_rdata` zurück – quittiert in genau
  *einem* `mem_ready`-Takt, egal wie viele Takte der Slave braucht.
- Die **Adressdekodierung** ist ein Satz `is_*`-Wires (`is_ram`, `is_sdram`,
  `is_clint`, `is_plic`, `is_utx`, `is_ustat`, `is_urx`) – die Speicherkarte in
  Verilog, mit SDRAM ab `0x8000_0000` (`mem_addr[31]`).
- `sc_access` trennt die **Einzeltakt-Welt** von der **SDRAM-Welt**; am Ende
  verschmelzen `mem_ready = sc_ready | sdram_ready` und ein Mux über `mem_rdata`
  beide zur CPU-Antwort.
- Der **SDRAM-Adapter** ist eine Vier-Zustands-FSM (`A_IDLE → A_REQ → A_RESP →
  A_LOW`); `A_LOW` ist das Gap gegen Doppelstart. `word_addr` und
  `sd_wmask = mem_wstrb` ersetzen die RMW-Brücke der 16-Bit-Variante.
- **Fallen:** das Boot-RAM mit **bedingungslosem registriertem Leseport**
  (BSRAM-Inferenz) plus `sel_ram`-Mux; der **RX-FIFO** gegen verlorene
  REPL-Eingaben.
- End-to-end verifiziert (`sim_m9b2`, **11/11**) und am Board validiert.

---

*Querverweis: Die Gesamtsicht dieses SoC-Tops – alle Bausteine, beide
Board-Varianten und der Weg zum Bitstream – steht in
[Kapitel 14 – Der SoC-Top und die Bus-Fabric](14-soc-top.md).*
