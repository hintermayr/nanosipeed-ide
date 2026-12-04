# S10 – Eine eigene Peripherie hinzufügen (von der Idee zum getesteten Treiber)

Bis hierher hat der eigene RISC-V schon eine ganze Reihe von Peripherie bekommen:
UART, GPIO, PWM/SPI/I2C/I2S (`periph_mac.v`, [E2](E2-pwm-spi-i2c-i2s.md)), CAN
(`can_mac.v`), SD-Karte (`sd_mac.v`) und Ethernet (`eth_mac.v`). Was auf den ersten
Blick nach vier sehr verschiedenen Bausteinen aussieht, folgt in Wahrheit **immer
demselben Rezept**. Wer dieses Rezept einmal verstanden hat, kann in einem
Nachmittag einen beliebigen neuen Block anflanschen – vom Zähler über einen
Display-Controller bis zum Quarz-Frequenzmesser.

Dieses Kapitel destilliert das Muster aus den real existierenden Controllern des
Projekts heraus und wendet es Schritt für Schritt auf ein **neues, kleines
Lehrbeispiel** an: einen memory-mapped **Lauflicht-/Blink-Controller**. Am Ende
hast du einen Verilog-Wrapper, einen C-Treiber, eine Testbench und den Weg aufs
Board.

> ⚠️ **Hinweis:** Der `blink_mac`-Block in diesem Kapitel ist ein *Lehrbeispiel*,
> das eigens für diese Anleitung erdacht wurde. Er ist **nicht** Teil des realen
> Projektcodes – anders als `eth_mac.v`, `sd_mac.v`, `can_mac.v` und
> `periph_mac.v`, aus denen das Muster stammt. Der Code ist aber vollständig und
> lauffähig im Stil des Projekts gehalten; du kannst ihn 1:1 übernehmen.

## S10.1 Das immer gleiche Rezept

Jede Peripherie im Projekt entsteht in denselben sieben Schritten. Einmal
verinnerlicht, wird das zur Routine:

```mermaid
graph TD
    A["1. Logik-Core<br/>(ggf. src/cores/*.v)<br/>z.B. pwm.v, spi_master.v, can_tx.v"]
      --> B["2. Memory-mapped Wrapper<br/>*_mac.v an Basisadresse<br/>Register ueber off = addr[7:0]"]
    B --> C["3. Einbindung in den SoC-Bus<br/>is_*-Dekodierung + rdata-Mux<br/>(siehe V7)"]
    C --> D["4. C-Treiber<br/>#define der Register (volatile)<br/>bequeme Treiberfunktionen"]
    D --> E["5. Testbench + Modell<br/>tb_*.v (+ Verhaltensmodell<br/>der Gegenstelle)"]
    E --> F["6. sim_*.sh<br/>Firmware bauen -> iverilog -> vvp<br/>PASS/FAIL automatisch"]
    F --> G["7. Pins im .cst + Bitstream<br/>IO_LOC/IO_PORT, build_board.sh<br/>(siehe S4)"]
```

| Schritt | Datei(en) im Projekt | reales Beispiel |
|---------|----------------------|-----------------|
| 1 Logik-Core | `src/cores/*.v` | `pwm.v`, `spi_master.v`, `i2c_master.v`, `can_tx.v`/`can_rx.v`, `sd_spi.v` |
| 2 Wrapper | `*_mac.v` | `periph_mac.v`, `can_mac.v`, `sd_mac.v`, `eth_mac.v` |
| 3 Bus | `soc_*_board.v` / `soc_linux_top32.v` | `is_eth`, `is_clint`, … + `sc_rdata`-Mux |
| 4 Treiber | `*_demo.c` | `periph_demo.c`, `web_demo.c` |
| 5 Testbench | `tb_*.v` + `*_model.v` | `tb_web.v` + `w5500_model.v`, `i2c_slave_model.v` |
| 6 Sim-Skript | `sim_*.sh` | `sim_web.sh`, `sim_periph.sh` |
| 7 Board | `*.cst` + `build_*.sh` | `soc_core_board.cst`, `build_board.sh` |

Nicht jeder Block braucht alle Schritte: Ein einfacher Baustein (wie unser
Blink-Beispiel) kommt ohne separaten Core aus, und ein Block ohne externe
Gegenstelle braucht kein Verhaltensmodell. Das Gerüst bleibt identisch.

