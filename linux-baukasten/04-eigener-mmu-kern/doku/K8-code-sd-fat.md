# K8 – SD-Karte & FAT-Mount im Code

In [E3](E3-grafik-tastatur-sd.md) haben wir die SD-Karte als *möglichen*
Massenspeicher eingeordnet. Jetzt machen wir es konkret: Wir gehen den **echten
Code** durch, mit dem der eigene RISC-V eine microSD-Karte initialisiert, einen
512-Byte-Block liest – und darauf ein **FAT12-Dateisystem mountet**, um eine Datei
`HELLO.TXT` zu lesen. Drei Ebenen, von unten nach oben:

| Ebene | Datei | Aufgabe |
|-------|-------|---------|
| Hardware (Core) | `src/cores/sd_spi.v` | SPI-Bittransfer, SD-Init, Block lesen/schreiben |
| Memory-mapped | `sd_mac.v` | Core hinter Register legen (Basis `0x0200_4000`) |
| Firmware | `fat_demo.c` | BPB parsen, Root-Dir durchsuchen, Datei lesen |

## K8.1 Warum SPI-Modus?

Eine SD-Karte kann über ihren nativen **4-Bit-SD-Bus** reden oder über den viel
einfacheren **SPI-Modus** (ein Takt, eine Datenleitung rein, eine raus, ein
Chip-Select). Jede Karte beherrscht SPI – deshalb ist es die pragmatische Wahl für
ein selbstgebautes FPGA-Design: Vier Pins statt eines komplexen Protokolls.

Der Modulkopf von `sd_spi.v` zeigt genau diese vier Leitungen plus den Host-Port
auf den internen Puffer:

```verilog
module sd_spi #(parameter DIV = 34) (
    input  wire        clk,
    input  wire        rst,
    input  wire        init_start,
    input  wire        read_start,
    input  wire        write_start,
    input  wire [31:0] blk,            // Blocknummer (LBA)
    // Host-Zugriff auf den 512-Byte-Puffer (getrennte Lese-/Schreibadresse)
    input  wire        host_we,
    input  wire [8:0]  host_waddr,
    input  wire [7:0]  host_wdata,
    input  wire [8:0]  host_raddr,
    output wire [7:0]  host_rdata,
    // Status
    output reg         busy,
    output reg         ready,          // Karte initialisiert
    output reg         error,
    // SD-SPI-Leitungen
    output reg         sck,
    output reg         mosi,
    input  wire        miso,
    output reg         cs
);
```

📐 **CS (Chip-Select)** ist im SPI-Modus mehr als ein „Baustein aktiv"-Signal: Die
SD-Karte erkennt am `CS=low` *während* der Init, dass sie in den SPI-Modus wechseln
soll. Vor der ersten Kommandobyte-Folge muss die Karte darum mit `CS=high` und
mindestens 74 Takten (≥ 10 Byte `0xFF`) „aufgeweckt" werden.

💡 **Der Taktteiler `DIV`.** Der FPGA läuft mit z. B. 27 MHz, eine frische Karte
verträgt beim Init aber nur ≤ 400 kHz. `DIV` ist die Zahl der Systemtakte pro
SPI-Halbbit – `DIV=34` erzeugt aus 27 MHz grob einen passend langsamen SPI-Takt.
Jedes SPI-Bit kostet also zwei Phasen zu je `DIV` Takten (fallende und steigende
Flanke).

## K8.2 Die Byte-Transfer-Engine

Ganz unten sitzt ein winziger Automat, der **ein Byte** sendet und gleichzeitig
eines empfängt (SPI ist Vollduplex). Angestoßen wird er mit `bstart`, das zu
sendende Byte steht in `bstart_tx`, das empfangene landet in `rxb`, `bdone`
quittiert für einen Takt:

```verilog
always @(posedge clk) begin
    bdone <= 1'b0;
    if (bstart) begin
        shreg <= bstart_tx; mosi <= bstart_tx[7];
        bbit <= 4'd8; bdiv <= DIV[15:0]-16'd1; sck <= 1'b0; brun <= 1'b1;
    end else if (brun) begin
        if (bdiv != 16'd0) bdiv <= bdiv - 16'd1;
        else begin
            bdiv <= DIV[15:0]-16'd1;
            if (!sck) begin
                sck <= 1'b1; shreg <= {shreg[6:0], miso};   // steigende Flanke: abtasten
            end else begin
                sck <= 1'b0;
                if (bbit == 4'd1) begin
                    brun <= 1'b0; bdone <= 1'b1; rxb <= shreg; mosi <= 1'b1;
                end else begin
                    bbit <= bbit - 4'd1; mosi <= shreg[7];
                end
            end
        end
    end
end
```

🔧 Das ist **SPI-Modus 0, MSB zuerst**: Bei der *steigenden* Taktflanke wird `miso`
in das Schieberegister `shreg` geschoben (abtasten), bei der *fallenden* das nächste
Sendebit an `mosi` ausgegeben. Nach 8 Bit (`bbit`-Zähler) ist das Byte komplett,
`rxb` hält das Empfangene, `mosi` geht auf `1` (idle). Dieser Baustein kennt *keine*
SD-Kommandos – er schiebt nur Bytes.

## K8.3 Die Init-Sequenz als Zustandsmaschine

Darüber liegt der **Sequencer**: Er verwandelt `bstart`/`bdone`-Byte-Transfers in
echte SD-Kommandos. Ein SD-Kommando ist immer **6 Byte lang**: Startbit `0`,
Transmit-Bit `1`, 6-Bit-Kommandoindex, 32-Bit-Argument, 7-Bit-CRC + Stopbit `1`.
Genau so setzt die Task `start_cmd` es zusammen:

```verilog
task start_cmd(input [7:0] c, input [31:0] arg, input [7:0] crc, input [5:0] nxt);
    begin
        cmd <= {2'b01, c[5:0], arg, crc};   // Startbit 0, Transmit 1, 6-bit Index
        ci <= 3'd0; retst <= nxt; st <= S_CMD; cs <= 1'b0;
    end
endtask
```

Die Karte wird mit einer festen Kommandofolge in den Betriebszustand gebracht. Die
realen Zustände aus `sd_spi.v` (die `localparam`-Liste `S_I0 … S_IDONE`) ergeben
diese Sequenz:

```mermaid
stateDiagram-v2
    [*] --> S_PWR
    S_PWR --> S_I0: 10x 0xFF bei CS=high
    S_I0 --> S_I8: CMD0 (R1==0x01 Idle)
    S_I0 --> S_ERR: R1 != 0x01
    S_I8 --> S_I55: CMD8 (arg 0x1AA), R7 ueberlesen
    S_I55 --> S_I41: CMD55 (App-Praefix)
    S_I41 --> S_IDONE: ACMD41 (HCS=1, arg 0x4000_0000)
    S_IDONE --> S_I55: R1 != 0x00 (noch busy, erneut)
    S_IDONE --> S_I58: R1 == 0x00 (fertig), CMD58
    S_I58 --> S_RDY2: OCR ueberlesen
    S_RDY2 --> [*]: ready = 1
```

Die einzelnen Schritte im Code, wörtlich:

```verilog
S_I0: if (r1 == 8'h01) start_cmd(8'd8, 32'h000001AA, 8'h87, S_I8);
      else st <= S_ERR;
S_I8: begin skipn <= 4'd4; st <= S_SKIP; retst <= S_I55; end  // 4 Byte R7 überlesen
S_I55: start_cmd(8'd55, 32'd0, 8'hFF, S_I41);
S_I41: start_cmd(8'd41, 32'h40000000, 8'hFF, S_IDONE); // ACMD41, HCS=1
S_IDONE: if (r1 == 8'h00) begin
             start_cmd(8'd58, 32'd0, 8'hFF, S_I58);   // OCR lesen
         end else if (a41to == 24'hFFFFFF) begin st <= S_ERR; end
         else begin a41to <= a41to + 24'd1; start_cmd(8'd55, 32'd0, 8'hFF, S_I41); end
```

Was hier passiert:

| Kommando | Code-Argument | Bedeutung |
|----------|---------------|-----------|
| **CMD0** | `arg=0`, `crc=0x95` | Reset → Idle-State, Antwort `R1=0x01` |
| **CMD8** | `arg=0x000001AA`, `crc=0x87` | Spannungsprüfung (SDv2); 4-Byte-R7 wird überlesen |
| **CMD55** | `arg=0` | Präfix: „nächstes Kommando ist ein App-Kommando" |
| **ACMD41** | `arg=0x40000000` (HCS=1) | Init starten; Bit 30 = „Host versteht Blockadressierung" |
| **CMD58** | `arg=0` | OCR lesen (Kartentyp); 4-Byte-Antwort wird überlesen |

💡 Die hartkodierten CRCs `0x95` (CMD0) und `0x87` (CMD8) sind **echte**
CRC7-Werte – nur diese beiden Kommandos brauchen im SPI-Modus eine gültige CRC,
danach ist die CRC-Prüfung aus und `0xFF` genügt als Dummy.

⚠️ **ACMD41 ist eine Warteschleife.** Die Karte braucht mehrere Millisekunden, um
ihre interne Initialisierung abzuschließen. Solange antwortet sie auf ACMD41 mit
`R1=0x01` (noch busy). Deshalb zählt `S_IDONE` bei `r1 != 0x00` den Timeout `a41to`
hoch und schickt **CMD55+ACMD41 erneut** – bis `R1=0x00` kommt oder `a41to`
überläuft (`S_ERR`).

Vor jedem Kommando wird die Antwort `R1` eingelesen. Die Karte sendet nach dem
Kommando zunächst Füllbytes (`0xFF`), bis ein Byte mit `MSB=0` kommt – das ist `R1`:

```verilog
// --- R1 einlesen (bis MSB=0, sonst Füllbyte) ---
S_R1: if (bdone) begin
    if (!rxb[7]) begin r1 <= rxb; st <= retst; end
    else if (rtry == 4'd9) begin st <= S_ERR; end
    else begin rtry <= rtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end else if (!brun && !bstart && rtry == 4'd0) begin
    bstart <= 1'b1; bstart_tx <= 8'hFF;          // erstes Lesebyte anstoßen
end
```

## K8.4 Einen Block lesen: CMD17

Ist `ready` gesetzt, liest ein `read_start` einen 512-Byte-Block. Der Einstieg in
`S_IDLE` stößt CMD17 mit der Blocknummer `blk` an:

```verilog
end else if (read_start && ready) begin
    busy <= 1'b1; error <= 1'b0; pending_rd <= 1'b1;
    start_cmd(8'd17, blk, 8'hFF, S_RD);
end
```

Der eigentliche Lesevorgang hat drei Zustände. Zuerst `S_RD`: Ist `R1=0x00`
(Kommando akzeptiert), beginnt die Suche nach dem **Daten-Token**:

```verilog
// --- Block lesen ---
S_RD: if (r1 == 8'h00) begin st <= S_RDTOKEN; tokto <= 16'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; end
      else st <= S_ERR;
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; dcount <= 10'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; cbuf_we <= 1'b0; end
    else if (tokto == 16'hFFFF) st <= S_ERR;
    else begin tokto <= tokto + 16'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end
```

📐 Das magische Byte **`0xFE`** ist das *Start-of-Block*-Token. Nach dem Kommando
und dem `R1` sendet die Karte noch eine Weile `0xFF` (interne Zugriffszeit), bis das
`0xFE` kommt – ab da folgen genau 512 Datenbytes. `S_RDTOKEN` pollt mit Timeout
`tokto`, damit eine stumme Karte nicht ewig blockiert.

Danach werden in `S_RDDATA` die 512 Bytes nacheinander eingelesen und über
`cbuf_we`/`cbuf_addr`/`cbuf_din` in den internen Puffer geschrieben:

```verilog
S_RDDATA: if (bdone) begin
    if (dcount < 10'd512) begin
        cbuf_addr <= dcount[8:0]; cbuf_din <= rxb; cbuf_we <= 1'b1;
        dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF;
    end else if (dcount == 10'd512) begin
        cbuf_we <= 1'b0; dcount <= dcount + 10'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; // CRC1
    end else begin
        cbuf_we <= 1'b0; cs <= 1'b1; pending_rd <= 1'b0; st <= S_DONE;              // CRC2 verworfen
    end
end
```

🔧 Jedes Byte landet an `cbuf_addr = dcount` im Puffer. Nach 512 Bytes kommen noch
**2 CRC-Bytes** – die werden gelesen (`dcount == 512`), aber nicht gespeichert und
**verworfen** (die Blockintegrität prüfen wir im SPI-Modus nicht). Dann `cs=high`,
`S_DONE`, `busy` fällt. Der komplette Block liegt jetzt im 512-Byte-Puffer bereit.

Dieser Puffer ist ein schlichtes Block-RAM mit gemultiplextem Schreibport – beim
Blocklesen schreibt der Controller, sonst der Host:

```verilog
reg  [7:0] buffer [0:511];
wire [8:0] w_addr = busy ? cbuf_addr : host_waddr;
wire       w_we   = busy ? cbuf_we   : host_we;
wire [7:0] w_din  = busy ? cbuf_din  : host_wdata;
always @(posedge clk) begin
    if (w_we) buffer[w_addr] <= w_din;
    b_dout <= buffer[cbuf_addr];
end
assign host_rdata = buffer[host_raddr];
```

