# K14 – HDMI/DVI-Ausgabe im Code (TMDS, Pixel, Timing)

Nach dem Prozessor ([K1](K1-code-rv32i.md)) und dem Bitcoin-Miner
([K13](K13-code-bitcoin-miner.md)) fehlt noch das, was man mit den Augen sieht: ein
**echtes Bild auf einem HDMI-Monitor**. Dieses Kapitel zerlegt die Video-Ausgabe des
Projekts genau an den realen Quelltexten – ohne Grafikkarte, ohne Framebuffer-Chip,
nur ein paar Zähler, ein 10-Bit-Kodierer und ein Serialisierer. Wir folgen dem Weg
eines Pixels von seiner Position auf dem Schirm bis zu den differenziellen Leitungen
des HDMI-Steckers.

Die Top-Datei ist [`miner_hdmi.v`](../../../src/cores/miner_hdmi.v). Sie zeigt die
Statistik des Miners an und benutzt dafür drei weitere Cores, die wir ebenfalls
öffnen: [`tmds_encoder.v`](../../../src/cores/tmds_encoder.v) (TMDS-Kodierung),
[`oser10x.v`](../../../src/cores/oser10x.v) (Serialisierung) und
[`text_gen.v`](../../../src/cores/text_gen.v) (Zeichen → Pixel). Daneben gibt es im
Repo noch die eng verwandten Varianten `hdmi.v`, `text_hdmi.v`, `gfx_gen.v`/
`gfx_hdmi.v` und die größeren `soc_hdmi.v`/`soc_gfx.v` (dieselbe Video-Kette an einem
PicoRV32-SoC) – ihr Innenleben ist dasselbe, nur der Bildinhalt unterscheidet sich.

## K14.1 Wie entsteht überhaupt ein Bild?

Ein Monitor zeichnet das Bild Zeile für Zeile, Pixel für Pixel – wie eine alte
Bildröhre. Dafür braucht es zwei Zähler: einen für die **Spalte** (horizontal) und
einen für die **Zeile** (vertikal). Jeder Takt des **Pixeltakts** ist genau ein
Pixel. Neben dem *sichtbaren* Bereich gibt es die **Austastlücke** (blanking) –
früher die Zeit, in der der Elektronenstrahl zurücklief, heute reine Konvention, die
dem Monitor die Zeilen-/Bildgrenzen mitteilt. In der Austastlücke liegen die
**Synchronimpulse** HSYNC/VSYNC, davor und dahinter die „Veranden" (Front Porch und
Back Porch).

So sieht eine Zeile aus (640×480@60 Hz, die Werte unten stehen genau so im Code):

```
         |<--------------------- HTOT = 800 Pixel --------------------->|
   hc:   0                             640   656        752            800(=0)
         |<----- HA = 640 ------------>|<FP>|<-- HSW -->|<--- BP ------>|
         |        sichtbares Bild      | 16 |    96     |      48       |
         |          de = 1             |         de = 0 (Austastung)     |
                                        hsync-Impuls: hc in [656 .. 752)
```

```
   Vertikal analog, aber in ganzen Zeilen gezählt (vc):
         |<----- VA = 480 ------------>|<FP>|<-- VSW -->|<--- BP ------>|
   vc:   0                           480   490        492            525(=0)
         |        sichtbare Zeilen      | 10 |    2     |      33       |
                                        vsync-Impuls: vc in [490 .. 492)
```

Front Porch, Sync-Breite und Back Porch ergeben zusammen mit dem sichtbaren Bereich
die Gesamtlänge. Die Back Porch steht im Code nicht als eigene Zahl, sondern ist der
Rest: `HTOT - HA - HFP - HSW = 800 - 640 - 16 - 96 = 48`.

## K14.2 Das Video-Timing als Zähler im Code

Genau diese Zahlen und Zähler finden sich unverändert in `miner_hdmi.v`:

```verilog
    // ---------------- Video-Timing 640x480@60 ----------------
    localparam HA=640, HFP=16, HSW=96, HTOT=800;
    localparam VA=480, VFP=10, VSW=2,  VTOT=525;
    reg [9:0] hc = 0, vc = 0;
    always @(posedge pixel_clk) begin
        if (hc == HTOT-1) begin
            hc <= 0;
            vc <= (vc == VTOT-1) ? 10'd0 : vc + 10'd1;
        end else hc <= hc + 10'd1;
    end
```

