// npu_requant.v – TFLite/gemmlowp-konforme INT8-Requantisierung (kombinatorisch).
//
// Bildet den INT32-Akkumulator einer Conv-/FC-Zelle auf INT8 ab, exakt nach der
// TFLite-Referenz (tensorflow/lite/kernels/internal/common.h + gemmlowp fixedpoint):
//
//   x      = acc + bias
//   scaled = MultiplyByQuantizedMultiplier(x, m0, shift)
//   out    = clamp_int8( scaled + out_zp )
//
// mit
//   MultiplyByQuantizedMultiplier(x,m0,s):
//     left  = s>0 ? s : 0 ;  right = s>0 ? 0 : -s
//     return RoundingDivideByPOT( SaturatingRoundingDoublingHighMul(x<<left, m0), right )
//   SRDHM(a,b): ab=(int64)a*b; nudge = ab>=0 ? 2^30 : 1-2^30;
//               r = (ab+nudge)/2^31  (Division ZUR NULL hin);  overflow(a==b==INT32_MIN)->INT32_MAX
//   RoundingDivideByPOT(v,e): mask=2^e-1; rem=v&mask; thr=(mask>>1)+(v<0);
//               return (v>>>e) + (rem>thr ? 1 : 0)
//
// `shift` ist vorzeichenbehaftet: >0 = Links-Shift (left), <=0 = Rechts-Shift (right).
`default_nettype none

module npu_requant (
    input  wire signed [31:0] acc,      // Akkumulator (INT32)
    input  wire signed [31:0] bias,     // Bias (INT32, 0 wenn keiner)
    input  wire signed [31:0] m0,       // quantized multiplier (normalisiert, [2^30,2^31))
    input  wire signed [6:0]  shift,    // Exponent: >0 links, <=0 rechts
    input  wire signed [31:0] out_zp,   // Output-Zero-Point
    output wire signed [7:0]  q         // quantisiertes INT8-Ergebnis
);
    // x = acc + bias  (INT32-Wrap wie in der Referenz)
    wire signed [31:0] x = acc + bias;

    wire        pos = (shift > 0);
    wire [5:0]  lsh = pos ? shift[5:0] : 6'd0;
    wire [5:0]  rsh = pos ? 6'd0 : (-shift);

    // a = x << left  (als INT32, Zweierkomplement-Wrap)
    wire signed [31:0] a = x <<< lsh;

    // ---- SaturatingRoundingDoublingHighMul(a, m0) ----
    wire               ov    = (a == m0) && (a == 32'sh80000000);
    wire signed [63:0] ab    = $signed(a) * $signed(m0);
    wire signed [63:0] nudge = (ab >= 0) ? 64'sd1073741824 : -64'sd1073741823; // 2^30 : 1-2^30
    wire signed [63:0] sum   = ab + nudge;
    wire signed [63:0] divd  = sum / 64'sd2147483648;     // /2^31, Verilog-signed trunkiert zur Null
    wire signed [31:0] srdhm = ov ? 32'sh7FFFFFFF : divd[31:0];

    // ---- RoundingDivideByPOT(srdhm, rsh) ----
    wire signed [31:0] mask   = (32'sd1 <<< rsh) - 32'sd1;
    wire signed [31:0] remd   = srdhm & mask;
    wire signed [31:0] thr    = (mask >>> 1) + (srdhm[31] ? 32'sd1 : 32'sd0);
    wire signed [31:0] scaled = (srdhm >>> rsh) + ((remd > thr) ? 32'sd1 : 32'sd0);

    // ---- + Output-Zero-Point, Sättigung auf INT8 ----
    wire signed [31:0] o = scaled + out_zp;
    assign q = (o >  32'sd127) ?  8'sd127 :
               (o < -32'sd128) ? -8'sd128 : o[7:0];
endmodule
`default_nettype wire
