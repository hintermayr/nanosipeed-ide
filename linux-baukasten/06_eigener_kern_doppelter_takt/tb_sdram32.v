`timescale 1ns/1ps
`default_nettype none
// tb_sdram32.v – selbstprüfende Testbench für den 32-Bit-SDRAM-Controller
// (sdram32.v) gegen sdram32_model.v. Prüft Vollwort-Schreiben/Lesen über Bänke/
// Zeilen/Spalten, byte-genaue Schreibzugriffe (DQM) und Auto-Refresh. "PASS n/n".
module tb_sdram32;
    localparam ROWBITS=4, COLBITS=4, BABITS=2, AW=ROWBITS+COLBITS+BABITS, CL=2;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0;
    initial begin repeat(4) @(posedge clk); resetn=1; end

    reg          req=0, we=0;
    reg  [3:0]   wmask=4'hF;
    reg  [AW-1:0] addr=0;
    reg  [31:0]  wdata=0;
    wire         ready;
    wire [31:0]  rdata;
    wire cke, cs_n, ras_n, cas_n, we_n;
    wire [1:0] ba, dummy_unused;
    wire [3:0] dqm;
    wire [12:0] a;
    wire [31:0] dq;

    sdram32 #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS), .CL(CL)) dut (
        .clk(clk), .resetn(resetn), .req(req), .we(we), .wmask(wmask), .addr(addr),
        .wdata(wdata), .ready(ready), .rdata(rdata),
        .sd_cke(cke), .sd_cs_n(cs_n), .sd_ras_n(ras_n), .sd_cas_n(cas_n), .sd_we_n(we_n),
        .sd_ba(ba), .sd_a(a), .sd_dqm(dqm), .sd_dq(dq));

    sdram32_model #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS), .CL(CL)) model (
        .clk(clk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
        .ba(ba), .a(a), .dqm(dqm), .dq(dq));

    integer pass=0, total=0;
    reg [31:0] got;

    task wr(input [AW-1:0] ad, input [31:0] d, input [3:0] m);
        begin
            @(posedge clk); req<=1; we<=1; wmask<=m; addr<=ad; wdata<=d;
            while (!ready) @(posedge clk);
            @(posedge clk); req<=0; we<=0; wmask<=4'hF; @(posedge clk);
        end
    endtask

    task rd(input [AW-1:0] ad);
        begin
            @(posedge clk); req<=1; we<=0; addr<=ad;
            while (!ready) @(posedge clk);
            got = rdata;
            @(posedge clk); req<=0; @(posedge clk);
        end
    endtask

    task chk(input [31:0] g, input [31:0] exp);
        begin
            total=total+1;
            if (g===exp) pass=pass+1;
            else $display("  FAIL#%0d: ist %h soll %h", total, g, exp);
        end
    endtask

    integer i;
    initial begin
        req=0; we=0; wmask=4'hF;
        wait(resetn); repeat(40) @(posedge clk);   // Init abwarten

        // --- Vollwort über Bänke/Zeilen/Spalten ---
        for (i=0;i<16;i=i+1) wr(i[AW-1:0], 32'hCAFE0000 + i, 4'hF);
        for (i=0;i<16;i=i+1) begin rd(i[AW-1:0]); chk(got, 32'hCAFE0000 + i); end

        // verschiedene Bänke (obere Adressbits = Bank)
        wr({2'd0, {(AW-2){1'b0}}} | 'h00, 32'h11111111, 4'hF);
        wr({2'd1, {(AW-2){1'b0}}} | 'h00, 32'h22222222, 4'hF);
        wr({2'd2, {(AW-2){1'b0}}} | 'h00, 32'h33333333, 4'hF);
        wr({2'd3, {(AW-2){1'b0}}} | 'h00, 32'h44444444, 4'hF);
        rd({2'd0, {(AW-2){1'b0}}} | 'h00); chk(got, 32'h11111111);
        rd({2'd1, {(AW-2){1'b0}}} | 'h00); chk(got, 32'h22222222);
        rd({2'd2, {(AW-2){1'b0}}} | 'h00); chk(got, 32'h33333333);
        rd({2'd3, {(AW-2){1'b0}}} | 'h00); chk(got, 32'h44444444);

        // --- byte-genau über DQM ---
        wr('h20, 32'h11223344, 4'hF);           // Basis
        wr('h20, 32'hAABBCCDD, 4'b0001);        // nur Byte0 -> 0x112233DD
        rd('h20); chk(got, 32'h112233DD);
        wr('h20, 32'hAABBCCDD, 4'b0100);        // nur Byte2 -> 0x11BB33DD
        rd('h20); chk(got, 32'h11BB33DD);
        wr('h20, 32'h55667788, 4'b1010);        // Byte1+Byte3 -> 0x5566_77DD? nein: Byte3=55,Byte1=77 -> 0x55BB77DD
        rd('h20); chk(got, 32'h55BB77DD);

        // --- Auto-Refresh überleben: lange warten, dann Daten noch da ---
        repeat(600) @(posedge clk);
        rd('h05); chk(got, 32'hCAFE0005);
        rd('h20); chk(got, 32'h55BB77DD);

        $display("PASS %0d/%0d", pass, total);
        $finish;
    end

    initial begin #2000000; $display("TIMEOUT"); $finish; end
endmodule
