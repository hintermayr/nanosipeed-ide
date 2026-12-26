// tb_quad - selbstpruefende Sim fuer quad_mmio.
// Treibt saubere Quadratursequenzen (x4) vorwaerts und rueckwaerts und prueft
// den Positionszaehler, das CTRL-Reset und das Richtungsbit.
`timescale 1ns/1ps
`default_nettype none

module tb_quad;
    reg clk = 0, resetn = 0;
    reg        wen = 0, ren = 0;
    reg [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;
    reg        a = 0, b = 0;

    localparam FILTER = 2, HOLD = 10;

    quad_mmio #(.FILTER(FILTER)) dut (
        .clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .quad_a(a), .quad_b(b));

    always #5 clk = ~clk;

    // CW-Zustandsfolge {A,B}: 00 -> 01 -> 11 -> 10 -> ...
    // (Index 0..3); CCW ist die umgekehrte Reihenfolge.
    task step_to(input r_a, input r_b);
    begin
        @(posedge clk); #1; a = r_a; b = r_b;
        repeat (HOLD) @(posedge clk);
    end endtask

    task rd(input [7:0] off);
    begin addr = {24'b0, off}; ren = 1; @(posedge clk); #1; ren = 0; end
    endtask

    integer i, errors = 0;
    reg [31:0] pos;
    initial begin
        repeat (4) @(posedge clk); #1; resetn = 1;
        step_to(0,0);                         // Startzustand setzen

        // --- 2 Umdrehungen VORWAERTS (CW): 8 Schritte -> +8 ---
        for (i = 0; i < 2; i = i + 1) begin
            step_to(0,1); step_to(1,1); step_to(1,0); step_to(0,0);
        end
        rd(8'h00); pos = rdata;
        if (pos !== 32'd8) begin $display("FEHLER: POS nach CW = %0d (erwartet 8)", $signed(pos)); errors=errors+1; end
        else $display("  OK POS nach 8 CW-Schritten = 8");
        rd(8'h04);
        if (!rdata[2]) begin $display("FEHLER: Richtungsbit nach CW = 0 (erwartet 1=auf)"); errors=errors+1; end
        else $display("  OK Richtungsbit = auf");

        // --- 2 Umdrehungen RUECKWAERTS (CCW): 8 Schritte -> zurueck auf 0 ---
        for (i = 0; i < 2; i = i + 1) begin
            step_to(1,0); step_to(1,1); step_to(0,1); step_to(0,0);
        end
        rd(8'h00); pos = rdata;
        if (pos !== 32'd0) begin $display("FEHLER: POS nach CCW = %0d (erwartet 0)", $signed(pos)); errors=errors+1; end
        else $display("  OK POS nach 8 CCW-Schritten = 0");
        rd(8'h04);
        if (rdata[2]) begin $display("FEHLER: Richtungsbit nach CCW = 1 (erwartet 0=ab)"); errors=errors+1; end
        else $display("  OK Richtungsbit = ab");

        // --- weiter CCW ins Negative, dann CTRL-Reset ---
        step_to(1,0); step_to(1,1);           // -2
        rd(8'h00); pos = rdata;
        if ($signed(pos) !== -2) begin $display("FEHLER: POS = %0d (erwartet -2)", $signed(pos)); errors=errors+1; end
        else $display("  OK POS negativ = -2");
        @(posedge clk); #1; addr = 8'h08; wdata = 32'd1; wen = 1; @(posedge clk); #1; wen = 0; wdata = 0;
        repeat (HOLD) @(posedge clk);
        rd(8'h00); pos = rdata;
        if (pos !== 32'd0) begin $display("FEHLER: POS nach CTRL-Reset = %0d (erwartet 0)", $signed(pos)); errors=errors+1; end
        else $display("  OK CTRL-Reset -> POS = 0");

        if (errors == 0) $display("\n=== TB_QUAD: ALLE TESTS BESTANDEN ===");
        else             $display("\n=== TB_QUAD: %0d FEHLER ===", errors);
        $finish;
    end

    initial begin #2000000 $display("FEHLER: Timeout"); $finish; end
endmodule
`default_nettype wire
