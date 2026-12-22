`timescale 1ns/1ps
`default_nettype none
// tb_soc_cnn.v – End-zu-Ende-CNN-Co-Simulation: der ECHTE Pipeline-Kern (Sim-SoC
// soc_pipe_top) fuehrt cnn_test aus und rechnet eine komplette winzige INT8-CNN-
// Inferenz (Conv->ReLU->MaxPool->Conv->ReLU->Flatten->FC->Argmax) ueber die NPU.
// Geprueft wird das gepackte Ergebniswort (klasse<<28 | checksum&0x0FFFFFFF) gegen die
// numpy-Referenz aus gen_cnn.py (cnn_expected.txt).
module tb_soc_cnn;
    reg clk = 0, resetn = 0;
    wire [31:0] con_last;

    soc_pipe_top u_top(.clk(clk), .resetn(resetn), .ext_src(1'b0), .con_last(con_last));

    initial $readmemh("cnn_test.hex", u_top.bram);

    integer fd, code, errors, i;
    reg [31:0] expected;
    reg done;

    // --- temporäres Profiling: NPU-MMIO-Transaktionen + Pipeline-Interlock-Bubbles ---
    integer npu_wr = 0, npu_rd = 0, npu_poll = 0;
    integer stall_cyc = 0, exstall_cyc = 0, run_cyc = 0;
    always @(posedge clk) if (resetn) begin
        if (u_top.u_npu.wen) npu_wr = npu_wr + 1;
        if (u_top.u_npu.ren) begin
            npu_rd = npu_rd + 1;
            if (u_top.u_npu.addr[9:2] == 8'd1) npu_poll = npu_poll + 1;  // STATUS-Reads
        end
        if (!done) begin
            run_cyc = run_cyc + 1;
            if (u_top.u_core.stall)    stall_cyc   = stall_cyc + 1;      // Interlock-Bubble (Forwarding entfernt)
            if (u_top.u_core.ex_stall) exstall_cyc = exstall_cyc + 1;    // MDU/PTW (bleibt)
        end
    end

    always #5 clk = ~clk;

    initial begin
        errors = 0; done = 0;
        fd = $fopen("cnn_expected.txt", "r");
        if (fd == 0) begin $display("  FAIL cnn_expected.txt fehlt"); $finish; end
        code = $fscanf(fd, "%h", expected);
        $fclose(fd);

        repeat (3) @(posedge clk); resetn = 1;
        for (i = 0; i < 2000000 && !done; i = i + 1) begin
            @(posedge clk);
            if (con_last === expected) done = 1;
        end

        $display("---- End-zu-Ende-CNN-Co-Sim: Conv->ReLU->Pool->Conv->ReLU->FC->Argmax ----");
        if (con_last !== expected) begin
            $display("  FAIL  packed = 0x%08x, erwartet 0x%08x (nach %0d Takten)",
                     con_last, expected, i);
            errors = errors + 1;
        end else
            $display("  ok    packed = 0x%08x  -> Klasse %0d, Pruefsumme ueber ALLE Schichten korrekt (%0d Takte/Inferenz)",
                     con_last, con_last[31:28], i);
            $display("  [PROF] NPU-MMIO: %0d Transaktionen (%0d W, %0d R, davon %0d STATUS-Poll) ~ %0d Takte (~%0d%%); Rest = CPU-Orchestrierung (im2col/Pool/Argmax)",
                     npu_wr + npu_rd, npu_wr, npu_rd, npu_poll,
                     (npu_wr + npu_rd) * 50, ((npu_wr + npu_rd) * 50 * 100) / i);
            $display("  [PROF] Pipeline: %0d Interlock-Bubbles (~%0d%% der Takte, Forwarding entfernt grossteils) + %0d EX-Stalls (MDU/PTW, bleibt) von %0d Takten",
                     stall_cyc, (stall_cyc * 100) / run_cyc, exstall_cyc, run_cyc);
        if (errors == 0) $display("\n==> ALLE TESTS BESTANDEN");
        else             $display("\n==> %0d FEHLER", errors);
        $finish;
    end
endmodule
`default_nettype wire
