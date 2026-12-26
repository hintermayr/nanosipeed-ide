`timescale 1ns/1ps
`default_nettype none
// tb_npu_mmio.v – treibt die NPU wie ein Prozessor über den MMIO-Bus: Scratchpads
// füllen, starten, auf done pollen, Ergebnis lesen und gegen ein TB-Referenz-
// Punktprodukt prüfen. Deckt Mehr-Chunk-Ablauf, Requant-Shift und IRQ ab.
module tb_npu_mmio;
    reg clk = 0, rstn = 0, sel = 0, we = 0;
    reg  [7:0]  addr = 0;
    reg  [31:0] wdata = 0;
    wire [31:0] rdata;
    wire        irq;
    integer errors = 0;

    npu_mmio #(.LANES(4), .DEPTH(64)) dut (
        .clk(clk), .rstn(rstn), .sel(sel), .we(we),
        .addr(addr), .wdata(wdata), .rdata(rdata), .irq(irq));

    always #5 clk = ~clk;

    task wr(input [7:0] a, input [31:0] d);
        begin
            @(negedge clk); sel = 1; we = 1; addr = a; wdata = d;
            @(posedge clk); #1; sel = 0; we = 0;
        end
    endtask

    // kombinatorisches Lesen: Adresse anlegen, rdata abtasten
    reg [31:0] rv;
    task rd(input [7:0] a);
        begin
            @(negedge clk); sel = 1; we = 0; addr = a; #1; rv = rdata; sel = 0;
        end
    endtask

    task chk(input signed [31:0] got, exp, input [8*20:1] name);
        begin
            if (got !== exp) begin
                $display("  FAIL  %0s: got %0d exp %0d", name, got, exp); errors = errors + 1;
            end else $display("  ok    %0s = %0d", name, got);
        end
    endtask

    integer guard;
    task run_and_wait;
        begin
            wr(8'h00, 32'd1);                 // CTRL start
            guard = 0;
            rd(8'h01);
            while (!(rv[1]) && guard < 1000) begin rd(8'h01); guard = guard + 1; end
            if (!rv[1]) $display("  FAIL  Timeout: kein done");
        end
    endtask

    initial begin
        rstn = 0; repeat (3) @(posedge clk); rstn = 1; @(posedge clk);

        // --- Test 1: 3 Chunks (12 Elemente), shift=0, relu=0 ---
        // A = [1,2,3,4][5,6,7,8][1,1,1,1]  W = [1,1,1,1][1,1,1,1][2,2,2,2]
        // dot = 10 + 26 + 8 = 44
        $display("Test 1: 3-Chunk-Punktprodukt ueber MMIO");
        wr(8'h40, 32'h04030201);  wr(8'h41, 32'h08070605);  wr(8'h42, 32'h01010101); // A
        wr(8'h80, 32'h01010101);  wr(8'h81, 32'h01010101);  wr(8'h82, 32'h02020202); // W
        wr(8'h03, 32'h000);       // CFG shift=0 relu=0
        wr(8'h02, 32'd3);         // NCHUNK=3
        run_and_wait;
        rd(8'h05); chk(rv, 44, "ACC");
        rd(8'h04); chk(rv, 44, "RESULT q_out");
        chk(irq, 1, "irq gesetzt");
        wr(8'h06, 32'd1);         // IRQACK
        chk(irq, 0, "irq geloescht");

        // --- Test 2: dieselben Daten, Requantisierung shift=2 -> 44>>>2 = 11 ---
        $display("Test 2: Requantisierung shift=2");
        wr(8'h03, 32'd2);         // shift=2
        run_and_wait;
        rd(8'h05); chk(rv, 44, "ACC unveraendert");
        rd(8'h04); chk(rv, 11, "RESULT 44>>>2");
        wr(8'h06, 32'd1);

        // --- Test 3: negatives Ergebnis + ReLU ---
        // A=[-16,0,0,0] W=[8,0,0,0] -> -128 ; shift=0, relu -> 0
        $display("Test 3: ReLU auf Negativwert");
        wr(8'h40, 32'h000000F0);  // -16 in lane0
        wr(8'h80, 32'h00000008);  //  8  in lane0
        wr(8'h02, 32'd1);         // NCHUNK=1
        wr(8'h03, 32'h000);       // shift=0 relu=0
        run_and_wait;
        rd(8'h05); chk(rv, -128, "ACC = -128");
        rd(8'h04); chk(rv, -128, "RESULT ohne ReLU");
        wr(8'h06, 32'd1);
        wr(8'h03, 32'h100);       // relu=1 (bit8)
        run_and_wait;
        rd(8'h04); chk(rv, 0, "RESULT mit ReLU -> 0");
        wr(8'h06, 32'd1);

        // --- Test 4: TFLite/gemmlowp-Requantisierung von ACC ---
        // ACC=44 erneut erzeugen, dann RQ mit m0=0x40000000 (=0.5), shift=0 -> 22
        $display("Test 4: TFLite-Requantisierung (ACC=44 * 0.5 = 22)");
        wr(8'h40, 32'h04030201);  wr(8'h41, 32'h08070605);  wr(8'h42, 32'h01010101);
        wr(8'h80, 32'h01010101);  wr(8'h81, 32'h01010101);  wr(8'h82, 32'h02020202);
        wr(8'h03, 32'd0);  wr(8'h02, 32'd3);
        run_and_wait;
        rd(8'h05); chk(rv, 44, "ACC");
        wr(8'h08, 32'h40000000);  // M0 = 0.5
        wr(8'h09, 32'd0);         // BIAS
        wr(8'h0A, 32'd0);         // OUT_ZP
        wr(8'h0B, 32'd0);         // RQSHIFT
        // Requant ist jetzt gepipelinet (npu_requant_pipe): der RESULT_RQ-Lesewert
        // wird nach dem letzten Param-Schreiben im Leerlauf neu berechnet (4 Takte
        // Pipe). Kurz warten, dann lesen. (Im SoC wartet die CPU zwischen MMIO-
        // Transaktionen ohnehin; die Co-Sims bestaetigen die Bit-Exaktheit.)
        repeat (8) @(posedge clk);
        rd(8'h07); chk(rv, 22, "RESULT_RQ (gemmlowp)");
        wr(8'h06, 32'd1);

        $display("");
        if (errors == 0) $display("==> ALLE TESTS BESTANDEN");
        else             $display("==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