`hc` ist der **horizontale Pixelzähler** (0 … 799), `vc` der **vertikale
Zeilenzähler** (0 … 524). Beide takten mit `pixel_clk`. Ist `hc` am Zeilenende
(`HTOT-1`), springt er auf 0 und `vc` zählt eine Zeile weiter; am Bildende
(`VTOT-1`) beginnt auch `vc` wieder bei 0. Das ist der komplette „Rasterscan" –
zwei Zähler, mehr nicht.

Aus den Zählerständen leitet der Code die drei entscheidenden Videosignale rein
kombinatorisch ab:

```verilog
    wire de    = (hc < HA) && (vc < VA);
    wire hsync = ~((hc >= HA+HFP) && (hc < HA+HFP+HSW));
    wire vsync = ~((vc >= VA+VFP) && (vc < VA+VFP+VSW));
```

- `de` (**Data Enable**) ist 1, solange wir im sichtbaren Bereich sind
  (`hc<640` **und** `vc<480`). Nur dann wird echte Pixelfarbe ausgegeben.
- `hsync` ist der Zeilen-Synchronimpuls: aktiv (hier **low**, daher das `~`) im
  Fenster `hc ∈ [HA+HFP, HA+HFP+HSW)` = `[656, 752)`.
- `vsync` genauso, aber über die Zeilen `vc ∈ [490, 492)`.

Die negative Polarität (`~…`) entspricht der VESA-Vorgabe für diesen Modus: beide
Sync-Impulse sind negativ. Das Schöne: Timing „entsteht" nicht durch Konfiguration
eines Chips, sondern durch drei Vergleiche auf zwei Zählern.

## K14.3 Woher der Pixeltakt kommt (PLL + Teiler)

640×480@60 Hz braucht einen Pixeltakt von ≈ 25,2 MHz (genau: 800·525·60 ≈ 25,2 MHz).
Das Board liefert aber nur 27 MHz. Der Code erzeugt beide nötigen Takte aus diesen
27 MHz mit einem Gowin-**PLL** und einem Taktteiler:

```verilog
    wire serial_clk, pixel_clk, pll_lock;
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(2),
        .FBDIV_SEL(13), .ODIV_SEL(8),
        // ...
        .DEVICE("GW2AR-18C")
    ) u_pll (
        .CLKOUT(serial_clk), .LOCK(pll_lock), .CLKIN(clk27),
        // ...
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_div (
        .CLKOUT(pixel_clk), .HCLKIN(serial_clk), .RESETN(pll_lock), .CALIB(1'b0)
    );
```

Der PLL rechnet `27 MHz / (IDIV+1) · (FBDIV+1) = 27 / 3 · 14 = 126 MHz` →
`serial_clk`. Der `CLKDIV` mit `DIV_MODE("5")` teilt das durch 5 → `pixel_clk` ≈
25,2 MHz. Wichtig für K14: Der **Serialtakt ist fünfmal so hoch wie der Pixeltakt**.
Warum genau fünf (und nicht zehn), klärt sich in K14.6. `pll_lock` meldet, dass der
PLL eingerastet ist – dieses Signal landet am Ende auch auf einer LED.

## K14.4 DVI/HDMI über TMDS – warum nicht einfach die Bits rausschicken?

Man könnte meinen, man schickt die 8 Bit Rot, Grün, Blau direkt über acht Drähte.
Das geht aus zwei Gründen nicht:

1. **Serielle Hochgeschwindigkeit.** HDMI überträgt jede Farbe über **ein einziges
   Leitungspaar**, nicht parallel. Bei 25,2 MHz Pixeltakt und 10 Bit pro Pixel
   (siehe unten) sind das 252 Mbit/s pro Kanal – das muss über eine serielle
   Differenzialleitung.
2. **Signalqualität.** Über so eine schnelle Leitung will der Empfänger ein Signal
   mit **gleich vielen Nullen wie Einsen** (DC-Balance, damit die Kopplung nicht
   „wegdriftet") und mit **möglichst wenigen Flanken** (weniger Störabstrahlung,
   einfachere Taktrückgewinnung).

