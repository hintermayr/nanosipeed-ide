`timescale 1ns/1ps
`default_nettype none
// tb_m7.v – Funktionstest des eigenen SDRAM-Controllers gegen das Verhaltens-
// modell: Init abwarten, Muster schreiben, zurücklesen, vergleichen. Läuft lang
// genug, dass zwischendurch Auto-Refresh passiert (darf Daten nicht verfälschen).
module tb_m7;
    localparam ROWBITS=4, COLBITS=4, BABITS=2, CL=2;
    localparam AW = BABITS+ROWBITS+COLBITS;
    reg clk=0; always #5 clk=~clk;
    reg resetn=0;

    reg          req=0, we=0;
    reg  [AW-1:0] addr=0;
    reg  [15:0]  wdata=0;
    wire         ready;
    wire [15:0]  rdata;

    wire sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n;
    wire [1:0] sd_ba; wire [12:0] sd_a; wire [1:0] sd_dqm;
    wire [15:0] sd_dq;

    sdram #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS), .CL(CL),
            .REF_INTERVAL(64)) dut (
        .clk(clk), .resetn(resetn), .req(req), .we(we), .addr(addr), .wdata(wdata),
        .ready(ready), .rdata(rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n),
        .sd_we_n(sd_we_n), .sd_ba(sd_ba), .sd_a(sd_a), .sd_dqm(sd_dqm), .sd_dq(sd_dq));

    sdram_model #(.ROWBITS(ROWBITS), .COLBITS(COLBITS), .BABITS(BABITS), .CL(CL)) mdl (
        .clk(clk), .cke(sd_cke), .cs_n(sd_cs_n), .ras_n(sd_ras_n), .cas_n(sd_cas_n),
        .we_n(sd_we_n), .ba(sd_ba), .a(sd_a), .dqm(sd_dqm), .dq(sd_dq));

    integer errors=0, i;
    reg [15:0] got;

    task do_write(input [AW-1:0] ad, input [15:0] d);
        begin
            @(negedge clk); req=1; we=1; addr=ad; wdata=d;
            @(posedge clk); while (ready!==1'b1) @(posedge clk);
            @(negedge clk); req=0;
        end
    endtask
    task do_read(input [AW-1:0] ad, output [15:0] d);
        begin
            @(negedge clk); req=1; we=0; addr=ad;
            @(posedge clk); while (ready!==1'b1) @(posedge clk);
            d = rdata;
            @(negedge clk); req=0;
        end
    endtask

    function [15:0] pat(input [AW-1:0] a); pat = {6'd0, a} ^ 16'hA5A5; endfunction

    initial begin
        resetn=0; repeat(4) @(posedge clk); resetn=1;
        repeat(60) @(posedge clk);          // Init-Sequenz abwarten

        // Muster über Bänke/Zeilen/Spalten schreiben
        for (i=0;i<24;i=i+1) do_write(i*41 % (1<<AW), pat(i*41 % (1<<AW)));
        // zurücklesen + prüfen (Reihenfolge gemischt)
        for (i=23;i>=0;i=i-1) begin
            do_read(i*41 % (1<<AW), got);
            if (got !== pat(i*41 % (1<<AW))) begin
                errors=errors+1;
                $display("FEHLER @%0d: gelesen %04x erwartet %04x", i*41 % (1<<AW), got, pat(i*41 % (1<<AW)));
            end
        end
        // Überschreiben + erneut prüfen (gleiche Adresse)
        do_write(10'h055, 16'h1234); do_read(10'h055, got);
        if (got!==16'h1234) begin errors=errors+1; $display("FEHLER overwrite: %04x", got); end
        do_write(10'h055, 16'hBEEF); do_read(10'h055, got);
        if (got!==16'hBEEF) begin errors=errors+1; $display("FEHLER overwrite2: %04x", got); end

        if (errors==0) $display("M7 SDRAM: PASS (26/26 Zugriffe, Refresh aktiv)");
        else           $display("M7 SDRAM: FAIL (%0d Fehler)", errors);
        $finish;
    end
    initial begin #200000; $display("TIMEOUT"); $finish; end
endmodule
