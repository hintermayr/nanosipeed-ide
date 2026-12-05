# K13 – The SHA-256d Bitcoin Miner in Code

This code walkthrough takes apart one of the more unusual cores of the project:
a **Bitcoin miner** in pure Verilog. It consists of three
files – the SHA-256 compute core `sha256.v`, the actual double-hash miner
`sha256d_miner.v` and the HDMI demo `miner_hdmi.v`, which writes the result live onto the
screen. As always in Part VIII: we show the **real source
code**, quote the real signal names and invent nothing.

First, the honest classification that is also stated in the comments of the files
(`sha256d_miner.v`, line 16: *"Teaching/demo purposes – the Tang Nano 20K is far too
slow for real mining."*): this is a **teaching and demo miner**. It is
verified (it reproduces the known hash of Bitcoin block #125552), the
bitstream is built and flashed onto the board. But its hash rate is tiny –
a single SHA-256 block takes about 65 clocks here, whereas a real ASIC miner
computes trillions of hashes per second. The point here is **understanding** the
mechanics, not making money. This is not financial advice, purely technical.

## K13.1 What Bitcoin mining is, technically

A Bitcoin block has an **80-byte block header**. Mining means: you
compute the SHA-256 hash of this header – and indeed *twice in a row*
(SHA-256d = "double SHA-256") – and check whether the result is smaller than a
given **target**. A hash is smaller than the target exactly when
it has enough **leading zeros**. Since you cannot influence the hash deliberately,
all that remains is: to count up a field in the header, the **nonce** (4 bytes), and to hash
anew each time until, by chance, a hash with enough zeros comes out. This is pure
trial and error – "proof of work".

According to the comment in `sha256d_miner.v` (line 8), the header consists of:

```
Header (80 B) = Version(4) PrevHash(32) MerkleRoot(32) Zeit(4) Bits(4) Nonce(4)
```

Only the last 4 bytes (the nonce) change during the search. The core exploits exactly this
for an important shortcut, which we will see shortly.

## K13.2 The SHA-256 core: module header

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

`sha256.v` processes **one 512-bit block** (that is 16 words of 32 bits,
`M0..M15`) per run. The clou is the `init` input: SHA-256 normally begins
with a fixed start state (the *initialization vector*), but here the
start state is **adjustable**. This enables the so-called midstate chaining that
the miner needs (line 4 of the file). With `start` you load block and start state,
after about 65 clocks `done` goes high for one clock and `hash` contains the result.

## K13.3 The constants and helper functions

SHA-256 is precisely specified: 64 round constants `K[0..63]`. In the code they appear
as a lookup function:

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

These 64 hex values are not random numbers: they are the fractional parts of the
cube roots of the first 64 prime numbers – as stated in the SHA-256 standard. Below
come the **bit functions**, the heart of the algorithm. First the rotation to the
right:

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

These are exactly the six functions from the SHA-256 specification:

- `bsig0`/`bsig1` are the "big sigmas" (Σ₀, Σ₁) – three rotations XORed together.
- `ssig0`/`ssig1` are the "small sigmas" (σ₀, σ₁) – two rotations plus one
  right shift. They mix the message schedule.
- `ch` (choose): bit by bit, `e` selects whether `f` or `g` comes through.
- `maj` (majority): yields per bit the majority of `a`, `b`, `c`.

They combine only XOR, AND, NOT and shifts – which is why SHA-256 can be cast so
nicely into hardware. Each of these functions is pure combinational logic.

## K13.4 The working variables and the round

```verilog
    reg [31:0] w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w12,w13,w14,w15;
    reg [31:0] a,b,c,d,e,f,g,h;
    reg [31:0] h0,h1,h2,h3,h4,h5,h6,h7;   // gemerkter Startzustand (für Addition am Ende)
    reg [6:0]  round;                      // 0..64
    reg        busy;
```

`a..h` are the eight 32-bit **working variables** that are kneaded through
64 rounds. `w0..w15` is a **sliding window** over the message schedule: instead of
storing all 64 schedule words, the code keeps only 16 and shifts them
along. `h0..h7` remembers the start state, because at the end it is added
back in. `round` counts 0 to 64.

The actual round computation is expressed as three combinational `wire`s:

```verilog
    wire [31:0] nw = ssig1(w14) + w9 + ssig0(w1) + w0;      // nächstes Schedule-Wort (W[t+16])
    wire [31:0] t1 = h + bsig1(e) + ch(e,f,g) + kconst(round[5:0]) + w0;
    wire [31:0] t2 = bsig0(a) + maj(a,b,c);
```

- `nw` produces the **next schedule word** from four already present ones – exactly
  the recursion `W[t] = σ₁(W[t-2]) + W[t-7] + σ₀(W[t-15]) + W[t-16]` of the specification.
- `t1` and `t2` are the two intermediate sums of each compression round. `t1`
  mixes `h`, Σ₁(e), choose, the round constant and the current schedule word
  `w0`; `t2` is Σ₀(a) + majority.

The following diagram shows how these values shuffle the variables around.

```mermaid
flowchart TB
    subgraph Round logic
        E["e,f,g"] --> CH["ch(e,f,g)"]
        E2["e"] --> BS1["bsig1(e)"]
        A["a,b,c"] --> MAJ["maj(a,b,c)"]
        A2["a"] --> BS0["bsig0(a)"]
        K["kconst(round)"] --> T1
        W["w0 (schedule)"] --> T1
        H["h"] --> T1
        CH --> T1["t1 = h + bsig1(e) + ch + K + w0"]
        BS1 --> T1
        BS0 --> T2["t2 = bsig0(a) + maj"]
        MAJ --> T2
    end
    T1 --> NA["a' = t1 + t2"]
    T1 --> NE["e' = d + t1"]
    NA --> SHIFTA["shift a..d:<br/>d&lt;-c, c&lt;-b, b&lt;-a"]
    NE --> SHIFTE["shift e..h:<br/>h&lt;-g, g&lt;-f, f&lt;-e"]
```

## K13.5 The hasher's clocked state machine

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

With `start`, the 512-bit `block` is distributed into the 16 window words, and the
start state `init` lands **twice**: in `h0..h7` (for remembering) and in `a..h` (as the
working copy). Then `busy=1`, the machine runs.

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

This is an **iterative** core: **one round per clock**, no unrolled
pipeline. Per clock (`round` 0..63) three things happen:

1. The variables move along: `h<=g`, `g<=f`, ... – only `a` and `e` receive the
   new values `t1+t2` and `d+t1`, respectively. This is the classic SHA-256 compression.
2. The schedule window shifts one position forward, `nw` enters at the back.
3. `round` counts up.

At `round == 64` the **final addition** follows: the remembered start state `h0..h7`
is added onto the working variables and output as `hash`, `done` goes high.
That makes 64 round clocks plus a load and a completion clock – around 65 clocks per block, as
noted in the file header. That is not 170 lines as for the CPU in
[K1](K1-code-rv32i.md), but under 90 – and yet a complete
SHA-256 block.

## K13.6 SHA-256d: the miner chains three hashes

Now to the actual miner `sha256d_miner.v`. It uses **a single**
`sha256` core and switches it through multiple passes in a row via a state machine.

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

The `DIFFBITS` parameter is the **difficulty**: that many low-order
zero bits must the hash have for it to count as a "hit". The header comes in
split up: `block1` (the constant first 64 bytes), `const96` (the next
12 bytes) and the nonce, which the core counts up itself.

Below that, the fixed SHA-256 initialization vector and the shared core:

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

`IV` is exactly the standard start state of SHA-256. `u_core` is the **only**
instance of `sha256` – depending on what `core_block` and `core_init` currently contain,
it computes the midstate, stage 1 or stage 2.

## K13.7 The midstate shortcut and the padding

The header is 80 bytes long, SHA-256 works in 64-byte blocks. With padding
this becomes two blocks. The first block (bytes 0..63) contains **no nonce**,
so it is identical for all nonces. It is therefore computed **only once** – the
intermediate result is called `midstate`. Per nonce, only two blocks remain to be
computed. The message blocks are assembled as combinational `wire`s:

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

Both follow the SHA-256 padding scheme: after the payload comes a set
bit (`0x80000000`), then zeros, and at the end the message length in bits. For `block2`
that is 640 bits (`0x280` = the full 80 bytes of header), for `finalb` 256 bits
(`0x100` = the 32-byte hash of the first round).

The evaluation of the result is handled by a small function that counts how many
low-order bits are zero:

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

`count_tz` (count trailing zeros) runs upward from bit 0 and stops at the first
set bit; the index is then the number of leading zero bits. Why
*low-order* bits for *leading* zeros? Because Bitcoin displays the hash byte-reversed
– the comment in lines 14/15 of the file explains exactly that. If you wonder
how bits become hex zeros, you will find the basics in
[G2 – Number Systems](G2-zahlensysteme.md).

## K13.8 The miner state machine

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

The FSM has seven states. After `rst` it first computes the **midstate**
(`S_MID0`/`S_MID1`: `block1` with `IV`). After that, per nonce, a three-step
or two-step sequence repeats:

- `S_H10`/`S_H11`: **stage 1** – `block2` (with nonce) starts on the `midstate`,
  result into `hash1`.
- `S_H20`/`S_H21`: **stage 2** – `finalb` (= `hash1` + padding) starts on the
  fixed `IV`. This is the second SHA-256 of the double hash. Result in `hash_out`,
  `hash_valid` pulses for one clock.

You can see the midstate saving directly: `S_MID0/1` run only once after `rst`,
the per-nonce loop enters only `S_H10`.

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

`S_CHECK` is the **comparison**. It does three things: it remembers the best result so far
(`best_zeros`/`best_nonce`) if this hash has more zero bits than all
previous ones. It checks for the actual hit: if the lowest `DIFFBITS` bits
are all zero (`hash_out[DIFFBITS-1:0] == {DIFFBITS{1'b0}}`), `found` is set and
`found_nonce` is held. Then it counts up `hash_count` and `nonce` and jumps
back to `S_H10` – the next nonce, the midstate remains valid.

```mermaid
stateDiagram-v2
    [*] --> S_MID0 : rst (nonce = start_nonce)
    S_MID0 --> S_MID1 : block1, IV -> core_start
    S_MID1 --> S_H10 : core_done, midstate = hash
    S_H10 --> S_H11 : block2(nonce), midstate -> core_start
    S_H11 --> S_H20 : core_done, hash1 = hash
    S_H20 --> S_H21 : finalb, IV -> core_start
    S_H21 --> S_CHECK : core_done, hash_out = hash
    S_CHECK --> S_H10 : count & compare,<br/>nonce = nonce + 1
    note right of S_CHECK
        count_tz > best_zeros -> remember best
        low DIFFBITS bits == 0 -> found
    end note
```

That is the entire mining loop: **set nonce → hash twice → compare →
next nonce**. Just like a real miner, only one nonce after the other
instead of billions in parallel.

## K13.9 The HDMI display at a glance

`miner_hdmi.v` is the presentable demo: it instantiates the miner and writes
its state as text onto a 640x480 HDMI screen. The video principle
(PLL, pixel clock, TMDS) is the same as for the text console in
[E3 – Graphics, Keyboard, SD](E3-grafik-tastatur-sd.md); here we show only how
the **miner numbers get onto the screen**.

First the hard-wired demo header – the real Bitcoin block #125552:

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

The miner runs with `DIFFBITS(24)` and searches from `start_nonce = 0`. Because it is the
real block #125552, its "correct" nonce is known – so it can be verified
that the core computes correctly (hence: verified).

The outputs are written piece by piece into a character RAM. A small
program counter `pc` (0..18) writes labels and numbers line by line. The
numbers are shown as hex – for that, the helper function `hexd`:

```verilog
    function [7:0] hexd(input [3:0] n);
        hexd = (n < 4'd10) ? (8'h30 + {4'd0,n}) : (8'h41 + {4'd0,(n - 4'd10)});
    endfunction
```

`hexd` converts a 4-bit nibble into the ASCII character `'0'..'9'` or `'A'..'F'`.
The labels are stored as fixed strings, e.g.:

```verilog
    localparam [8*34-1:0] T1       = "NANOSIPEED BITCOIN MINER  SHA-256d";
    localparam [8*35-1:0] T2       = "HEADER: BITCOIN BLOCK 125552 (DEMO)";
    localparam [8*10-1:0] S_NONCE  = "NONCE   0x";
    localparam [8*10-1:0] S_HASHES = "HASHES  0x";
    localparam [8*11-1:0] S_BEST   = "BEST ZEROS ";
    localparam [8*21-1:0] S_TREF   = "*** TREFFER! NONCE 0x";
```

For each `pc` step, a combinational `case` selects base address, length and character.
A few examples from the large `case`:

```verilog
        5'd2:  begin cur_base=R7;        cur_len=6'd10; cur_char=S_NONCE[8*(10-1-ci)+:8]; end
        5'd3:  begin cur_base=R7+13'd10; cur_len=6'd8;  cur_char=hexd(m_nonce[4*(8-1-ci)+:4]); end
        ...
        5'd11: begin cur_base=R10+13'd7;  cur_len=6'd8; cur_char=hexd(m_hash[255-4*ci-:4]); end
        5'd12: begin cur_base=R10+13'd15; cur_len=6'd8; cur_char=hexd(m_hash[223-4*ci-:4]); end
        ...
        5'd16: begin cur_base=R12;        cur_len=6'd21; cur_char=m_found?S_TREF[8*(21-1-ci)+:8]:8'h20; end
```

Step 2 writes the label "NONCE 0x", step 3 directly behind it the 8
hex digits of the current `m_nonce`. Steps 11/12 show the upper words of
`m_hash`, and step 16 fades in the text "*** TREFFER! NONCE 0x" only if
`m_found` is set – otherwise spaces (`8'h20`).

The character stream generated this way goes into the text generator and from there via three
`tmds_encoder`s and the `oser10x` serializers to the LVDS outputs – that is the
usual HDMI back end, shown here only briefly for completeness:

```verilog
    tmds_encoder enc_b (.clk(pixel_clk), .d(blue),  .c0(hs_t), .c1(vs_t), .de(de_t), .q(t_b));
    tmds_encoder enc_g (.clk(pixel_clk), .d(green), .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_g));
    tmds_encoder enc_r (.clk(pixel_clk), .d(red),   .c0(1'b0), .c1(1'b0), .de(de_t), .q(t_r));
```

In a pinch a glance at the board also suffices: the lowest LEDs mirror
the progress. `assign led = ~{pll_lock, m_found, m_count[25:22]};` – a few bits
of the hash counter thus blink visibly along, and `m_found` lights up on a hit.

## K13.10 Summary

- `sha256.v` computes **one SHA-256 block iteratively**, one round per clock (~65
  clocks), with the real constants `kconst`, the functions `bsig0/1`, `ssig0/1`,
  `ch`, `maj` and the sliding schedule window `w0..w15`. The adjustable
  start state `init` is the key to midstate chaining.
- `sha256d_miner.v` chains **one** core via FSM into **SHA-256d**:
  `midstate` once, then per nonce `hash1` and `hash_out`, comparison in `S_CHECK`
  against `DIFFBITS` low-order zero bits, signal `found`.
- `miner_hdmi.v` shows nonce, hash counter, best result and the live hash as
  text over HDMI and sets the "TREFFER" (hit) notice on a hit.
- **Project fact, honestly:** verified against block #125552, bitstream built and
  flashed – but a teaching/demo miner. The hash rate is negligible compared with real ASICs;
  the value lies in understanding, not in mining.

Related topics: the HDMI/graphics back end in
[E3 – Graphics, Keyboard, SD](E3-grafik-tastatur-sd.md) and the number systems (hex,
bits, leading zeros) in [G2 – Number Systems](G2-zahlensysteme.md).

---

*Back to the [table of contents](00-index.md).*
