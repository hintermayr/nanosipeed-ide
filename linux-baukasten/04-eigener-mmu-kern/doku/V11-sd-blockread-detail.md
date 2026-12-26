# V11 – Ein SD-Blocklesezugriff (CMD17) Takt für Takt

[Kapitel K8](K8-code-sd-fat.md) hat den **Code-Durchgang** gemacht: wie der RISC-V
die SD-Karte initialisiert, einen Block holt und darauf FAT mountet. Hier geht es
*nicht* noch einmal um die Mount-Logik, sondern um die Ebene darunter: das
**SPI-Timing Takt für Takt**. Wir sehen zu, wie die Byte-Engine in
`src/cores/sd_spi.v` eine fallende und eine steigende Flanke erzeugt, wann sie
`mosi` treibt und wann sie `miso` abtastet – und verfolgen einen kompletten CMD17
vom ersten Kommandobit bis zum letzten verworfenen CRC-Byte.

Alle Signal- und Zustandsnamen in diesem Kapitel stehen so im echten Quelltext.
Wer sie zuordnen will, hat `sd_spi.v` am besten offen daneben liegen.

## V11.1 SPI-Modus 0: die Spielregeln

Der Core spricht die Karte im **SPI-Modus 0** an (CPOL=0, CPHA=0). Das heißt:

- `sck` **ruht auf low**. Jedes Bit besteht aus zwei Halbbits: erst geht `sck`
  nach **high** (steigende Flanke), dann wieder nach **low** (fallende Flanke).
- **Abgetastet** (eingelesen) wird `miso` an der **steigenden** Flanke.
- **Ausgegeben** wird das nächste `mosi`-Bit an der **fallenden** Flanke (damit es
  zur nächsten steigenden Flanke sicher steht).
- Übertragen wird **MSB zuerst**.

Ein Halbbit dauert **`DIV` Systemtakte**. Der Modulkopf setzt den Teiler als
Parameter:

```verilog
module sd_spi #(parameter DIV = 34) (
```

Bei 27 MHz und `DIV=34` ergibt das eine SPI-Taktfrequenz von

```
   f_sck = f_clk / (2 · DIV) = 27 MHz / 68 ≈ 397 kHz
```

also knapp unter den 400 kHz, die eine frische Karte beim Init maximal verträgt
([K8.1](K8-code-sd-fat.md)). `DIV` ist eine Synthese-Konstante – der Core schaltet
nach dem Init **nicht** auf einen schnelleren Takt um, der ganze Block-Lesevorgang
läuft also bei ~400 kHz. Das ist langsam, aber robust und für ein selbstgebautes
Design völlig ausreichend.

## V11.2 Die Byte-Engine im Detail

Unten im Modul sitzt der Automat, der **genau ein Byte** sendet und gleichzeitig
eines empfängt (SPI ist vollduplex). Das ist der ganze Takt-Generator:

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

Wir gehen die Register einzeln durch:

| Signal | Rolle |
|--------|-------|
| `bstart` | Ein-Takt-Puls: „neues Byte starten" (das zu sendende steht in `bstart_tx`) |
| `shreg` | 8-Bit-Schieberegister: schiebt empfangene `miso`-Bits rein, gibt Sendebits oben raus |
| `bbit` | Bit-Zähler, zählt von 8 herunter |
| `bdiv` | Halbbit-Taktzähler, zählt von `DIV-1` auf 0 |
| `brun` | 1, solange die Übertragung läuft |
| `bdone` | Ein-Takt-Quittung „Byte fertig" |
| `rxb` | das fertig empfangene Byte (wird bei `bdone` aus `shreg` übernommen) |

**Der Startschuss** (`bstart`): `shreg` wird mit dem Sendebyte geladen, und das
oberste Bit `bstart_tx[7]` geht **sofort** auf `mosi` – das ist das erste MSB,
noch bevor `sck` sich bewegt (Mode 0: erstes Bit steht schon vor der ersten
steigenden Flanke). `bbit` wird auf 8 gesetzt, `bdiv` auf `DIV-1`, `sck` explizit
auf 0, `brun` auf 1.