## S10.2 Die Anatomie eines `*_mac`-Wrappers

Bevor wir selbst einen bauen, schauen wir uns an, was **alle** realen Wrapper
gemeinsam haben. Nimm `eth_mac.v` als Blaupause. Jeder `*_mac`-Block hat exakt
dieselbe Außenhaut:

```verilog
module eth_mac #(parameter DIV = 4) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,      // Schreibfreigabe (vom Bus)
    input  wire        ren,      // Lesefreigabe  (vom Bus)
    input  wire [31:0] addr,     // volle CPU-Adresse
    input  wire [31:0] wdata,    // zu schreibende Daten
    output reg  [31:0] rdata,    // gelesene Daten (zum Bus)
    // ... danach die geraetespezifischen Pins (SPI, CAN, SD, ...) ...
);
    wire [7:0] off = addr[7:0];  // Register-Offset innerhalb des Blocks
```

Das sind die **sechs immer gleichen Bus-Signale** (`clk`, `resetn`, `wen`, `ren`,
`addr`, `wdata`, `rdata`) plus die gerätespezifischen Pins. Und die entscheidende
Zeile: `wire [7:0] off = addr[7:0]`. Nur die untersten 8 Bit der Adresse wählen
das Register *innerhalb* des Blocks – welcher Block überhaupt gemeint ist,
entscheidet der Bus weiter oben (`is_*`, S10.5). Dadurch sieht jeder Wrapper seine
Register bei `0x00`, `0x04`, `0x08`, … – unabhängig von seiner Basisadresse.

Darin stecken dann **zwei** Always-Blöcke, und die sehen in *jedem* `*_mac` gleich
aus:

1. Ein **getakteter** Block (`always @(posedge clk)`) für das **Schreiben**: eine
   `case (off)`-Verzweigung, die bei `wen` die Schreibregister setzt oder
   Aktionen anstößt. Hier stehen auch Default-Pulse (`bstart <= 1'b0;` bzw.
   `spi_start <= 1'b0;`) und der Reset.
2. Ein **kombinatorischer** Block (`always @*`) für das **Lesen**: eine zweite
   `case (off)`, die `rdata` je nach Offset mit Status oder Daten belegt und
   sonst `0` liefert.

In `eth_mac.v` sieht das so aus (gekürzt):

```verilog
always @(posedge clk) begin
    if (!resetn) begin ... end
    else begin
        bstart <= 1'b0;                  // Default: Puls nur 1 Takt
        if (wen) case (off)
            8'h00: begin txbyte <= wdata[7:0]; bstart <= 1'b1; busy <= 1'b1; end
            8'h04: eth_cs <= ~wdata[0];
            default: ;
        endcase
        // ... Byte-Engine ...
    end
end

always @(*) begin
    rdata = 32'd0;
    if (ren) case (off)
        8'h00: rdata = {24'd0, rxb};     // zuletzt empfangenes Byte
        8'h08: rdata = {31'd0, busy};    // Status
        default: rdata = 32'd0;
    endcase
end
```

💡 **Die Registerkarten-Konvention.** Alle realen Blöcke benennen ihre Register
nach einem kleinen, wiederkehrenden Vokabular – meist drei Rollen:

| Rolle | Bedeutung | reales Beispiel |
|-------|-----------|-----------------|
| **DATA** | Nutzdaten rein/raus | `eth` 0x00 DATA, `sd` 0x0C BUFDATA, `periph` 0x30 I2S_SAMPLE |
| **CTRL** | Kommandos/Startbits | `sd` 0x00 CTRL, `can` 0x10 TX_START, `periph` 0x28 I2C_CTRL |
| **STAT** | Status/busy/ready/error | `eth` 0x08 STAT, `sd` 0x00 STAT, `can` 0x14 RX_STAT |

Zwei Feinheiten, die sich lohnen zu kennen:

- **Dieselbe Adresse, zwei Bedeutungen.** `eth_mac` legt bei `0x00` *Schreiben* =
  Byte senden und *Lesen* = Byte empfangen. `sd_mac` legt bei `0x00` *Schreiben* =
  CTRL und *Lesen* = STAT. Das ist erlaubt, weil der Schreibpfad (`wen`-Block) und
  der Lesepfad (`ren`-Block) getrennt sind. Es spart Adressen.