## K8.5 Einen Block schreiben: CMD24 (kurz)

Das Schreiben spiegelt das Lesen. `write_start` löst CMD24 aus; nach `R1=0x00`
sendet der Controller selbst das Token `0xFE`, dann 512 Pufferbytes, dann
Dummy-CRC, und liest schließlich die **Data-Response** sowie das Busy-Signal:

```verilog
S_WRTOKEN: if (bdone) begin
    bstart <= 1'b1; bstart_tx <= 8'hFE;                     // Daten-Token
    cbuf_addr <= 9'd0; dcount <= 10'd0; st <= S_WRDATA;
end
...
S_WRRESP: if (bdone) begin
    if ((rxb & 8'h1F) == 8'h05) begin st <= S_WRBUSY; ... end  // 0bxxx00101 = akzeptiert
    else if (wrtry == 4'd9) st <= S_ERR;                       // nicht akzeptiert
...
S_WRBUSY: if (bdone) begin
    if (rxb == 8'hFF) begin cs <= 1'b1; pending_wr <= 1'b0; st <= S_DONE; end // Karte fertig
    else begin bstart <= 1'b1; bstart_tx <= 8'hFF; end         // noch busy (MISO=0)
end
```

💡 Nach den Daten zieht die Karte `MISO` auf `0`, solange sie intern in den Flash
schreibt (Programmierzeit). `S_WRBUSY` wartet, bis wieder `0xFF` kommt – erst dann
ist der Block sicher geschrieben. Das Response-Nibble `0x05` (`(rxb & 0x1F)==0x05`)
heißt „Daten akzeptiert".

## K8.6 Memory-mapped: `sd_mac.v`

Die CPU spricht nicht direkt mit der Zustandsmaschine, sondern über **vier
Register** ab Basis `0x0200_4000`. Der Wrapper `sd_mac.v` übersetzt Busadresse ↔
Core-Signale:

| Offset | R/W | Name | Bedeutung |
|--------|-----|------|-----------|
| `0x00` | W | CTRL | Bit0=init, Bit1=read, Bit2=write (startet die Aktion) |
| `0x00` | R | STAT | Bit0=busy, Bit1=ready (Karte init), Bit2=error |
| `0x04` | W | BLK | Blocknummer (LBA, 512-Byte-Blöcke) |
| `0x08` | W | BUFPTR | Pufferzeiger (0..511) setzen |
| `0x0C` | R | BUFDATA | Byte aus dem Lesepuffer (Zeiger danach ++) |
| `0x0C` | W | BUFDATA | Byte in den Schreibpuffer (Zeiger danach ++) |

Der Schreibpfad dekodiert das Offset und erzeugt die Einzel-Takt-Impulse
`init_s`/`read_s`/`write_s`. Clever ist die **Auto-Inkrement-Logik** am
Pufferzeiger `bufptr` – die CPU muss nicht für jedes Byte eine neue Adresse setzen:

```verilog
if (wen) case (off)
    8'h00: begin init_s<=wdata[0]; read_s<=wdata[1]; write_s<=wdata[2];
                 if (wdata[1]||wdata[2]) bufptr<=9'd0; end   // vor Transfer Zeiger auf 0
    8'h04: blk    <= wdata;
    8'h08: bufptr <= wdata[8:0];
    8'h0C: begin host_we<=1'b1; host_waddr<=bufptr; host_wdata<=wdata[7:0];
                 bufptr<=bufptr+9'd1; end                    // Schreibpuffer + ++
    default: ;
endcase
if (rd_bufdata) bufptr <= bufptr + 9'd1;                     // Lesepuffer ++ nach Lesen
```

Der Lesepfad ist rein kombinatorisch – STAT bündelt die drei Statusbits, BUFDATA
reicht das aktuelle Pufferbyte durch:

```verilog
always @* begin
    case (off)
        8'h00: rdata = {29'b0, error, ready, busy};
        8'h0C: rdata = {24'b0, host_rdata};
        default: rdata = 32'd0;
    endcase
end
```

🔧 So löst die CPU einen Lesevorgang aus: **BLK** schreiben → **CTRL=2** (read) →
auf `STAT.busy=0` warten → 512-mal **BUFDATA** lesen. Das Auto-Inkrement macht die
Firmware-Schleife zu einem schlichten `for`-Loop ohne Adressarithmetik.

## K8.7 Die Firmware-Sicht: `fat_demo.c`

Genau diese Registerfolge finden wir in `fat_demo.c` wieder. Die Register sind als
`volatile`-Zeiger definiert, Init und Blocklesen sind zwei knappe Funktionen:

```c
#define SD 0x02004000u
#define SD_CTRL (*(volatile unsigned*)(SD+0x00u))
#define SD_BLK  (*(volatile unsigned*)(SD+0x04u))
#define SD_PTR  (*(volatile unsigned*)(SD+0x08u))
#define SD_BUF  (*(volatile unsigned*)(SD+0x0Cu))

static int sd_init(void){ SD_CTRL=1u; while(SD_CTRL&1u){} return (SD_CTRL&2u)!=0; }
static void sd_read(unsigned blk, unsigned char*buf){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0; for(int i=0;i<512;i++) buf[i]=SD_BUF;
}
```

💡 `sd_init()` schreibt `CTRL=1` (init), wartet auf `busy=0` (`CTRL&1`) und gibt das
`ready`-Bit (`CTRL&2`) zurück. `sd_read()` setzt `BLK`, startet mit `CTRL=2`, wartet,
setzt den Pufferzeiger auf 0 und liest 512 Bytes – Byte für Byte, der Zeiger läuft
dank Hardware-Auto-Inkrement von selbst mit.

## K8.8 FAT12 verstehen: der Boot-Sektor (BPB)

Ein FAT-Dateisystem beginnt im **ersten Sektor** (Block 0) mit dem *BIOS Parameter
Block* (BPB). Dort stehen alle Geometrie-Daten an festen Byte-Offsets. `fat_demo.c`
liest Block 0 und prüft zuerst die **Boot-Signatur** `0x55 0xAA`:

```c
sd_read(0, sec);
if (sec[510]!=0x55 || sec[511]!=0xAA){ ps("Kein Boot-Signatur -> nicht mountbar\n"); ... }
unsigned bps   = u16(sec+11);   // Bytes pro Sektor
unsigned spc   = sec[13];       // Sektoren pro Cluster
unsigned resv  = u16(sec+14);   // reservierte Sektoren (vor der FAT)
unsigned nfat  = sec[16];       // Anzahl FAT-Kopien
unsigned rent  = u16(sec+17);   // Root-Dir-Einträge
unsigned spf   = u16(sec+22);   // Sektoren pro FAT
```

