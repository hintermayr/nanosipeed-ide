# K9 – Ethernet & Webserver im Code (W5500)

Die Theorie steht: [E4](E4-ethernet-tcpip.md) hat die Schichten vom Kabel bis HTTP
erklärt, [E5](E5-socket-programmierung.md) das Socket-Programmiermodell. Jetzt gehen
wir den **echten Quelltext** durch – drei Dateien, Zeile für Zeile:

- `eth_mac.v` – der memory-mapped **SPI-Master** zum W5500 (Hardware, Verilog),
- `web_demo.c` – der **HTTP-Webserver-Treiber** (Firmware, C),
- `w5500_model.v` – das **Verhaltensmodell** des W5500 für die Simulation (Verilog).

Dieses Kapitel wiederholt *nicht*, wie TCP oder das SPI-Rahmenformat funktionieren
(das steht in E4/E5), sondern zeigt, **wie es im Code steht** – inklusive einer
echten Falle, die beim Bau auftrat.

## K9.1 `eth_mac.v`: drei Register, mehr nicht

Der SPI-Master liegt memory-mapped auf Basis `0x02005000`. Er gibt der CPU genau
drei Register – die ganze Komplexität von SPI versteckt sich dahinter:

| Offset | Name | Schreiben | Lesen |
|---|---|---|---|
| `0x00` | `DATA` | startet eine 8-Bit-Übertragung des Bytes `wdata[7:0]` | zuletzt empfangenes Byte `rxb` |
| `0x04` | `CS` | Bit0 = 1 → CS aktiv (low); 0 → CS inaktiv (high) | – |
| `0x08` | `STAT` | – | Bit0 = `busy` (Übertragung läuft) |

Der Modulkopf nennt diese Schnittstelle und die SPI-Leitungen nach außen:

```verilog
module eth_mac #(parameter DIV = 4) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    // SPI-Leitungen zum W5500
    output reg         eth_sck,
    output reg         eth_mosi,
    input  wire        eth_miso,
    output reg         eth_cs
);
    wire [7:0] off = addr[7:0];
```

💡 `DIV = 4` ist ein **Parameter**: ein SPI-Halbbit dauert `DIV` Takte, der Takt
lässt sich also beim Instanziieren an das W5500 anpassen. `off` schneidet die
unteren 8 Adressbits heraus – mehr braucht die Registerauswahl nicht.

Das Blockbild aus Sicht eines einzelnen Bytes: die CPU schreibt in `eth_mac`, der
schiebt es als SPI-Bits zum W5500, der wiederum den TCP/IP-Stack und den PHY
bedient und auf der RJ45-Buchse landet:

```mermaid
flowchart LR
    CPU["RISC-V-Kern<br/>wen/ren, addr, wdata/rdata"]
    EMAC["eth_mac.v<br/>DATA 0x00 / CS 0x04 / STAT 0x08<br/>SPI-Byte-Engine"]
    W["W5500<br/>TCP/IP + MAC + PHY"]
    RJ(("RJ45<br/>LAN"))
    CPU -- "Bus 0x02005000" --> EMAC
    EMAC -- "eth_sck / eth_mosi" --> W
    W -- "eth_miso" --> EMAC
    W -- "Twisted Pair" --> RJ
```

## K9.2 Die SPI-Byte-Engine: Flanken und Register

Die Engine arbeitet in **SPI-Modus 0, MSB zuerst**. Ihre Register sind das Herz des
Moduls:

```verilog
    reg  [7:0] shreg;     // Schieberegister (TX raus / RX rein)
    reg  [3:0] bbit;      // verbleibende Bits dieser Übertragung
    reg [15:0] bdiv;      // Taktteiler-Zähler (Halbbit)
    reg        brun;      // Engine läuft
    reg        bstart;    // Startpuls (ein Takt)
    reg  [7:0] txbyte;    // zu sendendes Byte
    reg  [7:0] rxb;       // zuletzt empfangenes Byte
    reg        busy;      // für STAT
```

📐 `shreg` ist ein echtes Schieberegister: Es gibt gleichzeitig das MSB auf `MOSI`
aus und nimmt an der anderen Seite das `MISO`-Bit auf. Nach acht Schritten steht
das empfangene Byte vollständig darin – genau das Prinzip, das SPI überhaupt zu
einem gleichzeitigen Senden-und-Empfangen macht.

## K9.3 Wie die CPU CS steuert und Bytes schiebt

Der getaktete Block reagiert auf Reset, dann auf Registerzugriffe, dann treibt er
die Engine. Reset bringt alle Leitungen in den Ruhezustand (SCK low, MOSI high,
CS **high** = inaktiv):