- **Startbits sind Ein-Takt-Pulse.** `bstart`, `spi_start`, `tx_start`, `i2c_swr`
  werden am Blockanfang per Default auf `0` gesetzt und im `case` für genau einen
  Takt auf `1`. So löst ein einziger Schreibzugriff genau eine Aktion aus.

## S10.3 Das Lehrbeispiel entwerfen: ein Blink-/Lauflicht-Controller

Jetzt bauen wir selbst. Die Aufgabe: ein Block, der auf Kommando ein **Lauflicht**
über die Board-LEDs schickt (ein wanderndes „an"-Bit), die **Geschwindigkeit** aus
einem Register nimmt, die **abgeschlossenen Durchläufe zählt** und nebenbei die
LEDs auch **direkt** setzen lässt. Klein genug, um alles in einen Wrapper zu
packen – groß genug, um alle vier Registerrollen (DATA/CTRL/STAT + ein Zähler) und
einen sauberen **busy/ready-Handshake** zu zeigen.

📐 **Registerkarte** (Basis `0x0200_6000`, `off = addr[7:0]`):

| Offset | R/W | Name | Bedeutung |
|--------|-----|------|-----------|
| `0x00` | W | `CTRL` | Bit0 = start (ein Lauflicht-Durchlauf), Bit1 = clr (Zähler + LEDs auf 0) |
| `0x00` | R | `STAT` | Bit0 = busy (Lauflicht läuft gerade) |
| `0x04` | W | `DIV` | [15:0] Schrittdauer in Takten (Blinkgeschwindigkeit) |
| `0x08` | R | `COUNT` | abgeschlossene Durchläufe (32 Bit) |
| `0x0C` | RW | `LED` | [5:0] direkte LED-Bits (nur wirksam, wenn **nicht** busy) |

Beachte, wie sich das ins reale Vokabular einfügt: `CTRL`/`STAT` teilen sich
`0x00` wie bei `sd_mac`, `busy` sitzt im STAT-Bit0 wie bei `eth`/`sd`, und `COUNT`
ist ein nur-lesbarer Zählerstand wie `RX_ID`/`RX_DATA` bei `can_mac`.

Die **freie Basisadresse** `0x0200_6000` wählen wir im UART/Peripherie-Fenster
`0x0200_xxxx`, oberhalb der schon belegten Blöcke (UART `0x0200_0xxx`, CAN
`0x0200_2xxx`, periph `0x0200_3xxx`, SD `0x0200_4xxx`, Ethernet `0x0200_5xxx`).
Jeder Block bekommt sein eigenes 4-KiB-Fenster (`addr[31:12]`), damit die
Dekodierung einfach bleibt (S10.5).

## S10.4 Schritt 2: Der Wrapper `blink_mac.v`

So sieht der komplette Wrapper aus – dieselbe Außenhaut und dieselben zwei
Always-Blöcke wie bei `eth_mac`, nur mit unserer Lauflicht-Logik dazwischen:

```verilog
// blink_mac.v – LEHRBEISPIEL (nicht Teil des realen Projektcodes!)
// Memory-mapped Lauflicht-/Blink-Controller fuer den eigenen RISC-V-SoC.
// Registerkarte (Basis 0x0200_6000, off = addr[7:0]):
//   0x00 W  CTRL   Bit0=start (ein Lauflicht-Durchlauf), Bit1=clr
//   0x00 R  STAT   Bit0=busy  (Lauflicht laeuft gerade)
//   0x04 W  DIV    [15:0] Schrittdauer in Takten
//   0x08 R  COUNT  abgeschlossene Durchlaeufe (32 Bit)
//   0x0C RW LED    [5:0] direkte LED-Bits (nur wenn !busy)
`default_nettype none

module blink_mac #(parameter N = 6) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    output wire [N-1:0] blink_led          // -> Board-LEDs / Header-Pins
);
    wire [7:0] off = addr[7:0];

    // ---- interne Register / Zustand ----
    reg [15:0] div;                        // Schrittdauer
    reg [15:0] divcnt;                     // Vorteiler-Zaehler
    reg [N-1:0] led_reg;                   // aktuelles LED-Muster
    reg [$clog2(N):0] pos;                 // Position des wandernden Bits
    reg [31:0] runs;                       // abgeschlossene Durchlaeufe
    reg        busy;                       // Lauflicht laeuft

    assign blink_led = led_reg;

    // ---- getakteter Block: Schreiben + Lauflicht-FSM ----
    always @(posedge clk) begin
        if (!resetn) begin
            div <= 16'd270000;             // ~10 ms bei 27 MHz
            divcnt <= 16'd0; led_reg <= {N{1'b0}};
            pos <= 0; runs <= 32'd0; busy <= 1'b0;
        end else begin
            // --- Registerzugriffe ---
            if (wen) case (off)
                8'h00: begin
                    if (wdata[0] && !busy) begin        // start (nur wenn frei)
                        busy    <= 1'b1;
                        pos     <= 0;
                        divcnt  <= div;
                        led_reg <= {{(N-1){1'b0}}, 1'b1}; // erstes Bit an
                    end
                    if (wdata[1]) begin runs <= 32'd0; led_reg <= {N{1'b0}}; end
                end
                8'h04: div <= wdata[15:0];
                8'h0C: if (!busy) led_reg <= wdata[N-1:0];
                default: ;
            endcase
            // --- Lauflicht-FSM (laeuft, solange busy) ---
            if (busy) begin
                if (divcnt != 16'd0) divcnt <= divcnt - 16'd1;
                else begin
                    divcnt <= div;
                    if (pos == N-1) begin               // letzte Position erreicht
                        busy    <= 1'b0;                 // fertig
                        led_reg <= {N{1'b0}};
                        runs    <= runs + 32'd1;
                    end else begin
                        pos     <= pos + 1'b1;
                        led_reg <= (1 << (pos + 1));     // Bit weiterschieben
                    end
                end
            end
        end
    end

    // ---- kombinatorischer Block: Lesen ----
    always @(*) begin
        rdata = 32'd0;
        if (ren) case (off)
            8'h00: rdata = {31'd0, busy};               // STAT
            8'h08: rdata = runs;                         // COUNT
            8'h0C: rdata = {{(32-N){1'b0}}, led_reg};    // LED zurueckgelesen
            default: rdata = 32'd0;
        endcase
    end