| Feld | Offset | Code | Bedeutung |
|------|--------|------|-----------|
| bps | 11 | `u16(sec+11)` | Bytes pro Sektor (meist 512) |
| spc | 13 | `sec[13]` | Sektoren pro Cluster |
| resv | 14 | `u16(sec+14)` | reservierte Sektoren vor der 1. FAT |
| nfat | 16 | `sec[16]` | Anzahl der FAT-Kopien |
| rootEnt | 17 | `u16(sec+17)` | max. Einträge im Root-Verzeichnis |
| spf | 22 | `u16(sec+22)` | Sektoren je FAT |

📐 Aus diesen Feldern berechnet man die **Lage der drei Bereiche** auf der Karte:
Zuerst die reservierten Sektoren, dann die FAT-Kopien, dann das Root-Verzeichnis,
dann der Datenbereich. Genau diese Arithmetik steht im Code:

```c
unsigned root_sec  = resv + nfat*spf;              // erste Root-Dir-Sektor
unsigned root_secs = (rent*32 + bps-1)/bps;        // Länge des Root-Dirs (aufgerundet)
unsigned data_sec  = root_sec + root_secs;         // erster Datensektor
```

Ein Verzeichniseintrag ist **32 Byte** groß (daher `rent*32`), die Division mit
`+ bps-1` rundet auf volle Sektoren auf.

## K8.9 Der Mount-Ablauf

So hängt alles zusammen – von der rohen Karte bis zum Dateiinhalt:

```mermaid
flowchart TD
    A[sd_init: CTRL=1, warten] --> B{ready?}
    B -- nein --> X[SD-Init FEHLER]
    B -- ja --> C[sd_read Block 0 -> sec]
    C --> D{sec 510/511 == 55 AA?}
    D -- nein --> Y[nicht mountbar]
    D -- ja --> E[BPB parsen: bps,spc,resv,nfat,rent,spf]
    E --> F[root_sec = resv + nfat*spf]
    F --> G[data_sec = root_sec + root_secs]
    G --> H[sd_read root_sec -> dir]
    H --> I[Root-Dir scannen: HELLO.TXT?]
    I -- nicht gefunden --> Z[Datei fehlt]
    I -- gefunden --> J[Cluster + Groesse aus Eintrag]
    J --> K[file_sec = data_sec + clus-2 * spc]
    K --> L[sd_read file_sec -> fbuf]
    L --> M[Inhalt ueber UART ausgeben]
```

## K8.10 Das Root-Verzeichnis durchsuchen

Der Root-Sektor wird gelesen und in 32-Byte-Schritten durchlaufen. Jeder Eintrag
beginnt mit dem **8.3-Namen** (8 Byte Name + 3 Byte Endung, mit Leerzeichen
aufgefüllt – daher `"HELLO   TXT"`):

```c
sd_read(root_sec, dir);
int found=-1;
for (unsigned e=0; e<rent; e++){
    unsigned char*d = dir + e*32;
    if (d[0]==0x00) break;                 // Ende des Verzeichnisses
    if (d[0]==0xE5) continue;              // gelöscht
    if (nmcmp(d, "HELLO   TXT")){ found=e; break; }
}
```

🔧 Zwei Sonderwerte im ersten Namensbyte: `0x00` markiert das **Ende** der
Eintragsliste (dahinter kommt nichts mehr), `0xE5` einen **gelöschten** Eintrag (der
übersprungen wird). Der Namensvergleich `nmcmp` prüft stumpf 11 Bytes.

Aus dem gefundenen Eintrag holt der Code **Startcluster** (Offset 26) und
**Dateigröße** (Offset 28) und rechnet den ersten Datensektor aus:

```c
unsigned char*d = dir + found*32;
unsigned clus = u16(d+26);                      // Startcluster
unsigned size = u32(d+28);                      // Dateigröße in Byte
...
unsigned file_sec = data_sec + (clus-2)*spc;    // Cluster -> Sektor
sd_read(file_sec, fbuf);
for (unsigned i=0;i<size && i<512;i++) pc(fbuf[i]);   // Inhalt ausgeben
```

📐 Warum **`clus-2`**? Die Clusternummern 0 und 1 sind reserviert – der erste
*nutzbare* Datencluster trägt die Nummer 2 und liegt am Anfang des Datenbereichs.
Deshalb `(clus-2)*spc`. Diese Demo liest bewusst nur den ersten Sektor (`HELLO.TXT`
ist klein); eine vollständige Implementierung würde für größere Dateien die
FAT-Kette weiterverfolgen.

## K8.11 ⚠️ Ein Lehrstück: der `cmd_arg`-Bug

Beim ersten Versuch mountete `fat_demo` **nicht** – obwohl Core und Firmware
korrekt aussahen. Der Fehler saß im **Simulationsmodell** `sd_model_multi.v`, das
die Kommandobytes der CPU auswertet. Ein SD-Kommando ist 6 Byte lang:

```
   Byte 0   Byte 1   Byte 2   Byte 3   Byte 4   Byte 5
  [0x40|idx][--------- 32-Bit-Argument (MSB..LSB) ---------][CRC+Stop]
```

Das **Argument** (die Blocknummer bei CMD17) sind also die Bytes **1..4**. Das
Modell setzte es aber falsch zusammen – aus den Bytes 1..3 plus dem **CRC-Byte**:

```verilog
// VORHER (falsch):
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], last};       // 'last' = 6. Byte = CRC!
// NACHHER (richtig):
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};    // Arg = Kommandobyte 1..4 (nicht die CRC!)
```

Die Folge war tückisch: Bei `blk=0` sind die Argumentbytes alle `0x00`, das
CRC-Dummy-Byte aber `0xFF`. Das Modell las damit `cmd_arg = 0x000000FF = 255` – also
**Block 255**, der außerhalb des geladenen Karten-Images lag → ein leerer Sektor →
keine Boot-Signatur → „nicht mountbar". Der Code war scheinbar richtig, nur *ein
Byte verrutscht*.

💡 **Die Lehre:** Ein Off-by-one über die Kommandostruktur zeigt sich erst beim
Zusammenspiel aller Ebenen. Deshalb lohnt der durchgehende Simulationstest
(`sim_fat.sh`), der genau diesen Pfad – Init, Block 0 lesen, BPB prüfen, Datei
finden – bis zum `$`-Endezeichen durchspielt.

## K8.12 Verifikation & Hardware-Hinweise