```verilog
    always @(posedge clk) begin
        if (!resetn) begin
            eth_sck <= 1'b0; eth_mosi <= 1'b1; eth_cs <= 1'b1;
            brun <= 1'b0; busy <= 1'b0; bstart <= 1'b0;
        end else begin
            bstart <= 1'b0;
            // --- Registerzugriffe ---
            if (wen) begin
                case (off)
                8'h00: begin txbyte <= wdata[7:0]; bstart <= 1'b1; busy <= 1'b1; end
                8'h04: eth_cs <= ~wdata[0];          // Bit0=1 -> CS aktiv (low)
                default: ;
                endcase
            end
```

💡 Hier wird die Arbeitsteilung zwischen CPU und Hardware sichtbar: Ein Schreiben
auf `DATA` (`0x00`) legt das Byte in `txbyte`, setzt den Einzel-Takt-Puls `bstart`
und zieht sofort `busy` hoch. Ein Schreiben auf `CS` (`0x04`) kehrt Bit0 um – die
Firmware denkt in „1 = aktiv", die Leitung ist aber low-aktiv, deshalb das `~`.

Der eigentliche Flankentanz: `bstart` lädt das Byte, danach läuft `brun`. Der
Teiler `bdiv` zählt ein Halbbit herunter; bei 0 wird eine Flanke erzeugt:

```verilog
            // --- Byte-Engine ---
            if (bstart) begin
                shreg <= txbyte; eth_mosi <= txbyte[7];
                bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; eth_sck <= 1'b0; brun <= 1'b1;
            end else if (brun) begin
                if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
                else begin
                    bdiv <= DIV[15:0]-16'd1;
                    if (!eth_sck) begin
                        eth_sck <= 1'b1; shreg <= {shreg[6:0], eth_miso};  // steigende Flanke: abtasten
                    end else begin
                        eth_sck <= 1'b0;
                        if (bbit == 4'd1) begin
                            brun <= 1'b0; rxb <= shreg; eth_mosi <= 1'b1; busy <= 1'b0;
                        end else begin
                            bbit <= bbit - 4'd1; eth_mosi <= shreg[7];
                        end
                    end
                end
            end
        end
    end
```

Die zwei Flanken teilen sich die Arbeit sauber auf (Modus 0):

| Flanke | Aktion |
|---|---|
| **steigende** (`eth_sck` wird 1) | MISO abtasten und in `shreg` hineinschieben: `{shreg[6:0], eth_miso}` |
| **fallende** (`eth_sck` wird 0) | nächstes MSB auf MOSI legen (`shreg[7]`), `bbit` herunterzählen |

⚠️ Das **letzte** Bit ist ein Sonderfall: Bei `bbit == 1` wird auf der fallenden
Flanke nicht weitergeschoben, sondern die Übertragung beendet (`brun<=0`), das
fertige Byte nach `rxb` kopiert, MOSI in den Ruhezustand gelegt und `busy`
gelöscht. Würde man hier wie sonst `bbit` dekrementieren, liefe die Engine ein
Halbbit zu lang.

Das Lesepfad-Mapping ist rein kombinatorisch – `DATA` liefert `rxb`, `STAT` das
`busy`-Flag:

```verilog
    always @(*) begin
        rdata = 32'd0;
        if (ren) begin
            case (off)
            8'h00: rdata = {24'd0, rxb};     // DATA: zuletzt empfangenes Byte
            8'h08: rdata = {31'd0, busy};    // STAT: Bit0 = busy
            default: rdata = 32'd0;
            endcase
        end
    end
```

Damit ist der ganze SPI-Master erklärt: ~85 Zeilen Verilog, keine Fremd-IP. Die
CPU setzt CS, schiebt Bytes durch `DATA`, pollt `STAT` – der Rest ist Flankenlogik.

## K9.4 `web_demo.c`: die zwei SPI-Primitiven

Auf der C-Seite beginnt alles mit zwei winzigen Funktionen, die genau die drei
Register aus K9.1 bedienen:

```c
#define ETH 0x02005000u
#define ETH_DATA (*(volatile unsigned*)(ETH+0x00u))
#define ETH_CS   (*(volatile unsigned*)(ETH+0x04u))
#define ETH_STAT (*(volatile unsigned*)(ETH+0x08u))
static unsigned char spi(unsigned char b){ ETH_DATA=b; while(ETH_STAT&1u){} return (unsigned char)ETH_DATA; }
static void cs(int on){ ETH_CS = on?1u:0u; }
```