endmodule
```

Vergleiche Zeile für Zeile mit `eth_mac.v` – es ist dasselbe Skelett:

- `wire [7:0] off = addr[7:0];` → Register-Auswahl.
- Getakteter Block mit `if (wen) case (off)` → Schreiben/Kommandos.
- `busy <= 1'b1` beim Start, `busy <= 1'b0` am Ende → der **Handshake**, exakt wie
  `eth_mac` sein `busy` um die SPI-Byte-Engine legt.
- Kombinatorischer Block mit `rdata = 32'd0; if (ren) case (off)` → Lesen.

⚠️ **Falle – der busy/ready-Handshake muss lückenlos sein.** `busy` wird an *einer*
Stelle gesetzt (Start) und an *einer* Stelle wieder gelöscht (letzte Position). Es
gibt keinen Pfad, auf dem `busy` hängenbleibt. Prüfe das immer: Jedes Gerät, dessen
Treiber mit `while (STAT & busy) {}` wartet (SPI, I2C, SD, Ethernet – und hier
unser Blink), friert die CPU **ewig** ein, wenn `busy` nie zurückgeht. In
`eth_mac` setzt die Byte-Engine `busy <= 1'b0` genau beim letzten Bit
(`if (bbit == 4'd1)`); wir tun dasselbe bei `pos == N-1`.

## S10.5 Schritt 3: In den SoC-Bus einhängen

Jetzt bekommt der Block seine Basisadresse. Das ist der Schritt, der am häufigsten
vergessen wird – und ohne den der Wrapper nie angesprochen wird. Die
[Vertiefung V7](V7-soc-bus-detail.md) erklärt die Bus-Fabric im Detail; hier die
drei konkreten Handgriffe am Beispiel von `soc_core_board.v`.

