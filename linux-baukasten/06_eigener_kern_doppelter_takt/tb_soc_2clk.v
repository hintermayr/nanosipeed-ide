// tb_soc_2clk.v – ZWEI-TAKT-SoC-Test: CPU-Domaene clk (schnell, 10ns) und
// SDRAM-Domaene mclk (langsam, 14ns, asynchron) ueber die CDC-Bruecke. Gleiches
// L1/SDRAM-Programm wie tb_soc_sdram. Beweist, dass der Pipeline-Kern aus
// gecachtem SDRAM ueber die Zwei-Takt-CDC korrekt laeuft (Board-Topologie).
`timescale 1ns/1ps
module tb_soc_2clk;
    reg clk=0, mclk=0, resetn=0, mresetn=0;
    wire [31:0] con_last;

    soc_pipe_2clk_top u_top(.clk(clk), .resetn(resetn), .mclk(mclk), .mresetn(mresetn),
                            .ext_src(1'b0), .con_last(con_last));
    initial begin
        $readmemh("boot_sdram.hex", u_top.bram);
        $readmemh("prog_sdram.hex", u_top.u_sdmodel.mem);
    end

    always #5  clk  = ~clk;    // 100 MHz CPU-Domaene
    always #7  mclk = ~mclk;   // ~71 MHz SDRAM-Domaene, asynchron (unterschiedl. Periode)

    integer errors=0;
    initial begin
      repeat(3) @(posedge clk); resetn=1; mresetn=1;
      repeat(30000) @(posedge clk);
      $display("---- Ergebnis: ZWEI-TAKT-SoC (Kern clk + L1 + CDC + sdram32 mclk) ----");
      if (u_top.u_core.regs[7] !== 32'h00001234) begin
        $display("FAIL Invalidate-on-Write t2=0x%08x, erwartet 0x00001234", u_top.u_core.regs[7]); errors=errors+1;
      end else $display("ok   Invalidate-on-Write t2=0x%08x", u_top.u_core.regs[7]);
      if (con_last !== 32'h0000126B) begin
        $display("FAIL Konsole con_last=0x%08x, erwartet 0x0000126B", con_last); errors=errors+1;
      end else $display("ok   Konsole con_last=0x%08x (0x1234+55)", con_last);
      if (errors==0) $display("\n==> ALLE TESTS BESTANDEN");
      else           $display("\n==> %0d FEHLER", errors);
      $finish;
    end
endmodule
