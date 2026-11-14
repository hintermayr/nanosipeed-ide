// tmds_encoder – DVI/HDMI-TMDS-8b/10b-Encoder (DVI-1.0-Standardalgorithmus)
// Wandelt 8 Bit Pixeldaten (bzw. 2 Steuerbits im Austastbereich) in ein
// gleichstromausgeglichenes 10-Bit-TMDS-Symbol. Pro Takt ein Symbol.
`default_nettype none

module tmds_encoder (
    input  wire       clk,
    input  wire [7:0] d,       // 8-bit Pixelkanal
    input  wire       c0,      // Steuerbit 0 (z. B. HSYNC auf dem Blau-Kanal)
    input  wire       c1,      // Steuerbit 1 (z. B. VSYNC)
    input  wire       de,      // Data Enable (1 = aktives Bild)
    output reg  [9:0] q = 0
);
    // --- Stufe 1: Übergänge minimieren ---
    wire [3:0] n1d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];
    wire use_xnor = (n1d > 4'd4) || (n1d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    assign qm[1] = use_xnor ? (qm[0] ~^ d[1]) : (qm[0] ^ d[1]);
    assign qm[2] = use_xnor ? (qm[1] ~^ d[2]) : (qm[1] ^ d[2]);
    assign qm[3] = use_xnor ? (qm[2] ~^ d[3]) : (qm[2] ^ d[3]);
    assign qm[4] = use_xnor ? (qm[3] ~^ d[4]) : (qm[3] ^ d[4]);
    assign qm[5] = use_xnor ? (qm[4] ~^ d[5]) : (qm[4] ^ d[5]);
    assign qm[6] = use_xnor ? (qm[5] ~^ d[6]) : (qm[5] ^ d[6]);
    assign qm[7] = use_xnor ? (qm[6] ~^ d[7]) : (qm[6] ^ d[7]);
    assign qm[8] = use_xnor ? 1'b0 : 1'b1;

    // --- Stufe 2: Gleichstromausgleich ---
    wire [3:0] n1 = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire [3:0] n0 = 4'd8 - n1;
    wire signed [5:0] diff = $signed({2'b0, n1}) - $signed({2'b0, n0});   // N1-N0
    reg  signed [5:0] cnt = 0;                                            // laufende Disparität
    wire signed [5:0] two_q8  = qm[8] ? 6'sd2 : 6'sd0;                    // 2*qm[8]
    wire signed [5:0] two_nq8 = qm[8] ? 6'sd0 : 6'sd2;                    // 2*(~qm[8])

    always @(posedge clk) begin
        if (de) begin
            if (cnt == 0 || n1 == n0) begin
                q[9]   <= ~qm[8];
                q[8]   <= qm[8];
                q[7:0] <= qm[8] ? qm[7:0] : ~qm[7:0];
                cnt    <= qm[8] ? (cnt + diff) : (cnt - diff);
            end else if ((cnt > 0 && n1 > n0) || (cnt < 0 && n0 > n1)) begin
                q[9]   <= 1'b1;
                q[8]   <= qm[8];
                q[7:0] <= ~qm[7:0];
                cnt    <= cnt + two_q8 - diff;
            end else begin
                q[9]   <= 1'b0;
                q[8]   <= qm[8];
                q[7:0] <= qm[7:0];
                cnt    <= cnt - two_nq8 + diff;
            end
        end else begin
            cnt <= 0;
            case ({c1, c0})
                2'b00: q <= 10'b1101010100;
                2'b01: q <= 10'b0010101011;
                2'b10: q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end
    end
endmodule