Dafür gibt es **TMDS** (*Transition Minimized Differential Signaling*): eine
8b/10b-artige Kodierung. Aus 8 Datenbits werden **10 Übertragungsbits**. Die zwei
Zusatzbits „kosten" 25 % Bandbreite, erkaufen aber genau die zwei Eigenschaften oben
– minimierte Übergänge und ausgeglichenen Gleichanteil. Der DVI-1.0-Standard
beschreibt dafür einen festen Algorithmus, und genau der steht in `tmds_encoder.v`.

## K14.5 Der `tmds_encoder` im echten Code

Das Modul nimmt 8 Datenbits `d`, zwei Steuerbits `c0`/`c1` und das Data-Enable `de`
und liefert ein 10-Bit-Symbol `q`:

```verilog
module tmds_encoder (
    input  wire       clk,
    input  wire [7:0] d,       // 8-bit Pixelkanal
    input  wire       c0,      // Steuerbit 0 (z. B. HSYNC auf dem Blau-Kanal)
    input  wire       c1,      // Steuerbit 1 (z. B. VSYNC)
    input  wire       de,      // Data Enable (1 = aktives Bild)
    output reg  [9:0] q = 0
);
```

**Stufe 1 – Übergänge minimieren.** Zuerst wird gezählt, wie viele Einsen in `d`
stecken (`n1d`). Daraus entscheidet sich, ob die Bits per **XOR** oder **XNOR**
verkettet werden:

```verilog
    wire [3:0] n1d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];
    wire use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    assign qm[1] = use_xnor ? (qm[0] ~^ d[1]) : (qm[0] ^ d[1]);
    // ... qm[2] bis qm[7] analog ...
    assign qm[8] = use_xnor ? 1'b0 : 1'b1;
```

