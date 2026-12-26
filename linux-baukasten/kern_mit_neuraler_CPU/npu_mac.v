// npu_mac.v – INT8-Multiply-Accumulate-Rechenwerk, das Herz der NPU.
//
// Rechnet ein Punktprodukt (Dot-Product) zweier INT8-Vektoren beliebiger Laenge:
// pro Takt werden LANES signed-INT8-Produkte gebildet, in einem Addierbaum summiert
// und in einen INT32-Akkumulator addiert. Ein langer Vektor wird in Stuecke zu je
// LANES Elementen zerlegt (mehrere vld-Takte); der letzte Takt traegt `last`.
// Bei `last` wird das Ergebnis TFLite-konform requantisiert:
//   q = saturate_int8( ReLU?( acc >>> shift ) )
// Das ist exakt die Ausgaberechnung einer Conv-/Fully-Connected-Zelle (INT8).
//
// MAC-Mapping: jedes signed 8x8-Produkt passt in einen GW2A-DSP-18x18-Multiplizierer.
// LANES waehlt die Parallelitaet (DSP-Budget); ACCW die Akkumulatorbreite.
`default_nettype none

module npu_mac #(
    parameter integer LANES = 8,      // INT8-MAC-Spuren pro Takt (<= verfuegbare DSPs)
    parameter integer ACCW  = 32      // Akkumulatorbreite (INT32)
)(
    input  wire                   clk,
    input  wire                   rstn,
    input  wire                   clr,       // mit erstem vld: Akkumulator bei 0 starten
    input  wire                   vld,       // a_data/w_data in diesem Takt gueltig
    input  wire                   last,      // letztes Teilstueck -> quantisieren + ausgeben
    input  wire [LANES*8-1:0]     a_data,    // LANES signed-INT8-Aktivierungen (gepackt)
    input  wire [LANES*8-1:0]     w_data,    // LANES signed-INT8-Gewichte (gepackt)
    input  wire [4:0]             shift,     // Requantisierung: arithmetischer Rechts-Shift
    input  wire                   relu,      // ReLU (negative -> 0) vor der Saettigung
    output reg  signed [ACCW-1:0] acc,       // laufender INT32-Akkumulator
    output reg  signed [7:0]      q_out,     // quantisiertes INT8-Ergebnis (gueltig bei q_vld)
    output reg                    q_vld       // 1 Takt HIGH, einen Takt nach dem last-vld
);
    // ---- kombinatorische Produktsumme dieses Takts ----
    integer i;
    reg signed [ACCW-1:0] psum;
    always @* begin
        psum = {ACCW{1'b0}};
        for (i = 0; i < LANES; i = i + 1)
            psum = psum + $signed(a_data[i*8 +: 8]) * $signed(w_data[i*8 +: 8]);
    end

    // naechster Akkumulatorwert (clr nullt die Basis fuer ein neues Punktprodukt)
    wire signed [ACCW-1:0] acc_base = clr ? {ACCW{1'b0}} : acc;
    wire signed [ACCW-1:0] acc_next = acc_base + psum;

    // ---- Requantisierung des Endwerts ----
    wire signed [ACCW-1:0] shifted = acc_next >>> shift;        // arithmetisch
    wire signed [ACCW-1:0] activ   = (relu && shifted[ACCW-1]) ? {ACCW{1'b0}} : shifted;

    function signed [7:0] sat8;
        input signed [ACCW-1:0] v;
        begin
            if      (v >  127) sat8 =  8'sd127;
            else if (v < -128) sat8 = -8'sd128;
            else               sat8 =  v[7:0];
        end
    endfunction

    always @(posedge clk) begin
        if (!rstn) begin
            acc   <= {ACCW{1'b0}};
            q_out <= 8'sd0;
            q_vld <= 1'b0;
        end else begin
            q_vld <= 1'b0;
            if (vld) begin
                acc <= acc_next;
                if (last) begin
                    q_out <= sat8(activ);
                    q_vld <= 1'b1;
                end
            end
        end
    end
endmodule
`default_nettype wire
