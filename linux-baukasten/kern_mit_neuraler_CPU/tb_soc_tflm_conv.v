`timescale 1ns/1ps
`default_nettype none
// tb_soc_tflm_conv.v – TFLite-Micro-Offload-Co-Sim fuer INT8-CONV_2D: der ECHTE
// Pipeline-Kern fuehrt tflm_conv_test aus (mehrkanalige Faltung ueber den NPU-Offload-
// Kernel npu_conv_per_channel_int8, asymmetrische Eingabe + per-channel Mult + ReLU).
// Geprueft wird die FNV-1a-32-Pruefsumme ueber alle Ausgaben gegen die numpy-TFLite-
// Referenz aus gen_tflm_conv.py (tflm_conv_expected.txt).
module tb_soc_tflm_conv;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("tflm_conv_test.hex", u_top.bram);

    integer fd, code, errors;
    reg [31:0] expected;

    always #5 clk = ~clk;

    initial begin
        errors = 0;
        fd = $fopen("tflm_conv_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL tflm_conv_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        repeat (200000) @(posedge clk);

        $display("---- TFLM-Offload-Co-Sim: INT8-CONV_2D (per-channel, ReLU) auf Kern+NPU ----");
        if (con_last !== expected) begin
            $display("  FAIL  con_last = 0x%08x, erwartet 0x%08x", con_last, expected);
            errors = errors + 1;
        end else
            $display("  ok    con_last = 0x%08x  (im2col + input_offset-Faltung + per-channel Requant bit-genau)",
                     con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
