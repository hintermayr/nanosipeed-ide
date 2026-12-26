`timescale 1ns/1ps
`default_nettype none
// tb_soc_npu.v – CPU+NPU-Co-Simulation: der ECHTE Pipeline-Kern (im Sim-SoC
// soc_pipe_top) führt npu_test aus und steuert die NPU @ 0x0200E an. Der Test
// prüft, dass der vom Kern an die Konsole geschriebene Wert = das NPU-Dot-Produkt
// (36) ist. Beweist die Treiber-/Hardware-Kette Ende-zu-Ende in Simulation.
module tb_soc_npu;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("npu_test.hex", u_top.bram);

    always #5 clk = ~clk;

    integer errors = 0;
    initial begin
        repeat (3) @(posedge clk); resetn = 1;
        repeat (20000) @(posedge clk);
        $display("---- CPU+NPU-Co-Simulation (Kern rechnet Dot-Produkt via NPU) ----");
        if (con_last !== 32'd36) begin
            $display("  FAIL  con_last = %0d (0x%08x), erwartet 36", con_last, con_last);
            errors = errors + 1;
        end else
            $display("  ok    con_last = %0d  (NPU-Ergebnis korrekt vom Kern gelesen)", con_last);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