In der Simulation ist der FAT-Mount **verifiziert**: `sim_fat.sh` lädt ein
FAT12-Image in das Modell `sd_model_multi.v`, und die Firmware meldet sauber
Boot-Signatur `55AA`, geparsten BPB, gefundene `HELLO.TXT` und den Dateiinhalt.

```bash
./sim_fat.sh      # erwartet: MOUNT OK ... GEMOUNTET + DATEI GELESEN.
```

⚠️ **Auf echter Hardware** gilt zusätzlich:
- Es muss **eine Karte eingelegt** sein – ohne Karte bleibt `MISO` offen; der
  empfohlene **Pull-Up an MISO** (siehe Modulkopf-Kommentar) hält die Leitung sauber
  auf `1`.
- Die Karte muss ein **FAT12**-Dateisystem mit einer Datei `HELLO.TXT` im Root
  tragen (FAT16/FAT32 würde eine andere BPB-Auswertung brauchen).
- Beim ersten Takt muss `CS=high` sein und die Karte mit ≥ 10 Byte `0xFF`
  aufgeweckt werden – das erledigt `S_PWR` automatisch.

## K8.13 Zusammenfassung

- **`sd_spi.v`** spricht die Karte im SPI-Modus an: eine Byte-Engine (Modus 0, MSB
  zuerst), darüber ein Sequencer mit der Init-Folge **CMD0 → CMD8 → ACMD41 →
  CMD58** und den Blockoperationen **CMD17** (lesen, Token `0xFE`, 512 Byte, CRC
  verworfen) und **CMD24** (schreiben).
- **`sd_mac.v`** legt den Core hinter vier Register ab `0x0200_4000` (CTRL/STAT,
  BLK, BUFPTR, BUFDATA) mit Auto-Inkrement am Pufferzeiger.
- **`fat_demo.c`** mountet FAT12: BPB parsen, `root_sec`/`data_sec` berechnen,
  Root-Dir nach dem 8.3-Namen durchsuchen, über `(clus-2)*spc` zum Datensektor und
  die Datei lesen.
- Der behobene **`cmd_arg`-Bug** (Argument = Kommandobytes 1..4, nicht das CRC-Byte)
  ist ein Musterbeispiel dafür, warum man die Kette end-to-end simuliert.

## K8.14 Vertiefung: FAT32 – das echte Boot-Dateisystem

Die bisherige Demo `fat_demo.c` mountet **FAT12** auf einer kleinen Karte. Die
eigentliche Linux-Boot-Firmware **`boot_sd.c`** und das Listing-Werkzeug
**`fat32_demo.c`** arbeiten dagegen mit **FAT32** – dem Dateisystem, das jede
handelsübliche microSD-Karte (ab ~4 GB) ab Werk trägt. `boot_sd.c` liest damit das
Kernel-Image (`IMAGE`) nach `0x8000_0000` und den Device-Tree (`BOARD.DTB`) nach
`0x807F_0000`, jeweils **über die FAT32-Clusterketten** – das ist im Projekt
**verifiziert**.

FAT32 ist im Kern dieselbe Idee wie FAT12, unterscheidet sich aber in drei Punkten:

| Thema | FAT12 (`fat_demo.c`) | FAT32 (`boot_sd.c`, `fat32_demo.c`) |
|-------|----------------------|-------------------------------------|
| FAT-Eintrag | 12 Bit (gepackt, krumm) | **32 Bit** (glatt, 4 Byte je Cluster) |
| Root-Verzeichnis | **fester Bereich** nach der FAT (`rent` Einträge) | ganz normaler **Cluster** (`rootclus`, meist 2) |
| Kartenanfang | oft gleich der BPB | meist **MBR-Partitionstabelle** davor |
| Kettenende-Marke | `0xFFF` | `0x0FFFFFFF` (nur die unteren 28 Bit zählen) |

💡 FAT32-Clustereinträge sind zwar 4 Byte groß, aber **nur die unteren 28 Bit**
sind die Clusternummer – die oberen 4 Bit sind reserviert. Darum maskiert der Code
jeden gelesenen Eintrag mit `& 0x0FFFFFFF`.

## K8.15 Das Gesamtlayout einer FAT32-Karte

Von ganz vorn (LBA 0) bis zum Dateiinhalt liegen die Bereiche in dieser Reihenfolge
auf der Karte. Die Spalte „erster Sektor" zeigt, wie `boot_sd.c` die Lage berechnet:

| # | Bereich | Länge | erster Sektor (LBA) |
|---|---------|-------|---------------------|
| 0 | **MBR** (Master Boot Record) | 1 Sektor | `0` |
| 1 | (Lücke bis zur Partition) | bis `part_start` | — |
| 2 | **Reservierte Sektoren** (inkl. VBR/BPB + FSInfo) | `rsvd` | `part_start` |
| 3 | **FAT #1** | `fatsz` Sektoren | `part_start + rsvd` = `fat_start` |
| 4 | **FAT #2** (Kopie) | `fatsz` Sektoren | `fat_start + fatsz` |
| 5 | **Datenbereich** (Cluster ab Nr. 2) | Rest | `part_start + rsvd + nfat*fatsz` = `data_start` |

```
   LBA 0        part_start                    fat_start           data_start
   │            │                             │                   │
   ▼            ▼                             ▼                   ▼
   ┌────┬──────┬──────────────┬──────────────┬──────────────┬─────────────────┐
   │MBR │ Lücke│ reserviert   │   FAT #1     │   FAT #2     │  Datenbereich   │
   │    │      │ (VBR/BPB,    │ (Clusterkar- │ (Spiegel)    │  Cluster 2,3,4…  │
   │    │      │  FSInfo)     │  te, 4B/Clus)│              │  = Root + Dateien│
   └────┴──────┴──────────────┴──────────────┴──────────────┴─────────────────┘
```

Genau diese zwei Zeilen Arithmetik stehen in `fat_mount()`:

```c
fat_start  = part_start + rsvd;              // erste FAT: hinter den reservierten Sektoren
data_start = part_start + rsvd + nfat*fatsz; // Datenbereich: hinter ALLEN FAT-Kopien
```

📐 Alle folgenden Rechnungen (Cluster → Sektor, FAT-Eintrag → Sektor) stützen sich
nur auf diese zwei Startadressen plus `spc` (Sektoren je Cluster) und `bps` (Bytes
je Sektor, immer 512). Mehr braucht ein FAT32-Leser nicht.

## K8.16 Der MBR und die Partitionstabelle

Eine formatierte SD-Karte beginnt fast immer mit einem **Master Boot Record** in
Sektor 0. Interessant sind daran nur zwei Dinge: die **Boot-Signatur** `0x55 0xAA`
an Offset 510/511 und die **Partitionstabelle** ab Offset **446 (`0x1BE`)**. Dort
stehen **vier Einträge zu je 16 Byte**:

| Offset im Eintrag | Länge | Feld | Bedeutung |
|-------------------|-------|------|-----------|
| `+0x00` | 1 | Boot-Flag | `0x80` = aktiv/bootbar, sonst `0x00` |
| `+0x01` | 3 | CHS-Start | veraltete Zylinder/Kopf/Sektor-Adresse (ignoriert) |
| `+0x04` | 1 | **Partitionstyp** | `0x0B`/**`0x0C` = FAT32** (`0x0C` = FAT32 mit LBA), `0x0E` = FAT16 LBA |
| `+0x05` | 3 | CHS-Ende | (ignoriert) |
| `+0x08` | 4 | **Start-LBA** | erster Sektor der Partition (hier `part_start`) |
| `+0x0C` | 4 | Sektorenzahl | Größe der Partition in Sektoren |

Der Code unterscheidet zuerst: Ist Sektor 0 schon ein **Volume Boot Record** (dann
beginnt er mit der Sprunganweisung `0xEB` oder `0xE9`), oder ein **MBR** (dann holen
wir die Start-LBA aus Partitionseintrag 0 und lesen *dort* den VBR)? So steht es in
`fat_mount()`:

```c
sd_read(0, sec);
unsigned part_start;
if(sec[0]==0xEBu || sec[0]==0xE9u)                 // Sektor 0 ist selbst schon der VBR
    part_start = 0;
else if(sec[510]==0x55u && sec[511]==0xAAu){       // MBR mit gültiger Signatur
    part_start = u32(sec + 446 + 8);               // Start-LBA aus Partition 0 (446 + Offset 8)
    sd_read(part_start, sec);                      // echten VBR der Partition nachladen
}
else { ps("kein Dateisystem\n"); return 0; }
if(!(sec[510]==0x55u && sec[511]==0xAAu)){ ps("VBR ohne 55AA\n"); return 0; }  // auch der VBR trägt 55AA
```

🔧 `sec + 446 + 8` ist exakt „Partitionseintrag 0, Feld Start-LBA". `fat32_demo.c`
schreibt dieselbe Adresse ausführlicher als `sec+0x1BE` und liest zusätzlich den
Partitionstyp `p0[4]` aus – praktisch, um `0x0C` (FAT32 LBA) zu bestätigen:

```c
unsigned char *p0 = sec + 0x1BE;      // 0x1BE == 446: Partitionstabelleneintrag 0
ps("Part0 Typ="); ph(p0[4]);          // 0x0C = FAT32 LBA
part_start = u32(p0 + 8);             // Start-LBA (Feld +0x08)
sd_read(part_start, sec);             // VBR dort nachladen
```

## K8.17 Der FAT32-BPB im Detail

Der **Volume Boot Record** (VBR, erster Sektor der Partition) trägt den *BIOS
Parameter Block*. FAT32 nutzt dieselben ersten Felder wie FAT12/16 und hängt eigene
32-Bit-Felder hinten an. Die vom Projekt-Code gelesenen Felder:

| Feld | Offset | Code | Länge | Bedeutung |
|------|--------|------|-------|-----------|
| `BS_jmpBoot` | `0x00` | `sec[0]` | 3 | Sprung (`0xEB…`/`0xE9…`) – erkennt den VBR |
| `BPB_BytsPerSec` | `0x0B` (11) | `u16(sec+11)` → `bps` | 2 | Bytes je Sektor (immer 512 im Projekt) |
| `BPB_SecPerClus` | `0x0D` (13) | `sec[13]` → `spc` | 1 | Sektoren je Cluster (Potenz von 2) |
| `BPB_RsvdSecCnt` | `0x0E` (14) | `u16(sec+14)` → `rsvd` | 2 | reservierte Sektoren vor der 1. FAT (bei FAT32 oft 32) |
| `BPB_NumFATs` | `0x10` (16) | `sec[16]` → `nfat` | 1 | Anzahl FAT-Kopien (meist 2) |
| `BPB_FATSz32` | `0x24` (36) | `u32(sec+36)` → `fatsz` | 4 | **Sektoren je FAT** (FAT32-spezifisch, 32-Bit) |
| `BPB_RootClus` | `0x2C` (44) | `u32(sec+44)` → `rootclus` | 4 | **Startcluster des Root-Verzeichnisses** (meist 2) |
| FS-Typ-String | `0x52` (82) | `sec[0x52..0x59]` | 8 | ASCII `"FAT32   "` (nur Kosmetik, nicht verlässlich) |

⚠️ Bei FAT12/16 steckten „Sektoren je FAT" in `u16(sec+22)` und das Root-Verzeichnis
war ein fester Bereich (`rent` Einträge). **FAT32 ignoriert beide**: `BPB_FATSz16`
(Offset 22) ist 0, stattdessen zählt `BPB_FATSz32` (Offset 36), und das Root liegt
als Clusterkette ab `BPB_RootClus` (Offset 44). Das ist der wichtigste Unterschied
beim Parsen.

Der echte Parse-Block aus `fat_mount()`:

```c
bps      = u16(sec+11);    // Bytes/Sektor   = 512
spc      = sec[13];        // Sektoren/Cluster
rsvd     = u16(sec+14);    // reservierte Sektoren
nfat     = sec[16];        // Anzahl FATs
fatsz    = u32(sec+36);    // BPB_FATSz32  (0x24): Sektoren je FAT
rootclus = u32(sec+44);    // BPB_RootClus (0x2C): Root-Startcluster
fat_start  = part_start + rsvd;
data_start = part_start + rsvd + nfat*fatsz;
return (bps == 512u);      // nur 512-Byte-Sektoren werden unterstützt
```

## K8.18 Die FAT als Clusterkette – durchgerechnet

Die **File Allocation Table** ist nichts als ein großes Array von 32-Bit-Zahlen,
eine Zelle je Datencluster. Jede Zelle sagt: „Welcher Cluster kommt nach diesem?"

| Zellwert | Bedeutung |
|----------|-----------|
| `0x00000000` | Cluster ist **frei** |
| `0x00000002 … 0x0FFFFFEF` | Nummer des **nächsten** Clusters der Kette |
| `0x0FFFFFF7` | **defekter** Cluster (bad) |
| `0x0FFFFFF8 … 0x0FFFFFFF` | **Kettenende** (EOC, End Of Chain) |

Eine Datei ist also eine **verkettete Liste** von Clustern. Der Verzeichniseintrag
nennt nur den *ersten* Cluster; die FAT liefert Schritt für Schritt den Rest.

**Durchgerechnetes Beispiel.** Annahmen: `bps=512`, `spc=8` (→ 4 KB je Cluster),
`part_start=2048`, `rsvd=32`, `nfat=2`, `fatsz=1000`. Daraus:

```
   fat_start  = 2048 + 32            = 2080
   data_start = 2048 + 32 + 2*1000   = 4080
```

Eine 20 000-Byte-Datei beginnt bei Cluster 5. 20 000 / 4096 = aufgerundet **5
Cluster**. Ihre Kette in der FAT könnte so aussehen:

| Cluster `c` | FAT-Byte-Offset `c*4` | liegt in FAT-Sektor `fat_start + c*4/512` | Byte im Sektor `c*4 % 512` | gelesener Wert | heißt |
|-------------|----------------------|-------------------------------------------|----------------------------|----------------|-------|
| 5 | 20 | 2080 | 20 | `06 00 00 00` → `6` | weiter bei 6 |
| 6 | 24 | 2080 | 24 | `07 00 00 00` → `7` | weiter bei 7 |
| 7 | 28 | 2080 | 28 | `09 00 00 00` → `9` | weiter bei 9 (8 übersprungen!) |
| 9 | 36 | 2080 | 36 | `0C 00 00 00` → `12` | weiter bei 12 |
| 12 | 48 | 2080 | 48 | `FF FF FF 0F` → EOC | **Ende** |

Die Datei belegt also die Cluster **5 → 6 → 7 → 9 → 12** (Cluster 8 gehörte einer
anderen Datei – FAT-Dateien dürfen *fragmentiert* sein). Der zugehörige erste
Datensektor jedes Clusters ist `data_start + (c-2)*spc`, z. B. für Cluster 5:
`4080 + (5-2)*8 = 4104`.

Genau diese Lookup-Rechnung macht `next_cluster()`. Beachtenswert ist der
**Sektor-Cache** `fat_cached`: Weil aufeinanderfolgende Cluster meist im *selben*
FAT-Sektor liegen (ein 512-Byte-Sektor fasst 128 Einträge), spart der Cache das
wiederholte Lesen desselben Blocks:

```c
static unsigned fat_cached = 0xFFFFFFFFu;        // zuletzt geladener FAT-Sektor (keiner)

static unsigned next_cluster(unsigned c){
    unsigned fatsec = fat_start + (c*4u)/bps;     // in welchem Sektor steht Eintrag c?
    if(fatsec != fat_cached){                     // nur laden, wenn nicht schon im Puffer
        sd_read(fatsec, fatbuf);
        fat_cached = fatsec;
    }
    return u32(fatbuf + (c*4u)%bps) & 0x0FFFFFFFu; // 32-Bit-Eintrag, obere 4 Bit maskiert
}
```

💡 Ein 512-Byte-FAT-Sektor hält `512/4 = 128` Clustereinträge. Eine unfragmentierte
Datei bis 128 Cluster (= 128·`spc`·512 Byte) wird ihre ganze Kette aus **einem**
gecachten FAT-Sektor beziehen – `next_cluster` liest dann nur einmal von der Karte.

## K8.19 Vom Dateinamen zu den Bytes – der ganze Weg

Jetzt die Kette von „ich suche `IMAGE`" bis zum letzten gelesenen Byte. Fünf
Schritte, jeder mit seiner Formel:

| Schritt | Eingabe | Formel / Aktion | Ausgabe |
|---------|---------|-----------------|---------|
| 1. Root finden | `rootclus` | Clusterkette ab `rootclus` durchlaufen | Verzeichnissektoren |
| 2. Eintrag suchen | 8.3-Name (11 Byte) | je 32-Byte-Eintrag mit `nm11()` vergleichen | passender 32-Byte-Eintrag |
| 3. Startcluster lesen | Eintrag | `(u16(d+20)<<16) \| u16(d+26)` | `fclus` |
| 4. Cluster → Sektor | `fclus`, `spc` | `data_start + (fclus-2)*spc` | erster Dateisektor |
| 5. Kette folgen | `fclus` | `spc` Sektoren lesen, dann `next_cluster()` | Dateiinhalt |

**Der 32-Byte-Verzeichniseintrag** – die Felder, die der Code anfasst:

| Offset | Länge | Feld | Code | Bemerkung |
|--------|-------|------|------|-----------|
| `0x00` | 11 | Name 8.3 | `d[0..10]` | mit Leerzeichen aufgefüllt; `d[0]==0x00` Ende, `0xE5` gelöscht |
| `0x0B` | 1 | Attribute | `d[11]` | s. u. |
| `0x14` | 2 | Startcluster **HIGH** | `u16(d+20)` | obere 16 Bit (bei FAT12/16 immer 0) |
| `0x1A` | 2 | Startcluster **LOW** | `u16(d+26)` | untere 16 Bit |
| `0x1C` | 4 | Dateigröße | `u32(d+28)` | in Byte |

**Attribut-Byte `d[11]`:**

| Bit / Wert | Name | Bedeutung |
|------------|------|-----------|
| `0x01` | Read-Only | schreibgeschützt |
| `0x02` | Hidden | versteckt |
| `0x04` | System | Systemdatei |
| `0x08` | Volume-ID | **Datenträgername** (kein echter Eintrag) |
| `0x10` | Directory | **Unterverzeichnis** (statt Datei) |
| `0x20` | Archive | geändert seit letztem Backup |
| `0x0F` | (= RO+Hid+Sys+Vol) | **Long-File-Name-Teil** → überspringen |

⚠️ Weil der FAT32-Startcluster 32 Bit breit ist, steht er in **zwei** Feldern:
obere 16 Bit bei `0x14`, untere bei `0x1A`. Der Code setzt sie wieder zusammen:
`(u16(d+20)<<16) | u16(d+26)`. Bei FAT12/16 ist das High-Wort stets 0 – darum kam
`fat_demo.c` mit `u16(d+26)` allein aus.

**Der komplette Lese-Code** aus `load_file()` – Root durchsuchen, Eintrag prüfen,
dann die Clusterkette der Datei nach `dst` streamen:

```c
static unsigned load_file(const char*name11, unsigned char*dst){
    unsigned cluster = rootclus, guard = 0;       // Root ist selbst eine Clusterkette
    while(cluster>=2u && cluster<0x0FFFFFF8u && guard<100000u){
        for(unsigned s=0; s<spc; s++){            // alle Sektoren dieses Root-Clusters
            sd_read(data_start + (cluster-2u)*spc + s, sec);
            for(int e=0; e<512; e+=32){           // 16 Einträge je Sektor (512/32)
                unsigned char*d = sec+e;
                if(d[0]==0x00u) return 0;          // 0x00 = Verzeichnisende -> nicht gefunden
                if(d[0]==0xE5u) continue;          // 0xE5 = gelöschter Eintrag
                if((d[11]&0x0Fu)==0x0Fu) continue; // Attribut 0x0F = LFN-Teil, kein 8.3
                if(d[11]&0x08u) continue;          // 0x08 = Volume-Label, keine Datei
                if(nm11(d, name11)){               // 11 Byte 8.3-Name vergleichen
                    unsigned fclus = (u16(d+20)<<16) | u16(d+26);  // Startcluster (HIGH<<16 | LOW)
                    unsigned size  = u32(d+28);                    // Dateigröße
                    /* Clusterkette der Datei nach dst lesen */
                    unsigned cl = fclus; unsigned char*p = dst;
                    while(cl>=2u && cl<0x0FFFFFF8u){               // bis EOC (>=0x0FFFFFF8)
                        unsigned fsec = data_start + (cl-2u)*spc;  // Cluster -> erster Sektor
                        for(unsigned k=0;k<spc;k++){ sd_read(fsec+k, p); p+=512; } // spc Sektoren
                        cl = next_cluster(cl);                     // nächsten Cluster aus der FAT
                    }
                    return size;
                }
            }
        }
        cluster = next_cluster(cluster);           // Root über mehrere Cluster fortsetzen
        guard++;                                   // Endlosschleifen-Bremse
    }
    return 0;                                      // Datei nicht im Root
}
```

🔧 Drei Robustheitsdetails, die man leicht übersieht: (1) Das **Root selbst** wird
über `next_cluster()` fortgesetzt – ein volles Verzeichnis sprengt einen Cluster.
(2) `guard` begrenzt die Schleife, falls eine FAT durch Bit-Fehler einen Ring
bildet. (3) Die Abfrage `cl < 0x0FFFFFF8u` behandelt den **gesamten** EOC-Bereich
(`0x0FFFFFF8…0x0FFFFFFF`), nicht nur den Idealwert `0x0FFFFFFF`.

So ruft `boot_sd.c` das Ganze beim Linux-Boot auf – mit den auf 11 Byte
aufgefüllten 8.3-Namen:

```c
unsigned ksz = load_file("IMAGE      ", (unsigned char*)0x80000000u);  // Kernel -> SDRAM
unsigned dsz = load_file("BOARD   DTB", (unsigned char*)0x807F0000u);  // Device-Tree
```

📐 `"IMAGE      "` sind genau 11 Zeichen: `IMAGE` + 6 Leerzeichen (8er-Namensfeld
voll, leeres 3er-Endungsfeld). `"BOARD   DTB"` ist `BOARD` + 3 Leerzeichen + `DTB` –
der Punkt der Endung wird im 8.3-Eintrag **nicht** gespeichert, nur die Feldgrenze
bei Byte 8 zählt.

## K8.20 Lange Dateinamen (VFAT/LFN) – kurz erklärt

Der echte Dateiname auf dem PC ist oft länger als 8.3 (`Bericht-2024.txt`). FAT32
löst das mit **VFAT**: Vor dem eigentlichen 8.3-Eintrag stehen ein oder mehrere
Pseudo-Einträge mit dem Attribut **`0x0F`** (= Read-Only + Hidden + System +
Volume, eine Kombination, die ein echter Eintrag nie hätte). Jeder LFN-Eintrag trägt
**13 UTF-16-Zeichen** des Namens, verteilt auf drei Lücken des 32-Byte-Satzes:

| Offset im LFN-Eintrag | Inhalt |
|-----------------------|--------|
| `0x00` | Sequenznummer (letztes Fragment mit Bit `0x40` markiert) |
| `0x01…0x0A` | 5 UTF-16-Zeichen |
| `0x0B` | Attribut = `0x0F` (kennzeichnet LFN) |
| `0x0D` | **Prüfsumme** des zugehörigen 8.3-Namens |
| `0x0E…0x19` | 6 UTF-16-Zeichen |
| `0x1C…0x1F` | 2 UTF-16-Zeichen |

Die Fragmente liegen in **umgekehrter Reihenfolge** vor dem 8.3-Eintrag; die
Prüfsumme bindet sie an diesen. Unsere Firmware **ignoriert** LFN komplett (die
Zeile `if((d[11]&0x0Fu)==0x0Fu) continue;`) und sucht nur über die kurzen 8.3-Namen
– deshalb heißt die Boot-Datei absichtlich `IMAGE` und nicht `linux-image-6.x`. Für
einen reinen Boot-Lader ist das die einfachste robuste Wahl.

## K8.21 Troubleshooting FAT/SD

| Symptom | Wahrscheinliche Ursache | Prüfung / Abhilfe |
|---------|-------------------------|-------------------|
| `SD nicht bereit (CTRL=…)` | Karte fehlt, `MISO` offen, Verkabelung, zu schneller SPI-Takt | Pull-Up an `MISO`; `DIV` groß genug (≤ 400 kHz beim Init); Karte einstecken; `sd_init()` mehrfach versuchen (ACMD41 braucht ms) |
| `kein Dateisystem` | Sektor 0 weder VBR (`0xEB/0xE9`) noch MBR mit `55AA` | Karte neu mit FAT32 formatieren; prüfen, dass CMD17 wirklich Block 0 liest (siehe `cmd_arg`-Bug, K8.11) |
| `VBR ohne 55AA` | Start-LBA aus dem MBR falsch, oder Partition nicht FAT32 | Partitionstyp an `p0[4]` prüfen (`0x0C` = FAT32 LBA); Start-LBA `u32(sec+446+8)` kontrollieren |
| Mount ok, aber `bps != 512` | Karte mit 4-KB-Sektoren / exotischem Format | nur 512-Byte-Sektoren werden unterstützt – anders formatieren |
| Datei „nicht gefunden" | 8.3-Name falsch aufgefüllt; nur als LFN vorhanden | exakt 11 Byte, mit Leerzeichen; Datei im Root und mit kurzem Namen anlegen (`IMAGE`, `BOARD.DTB`) |
| Datei bricht nach einem Cluster ab | Kette wird nicht gefolgt (nur erster Cluster gelesen) | `next_cluster()` + EOC-Prüfung `< 0x0FFFFFF8` verwenden (wie `load_file`) |
| Liest „Block 255" statt 0 | `cmd_arg` im Sim-Modell aus CRC-Byte statt Byte 4 gebaut | K8.11 – Argument = Kommandobytes **1..4**, nicht 1..3 + CRC |
| Falscher Startcluster bei großen Dateien | High-Wort des Clusters vergessen | `(u16(d+20)<<16) \| u16(d+26)`, nicht nur `u16(d+26)` |

---

*Zurück zur Einordnung in [E3 – Grafik, Tastatur, SD-Karte, Ethernet](E3-grafik-tastatur-sd.md).*
