# ECATS – EtherCAT-Slave: das Datagramm-Grundgerüst im FPGA

## 1. Einleitung – vom Konzept zum gebauten Baustein

Das Konzeptkapitel **ECAT** (`ECAT-ethercat-konzept.md`) hat die Theorie geklärt:
was EtherCAT ist, warum es so schnell und so exakt synchron arbeitet, aus welchen
Bausteinen ein echter Slave besteht – und warum man aus einem **WIZnet-Modul
(W5500) grundsätzlich keinen EtherCAT-Teilnehmer bauen kann**. Der W5500 arbeitet
auf der TCP/IP-Ebene und kapselt die Ethernet-Schicht komplett weg; EtherCAT aber
setzt direkt auf rohen Ethernet-Rahmen auf (EtherType `0x88A4`), ohne TCP, ohne
Sockets. Das ist ein Prinzip-Problem, kein Fleiß-Problem. Die ausführliche
Begründung steht in ECAT und wird hier nicht wiederholt.

Dieses Kapitel ergänzt das Konzept um das, was ECAT bewusst offengelassen hat:
einen **tatsächlich gebauten, in Simulation verifizierten Baustein**. Er heißt
`src/cores/ecat_esc.v` und ist das **Datagramm-Grundgerüst** eines EtherCAT-Slave-
Controllers (ESC). Seine Aufgabe ist eng umrissen und ehrlich benannt:

> Er verarbeitet **ein** EtherCAT-Datagramm als **Byte-Strom "on the fly"** –
> genau das Herzstück, das im Konzeptkapitel als "Processing on the fly"
> beschrieben wurde. Jedes Byte des Datagramms kommt mit einem Takt-Strobe herein,
> wird sofort ausgewertet, und der Kern liefert Antwortbytes und einen
> hochgezählten Working-Counter zurück.

Was dieses Grundgerüst **nicht** ist – PHY, MAC, Forwarding, FMMU, SyncManager,
Distributed Clocks – wird in Abschnitt 5 schonungslos aufgelistet. Zuerst aber das,
was nachweislich funktioniert.

---

## 2. Das EtherCAT-Datagramm im Detail

Ein EtherCAT-Frame steckt in einem **ganz normalen Ethernet-Rahmen** mit dem
EtherType **`0x88A4`**. Hinter dem EtherCAT-Header (hier nicht behandelt) folgen
ein oder mehrere **Datagramme**. Genau ein solches Datagramm verarbeitet der Kern.

### 2.1 Aufbau eines Datagramms

Die Reihenfolge der Felder im Byte-Strom ist fest. Der Header umfasst **10 Byte**,
danach kommen die Nutzdaten und am Ende der Working-Counter:

| Offset | Feld     | Größe    | Bedeutung                                              |
|-------:|----------|----------|--------------------------------------------------------|
| 0      | Cmd      | 1 Byte   | Kommando (Lesen/Schreiben, siehe 2.2)                  |
| 1      | Idx      | 1 Byte   | Index – vom Master vergeben, vom Slave durchgereicht   |
| 2–3    | ADP      | 2 Byte   | Adress-Position (Geräteadresse / Positionsadresse)     |
| 4–5    | ADO      | 2 Byte   | Adress-Offset – der Speicheroffset im Slave            |
| 6–7    | Len      | 2 Byte   | 11-Bit-Längenfeld + Flags (Rest-Bits)                  |
| 8–9    | IRQ      | 2 Byte   | Interrupt-Statusbits                                   |
| 10 …   | Daten    | Len Byte | Nutzdaten (bei Schreiben hinein, bei Lesen überschrieben) |
| …+0..1 | WKC      | 2 Byte   | Working-Counter (vom Slave hochgezählt)                |

Die **Address**-Angabe sind also zusammen 4 Byte: ADP (2) + ADO (2). Für das
Grundgerüst zählt davon vor allem der **ADO** – er ist der Offset ins lokale
Prozess-RAM, an dem gelesen oder geschrieben wird. Das **Len**-Feld trägt die
Nutzdatenlänge in seinen unteren **11 Bit**; die restlichen Bits der beiden Bytes
sind Flags und werden hier nicht ausgewertet.