```mermaid
graph LR
    CPU["rv32ima_mmu_core<br/>mem_addr / mem_wdata<br/>mem_wstrb / mem_rdata"]
      --> DEC{"Adressdekoder<br/>is_* = Vergleich auf<br/>mem_addr[31:12]"}
    DEC -->|is_ram| RAM[Boot-BRAM<br/>bram_do]
    DEC -->|is_utx / is_gpio| UART[UART / GPIO]
    DEC -->|"is_blink<br/>(0x02006)"| NEU["blink_mac<br/>(NEU)<br/>blink_rdata"]
    RAM --> MUX["rdata-Mux<br/>sel_ram ? bram_do :<br/>sc_rdata"]
    UART --> MUX
    NEU --> MUX
    MUX --> CPU
```

**(a) Adressdekodierung ergänzen.** Zu den bestehenden `is_*`-Wires kommt einer
für unser 4-KiB-Fenster hinzu (genau im Stil von `is_eth` aus `tb_web.v`, das
`mem_addr[31:12] == 20'h02005` prüft):

```verilog
wire is_blink = (mem_addr[31:12] == 20'h02006);   // 0x0200_6xxx
```

**(b) Instanz anlegen** und mit den Bus-Signalen verdrahten. Das `wen`/`ren`
bildet sich aus „adressiert **und** Zugriff läuft **und** Richtung stimmt" –
derselbe Ausdruck wie bei `eth_mac` in `tb_web.v`
(`.wen(is_eth && access && we)`):

```verilog
wire [31:0] blink_rdata;
wire [5:0]  blink_led;
blink_mac #(.N(6)) u_blink (
    .clk(clk), .resetn(resetn),
    .wen(is_blink && access &&  is_write),
    .ren(is_blink && access && !is_write),
    .addr(mem_addr), .wdata(mem_wdata), .rdata(blink_rdata),
    .blink_led(blink_led)
);
```

**(c) In den rdata-Mux aufnehmen.** Im Board-SoC sammelt der getaktete Block die
Lesedaten der Nicht-BRAM-Slaves in `sc_rdata`. Dort kommt ein `else if` hinzu:

```verilog
// im Lese-Zweig (if (!is_write) ...):
else if (is_blink) sc_rdata <= blink_rdata;
```

⚠️ **Die häufigste Falle überhaupt: den rdata-Mux vergessen.** Du kannst `is_blink`
und die Instanz perfekt verdrahtet haben – wenn `blink_rdata` **nicht** in die
`sc_rdata`-Kaskade einfließt, liest die CPU bei `COUNT`/`STAT` immer `0`, der
Treiber hängt in seiner `while (busy)`-Schleife, und du suchst den Fehler
stundenlang im Wrapper, wo keiner ist. Merke: **Dekodierung, Instanz und
rdata-Mux sind ein Dreiklang** – alle drei oder keiner. (Details, warum der
`sel_ram`-Mux das BRAM gesondert behandelt, in [V7](V7-soc-bus-detail.md), Falle 1.)

💡 **BSRAM-Inferenz – nur relevant, wenn dein Block Speicher enthält.** Unser
Blink-Block hat nur einzelne Register, also kein Thema. Enthält deine Peripherie
aber einen echten **Pufferspeicher** (wie `sd_mac` seinen 512-Byte-Blockpuffer),
dann gilt dieselbe Regel wie fürs Boot-RAM: ein **getakteter, bedingungsloser
Leseport** (`do <= mem[idx];` außerhalb jeder `if`-Bedingung) und das Attribut
`(* syn_ramstyle = "block_ram" *)`, sonst wird aus dem Speicher verteiltes LUT-RAM
und die Auslastung explodiert (149 % statt 27 %, siehe [S4](S4-bitstream-board.md)
und [V7](V7-soc-bus-detail.md)).

## S10.6 Schritt 4: Der C-Treiber

Der Treiber ist bei allen Blöcken gleich gestrickt: pro Register ein `#define` auf
einen `volatile`-Zeiger, darüber ein paar bequeme Funktionen. Das `volatile` ist
hier **Pflicht** – es sagt dem Compiler, dass jeder Zugriff echte Hardware anfasst
und nicht wegoptimiert oder zusammengefasst werden darf (ausführlich in
[G10](G10-volatile-und-mmio.md)). So greift schon `web_demo.c` auf `eth_mac` zu;
wir machen es genauso:

