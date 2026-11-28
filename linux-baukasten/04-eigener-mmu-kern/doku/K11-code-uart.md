# K11 – Die UART-Schnittstelle im Code (Sender, Empfänger, RX-FIFO)

Ohne eine serielle Schnittstelle wäre unser RISC-V ein stummer Rechner: kein
Boot-Banner, keine Shell, kein `printf`. Die UART ist das schmalste denkbare
Fenster nach außen – zwei Leitungen, eine raus (`TXD`), eine rein (`RXD`) – und
doch trägt sie die komplette Konsole von der SBI-Firmware bis zur MicroPython-REPL
([K10](K10-code-micropython.md)). Dieses Kapitel zeigt die drei echten Bausteine:
den Sender `uart_tx.v`, den Empfänger `uart_rx.v` und den **RX-FIFO**, der im
SoC-Top (`soc_linux_top32.v`) zwischen Empfänger und CPU sitzt. Jede gezeigte
Zeile steht genau so im Repository.

## K11.1 UART-Grundlagen in drei Sätzen

UART heißt *Universal Asynchronous Receiver/Transmitter*. **Asynchron** bedeutet:
Auf der Leitung läuft **kein Takt** mit – anders als bei SPI oder I²C. Sender und
Empfänger müssen sich vorher auf dieselbe **Baudrate** (Bits pro Sekunde) geeinigt
haben und zählen dann jeder für sich die Bitzeiten ab. Ein Byte wird als **Frame**
im Format **8N1** übertragen:

```
Ruhe   Start   D0 D1 D2 D3 D4 D5 D6 D7   Stop   Ruhe
 1       0     <-- 8 Datenbits, LSB zuerst -->  1    1
        \___/ fallende Flanke = Startsignal
```

- Die Leitung ruht auf **High** (`1`).
- Ein **Startbit** (`0`) kündigt ein Byte an – die fallende Flanke ist das
  Zeitsignal, auf das sich der Empfänger synchronisiert.
- Es folgen **8 Datenbits**, das niederwertigste zuerst (LSB-first).
- Ein **Stoppbit** (`1`) schließt den Frame ab; danach darf sofort das nächste
  Startbit folgen.

Das „N" in 8N1 steht für *no parity* – wir übertragen kein Prüfbit. Wie lange ein
Bit auf der Leitung steht, bestimmt der **Baudraten-Teiler** `DIVISOR`: Er sagt,
wie viele Systemtakte ein Bit dauert. In unserem SoC gilt

```
DIVISOR = Systemtakt / Baudrate = 27 MHz / 115200 ≈ 234,4 → 234
```

Der Parameter heißt im Code überall `DIVISOR` bzw. `UART_DIV` und ist auf **234**
gesetzt – genau der Wert aus dem Kommentar in `soc_core_board.v`:
„`UART_DIV = 234, // 27 MHz / 115200`". Damit läuft die Konsole mit den üblichen
**115200 8N1**.

## K11.2 Der Sender: Modulkopf von `uart_tx.v`

```verilog
// uart_tx – einfacher UART-Sender (8N1). Eigenständige Datei für SoC-Designs,
// die kein pic16.v/soc.v mit eingebautem Sender verwenden.
`default_nettype none

module uart_tx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       start,
    input  wire [7:0] data,
    output reg        tx,
    output wire       busy
);
```

Die Schnittstelle ist winzig: ein Takt `clk`, ein Startimpuls `start`, das zu
sendende Byte `data`, die serielle Ausgangsleitung `tx` und ein `busy`-Flag. Die
Übergabe funktioniert wie bei einem Drucker: Man legt `data` an, pulst `start` –
und solange `busy` high ist, läuft die Ausgabe. `DIVISOR` ist per Parameter
einstellbar, Vorgabe 234.

## K11.3 Der Rahmen im Register

```verilog
    reg [31:0] clkcnt = 0;
    reg [3:0]  bitidx = 0;
    reg [9:0]  frame = 10'h3FF;
    reg        sending = 1'b0;
    assign busy = sending;
    initial tx = 1'b1;