**Das Herunterzählen** (`bdiv`): Solange `bdiv != 0`, wird nur dekrementiert – das
sind die `DIV-1` „Leertakte" eines Halbbits. Erst wenn `bdiv == 0` ist, passiert
eine Flanke, und `bdiv` wird neu auf `DIV-1` geladen. So kostet **jedes Halbbit
genau `DIV` Takte**.

**Die steigende Flanke** (`if (!sck)`): `sck` geht auf 1, und im selben Takt wird
`miso` ganz unten ins Schieberegister geschoben: `shreg <= {shreg[6:0], miso}`.
Das ist das **Abtasten**.

**Die fallende Flanke** (`else`): `sck` geht auf 0. Ist dies die letzte fallende
Flanke (`bbit == 4'd1`), endet das Byte: `brun` fällt, `bdone` pulst einen Takt,
das Ergebnis `shreg` wandert nach `rxb`, und `mosi` geht in Ruhe auf 1. Sonst wird
`bbit` dekrementiert und das **nächste Sendebit** `shreg[7]` auf `mosi` gelegt.

💡 **Warum `shreg[7]` nach dem Schieben passt:** Das Schieben bei der steigenden
Flanke verschiebt das Sendebyte nach links; das jeweils nächste auszugebende Bit
rutscht damit auf Position 7. An der fallenden Flanke liegt es dann als
`shreg[7]` bereit – ein Register, zwei Aufgaben (Senden und Empfangen).

## V11.3 Timing eines einzelnen Bytes

So sieht ein Byte an den drei Leitungen aus (hier schematisch mit kurzem Halbbit;
real sind es `DIV` Takte pro Halbbit):

```
            │ Bit7 │ Bit6 │ Bit5 │ ... │ Bit0 │
   sck    __│▔▔│__│▔▔│__│▔▔│__   ...   __│▔▔│____
            ▲  ▼  ▲  ▼  ▲  ▼               ▲  ▼
            │  │  │  │                        └ letzte fallende Flanke: bdone=1, rxb<=shreg
   mosi   ──X────X────X──  ...        treibt an jeder fallenden Flanke das nächste Bit
            ▲(bstart: Bit7 schon da)
   miso   ───⟨d7⟩─⟨d6⟩─⟨d5⟩  ...      abgetastet an jeder steigenden Flanke (▲)
   bdiv     D-1→0 D-1→0 ...           je DIV Takte zwischen den Flanken
```

Legende: `▲` = steigende Flanke (`miso` → `shreg`), `▼` = fallende Flanke
(`mosi` ← `shreg[7]`).

**Takt-Bilanz eines Bytes:** 8 Bits × 2 Halbbits × `DIV` Takte = **16·DIV Takte**,
plus der eine `bstart`-Takt zum Laden. Bei `DIV=34` also rund 544 Takte je Byte.

## V11.4 CMD17 als Timing-Trace Takt für Takt

Jetzt der ganze Lesevorgang. CMD17 wird in `S_IDLE` angestoßen (das Setup steht in
[K8.4](K8-code-sd-fat.md) – wir verfolgen hier nur, *wann* welches Byte über die
Leitung geht):

```verilog
end else if (read_start && ready) begin
    busy <= 1'b1; error <= 1'b0; pending_rd <= 1'b1;
    start_cmd(8'd17, blk, 8'hFF, S_RD);
end
```

`start_cmd` baut das 6-Byte-Kommando zusammen und zieht `cs` auf low:

```verilog
task start_cmd(input [7:0] c, input [31:0] arg, input [7:0] crc, input [5:0] nxt);
    begin
        cmd <= {2'b01, c[5:0], arg, crc};   // Startbit 0, Transmit 1, 6-bit Index
        ci <= 3'd0; retst <= nxt; st <= S_CMD; cs <= 1'b0;
    end
endtask
```

