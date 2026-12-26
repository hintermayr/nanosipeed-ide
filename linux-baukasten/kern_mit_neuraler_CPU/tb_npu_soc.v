`timescale 1ns/1ps
`default_nettype none
// tb_npu_soc.v – treibt den SoC-Wrapper mit EXAKT den Zugriffen, die
// soc_sdlinux_top erzeugt: 1-Takt-wen/ren-Strobe (= is_npu && sc_access),
// volle Byte-Adressen im Bereich 0x0200E000. Beweist, dass die NPU als
// gewöhnliches MMIO-Modul ab 0x0200E korrekt bedient wird.
module tb_npu_soc;
    localparam [31:0] BASE = 32'h0200_E000;
    reg clk = 0, resetn = 0, wen = 0, ren = 0;
    reg  [31:0] addr = 0, wdata = 0;
    wire [31:0] rdata;
    wire        irq;
    integer errors = 0;
    reg  [31:0] rv;

    npu_soc #(.LANES(4), .DEPTH(64)) dut (
        .clk(clk), .resetn(resetn), .wen(wen), .ren(ren),
        .addr(addr), .wdata(wdata), .rdata(rdata), .irq(irq));

    always #5 clk = ~clk;

    // Register-Byte-Offsets
    localparam CTRL=8'h00, STATUS=8'h04, NCHUNK=8'h08, CFG=8'h0C,
               RESULT=8'h10, ACC=8'h14, IRQACK=8'h18;
    function [31:0] A_(input [31:0] i); A_ = BASE + 32'h100 + (i<<2); endfunction // A-Scratchpad
    function [31:0] W_(input [31:0] i); W_ = BASE + 32'h200 + (i<<2); endfunction // W-Scratchpad

    task wr(input [31:0] a, d);
        begin @(negedge clk); wen=1; ren=0; addr=a; wdata=d; @(posedge clk); #1; wen=0; end
    endtask
    task rd(input [31:0] a);
        begin @(negedge clk); wen=0; ren=1; addr=a; #1; rv=rdata; @(posedge clk); #1; ren=0; end
    endtask
    task chk(input signed [31:0] got, exp, input [8*20:1] name);
        begin
            if (got!==exp) begin $display("  FAIL  %0s: got %0d exp %0d",name,got,exp); errors=errors+1; end
            else $display("  ok    %0s = %0d",name,got);
        end
    endtask
    integer g;
    task start_wait;
        begin
            wr(BASE+CTRL, 32'd1);
            g=0; rd(BASE+STATUS);
            while (!rv[1] && g<1000) begin rd(BASE+STATUS); g=g+1; end
            if (!rv[1]) begin $display("  FAIL  Timeout kein done"); errors=errors+1; end
        end
    endtask

    initial begin
        resetn=0; repeat(3) @(posedge clk); resetn=1; @(posedge clk);

        // 3-Chunk-Punktprodukt wie in tb_npu_mmio, aber über SoC-Adressen:
        // A=[1,2,3,4][5,6,7,8][1,1,1,1] W=[1,1,1,1][1,1,1,1][2,2,2,2] -> 44
        $display("NPU am SoC-Bus (0x0200E000):");
        wr(A_(0),32'h04030201); wr(A_(1),32'h08070605); wr(A_(2),32'h01010101);
        wr(W_(0),32'h01010101); wr(W_(1),32'h01010101); wr(W_(2),32'h02020202);
        wr(BASE+CFG, 32'd0);
        wr(BASE+NCHUNK, 32'd3);
        start_wait;
        rd(BASE+ACC);    chk(rv, 44, "ACC");
        rd(BASE+RESULT); chk(rv, 44, "RESULT");
        chk(irq, 1, "irq");
        wr(BASE+IRQACK, 32'd1);
        chk(irq, 0, "irq geloescht");

        $display("");
        if (errors==0) $display("==> ALLE TESTS BESTANDEN");
        else           $display("==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