Die fortlaufende XOR/XNOR-Kette sorgt dafür, dass im Ergebnis `qm` möglichst *wenige*
Bitwechsel auftreten (daher „Transition Minimized"). Das neunte Bit `qm[8]` merkt
sich, ob XOR (`1`) oder XNOR (`0`) verwendet wurde – der Empfänger kann so
rückrechnen.

**Stufe 2 – Gleichstromausgleich.** Jetzt wird über eine mitlaufende **Disparität**
`cnt` (Überschuss an Einsen seit Beginn) entschieden, ob das Symbol `qm` normal oder
invertiert gesendet wird, damit sich Nullen und Einsen auf Dauer ausgleichen:

```verilog
    wire [3:0] n1 = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire [3:0] n0 = 4'd8 - n1;
    wire signed [5:0] diff = $signed({2'b0, n1}) - $signed({2'b0, n0});   // N1-N0
    reg  signed [5:0] cnt = 0;                                            // laufende Disparität
    // ...
    always @(posedge clk) begin
        if (de) begin
            if (cnt == 0 || n1 == n0) begin
                q[9]   <= ~qm[8];
                q[8]   <= qm[8];
                q[7:0] <= qm[8] ? qm[7:0] : ~qm[7:0];
                cnt    <= qm[8] ? (cnt + diff) : (cnt - diff);
            end else if ((cnt > 0 && n1 > n0) || (cnt < 0 && n0 > n1)) begin
                q[9]   <= 1'b1;            // invertieren
                q[8]   <= qm[8];
                q[7:0] <= ~qm[7:0];
                cnt    <= cnt + two_q8 - diff;
            end else begin
                q[9]   <= 1'b0;            // nicht invertieren
                q[8]   <= qm[8];
                q[7:0] <= qm[7:0];
                cnt    <= cnt - two_nq8 + diff;
            end
        end else begin
            // Austastbereich: feste Steuersymbole
```

`q[9]` ist das Invertier-Bit, `q[8]` trägt `qm[8]` weiter. Je nach Vorzeichen von
`cnt` (zu viele Einsen oder zu viele Nullen gesendet) wird das Symbol invertiert und
`cnt` aktualisiert – über viele Pixel hinweg bleibt die Leitung so im Gleichgewicht.

**Der Austastbereich** (`de == 0`) sendet keine Farbe, sondern eines von vier festen
**Steuersymbolen**, kodiert aus den zwei Steuerbits `c0`/`c1`:

```verilog
        end else begin
            cnt <= 0;
            case ({c1, c0})
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end
```

Diese vier Muster sind im DVI-Standard festgelegt. Sie haben bewusst *viele*
Übergänge (das Gegenteil der Datensymbole) – daran erkennt der Monitor, dass gerade
Austastung läuft, und findet seinen Takt wieder. Die laufende Disparität `cnt` wird
hier auf 0 zurückgesetzt, weil jedes aktive Bild wieder „neutral" beginnt.

## K14.6 Drei RGB-Kanäle + Takt, seriell nach draußen

In `miner_hdmi.v` gibt es **drei** Encoder – je einen für Blau, Grün, Rot. Nur der
Blau-Kanal transportiert zusätzlich die Synchronsignale (das ist DVI-Konvention: die
Steuerbits reisen auf dem Blau-Kanal):

```verilog
    wire [9:0] t_b, t_g, t_r;
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hs_t), .c1(vs_t), .de(de_t), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_r));
```

`enc_b` bekommt `c0=hs_t` (HSYNC) und `c1=vs_t` (VSYNC); bei Grün und Rot sind die
Steuerbits konstant 0. Jedes `t_b/t_g/t_r` ist ein 10-Bit-Symbol *pro Pixeltakt*.

Jetzt müssen diese 10 Bit **seriell** über eine Leitung. Das erledigt der
Gowin-Serializer `OSER10`, hier gekapselt als `oser10x`:

```verilog
module oser10x (
    input  wire pclk, input  wire fclk,
    input  wire [9:0] d, output wire q
);
    OSER10 #(.GSREN("false"), .LSREN("true")) u (
        .Q(q), .D0(d[0]), .D1(d[1]), /* ... */ .D9(d[9]),
        .PCLK(pclk), .FCLK(fclk), .RESET(1'b0)
    );
endmodule
```

`OSER10` schiebt pro Pixeltakt 10 Bit heraus, **D0 zuerst**. Es taktet mit `fclk`
(= `serial_clk`, 126 MHz) im **DDR-Verfahren** (double data rate): bei fünffachem
Takt und je zwei Bits pro Taktflanke werden 10 Bit in genau einem Pixeltakt
abgearbeitet. *Das* ist der Grund, warum der PLL „nur" 5× statt 10× erzeugen muss –
die Verdopplung macht die Doppelflanke.

Die vier Serializer – drei Daten plus ein **Taktkanal** – und die differenziellen
Ausgangstreiber:

```verilog
    wire s_clk, s_b, s_g, s_r;
    wire [9:0] t_c = 10'b0000011111;            // fester Takt-„Pixel": 5 Null, 5 Eins
    oser10x s0 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_c), .q(s_clk));
    oser10x s1 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_b), .q(s_b));
    oser10x s2 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_g), .q(s_g));
    oser10x s3 (.pclk(pixel_clk), .fclk(serial_clk), .d(t_r), .q(s_r));

    TLVDS_OBUF ob_c (.I(s_clk), .O(tmds_clk_p), .OB(tmds_clk_n));
    TLVDS_OBUF ob_b (.I(s_b),   .O(tmds_d0_p),  .OB(tmds_d0_n));
    TLVDS_OBUF ob_g (.I(s_g),   .O(tmds_d1_p),  .OB(tmds_d1_n));
    TLVDS_OBUF ob_r (.I(s_r),   .O(tmds_d2_p),  .OB(tmds_d2_n));
```

Der **Taktkanal** sendet kein kodiertes Symbol, sondern das feste Muster
`10'b0000011111` – fünf Nullen, fünf Einsen. Seriell ausgegeben ergibt das genau ein
Rechteck mit Pixeltakt-Frequenz: der Monitor bekommt seinen Referenztakt direkt
mitgeliefert. Die `TLVDS_OBUF` sind die **differenziellen Ausgangstreiber** des FPGA:
jedes `…_p`/`…_n`-Paar ist eine TMDS-Leitung. Die Portnamen `tmds_d0/d1/d2` folgen der
HDMI-Belegung (d0=Blau, d1=Grün, d2=Rot).

```mermaid
flowchart LR
    subgraph pix["Pixeltakt-Domäne (25,2 MHz)"]
        TG["text_gen<br/>red/green/blue (8 bit)"]
        EB["tmds_encoder enc_b<br/>+ hs_t/vs_t"]
        EG["tmds_encoder enc_g"]
        ER["tmds_encoder enc_r"]
        TG -->|blue| EB
        TG -->|green| EG
        TG -->|red| ER
    end
    subgraph ser["Serialtakt-Domäne (126 MHz, DDR)"]
        S1["oser10x s1"]
        S2["oser10x s2"]
        S3["oser10x s3"]
        S0["oser10x s0<br/>t_c = 0000011111"]
    end
    EB -->|t_b 10b| S1 --> OB["TLVDS_OBUF ob_b"] --> D0(["tmds_d0_p/n  (Blau)"])
    EG -->|t_g 10b| S2 --> OG["TLVDS_OBUF ob_g"] --> D1(["tmds_d1_p/n  (Grün)"])
    ER -->|t_r 10b| S3 --> OR["TLVDS_OBUF ob_r"] --> D2(["tmds_d2_p/n  (Rot)"])
    S0 --> OC["TLVDS_OBUF ob_c"] --> DC(["tmds_clk_p/n  (Takt)"])
```

So sieht der HDMI-Stecker die vier differenziellen Paare:

```
   FPGA                          HDMI-Buchse / DVI-D
   ----                          -------------------
   tmds_d2_p / tmds_d2_n  ===>   TMDS Kanal 2 : ROT     (+ nichts extra)
   tmds_d1_p / tmds_d1_n  ===>   TMDS Kanal 1 : GRÜN
   tmds_d0_p / tmds_d0_n  ===>   TMDS Kanal 0 : BLAU    (+ HSYNC/VSYNC)
   tmds_clk_p / tmds_clk_n ==>   TMDS CLOCK   : Pixeltakt
```

## K14.7 Von Zeichen zu Pixeln: `text_gen` und die Hex-Anzeige

Woher kommen die 8-Bit-Farbwerte `red/green/blue`, die der Encoder bekommt? Aus
`text_gen.v`. Dieser Core macht aus einem **Zeichen-RAM** (80×60 Zeichen), einem
**Font-ROM** (8×8-Pixel-Glyphen) und einem **Farb-RAM** ein Bild. In `miner_hdmi.v`
wird er so instanziiert:

```verilog
    wire [7:0] red, green, blue;
    wire de_t, hs_t, vs_t;
    text_gen u_txt (
        .pclk(pixel_clk), .hc(hc), .vc(vc), .de(de), .hs(hsync), .vs(vsync),
        .wclk(clk27), .we(we_r), .waddr(waddr_r), .wdata(wdata_r),
        .cwe(1'b0), .cwaddr(13'd0), .cwdata(8'd0),
        .red(red), .green(green), .blue(blue), .de_o(de_t), .hs_o(hs_t), .vs_o(vs_t)
    );
```

Links kommen die Timing-Signale (`hc/vc/de/hsync/vsync`) rein, rechts fallen Farbe
und *verzögertes* Timing (`de_t/hs_t/vs_t`) heraus – verzögert, weil `text_gen`
intern eine zweistufige Pipeline hat und das Timing „mitlaufen" muss. Im Kern von
`text_gen` wird aus Spalte/Zeile Zeichen und Pixel:

```verilog
    wire [6:0] col  = hc[9:3];   // welche der 80 Spalten (8 Pixel breit)
    wire [2:0] cpix = hc[2:0];   // welche Pixelspalte im Zeichen
    wire [6:0] row  = vc[9:3];   // welche der 60 Zeilen
    wire [2:0] rpix = vc[2:0];   // welche Pixelzeile im Zeichen
    wire [12:0] caddr = row*COLS + col;
    // ...
    cc   <= charram[caddr];              // Zeichencode an dieser Zelle
    frow <= fontrom[{cc, rpix1}];        // die 8 Pixel dieser Font-Zeile
    // ...
    wire       px  = frow[7 - cpix2];    // ist dieses Pixel gesetzt?
    wire [3:0] idx = px ? colb1[3:0] : colb1[7:4];  // Vorder- oder Hintergrundfarbe
```

Durch `hc[9:3]`/`hc[2:0]` wird die Pixelspalte in **Zeichenspalte** (÷8) und
**Pixelspalte im Zeichen** (mod 8) geteilt. Der Zeichencode `cc` adressiert zusammen
mit der Pixelzeile das Font-ROM; das gelieferte Byte `frow` ist eine 8-Pixel-Zeile
der Glyphe. Das einzelne Pixelbit `px` wählt zwischen Vordergrund- und
Hintergrundfarbe aus einer 16-Farben-Palette – und die wird zu `red/green/blue`.

**Der Text selbst** wird in `miner_hdmi.v` erzeugt. Eine kleine Funktion wandelt einen
4-Bit-Nibble in sein ASCII-Hex-Zeichen:

```verilog
    function [7:0] hexd(input [3:0] n);
        hexd = (n < 4'd10) ? (8'h30 + {4'd0,n}) : (8'h41 + {4'd0,(n - 4'd10)});
    endfunction
```

`hexd` liefert für 0…9 den Code `'0'…'9'` (0x30+n) und für 10…15 `'A'…'F'`
(0x41+n−10) – so werden Zahlen auf dem Schirm lesbar. Die Beschriftungen stehen als
feste Zeichenketten da:

```verilog
    localparam [8*34-1:0] T1       = "NANOSIPEED BITCOIN MINER  SHA-256d";
    localparam [8*35-1:0] T2       = "HEADER: BITCOIN BLOCK 125552 (DEMO)";
    localparam [8*10-1:0] S_NONCE  = "NONCE   0x";
    localparam [8*10-1:0] S_HASHES = "HASHES  0x";
    localparam [8*11-1:0] S_BEST   = "BEST ZEROS ";
    // ...
    localparam [8*21-1:0] S_TREF   = "*** TREFFER! NONCE 0x";
```

Ein kleiner **Writer** (eine eigene Mini-Zustandsmaschine mit `pc` und `ci`)
schreibt diese Texte und die Miner-Werte Zeichen für Zeichen in den Zeichen-RAM. Für
jede „Zeile" des Writers legt eine `case`-Tabelle Basisadresse, Länge und das aktuelle
Zeichen fest, z. B. die Nonce als 8 Hex-Ziffern:

```verilog
        5'd2:  begin cur_base=R7;        cur_len=6'd10; cur_char=S_NONCE[8*(10-1-ci)+:8]; end
        5'd3:  begin cur_base=R7+13'd10; cur_len=6'd8;  cur_char=hexd(m_nonce[4*(8-1-ci)+:4]); end
```

Zeile `5'd2` schreibt die feste Beschriftung „NONCE 0x", Zeile `5'd3` direkt dahinter
die 8 Hex-Ziffern von `m_nonce` – dem aktuell geprüften Nonce des Miners. Analog
folgen `m_count` (Anzahl Hashes), `m_best_zeros`/`m_best_nonce` (bestes Ergebnis),
`m_hash` (zuletzt berechneter Hash) und – wenn `m_found` gesetzt ist – die
„TREFFER!"-Zeile. Der eigentliche Schreibzugriff läuft auf `clk27`:

```verilog
    always @(posedge clk27) begin
        we_r    <= 1'b1;
        waddr_r <= cur_base + {7'd0, ci};
        wdata_r <= cur_char;
        if (ci == cur_len - 6'd1) begin
            ci <= 6'd0;
            pc <= (pc == LAST) ? 5'd0 : pc + 5'd1;
        end else ci <= ci + 6'd1;
    end
```

Der Writer läuft endlos im Kreis und hält die Anzeige damit laufend aktuell. Wichtig:
Er taktet mit `clk27` (der Miner-Domäne), die Video-Seite mit `pixel_clk` – der
Zeichen-RAM in `text_gen` hat deshalb **zwei getrennte Ports** (`wclk`-Schreibport,
`pclk`-Leseport).

## K14.8 Projektbezug: der Hash auf dem Schirm

`miner_hdmi.v` ist die **Anzeige-Hülle** um den Doppel-SHA-256-Miner aus
[K13](K13-code-bitcoin-miner.md). Der Miner wird oben im selben Modul instanziiert:

```verilog
    sha256d_miner #(.DIFFBITS(24)) u_miner (
        .clk(clk27), .rst(rst_m), .block1(B1), .const96(C96), .start_nonce(32'd0),
        .nonce(m_nonce), .hash_out(m_hash), .hash_valid(),
        .best_zeros(m_best_zeros), .best_nonce(m_best_nonce),
        .found(m_found), .found_nonce(m_found_nonce), .hash_count(m_count)
    );
```

Seine Ausgangssignale `m_nonce`, `m_hash`, `m_count`, `m_best_zeros`, `m_found` sind
genau die Werte, die der Writer aus K14.7 auf den Textschirm schreibt. Auf echter
Hardware wird das Bitstream über den HDMI-fähigen Build geflasht (Pins aus
`miner_hdmi.cst`), und der Monitor zeigt live, wie der Miner Nonces durchprobiert –
die Hash-Rate steigt, das „beste" Ergebnis verbessert sich, und bei einem Treffer
erscheint die „TREFFER!"-Zeile. Zusätzlich spiegeln sechs LEDs den Zustand:

```verilog
    assign led = ~{pll_lock, m_found, m_count[25:22]};
```

So sieht man schon an den LEDs, ob der PLL eingerastet ist, ob ein Treffer vorliegt
und – an vier mitlaufenden Zählerbits – dass überhaupt gerechnet wird. Wie HDMI,
Tastatur und SD zusammen einen „Vollcomputer" ergeben würden, ordnet
[E3](E3-grafik-tastatur-sd.md) ein.

## K14.9 ⚠️ Ehrlich: Das Timing ist das Harte

Der Verilog-Text wirkt überschaubar – aber die **physikalische** Seite ist
anspruchsvoll, und hier scheitern Nachbauten am häufigsten:

- **Serielle Rate.** Pro Pixel gehen 10 Bit über die Leitung, also das **10-fache
  des Pixeltakts**: 25,2 MHz × 10 = 252 Mbit/s **je Kanal**. Der Serializer schafft
  das nur, weil `serial_clk` = 5 × `pixel_clk` mit DDR (Doppelflanke) läuft. Stimmt
  das PLL-Verhältnis nicht exakt, ist entweder die Bildfrequenz daneben oder der
  Serializer kommt nicht mit.
- **Taktphasen.** Daten- und Taktkanal müssen zueinander passen; die Phasen des PLL/
  `CLKDIV` sind kein Zufall, sondern abgestimmt (daher die vielen PLL-Parameter in
  K14.3).
- **Zwei Taktdomänen.** Writer (`clk27`) und Video (`pixel_clk`) teilen sich den
  Zeichen-RAM – ohne die getrennten Ports gäbe es Metastabilität.
- **Monitor-Toleranz.** 640×480@60 ist der gutmütigste Modus überhaupt; fast jeder
  Monitor akzeptiert ihn. Höhere Auflösungen bräuchten höhere Takte und stoßen schnell
  an die Grenze des kleinen FPGA und seiner LVDS-Treiber.

Kurz: Die Logik ist Lehrbuch, das Timing ist Ingenieurskunst.

## K14.10 Zusammenfassung

- Ein Bild entsteht aus **zwei Zählern** (`hc`, `vc`) und drei abgeleiteten Signalen
  (`de`, `hsync`, `vsync`) – der sichtbare Bereich plus Austastlücke mit Front Porch,
  Sync und Back Porch.
- **TMDS** kodiert 8 Datenbits in 10 Übertragungsbits (`tmds_encoder`): Stufe 1
  minimiert Übergänge (XOR/XNOR), Stufe 2 gleicht den Gleichanteil über eine laufende
  Disparität aus; im Austastbereich kommen feste Steuersymbole.
- Drei Datenkanäle (Blau/Grün/Rot, Sync auf Blau) plus ein Taktkanal gehen über
  `oser10x` (Gowin `OSER10`, DDR) und `TLVDS_OBUF` als **differenzielle TMDS-Paare**
  hinaus.
- `text_gen` macht aus Zeichen-RAM + Font-ROM Pixel; `miner_hdmi.v` füllt den
  Zeichen-RAM mit der Live-Statistik des Miners (`hexd`, Beschriftungen, Writer-FSM).
- Das **Timing** (Serialrate = 10× Pixeltakt) ist der anspruchsvolle Teil.

---

*Querverweise: der angezeigte Miner in [K13 – Bitcoin-Miner](K13-code-bitcoin-miner.md),
die Einordnung von Grafik/Tastatur/SD in [E3](E3-grafik-tastatur-sd.md). Zurück zum
[Inhaltsverzeichnis](00-index.md).*
