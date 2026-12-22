// tb_irnec - selbstpruefende Sim fuer irnec_mmio.
// Erzeugt einen NEC-Wellenzug (aktiv-LOW) fuer Adresse 0x04 / Kommando 0x15,
// prueft das dekodierte 32-Bit-Frame (0xEA15FB04) und ready; danach ein
// Repeat-Frame und das repeat-Bit.
`timescale 1ns/1ps
`default_nettype none

module tb_irnec;
    reg clk = 0, resetn = 0;
    reg        ren = 0;
    reg [31:0] addr = 0;
    wire [31:0] rdata;
    reg        ir = 1;              // Ruhe = HIGH (aktiv-LOW)

    localparam LEAD_MARK_MIN=60, LEAD_SPACE_MID=33, LEAD_SPACE_MIN=15, BIT_MID=11;
    // Wellenzug-Zeiten (Takte)
    localparam LMARK=90, LSPACE=45, RSPACE=22, BMARK=6, S0=6, S1=17, FINAL=6;

    irnec_mmio #(.DW(20), .LEAD_MARK_MIN(LEAD_MARK_MIN), .LEAD_SPACE_MID(LEAD_SPACE_MID),
                 .LEAD_SPACE_MIN(LEAD_SPACE_MIN), .BIT_MID(BIT_MID)) dut (
        .clk(clk), .resetn(resetn), .wen(1'b0), .ren(ren),
        .addr(addr), .wdata(32'd0), .rdata(rdata), .ir_in(ir));

    always #5 clk = ~clk;

    task mark(input integer n); begin ir = 0; repeat (n) @(posedge clk); end endtask
    task space(input integer n); begin ir = 1; repeat (n) @(posedge clk); end endtask

    task rd(input [7:0] off);
    begin @(posedge clk); #1; addr = {24'b0, off}; ren = 1; @(posedge clk); #1; ren = 0; end
    endtask

    // Kommando/Adresse und erwartetes Frame
    localparam [7:0] ADDR = 8'h04, CMD = 8'h15;
    wire [31:0] tx32 = {~CMD, CMD, ~ADDR, ADDR};   // tx32[0] zuerst gesendet
    localparam [31:0] WANT = 32'hEA15FB04;

    integer i, errors = 0;
    reg [31:0] got;
    initial begin
        repeat (4) @(posedge clk); #1; resetn = 1;
        space(60);                              // Ruhe

        // ---- Datenrahmen senden ----
        mark(LMARK); space(LSPACE);
        for (i = 0; i < 32; i = i + 1) begin
            mark(BMARK);
            if (tx32[i]) space(S1); else space(S0);
        end
        mark(FINAL); space(60);

        rd(8'h04);
        if (!rdata[0]) begin $display("FEHLER: ready nicht gesetzt nach Frame"); errors=errors+1; end
        else $display("  OK ready gesetzt");
        if (rdata[1]) begin $display("FEHLER: repeat faelschlich gesetzt"); errors=errors+1; end
        if (rdata[2]) begin $display("FEHLER: err gesetzt"); errors=errors+1; end

        rd(8'h00); got = rdata;
        if (got !== WANT) begin $display("FEHLER: DATA = %08h (erwartet %08h)", got, WANT); errors=errors+1; end
        else $display("  OK DATA = %08h (Adr %02h, Cmd %02h)", got, got[7:0], got[23:16]);

        // nach DATA-Lesen muss ready geloescht sein
        rd(8'h04);
        if (rdata[0]) begin $display("FEHLER: ready nach DATA-Lesen noch gesetzt"); errors=errors+1; end
        else $display("  OK ready nach Lesen geloescht");

        // ---- Repeat-Frame senden ----
        mark(LMARK); space(RSPACE); mark(FINAL); space(60);
        rd(8'h04);
        if (!rdata[0] || !rdata[1]) begin $display("FEHLER: Repeat nicht erkannt (stat=%03b)", rdata[2:0]); errors=errors+1; end
        else $display("  OK Repeat-Code erkannt");

        if (errors == 0) $display("\n=== TB_IRNEC: ALLE TESTS BESTANDEN ===");
        else             $display("\n=== TB_IRNEC: %0d FEHLER ===", errors);
        $finish;
    end

    initial begin #5000000 $display("FEHLER: Timeout"); $finish; end
endmodule
`default_nettype wire
