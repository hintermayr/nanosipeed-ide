# K13 – Der SHA-256d-Bitcoin-Miner im Code

Dieser Code-Durchgang nimmt einen der ungewöhnlicheren Cores des Projekts
auseinander: einen **Bitcoin-Miner** in reinem Verilog. Er besteht aus drei
Dateien – dem SHA-256-Rechenkern `sha256.v`, dem eigentlichen Doppel-Hash-Miner
`sha256d_miner.v` und der HDMI-Demo `miner_hdmi.v`, die das Ergebnis live auf den
Bildschirm schreibt. Wie immer in Teil VIII gilt: wir zeigen den **echten
Quelltext**, zitieren die realen Signalnamen und erfinden nichts dazu.

Vorweg die ehrliche Einordnung, die auch in den Kommentaren der Dateien steht
(`sha256d_miner.v`, Zeile 16: *„Lehr-/Demozweck – der Tang Nano 20K ist viel zu
langsam für echtes Mining."*): Dies ist ein **Lehr- und Demo-Miner**. Er ist
verifiziert (er reproduziert den bekannten Hash des Bitcoin-Blocks #125552), der
Bitstream ist gebaut und aufs Board geflasht. Aber seine Hashrate ist winzig –
ein einziger SHA-256-Block braucht hier rund 65 Takte, ein echter ASIC-Miner
rechnet Billionen Hashes pro Sekunde. Es geht hier um das **Verstehen** der
Mechanik, nicht ums Geldverdienen. Dies ist keine Finanzberatung, rein technisch.

## K13.1 Was Bitcoin-Mining technisch ist

Ein Bitcoin-Block hat einen **80-Byte-Blockheader**. Mining bedeutet: man
berechnet den SHA-256-Hash dieses Headers – und zwar *zweimal hintereinander*
(SHA-256d = „double SHA-256") – und prüft, ob das Ergebnis kleiner als ein
vorgegebenes **Target** ist. Ein Hash ist genau dann kleiner als das Target, wenn
er genug **führende Nullen** hat. Da man den Hash nicht gezielt beeinflussen kann,
bleibt nur: ein Feld im Header, die **Nonce** (4 Byte), hochzählen und jedes Mal
neu hashen, bis zufällig ein Hash mit genug Nullen herauskommt. Das ist reines
Durchprobieren – „Proof of Work".

Der Header besteht laut Kommentar in `sha256d_miner.v` (Zeile 8) aus:

```
Header (80 B) = Version(4) PrevHash(32) MerkleRoot(32) Zeit(4) Bits(4) Nonce(4)
```

Nur die letzten 4 Byte (die Nonce) ändern sich beim Suchen. Genau das nutzt der
Core für eine wichtige Abkürzung, die wir gleich sehen.

## K13.2 Der SHA-256-Kern: Modulkopf

```verilog
module sha256 (
    input  wire          clk,
    input  wire          start,       // 1 Takt: Block aus `block` + `init` laden
    input  wire [511:0]  block,       // Nachrichtenblock (M0..M15, big-endian)
    input  wire [255:0]  init,        // Startzustand H0..H7 (IV oder Midstate)
    output reg           done,        // 1 Takt high, wenn `hash` gültig
    output reg  [255:0]  hash         // Ergebniszustand H0..H7
);
```

`sha256.v` verarbeitet **einen 512-Bit-Block** (das sind 16 Wörter zu 32 Bit,
`M0..M15`) pro Lauf. Der Clou ist der Eingang `init`: SHA-256 beginnt normalerweise
mit einem festen Startzustand (dem *Initialisierungsvektor*), aber hier ist der
Startzustand **einstellbar**. Das erlaubt die sogenannte Midstate-Verkettung, die
der Miner braucht (Zeile 4 der Datei). Mit `start` lädt man Block und Startzustand,
nach etwa 65 Takten geht `done` für einen Takt high und `hash` enthält das Ergebnis.

## K13.3 Die Konstanten und Hilfsfunktionen

SHA-256 ist genau spezifiziert: 64 Rundenkonstanten `K[0..63]`. Im Code stehen sie
als Nachschlagefunktion:

```verilog
    function [31:0] kconst(input [5:0] t);
        case (t)
            6'd0:kconst=32'h428a2f98; 6'd1:kconst=32'h71374491; 6'd2:kconst=32'hb5c0fbcf; 6'd3:kconst=32'he9b5dba5;
            ...
            6'd60:kconst=32'h90befffa; 6'd61:kconst=32'ha4506ceb; 6'd62:kconst=32'hbef9a3f7; 6'd63:kconst=32'hc67178f2;
            default: kconst = 32'h0;
        endcase
    endfunction
```

Diese 64 Hexwerte sind keine Zufallszahlen: sie sind die Nachkommastellen der
Kubikwurzeln der ersten 64 Primzahlen – so steht es im SHA-256-Standard. Darunter
folgen die **Bit-Funktionen**, das Herz des Algorithmus. Zuerst die Rotation nach
rechts:

```verilog
    function [31:0] ror(input [31:0] x, input [4:0] n);
        ror = (x >> n) | (x << (6'd32 - n));
    endfunction
    function [31:0] bsig0(input [31:0] x); bsig0 = ror(x,2) ^ ror(x,13) ^ ror(x,22); endfunction
    function [31:0] bsig1(input [31:0] x); bsig1 = ror(x,6) ^ ror(x,11) ^ ror(x,25); endfunction
    function [31:0] ssig0(input [31:0] x); ssig0 = ror(x,7) ^ ror(x,18) ^ (x >> 3);  endfunction
    function [31:0] ssig1(input [31:0] x); ssig1 = ror(x,17) ^ ror(x,19) ^ (x >> 10); endfunction
    function [31:0] ch  (input [31:0] e, input [31:0] f, input [31:0] g); ch  = (e & f) ^ (~e & g); endfunction
    function [31:0] maj (input [31:0] a, input [31:0] b, input [31:0] c); maj = (a & b) ^ (a & c) ^ (b & c); endfunction
```

Das sind exakt die sechs Funktionen aus der SHA-256-Spezifikation:

- `bsig0`/`bsig1` sind die „großen Sigmas" (Σ₀, Σ₁) – drei Rotationen verodert.
- `ssig0`/`ssig1` sind die „kleinen Sigmas" (σ₀, σ₁) – zwei Rotationen plus eine
  Rechtsverschiebung. Sie mischen den Nachrichtenfahrplan (Schedule).
- `ch` (Choose): Bit für Bit wählt `e` aus, ob `f` oder `g` durchkommt.
- `maj` (Majority): liefert pro Bit die Mehrheit von `a`, `b`, `c`.

Alle verknüpfen nur XOR, UND, NICHT und Shifts – darum lässt sich SHA-256 so
schön in Hardware gießen. Jede dieser Funktionen ist reine Kombinatorik.

## K13.4 Die Arbeitsvariablen und die Runde

```verilog
    reg [31:0] w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w12,w13,w14,w15;
    reg [31:0] a,b,c,d,e,f,g,h;
    reg [31:0] h0,h1,h2,h3,h4,h5,h6,h7;   // gemerkter Startzustand (für Addition am Ende)
    reg [6:0]  round;                      // 0..64
    reg        busy;
```

`a..h` sind die acht 32-Bit-**Arbeitsvariablen**, die über 64 Runden durchgeknetet
werden. `w0..w15` ist ein **gleitendes Fenster** über den Nachrichtenfahrplan: statt
alle 64 Schedule-Wörter zu speichern, hält der Code nur 16 vor und schiebt sie
weiter. `h0..h7` merkt sich den Startzustand, denn am Ende wird er wieder
aufaddiert. `round` zählt 0 bis 64.

Die eigentliche Rundenrechnung steht als drei kombinatorische `wire`:

```verilog
    wire [31:0] nw = ssig1(w14) + w9 + ssig0(w1) + w0;      // nächstes Schedule-Wort (W[t+16])
    wire [31:0] t1 = h + bsig1(e) + ch(e,f,g) + kconst(round[5:0]) + w0;
    wire [31:0] t2 = bsig0(a) + maj(a,b,c);
```

- `nw` erzeugt das **nächste Fahrplanwort** aus vier schon vorhandenen – genau die
  Rekursion `W[t] = σ₁(W[t-2]) + W[t-7] + σ₀(W[t-15]) + W[t-16]` der Spezifikation.
- `t1` und `t2` sind die beiden Zwischensummen jeder Kompressionsrunde. `t1`
  mischt `h`, Σ₁(e), Choose, die Rundenkonstante und das aktuelle Schedule-Wort
  `w0`; `t2` ist Σ₀(a) + Majority.

Wie diese Werte die Variablen umschichten, zeigt das folgende Diagramm.

```mermaid
flowchart TB
    subgraph Rundenlogik
        E["e,f,g"] --> CH["ch(e,f,g)"]
        E2["e"] --> BS1["bsig1(e)"]
        A["a,b,c"] --> MAJ["maj(a,b,c)"]
        A2["a"] --> BS0["bsig0(a)"]
        K["kconst(round)"] --> T1
        W["w0 (Schedule)"] --> T1
        H["h"] --> T1
        CH --> T1["t1 = h + bsig1(e) + ch + K + w0"]
        BS1 --> T1
        BS0 --> T2["t2 = bsig0(a) + maj"]
        MAJ --> T2
    end
    T1 --> NA["a' = t1 + t2"]
    T1 --> NE["e' = d + t1"]
    NA --> SHIFTA["a..d schieben:<br/>d&lt;-c, c&lt;-b, b&lt;-a"]
    NE --> SHIFTE["e..h schieben:<br/>h&lt;-g, g&lt;-f, f&lt;-e"]
```

## K13.5 Die getaktete Zustandsmaschine des Hashers

```verilog
    always @(posedge clk) begin
        done <= 1'b0;
        if (start) begin
            // Block + Startzustand laden
            {w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w12,w13,w14,w15} <= block;
            h0<=init[255:224]; h1<=init[223:192]; h2<=init[191:160]; h3<=init[159:128];
            h4<=init[127:96];  h5<=init[95:64];   h6<=init[63:32];   h7<=init[31:0];
            a<=init[255:224];  b<=init[223:192];  c<=init[191:160];  d<=init[159:128];
            e<=init[127:96];   f<=init[95:64];    g<=init[63:32];    h<=init[31:0];
            round <= 0;
            busy  <= 1'b1;
        end else if (busy) begin
```

Mit `start` wird der 512-Bit-`block` in die 16 Fensterwörter verteilt, und der
Startzustand `init` landet **doppelt**: in `h0..h7` (zum Merken) und in `a..h` (als
Arbeitskopie). Danach `busy=1`, die Maschine läuft.

```verilog
            if (round == 7'd64) begin
                // Endaddition: H_i += Arbeitsvariablen
                hash <= { h0+a, h1+b, h2+c, h3+d, h4+e, h5+f, h6+g, h7+h };
                done <= 1'b1;
                busy <= 1'b0;
            end else begin
                // eine Kompressionsrunde
                h<=g; g<=f; f<=e; e<=d + t1;
                d<=c; c<=b; b<=a; a<=t1 + t2;
                // Fenster weiterschieben, neues Wort hinten einfügen
                w0<=w1; w1<=w2; w2<=w3; w3<=w4; w4<=w5; w5<=w6; w6<=w7; w7<=w8;
                w8<=w9; w9<=w10; w10<=w11; w11<=w12; w12<=w13; w13<=w14; w14<=w15; w15<=nw;
                round <= round + 7'd1;
            end
```

Dies ist ein **iterativer** Kern: **eine Runde pro Takt**, keine entrollte
Pipeline. Pro Takt (`round` 0..63) passiert dreierlei:

1. Die Variablen rücken weiter: `h<=g`, `g<=f`, ... – nur `a` und `e` bekommen die
   neuen Werte `t1+t2` bzw. `d+t1`. Das ist die klassische SHA-256-Kompression.
2. Das Fahrplanfenster schiebt eine Position nach vorn, hinten kommt `nw` rein.
3. `round` zählt hoch.

Bei `round == 64` folgt die **Endaddition**: der gemerkte Startzustand `h0..h7`
wird auf die Arbeitsvariablen addiert und als `hash` ausgegeben, `done` geht high.
Macht 64 Rundentakte plus Lade- und Abschlusstakt – rund 65 Takte je Block, wie im
Dateikopf vermerkt. Das sind keine 170 Zeilen wie bei der CPU in
[K1](K1-code-rv32i.md), sondern unter 90 – und doch ein vollständiger
SHA-256-Block.

## K13.6 SHA-256d: der Miner verschaltet drei Hashes

Jetzt zum eigentlichen Miner `sha256d_miner.v`. Er benutzt **einen einzigen**
`sha256`-Kern und schaltet ihn per Zustandsmaschine mehrfach hintereinander.

```verilog
module sha256d_miner #(
    parameter integer DIFFBITS = 20        // so viele niederwertige Null-Bits = „Treffer"
) (
    input  wire          clk,
    input  wire          rst,              // 1 Takt: neu starten (Midstate neu rechnen)
    input  wire [511:0]  block1,           // Header-Bytes 0..63 (big-endian)
    input  wire [95:0]   const96,          // Header-Bytes 64..75 (Merkle-Rest, Zeit, Bits)
    input  wire [31:0]   start_nonce,      // Start-Nonce (Header-Wort, big-endian)

    output reg  [31:0]   nonce,            // aktuell geprüfte Nonce
    output reg  [255:0]  hash_out,         // zuletzt berechneter Doppel-Hash (roh, H0..H7)
    output reg           hash_valid,       // 1 Takt high je fertiger Nonce
    output reg  [6:0]    best_zeros,       // bestes Ergebnis: Null-Bits (Anzeige)
    output reg  [31:0]   best_nonce,
    output reg           found,            // DIFFBITS erreicht
    output reg  [31:0]   found_nonce,
    output reg  [47:0]   hash_count        // Anzahl berechneter Hashes
);
```

Der Parameter `DIFFBITS` ist die **Schwierigkeit**: so viele niederwertige
Null-Bits muss der Hash haben, damit es als „Treffer" zählt. Der Header kommt
aufgeteilt rein: `block1` (die konstanten ersten 64 Byte), `const96` (die nächsten
12 Byte) und die Nonce, die der Core selbst durchzählt.

Darunter der feste SHA-256-Initialisierungsvektor und der geteilte Kern:

```verilog
    localparam [255:0] IV = 256'h6a09e667_bb67ae85_3c6ef372_a54ff53a_510e527f_9b05688c_1f83d9ab_5be0cd19;

    // --- SHA-256-Kern (geteilt) ---
    reg          core_start;
    reg  [511:0] core_block;
    reg  [255:0] core_init;
    wire         core_done;
    wire [255:0] core_hash;
    sha256 u_core(.clk(clk), .start(core_start), .block(core_block),
                  .init(core_init), .done(core_done), .hash(core_hash));

    reg [255:0] midstate;
    reg [255:0] hash1;
```

`IV` ist exakt der Standard-Startzustand von SHA-256. `u_core` ist die **einzige**
Instanz von `sha256` – je nachdem, was `core_block` und `core_init` gerade enthalten,
rechnet sie Midstate, Stufe 1 oder Stufe 2.

## K13.7 Die Midstate-Abkürzung und das Padding

Der Header ist 80 Byte lang, SHA-256 arbeitet in 64-Byte-Blöcken. Mit Padding
werden daraus zwei Blöcke. Der erste Block (Bytes 0..63) enthält **keine Nonce**,
ist also für alle Nonces identisch. Darum wird er **nur einmal** berechnet – das
Zwischenergebnis heißt `midstate`. Pro Nonce bleiben dann nur noch zwei Blöcke zu
rechnen. Die Nachrichtenblöcke werden als kombinatorische `wire` zusammengesetzt:

```verilog
    // block2: 16 Byte Headerrest (const96 + nonce) + 0x80-Padding + Länge 640 Bit (0x280)
    wire [511:0] block2 = { const96, nonce,
                            32'h80000000, 32'h0,32'h0,32'h0,32'h0,32'h0,
                            32'h0,32'h0,32'h0,32'h0,32'h0, 32'h00000280 };
    // final: 32-Byte-hash1 + 0x80-Padding + Länge 256 Bit (0x100)
    wire [511:0] finalb = { hash1,
                            32'h80000000, 32'h0,32'h0,32'h0,32'h0,32'h0,32'h0,
                            32'h00000100 };
```

Beides folgt dem SHA-256-Padding-Schema: Nach den Nutzdaten kommt ein gesetztes
Bit (`0x80000000`), dann Nullen, am Ende die Nachrichtenlänge in Bits. Für `block2`
sind das 640 Bit (`0x280` = die vollen 80 Byte Header), für `finalb` 256 Bit
(`0x100` = der 32-Byte-Hash der ersten Runde).

Die Bewertung des Ergebnisses übernimmt eine kleine Funktion, die zählt, wie viele
niederwertige Bits null sind:

```verilog
    function [6:0] count_tz(input [63:0] x);
        integer i; reg stop;
        begin
            count_tz = 7'd64; stop = 1'b0;
            for (i = 0; i < 64; i = i + 1)
                if (!stop && x[i]) begin count_tz = i[6:0]; stop = 1'b1; end
        end
    endfunction
```

`count_tz` (count trailing zeros) läuft von Bit 0 aufwärts und stoppt beim ersten
gesetzten Bit; der Index ist dann die Anzahl führender Null-Bits. Warum
*niederwertige* Bits für *führende* Nullen? Weil Bitcoin den Hash byteverdreht
anzeigt – der Kommentar in Zeile 14/15 der Datei erklärt genau das. Wer sich fragt,
wie aus Bits Hex-Nullen werden, findet die Grundlagen in
[G2 – Zahlensysteme](G2-zahlensysteme.md).

## K13.8 Die Miner-Zustandsmaschine

```verilog
    localparam S_MID0=0, S_MID1=1, S_H10=2, S_H11=3, S_H20=4, S_H21=5, S_CHECK=6;
    reg [2:0] state;
    ...
    always @(posedge clk) begin
        core_start <= 1'b0;
        hash_valid <= 1'b0;

        if (rst) begin
            state      <= S_MID0;
            nonce      <= start_nonce;
            best_zeros <= 7'd0;
            best_nonce <= 32'd0;
            found      <= 1'b0;
            found_nonce<= 32'd0;
            hash_count <= 48'd0;
        end else case (state)
            S_MID0: begin core_block<=block1; core_init<=IV;       core_start<=1'b1; state<=S_MID1; end
            S_MID1: if (core_done) begin midstate<=core_hash;                        state<=S_H10;  end
            S_H10:  begin core_block<=block2; core_init<=midstate;  core_start<=1'b1; state<=S_H11;  end
            S_H11:  if (core_done) begin hash1<=core_hash;                           state<=S_H20;  end
            S_H20:  begin core_block<=finalb; core_init<=IV;        core_start<=1'b1; state<=S_H21;  end
            S_H21:  if (core_done) begin hash_out<=core_hash; hash_valid<=1'b1;       state<=S_CHECK;end
```

Die FSM hat sieben Zustände. Nach `rst` berechnet sie zuerst den **Midstate**
(`S_MID0`/`S_MID1`: `block1` mit `IV`). Danach wiederholt sich pro Nonce ein Dreier-
bzw. Zweierschritt:

- `S_H10`/`S_H11`: **Stufe 1** – `block2` (mit Nonce) startet auf dem `midstate`,
  Ergebnis in `hash1`.
- `S_H20`/`S_H21`: **Stufe 2** – `finalb` (= `hash1` + Padding) startet auf dem
  festen `IV`. Das ist der zweite SHA-256 des Doppel-Hashes. Ergebnis in `hash_out`,
  `hash_valid` pulst einen Takt.

Man sieht die Midstate-Ersparnis direkt: `S_MID0/1` laufen nach `rst` nur einmal,
die Schleife pro Nonce betritt nur noch `S_H10`.

```verilog
            S_CHECK: begin
                // Bewertung des zuletzt in hash_out abgelegten Hashes
                if (count_tz(hash_out[63:0]) > best_zeros) begin
                    best_zeros <= count_tz(hash_out[63:0]);
                    best_nonce <= nonce;
                end
                if (hash_out[DIFFBITS-1:0] == {DIFFBITS{1'b0}} && !found) begin
                    found       <= 1'b1;
                    found_nonce <= nonce;
                end
                hash_count <= hash_count + 48'd1;
                nonce      <= nonce + 32'd1;
                state      <= S_H10;   // nächste Nonce (Midstate bleibt gültig)
            end
            default: state <= S_MID0;
        endcase
    end
```

`S_CHECK` ist der **Vergleich**. Er tut drei Dinge: Er merkt sich das bisher beste
Ergebnis (`best_zeros`/`best_nonce`), falls dieser Hash mehr Null-Bits hat als alle
vorherigen. Er prüft den eigentlichen Treffer: sind die untersten `DIFFBITS` Bits
alle null (`hash_out[DIFFBITS-1:0] == {DIFFBITS{1'b0}}`), wird `found` gesetzt und
`found_nonce` festgehalten. Dann zählt er `hash_count` und `nonce` hoch und springt
zurück nach `S_H10` – die nächste Nonce, der Midstate bleibt gültig.

```mermaid
stateDiagram-v2
    [*] --> S_MID0 : rst (nonce = start_nonce)
    S_MID0 --> S_MID1 : block1, IV -> core_start
    S_MID1 --> S_H10 : core_done, midstate = hash
    S_H10 --> S_H11 : block2(nonce), midstate -> core_start
    S_H11 --> S_H20 : core_done, hash1 = hash
    S_H20 --> S_H21 : finalb, IV -> core_start
    S_H21 --> S_CHECK : core_done, hash_out = hash
    S_CHECK --> S_H10 : zaehlen & vergleichen,<br/>nonce = nonce + 1
    note right of S_CHECK
        count_tz > best_zeros -> best merken
        untere DIFFBITS Bits == 0 -> found
    end note
```

Das ist die ganze Mining-Schleife: **Nonce setzen → doppelt hashen → vergleichen →
nächste Nonce**. Genau wie ein echter Miner, nur eben eine Nonce nach der anderen
statt Milliarden parallel.

## K13.9 Die HDMI-Anzeige im Überblick

`miner_hdmi.v` ist die vorzeigbare Demo: sie instanziiert den Miner und schreibt
seinen Zustand als Text auf einen 640x480-HDMI-Bildschirm. Das Videoprinzip
(PLL, Pixeltakt, TMDS) ist dasselbe wie bei der Textkonsole in
[E3 – Grafik, Tastatur, SD](E3-grafik-tastatur-sd.md); wir zeigen hier nur, wie
die **Miner-Zahlen auf den Schirm kommen**.

Zuerst der fest verdrahtete Demo-Header – der echte Bitcoin-Block #125552:

```verilog
    // Header Bitcoin-Block #125552 (kanonischer Demo-Vektor)
    localparam [511:0] B1  = 512'h01000000_81cd02ab_7e569e8b_cd9317e2_fe99f2de_44d49ab2_b8851ba4_a3080000_00000000_e320b6c2_fffc8d75_0423db8b_1eb942ae_710e951e_d797f7af_fc8892b0;
    localparam [95:0]  C96 = 96'hf1fc122b_c7f5d74d_f2b9441a;
    ...
    sha256d_miner #(.DIFFBITS(24)) u_miner (
        .clk(clk27), .rst(rst_m), .block1(B1), .const96(C96), .start_nonce(32'd0),
        .nonce(m_nonce), .hash_out(m_hash), .hash_valid(),
        .best_zeros(m_best_zeros), .best_nonce(m_best_nonce),
        .found(m_found), .found_nonce(m_found_nonce), .hash_count(m_count)
    );
```

Der Miner läuft mit `DIFFBITS(24)` und sucht ab `start_nonce = 0`. Weil es der
echte Block #125552 ist, ist seine „richtige" Nonce bekannt – so lässt sich prüfen,
dass der Core korrekt rechnet (daher: verifiziert).

Die Ausgaben werden Stück für Stück in einen Zeichen-RAM geschrieben. Ein kleiner
Programmzähler `pc` (0..18) schreibt Zeile für Zeile Beschriftungen und Zahlen. Die
Zahlen werden als Hex dargestellt – dafür die Hilfsfunktion `hexd`:

```verilog
    function [7:0] hexd(input [3:0] n);
        hexd = (n < 4'd10) ? (8'h30 + {4'd0,n}) : (8'h41 + {4'd0,(n - 4'd10)});
    endfunction
```

`hexd` wandelt ein 4-Bit-Nibble in das ASCII-Zeichen `'0'..'9'` bzw. `'A'..'F'`.
Die Beschriftungen stehen als feste Strings, z. B.:

```verilog
    localparam [8*34-1:0] T1       = "NANOSIPEED BITCOIN MINER  SHA-256d";
    localparam [8*35-1:0] T2       = "HEADER: BITCOIN BLOCK 125552 (DEMO)";
    localparam [8*10-1:0] S_NONCE  = "NONCE   0x";
    localparam [8*10-1:0] S_HASHES = "HASHES  0x";
    localparam [8*11-1:0] S_BEST   = "BEST ZEROS ";
    localparam [8*21-1:0] S_TREF   = "*** TREFFER! NONCE 0x";
```

Pro `pc`-Schritt wählt ein kombinatorischer `case` Basisadresse, Länge und Zeichen.
Ein paar Beispiele aus dem großen `case`:

```verilog
        5'd2:  begin cur_base=R7;        cur_len=6'd10; cur_char=S_NONCE[8*(10-1-ci)+:8]; end
        5'd3:  begin cur_base=R7+13'd10; cur_len=6'd8;  cur_char=hexd(m_nonce[4*(8-1-ci)+:4]); end
        ...
        5'd11: begin cur_base=R10+13'd7;  cur_len=6'd8; cur_char=hexd(m_hash[255-4*ci-:4]); end
        5'd12: begin cur_base=R10+13'd15; cur_len=6'd8; cur_char=hexd(m_hash[223-4*ci-:4]); end
        ...
        5'd16: begin cur_base=R12;        cur_len=6'd21; cur_char=m_found?S_TREF[8*(21-1-ci)+:8]:8'h20; end
```

Schritt 2 schreibt die Beschriftung „NONCE 0x", Schritt 3 direkt dahinter die 8
Hex-Ziffern der aktuellen `m_nonce`. Schritt 11/12 zeigen die oberen Wörter des
`m_hash`, und Schritt 16 blendet den Text „*** TREFFER! NONCE 0x" nur ein, wenn
`m_found` gesetzt ist – sonst Leerzeichen (`8'h20`).

Der so erzeugte Zeichenstrom geht in den Textgenerator und von dort über drei
`tmds_encoder` und die Serialisierer `oser10x` an die LVDS-Ausgänge – das ist das
übliche HDMI-Backend, hier nur kurz der Vollständigkeit halber:

```verilog
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hs_t), .c1(vs_t), .de(de_t), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_r));
```

Zur Not reicht auch der Blick auf die Platine: die untersten LEDs spiegeln den
Fortschritt. `assign led = ~{pll_lock, m_found, m_count[25:22]};` – ein paar Bits
des Hash-Zählers blinken also sichtbar mit, und `m_found` leuchtet beim Treffer.

## K13.10 Zusammenfassung

- `sha256.v` rechnet **einen SHA-256-Block iterativ**, eine Runde pro Takt (~65
  Takte), mit den echten Konstanten `kconst`, den Funktionen `bsig0/1`, `ssig0/1`,
  `ch`, `maj` und dem gleitenden Fahrplanfenster `w0..w15`. Der einstellbare
  Startzustand `init` ist der Schlüssel zur Midstate-Verkettung.
- `sha256d_miner.v` verschaltet **einen** Kern per FSM zu **SHA-256d**:
  `midstate` einmal, dann pro Nonce `hash1` und `hash_out`, Vergleich in `S_CHECK`
  gegen `DIFFBITS` niederwertige Null-Bits, Signal `found`.
- `miner_hdmi.v` zeigt Nonce, Hash-Zähler, bestes Ergebnis und den Live-Hash als
  Text über HDMI und setzt beim Treffer den „TREFFER"-Hinweis.
- **Projektfakt, ehrlich:** verifiziert gegen Block #125552, Bitstream gebaut und
  geflasht – aber ein Lehr-/Demo-Miner. Die Hashrate ist gegen echte ASICs
  verschwindend; der Wert liegt im Verstehen, nicht im Mining.

Verwandte Themen: das HDMI-/Grafik-Backend in
[E3 – Grafik, Tastatur, SD](E3-grafik-tastatur-sd.md) und die Zahlensysteme (Hex,
Bits, führende Nullen) in [G2 – Zahlensysteme](G2-zahlensysteme.md).

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
