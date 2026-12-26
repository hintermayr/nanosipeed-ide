# Kapitel 3 – Digitale Logik & Verilog-Crashkurs

Wir beschreiben Hardware nicht, indem wir LUTs und DFFs einzeln platzieren –
das wäre Wahnsinn bei tausenden Zellen. Stattdessen **beschreiben** wir das
*Verhalten* in einer **Hardware-Beschreibungssprache**. Wir nutzen **Verilog**.
Dieses Kapitel macht dich mit genau so viel Verilog vertraut, wie du brauchst, um
den restlichen Code zu lesen.

## 3.1 Der Denkfehler, den jeder zuerst macht

Verilog *sieht aus* wie eine Programmiersprache (C-ähnlich). Aber es ist **keine**.
In C läuft Code Zeile für Zeile. In Verilog beschreibst du **Hardware, die
gleichzeitig existiert**. Alle Blöcke sind *parallel* aktiv – immer. Es gibt kein
„als Nächstes", es gibt nur „bei der nächsten Taktflanke ändern sich alle Register
gleichzeitig".

> **Merksatz:** Verilog ist eine *Schaltplan-Beschreibung*, kein Programm. Du
> zeichnest Hardware mit Worten.

## 3.2 Signale: `wire` und `reg`

Es gibt zwei Grundtypen von Signalen:

- **`wire`** – eine *Leitung*. Hat keinen Speicher; ihr Wert ist immer das, was
  gerade hineingetrieben wird (kombinatorisch). Wie ein Draht.
- **`reg`** – ein Signal, dem man *in einem Block* einen Wert zuweist. Es *kann*
  zu einem Register (DFF) werden, muss aber nicht – das hängt vom Block ab.

Breiten gibt man in eckigen Klammern an:
```verilog
wire        a;        // 1 Bit
wire [31:0] bus;      // 32 Bit (Bit 31 = höchstwertig, Bit 0 = niederwertig)
reg  [7:0]  zaehler;  // 8 Bit
```

## 3.3 Der kombinatorische Block: `always @*`

Logik *ohne* Gedächtnis (LUTs) beschreibt man mit `always @*` (oder
`assign`). Der Block „feuert" immer, wenn sich ein Eingang ändert:

```verilog
reg [31:0] summe;
always @* begin
    summe = a + b;      // = ist "blocking": sofort, wie in Mathematik
end
```
Oder kürzer mit `assign` für einen `wire`:
```verilog
wire [31:0] summe = a + b;
```
Beides beschreibt einen **Addierer** aus LUTs. Kein Takt, kein Register – der
Ausgang folgt sofort den Eingängen.

## 3.4 Der getaktete Block: `always @(posedge clk)` – das Herzstück

Logik *mit* Gedächtnis (DFFs) beschreibt man mit einem Block, der auf die
**steigende Taktflanke** reagiert:

```verilog
reg [7:0] zaehler;
always @(posedge clk) begin
    zaehler <= zaehler + 1;   // <= ist "non-blocking": erst bei der Flanke
end
```

Das beschreibt einen **8-Bit-Zähler**: Bei jeder Taktflanke wird `zaehler` um 1
erhöht. Jedes `reg`, dem man in so einem Block zuweist, wird zu einem **DFF**.

⚠️ **Das wichtigste Detail: `<=` vs. `=`.**
- In getakteten Blöcken nimmt man **`<=`** (non-blocking). Bedeutung: „Berechne
  die rechte Seite mit den *alten* Werten, und übernimm das Ergebnis *gleichzeitig*
  bei der Flanke." Das entspricht genau dem DFF-Verhalten.
- In kombinatorischen Blöcken nimmt man **`=`** (blocking): sofortige Zuweisung.

Ein klassischer Anfängerfehler ist, beide zu vermischen. Als Faustregel:
*getaktet → `<=`, kombinatorisch → `=`.*

💡 **Hintergrund – warum `<=` „gleichzeitig" ist.** Stell dir zwei Register vor:
```verilog
always @(posedge clk) begin
    a <= b;
    b <= a;
end
```
Mit `<=` tauschen `a` und `b` bei jeder Flanke ihre Werte (beide lesen die *alten*
Werte). Mit `=` würde `a` erst `b` bekommen und dann `b` das *neue* `a` – ein
anderer, falscher Schaltkreis. Dieses „alle Register ändern sich gleichzeitig" ist
das Fundament synchroner Digitaltechnik.

## 3.5 Module: die Bausteine

Alles in Verilog ist in **Modulen** organisiert – wie Funktionen/Klassen, aber als
Hardware-Blöcke. Ein Modul hat **Ports** (Eingänge/Ausgänge):

```verilog
module zaehler8 (
    input  wire       clk,
    input  wire       resetn,     // aktiv-low Reset (0 = Reset)
    output reg  [7:0] wert
);
    always @(posedge clk) begin
        if (!resetn) wert <= 8'd0;     // Reset: auf 0
        else         wert <= wert + 1; // sonst: hochzählen
    end
endmodule
```

Module werden *instanziiert* (eingebaut) in andere Module:
```verilog
zaehler8 u1 (.clk(clk), .resetn(rst_n), .wert(mein_wert));
```
Unser Prozessor ist ein großes Modul, das kleinere instanziiert (CPU, Timer,
UART …). Das ist exakt der „Schaltplan aus Kästchen" aus [Kapitel 1](01-einleitung.md).

## 3.6 Zahlen und Konstanten

