`timescale 1ns/1ps
`default_nettype none
// tb_soc_conv.v – Conv-Co-Simulation: der ECHTE Pipeline-Kern (Sim-SoC soc_pipe_top)
// fuehrt conv_test aus und rechnet eine kleine mehrkanalige INT8-2D-Faltung ueber die
// NPU (pro Ausgabepixel/-kanal eine NPU-Zelle: im2col-Patch -> Dot + TFLite-Requant).
// Geprueft wird die FNV-1a-32-Pruefsumme ueber ALLE Ausgaben gegen die numpy-Referenz
// aus gen_conv.py (conv_expected.txt).
module tb_soc_conv;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("conv_test.hex", u_top.bram);

    integer fd, code, errors, i;
    reg [31:0] expected;
    reg done;

    always #5 clk = ~clk;

    initial begin
        errors = 0; done = 0;
        fd = $fopen("conv_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL conv_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        // bis zur fertigen Pruefsumme laufen (Early-Exit bei Treffer, Timeout-Obergrenze)
        for (i = 0; i < 1000000 && !done; i = i + 1) begin
            @(posedge clk);
            if (con_last === expected) done = 1;
        end

        $display("---- Conv-Co-Sim: INT8-2D-Faltung auf Kern+NPU ----");
        if (con_last !== expected) begin
            $display("  FAIL  checksum = 0x%08x, erwartet 0x%08x (nach %0d Takten)",
                     con_last, expected, i);
            errors = errors + 1;
        end else
            $display("  ok    checksum = 0x%08x  (alle Conv-Ausgaben: im2col + Dot + TFLite-Requant korrekt)",
                     con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