💡 `spi()` ist das Scharnier zwischen Firmware und Hardware: Byte in `DATA`
schreiben (startet die Engine, `busy` geht auf 1), per `while(ETH_STAT&1u)` warten
bis `busy` wieder 0 ist, dann das gleichzeitig empfangene Byte aus `DATA` lesen.
Ein `spi()`-Aufruf = ein voller 8-Bit-SPI-Austausch. `cs(1)` aktiviert, `cs(0)`
deaktiviert Chip-Select – passend zur Bit0-Logik des `CS`-Registers.

## K9.5 Die Rahmenfunktionen `wr()` / `rd()`

Jeder W5500-Zugriff ist ein SPI-Rahmen aus **2 Adressbytes + 1 Kontrollbyte + N
Datenbytes**, während CS die ganze Zeit aktiv bleibt (E4.9). Genau das setzen
`wr()` (schreiben) und `rd()` (lesen) um:

```c
/* Kontrollbyte = (BSB<<3) | (RW<<2) | OM(=0, Variable Data Length) */
static void wr(int bsb, unsigned a, const unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|(1<<2));
    for(unsigned i=0;i<n;i++) spi(buf[i]);
    cs(0);
}
static void rd(int bsb, unsigned a, unsigned char*buf, unsigned n){
    cs(1);
    spi((a>>8)&0xFF); spi(a&0xFF); spi((bsb<<3)|0);
    for(unsigned i=0;i<n;i++) buf[i]=spi(0xFF);
    cs(0);
}
```

Das Kontrollbyte wird aus drei Feldern zusammengesetzt:

| Feld | Bits | Wert hier | Bedeutung |
|---|---|---|---|
| BSB | `[7:3]` | `bsb<<3` | Block Select (welcher Speicherblock) |
| RW | `[2]` | `1<<2` beim Schreiben, `0` beim Lesen | Lese-/Schreibrichtung |
| OM | `[1:0]` | `0` | Variable Data Length Mode (Adresse zählt auto-inkrementell) |

💡 Beim Lesen schiebt `spi(0xFF)` ein **Dummy-Byte** hinaus, nur um die acht Takte
zu erzeugen – das Nutzbyte kommt gleichzeitig über MISO zurück. Beim Schreiben
schickt die Schleife die echten Datenbytes. Beides sind N-Byte-Rahmen in **einem**
CS-Fenster: Dank OM=00 genügt eine Adresse am Anfang, der W5500 zählt intern hoch.

Die vier Block-Select-Werte sind symbolisch benannt:

```c
#define BSB_COMMON 0   /* Common-Register         */
#define BSB_S0_REG 1   /* Socket-0-Register       */
#define BSB_S0_TX  2   /* Socket-0-TX-Puffer      */
#define BSB_S0_RX  3   /* Socket-0-RX-Puffer      */
```

## K9.6 Bequeme Zugriffe: `wr8` / `rd8` / `wr16` / `rd16`

Auf `wr`/`rd` setzen vier Komfort-Helfer auf, die typische 1- und 2-Byte-Register
bedienen:

```c
static void wr8(int bsb, unsigned a, unsigned char v){ wr(bsb,a,&v,1); }
static unsigned char rd8(int bsb, unsigned a){ unsigned char v; rd(bsb,a,&v,1); return v; }
static unsigned rd16(int bsb, unsigned a){ unsigned char b[2]; rd(bsb,a,b,2); return (b[0]<<8)|b[1]; }
static void wr16(int bsb, unsigned a, unsigned v){ unsigned char b[2]={(unsigned char)(v>>8),(unsigned char)v}; wr(bsb,a,b,2); }
```

⚠️ `rd16`/`wr16` übertragen **High-Byte zuerst** (`b[0]<<8`, `v>>8`) – das ist die
Big-Endian-Reihenfolge, in der der W5500 seine 16-Bit-Register (Port, Zeiger)
erwartet. Das ist dieselbe Netzwerk-Byte-Reihenfolge wie bei `htons()` (E5.9); wer
hier High/Low vertauscht, bekommt z. B. Port `80` als Port `20480`.

Die relevanten Register-Offsets stehen als `#define` im Code – ausschließlich reale
W5500-Adressen:

```c
/* Common-Register */
#define VERSIONR 0x0039u        /* meldet fest 0x04                */
#define GAR  0x0001u            /* Gateway-Adresse                 */
#define SUBR 0x0005u            /* Subnetzmaske                    */
#define SHAR 0x0009u            /* eigene MAC-Adresse              */
#define SIPR 0x000Fu            /* eigene IP-Adresse               */
/* Socket-0-Register */
#define Sn_MR 0x0000u           /* Modus (0x01 = TCP)              */
#define Sn_CR 0x0001u           /* Kommando                        */
#define Sn_SR 0x0003u           /* Status                          */
#define Sn_PORT 0x0004u         /* Lausch-/Quellport               */
#define Sn_RX_RSR 0x0026u       /* empfangene Bytezahl             */
#define Sn_RX_RD  0x0028u       /* RX-Lesezeiger                   */
#define Sn_TX_WR  0x0024u       /* TX-Schreibzeiger                */
```

## K9.7 Der Server-Ablauf in `main()`

`main()` ist der komplette Webserver: Chip prüfen, Netz konfigurieren, Socket
öffnen, lauschen, Verbindung abwarten, Anfrage lesen, Antwort senden, schließen.
Als Zustandsmaschine – direkt aus den Code-Schritten abgelesen:

```mermaid
stateDiagram-v2
    [*] --> Pruefen
    Pruefen --> Konfig: rd8(VERSIONR)==0x04
    Pruefen --> Fehler: sonst '$' + Endlosschleife
    Konfig --> Oeffnen: SHAR/GAR/SUBR/SIPR geschrieben
    Oeffnen --> Lauschen: Sn_MR=TCP, Sn_PORT=80, Sn_CR=OPEN -> Sn_SR==INIT
    Lauschen --> Warten: Sn_CR=LISTEN -> Sn_SR==LISTEN
    Warten --> Lesen: Sn_SR==ESTABLISHED
    Lesen --> Senden: RX_RSR Byte gelesen, Sn_CR=RECV
    Senden --> Schliessen: build_response in TX, Sn_TX_WR+=n, Sn_CR=SEND
    Schliessen --> [*]: Sn_CR=DISCON, '$'
```

Schritt 1 – **Chip erkennen**. `VERSIONR` meldet beim echten W5500 fest `0x04`;
stimmt das nicht, ist die Verdrahtung falsch:

```c
unsigned char ver = rd8(BSB_COMMON, VERSIONR);
ps("W5500 VERSIONR = 0x"); pd(ver); pc('\n');
if (ver != 0x04){ ps("W5500 nicht erkannt!\n"); pc('$'); for(;;){} }
```

Schritt 2 – **Netz konfigurieren**. Vier Block-Schreibzugriffe setzen MAC, Gateway,
Maske und eigene IP. Dass das mit demselben `wr()` wie alles andere geht, zeigt die
Eleganz des Variable-Length-Modus (6 bzw. 4 Bytes in einem Rahmen):

```c
{ unsigned char mac[6]={0x00,0x08,0xDC,0x01,0x02,0x03}; wr(BSB_COMMON, SHAR, mac, 6); }
{ unsigned char gw[4] ={192,168,1,1};   wr(BSB_COMMON, GAR,  gw, 4); }
{ unsigned char sn[4] ={255,255,255,0}; wr(BSB_COMMON, SUBR, sn, 4); }
{ unsigned char ip[4] ={192,168,1,50};  wr(BSB_COMMON, SIPR, ip, 4); }
```

Schritt 3 – **Socket öffnen und lauschen**. Hier erscheinen die TCP-Zustände aus
E5.4 als Polling-Schleifen:

```c
wr8 (BSB_S0_REG, Sn_MR, 0x01);        /* TCP */
wr16(BSB_S0_REG, Sn_PORT, 80);
wr8 (BSB_S0_REG, Sn_CR, CR_OPEN);
while (rd8(BSB_S0_REG, Sn_SR) != SR_INIT){}
wr8 (BSB_S0_REG, Sn_CR, CR_LISTEN);
while (rd8(BSB_S0_REG, Sn_SR) != SR_LISTEN){}
ps("Socket 0 lauscht auf Port 80 ... warte auf Verbindung.\n");

/* auf Verbindung warten */
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}
ps("Verbindung hergestellt!\n");
```

💡 `Sn_CR = OPEN` ist das `socket()`+`bind()`, `LISTEN` das `listen()`, und das
Pollen auf `SR_ESTAB` (`0x17`) ist das `accept()` aus E5.3 – nur dass hier kein
Kernel blockiert, sondern die CPU busy-wartet. Die Statuskonstanten sind wieder
die realen W5500-Codes: `SR_INIT=0x13`, `SR_LISTEN=0x14`, `SR_ESTAB=0x17`.

