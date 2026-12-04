// sha256d_miner – Bitcoin-Doppel-SHA256-Miner für die NanoSipeed IDE
// Rechnet SHA256(SHA256(Blockheader)) über einen 80-Byte-Bitcoin-Blockheader
// und sucht die Nonce (32 Bit), bei der der Hash möglichst viele führende
// Nullen (Bitcoin-Anzeige) hat. Nutzt die Midstate-Optimierung: der erste
// 64-Byte-Block (Version+PrevHash+MerkleAnfang) enthält keine Nonce und wird
// EINMAL vorberechnet; pro Nonce laufen dann nur noch zwei SHA-256-Blöcke.
//
//   Header (80 B) = Version(4) PrevHash(32) MerkleRoot(32) Zeit(4) Bits(4) Nonce(4)
//   block1 = Bytes 0..63   (konstant)                  -> midstate = sha256(block1, IV)
//   block2 = Bytes 64..79 + Padding                    -> hash1 = sha256(block2, midstate)
//   final  = hash1 + Padding                           -> hash2 = sha256(final, IV)
//
// Ein einziger sha256-Kern wird per FSM dreifach benutzt (Midstate/Stufe1/Stufe2).
// „Führende Nullen (Anzeige)" = Anzahl niederwertiger Null-Bits des Roh-Hashes,
// weil Bitcoin den Hash byteverdreht anzeigt. Original-Implementierung.
// Hinweis: Lehr-/Demozweck – der Tang Nano 20K ist viel zu langsam für echtes Mining.
`default_nettype none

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

    // Nachrichtenblöcke zusammensetzen
    // block2: 16 Byte Headerrest (const96 + nonce) + 0x80-Padding + Länge 640 Bit (0x280)
    wire [511:0] block2 = { const96, nonce,
                            32'h80000000, 32'h0,32'h0,32'h0,32'h0,32'h0,
                            32'h0,32'h0,32'h0,32'h0,32'h0, 32'h00000280 };
    // final: 32-Byte-hash1 + 0x80-Padding + Länge 256 Bit (0x100)
    wire [511:0] finalb = { hash1,
                            32'h80000000, 32'h0,32'h0,32'h0,32'h0,32'h0,32'h0,
                            32'h00000100 };

    // Anzahl niederwertiger Null-Bits (0..64, gesättigt) -> Bitcoin-„führende Nullen"
    function [6:0] count_tz(input [63:0] x);
        integer i; reg stop;
        begin
            count_tz = 7'd64; stop = 1'b0;
            for (i = 0; i < 64; i = i + 1)
                if (!stop && x[i]) begin count_tz = i[6:0]; stop = 1'b1; end
        end
    endfunction

    localparam S_MID0=0, S_MID1=1, S_H10=2, S_H11=3, S_H20=4, S_H21=5, S_CHECK=6;
    reg [2:0] state;

    initial begin
        state=S_MID0; nonce=0; hash_out=0; hash_valid=0; best_zeros=0;
        best_nonce=0; found=0; found_nonce=0; hash_count=0;
        midstate=0; hash1=0; core_start=0; core_block=0; core_init=0;
    end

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
endmodule
