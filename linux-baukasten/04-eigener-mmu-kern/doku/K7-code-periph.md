# K7 – PWM, SPI, I2C & I2S im Code

Dieses Kapitel ist der **Code-Durchgang** zu [E2](E2-pwm-spi-i2c-i2s.md): Dort haben
wir die vier Schnittstellen *erklärt*, hier lesen wir den **echten Quelltext** Zeile
für Zeile. Im Mittelpunkt steht der memory-mapped Peripherie-Controller
`periph_mac.v` und die vier Cores `pwm.v`, `spi_master.v`, `i2c_master.v` und
`i2s_tx.v` ([aus `src/cores`](../../../src/cores)). Du siehst, wie die CPU über den
Speicherbus ein Register beschreibt und wie daraus ein Pinwackeln wird – nichts
versteckt, nichts erfunden: alle Offsets und Signalnamen stammen direkt aus dem
Code.

## K7.1 Der Controller-Kopf und die Pins

```verilog
module periph_mac (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // Pins
    output wire        pwm_out,
    output wire        spi_sck, spi_mosi,
    input  wire        spi_miso,
    output wire        i2c_scl,
    inout  wire        i2c_sda,
    output wire        i2s_bclk, i2s_lrck, i2s_sd
);
    wire [7:0] off = addr[7:0];
```
Der Controller hängt wie ein ganz normales Speicherbauteil am Bus: `wen`/`ren`
(write/read enable), `addr`, `wdata` rein, `rdata` raus – derselbe Zugriffsstil wie
beim RAM aus [Kapitel K1](K1-code-rv32i.md). Nach außen führt er genau die Pins der
vier Peripherien. Entscheidend ist die letzte Zeile: nur die **unteren 8 Adressbits**
`off = addr[7:0]` wählen das Register. Die Basisadresse `0x0200_3000` hat der Bus-
Dekoder davor schon abgeknapst – innerhalb des Blocks zählt nur noch der Offset.

## K7.2 Die Registerkarte

Der Modulkopf im Quelltext dokumentiert die Registerkarte als Kommentar; sie ist
zugleich die Dekodiertabelle der beiden `always`-Blöcke. Diese Offsets sind real und
müssen in der Firmware exakt so stehen:

| Offset | R/W | Name | Bedeutung |
|--------|-----|------|-----------|
| `0x00` | W | `PWM_DUTY` | `[7:0]` Tastgrad 0..255 → `pwm_out` |
| `0x10` | W | `SPI_TX` | `[7:0]` Byte senden (startet Transfer) |
| `0x14` | R | `SPI_STAT` | Bit 8 = busy, `[7:0]` = zuletzt empfangenes Byte |
| `0x20` | W | `I2C_ADDR` | `[6:0]` 7-Bit-Slave-Adresse |
| `0x24` | W | `I2C_WDATA` | `[7:0]` zu schreibendes Byte |
| `0x28` | W | `I2C_CTRL` | Bit 0 = `start_wr`, Bit 1 = `start_rd` |
| `0x2C` | R | `I2C_STAT` | Bit 9 = ackerr, Bit 8 = busy, `[7:0]` = rdata |
| `0x30` | W | `I2S_SAMPLE` | `[15:0]` = links, `[31:16]` = rechts |

📐 Die Lücken (0x04..0x0C, 0x18..0x1C …) sind Absicht: Vier-Byte-Wortadressen mit
etwas Luft, damit später weitere Register (z. B. SPI-Chip-Select, I2C-Taktrate)
dazwischenpassen, ohne alles umzunummerieren.

## K7.3 Schreib- und Lesedekodierung

Der **Schreibpfad** ist eine getaktete `case`-Verzweigung über `off`:

```verilog
    always @(posedge clk) begin
        spi_start <= 1'b0; i2c_swr <= 1'b0; i2c_srd <= 1'b0;
        if (!resetn) begin
            pwm_duty<=0; spi_tx<=0; i2c_addr<=0; i2c_wdata<=0; i2s_l<=0; i2s_r<=0;
        end else if (wen) case (off)
            8'h00: pwm_duty  <= wdata[7:0];
            8'h10: begin spi_tx <= wdata[7:0]; spi_start <= 1'b1; end
            8'h20: i2c_addr  <= wdata[6:0];
            8'h24: i2c_wdata <= wdata[7:0];
            8'h28: begin i2c_swr <= wdata[0]; i2c_srd <= wdata[1]; end
            8'h30: begin i2s_l <= wdata[15:0]; i2s_r <= wdata[31:16]; end
            default: ;
        endcase
    end
```
💡 Beachte die **erste Zeile im Block**: `spi_start`, `i2c_swr`, `i2c_srd` werden in
*jedem* Takt auf 0 gelegt. Nur wenn im selben Takt eine passende Schreibdekodierung
sie auf 1 setzt (`0x10` bzw. `0x28`), entsteht ein **Ein-Takt-Puls**. Genau so einen
„Start"-Impuls erwarten die Cores – ein dauerhaftes 1-Signal würde sie nicht stören,
aber der Puls ist das saubere Startkommando. Alle anderen Register (`pwm_duty`,
`i2c_addr` …) sind echte Halte-Register, die ihren Wert behalten.

Der **Lesepfad** ist rein kombinatorisch – nur SPI und I2C liefern Status zurück:

