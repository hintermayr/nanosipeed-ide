`timescale 1ns/1ps
`default_nettype none
// tb_npu_batch.v – directed test des NPU-Batch-Modus: ein Filter, drei Patches,
// EIN start -> drei Ergebnisse im R-Scratchpad. Vergleicht gegen Handrechnung.
module tb_npu_batch;
    reg clk = 0, rstn = 0, sel = 0, we = 0;
    reg  [7:0]  addr; reg [31:0] wdata;
    wire [31:0] rdata; wire irq;
    integer errors = 0;

    npu_mmio #(.LANES(4), .DEPTH(64)) dut (
        .clk(clk), .rstn(rstn), .sel(sel), .we(we),
        .addr(addr), .wdata(wdata), .rdata(rdata), .irq(irq));

    always #5 clk = ~clk;

    task wr(input [7:0] a, input [31:0] d);
        begin @(posedge clk); sel<=1; we<=1; addr<=a; wdata<=d;
              @(posedge clk); sel<=0; we<=0; end
    endtask
    task rd(input [7:0] a);
        begin @(posedge clk); sel<=1; we<=0; addr<=a; #1; end
    endtask
    task relax; begin @(posedge clk); sel<=0; we<=0; end endtask

    integer k;
    initial begin
        repeat (3) @(posedge clk); rstn = 1;

        // W = [1,1,1,1] (ein Chunk), NCHUNK=1, M0=0.5, shift 0, bias 0, zp 0
        wr(8'h80, 32'h01010101);   // W-Wort 0
        wr(8'h02, 32'd1);          // NCHUNK
        wr(8'h08, 32'h40000000);   // M0 = 0.5
        wr(8'h09, 32'd0);          // BIAS
        wr(8'h0A, 32'd0);          // OUT_ZP
        wr(8'h0B, 32'd0);          // RQSHIFT
        wr(8'h0C, 32'd3);          // NBATCH = 3

        // drei Patches ins A-Scratchpad (nch=1 -> Wort je Patch)
        wr(8'h40, 32'h01010101);   // Patch0: 1+1+1+1 = 4
        wr(8'h41, 32'h02020202);   // Patch1: 2*4     = 8
        wr(8'h42, 32'h03030303);   // Patch2: 3*4     = 12

        wr(8'h00, 32'd1);          // start
        // auf done pollen
        for (k = 0; k < 1000; k = k + 1) begin
            rd(8'h01); if (rdata[1]) k = 1000; relax;
        end

        // erwartete Requant: round(acc*0.5) -> 4->2, 8->4, 12->6
        rd(8'hC0); if (rdata[7:0] !== 8'd2)  begin errors=errors+1; $display("  R0=%0d != 2", $signed(rdata[7:0])); end relax;
        rd(8'hC1); if (rdata[7:0] !== 8'd4)  begin errors=errors+1; $display("  R1=%0d != 4", $signed(rdata[7:0])); end relax;
        rd(8'hC2); if (rdata[7:0] !== 8'd6)  begin errors=errors+1; $display("  R2=%0d != 6", $signed(rdata[7:0])); end relax;

        if (errors == 0) $display("  ok (Batch 3 Zellen, ein start -> [2,4,6])\n\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