```

Der ganze Trick des Senders steckt im 10-Bit-Register `frame`: Es hält den
**kompletten Frame** – Startbit, 8 Datenbits, Stoppbit – als fertiges Bitmuster.
`bitidx` zeigt auf das gerade ausgegebene Bit, `clkcnt` zählt die Takte innerhalb
eines Bits, und `sending` ist zugleich das `busy`-Signal. Im Ruhezustand (`initial
tx = 1'b1`) liegt die Leitung auf High.

## K11.4 Die Sende-Zustandsmaschine

```verilog
    always @(posedge clk) begin
        if (!sending) begin
            tx <= 1'b1;
            if (start) begin frame <= {1'b1, data, 1'b0}; bitidx <= 0; clkcnt <= 0; sending <= 1'b1; end
        end else begin
            tx <= frame[bitidx];
            if (clkcnt == DIVISOR - 1) begin
                clkcnt <= 0;
                if (bitidx == 4'd9) sending <= 1'b0; else bitidx <= bitidx + 4'd1;
            end else clkcnt <= clkcnt + 1;
        end
    end
endmodule
```

Hier passiert alles Wesentliche. Im Ruhezustand (`!sending`) hält der Sender die
Leitung high und wartet auf `start`. Kommt der Impuls, wird der Frame **zusammen­
gebaut**:

```verilog
frame <= {1'b1, data, 1'b0};
//        ^Stop  ^8 Bit ^Start
```

Verilogs `{...}` ist Konkatenation; `bitidx` läuft von `0` (Bit ganz rechts =
**Startbit** `0`) über die Datenbits bis `9` (**Stoppbit** `1`). Weil `frame[0]`
das Startbit ist und `data` LSB-first im Mittelteil liegt, kommt automatisch die
richtige Reihenfolge auf die Leitung – ohne eine einzige Fallunterscheidung.

Pro Bit zählt `clkcnt` bis `DIVISOR - 1` (also 234 Takte = eine Bitzeit),
schaltet dann auf das nächste Bit (`bitidx + 1`). Nach Bit 9 (dem Stoppbit) fällt
`sending` zurück auf `0` → `busy` wird frei, das nächste Byte darf kommen. Als
Zustandsmaschine gelesen:

```mermaid
stateDiagram-v2
    [*] --> RUHE
    RUHE --> RUHE: !start / tx=1
    RUHE --> SENDEN: start / frame={1,data,0}, bitidx=0
    SENDEN --> SENDEN: clkcnt<DIVISOR-1 / clkcnt++
    SENDEN --> NAECHSTES_BIT: clkcnt==DIVISOR-1 & bitidx<9
    NAECHSTES_BIT --> SENDEN: bitidx++
    SENDEN --> RUHE: clkcnt==DIVISOR-1 & bitidx==9 / sending=0
    note right of SENDEN
        tx <= frame[bitidx]
        bitidx 0..9:
        Start, D0..D7, Stop
    end note
```

Streng genommen kennt der Code nur zwei Flags (`sending` ja/nein); das Bild macht
die beiden logischen Phasen „Bit ausgeben" und „weiterrücken" sichtbar.

## K11.5 Der Empfänger: Modulkopf von `uart_rx.v`

Beim Empfang ist die Sache kniffliger: Es läuft **kein Takt mit**, der Empfänger
muss die Bitmitten selbst treffen. Der Kopf:

```verilog
// uart_rx – einfacher UART-Empfänger (8N1) für die NanoSipeed IDE
// Ruhepegel high. Startbit = fallende Flanke, Abtastung jeweils in der Bitmitte,
// 8 Datenbits LSB-first, ein Stoppbit. 'ready' pulst 1 Takt, wenn ein Byte da ist.
`default_nettype none