Der zeitliche Ablauf – jede Zeile ist eine ganze Byte-Übertragung (je ~16·DIV
Takte der Engine aus V11.2):

```
   Phase          Zustand     bstart_tx   was auf dem Bus passiert
   ─────────────  ──────────  ──────────  ───────────────────────────────────
   Kommando 1/6   S_CMD       0x51        0x40|17 = Index 17, Startbits 01
   Kommando 2/6   S_CMD       blk[31:24]  Argument-MSB
   Kommando 3/6   S_CMD       blk[23:16]
   Kommando 4/6   S_CMD       blk[15:8]
   Kommando 5/6   S_CMD       blk[7:0]    Argument-LSB
   Kommando 6/6   S_CMD       0xFF        CRC-Dummy (SPI: egal)
   R1-Poll        S_R1        0xFF        lesen, bis rxb[7]==0 (MSB=0)  ──┐
   R1-Poll        S_R1        0xFF        ... evtl. mehrere Füllbytes    │ bis zu 10×
   Token-Suche    S_RDTOKEN   0xFF        lesen, bis rxb==0xFE  ─────────┤
   Token-Suche    S_RDTOKEN   0xFF        ... Kartenzugriffszeit         │ bis zu 65536×
   Datenbyte 0    S_RDDATA    0xFF        rxb → buffer[0]
   Datenbyte 1    S_RDDATA    0xFF        rxb → buffer[1]
    ...                                   ...
   Datenbyte 511  S_RDDATA    0xFF        rxb → buffer[511]
   CRC 1/2        S_RDDATA    0xFF        gelesen, verworfen (dcount==512)
   CRC 2/2        S_RDDATA    0xFF        gelesen, verworfen → cs=high, S_DONE
```

Während all dieser Bytes bleibt `mosi` praktisch auf `0xFF` (der Host sendet beim
Lesen nur Füllbytes und taktet damit die Daten aus der Karte heraus). Das Kommando
selbst wird durch `S_CMD` Byte für Byte aus dem Schieberegister `cmd` geschoben:

```verilog
S_CMD: if (!brun && !bstart) begin
    bstart <= 1'b1; bstart_tx <= cmd[47:40];
    cmd <= {cmd[39:0], 8'hFF};
    if (ci == 3'd5) begin st <= S_R1; rtry <= 4'd0; end
    else ci <= ci + 3'd1;
end
```

Beachtenswert: `cmd` schiebt sich nach jedem Byte um 8 Bit nach oben und zieht
unten `0xFF` nach – so steht das nächste zu sendende Byte immer in `cmd[47:40]`.

Nach dem 6. Byte (`ci == 5`) geht es nach `S_R1`. Dort wird gepollt, bis ein Byte
mit **MSB=0** kommt – das ist `R1`:

```verilog
S_R1: if (bdone) begin
    if (!rxb[7]) begin r1 <= rxb; st <= retst; end
    else if (rtry == 4'd9) begin st <= S_ERR; end
    else begin rtry <= rtry + 4'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end else if (!brun && !bstart && rtry == 4'd0) begin
    bstart <= 1'b1; bstart_tx <= 8'hFF;          // erstes Lesebyte anstoßen
end
```

`retst` war von `start_cmd` auf `S_RD` gesetzt – also geht es nach gültigem `R1`
dorthin.

### Der Übergang in den Datenstrom

