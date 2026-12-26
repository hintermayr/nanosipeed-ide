`timescale 1ns/1ps
`default_nettype none
// tb_soc_mlp.v – Mehrschicht-Co-Simulation: der ECHTE Pipeline-Kern (Sim-SoC
// soc_pipe_top) fuehrt mlp_test aus und rechnet ein zweischichtiges INT8-MLP
// (8 -> 4 ReLU -> 2), pro Neuron eine NPU-Zelle (Dot-Produkt + TFLite-Requant).
// Geprueft wird das gepackte 2-Byte-Ergebniswort gegen die numpy-Referenz aus
// gen_mlp.py (mlp_expected.txt).
module tb_soc_mlp;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("mlp_test.hex", u_top.bram);

    integer fd, code, errors;
    reg [31:0] expected;

    always #5 clk = ~clk;

    initial begin
        errors = 0;
        fd = $fopen("mlp_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL mlp_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        repeat (80000) @(posedge clk);

        $display("---- Mehrschicht-Co-Sim: INT8-MLP (8 -> 4 ReLU -> 2) auf Kern+NPU ----");
        if (con_last !== expected) begin
            $display("  FAIL  con_last = 0x%08x, erwartet 0x%08x", con_last, expected);
            errors = errors + 1;
        end else
            $display("  ok    con_last = 0x%08x  (2 Schichten, 6 NPU-Zellen: Dot-Produkt + TFLite-Requant korrekt)",
                     con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