```c
/* blink_demo.c – Treiber + Demo fuer den Lauflicht-Controller (Lehrbeispiel). */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }

/* --- blink_mac --- */
#define BLINK 0x02006000u
#define BLINK_CTRL  (*(volatile unsigned*)(BLINK+0x00u))   /* W: Bit0=start,Bit1=clr */
#define BLINK_STAT  (*(volatile unsigned*)(BLINK+0x00u))   /* R: Bit0=busy           */
#define BLINK_DIV   (*(volatile unsigned*)(BLINK+0x04u))   /* W: Schrittdauer        */
#define BLINK_COUNT (*(volatile unsigned*)(BLINK+0x08u))   /* R: Durchlaeufe         */
#define BLINK_LED   (*(volatile unsigned*)(BLINK+0x0Cu))   /* RW: direkte LED-Bits   */

/* bequeme Treiberfunktionen (das "Stack"-Prinzip, vgl. E2.6) */
static void     blink_speed(unsigned div){ BLINK_DIV = div; }
static void     blink_set(unsigned bits)  { BLINK_LED = bits & 0x3Fu; }
static unsigned blink_runs(void)          { return BLINK_COUNT; }
static void     blink_once(void){
    BLINK_CTRL = 1u;                 /* start */
    while (BLINK_STAT & 1u) { }      /* auf !busy warten (Handshake!) */
}

void main(void){
    ps("\n== Blink-Controller-Demo ==\n");
    blink_speed(270000u);            /* ~10 ms pro Schritt */
    blink_set(0x2Au);                /* direkt: Muster 101010 */
    for (int i = 0; i < 3; i++) blink_once();   /* 3 Lauflicht-Durchlaeufe */
    ps("Durchlaeufe: ");
    { unsigned v = blink_runs(); char b[10]; int n=0;
      if(!v) pc('0'); while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }
    ps("\nFERTIG.\n"); pc('$');
    for(;;){}
}
```

Beachte das `while (BLINK_STAT & 1u) { }` in `blink_once()` – das ist exakt das
`while (ETH_STAT & 1u) { }` aus `web_demo.c`’s `spi()`-Funktion. Genau dieses
Warten auf das `busy`-Bit ist der Grund, warum der Handshake im Wrapper (S10.4)
lückenlos sein muss.

## S10.7 Schritt 5+6: Testbench, Modell und `sim_*.sh`

Jede Peripherie wird **vor** dem Board in Simulation verifiziert (ausführlich in
[S9](S9-simulation-und-test.md)). Es gibt zwei Spielarten:

1. **Direkte Registertestbench** – die Testbench pokt die Register selbst, ohne
   CPU. Ideal für einen kleinen, in sich geschlossenen Block wie unseren.
2. **Firmware-in-Sim** – die echte CPU führt den C-Treiber aus, wie `tb_web.v` den
   `web_demo.c`-Webserver gegen ein `w5500_model.v` laufen lässt. Nötig, sobald
   eine **externe Gegenstelle** mitspielt (W5500, I2C-Slave, CAN-Knoten).

Unser Blink-Block treibt nur LEDs (reine Ausgabe, keine Gegenstelle), also reicht
Variante 1 – eine selbstprüfende Testbench im Stil des „TB-PASS"-Prinzips aus
[E2](E2-pwm-spi-i2c-i2s.md):