```verilog
S_RD: if (r1 == 8'h00) begin st <= S_RDTOKEN; tokto <= 16'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; end
      else st <= S_ERR;
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; dcount <= 10'd0; bstart <= 1'b1; bstart_tx <= 8'hFF; cbuf_we <= 1'b0; end
    else if (tokto == 16'hFFFF) st <= S_ERR;
    else begin tokto <= tokto + 16'd1; bstart <= 1'b1; bstart_tx <= 8'hFF; end
end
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

Als Mermaid-Diagramm des Ablaufs (eine Kante = ein abgeschlossenes Byte, also ein
`bdone`):

```mermaid
stateDiagram-v2
    [*] --> S_CMD: read_start, cs=0
    S_CMD --> S_CMD: Byte 1..5 (Index+Argument)
    S_CMD --> S_R1: nach 6. Byte (CRC-Dummy)
    S_R1 --> S_R1: rxb[7]==1 (Fuellbyte 0xFF)
    S_R1 --> S_RD: rxb[7]==0 (R1 gueltig)
    S_RD --> S_RDTOKEN: r1==0x00
    S_RD --> S_ERR: r1!=0
    S_RDTOKEN --> S_RDTOKEN: rxb!=0xFE (Karte noch 0xFF)
    S_RDTOKEN --> S_RDDATA: rxb==0xFE (Daten-Token!)
    S_RDTOKEN --> S_ERR: tokto==0xFFFF (Timeout)
    S_RDDATA --> S_RDDATA: dcount<512 (buffer[dcount]<=rxb)
    S_RDDATA --> S_RDDATA: dcount==512 (CRC1 verwerfen)
    S_RDDATA --> S_DONE: dcount==513 (CRC2, cs=1)
    S_DONE --> [*]: busy=0
```

## V11.5 Der Puffer-Schreibport-Multiplexer

Der 512-Byte-Puffer ist ein schlichtes Block-RAM. Sein **Schreibport ist
gemultiplext**: beim Blocklesen (`busy`) schreibt der Controller, sonst der Host:

```verilog
reg  [7:0] buffer [0:511];
reg  [8:0] cbuf_addr;
reg  [7:0] cbuf_din;
reg        cbuf_we;
wire [8:0] w_addr = busy ? cbuf_addr : host_waddr;
wire       w_we   = busy ? cbuf_we   : host_we;
wire [7:0] w_din  = busy ? cbuf_din  : host_wdata;
reg  [7:0] b_dout;
always @(posedge clk) begin
    if (w_we) buffer[w_addr] <= w_din;
    b_dout <= buffer[cbuf_addr];
