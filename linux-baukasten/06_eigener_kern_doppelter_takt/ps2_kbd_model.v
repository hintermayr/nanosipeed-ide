// ps2_kbd_model.v – Verhaltensmodell einer PS/2-Tastatur (nur SIMULATION).
// Sendet nach Reset autonom eine feste Scancode-Folge (A=0x1C, B=0x32, C=0x21),
// jeweils als korrektes 11-Bit-PS/2-Frame: Start(0), 8 Daten LSB zuerst,
// Odd-Parity, Stop(1). Das Geraet erzeugt den Takt; Daten liegen stabil an und
// werden vom Host an der fallenden ps2_clk-Flanke abgetastet.
`default_nettype none

module ps2_kbd_model #(parameter DIV = 24, parameter GAPC = 400) (
    input  wire clk,
    input  wire resetn,
    output reg  ps2_clk,
    output reg  ps2_data
);
    reg [7:0] seq [0:2];
    initial begin seq[0]=8'h1C; seq[1]=8'h32; seq[2]=8'h21; ps2_clk=1'b1; ps2_data=1'b1; end

    localparam S_GAP=2'd0, S_HI=2'd1, S_LO=2'd2, S_DONE=2'd3;
    reg [1:0]  st;
    reg [1:0]  idx;
    reg [3:0]  bi;        // Bitindex 0..10
    reg [15:0] cnt;
    initial begin st=S_GAP; idx=0; bi=0; cnt=0; end

    wire [7:0] b   = seq[idx];
    wire       par = ~(^b);           // Odd-Parity
    reg        cur;
    always @* begin
        case (bi)
            4'd0: cur = 1'b0;                 // Start
            4'd1: cur = b[0]; 4'd2: cur = b[1]; 4'd3: cur = b[2]; 4'd4: cur = b[3];
            4'd5: cur = b[4]; 4'd6: cur = b[5]; 4'd7: cur = b[6]; 4'd8: cur = b[7];
            4'd9: cur = par;                  // Paritaet
            default: cur = 1'b1;              // Stop
        endcase
    end

    always @(posedge clk) begin
        if (!resetn) begin
            st<=S_GAP; idx<=0; bi<=0; cnt<=0; ps2_clk<=1'b1; ps2_data<=1'b1;
        end else case (st)
            S_GAP: begin
                ps2_clk<=1'b1; ps2_data<=1'b1;
                if (cnt==GAPC) begin cnt<=0; if (idx<=2) begin bi<=0; st<=S_HI; end else st<=S_DONE; end
                else cnt<=cnt+16'd1;
            end
            S_HI: begin                       // Takt hoch, Datenbit stabil anlegen
                ps2_clk<=1'b1; ps2_data<=cur;
                if (cnt==DIV-1) begin cnt<=0; st<=S_LO; end else cnt<=cnt+16'd1;
            end
            S_LO: begin                       // Takt runter -> Host tastet an fallender Flanke ab
                ps2_clk<=1'b0; ps2_data<=cur;
                if (cnt==DIV-1) begin
                    cnt<=0;
                    if (bi==4'd10) begin idx<=idx+2'd1; st<=S_GAP; end  // Frame fertig
                    else begin bi<=bi+4'd1; st<=S_HI; end
                end else cnt<=cnt+16'd1;
            end
            default: begin ps2_clk<=1'b1; ps2_data<=1'b1; end
        endcase
    end
endmodule