```verilog
`timescale 1ns/1ps
`default_nettype none
// tb_blink.v – direkte Registertestbench fuer blink_mac (Lehrbeispiel).
module tb_blink;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0; initial begin repeat(5) @(posedge clk); resetn=1; end

    reg         wen=0, ren=0, is_write=0;
    reg  [31:0] addr=0, wdata=0;
    wire [31:0] rdata;
    wire [5:0]  led;
    blink_mac #(.N(6)) dut (.clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .blink_led(led));

    // kleine Helfer fuer Bus-Zugriffe
    task wr(input [7:0] off, input [31:0] d);
        begin @(posedge clk); addr<={24'h020060,off}; wdata<=d; wen<=1;
              @(posedge clk); wen<=0; end
    endtask
    task rd(input [7:0] off, output [31:0] d);
        begin @(posedge clk); addr<={24'h020060,off}; ren<=1;
              @(posedge clk); #1 d=rdata; ren<=0; end
    endtask

    integer pass=0, fail=0; reg [31:0] v;
    initial begin
        wait(resetn); @(posedge clk);
        // Test 1: DIV klein setzen, starten, busy muss kommen
        wr(8'h04, 32'd3);               // sehr schnelle Schritte
        wr(8'h00, 32'd1);               // start
        rd(8'h00, v);                   // STAT lesen
        if (v[0]) begin $display("TB1 ok: busy nach Start"); pass=pass+1; end
        else      begin $display("TB1 FAIL: nicht busy");    fail=fail+1; end
        // Test 2: warten bis Durchlauf fertig (busy faellt)
        begin : wait_done integer t;
            for (t=0; t<1000; t=t+1) begin rd(8'h00,v); if(!v[0]) disable wait_done; end
        end
        if (!v[0]) begin $display("TB2 ok: busy wieder 0"); pass=pass+1; end
        else       begin $display("TB2 FAIL: busy haengt");  fail=fail+1; end
        // Test 3: COUNT muss jetzt 1 sein
        rd(8'h08, v);
        if (v==32'd1) begin $display("TB3 ok: COUNT=1"); pass=pass+1; end
        else          begin $display("TB3 FAIL: COUNT=%0d",v); fail=fail+1; end
        $display("TB-PASS %0d/%0d", pass, pass+fail);
        $finish;
    end
    initial begin #2000000; $display("TIMEOUT"); $finish; end
endmodule
```

Das Sim-Skript folgt `sim_web.sh` – nur ohne Firmware-Schritt, weil die Testbench
keine CPU braucht:

```bash
#!/usr/bin/env bash
# sim_blink.sh – verifiziert blink_mac direkt (Lehrbeispiel).
set -euo pipefail
cd "$(dirname "$0")"
TC="${TC:-$HOME/oss-cad-suite/bin}"
echo "== Sim blink_mac =="
"$TC/iverilog" -g2012 -o tbblink.vvp tb_blink.v blink_mac.v
"$TC/vvp" tbblink.vvp
rm -f tbblink.vvp
```

**Erwartung:**

```
== Sim blink_mac ==
TB1 ok: busy nach Start
TB2 ok: busy wieder 0
TB3 ok: COUNT=1
TB-PASS 3/3
```

🔧 **Verifikationsprinzip.** Prüfe genau die drei Dinge, die der Treiber
voraussetzt: (1) Nach `start` meldet STAT `busy` – sonst würde `while(busy)` sofort
durchrennen. (2) `busy` fällt wieder – sonst hängt die CPU. (3) Der Zählerstand
stimmt – sonst ist der rdata-Mux falsch. Dieselben drei Fragen stellst du für jeden
`*_mac`: *Startet die Aktion? Endet sie sauber? Kommen die Daten zurück?*

Willst du zusätzlich den **ganzen Pfad** inklusive CPU und Treiber testen (Variante
2), baust du eine `tb_blink_fw.v` nach dem Muster von `tb_web.v` (CPU +
`firmware.hex` aus `blink_demo.c` + `is_blink`-Dekodierung + `blink_mac`) und
ergänzt das Sim-Skript um den Firmware-Build aus `sim_web.sh`.

## S10.8 Schritt 7: Aufs Board – Pins und Bitstream

Bleibt der Weg auf echtes Silizium. Der Blink-Block treibt sechs LEDs. Nutzt du
die **Board-LEDs**, sind die Pins schon in `soc_core_board.cst` deklariert
(`led[0]`..`led[5]`, Pins 15–20) – du verdrahtest `blink_led` im SoC-Top einfach
auf den `led`-Ausgang statt (oder gemultiplext mit) `gpio_out`.

Führst du die Lauflicht-Bits stattdessen auf **eigene Header-Pins**, ergänzt du die
Constraints genau wie in [S4.6](S4-bitstream-board.md) beschrieben – jede Zeile mit
**Semikolon**:

```
IO_LOC  "blink_led[0]" 25;
IO_PORT "blink_led[0]" IO_TYPE=LVCMOS33;
IO_LOC  "blink_led[1]" 26;
IO_PORT "blink_led[1]" IO_TYPE=LVCMOS33;
// ... usw. fuer die restlichen Bits ...
```

Die Pin-Nummern findest du im **Board/Pinout**-Tab der IDE bzw. im
Sipeed-Schaltplan. Dann baust und flasht du wie gewohnt:

