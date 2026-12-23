`timescale 1ns/1ps
`default_nettype none
// tb_soc_tflm_cnn.v – P4b-Capstone-Co-Sim: der ECHTE Pipeline-Kern fuehrt
// tflm_cnn_test aus (komplettes INT8-CNN Conv->ReLU->Pool->Conv->ReLU->FC->Argmax,
// Conv/FC ueber die TFLM-Offload-Operatoren aus npu_tflm.h). Geprueft wird
// (klasse<<28 | FNV-1a-32 ueber alle Schichten) gegen die numpy-TFLite-Referenz aus
// gen_tflm_cnn.py (tflm_cnn_expected.txt).
module tb_soc_tflm_cnn;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("tflm_cnn_test.hex", u_top.bram);

    integer fd, code, errors;
    reg [31:0] expected;

    always #5 clk = ~clk;

    initial begin
        errors = 0;
        fd = $fopen("tflm_cnn_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL tflm_cnn_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        repeat (400000) @(posedge clk);

        $display("---- P4b-Capstone: INT8-CNN ueber TFLM-Offload-Operatoren auf Kern+NPU ----");
        if (con_last !== expected) begin
            $display("  FAIL  con_last = 0x%08x, erwartet 0x%08x", con_last, expected);
            errors = errors + 1;
        end else
            $display("  ok    con_last = 0x%08x  (Conv/ReLU/Pool/Conv/ReLU/FC/Argmax bit-genau)",
                     con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
