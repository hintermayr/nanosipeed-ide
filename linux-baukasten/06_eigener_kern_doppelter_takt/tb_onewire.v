// tb_onewire - selbstpruefende Sim fuer onewire_mmio + onewire_slave_model.
// Master und Slave haengen open-drain am selben Bus. Ablauf:
//   1) RESET  -> Presence muss erkannt werden
//   2) WRITE 0xA5 -> Slave muss 0xA5 empfangen
//   3) READ   (Slave sendet 0x3C) -> Master-DATA muss 0x3C sein
`timescale 1ns/1ps
`default_nettype none

module tb_onewire;
    reg clk = 0, resetn = 0;
    reg        wen = 0, ren = 0;
    reg [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;

    // kleine Timings fuer schnelle Sim
    localparam RST_LOW=40, RST_SAMPLE=10, RST_END=25,
               W0_LOW=16, W1_LOW=2, M_RD_SAMPLE=4, M_SLOT=19;
    localparam S_PRES_DELAY=2, S_PRES_WIDTH=15, S_RD_SAMPLE=4, S_SLOT=15, S_HOLD=12;

    wire owm_oe, s_oe;
    wire ow = ~(owm_oe | s_oe);     // Open-Drain: HIGH, sofern niemand zieht

    reg [1:0] smode = 0;
    reg       s_arm = 0;
    reg [7:0] s_tx  = 0;
    wire [7:0] s_rx; wire s_rx_valid;

    onewire_mmio #(.RST_LOW(RST_LOW), .RST_SAMPLE(RST_SAMPLE), .RST_END(RST_END),
                   .W0_LOW(W0_LOW), .W1_LOW(W1_LOW), .RD_SAMPLE(M_RD_SAMPLE), .SLOT(M_SLOT)) m (
        .clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .ow_oe(owm_oe), .ow_in(ow));

    onewire_slave_model #(.PRES_DELAY(S_PRES_DELAY), .PRES_WIDTH(S_PRES_WIDTH),
                          .RD_SAMPLE(S_RD_SAMPLE), .SLOT(S_SLOT), .HOLD(S_HOLD)) s (
        .clk(clk), .resetn(resetn), .smode(smode), .s_arm(s_arm), .s_tx(s_tx),
        .ow_in(ow), .s_oe(s_oe), .s_rx(s_rx), .s_rx_valid(s_rx_valid));

    always #5 clk = ~clk;

    task bus_wr(input [7:0] off, input [31:0] val);
    begin
        @(posedge clk); #1; addr = {24'b0, off}; wdata = val; wen = 1;
        @(posedge clk); #1; wen = 0;
    end endtask

    task arm(input [1:0] mode, input [7:0] tx);
    begin
        @(posedge clk); #1; smode = mode; s_tx = tx; s_arm = 1;
        @(posedge clk); #1; s_arm = 0;
    end endtask

    // auf !busy warten
    task wait_idle;
    begin
        addr = 8'h04; ren = 1;
        begin : wloop
            integer g;
            for (g = 0; g < 20000; g = g + 1) begin
                @(posedge clk); #1;
                if (!rdata[0]) disable wloop;
            end
        end
        ren = 0;
    end endtask

    integer errors = 0;
    reg [31:0] stat;
    initial begin
        repeat (4) @(posedge clk); #1; resetn = 1;

        // 1) RESET + Presence
        arm(2'd0, 8'h00);
        bus_wr(8'h00, 32'h0000_0000);       // op=RESET
        wait_idle;
        @(posedge clk); #1; addr = 8'h04; ren = 1; @(posedge clk); #1; stat = rdata; ren = 0;
        if (!stat[1]) begin $display("FEHLER: keine Presence nach RESET"); errors = errors + 1; end
        else $display("  OK Presence erkannt");

        // 2) WRITE 0xA5  (Slave empfaengt)
        arm(2'd1, 8'h00);
        bus_wr(8'h00, {16'h00A5, 6'b0, 2'b01});   // wdata[15:8]=0xA5, op=WRITE(1)
        wait_idle;
        repeat (4) @(posedge clk);
        if (s_rx !== 8'hA5) begin $display("FEHLER: Slave empfing %02h (erwartet A5)", s_rx); errors = errors + 1; end
        else $display("  OK Slave empfing 0xA5");

        // 3) READ  (Slave sendet 0x3C)
        arm(2'd2, 8'h3C);
        bus_wr(8'h00, {16'h0000, 6'b0, 2'b10});   // op=READ(2)
        wait_idle;
        @(posedge clk); #1; addr = 8'h08; ren = 1; @(posedge clk); #1; stat = rdata; ren = 0;
        if (stat[7:0] !== 8'h3C) begin $display("FEHLER: Master las %02h (erwartet 3C)", stat[7:0]); errors = errors + 1; end
        else $display("  OK Master las 0x3C");

        if (errors == 0) $display("\n=== TB_ONEWIRE: ALLE TESTS BESTANDEN ===");
        else             $display("\n=== TB_ONEWIRE: %0d FEHLER ===", errors);
        $finish;
    end

    initial begin #5000000 $display("FEHLER: Timeout"); $finish; end
endmodule
`default_nettype wire