### 2.2 Die Kommandos (Cmd-Byte)

Das erste Byte bestimmt, ob und wie der Slave reagiert. EtherCAT kennt mehrere
Adressierungsarten (Auto-Increment, konfiguriert, Broadcast, logisch), jeweils als
Lese- und Schreibvariante:

| Richtung  | Kommando | Cmd-Byte | Adressierung                        |
|-----------|----------|---------:|-------------------------------------|
| Lesen     | APRD     | `0x01`   | Auto-Increment physikalisch lesen   |
| Lesen     | FPRD     | `0x04`   | konfiguriert physikalisch lesen     |
| Lesen     | BRD      | `0x07`   | Broadcast lesen                     |
| Lesen     | LRD      | `0x0A`   | logisch lesen                       |
| Schreiben | APWR     | `0x02`   | Auto-Increment physikalisch schreiben |
| Schreiben | FPWR     | `0x05`   | konfiguriert physikalisch schreiben |
| Schreiben | BWR      | `0x08`   | Broadcast schreiben                 |
| Schreiben | LWR      | `0x0B`   | logisch schreiben                   |

Der Kern unterscheidet nur **Lesen gegen Schreiben** – für das Grundgerüst ist die
Adressierungsart unerheblich, das lokale Verhalten (RAM ab ADO lesen bzw.
schreiben) ist dasselbe. Die vier Lesecodes bzw. vier Schreibcodes werden daher zu
je einem internen Signal `is_read` / `is_write` zusammengefasst.

### 2.3 Der Working-Counter (WKC)