## K9.8 Puffer-Zeiger-Arithmetik – die klassische Falle

Jetzt kommt der Teil, an dem die meisten W5500-Treiber zuerst scheitern (E4.11,
E5.9). Beim **Empfangen** fragt man, wie viele Bytes da sind (`Sn_RX_RSR`), liest ab
dem aktuellen Lesezeiger (`Sn_RX_RD`), erhöht diesen um die gelesene Länge und
quittiert mit `RECV`:

```c
unsigned rsr = rd16(BSB_S0_REG, Sn_RX_RSR);
if (rsr){
    if (rsr > sizeof(reqbuf)) rsr = sizeof(reqbuf);
    unsigned rd_ptr = rd16(BSB_S0_REG, Sn_RX_RD);
    rd(BSB_S0_RX, rd_ptr, reqbuf, rsr);           /* aus RX-Puffer-Block lesen */
    wr16(BSB_S0_REG, Sn_RX_RD, rd_ptr + rsr);     /* Lesezeiger vorrücken       */
    wr8 (BSB_S0_REG, Sn_CR, CR_RECV);             /* dem W5500 bestätigen       */
    ps("--- HTTP-Anfrage ("); pd(rsr); ps(" Byte) ---\n");
    for (unsigned i=0;i<rsr;i++) pc(reqbuf[i]);
    ps("--- Ende Anfrage ---\n");
}
```

Beim **Senden** ist es spiegelbildlich: Schreibzeiger `Sn_TX_WR` lesen, Daten ab
dort in den TX-Puffer-Block schreiben, Zeiger um die Länge erhöhen, `SEND` auslösen:

```c
unsigned n = build_response();
unsigned tx_wr = rd16(BSB_S0_REG, Sn_TX_WR);
wr(BSB_S0_TX, tx_wr, resp, n);                    /* in TX-Puffer-Block         */
wr16(BSB_S0_REG, Sn_TX_WR, tx_wr + n);            /* Schreibzeiger vorrücken    */
wr8 (BSB_S0_REG, Sn_CR, CR_SEND);
```

⚠️ **Die Falle:** Es sind **drei** Dinge nötig, nicht eins. (1) Die Daten in den
richtigen Block (`BSB_S0_TX` bzw. `BSB_S0_RX`, *nicht* in die Socket-Register!).
(2) Den Zeiger (`Sn_TX_WR` / `Sn_RX_RD`) um die Länge weitersetzen – vergisst man
das, überträgt der W5500 nichts bzw. liest dieselben Bytes endlos erneut.
(3) Das Kommando (`SEND` / `RECV`), das dem W5500 sagt „jetzt ausführen". Wer eins
davon weglässt, bekommt eine Verbindung, die steht, aber stumm bleibt. Beachte auch
die Längenbegrenzung `if (rsr > sizeof(reqbuf)) rsr = sizeof(reqbuf);` – ein
Überlauf des `reqbuf[600]` würde sonst benachbarten Speicher zerschießen.

Schritt zum Schluss – **schließen**:

```c
wr8 (BSB_S0_REG, Sn_CR, CR_DISCON);
ps("Verbindung geschlossen. FERTIG.\n");
pc('$');
```

## K9.9 `build_response()`: HTTP mit korrekter Content-Length

Die HTTP-Antwort wird byteweise aufgebaut. Der Clou ist die **selbst berechnete**
`Content-Length` – sie muss exakt der Rumpflänge entsprechen, sonst wartet der
Browser auf fehlende Bytes oder schneidet ab:

```c
unsigned char resp[768];
static unsigned build_response(void){
    unsigned n=0; const char*p;
    unsigned blen=0; while(BODY[blen]) blen++;        /* Rumpflänge zählen       */
    p="HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: ";
    while(*p) resp[n++]=*p++;                         /* Statuszeile + Header    */
    { char b[10]; int c=0; unsigned v=blen; if(!v) b[c++]='0';
      while(v){b[c++]='0'+v%10u; v/=10u;} while(c) resp[n++]=b[--c]; }  /* blen als Dezimal */
    resp[n++]='\r'; resp[n++]='\n'; resp[n++]='\r'; resp[n++]='\n';     /* Leerzeile */
    for(unsigned i=0;i<blen;i++) resp[n++]=BODY[i];   /* Rumpf anhängen          */
    return n;                                         /* Gesamtlänge für SEND    */
}
```