```bash
./build_board.sh                                   # yosys -> nextpnr -> gowin_pack
openFPGALoader -b tangnano20k soc_core_board.fs    # ins SRAM (fluechtig, zum Testen)
# openFPGALoader -b tangnano20k -f soc_core_board.fs  # dauerhaft in SPI-Flash
picocom -b 115200 /dev/ttyUSB1                      # Konsole: "Blink-Controller-Demo"
```

⚠️ **Auslastung und Timing prüfen** (S4.3): `nextpnr` muss Auslastung < 100 % und
`fmax ≥ 27 MHz` melden. Ein winziger Block wie dieser fällt kaum ins Gewicht; die
Prüfung ist trotzdem Routine, weil ein versehentlich als LUT-RAM inferierter
Speicher (S10.5) das Bild sofort kippt.

## S10.9 Checkliste für die eigene Peripherie

Bevor du einen neuen Block für „fertig" erklärst:

| ✔ | Schritt | Prüfung |
|---|---------|---------|
| ☐ | Core/Logik | Funktioniert der reine Core (ggf. eigene Mini-TB)? |
| ☐ | Wrapper `*_mac.v` | `off = addr[7:0]`, zwei Always-Blöcke, Reset, Startpulse = 1 Takt? |
| ☐ | Registerkarte | Im Header dokumentiert (Offset/R-W/Name/Bedeutung)? |
| ☐ | busy/ready | `busy` wird gesetzt **und** sicher wieder gelöscht? |
| ☐ | Dekodierung | `is_<name>` auf ein freies Adressfenster (`addr[31:12]`)? |
| ☐ | Instanz | `wen`/`ren` = `is_… && access && (!)is_write`? |
| ☐ | **rdata-Mux** | `<name>_rdata` in die `sc_rdata`-Kaskade aufgenommen? |
| ☐ | Speicher? | Falls Puffer: bedingungsloser Leseport + `block_ram`-Attribut? |
| ☐ | C-Treiber | `#define` mit `volatile`, Warteschleife auf `busy`? |
| ☐ | Testbench | Start / Ende / Daten geprüft → PASS? |
| ☐ | sim-Skript | `sim_<name>.sh` grün? |
| ☐ | `.cst` + Build | Pins mit Semikolon, Auslastung < 100 %, `fmax ≥ 27 MHz`? |

## S10.10 Zusammenfassung

- Jede Peripherie im Projekt folgt **einem Rezept in sieben Schritten**: Core →
  `*_mac`-Wrapper → Bus-Einbindung → C-Treiber → Testbench+Modell → `sim_*.sh` →
  `.cst`+Bitstream.
- Der **Wrapper** hat immer dieselbe Außenhaut (`clk/resetn/wen/ren/addr/wdata/
  rdata` + Pins), `wire [7:0] off = addr[7:0]`, einen getakteten Schreib-`case` und
  einen kombinatorischen Lese-`case`. Register folgen dem Vokabular **DATA/CTRL/
  STAT**; Startbits sind Ein-Takt-Pulse.
- Die **Bus-Einbindung** ist ein Dreiklang: `is_<name>`-Dekodierung, Instanz mit
  `wen`/`ren`, **und** `<name>_rdata` in den rdata-Mux – das Vergessen des Mux ist
  die häufigste Falle.
- Der **Treiber** greift mit `volatile`-`#define`s zu und wartet per
  `while (STAT & busy)` – deshalb muss der `busy`-Handshake im Wrapper lückenlos
  sein.
- **Verifiziere in Simulation** (Start/Ende/Daten → PASS), **bevor** du über
  `.cst` + `build_board.sh` aufs Board gehst.
- Unser `blink_mac` war ein **Lehrbeispiel** – aber Schritt für Schritt aus dem
  realen Muster von `eth_mac`, `sd_mac`, `can_mac` und `periph_mac` abgeleitet.

---

*Querverweise: die Bus-Fabric und der rdata-Mux im Detail in
[V7 – Der SoC-Bus und die Adressdekodierung](V7-soc-bus-detail.md); der Weg zum
Bitstream und die `.cst`-Constraints in [S4 – Vom Kern zum Bitstream aufs
Board](S4-bitstream-board.md); Testbenches und Simulation in
[S9 – Simulation und Test](S9-simulation-und-test.md); die vier realen
Schnittstellen als Vorbild in [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).*
