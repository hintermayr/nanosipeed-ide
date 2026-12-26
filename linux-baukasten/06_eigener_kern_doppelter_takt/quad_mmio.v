// quad_mmio - Quadratur-(Inkremental-)Encoder-Dekoder als MMIO-Peripherie.
//
// Zwei um 90 Grad versetzte Signale A/B. Diese x4-Dekodierung zaehlt JEDE Flanke:
// aus altem und neuem Zustand {A,B} ergibt sich die Richtung ueber die Gray-Code-
// Logik  up = A_alt XOR B_neu ,  dn = B_alt XOR A_neu  (bei gueltigem Einzelschritt
// ist genau eines 1; ein ungueltiger Doppelsprung hebt sich auf -> delta 0).
// Beide Eingaenge werden mit 2 FFs einsynchronisiert und ueber einen Stabilitaets-
// filter (FILTER Takte) entprellt.
//
// Register (Offset = addr[7:0]):
//   0x00  R  POS   : aktuelle vorzeichenbehaftete 32-Bit-Position
//   0x04  R  STAT  : bit0=A, bit1=B (entprellt), bit2=letzte Richtung (1=auf)
//   0x08  W  CTRL  : wdata[0]=1 -> Position auf 0 setzen
//
// rdata ist kombinatorisch im Zugriffstakt gueltig.
`default_nettype none

module quad_mmio #(
    parameter FILTER = 8          // Takte Stabilitaet bis eine Pegelaenderung zaehlt
) (
    input  wire        clk,
    input  wire        resetn,
    input  wire        wen,
    input  wire        ren,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire        quad_a,
    input  wire        quad_b
);
    // 2-FF-Synchronizer
    reg [1:0] sa, sb;
    always @(posedge clk) begin
        sa <= {sa[0], quad_a};
        sb <= {sb[0], quad_b};
    end

    // Stabilitaetsfilter (Entprellung) je Leitung
    reg        a_f, b_f;
    reg [15:0] ca, cb;
    always @(posedge clk) begin
        if (!resetn) begin a_f <= 1'b0; b_f <= 1'b0; ca <= 0; cb <= 0; end
        else begin
            if (sa[1] == a_f) ca <= 0;
            else begin ca <= ca + 16'd1; if (ca + 1 >= FILTER[15:0]) begin a_f <= sa[1]; ca <= 0; end end
            if (sb[1] == b_f) cb <= 0;
            else begin cb <= cb + 16'd1; if (cb + 1 >= FILTER[15:0]) begin b_f <= sb[1]; cb <= 0; end end
        end
    end

    // Dekodierung
    reg        a_prev, b_prev;
    reg [31:0] pos;
    reg        last_dir;
    wire       up = a_prev ^ b_f;      // +1 bei gueltigem Vorwaertsschritt
    wire       dn = b_prev ^ a_f;      // -1 bei gueltigem Rueckwaertsschritt
    wire       changed = (a_f != a_prev) || (b_f != b_prev);

    always @(posedge clk) begin
        if (!resetn) begin
            pos <= 32'd0; a_prev <= 1'b0; b_prev <= 1'b0; last_dir <= 1'b0;
        end else begin
            if (wen && addr[7:0] == 8'h08 && wdata[0]) pos <= 32'd0;
            else if (changed) begin
                if (up & ~dn) begin pos <= pos + 32'd1; last_dir <= 1'b1; end
                else if (dn & ~up) begin pos <= pos - 32'd1; last_dir <= 1'b0; end
                // (up==dn: kein gueltiger Einzelschritt -> Position unveraendert)
            end
            a_prev <= a_f;
            b_prev <= b_f;
        end
    end

    always @(*) begin
        case (addr[7:0])
            8'h00:   rdata = pos;
            8'h04:   rdata = {29'b0, last_dir, b_f, a_f};
            default: rdata = 32'd0;
        endcase
    end
endmodule
`default_nettype wire
