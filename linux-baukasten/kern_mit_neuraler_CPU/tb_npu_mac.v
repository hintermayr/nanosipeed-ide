`timescale 1ns/1ps
`default_nettype none
// tb_npu_mac.v – prueft das INT8-MAC-Rechenwerk: Punktprodukt ueber mehrere Takte,
// Requantisierung (Shift), ReLU auf Negativwert, INT8-Saettigung (+127/-128).
module tb_npu_mac;
    localparam integer LANES = 8, ACCW = 32;
    reg clk = 0, rstn = 0, clr = 0, vld = 0, last = 0, relu = 0;
    reg [4:0] shift = 0;
    reg [LANES*8-1:0] a_data = 0, w_data = 0;
    wire signed [ACCW-1:0] acc;
    wire signed [7:0]      q_out;
    wire                   q_vld;
    integer errors = 0;

    npu_mac #(.LANES(LANES), .ACCW(ACCW)) dut (
        .clk(clk), .rstn(rstn), .clr(clr), .vld(vld), .last(last),
        .a_data(a_data), .w_data(w_data), .shift(shift), .relu(relu),
        .acc(acc), .q_out(q_out), .q_vld(q_vld));

    always #5 clk = ~clk;

    reg signed [7:0] av [0:LANES-1];
    reg signed [7:0] wv [0:LANES-1];
    integer k;

    // einen gueltigen Takt treiben (Werte aus av/wv packen)
    task feed(input c, input l);
        begin
            for (k = 0; k < LANES; k = k + 1) begin
                a_data[k*8 +: 8] = av[k];
                w_data[k*8 +: 8] = wv[k];
            end
            clr = c; last = l; vld = 1;
            @(posedge clk); #1;
            vld = 0; clr = 0; last = 0;
        end
    endtask

    task setvec(input signed [7:0] a0,a1,a2,a3,a4,a5,a6,a7,
                input signed [7:0] w0,w1,w2,w3,w4,w5,w6,w7);
        begin
            av[0]=a0; av[1]=a1; av[2]=a2; av[3]=a3; av[4]=a4; av[5]=a5; av[6]=a6; av[7]=a7;
            wv[0]=w0; wv[1]=w1; wv[2]=w2; wv[3]=w3; wv[4]=w4; wv[5]=w5; wv[6]=w6; wv[7]=w7;
        end
    endtask

    task chk(input signed [31:0] got, exp, input [8*24:1] name);
        begin
            if (got !== exp) begin
                $display("  FAIL  %0s: got %0d, exp %0d", name, got, exp);
                errors = errors + 1;
            end else
                $display("  ok    %0s = %0d", name, got);
        end
    endtask

    initial begin
        rstn = 0; repeat (3) @(posedge clk); rstn = 1; @(posedge clk);

        // --- Test 1: Punktprodukt Laenge 16 (2 Takte), shift=0, relu=0 ---
        // Takt1: a=1..8, w=1 -> 36 ; Takt2: a=1x8, w=2 -> 16 ; Summe 52
        $display("Test 1: Dot-Product ueber 2 Takte");
        shift = 0; relu = 0;
        setvec(1,2,3,4,5,6,7,8,  1,1,1,1,1,1,1,1);  feed(1'b1, 1'b0);
        chk(acc, 36, "acc nach Takt1");
        setvec(1,1,1,1,1,1,1,1,  2,2,2,2,2,2,2,2);  feed(1'b0, 1'b1);
        chk(acc, 52, "acc final");
        chk($signed(q_out), 52, "q_out (shift0)");
        chk(q_vld, 1, "q_vld");

        // --- Test 2: dieselben Vektoren, Requantisierung shift=1 -> 52>>>1 = 26 ---
        $display("Test 2: Requantisierung (shift=1)");
        shift = 1; relu = 0;
        setvec(1,2,3,4,5,6,7,8,  1,1,1,1,1,1,1,1);  feed(1'b1, 1'b0);
        setvec(1,1,1,1,1,1,1,1,  2,2,2,2,2,2,2,2);  feed(1'b0, 1'b1);
        chk(acc, 52, "acc final");
        chk($signed(q_out), 26, "q_out (shift1)");

        // --- Test 3: Negativwert + ReLU ---
        // a=-10, w=5 (Rest 0) -> acc=-50
        $display("Test 3: ReLU auf Negativwert");
        shift = 0; relu = 0;
        setvec(-10,0,0,0,0,0,0,0,  5,0,0,0,0,0,0,0);  feed(1'b1, 1'b1);
        chk(acc, -50, "acc negativ");
        chk($signed(q_out), -50, "q_out ohne ReLU");
        relu = 1;
        setvec(-10,0,0,0,0,0,0,0,  5,0,0,0,0,0,0,0);  feed(1'b1, 1'b1);
        chk($signed(q_out), 0, "q_out mit ReLU -> 0");

        // --- Test 4: INT8-Saettigung +127 / -128 ---
        $display("Test 4: Saettigung");
        shift = 0; relu = 0;
        setvec(100,100,100,100,100,100,100,100,  127,127,127,127,127,127,127,127);
        feed(1'b1, 1'b1);                        // 8*100*127 = 101600
        chk(acc, 101600, "acc gross positiv");
        chk($signed(q_out), 127, "q_out saturiert +127");
        setvec(100,100,100,100,100,100,100,100,  -127,-127,-127,-127,-127,-127,-127,-127);
        feed(1'b1, 1'b1);                        // -101600
        chk(acc, -101600, "acc gross negativ");
        chk($signed(q_out), -128, "q_out saturiert -128");

        // --- Ergebnis ---
        $display("");
        if (errors == 0) $display("==> ALLE TESTS BESTANDEN");
        else             $display("==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