💡 `blen` wird zuerst durch Abzählen der nullterminierten `BODY[]`-Konstante
ermittelt, dann als Dezimalzahl in den Header geschrieben (das kleine
Ziffern-Umdreh-Idiom kennen wir schon von `pd()`). Die vier Bytes
`\r\n\r\n` sind die **Leerzeile**, die Header und Rumpf trennt (E4.8). Der
Rückgabewert `n` ist die exakte Gesamtlänge, die `main()` an `Sn_TX_WR` weiterreicht
– deshalb stimmt am Ende die Byte-Zahl im Testlauf (301 Byte, K9.13).

## K9.10 `w5500_model.v`: das SPI-Frame-Protokoll dekodieren

Ohne echtes Modul testen wir gegen ein **Verhaltensmodell**. Es muss das
SPI-Rahmenformat spiegelverkehrt zur Firmware verstehen. Zuerst der Speicher und
die Startwerte:

```verilog
    reg [7:0] creg [0:63];     // Common-Register (0x00..0x3F)
    reg [7:0] s0reg[0:63];     // Socket-0-Register
    reg [7:0] txmem[0:2047];   // TX-Puffer Socket 0
    reg [7:0] rxmem[0:2047];   // RX-Puffer Socket 0
    ...
    creg[8'h39] = 8'h04;                 // VERSIONR: W5500 meldet 0x04
    s0reg[8'h03] = SR_CLOSED;            // Sn_SR
    s0reg[8'h20] = 8'h08; s0reg[8'h21]=8'h00; // Sn_TX_FSR = 2048 frei
```

💡 `creg[0x39]=0x04` ist der Wert, den die Firmware in K9.7 als Erkennungstest
liest. In `rxmem[]` liegt eine fest eingebettete HTTP-Anfrage
`"GET / HTTP/1.1\r\nHost: w5500\r\n\r\n"` (31 Bytes, `REQLEN=31`), die der Server
später aus dem RX-Puffer holt.

Der Frame-Decoder läuft über einen Byte-Index `fb` (Frame-Byte). Die SPI-Engine
ruft bei jedem vollständigen Byte `byte_done()` auf, und dort steckt die eigentliche
Protokolllogik:

```verilog
    reg [2:0]  fb=0;            // 0,1=Adresse, 2=Kontrolle, >=3 Daten
    reg [15:0] fraddr=0;        // laufende Adresse (auto-inkrement)
    reg [4:0]  bsb=0;           // Block-Select
    reg        rw=0;            // 1=Schreiben
```

```verilog
    task byte_done(input [7:0] rb); begin
        out_sh <= 8'hFF;
        case (fb)
        3'd0: begin fraddr[15:8] <= rb; fb<=3'd1; end     // 1. Adressbyte (High)
        3'd1: begin fraddr[7:0]  <= rb; fb<=3'd2; end     // 2. Adressbyte (Low)
        3'd2: begin                                       // Kontrollbyte
            bsb <= rb[7:3]; rw <= rb[2]; fb<=3'd3;
            if (!rb[2]) begin
                out_sh <= rd_mem(rb[7:3], fraddr);        // Lesen: erstes Datenbyte vorladen
                if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
            end
        end
        default: begin                                    // Datenphase
            if (rw) begin                                 // Schreiben
                case (bsb)
                5'h00: creg[fraddr[5:0]]  <= rb;
                5'h01: begin s0reg[fraddr[5:0]] <= rb;
                             if (fraddr[5:0]==6'h01) cmd_req <= rb; end  // Sn_CR geschrieben
                5'h02: txmem[fraddr[10:0]] <= rb;
                5'h03: rxmem[fraddr[10:0]] <= rb;
                default: ;
                endcase
                fraddr <= fraddr + 16'd1;
            end else begin                                // Lesen: nächstes Byte vorladen
                out_sh <= rd_mem(bsb, fraddr + 16'd1);
                fraddr <= fraddr + 16'd1;
            end
        end
        endcase
    end endtask
```

📐 Man sieht die drei Rahmenphasen aus K9.5 wieder, nur aus Empfängersicht:
`fb=0,1` sammeln die Adresse in `fraddr`, `fb=2` zerlegt das Kontrollbyte in `bsb`
(`rb[7:3]`) und `rw` (`rb[2]`), ab `fb=3` kommt die Datenphase. Das
**Auto-Inkrement** ist das `fraddr <= fraddr + 1` in jeder Datenphase – damit
spiegelt das Modell den Variable-Length-Modus. Beim Schreiben auf
`Sn_CR` (Socket-Register-Offset `0x01`) merkt sich das Modell das Kommando in
`cmd_req`, das die FSM dann ausführt.