Verilog-Zahlen tragen die Bitbreite vor dem Hochkomma:
```verilog
8'd42       // 42 dezimal, 8 Bit
8'hFF       // 0xFF, 8 Bit
1'b0        // ein einzelnes 0-Bit
32'h0200_0008  // 32-Bit-Hex; Unterstriche sind nur zur Lesbarkeit
```

## 3.7 Der Zustandsautomat (FSM) – das A und O unseres Prozessors

Unser Prozessor ist ein **Mehrzyklen-Design**: Ein Befehl braucht mehrere Takte,
und in jedem Takt ist die CPU in einem bestimmten **Zustand** (Fetch, Execute,
Load-Wait …). Solche **endlichen Automaten (FSM, Finite State Machine)** sind das
Grundmuster. Schema:

```verilog
localparam S_FETCH=0, S_EXEC=1, S_LOAD=2;   // Zustandsnamen = Zahlen
reg [1:0] state;

always @(posedge clk) begin
    if (!resetn) state <= S_FETCH;
    else case (state)
        S_FETCH: begin /* Befehl holen */ state <= S_EXEC;  end
        S_EXEC:  begin /* ausführen   */ state <= S_FETCH; end
        S_LOAD:  begin /* ...         */ state <= S_FETCH; end
    endcase
end
```

📐 **Diagramm – eine einfache CPU-FSM:**

```mermaid
stateDiagram-v2
    [*] --> FETCH
    FETCH --> EXEC: Befehl geholt
    EXEC --> FETCH: normaler Befehl
    EXEC --> LOAD: Lade-Befehl
    LOAD --> FETCH: Daten da
```

Fast jeder Baustein in diesem Projekt ist im Kern so eine FSM: der Prozessor, der
SDRAM-Controller, die Bus-Brücke. Wenn du FSMs lesen kannst, kannst du den ganzen
Code lesen.

## 3.8 Speicher (Arrays)

Ein Speicher ist ein Array von `reg`:
```verilog
reg [31:0] ram [0:16383];        // 16384 Worte à 32 Bit = 64 KB
// Lesen/Schreiben mit Index:
daten <= ram[adresse];
ram[adresse] <= neue_daten;
```
Die Werkzeuge bilden solche Arrays – unter den richtigen Bedingungen – auf
**BSRAM** ab (siehe [Kapitel 2](02-fpga-grundlagen.md) und die BSRAM-Falle).

## 3.9 Ein vollständiges Mini-Beispiel: blinkende LED

Damit alles zusammenkommt – ein echtes, lauffähiges Modul, das eine LED mit ~1 Hz
blinken lässt (bei 27 MHz Takt):

```verilog
module blink (
    input  wire clk27,
    output wire led
);
    reg [24:0] zaehler = 0;           // 25 Bit zählt bis ~33 Mio
    always @(posedge clk27)
        zaehler <= zaehler + 1;       // läuft über bei 2^25 ≈ 33,5 Mio
    assign led = zaehler[24];         // oberstes Bit wechselt ~ alle 0,6 s
endmodule
```
Das oberste Zählerbit wechselt alle 2²⁴ Takte ≈ 0,6 s → die LED blinkt. Mit 30
Zeilen Verilog haben wir Hardware beschrieben, die aus einem Zähler (25 DFFs) und
etwas Logik besteht. Genau so – nur viel größer – entsteht ein Prozessor.

## 3.10 Simulation: Verhalten prüfen, bevor es Hardware wird

Bevor ein Design aufs Board kommt, lassen wir es in einer **Simulation** (dem
Programm `iverilog`/`vvp`) laufen. Dort schreiben wir eine **Testbench** – ein
Verilog-Modul *ohne* Ports, das unser Design instanziiert, Takt und Stimuli
erzeugt und Ergebnisse prüft:

```verilog
module tb;
    reg clk = 0;
    always #5 clk = ~clk;           // Takt: alle 5 ns umschalten = 100 MHz (Sim)
    // ... Design instanziieren, Signale setzen, mit $display prüfen ...
    initial begin
        // Stimuli ...
        $display("Ergebnis = %d", wert);
        $finish;
    end
endmodule
```
`$display` druckt (wie `printf`), `$finish` beendet die Simulation. Mit solchen
Testbenches haben wir *jeden* Meilenstein geprüft – oft gegen ein selbst
geschriebenes Prüfprogramm, das „PASS n/n" ausgibt. Mehr dazu im nächsten Kapitel.

## 3.11 Zusammenfassung

- Verilog *beschreibt Hardware*, kein Programm; alle Blöcke laufen **parallel**.
- **`wire`** = Leitung (kombinatorisch), **`reg`** = zuweisbares Signal (oft DFF).
- **`always @*`** = Logik ohne Takt (`=`), **`always @(posedge clk)`** = Register
  (`<=`, „alle gleichzeitig bei der Flanke").
- **Module** mit **Ports** sind die Bausteine; man instanziiert sie ineinander.
- **Zustandsautomaten (FSMs)** sind das Grundmuster fast jedes Bausteins hier.
- **Simulation + Testbench** prüfen das Verhalten, bevor es Hardware wird.

Jetzt wissen wir, womit wir Hardware beschreiben. Im nächsten Kapitel sehen wir,
welche **Werkzeuge** daraus einen Bitstream (und einen laufenden Chip) machen.

---

*Weiter mit [Kapitel 4 – Die Open-Source-FPGA-Toolchain](04-toolchain.md).*