module uart_rx #(parameter DIVISOR = 234) (
    input  wire       clk,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        ready
);
    localparam IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;
    reg [1:0]  st = IDLE;
    reg [31:0] cnt = 0;
    reg [2:0]  bi = 0;
    reg        rx1 = 1'b1, rx2 = 1'b1;   // Synchronisierer
```

Vier Zustände (`IDLE`, `START`, `DATA`, `STOP`), ein Taktzähler `cnt`, ein
Bitzähler `bi` – und zwei Flipflops `rx1`/`rx2`. Letztere sind der
**Metastabilitäts-Synchronisierer**: Das Eingangssignal `rx` ist asynchron zum
Systemtakt; würde man es direkt verwenden, könnte ein Flipflop zwischen 0 und 1
„zittern". Zwei hintereinandergeschaltete Register geben dem Signal Zeit, sich zu
beruhigen – deshalb arbeitet die FSM nur mit dem stabilen `rx2`.

## K11.6 Startbit-Erkennung und Mitten-Abtastung

```verilog
    always @(posedge clk) begin
        rx1 <= rx; rx2 <= rx1;            // zwei Flipflops gegen Metastabilität
        ready <= 1'b0;
        case (st)
        IDLE:
            if (rx2 == 1'b0) begin st <= START; cnt <= 0; end   // Startbit erkannt
        START:
            if (cnt == (DIVISOR / 2) - 1) begin                  // Mitte des Startbits
                cnt <= 0;
                if (rx2 == 1'b0) begin st <= DATA; bi <= 0; end  // gültiger Start
                else st <= IDLE;                                 // Störimpuls
            end else cnt <= cnt + 1;
```

Das ist der Kern des Empfangs. In `IDLE` wartet die FSM auf die **fallende Flanke**:
Sobald `rx2` auf `0` geht, ist ein Startbit angekündigt → Wechsel nach `START`.

Jetzt kommt der entscheidende Kniff: Statt sofort weiter abzutasten, zählt der
Empfänger nur **eine halbe Bitzeit** (`DIVISOR / 2`) und prüft dann erneut. Das
verschiebt den Abtastzeitpunkt genau in die **Mitte** des Bits – dorthin, wo das
Signal am stabilsten ist, weit weg von den Flanken. Ist `rx2` dort immer noch `0`,
war es ein echter Start; ist es `1`, war es nur ein **Störimpuls** und die FSM
kehrt nach `IDLE` zurück. Dieses „erst eine halbe, dann ganze Bitzeiten"-Prinzip
ist das Herz jedes Oversampling-freien UART-Empfängers: Der Teiler `DIVISOR` ist
zugleich das Oversampling-Raster.

## K11.7 Datenbits einschieben und das Byte abschließen

```verilog
        DATA:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0;
                data <= {rx2, data[7:1]};                        // LSB-first einschieben
                if (bi == 3'd7) st <= STOP; else bi <= bi + 3'd1;
            end else cnt <= cnt + 1;
        STOP:
            if (cnt == DIVISOR - 1) begin
                cnt <= 0; st <= IDLE;
                if (rx2 == 1'b1) ready <= 1'b1;                  // Stoppbit ok -> Byte gültig
            end else cnt <= cnt + 1;
        endcase
    end
endmodule
```

Ab jetzt zählt die FSM **volle** Bitzeiten (`DIVISOR - 1`) – nach der halben
Bitzeit im Startzustand landet jeder weitere Abtastpunkt wieder sauber in der
Bitmitte. Bei jedem Bit wird `rx2` **von oben eingeschoben**:

```verilog
data <= {rx2, data[7:1]};
```

Weil die UART LSB-first sendet und das neue Bit links in das Schieberegister
rückt, steht nach 8 Bits das komplette Byte richtig herum in `data`. `bi` zählt
die Datenbits (0…7); bei 7 geht es in `STOP`.

Im Stoppbit prüft der Empfänger noch einmal: Nur wenn `rx2 == 1` ist (die Leitung
also korrekt in den Ruhepegel zurückgekehrt ist), gilt das Byte als gültig und
`ready` pulst **genau einen Takt**. Dieser Ein-Takt-Puls ist das Signal für den
SoC: „Jetzt liegt ein frisches Byte an `data` – hol es ab!" Als Zustandsmaschine:

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> START: rx2==0 (fallende Flanke)
    START --> DATA: nach DIVISOR/2, rx2 noch 0 (gueltig)
    START --> IDLE: nach DIVISOR/2, rx2==1 (Stoerimpuls)
    DATA --> DATA: Bit einschieben, bi<7 (je DIVISOR Takte)
    DATA --> STOP: bi==7 (8 Bit komplett)
    STOP --> IDLE: Stoppbit; rx2==1 -> ready=1 Puls
    note right of START
        Halbe Bitzeit = Sprung
        in die Bitmitte
    end note
```

## K11.8 Warum ein FIFO sein muss – eine reale Falle

Der Empfänger liefert pro Byte nur **einen einzigen Takt** `ready`. Trifft in
diesem Augenblick die CPU das Byte nicht ab, ist es **weg**. In der Theorie liest
die CPU schnell genug. In der Praxis stolperten wir über eine echte Falle:

> ⚠️ **Die Echo-Falle.** Eine interaktive Konsole (die MicroPython-REPL,
> [K10](K10-code-micropython.md)) macht ein **Echo**: Jedes empfangene Zeichen
> wird sofort zurückgesendet, damit der Benutzer seine Eingabe sieht. Das
> Zurücksenden läuft über denselben UART-Sender und dauert einen **ganzen Frame**
> (10 Bitzeiten ≈ 87 µs bei 115200 Baud). Tippt der Benutzer – oder fügt er einen
> Block Text ein – während die CPU noch mit dem Echo des vorigen Zeichens
> beschäftigt ist, überschreibt der Empfänger `data` mit dem nächsten Byte, bevor
> es jemand abgeholt hat. Ergebnis: **Zeichenverlust**, die REPL verschluckt
> Eingaben, Pasten kommen zerhackt an.

Die Lösung ist ein **RX-FIFO** direkt in Hardware: ein kleiner Pufferspeicher, der
ankommende Bytes entgegennimmt und zwischenlagert, bis die CPU Zeit hat. Der
Empfang wird dadurch vom CPU-Lesen **entkoppelt** – genau so, wie es der Kommentar
im SoC-Top festhält: „*16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo
blockiert sonst RX)*".

## K11.9 Der 16-tiefe Ringpuffer im SoC-Top

Der FIFO steht in `soc_linux_top32.v`, gleich neben den UART-Instanzen:

```verilog
    // UART
    reg        utx_start; reg [7:0] utx_byte; wire utx_busy;
    uart_tx #(.DIVISOR(UART_DIV)) u_tx (.clk(clk), .start(utx_start), .data(utx_byte), .tx(uart_txd), .busy(utx_busy));
    wire [7:0] urx_byte; wire urx_ready;
    uart_rx #(.DIVISOR(UART_DIV)) u_rx (.clk(clk), .rx(uart_rxd), .data(urx_byte), .ready(urx_ready));
    // 16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo blockiert sonst RX)
    reg [7:0] rxfifo[0:15];
    reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
    wire rx_has  = (rxcount != 5'd0);
    wire rx_full = (rxcount == 5'd16);
```

Ein FIFO ist ein **Ringpuffer**: ein Array `rxfifo[0:15]` (16 Bytes) mit zwei
Zeigern. `rxw` ist der **Schreibzeiger** (wohin das nächste ankommende Byte geht),
`rxr` der **Lesezeiger** (woher die CPU das nächste Byte holt). Beide sind 4 Bit
breit, laufen also von 0…15 und **wickeln von selbst** zurück auf 0 – daher „Ring".
`rxcount` (5 Bit, damit auch die 16 passt) zählt, wie viele Bytes gerade im Puffer
liegen. Daraus werden zwei Statusleitungen abgeleitet:

- `rx_has` = „Puffer **nicht leer**" → es gibt ein Byte zu lesen.
- `rx_full` = „Puffer **randvoll** (16 Bytes)" → kein Platz mehr.

```mermaid
stateDiagram-v2
    direction LR
    state "rxfifo[0:15] – Ringpuffer" as Ring {
        [*] --> z0
        z0:  [0]
        z1:  [1]  belegt
        z2:  [2]  belegt
        z3:  [3]  belegt
        z0 --> z1 --> z2 --> z3 --> z4
        z4:  [4] ← rxw (naechster Schreibplatz)
        z4 --> z5 --> zf --> z0
        z5:  [5]
        zf:  [15]
    }
    note right of z1
        rxr zeigt auf [1]:
        Kopf, den die CPU liest.
        rxw-rxr = rxcount belegte Bytes.
        Beide Zeiger laufen 15->0 um.
    end note
```

## K11.10 Befüllen und Leeren – auch gleichzeitig

Die eigentliche FIFO-Logik ist erstaunlich kompakt:

```verilog
    wire do_pop = sc_access && !is_write && is_urx && rx_has;   // CPU liest UART_RX
    always @(posedge clk) begin
        sc_ready <= 1'b0; utx_start <= 1'b0;
        if (!resetn) begin rxw<=0; rxr<=0; rxcount<=0; end
        else begin
            // FIFO befüllen (ankommendes Byte) und leeren (CPU-Lesen) – ggf. gleichzeitig
            if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
            if (do_pop) rxr <= rxr + 4'd1;
            rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
            ...
```

Drei Dinge passieren hier pro Takt, und zwar **unabhängig voneinander**:

1. **Push:** Pulst `urx_ready` (ein neues Byte vom Empfänger) *und* ist der Puffer
   nicht voll, so wird `urx_byte` an die Stelle `rxfifo[rxw]` geschrieben und der
   Schreibzeiger `rxw` um eins weitergerückt. Ist der Puffer voll (`rx_full`),
   wird das Byte verworfen – besser ein verlorenes Zeichen bei Überlauf als ein
   stehender Bus.
2. **Pop:** `do_pop` ist das Signal „die CPU liest gerade das UART-RX-Register und
   es liegt etwas im Puffer" (`is_urx && rx_has`). Dann rückt der Lesezeiger `rxr`
   eins weiter – das Byte gilt als abgeholt.
3. **Zählerpflege:** `rxcount` wird in **einer** Zeile aktualisiert: plus 1 bei
   einem Push, minus 1 bei einem Pop. Weil beide im selben Takt auftreten können
   (es kommt ein Byte rein, während die CPU eins rausliest), werden beide Terme
   zusammen verrechnet – so bleibt der Zähler auch bei gleichzeitigem Push und Pop
   korrekt. Genau diese Gleichzeitigkeit ist der Grund, warum der FIFO das
   Echo-Problem löst.

Das Lesen selbst liefert immer den **Kopf** des Puffers:

```verilog
                    else if (is_urx)   sc_rdata <= {24'b0, rxfifo[rxr]};   // Kopf des FIFO
```

Die CPU bekommt also `rxfifo[rxr]` als unteres Byte eines 32-Bit-Wortes
zurück, während derselbe Lesezugriff über `do_pop` den Zeiger weiterschaltet.

## K11.11 Die Speicherabbildung der UART

Die CPU spricht die UART über drei memory-mapped Register an. Die Adressen stehen
als Dekoder-Konstanten im SoC-Top:

```verilog
    wire is_utx   = (mem_addr == 32'h0200_0008);
    wire is_ustat = (mem_addr == 32'h0200_000C);
    wire is_urx   = (mem_addr == 32'h0200_0014);
```

Daraus ergibt sich die folgende Zuordnung:

| Adresse        | Name     | Zugriff | Bedeutung |
|----------------|----------|---------|-----------|
| `0x0200_0008`  | UART_TX  | Schreiben | Byte in `mem_wdata[7:0]` → startet den Sender (`utx_byte`, `utx_start`) |
| `0x0200_000C`  | UART_STAT| Lesen   | Statuswort: **Bit 0 = `utx_busy`** (Sender beschäftigt), **Bit 1 = `rx_has`** (FIFO hat ein Byte) |
| `0x0200_0014`  | UART_RX  | Lesen   | Kopf des RX-FIFO (`rxfifo[rxr]`); das Lesen entfernt das Byte (Pop) |

Das Statuswort entsteht in genau einer Zeile:

```verilog
    else if (is_ustat) sc_rdata <= {30'b0, rx_has, utx_busy};
```

Ein Treiber sendet also ein Zeichen, indem er vor dem Schreiben auf `UART_TX`
pollt, bis Bit 0 von `UART_STAT` frei ist; und er empfängt, indem er Bit 1 prüft
und bei gesetztem `rx_has` von `UART_RX` liest. Der Schreibpfad des Senders ist
ebenso knapp:

```verilog
                    if (is_utx) begin utx_byte <= mem_wdata[7:0]; utx_start <= 1'b1; end
```

Zusätzlich speist `rx_has` den **Interrupt-Controller**: Im PLIC-Anschluss taucht
es als Quelle auf (`.src({6'b0, rx_has})`), sodass ankommende Zeichen auch per
Interrupt statt per Polling verarbeitet werden können.

## K11.12 Verifiziert

Alle drei Bausteine sind in Simulation **nachgewiesen**:

- **Sender:** Das Boot-Banner wird in der Simulation Bit für Bit über den echten
  `uart_txd`-Pin ausgegeben und vom Testbench-Monitor als korrekter 8N1-Strom
  dekodiert – der Frame-Aufbau `{Stop, Daten, Start}` stimmt auf der Leitung.
- **Empfänger + FIFO:** Eingaben in die Konsole landen sauber im Ringpuffer; auch
  während der Sender ein Echo ausgibt, geht kein Zeichen mehr verloren – die
  Echo-Falle aus K11.8 ist damit geschlossen.
- **Regression:** Der SoC-Linux-Lauf bleibt mit dem FIFO **11/11** grün; die
  UART-Konsole trägt Banner, SBI-Ausgaben und REPL-Eingaben ohne Datenverlust.

## K11.13 Zusammenfassung

- Die **UART** überträgt Bytes asynchron als 8N1-Frame; der **Baudraten-Teiler**
  `DIVISOR = 234` stellt bei 27 MHz die 115200 Baud ein.
- `uart_tx.v` baut den Frame `{1'b1, data, 1'b0}` in ein 10-Bit-Register und
  schiebt ihn bitweise mit `busy` als Status heraus.
- `uart_rx.v` erkennt das Startbit an der fallenden Flanke, springt per halber
  Bitzeit in die **Bitmitte**, schiebt 8 Bits LSB-first in `data` und pulst
  `ready` einen Takt – abgesichert durch einen Zwei-Flipflop-Synchronisierer.
- Der **RX-FIFO** (`rxfifo[0:15]`, `rxw`/`rxr`/`rxcount`) entkoppelt den Empfang
  vom CPU-Lesen und löst die **Echo-Falle** – der Grund, warum eine interaktive
  REPL überhaupt verlustfrei läuft.
- Drei Register (`UART_TX 0x0200_0008`, `UART_STAT 0x0200_000C`,
  `UART_RX 0x0200_0014`) bilden die ganze Schnittstelle zur CPU ab.

---

Wie diese UART-Signale in die Bus-Fabric des gesamten SoC eingehängt sind – neben
CLINT, PLIC, BRAM und SDRAM – zeigt [Kapitel 14 – Der SoC-Top und die Bus-Fabric](14-soc-top.md);
die Bit-genaue Zeitrechnung von Teiler, Bitmitte und Frame-Dauer vertieft
[V7 – UART-Timing im Detail](V7-uart-timing.md).

*Weiter mit dem [Inhaltsverzeichnis](00-index.md).*