## K9.11 Die Socket-FSM: OPEN → LISTEN → ESTABLISHED → SEND

Unabhängig vom SPI-Takt läuft eine kleine Zustandsmaschine, die die Kommandos
umsetzt und die simulierte Verbindung herstellt:

```verilog
    if (cmd_req != 8'h00) begin
        case (cmd_req)
        CR_OPEN:   s0reg[8'h03] <= SR_INIT;
        CR_LISTEN: s0reg[8'h03] <= SR_LISTEN;   // Verbindung erst, wenn Host LISTEN gelesen hat
        CR_RECV:   begin s0reg[8'h26]<=8'h00; s0reg[8'h27]<=8'h00; end  // RX_RSR=0
        CR_DISCON, CR_CLOSE: begin s0reg[8'h03] <= SR_CLOSED; connected<=0; connecting<=0; end
        CR_SEND:   send_capture;
        default: ;
        endcase
        s0reg[8'h01] <= 8'h00;   // Sn_CR nach Ausführung löschen
        cmd_req <= 8'h00;
    end
```

💡 Jedes Kommando setzt den Status `Sn_SR`, wie es der echte Chip täte: `OPEN` →
`INIT`, `LISTEN` → `LISTEN`, `DISCON`/`CLOSE` → `CLOSED`. `RECV` setzt `Sn_RX_RSR`
auf 0 (Daten abgeholt), `SEND` ruft `send_capture` auf. Danach wird `Sn_CR`
genullt – auch das ist reales W5500-Verhalten (das Kommandoregister löscht sich
selbst).

Der `SEND`-Capture gibt aus, was die Firmware in den TX-Puffer geschrieben hat –
genau zwischen Lese- und Schreibzeiger:

```verilog
    task send_capture; reg [15:0] wr, rd; integer i; begin
        rd = {s0reg[8'h22], s0reg[8'h23]};        // Sn_TX_RD
        wr = {s0reg[8'h24], s0reg[8'h25]};        // Sn_TX_WR
        $write("\n[W5500 TX %0d Byte]\n", wr - rd);
        for (i=rd; i<wr; i=i+1) $write("%c", txmem[i[10:0]]);
        $write("\n[/W5500 TX]\n");
        s0reg[8'h22] <= s0reg[8'h24]; s0reg[8'h23] <= s0reg[8'h25]; // TX_RD = TX_WR
    end endtask
```

Die Zeiger-Arithmetik aus K9.8 schließt sich hier: Der Server hat `Sn_TX_WR` um `n`
erhöht; das Modell liest genau `wr - rd` Bytes aus `txmem` und gibt sie als Text aus
(so erscheint die HTTP-Antwort auf der Simulationskonsole). Am Ende wird `TX_RD` auf
`TX_WR` nachgezogen – der Puffer gilt als geleert.

## K9.12 ⚠️ Das Lehrstück: Warteschleifen auf flüchtige Zustände

Beim ersten Bau trat ein subtiler Fehler auf, der es wert ist, ehrlich erzählt zu
werden. Die naive erste Version des Modells schaltete **sofort** nach `CR_LISTEN`
auf `ESTABLISHED`. Die Firmware hat aber zwei getrennte Warteschleifen:

```c
while (rd8(BSB_S0_REG, Sn_SR) != SR_LISTEN){}   /* (A) auf LISTEN warten */
...
while (rd8(BSB_S0_REG, Sn_SR) != SR_ESTAB){}    /* (B) auf Verbindung    */
```

Ein einzelner `rd8` dauert über die SPI-Engine rund **256 Takte**. Sprang der Status
zwischen (A) und (B) direkt von `LISTEN` auf `ESTAB`, konnte die Schleife (A) den
`LISTEN`-Zustand komplett **verpassen** und hing für immer – sie sah nur noch
`ESTAB`, aber nie das erwartete `LISTEN`.

```mermaid
sequenceDiagram
    participant FW as Firmware (pollt Sn_SR)
    participant M as w5500_model
    Note over M: Fix: Verbindung erst nach gelesenem LISTEN
    FW->>M: Sn_CR = LISTEN
    M-->>M: Sn_SR = LISTEN
    FW->>M: rd8(Sn_SR) == LISTEN  -> arm_connect
    Note over M: jetzt Zähler conn_cnt starten
    M-->>M: nach ~40 Takten: Sn_SR = ESTABLISHED
    FW->>M: rd8(Sn_SR) == ESTAB   -> weiter
```

Der Fix steht in der Dekodierung (K9.10): Erst **wenn der Host `Sn_SR` im
LISTEN-Zustand gelesen hat**, wird die Verbindung „scharf gemacht":