Der **Working-Counter** sind die letzten 2 Byte des Datagramms. Er ist das
Quittungssystem von EtherCAT: Jeder Slave, der einen Zugriff **erfolgreich**
verarbeitet hat, **erhöht den WKC um 1**, während der Frame durchläuft. Der Master
weiß vorher genau, welchen WKC-Wert er zurückerwartet (z. B. "drei Slaves sollen
dieses Datagramm bearbeiten → WKC muss um 3 höher sein"). Weicht der zurückkommende
Wert ab, erkennt der Master sofort, dass ein Slave fehlte oder nicht reagiert hat –
ohne Timeout, ohne Einzelabfrage. Das ist der Kern von EtherCATs Robustheit.

---

## 3. Der Kern `ecat_esc.v`

### 3.1 Schnittstelle

Der Baustein ist bewusst schmal gehalten – ein Byte-Strom hinein, ein Byte-Strom
heraus, plus Statusleitungen:

| Signal              | Richtung | Breite | Bedeutung                                         |
|---------------------|----------|-------:|---------------------------------------------------|
| `clk`, `resetn`     | in       | 1      | Takt, aktiv-low-Reset                             |
| `in_valid`          | in       | 1      | ein Datagramm-Byte liegt an (Takt-Strobe)         |
| `in_byte[7:0]`      | in       | 8      | das anliegende Byte                               |
| `out_valid`         | out      | 1      | ein Antwort-Byte liegt an (nur bei Lesen)         |
| `out_byte[7:0]`     | out      | 8      | das Antwort-Byte                                  |
| `wkc[15:0]`         | out      | 16     | Working-Counter, sticky, +1 je Zugriff            |
| `done`              | out      | 1      | 1 Takt high nach vollständigem Datagramm          |
| `dbg_addr[7:0]`     | in       | 8      | Debug-Leseadresse aufs Prozess-RAM                |
| `dbg_data[7:0]`     | out      | 8      | Debug-Lesedaten (kombinatorisch)                  |

Das **Prozess-RAM** umfasst **256 Byte** (`reg [7:0] ram [0:255]`). Der Debug-Port
erlaubt es der Testbench (und später der CPU), jederzeit ins RAM zu schauen, ohne
den Datagramm-Strom zu stören.

### 3.2 Zwei Phasen: Header parsen, dann Daten verarbeiten

Die Verarbeitung ist eine winzige Zustandsmaschine mit zwei Zuständen: **Header
(H)** und **Daten (D)**. Im Header-Zustand zählt `hb` die 10 Header-Bytes (Index
0..9) und pflückt sich die drei Felder heraus, die es braucht: Kommando (`cmd`),
den Adress-Offset `ADO` (dessen Low-Byte liegt bei Header-Index 4) und die
11-Bit-Länge `len`. Idx, ADP, ADO-High und IRQ werden übersprungen.

```verilog
reg [7:0]  ram [0:255];
localparam H=1'b0, D=1'b1;
reg        st;
reg [3:0]  hb;                  // Header-Byteindex 0..9
reg [7:0]  cmd, ado;
reg [10:0] len, di;

wire is_read  = (cmd==8'h01)||(cmd==8'h04)||(cmd==8'h07)||(cmd==8'h0A);
wire is_write = (cmd==8'h02)||(cmd==8'h05)||(cmd==8'h08)||(cmd==8'h0B);
assign dbg_data = ram[dbg_addr];
```

### 3.3 Die Datenphase: Lese-/Schreibpfad und WKC

Sobald das zehnte Header-Byte durch ist (`hb==9`), wechselt der Kern in die
Datenphase und setzt den Datenindex `di` auf 0. Nun gilt für jedes weitere Byte:

- **Schreib-Kommando** (`is_write`): Das hereinkommende Byte wird ins Prozess-RAM
  an die Stelle `ado + di` geschrieben. So landen die Nutzdaten des Datagramms
  genau ab dem angegebenen Offset im RAM.
- **Lese-Kommando** (`is_read`): Der Kern gibt den RAM-Inhalt an `ado + di` als
  Antwort-Byte aus (`out_byte`, `out_valid=1`). So entsteht der Antwortstrom, der
  im echten Frame die mitgeschickten Platzhalterbytes ersetzt.

Nach dem letzten Datenbyte (`di == len-1`) kehrt der Kern in den Header-Zustand
zurück, meldet `done` für einen Takt – und **erhöht bei jedem erfolgreichen Lese-
oder Schreibzugriff den Working-Counter um 1**:

```verilog
always @(posedge clk) begin
    out_valid <= 1'b0; done <= 1'b0;
    if (!resetn) begin st<=H; hb<=4'd0; wkc<=16'd0; end
    else if (in_valid) begin
        if (st==H) begin
            case (hb)
                4'd0: cmd        <= in_byte;        // Kommando
                4'd4: ado        <= in_byte;        // ADO low = Speicheroffset
                4'd6: len[7:0]   <= in_byte;        // Laenge low
                4'd7: len[10:8]  <= in_byte[2:0];   // Laenge high (11 Bit)
                default: ;                          // Idx/ADP/ADO-high/IRQ ignoriert
            endcase
            if (hb==4'd9) begin st<=D; di<=11'd0; end
            else hb <= hb + 4'd1;
        end else begin                               // Datenphase
            if (is_write) ram[ado+di[7:0]] <= in_byte;
            if (is_read)  begin out_byte <= ram[ado+di[7:0]]; out_valid <= 1'b1; end
            if (di == len-11'd1) begin
                st <= H; hb <= 4'd0;
                if (is_read || is_write) wkc <= wkc + 16'd1;  // Working-Counter erhoehen
                done <= 1'b1;
            end else di <= di + 11'd1;
        end
    end
end
```

Bemerkenswert ist, wie klein das ist: Die gesamte "on the fly"-Verarbeitung eines
Datagramms passt in eine einzige getaktete `always`-Block-FSM. Genau das ist der
Grund, warum EtherCAT-Slaves in Hardware so wenig Logik und so geringe
Durchlaufverzögerung brauchen – der Frame wird byteweise im Durchlauf bearbeitet,
nicht erst komplett gepuffert.

---

## 4. Verifikation: FPWR, dann FPRD

Getestet wird der Kern mit der Testbench `src/cores/tb_ecat.v`, gestartet über
`src/cores/sim_ecat.sh`. Der Test spielt genau das Grundszenario durch, das ein
Master auslösen würde: erst schreiben, dann zurücklesen.

**Ablauf:**

1. **FPWR** (`Cmd 0x05`): schreibt 4 Datenbytes `DE AD BE EF` nach `ADO = 0x10`.
2. **FPRD** (`Cmd 0x04`): liest 4 Byte ab `ADO = 0x10` wieder aus.

**Ergebnis:**

| Prüfung                      | Erwartet            | Beobachtet          | Status |
|------------------------------|---------------------|---------------------|:------:|
| Prozess-RAM an `0x10`        | `0xDE`              | `0xDE`              | PASS   |
| Antwortstrom (FPRD)          | `DE AD BE EF`       | `DE AD BE EF`       | PASS   |
| Working-Counter nach 2 Zugriffen | `2`             | `2`                 | PASS   |

Der WKC steht nach den beiden Zugriffen (ein Schreiben + ein Lesen) auf **2** –
jeder verarbeitete Zugriff hat ihn wie vorgesehen um 1 erhöht. Die Testbench meldet
abschließend:

```
ECAT PASS 3/3
```

Damit ist belegt: Der Datagramm-Prozessor parst den Header korrekt, legt
Schreibdaten am richtigen Offset ab, liefert Lesedaten als Antwortstrom und führt
den Working-Counter so, wie es das EtherCAT-Quittungsprinzip verlangt.

---

## 5. Ehrliche Grenze und Roadmap

Jetzt die Wahrheit, klar benannt: **Dies ist nur der Datagramm-Prozessor.** Es ist
das Herzstück – aber ein echter, am Netz hängender EtherCAT-Slave braucht eine ganze
Kette weiterer Bausteine, die dieses Grundgerüst bewusst (noch) nicht enthält:

| Fehlender Baustein     | Aufgabe                                                        | Blocker / Aufwand                              |
|------------------------|----------------------------------------------------------------|------------------------------------------------|
| **100BASE-TX-PHY (MII)** | Elektrische Ethernet-Schicht, 100 Mbit/s über MII anbinden    | **Hardware fehlt** – kein PHY auf dem Board    |
| **Ethernet-MAC + CRC** | Rahmen empfangen/senden, FCS (CRC-32) prüfen und erzeugen       | reine Logik, aber nur sinnvoll mit PHY davor   |
| **Forwarding**         | Frame "on the fly" an den nächsten Slave in der Linie weiterreichen | braucht zweiten Port + PHY; die ns-Verzögerung |
| **FMMU**               | logische Master-Adressen auf lokale Offsets abbilden            | Logik, setzt auf dem RAM-Pfad auf              |
| **SyncManager**        | Prozessdaten/Mailbox puffern, Zugriffsrichtung/Konsistenz sichern | Logik, komplex bei Mehrfachpuffern             |
| **Distributed Clocks** | ns-genaue Synchronität aller Slaves (gemeinsame Zeitbasis)      | eigene Zähler/Latch-Logik + Driftkorrektur     |

Der härteste Blocker ist der **PHY**: Ohne 100BASE-TX-Physik am Board gibt es kein
Signal, das ein MAC überhaupt empfangen könnte. Deshalb ist dieses Grundgerüst
konsequent **in Simulation** verifiziert – genau dort, wo man den Datagramm-Strom
synthetisch einspeisen kann, ohne echte Hardware.

**Die Roadmap** steht damit auf einem soliden Fundament: Das Grundgerüst ist der
verifizierte **Startpunkt**. Die nächsten Schritte setzen in natürlicher Reihenfolge
darauf auf – zuerst MAC und CRC um den Byte-Strom herum, dann FMMU und SyncManager
auf dem RAM-Pfad, danach Forwarding und Distributed Clocks für den echten
Linienbetrieb. Jeder dieser Schritte wäre reine FPGA-Logik auf dem bestehenden
Kern – bis auf einen, der eben nicht in Logik zu lösen ist: die **PHY-Hardware** am
Board. Das Konzept dazu steht in ECAT; der verifizierte Baustein, auf dem alles
aufsetzt, steht hier.
