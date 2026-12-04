// sha256 – eigener SHA-256-Blockkern für die NanoSipeed IDE
// Verarbeitet EINEN 512-Bit-Block pro Lauf, 1 Runde/Takt (~65 Takte).
// Der Startzustand (init) ist einstellbar -> erlaubt Midstate-Verkettung für
// den Bitcoin-Miner: midstate = sha256(block1, IV); hash = sha256(block2, midstate).
// Wortreihenfolge big-endian: block[511:480]=M0, hash[255:224]=H0.
// Reine Logik, simulierbar. Original-Implementierung (kein fremder Code).
`default_nettype none

module sha256 (
    input  wire          clk,
    input  wire          start,       // 1 Takt: Block aus `block` + `init` laden
    input  wire [511:0]  block,       // Nachrichtenblock (M0..M15, big-endian)
    input  wire [255:0]  init,        // Startzustand H0..H7 (IV oder Midstate)
    output reg           done,        // 1 Takt high, wenn `hash` gültig
    output reg  [255:0]  hash         // Ergebniszustand H0..H7
);
    // SHA-256-Rundenkonstanten K[0..63]
    function [31:0] kconst(input [5:0] t);
        case (t)
            6'd0:kconst=32'h428a2f98; 6'd1:kconst=32'h71374491; 6'd2:kconst=32'hb5c0fbcf; 6'd3:kconst=32'he9b5dba5;
            6'd4:kconst=32'h3956c25b; 6'd5:kconst=32'h59f111f1; 6'd6:kconst=32'h923f82a4; 6'd7:kconst=32'hab1c5ed5;
            6'd8:kconst=32'hd807aa98; 6'd9:kconst=32'h12835b01; 6'd10:kconst=32'h243185be; 6'd11:kconst=32'h550c7dc3;
            6'd12:kconst=32'h72be5d74; 6'd13:kconst=32'h80deb1fe; 6'd14:kconst=32'h9bdc06a7; 6'd15:kconst=32'hc19bf174;
            6'd16:kconst=32'he49b69c1; 6'd17:kconst=32'hefbe4786; 6'd18:kconst=32'h0fc19dc6; 6'd19:kconst=32'h240ca1cc;
            6'd20:kconst=32'h2de92c6f; 6'd21:kconst=32'h4a7484aa; 6'd22:kconst=32'h5cb0a9dc; 6'd23:kconst=32'h76f988da;
            6'd24:kconst=32'h983e5152; 6'd25:kconst=32'ha831c66d; 6'd26:kconst=32'hb00327c8; 6'd27:kconst=32'hbf597fc7;
            6'd28:kconst=32'hc6e00bf3; 6'd29:kconst=32'hd5a79147; 6'd30:kconst=32'h06ca6351; 6'd31:kconst=32'h14292967;
            6'd32:kconst=32'h27b70a85; 6'd33:kconst=32'h2e1b2138; 6'd34:kconst=32'h4d2c6dfc; 6'd35:kconst=32'h53380d13;
            6'd36:kconst=32'h650a7354; 6'd37:kconst=32'h766a0abb; 6'd38:kconst=32'h81c2c92e; 6'd39:kconst=32'h92722c85;
            6'd40:kconst=32'ha2bfe8a1; 6'd41:kconst=32'ha81a664b; 6'd42:kconst=32'hc24b8b70; 6'd43:kconst=32'hc76c51a3;
            6'd44:kconst=32'hd192e819; 6'd45:kconst=32'hd6990624; 6'd46:kconst=32'hf40e3585; 6'd47:kconst=32'h106aa070;
            6'd48:kconst=32'h19a4c116; 6'd49:kconst=32'h1e376c08; 6'd50:kconst=32'h2748774c; 6'd51:kconst=32'h34b0bcb5;
            6'd52:kconst=32'h391c0cb3; 6'd53:kconst=32'h4ed8aa4a; 6'd54:kconst=32'h5b9cca4f; 6'd55:kconst=32'h682e6ff3;
            6'd56:kconst=32'h748f82ee; 6'd57:kconst=32'h78a5636f; 6'd58:kconst=32'h84c87814; 6'd59:kconst=32'h8cc70208;
            6'd60:kconst=32'h90befffa; 6'd61:kconst=32'ha4506ceb; 6'd62:kconst=32'hbef9a3f7; 6'd63:kconst=32'hc67178f2;
            default: kconst = 32'h0;
        endcase
    endfunction

    function [31:0] ror(input [31:0] x, input [4:0] n);
        ror = (x >> n) | (x << (6'd32 - n));
    endfunction
    function [31:0] bsig0(input [31:0] x); bsig0 = ror(x,2) ^ ror(x,13) ^ ror(x,22); endfunction
    function [31:0] bsig1(input [31:0] x); bsig1 = ror(x,6) ^ ror(x,11) ^ ror(x,25); endfunction
    function [31:0] ssig0(input [31:0] x); ssig0 = ror(x,7) ^ ror(x,18) ^ (x >> 3);  endfunction
    function [31:0] ssig1(input [31:0] x); ssig1 = ror(x,17) ^ ror(x,19) ^ (x >> 10); endfunction
    function [31:0] ch  (input [31:0] e, input [31:0] f, input [31:0] g); ch  = (e & f) ^ (~e & g); endfunction
    function [31:0] maj (input [31:0] a, input [31:0] b, input [31:0] c); maj = (a & b) ^ (a & c) ^ (b & c); endfunction

    // Nachrichtenfenster W[0..15] (gleitend) und Arbeitsvariablen a..h
    reg [31:0] w0,w1,w2,w3,w4,w5,w6,w7,w8,w9,w10,w11,w12,w13,w14,w15;
    reg [31:0] a,b,c,d,e,f,g,h;
    reg [31:0] h0,h1,h2,h3,h4,h5,h6,h7;   // gemerkter Startzustand (für Addition am Ende)
    reg [6:0]  round;                      // 0..64
    reg        busy;
    initial begin done=0; busy=0; round=0; hash=0; end

    wire [31:0] nw = ssig1(w14) + w9 + ssig0(w1) + w0;      // nächstes Schedule-Wort (W[t+16])
    wire [31:0] t1 = h + bsig1(e) + ch(e,f,g) + kconst(round[5:0]) + w0;
    wire [31:0] t2 = bsig0(a) + maj(a,b,c);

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
        end
    end
endmodule
