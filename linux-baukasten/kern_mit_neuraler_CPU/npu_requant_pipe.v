// npu_requant_pipe.v – gepipelinete Variante von npu_requant.v.
//
// IDENTISCHE Mathematik wie npu_requant (TFLite/gemmlowp), nur in 4 Pipeline-Stufen
// zerlegt, damit die 32x32-Multiplikation + Rundung NICHT mehr in einem einzigen
// clk-Takt liegt (im SoC@48MHz war der kombinatorische Requant-Pfad der kritische
// Pfad -> nur 36.7 MHz). Das Ergebnis ist bit-exakt dasselbe, es kommt nur 4 Takte
// nach `start` (per `vld` signalisiert). Das verifizierte kombinatorische
// npu_requant.v (+ seine Unit-Tests) bleibt unangetastet; diese Variante nutzt nur
// die SoC-MMIO-Huelle (npu_mmio), die auf `vld` wartet.
//
// Handshake: `start` = 1-Takt-Strobe, uebernimmt die Eingaenge. `vld` pulst 1 Takt,
// sobald `q` gueltig ist (4 Takte spaeter). q bleibt bis zum naechsten Ergebnis stehen.
`default_nettype none

module npu_requant_pipe (
    input  wire               clk,
    input  wire               rstn,
    input  wire               start,     // Eingaenge uebernehmen (1-Takt-Puls)
    input  wire signed [31:0] acc,       // Akkumulator (INT32)
    input  wire signed [31:0] bias,      // Bias (INT32)
    input  wire signed [31:0] m0,        // quantized multiplier ([2^30,2^31))
    input  wire signed [6:0]  shift,     // Exponent: >0 links, <=0 rechts
    input  wire signed [31:0] out_zp,    // Output-Zero-Point
    output reg  signed [7:0]  q,          // INT8-Ergebnis (gueltig bei vld)
    output reg                vld          // 1-Takt-Puls: q gueltig (4 Takte nach start)
);
    // ===== Stufe 0 (kombinatorisch aus den Eingaengen) =====
    wire signed [31:0] x   = acc + bias;                 // INT32-Wrap wie Referenz
    wire               pos = (shift > 0);
    wire [5:0]         lsh = pos ? shift[5:0] : 6'd0;
    wire [5:0]         rsh = pos ? 6'd0 : (-shift);
    wire signed [31:0] a   = x <<< lsh;                  // x << left
    wire               ov  = (a == m0) && (a == 32'sh80000000);

    // ---- Stufe-1-Register: Shift fertig, Multiplikanden isoliert ----
    reg signed [31:0] a_r, m0_r, zp_r1;
    reg [5:0]         rsh_r1;
    reg               ov_r1, v1;

    // ---- Stufe 2: 32x32-Multiplikation isoliert (reg -> MULT -> reg) ----
    wire signed [63:0] ab = $signed(a_r) * $signed(m0_r);
    reg signed [63:0] ab_r;
    reg signed [31:0] zp_r2;
    reg [5:0]         rsh_r2;
    reg               ov_r2, v2;

    // ---- Stufe 3: SRDHM-Rundung (nudge + /2^31) ----
    wire signed [63:0] nudge = (ab_r >= 0) ? 64'sd1073741824 : -64'sd1073741823; // 2^30 : 1-2^30
    wire signed [63:0] sum   = ab_r + nudge;
    wire signed [63:0] divd  = sum / 64'sd2147483648;    // /2^31, trunkiert zur Null
    wire signed [31:0] srdhm = ov_r2 ? 32'sh7FFFFFFF : divd[31:0];
    reg signed [31:0] srdhm_r, zp_r3;
    reg [5:0]         rsh_r3;
    reg               v3;

    // ---- Stufe 4: RoundingDivideByPOT + Zero-Point + Saettigung ----
    wire signed [31:0] mask   = (32'sd1 <<< rsh_r3) - 32'sd1;
    wire signed [31:0] remd   = srdhm_r & mask;
    wire signed [31:0] thr    = (mask >>> 1) + (srdhm_r[31] ? 32'sd1 : 32'sd0);
    wire signed [31:0] scaled = (srdhm_r >>> rsh_r3) + ((remd > thr) ? 32'sd1 : 32'sd0);
    wire signed [31:0] o      = scaled + zp_r3;
    wire signed [7:0]  qn     = (o >  32'sd127) ?  8'sd127 :
                                (o < -32'sd128) ? -8'sd128 : o[7:0];

    always @(posedge clk) begin
        if (!rstn) begin
            v1 <= 1'b0; v2 <= 1'b0; v3 <= 1'b0; vld <= 1'b0;
        end else begin
            // Stufe 1
            v1 <= start;
            if (start) begin a_r <= a; m0_r <= m0; rsh_r1 <= rsh; zp_r1 <= out_zp; ov_r1 <= ov; end
            // Stufe 2
            v2 <= v1;
            if (v1) begin ab_r <= ab; rsh_r2 <= rsh_r1; zp_r2 <= zp_r1; ov_r2 <= ov_r1; end
            // Stufe 3
            v3 <= v2;
            if (v2) begin srdhm_r <= srdhm; rsh_r3 <= rsh_r2; zp_r3 <= zp_r2; end
            // Stufe 4
            vld <= v3;
            if (v3) q <= qn;
        end
    end
endmodule
`default_nettype wire
