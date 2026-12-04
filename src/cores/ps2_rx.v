// ps2_rx.v – PS/2-Empfaenger (Device-to-Host, z.B. Tastatur) fuer die NanoSipeed IDE.
// PS/2-Frame (vom Geraet getaktet): 1 Startbit (0), 8 Datenbits LSB zuerst,
// 1 Odd-Parity-Bit, 1 Stopbit (1). Der Host (dieser Core) tastet die Datenleitung
// bei JEDER FALLENDEN Flanke von ps2_clk ab. ps2_clk/ps2_data sind langsam (~10-16 kHz)
// und asynchron -> ins Systemtaktdomaene synchronisiert. Original-Implementierung.
`default_nettype none

module ps2_rx (
    input  wire       clk,
    input  wire       resetn,
    input  wire       ps2_clk,     // vom Geraet (Idle = 1)
    input  wire       ps2_data,    // vom Geraet (Idle = 1)
    output reg  [7:0] scancode,    // zuletzt empfangenes Byte
    output reg        valid,       // 1 Takt high bei vollstaendigem, paritaetsrichtigem Frame
    output reg        perr         // Paritaetsfehler (gueltig mit valid)
);
    reg [2:0] clk_sync;            // Synchronisierer + Flankenerkennung
    reg [10:0] sh;                 // bisher gesammelte Bits (Index 0 = Start)
    reg [3:0]  bitcnt;
    initial begin scancode=0; valid=0; perr=0; bitcnt=0; clk_sync=3'b111; end

    wire falling = (clk_sync[2] && !clk_sync[1]);   // fallende Flanke von ps2_clk

    always @(posedge clk) begin
        valid <= 1'b0;
        clk_sync <= {clk_sync[1:0], ps2_clk};
        if (!resetn) begin
            bitcnt <= 4'd0;
        end else if (falling) begin
            if (bitcnt == 4'd10) begin
                // 11. Bit (Stop) liegt an ps2_data; Daten = sh[8:1], Paritaet = sh[9]
                // Odd-Parity: XOR aller 8 Daten- + 1 Paritaetsbit muss 1 sein.
                scancode <= sh[8:1];
                perr     <= ~(^sh[9:1]);
                valid    <= 1'b1;
                bitcnt   <= 4'd0;
            end else begin
                sh[bitcnt] <= ps2_data;
                bitcnt <= bitcnt + 4'd1;
            end
        end
    end
endmodule