```verilog
    always @* begin
        case (off)
            8'h14: rdata = {23'b0, spi_busy, spi_rx};
            8'h2C: rdata = {22'b0, i2c_ackerr, i2c_busy, i2c_rdata};
            default: rdata = 32'd0;
        endcase
    end
```
Bei `0x14` packt der Code `spi_busy` auf **Bit 8** und das empfangene Byte auf
`[7:0]`. Bei `0x2C` liegt `i2c_busy` auf Bit 8, `i2c_ackerr` auf **Bit 9**, das
Lesebyte auf `[7:0]`. Diese Bitlage ist der Vertrag mit der Firmware aus
[K7.5](#k75-spi-der-loopback-selbsttest) / [K7.8](#k78-i2c-treiber-und-der-slave-im-test).

## K7.4 Das Blockbild: vom Bus zu den Pins

```mermaid
flowchart LR
    CPU[RV32I-Kern] -->|wen/ren addr wdata| BUS[Speicherbus]
    BUS --> PM[periph_mac.v<br/>off = addr 7:0]
    PM -->|pwm_duty| PWM[pwm.v]
    PM -->|spi_tx / start| SPI[spi_master.v]
    PM -->|addr/wdata/ctrl| I2C[i2c_master.v]
    PM -->|i2s_l / i2s_r| I2S[i2s_tx.v]
    PM -. rdata .- SPI
    PM -. rdata .- I2C
    PWM --> P1([pwm_out])
    SPI --> P2([sck / mosi / miso])
    I2C --> P3([scl / sda])
    I2S --> P4([bclk / lrck / sd])
```
Der Controller ist reiner **Verteiler**: Er zerlegt den Wortzugriff in Offset +
Daten, füttert damit die vier Instanzen und sammelt bei SPI/I2C den Status wieder
ein. Die eigentliche Arbeit – Takt erzeugen, Bits schieben – machen die Cores.

## K7.5 PWM: Tastverhältnis aus einem Vergleich

Der kleinste Core ist `pwm.v` – nur ein Zähler und ein Vergleich:

```verilog
module pwm #(parameter BITS = 8) (
    input  wire            clk,
    input  wire [BITS-1:0] duty,
    output reg             out
);
    reg [BITS-1:0] cnt = 0;
    initial out = 1'b0;
    always @(posedge clk) begin
        cnt <= cnt + 1'b1;
        out <= (cnt < duty);
    end
endmodule
```
Der 8-Bit-Zähler `cnt` läuft **frei** von 0 bis 255 und wieder von vorn. In jedem
Takt gilt `out = (cnt < duty)`: Solange der Zähler kleiner ist als der Tastgrad, ist
der Ausgang high. Über eine volle Zählperiode (256 Takte) ist der Pin also `duty`
von 256 Takten lang high – das ist der **Tastgrad**.

📐 Daraus folgt direkt: `duty = 0` → Pin dauerhaft 0; `duty = 255` → Pin 255/256 der
Zeit high (nie ganz 100 %). Die PWM-Frequenz ist `clk / 256`. In `periph_mac.v` wird
der Core mit genau diesem Register verdrahtet:

```verilog
    reg [7:0] pwm_duty;
    pwm #(.BITS(8)) u_pwm (.clk(clk), .duty(pwm_duty), .out(pwm_out));
```
Die Firmware muss also nur **ein einziges Register** schreiben:
```c
PWM_DUTY = 0x80u;      /* 128/256 = 50 % Tastgrad */
```
Kein Start, kein Warten – `pwm_out` ändert sich ab dem nächsten Zählerdurchlauf.

## K7.6 SPI-Master: die Byte-Engine mit Taktteiler

`spi_master.v` ist ein **SPI-Mode-0-Master** (CPOL=0, CPHA=0): SCK ruht auf 0, MOSI
wechselt mit der fallenden SCK-Flanke, MISO wird mit der steigenden Flanke
übernommen, MSB zuerst. Die Zustände stecken in vier Registern:

```verilog
    reg [15:0] dc = 0;              // halbe SCK-Periode
    reg [3:0]  bits = 0;           // verbleibende Bits
    reg [7:0]  shreg = 0;
    reg        run = 1'b0;
```
`dc` ist der **Taktteiler** (Countdown für eine halbe SCK-Periode), `bits` zählt die
noch zu übertragenden Bits, `shreg` ist das Schieberegister, `run` sagt „Transfer
läuft". Der Start sitzt im `!run`-Zweig:

```verilog
        if (!run) begin
            sck <= 1'b0;
            if (start) begin
                shreg <= tx; mosi <= tx[7];
                bits <= 4'd8; dc <= DIV - 1; sck <= 1'b0;
                run <= 1'b1; busy <= 1'b1;
            end
        end
```
Trifft der **Start-Puls** aus `periph_mac.v` ein (Schreibzugriff auf `0x10`), lädt
der Core das TX-Byte ins Schieberegister, legt sofort das MSB auf `mosi`, setzt den
Bitzähler auf 8 und zieht `busy = 1`. Ab jetzt läuft die Engine selbst.

```verilog
        end else if (dc != 0) begin
            dc <= dc - 16'd1;
        end else begin
            dc <= DIV - 1;
            if (!sck) begin
                sck <= 1'b1;                       // steigende Flanke: MISO abtasten
                shreg <= {shreg[6:0], miso};
            end else begin
                sck <= 1'b0;                       // fallende Flanke: nächstes Bit
                if (bits == 4'd1) begin
                    run <= 1'b0; busy <= 1'b0; mosi <= 1'b0;
                    rx <= shreg;                   // komplettes Byte
                end else begin
                    bits <= bits - 4'd1;
                    mosi <= shreg[7];
                end
            end
        end
```
Der Taktteiler `dc` zählt eine **halbe** SCK-Periode herunter (die ganze Periode ist
also `2*DIV` Takte, in `periph_mac.v` mit `DIV=8` instanziiert). Erreicht er 0,
passiert eine SCK-Flanke:

- **steigende Flanke** (`!sck`): SCK geht auf 1, und das MISO-Bit wird von rechts ins
  Schieberegister geschoben (`{shreg[6:0], miso}`) – **gleichzeitiges** Einlesen.
- **fallende Flanke**: SCK geht auf 0. War das gerade das letzte Bit (`bits == 1`),
  endet der Transfer: `run`/`busy` auf 0, und das vollständige Byte landet in `rx`.
  Sonst wird das nächste auszugebende Bit (`shreg[7]`) auf `mosi` gelegt.

⚠️ Das Byte wandert **schieben-und-rotieren** durch `shreg`: Beim Einlesen wird MISO
hinten angehängt, beim Ausgeben das oberste Bit gelesen. Nach 8 Flankenpaaren steht
in `shreg` genau das empfangene Byte – darum schreibt der Code `rx <= shreg` erst
ganz am Ende.

## K7.7 SPI: der Loopback-Selbsttest

Im Treiber `periph_demo.c` ist SPI eine einzige Blockierfunktion:

```c
static unsigned spi_xfer(unsigned b){
    SPI_TX = b;                       /* sendet + startet */
    while (SPI_STAT & 0x100u) { }     /* warten bis !busy (Bit8) */
    return SPI_STAT & 0xFFu;          /* empfangenes Byte */
}
```
Das Schreiben auf `SPI_TX` (Offset `0x10`) startet den Transfer; die Schleife pollt
**Bit 8** von `SPI_STAT` (`0x100` = busy), bis die Engine fertig ist; dann liefert
`SPI_STAT & 0xFF` das empfangene Byte. Genau diese Bitlage hat [K7.3](#k73-schreib-und-lesedekodierung)
im Lesepfad erzeugt.

Der Selbsttest nutzt **Loopback**: Auf dem Board (bzw. im Testbench) ist MISO mit
MOSI verbunden, also muss jedes gesendete Byte unverändert zurückkommen:

```c
    unsigned r1 = spi_xfer(0x3Cu); ps("SPI 0x3C -> "); ph(r1); pc('\n');
    chk("SPI-Loopback rx==tx (0x3C)", r1==0x3Cu);
    unsigned r2 = spi_xfer(0xA7u); chk("SPI-Loopback rx==tx (0xA7)", r2==0xA7u);
```
💡 Warum funktioniert das? Weil der Master jedes MOSI-Bit an der fallenden Flanke
ausgibt und das MISO-Bit an der nächsten steigenden Flanke einliest. Bei direkter
Verbindung ist `miso == mosi`, also schiebt der Core genau das heraus, was er wieder
einliest – `rx == tx`. Schlägt das fehl, stimmt entweder der Taktteiler oder die
Flankenzuordnung nicht.

## K7.8 I2C-Master: START, Stop, ACK und ein Byte

`i2c_master.v` ist **byte-orientiert**: Ein Kommando fährt eine ganze Transaktion. Es
gibt zwei Startsignale – `start_wr` (START, Adresse+W, 1 Datenbyte, STOP) und
`start_rd` (START, Adresse+R, 1 Byte lesen mit NACK, STOP). SDA ist Open-Drain, SCL
treibt der Master selbst (kein Clock-Stretching). Die FSM kennt sieben Zustände:

```verilog
    localparam S_IDLE=3'd0, S_STA=3'd1, S_SEND=3'd2, S_ACK=3'd3,
               S_RECV=3'd4, S_PACK=3'd5, S_STO=3'd6;
```
SDA wird nie aktiv auf 1 getrieben, sondern nur auf 0 gezogen oder freigegeben –
genau wie Open-Drain es verlangt:

```verilog
    reg        sda_oe = 1'b0;      // 1 => SDA aktiv auf 0 ziehen
    assign sda = sda_oe ? 1'b0 : 1'bz;
    wire sda_i = sda;
```
Jedes Bit wird in **vier Viertel-Phasen** `ph` (0..3) zerlegt, jede Viertel-Phase
dauert `DIV` Takte (`qt` ist der Viertel-Zeitgeber). So lassen sich START, Datenbit
und STOP sauber zu den SCL-Pegeln legen. Der **START** zieht SDA bei hohem SCL nach
unten:

```verilog
            S_STA: case (ph)
                0: begin sda_oe <= 1'b0; scl <= 1'b1; end
                1: scl <= 1'b1;
                2: sda_oe <= 1'b1;                 // SDA fällt bei SCL=1 => START
                3: scl <= 1'b0;
            endcase
```
Ein **Datenbyte** senden (`S_SEND`): In Phase 0 legt der Master das oberste
Schiebebit auf SDA (`sda_oe <= ~shft[7]`, also 0 ziehen bei Bit=0), taktet SCL in
Phase 1 hoch und in Phase 3 wieder herunter und schiebt dann das nächste Bit nach:

```verilog
            S_SEND: case (ph)
                0: begin scl <= 1'b0; sda_oe <= ~shft[7]; end
                1: scl <= 1'b1;
                2: ;
                3: begin scl <= 1'b0; shft <= {shft[6:0], 1'b0}; bcnt <= bcnt + 4'd1; end
            endcase
```
Das **ACK** prüfen (`S_ACK`): Der Master gibt SDA frei und sieht nach, ob der Slave
sie in Phase 2 (bei hohem SCL) nach unten gezogen hat. Ist SDA dann noch high, fehlt
das ACK → `ackerr`:

```verilog
            S_ACK: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b0; end   // SDA freigeben
                1: scl <= 1'b1;
                2: if (sda_i) ackerr <= 1'b1;               // kein ACK
                3: scl <= 1'b0;
            endcase
```
Beim **Lesen** (`S_RECV`) tastet der Master SDA in Phase 2 ab und schiebt das Bit ins
`shft`-Register; der **STOP** lässt SDA bei hohem SCL wieder nach oben:

```verilog
            S_STO: case (ph)
                0: begin scl <= 1'b0; sda_oe <= 1'b1; end   // SDA low
                1: scl <= 1'b1;
                2: sda_oe <= 1'b0;                 // SDA steigt bei SCL=1 => STOP
                3: scl <= 1'b1;
            endcase
```
Die **Schrittkette** verbindet diese Zustände. Ist ein Primitiv fertig (`prim_done`),
schaltet ein `step`-Zähler weiter – getrennt für Schreiben und Lesen:

```verilog
                if (!reading) begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b0}; end  // Adr+W
                        2: st <= S_ACK;
                        3: begin st <= S_SEND; shft <= wdata_r; end         // Datenbyte
                        4: st <= S_ACK;
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end else begin
                    case (step + 3'd1)
                        1: begin st <= S_SEND; shft <= {addr_r, 1'b1}; end  // Adr+R
                        2: st <= S_ACK;
                        3: st <= S_RECV;
                        4: st <= S_PACK;                                    // NACK vom Master
                        5: st <= S_STO;
                        default: begin st <= S_IDLE; busy <= 1'b0; end
                    endcase
                end
```
💡 Beim Schreiben hängt der Master das R/W-Bit als `{addr_r, 1'b0}` an die 7-Bit-
Adresse, beim Lesen als `{addr_r, 1'b1}`. Nach dem Lesebyte schickt er ein **NACK**
(`S_PACK`), weil nur ein einzelnes Byte geholt wird – so signalisiert er dem Slave
„genug". Danach STOP, zurück nach `S_IDLE`, `busy = 0`.

## K7.9 I2C: der Transaktions-Ablauf

```mermaid
sequenceDiagram
    participant M as Master (i2c_master.v)
    participant S as Slave (0x50)
    Note over M,S: i2c_write(0x50, 0x42)
    M->>S: START
    M->>S: Adresse 0x50 + W  (S_SEND)
    S-->>M: ACK (SDA low)     (S_ACK)
    M->>S: Datenbyte 0x42     (S_SEND)
    S-->>M: ACK (SDA low)     (S_ACK)
    M->>S: STOP
    Note over M,S: i2c_read(0x50) -> 0xA5
    M->>S: START
    M->>S: Adresse 0x50 + R   (S_SEND)
    S-->>M: ACK               (S_ACK)
    S->>M: Datenbyte 0xA5     (S_RECV)
    M-->>S: NACK              (S_PACK)
    M->>S: STOP
```

## K7.10 I2C-Treiber und der Slave im Test

Im Treiber spiegelt sich die Transaktion in zwei kurzen Funktionen. Die Bitlage ist
wieder die aus [K7.3](#k73-schreib-und-lesedekodierung): busy = Bit 8, ackerr =
Bit 9:

```c
static int i2c_write(unsigned addr, unsigned data){
    I2C_ADDR = addr; I2C_WDATA = data; I2C_CTRL = 1u;   /* start_wr */
    while (I2C_STAT & 0x100u) { }                        /* busy */
    return !(I2C_STAT & 0x200u);                         /* 1 = ACK ok (kein ackerr) */
}
static unsigned i2c_read(unsigned addr){
    I2C_ADDR = addr; I2C_CTRL = 2u;                      /* start_rd */
    while (I2C_STAT & 0x100u) { }
    return I2C_STAT & 0xFFu;
}
```
`I2C_CTRL = 1` setzt Bit 0 (`start_wr`), `I2C_CTRL = 2` setzt Bit 1 (`start_rd`) –
exakt die Dekodierung bei Offset `0x28`. Getestet wird gegen `i2c_slave_model.v`
(Adresse `0x50`, festes Lesebyte `0xA5`):

```c
    int ackw = i2c_write(0x50u, 0x42u);
    chk("I2C-Write ACK (Adr 0x50)", ackw);
    unsigned rd = i2c_read(0x50u);
    chk("I2C-Read == 0xA5", rd==0xA5u);
```

⚠️ **Die Falle aus dem Projekt – ACK-Takt-Off-by-one (`st=7`).** Das Slave-Modell
führt einen Zustandszähler `st` mit, dessen Kommentar nur die Zustände 0..6
auflistet. Beim Schreiben entsteht aber ein **Sonderfall**: Nach dem ACK der Adresse
kommt noch ein eigener SCL-Takt, bevor die Schreibdaten anfangen – würde der Slave
diesen Takt als Datenbit zählen, läge er um **ein Bit daneben** (Off-by-one). Gelöst
ist das mit dem zusätzlichen Zustand `st=7`, der genau diesen einen ACK-Takt
überspringt:

```verilog
    always @(posedge scl) begin
        case (st)
            1: begin ... if (bitc==7) begin rw<=sda_s; st<=2; end end
            7: begin st<=3; bitc<=0; end          // ACK-Takt ueberspringen
            3: begin ... /* Schreibdaten */ end
        endcase
    end
    ...
            2: begin // ACK der Adresse
                 if (shin[7:1]==ADDR) begin drive_low<=1'b1;
                     if (rw) begin st<=5; bitc<=0; ... end
                     else      begin st<=7; bitc<=0; end   // 7 = ACK-Takt ueberspringen
```
Nach erfolgtem Adress-ACK springt das Modell beim **Schreiben** nach `st=7` (einen
Takt „leerlaufen"), erst dann nach `st=3` (Daten einlesen). Ohne diesen Extra-Zustand
würde das erste Schreibdatenbit verschluckt und `0x42` nie korrekt ankommen. Das ist
ein reines **Simulationsmodell-Detail** – im Master selbst gibt es diesen Fehler
nicht – aber es kostet beim Nachbauen des Slaves garantiert eine Stunde, wenn man es
übersieht.

🔧 **Verifikation:** Mit diesem korrigierten Slave läuft der Gesamttest sauber durch:
```bash
./sim_periph.sh      # erwartet: PASS 4/4 (Firmware) + TB-PASS 3/3
```
Die **4/4** aus der Firmware sind SPI-Loopback (0x3C, 0xA7), I2C-Write-ACK und
I2C-Read==0xA5; die **3/3** aus dem Testbench (`tb_periph.v`) prüfen PWM-Tastgrad,
I2S-Aktivität und den Rest der Pinbewegung. Beide Zähler stehen aktuell grün.

## K7.11 I2S-Sender: BCLK, LRCK und SD selbst erzeugt

`i2s_tx.v` serialisiert ein **Stereo-16-Bit-Sample** im I2S-Standardformat und
erzeugt dafür Bit-Takt (BCLK) und Kanal-Takt (LRCK) selbst:

```verilog
    reg [15:0] dcnt;      // Taktteiler für BCLK
    reg [5:0]  bitc;      // Bitzähler 0..31 (16 L + 16 R)
    reg [31:0] shreg;     // {L[15:0], R[15:0]} MSB-first
```
Der Taktteiler `dcnt` halbiert den Systemtakt auf BCLK (`BCLK = clk / (2*DIV)`, in
`periph_mac.v` mit `DIV=4`). `bitc` zählt 32 Bit pro Frame (16 links + 16 rechts),
`shreg` hält beide Samples hintereinander. Der Kern steckt in der BCLK-Flanke:

```verilog
            dcnt <= 0;
            bclk <= ~bclk;
            if (bclk) begin                 // fallende BCLK-Flanke: nächstes Bit
                if (bitc == 6'd0) begin      // Frame-Anfang: Samples laden
                    shreg <= {sample_l, sample_r};
                    frame_stb <= 1'b1;
                end
                sd   <= shreg[31];           // MSB zuerst
                shreg<= {shreg[30:0], 1'b0};
                lrck <= (bitc >= 6'd16);     // low = links, high = rechts
                bitc <= (bitc == 6'd31) ? 6'd0 : bitc + 6'd1;
            end
```
💡 Immer wenn `bclk` gerade high war (also an der **fallenden** Flanke), wird ein
neues Bit auf `sd` gelegt – MSB zuerst aus dem Schieberegister. Am Frame-Anfang
(`bitc == 0`) werden die aktuellen Samples `{sample_l, sample_r}` geladen und
`frame_stb` gepulst (Signal „neues Sample holen" für einen späteren Sample-
Generator). `lrck` ist low für die ersten 16 Bit (linker Kanal) und high für die
zweiten 16 (rechter Kanal) – genau die LRCK-Konvention aus [E2.4](E2-pwm-spi-i2c-i2s.md#e24-i2s--digitaler-ton).

In `periph_mac.v` werden beide Kanäle aus einem einzigen 32-Bit-Register gespeist:

```verilog
    reg [15:0] i2s_l, i2s_r; wire i2s_fstb;
    i2s_tx #(.DIV(4)) u_i2s (.clk(clk), .resetn(resetn), .sample_l(i2s_l), .sample_r(i2s_r),
        .bclk(i2s_bclk), .lrck(i2s_lrck), .sd(i2s_sd), .frame_stb(i2s_fstb));
```
Die Firmware streamt mit **einem** Schreibzugriff ein Stereo-Sample (Offset `0x30`,
`[15:0]` links, `[31:16]` rechts):

```c
    I2S_SAMPLE = (0x5678u << 16) | 0x1234u;   /* L=0x1234, R=0x5678 */
```
Der Core serialisiert das Sample ab dem nächsten Frame von selbst; das Testbench
beobachtet die Bitfolge auf `sd`. Für echten Ton kommt ein externer I2S-DAC (z. B.
PCM5102) an `bclk`/`lrck`/`sd`, gefüttert im Takt der Abtastrate aus einer
Sinustabelle (per Timer-Interrupt).

## K7.12 Zusammenfassung

- **`periph_mac.v`** ist ein schlanker Verteiler: `off = addr[7:0]` wählt das
  Register, ein getakteter `case` schreibt, ein kombinatorischer `case` liest. Die
  Start-Signale von SPI/I2C sind Ein-Takt-Pulse (jeder Takt auf 0 vorbelegt).
- **PWM** ist ein Zähler + ein Vergleich `out = (cnt < duty)` – ein Register genügt.
- **SPI** ist eine Byte-Engine mit halbem Taktteiler `dc`: MOSI an der fallenden,
  MISO an der steigenden SCK-Flanke, `busy`/`rx` als Vertrag zur Firmware; der
  Loopback-Test prüft `rx == tx`.
- **I2C** zerlegt jedes Bit in vier Viertel-Phasen und fährt per `step`-Kette START →
  Adresse → ACK → Daten → ACK/STOP; `ackerr` meldet ein fehlendes ACK.
- **I2S** erzeugt BCLK/LRCK selbst und schiebt 32 Bit pro Frame (16 L + 16 R) MSB-
  first auf SD.
- **⚠️ Lehre:** Das I2C-**Slave-Modell** brauchte den Extra-Zustand `st=7`, um den
  ACK-Takt zu überspringen (Off-by-one), sonst verschluckt es das erste Datenbit. Mit
  der Korrektur steht der Selbsttest auf **4/4 + 3/3** grün.

Der Überblick zu allen vier Schnittstellen mit den Hardware-Hintergründen (Transceiver,
Pullups, DAC, Treiber-/Stack-Idee) steht in [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).

---

*Weiter mit dem nächsten Code-Durchgang.*
