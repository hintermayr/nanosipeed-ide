`timescale 1ns/1ps
`default_nettype none
// tb_soc_tflm.v – TFLite-Micro-OFFLOAD-Co-Simulation: der ECHTE Pipeline-Kern
// (Sim-SoC soc_pipe_top) fuehrt tflm_test aus und rechnet ein zweischichtiges
// INT8-Modell (16 -> 8 ReLU -> 4) ueber den NPU-Offload-Kernel npu_tflm.h. Geprueft
// wird das gepackte Ergebniswort (klasse<<28 | FNV-1a-32) gegen die numpy-Referenz
// aus gen_tflm.py (tflm_expected.txt).
module tb_soc_tflm;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("tflm_test.hex", u_top.bram);

    integer fd, code, errors;
    reg [31:0] expected;

    always #5 clk = ~clk;

    initial begin
        errors = 0;
        fd = $fopen("tflm_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL tflm_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        repeat (120000) @(posedge clk);

        $display("---- TFLite-Micro-Offload-Co-Sim: INT8-FC 16 -> 8 ReLU -> 4 auf Kern+NPU ----");
        if (con_last !== expected) begin
            $display("  FAIL  con_last = 0x%08x, erwartet 0x%08x", con_last, expected);
            errors = errors + 1;
        end else
            $display("  ok    con_last = 0x%08x  (input_offset-Faltung + per-channel Requant bit-genau)",
                     con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