```verilog
// in byte_done, Kontrollbyte-Phase, beim Lesen:
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN) arm_connect <= 1'b1;
```

```verilog
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
if (connecting && !connected) begin
    if (conn_cnt < 40) conn_cnt <= conn_cnt + 1;
    else begin
        connected<=1; connecting<=0;
        s0reg[8'h03] <= SR_ESTAB;                            // Verbindung hergestellt
        s0reg[8'h26] <= 8'h00; s0reg[8'h27] <= REQLEN[7:0];  // Sn_RX_RSR = REQLEN
        s0reg[8'h28] <= 8'h00; s0reg[8'h29] <= 8'h00;        // Sn_RX_RD = 0
        s0reg[8'h2A] <= 8'h00; s0reg[8'h2B] <= REQLEN[7:0];  // Sn_RX_WR
    end
end
```

Die Bedingung prüft gezielt: Block 1 (Socket-Register), Adresse `0x0003` (`Sn_SR`),
Status aktuell `LISTEN`. Trifft das zu, setzt `arm_connect` die Verzögerungs-FSM in
Gang; nach ~40 Takten springt `Sn_SR` auf `ESTABLISHED` und `Sn_RX_RSR` auf `REQLEN`
(die 31 Bytes der eingebetteten Anfrage).

💡 **Lehrstück:** Eine Verbindung ist ein **externes** Ereignis – sie darf nicht
früher eintreten, als der Server sie überhaupt wahrnehmen kann. Allgemeiner gilt:
Warteschleifen, die auf einen **flüchtigen** Zwischenzustand prüfen (`== LISTEN`),
sind heikel, wenn der Zustand schneller weiterspringt als ein Lesezyklus dauert.
Robuster ist „**Ziel erreicht oder schon weiter**" (z. B. `>= LISTEN`) plus ein
Abbruchzähler gegen Endlosschleifen (E5.9). Der hier gewählte Fix macht das Modell
zusätzlich *realistischer*, weil er die Verbindung an eine echte Host-Aktion koppelt.

## K9.13 In Simulation verifiziert

Der Testlauf `sim_web.sh` bindet `eth_mac.v`, `w5500_model.v` und `web_demo` als
Firmware zusammen und durchläuft den ganzen Server:

```
W5500 VERSIONR = 0x4
Socket 0 lauscht auf Port 80 ... warte auf Verbindung.
Verbindung hergestellt!
--- HTTP-Anfrage (31 Byte) ---  GET / HTTP/1.1  Host: w5500
[W5500 TX 301 Byte]
HTTP/1.1 200 OK ... <html>...Hallo vom eigenen RISC-V!...</html>
HTTP-Antwort gesendet (301 Byte).  Verbindung geschlossen. FERTIG.
```

Damit ist die ganze Kette nachgewiesen: `VERSIONR == 0x04` (Chip erkannt), Socket
in `LISTEN`, simulierte Verbindung (`ESTABLISHED`), die **GET-Anfrage gelesen**
(31 Byte), die HTTP-Antwort gesendet (**301 Byte**, Content-Length passt) und die
Verbindung sauber geschlossen.

## K9.14 Zusammenfassung

- `eth_mac.v`: ein schlanker **SPI-Master** mit drei Registern (`DATA`/`CS`/`STAT`);
  die Byte-Engine tastet MISO auf der steigenden, treibt MOSI auf der fallenden
  Flanke.
- `web_demo.c`: `wr()`/`rd()` setzen das **Rahmenformat** (2 Adressbytes +
  Kontrollbyte `BSB<<3|RW<<2|OM` + Daten) um; `main()` ist ein vollständiger
  HTTP-Server durch Pollen der Socket-Zustände.
- **Puffer-Zeiger** (`Sn_TX_WR`/`Sn_RX_RSR`/`Sn_RX_RD`) sind die häufigste
  Fehlerquelle – Daten in den richtigen Block, Zeiger vorrücken, Kommando auslösen.
- `w5500_model.v`: dekodiert dieselben Frames rückwärts und stellt eine simulierte
  Verbindung her; die `arm_connect`-Lösung zeigt, warum man nicht auf flüchtige
  Zustände busy-warten sollte.
- Alles in Simulation **verifiziert** (`sim_web.sh`): HTTP-200, 301 Byte gesendet.

---

*Theorie dazu: [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md) und
[E5 – Socket-Programmierung](E5-socket-programmierung.md). Zurück zum
[Inhaltsverzeichnis](00-index.md).*