end
assign host_rdata = buffer[host_raddr];
```

Solange `busy` gesetzt ist – und das ist während des gesamten CMD17 der Fall –
gehören `w_addr`/`w_we`/`w_din` dem Controller: `cbuf_we` aus `S_RDDATA` schaltet
den Schreibvorgang, `cbuf_addr=dcount` wählt die Zelle, `cbuf_din=rxb` liefert das
Datenbyte. Der Host kann in dieser Zeit nicht in denselben Port schreiben – er
liest seinen Block ohnehin erst, nachdem `busy` gefallen ist.

**Die `b_dout`-Latenz.** Der registrierte Leseport `b_dout <= buffer[cbuf_addr]`
liefert das Pufferbyte **einen Takt später** als die Adresse anliegt. Für das
Blocklesen ist das irrelevant – wir *schreiben* ja nur. Gebraucht wird `b_dout`
erst beim **Schreiben** (CMD24, `S_WRDATA`), wo der Kommentar im Code die Latenz
ausdrücklich einplant:

```verilog
bstart <= 1'b1; bstart_tx <= b_dout;               // Pufferbyte (1 Takt Latenz ok)
cbuf_addr <= dcount[8:0] + 9'd1;
```

Man merkt sich: **asynchron** liest nur der Host (`host_rdata = buffer[host_raddr]`,
ein reines `assign`); der Controller-Leseport ist **registriert** und hinkt um
einen Takt hinterher.

## V11.6 ⚠️ Die 1-Byte-Pipeline und der „Byte-Versatz"

Hier lauert die feinste Timing-Subtilität des ganzen Cores. Schau genau auf den
Moment, in dem das Token erkannt wird:

```verilog
S_RDTOKEN: if (bdone) begin
    if (rxb == 8'hFE) begin st <= S_RDDATA; ... bstart <= 1'b1; bstart_tx <= 8'hFF; ... end
```

In dem Takt, in dem `bdone` pulst und `rxb == 0xFE` ist, ist das Token-Byte
**bereits gelesen**. Im selben Takt wird aber schon `bstart` für das **nächste**
Byte gesetzt. Es ist also immer genau **ein Byte „in der Pipeline"**: Wenn der
nächste `bdone` kommt, steht in `rxb` nicht mehr das Token, sondern das **erste
Datenbyte** – und `S_RDDATA` legt es korrekt nach `buffer[0]` ab. Jedes `bdone`
bedeutet: „das gerade *fertige* Byte steht in `rxb`, und das *nächste* läuft
bereits."

```
   Zustand     bdone-Ereignis      rxb-Inhalt      Aktion
   ──────────  ──────────────────  ──────────────  ─────────────────────────
   S_RDTOKEN   (Token angekommen)  0xFE            erkannt → nächstes Byte anstoßen
   S_RDDATA    (1. Byte fertig)    Datenbyte 0     buffer[0] <= rxb, Byte anstoßen
   S_RDDATA    (2. Byte fertig)    Datenbyte 1     buffer[1] <= rxb, Byte anstoßen
    ...                            ...             ...
```

Diese eine-Byte-Verschiebung ist **gewollt und richtig** – aber genau solche
„um ein Byte versetzten" Abläufe sind die klassische Fehlerquelle. Beim ersten
Durchgang antwortete das **Simulationsmodell** `sd_model_multi.v` um ein Byte
versetzt: Es baute das CMD17-Argument aus den **falschen** Kommandobytes zusammen
(Bytes 1..3 plus CRC-Byte statt Bytes 1..4). Bei `blk=0` las es dadurch
`cmd_arg = 0x000000FF = 255` – also **Block 255** statt Block 0, der Lesepfad
lieferte einen leeren Sektor, und der Mount scheiterte. Die vollständige
Fehlersuche steht in [K8.11](K8-code-sd-fat.md) (der `cmd_arg`-Bug) und im
Debug-Kapitel [S9](S9-simulation-debugging.md).

💡 **Die Lehre für das Timing:** Ein SD-Lesepfad ist voller „natürlicher"
Ein-Byte-Versätze – zwischen Kommando und `R1`, zwischen Token und erstem Byte,
zwischen Adresse und registriertem `b_dout`. Alle sind im Core korrekt behandelt.
Ein *falscher* Versatz (wie der im Modell) sieht fast identisch aus und zeigt sich
erst im Zusammenspiel. Darum wird jeder Byte-Schritt hier so penibel durchgezählt.

## V11.7 Rechenbeispiel: Wie lange dauert ein Block?

Jetzt die handfeste Frage: Wie lange braucht ein 512-Byte-Blocklesen bei `DIV=34`
und 27 MHz?

Pro Byte kostet die Engine (V11.3):

```
   Takte/Byte ≈ 8 Bit · 2 Halbbits · DIV = 8 · 2 · 34 = 544 Takte
```

Für den reinen Datenstrom (512 Daten + 2 CRC = 514 Bytes):

```
   Takte(Daten) = 514 · 544 ≈ 279 616 Takte
   Zeit         = 279 616 / 27 000 000 Hz ≈ 10,4 ms
```

Dazu kommt der kleine Kommando-Vorspann: 6 Kommandobytes + typisch 1–2
`R1`-Füllbytes + einige Token-Füllbytes, also grob 10–20 Bytes ≈ 0,3–0,5 ms. Die
Kartenzugriffszeit (`S_RDTOKEN` wartet auf `0xFE`) liegt je nach Karte bei
weiteren einigen Hundert Mikrosekunden.

**Ergebnis:** Ein Blocklesen dauert rund **10,5–11 ms**, ganz dominiert vom
Datenstrom bei ~400 kHz. Als Faustformel:

```
   t_block ≈ (Bytes · 8 · 2 · DIV) / f_clk
```

Das erklärt, warum der naive „ein Block pro FAT-Zugriff"-Weg nicht die Welt
reißt: Bei 512 Byte Nutzlast und ~11 ms entspricht das knapp **47 kByte/s**. Für
das Mounten einer `HELLO.TXT` völlig genug; für große Datenmengen wäre ein
kleinerer `DIV` (schnellerer SPI-Takt nach dem Init) oder der native SD-4-Bit-Bus
der nächste Schritt.

📐 **Kontrolle der Formel:** `f_sck = f_clk/(2·DIV)`, und ein Byte sind 8 Bit, also
`t_byte = 8/f_sck = 8·2·DIV/f_clk` – exakt die Takte/Byte von oben. Die Formel ist
nur die Engine-Zeit, einmal von der Taktseite und einmal von der Bitratenseite
betrachtet.

## V11.8 Zusammenfassung

- Der Core fährt **SPI-Modus 0**: `sck` ruht low, `miso` wird an der **steigenden**
  Flanke abgetastet, `mosi` an der **fallenden** Flanke getrieben, MSB zuerst.
- Ein Halbbit = **`DIV` Takte**; die Byte-Engine (`shreg`, `bbit`, `bdiv`, `brun`,
  `bdone`, `rxb`) kostet **16·DIV Takte** je Byte.
- CMD17 läuft als feste Byte-Folge: **6 Kommandobytes → `R1` pollen → `0xFE`
  abwarten → 512 Datenbytes → 2 CRC-Bytes verwerfen** (`S_CMD`/`S_R1`/`S_RD`/
  `S_RDTOKEN`/`S_RDDATA`).
- Der Pufferschreibport ist **gemultiplext** (`busy ? cbuf : host`); der
  Controller-Leseport `b_dout` ist **registriert** (1 Takt Latenz), der Host liest
  **asynchron**.
- Zwischen Token-Erkennung und erstem Datenbyte liegt eine **1-Byte-Pipeline** –
  gewollt im Core, aber genau die Sorte Versatz, die im Modell einst `blk=255`
  statt `blk=0` las.
- **Rechnung:** ~544 Takte/Byte, ~514 Bytes → ~10,5 ms je Block (~47 kByte/s) bei
  `DIV=34` und 27 MHz.

## V11.9 Anhang: Die Init-Sequenz Byte für Byte

Bevor überhaupt ein CMD17 laufen darf, muss die Karte **initialisiert** sein. K8.3
hat den Zustandsautomaten gezeigt; hier zählen wir die Init genauso penibel durch
wie oben den Blockzugriff – jedes Kommando ist wieder eine 6-Byte-Folge über die
Byte-Engine aus V11.2.

**Phase 0 – Aufwecken.** Vor dem allerersten Kommando hält `S_PWR` `cs=high` und
schiebt **≥ 10 Füllbytes `0xFF`** (= 80 Takte, mehr als die geforderten 74). Erst
das versetzt die Karte vom nativen SD- in den **SPI-Modus**. Ohne diese Takte
antwortet die Karte auf gar nichts.

```
   cs=high, mosi=0xFF ×10   →   ≥ 74 Takte   →   Karte lauscht nun auf SPI-Kommandos
```

**Phasen 1–5 – die Kommandofolge.** Jede Zeile ist ein vollständiges 6-Byte-Kommando
(Byte 0 = `0x40|Index`, Byte 1..4 = Argument MSB→LSB, Byte 5 = CRC7+Stopbit),
gefolgt vom `R1`-Byte (und bei CMD8/CMD58 weiteren Antwortbytes):

| Phase | Kommando | Byte 0 | Argument (Byte 1..4) | Byte 5 (CRC) | Erwartung | Zusatz-Antwort |
|-------|----------|--------|----------------------|--------------|-----------|----------------|
| 1 | **CMD0** (GO_IDLE) | `0x40` | `00 00 00 00` | **`0x95`** | `R1 = 0x01` (Idle) | — |
| 2 | **CMD8** (SEND_IF_COND) | `0x48` | `00 00 01 AA` | **`0x87`** | `R1 = 0x01` | 4 Byte **R7** (Echo `…01AA`) überlesen |
| 3 | **CMD55** (APP_CMD) | `0x77` | `00 00 00 00` | `0xFF` | `R1 = 0x01` | — (Präfix für ACMD) |
| 4 | **ACMD41** (OP_COND) | `0x69` | `40 00 00 00` | `0xFF` | `R1 = 0x00` fertig, sonst `0x01` → **CMD55+ACMD41 wiederholen** | — |
| 5 | **CMD58** (READ_OCR) | `0x7A` | `00 00 00 00` | `0xFF` | `R1 = 0x00` | 4 Byte **OCR** (Kartentyp, CCS-Bit) überlesen |

💡 Der Wert `Byte 0 = 0x40 | Index` ergibt sich aus Startbit `0` + Transmit-Bit `1`
+ 6-Bit-Index. CMD17 ist deshalb `0x40|17 = 0x51` (so auch im Trace in V11.4), CMD0
ist `0x40`, ACMD41 ist `0x40|41 = 0x69`.

⚠️ Nur **CMD0** (`0x95`) und **CMD8** (`0x87`) tragen eine *echte* CRC7 – im
SPI-Modus ist die CRC-Prüfung danach aus, und `0xFF` genügt als Dummy. Diese beiden
Werte sind im Code hartkodiert, weil die Karte sie vor dem Umschalten noch prüft.

⚠️ **ACMD41 ist eine Warteschleife.** Die Karte braucht mehrere Millisekunden für
ihre interne Initialisierung und antwortet so lange mit `R1=0x01`. Der Automat zählt
`a41to` hoch und schickt **CMD55+ACMD41 erneut**, bis `R1=0x00` kommt (siehe K8.3).
Das `arg=0x40000000` setzt **HCS=1** („Host versteht Blockadressierung") – nur dann
meldet sich eine SDHC-Karte als SDHC.

## V11.10 Das R1-Antwortbyte – Bit für Bit

Nach jedem Kommando sendet die Karte Füllbytes `0xFF`, bis ein Byte mit **MSB = 0**
kommt. Dieses Byte ist **R1** – das zentrale Statusbyte im SPI-Modus. Genau darauf
pollt `S_R1` (`if (!rxb[7]) …`):

| Bit | Wert | Name | Bedeutung |
|-----|------|------|-----------|
| 7 | `0x80` | (immer 0) | Startmarke – daran erkennt der Code das R1 überhaupt |
| 6 | `0x40` | Parameter Error | Argument außerhalb des gültigen Bereichs |
| 5 | `0x20` | Address Error | Adresse nicht ausgerichtet |
| 4 | `0x10` | Erase Sequence Error | Fehler in der Lösch-Sequenz |
| 3 | `0x08` | CRC Error | CRC des Kommandos falsch |
| 2 | `0x04` | Illegal Command | Kommando in diesem Zustand nicht erlaubt |
| 1 | `0x02` | Erase Reset | Lösch-Sequenz unterbrochen |
| 0 | `0x01` | **In Idle State** | Karte noch in der Init (nach CMD0 erwartet) |

Zwei Werte muss man auswendig kennen:

- **`R1 = 0x01`** – „Idle": korrekt direkt nach CMD0 und während ACMD41 noch läuft.
- **`R1 = 0x00`** – „bereit": alle Fehlerbits 0 **und** nicht mehr idle. Das ist die
  Bedingung, auf die `S_IDONE` (ACMD41 fertig) und `S_RD` (CMD17 akzeptiert) warten.

🔧 Jedes gesetzte Bit außer `0x01` ist ein echter Fehler. `R1 = 0x05`
(`Illegal Command` + `Idle`) nach CMD8 z. B. heißt „Karte versteht CMD8 nicht" – ein
Zeichen für eine sehr alte SDv1-Karte.

## V11.11 SDHC vs. SDSC: Blocknummer oder Byteadresse

Die Adressierung in CMD17/CMD24 hängt vom **Kartentyp** ab – festgemacht am
**CCS-Bit** (Card Capacity Status) im OCR, das CMD58 liefert:

| Typ | Kapazität | CCS (OCR Bit 30) | Adressierung in CMD17/24 | Argument bei Block *n* |
|-----|-----------|------------------|--------------------------|------------------------|
| **SDSC** (Standard) | ≤ 2 GB | 0 | **byteadressiert** | `n * 512` |
| **SDHC/SDXC** | > 2 GB | 1 | **blockadressiert** (Blocknummer) | `n` |

📐 Der Core gibt in CMD17 schlicht `blk` als Argument weiter (`start_cmd(8'd17, blk,
…)`, V11.4) – also die **Blocknummer**. Das ist die **SDHC-Konvention**. Für eine
alte SDSC-Karte müsste man `blk*512` senden; da praktisch jede ≥ 4-GB-microSD SDHC
ist, ist die Blockadressierung die richtige und einzige im Projekt genutzte Variante.
Das OCR aus CMD58 wird im Core zwar eingelesen, aber **überlesen** (`S_I58` →
`S_RDY2`) – der Core verlässt sich darauf, dass eine moderne Karte SDHC ist.

💡 Gut zu wissen für die Fehlersuche: Läge versehentlich eine SDSC-Karte ein, wäre
jeder Blockzugriff um den Faktor 512 „verrutscht" – Block 0 läge noch richtig
(0·512 = 0), aber schon Block 1 würde als Byteadresse 1 interpretiert und läse
denselben Sektor. Ein klassisches „alles-doppelt"-Muster.

## V11.12 Troubleshooting: SPI-Timing & Blockzugriff

| Symptom | Wahrscheinliche Ursache | Prüfung / Abhilfe |
|---------|-------------------------|-------------------|
| Karte antwortet nie (nur `0xFF`) | Aufweck-Takte fehlen / `cs` beim Init low | `S_PWR` muss ≥ 10×`0xFF` mit `cs=high` schieben (74-Takte-Regel) |
| CMD0 liefert kein `R1=0x01` | falsche CRC7, zu schneller Takt, `MISO` offen | CRC `0x95` fest; `DIV` groß genug (≤ 400 kHz); Pull-Up an `MISO` |
| ACMD41 wird nie `0x00` | Timeout zu klein, HCS nicht gesetzt | `a41to`-Schleife lang genug; `arg=0x40000000` (HCS=1); CMD55 davor |
| `S_RDTOKEN` läuft in Timeout | Karte sendet nie `0xFE` | Kartenzugriffszeit abwarten (`tokto` bis `0xFFFF`); Verkabelung/Takt prüfen |
| Datenbytes um 1 versetzt | fehlerhafter Byte-Versatz (nicht der gewollte aus V11.6) | jeden `bdone`-Schritt zählen; Token-Byte wird *vor* `buffer[0]` gelesen |
| Blockzugriff viel zu langsam | `DIV` nach Init nicht reduziert | bewusst so (robust); für Durchsatz kleineres `DIV` oder SD-4-Bit-Bus (V11.7) |
| Liest falschen Block (z. B. 255) | Argument aus CRC-Byte gebaut | Argument = Kommandobytes 1..4 (K8.11, V11.6) |
| Schreiben scheitert (CMD24) | Data-Response-Nibble ≠ `0x05`, Busy nicht abgewartet | `(rxb & 0x1F)==0x05` prüfen; `S_WRBUSY` bis `0xFF` warten (K8.5) |

---

*Siehe auch den Code-/Mount-Durchgang [K8 – SD-Karte & FAT-Mount im Code](K8-code-sd-fat.md),
die Fehlersuche in [S9 – Simulation & Debugging](S9-simulation-debugging.md) und
das verwandte Speicher-Timing in [Vertiefung V3 – SDRAM-Timing im Detail](V3-sdram-timing.md).*
